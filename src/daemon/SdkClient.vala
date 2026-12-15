/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Talks to the OpenRGB server over its Unix socket. One reader takes every packet off the socket; requests wait for
 * the reply they asked for. */
public class Lighting.SdkClient : Object {
    /* The list of devices may be different now */
    public signal void devices_changed ();
    public signal void detection (bool running);
    public signal void disconnected ();

    private class Pending {
        public SourceFunc resume;
        public uint8[]? reply;
    }

    private SocketConnection? connection;
    private Cancellable cancellable = new Cancellable ();
    private HashTable<string, Pending> pending = new HashTable<string, Pending> (str_hash, str_equal);
    /* Updates sent to a device and not yet acknowledged */
    private HashTable<uint, uint> in_flight = new HashTable<uint, uint> (direct_hash, direct_equal);

    public bool connected {
        get { return connection != null; }
    }

    public async void open (string path) throws GLib.Error {
        cancellable = new Cancellable ();
        connection = yield new SocketClient ().connect_async (new UnixSocketAddress (path), cancellable);
        read_loop.begin (connection, cancellable);

        var version = new Protocol.Writer ();
        version.u32 (Protocol.VERSION);
        var reply = yield request (0, Protocol.Packet.PROTOCOL_VERSION, version.steal (), Protocol.Packet.PROTOCOL_VERSION);
        var server_version = new Protocol.Reader (reply).u32 ();
        if (server_version < Protocol.VERSION) {
            close ();
            throw new IOError.NOT_SUPPORTED ("The server speaks protocol %u, we need %u", server_version, Protocol.VERSION);
        }

        var flags = new Protocol.Writer ();
        flags.u32 (Protocol.CLIENT_SUPPORTS_RGBCONTROLLER | Protocol.CLIENT_SUPPORTS_SETTINGSMANAGER
                   | Protocol.CLIENT_REQUEST_LOCAL);
        yield request (0, Protocol.Packet.CLIENT_FLAGS, flags.steal (), Protocol.Packet.SERVER_FLAGS);

        var name = new Protocol.Writer ();
        name.raw_string ("oculus-lightingd");
        send (0, Protocol.Packet.CLIENT_NAME, name.steal ());
    }

    public void close () {
        if (connection == null) {
            return;
        }

        cancellable.cancel ();
        try {
            connection.close ();
        } catch (GLib.Error e) {
            debug ("Closing: %s", e.message);
        }

        connection = null;
        in_flight.remove_all ();
        var waiting = new GenericArray<Pending> ();
        pending.foreach ((key, item) => waiting.add (item));
        pending.remove_all ();
        foreach (unowned var item in waiting) {
            item.resume ();
        }

        disconnected ();
    }

    private void send (uint32 device, uint32 packet, uint8[] payload) {
        if (connection == null) {
            return;
        }

        // A server that stops reading must not stop the service. Only while writing: a read waits for hours on an idle
        // server, and must not time out.
        unowned var socket = connection.socket;
        socket.timeout = 10;
        try {
            size_t written;
            connection.output_stream.write_all (Protocol.header (device, packet, payload.length), out written, cancellable);
            if (payload.length > 0) {
                connection.output_stream.write_all (payload, out written, cancellable);
            }

            socket.timeout = 0;
        } catch (GLib.Error e) {
            warning ("Writing to the device server: %s", e.message);
            close ();
        }
    }

    private async uint8[] request (uint32 device, uint32 packet, uint8[] payload, uint32 reply_packet) throws GLib.Error {
        var key = "%u:%u".printf (reply_packet, device);
        while (pending.contains (key)) {
            // Somebody is already waiting for this reply
            Timeout.add (20, request.callback);
            yield;
        }

        if (connection == null) {
            throw new IOError.CLOSED ("Not connected to the device server");
        }

        var item = new Pending ();
        item.resume = request.callback;
        pending[key] = item;
        // From the main loop, so the reply can't arrive before we wait for it
        var bytes = new Bytes (payload);
        Idle.add (() => {
            send (device, packet, bytes.get_data ());
            return Source.REMOVE;
        });
        var timeout = Timeout.add_seconds (20, () => {
            warning ("The device server does not answer");
            close ();
            return Source.CONTINUE;
        });
        yield;
        Source.remove (timeout);

        if (item.reply == null) {
            throw new IOError.CLOSED ("Lost the device server");
        }

        return item.reply;
    }

    private void deliver (uint32 packet, uint32 device, uint8[] payload) {
        var key = "%u:%u".printf (packet, device);
        var item = pending[key];
        if (item == null) {
            return;
        }

        item.reply = payload;
        pending.remove (key);
        item.resume ();
    }

    private async void read_loop (SocketConnection from, Cancellable stop) {
        var input = from.input_stream;
        try {
            while (!stop.is_cancelled ()) {
                var head = new uint8[Protocol.HEADER_SIZE];
                yield read_exactly (input, head, stop);
                if (Memory.cmp (head, "ORGB".data, 4) != 0) {
                    throw new IOError.INVALID_DATA ("Not an OpenRGB packet");
                }

                var reader = new Protocol.Reader (head);
                reader.skip (4);
                var device = reader.u32 ();
                var packet = reader.u32 ();
                var size = reader.u32 ();
                if (size > Protocol.MAX_SIZE) {
                    throw new IOError.INVALID_DATA ("Packet of %u bytes", size);
                }

                var payload = new uint8[size];
                if (size > 0) {
                    yield read_exactly (input, payload, stop);
                }

                switch (packet) {
                    case Protocol.Packet.ACK:
                        // Every request is acknowledged, only updates are counted
                        var acked = size >= 4 ? new Protocol.Reader (payload).u32 () : 0;
                        var left = in_flight[device];
                        if (left > 0 && (acked == Protocol.Packet.UPDATE_LEDS || acked == Protocol.Packet.UPDATE_MODE
                                         || acked == Protocol.Packet.RESIZE_ZONE)) {
                            in_flight[device] = left - 1;
                        }

                        break;
                    case Protocol.Packet.DEVICE_LIST_UPDATED:
                        devices_changed ();
                        break;
                    case Protocol.Packet.DETECTION_STARTED:
                        detection (true);
                        break;
                    case Protocol.Packet.DETECTION_COMPLETE:
                        detection (false);
                        break;
                    case Protocol.Packet.CONTROLLER_DATA:
                        deliver (packet, device, payload);
                        break;
                    default:
                        deliver (packet, 0, payload);
                        break;
                }
            }
        } catch (GLib.Error e) {
            if (!stop.is_cancelled ()) {
                message ("Lost the device server: %s", e.message);
                close ();
            }
        }
    }

    private async void read_exactly (InputStream input, uint8[] buffer, Cancellable stop) throws GLib.Error {
        size_t filled = 0;
        while (filled < buffer.length) {
            var source = ((PollableInputStream) input).create_source (stop);
            if (!((PollableInputStream) input).is_readable ()) {
                source.set_callback (() => {
                    read_exactly.callback ();
                    return Source.REMOVE;
                });
                source.attach ();
                yield;
            }

            stop.set_error_if_cancelled ();
            var count = ((PollableInputStream) input).read_nonblocking (buffer[filled:buffer.length], stop);
            if (count == 0) {
                throw new IOError.CLOSED ("The server closed the connection");
            }

            filled += count;
        }
    }

    public async GenericArray<Device> get_devices () throws GLib.Error {
        var devices = new GenericArray<Device> ();
        var reply = yield request (0, Protocol.Packet.CONTROLLER_COUNT, {}, Protocol.Packet.CONTROLLER_COUNT);
        var reader = new Protocol.Reader (reply);
        var count = reader.u32 ();
        if (count > 256) {
            throw new IOError.INVALID_DATA ("%u devices", count);
        }

        var ids = new uint32[count];
        for (int i = 0; i < count; i++) {
            ids[i] = reader.u32 ();
        }

        foreach (var id in ids) {
            var data = yield request (id, Protocol.Packet.CONTROLLER_DATA, {}, Protocol.Packet.CONTROLLER_DATA);
            var device = new Protocol.Reader (data).device ();
            device.sdk_id = id;
            devices.add (device);
        }

        return devices;
    }

    /* The server has not caught up with what we last sent this device */
    public bool busy (uint32 device) {
        return in_flight[device] > 0;
    }

    private void update (uint32 device, uint32 packet, uint8[] payload) {
        in_flight[device] = in_flight[device] + 1;
        send (device, packet, payload);
    }

    public void update_leds (uint32 device, uint32[] colors) {
        update (device, Protocol.Packet.UPDATE_LEDS, Protocol.update_leds (colors));
    }

    public void update_mode (uint32 device, int index, Mode mode) {
        update (device, Protocol.Packet.UPDATE_MODE, Protocol.update_mode (index, mode));
    }

    public void resize_zone (uint32 device, uint zone, uint size) {
        var writer = new Protocol.Writer ();
        writer.u32 (zone);
        writer.u32 (size);
        update (device, Protocol.Packet.RESIZE_ZONE, writer.steal ());
    }

    /* Whether motherboard, RAM and graphics card lighting is looked for */
    public void set_detect_smbus (bool enabled) {
        var writer = new Protocol.Writer ();
        writer.raw_string ("{\"Detectors\":{\"oculus_detect_i2c\":%s}}".printf (enabled.to_string ()));
        send (0, Protocol.Packet.MODIFY_SETTINGS, writer.steal ());
        send (0, Protocol.Packet.SAVE_SETTINGS, {});
    }

    public void rescan () {
        send (0, Protocol.Packet.RESCAN, {});
    }
}
