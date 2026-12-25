/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Stands in for the OpenRGB server, with made-up devices and no hardware behind them */
using Lighting;

public class Fake.Packet : Object {
    public uint32 device;
    public uint32 kind;
    public uint8[] payload;
}

public class Fake.Server : Object {
    public string path;
    public uint32 version = Protocol.VERSION;
    /* Whether updates are acknowledged */
    public bool acknowledge = true;
    public uint connections = 0;
    public GenericArray<Device> devices = new GenericArray<Device> ();
    public GenericArray<Fake.Packet> received = new GenericArray<Fake.Packet> ();

    private SocketService service = new SocketService ();
    private SocketConnection? peer = null;

    public Server (string path) {
        this.path = path;
        try {
            service.add_address (new UnixSocketAddress (path), SocketType.STREAM, SocketProtocol.DEFAULT, null, null);
        } catch (Error e) {
            error ("%s", e.message);
        }

        service.incoming.connect ((connection) => {
            peer = connection;
            connections++;
            serve.begin (connection);
            return true;
        });
        service.start ();
    }

    public void stop () {
        service.stop ();
        service.close ();
        drop ();
        FileUtils.remove (path);
    }

    public void drop () {
        if (peer != null) {
            try {
                peer.socket.shutdown (true, true);
                peer.close ();
            } catch (Error e) {
                debug ("%s", e.message);
            }

            peer = null;
        }
    }

    public uint count (uint32 kind) {
        uint total = 0;
        foreach (unowned var packet in received) {
            if (packet.kind == kind) {
                total++;
            }
        }

        return total;
    }

    public Fake.Packet? last (uint32 kind, uint32 device = 0) {
        for (int i = received.length - 1; i >= 0; i--) {
            if (received[i].kind == kind && received[i].device == device) {
                return received[i];
            }
        }

        return null;
    }

    /* The colors of the newest UPDATE_LEDS for a device */
    public uint32[] leds (uint32 device) {
        var packet = last (Protocol.Packet.UPDATE_LEDS, device);
        if (packet == null) {
            return {};
        }

        try {
            var reader = new Protocol.Reader (packet.payload);
            reader.u32 ();
            return reader.colors ();
        } catch (Protocol.Error e) {
            error ("%s", e.message);
        }
    }

    /* The mode of the newest UPDATE_MODE for a device */
    public Mode? mode (uint32 device) {
        var packet = last (Protocol.Packet.UPDATE_MODE, device);
        if (packet == null) {
            return null;
        }

        try {
            var reader = new Protocol.Reader (packet.payload);
            reader.u32 ();
            reader.u32 ();
            return reader.mode ();
        } catch (Protocol.Error e) {
            error ("%s", e.message);
        }
    }

    public void send (uint32 device, uint32 kind, uint8[] payload) {
        send_raw (Protocol.header (device, kind, payload.length));
        send_raw (payload);
    }

    public void send_raw (uint8[] bytes) {
        if (peer == null || bytes.length == 0) {
            return;
        }

        try {
            size_t written;
            peer.output_stream.write_all (bytes, out written);
        } catch (Error e) {
            debug ("%s", e.message);
        }
    }

    private void send_number (uint32 device, uint32 kind, uint32 number) {
        var writer = new Protocol.Writer ();
        writer.u32 (number);
        send (device, kind, writer.steal ());
    }

    private async void serve (SocketConnection connection) {
        try {
            while (true) {
                var head = new uint8[Protocol.HEADER_SIZE];
                size_t got;
                yield connection.input_stream.read_all_async (head, Priority.DEFAULT, null, out got);
                if (got < head.length) {
                    return;
                }

                var reader = new Protocol.Reader (head);
                reader.skip (4);
                var packet = new Fake.Packet ();
                packet.device = reader.u32 ();
                packet.kind = reader.u32 ();
                packet.payload = new uint8[reader.u32 ()];
                if (packet.payload.length > 0) {
                    yield connection.input_stream.read_all_async (packet.payload, Priority.DEFAULT, null, out got);
                }

                received.add (packet);
                answer (packet);
            }
        } catch (Error e) {
            debug ("Fake server: %s", e.message);
        }
    }

    private Device? device (uint32 id) {
        foreach (unowned var candidate in devices) {
            if (candidate.sdk_id == id) {
                return candidate;
            }
        }

        return null;
    }

    private void answer (Fake.Packet packet) throws Error {
        switch (packet.kind) {
            case Protocol.Packet.PROTOCOL_VERSION:
                send_number (0, packet.kind, version);
                break;
            case Protocol.Packet.CLIENT_FLAGS:
                send_number (0, Protocol.Packet.SERVER_FLAGS, 0);
                break;
            case Protocol.Packet.CONTROLLER_COUNT:
                var writer = new Protocol.Writer ();
                writer.u32 (devices.length);
                foreach (unowned var each in devices) {
                    writer.u32 (each.sdk_id);
                }

                send (0, packet.kind, writer.steal ());
                break;
            case Protocol.Packet.CONTROLLER_DATA:
                send (packet.device, packet.kind, encode (device (packet.device)));
                break;
            case Protocol.Packet.RESIZE_ZONE:
                var reader = new Protocol.Reader (packet.payload);
                var zone = reader.u32 ();
                resize (device (packet.device), zone, reader.u32 ());
                acknowledged (packet);
                break;
            case Protocol.Packet.UPDATE_LEDS:
            case Protocol.Packet.UPDATE_MODE:
                acknowledged (packet);
                break;
            default:
                break;
        }
    }

    private void acknowledged (Fake.Packet packet) {
        if (acknowledge) {
            send_number (packet.device, Protocol.Packet.ACK, packet.kind);
        }
    }

    public static void resize (Device device, uint zone, uint size) {
        device.zones[zone].leds_count = size;
        string[] names = {};
        foreach (unowned var part in device.zones) {
            for (uint i = 0; i < part.leds_count; i++) {
                names += "%s %u".printf (part.name, i + 1);
            }
        }

        device.led_names = names;
    }

    private static void encode_mode (Protocol.Writer writer, Mode mode) {
        writer.str (mode.name);
        foreach (var value in new uint[] { mode.flags, mode.speed_min, mode.speed_max, mode.brightness_min,
                                           mode.brightness_max, mode.colors_min, mode.colors_max, mode.speed,
                                           mode.brightness, mode.direction, mode.color_mode }) {
            writer.u32 (value);
        }

        writer.u16 ((uint16) mode.colors.length);
        foreach (var color in mode.colors) {
            writer.u32 (color);
        }
    }

    public static uint8[] encode (Device device) {
        var writer = new Protocol.Writer ();
        writer.u32 (0);
        writer.u32 (device.kind);
        foreach (unowned string text in new string[] { device.name, device.vendor, device.description, "1.0",
                                                       device.serial, device.location }) {
            writer.str (text);
        }

        writer.u16 ((uint16) device.modes.length);
        writer.u32 (device.active_mode);
        foreach (unowned var mode in device.modes) {
            encode_mode (writer, mode);
        }

        writer.u16 ((uint16) device.zones.length);
        foreach (unowned var zone in device.zones) {
            writer.str (zone.name);
            writer.u32 (zone.kind);
            writer.u32 (zone.leds_min);
            writer.u32 (zone.leds_max);
            writer.u32 (zone.leds_count);
            if (zone.matrix.length > 0) {
                writer.u16 ((uint16) (8 + zone.matrix.length * 4));
                writer.u32 (zone.matrix_height);
                writer.u32 (zone.matrix_width);
                foreach (var cell in zone.matrix) {
                    writer.u32 (cell);
                }
            } else {
                writer.u16 (0);
            }

            writer.u16 (0); // segments
            writer.u32 (zone.flags);
            writer.u32 (0);
            writer.u16 (0); // modes of the zone
            writer.str ("");
        }

        writer.u16 ((uint16) device.led_names.length);
        foreach (unowned string name in device.led_names) {
            writer.str (name);
        }

        writer.u16 (0); // colors
        writer.u16 (0); // alternate names
        writer.u32 (0);
        writer.str ("");
        writer.u32 (0);
        return writer.steal ();
    }

    private static Mode make_mode (string name, uint flags, uint color_mode = 0, uint colors = 0) {
        var mode = new Mode ();
        mode.name = name;
        mode.flags = flags;
        mode.color_mode = color_mode;
        mode.colors = new uint32[colors];
        mode.speed_max = 10;
        mode.brightness_max = 200;
        return mode;
    }

    /* A keyboard with a key matrix, a board with a header of unknown length, and a mouse with one color */
    public void add_usual_devices () {
        var keyboard = new Device ();
        keyboard.sdk_id = 1;
        keyboard.kind = 5;
        keyboard.name = "Test Keyboard";
        keyboard.location = "test";
        var keys = new Zone ();
        keys.name = "Keys";
        keys.leds_min = keys.leds_max = keys.leds_count = 5;
        keys.matrix_width = 3;
        keys.matrix_height = 2;
        keys.matrix = { 0, 1, 2, 3, uint32.MAX, 4 };
        keyboard.zones.add (keys);
        keyboard.led_names = { "Key: A", "Key: B", "Key: C", "Key: D", "Key: E" };
        keyboard.modes.add (make_mode ("Direct", MODE_HAS_PER_LED_COLOR, COLORS_PER_LED));
        keyboard.modes.add (make_mode ("Off", 0));
        keyboard.modes.add (make_mode ("Wave", MODE_HAS_SPEED | MODE_HAS_BRIGHTNESS, COLORS_MODE_SPECIFIC, 2));
        devices.add (keyboard);

        var board = new Device ();
        board.sdk_id = 2;
        board.kind = 0;
        board.name = "Test Board";
        board.location = "I2C: made up";
        var header = new Zone ();
        header.name = "Header";
        header.leds_max = 120;
        var chipset = new Zone ();
        chipset.name = "Chipset";
        chipset.leds_min = chipset.leds_max = chipset.leds_count = 2;
        board.zones.add (header);
        board.zones.add (chipset);
        board.modes.add (make_mode ("Direct", MODE_HAS_PER_LED_COLOR, COLORS_PER_LED));
        resize (board, 0, 0);
        devices.add (board);

        var mouse = new Device ();
        mouse.sdk_id = 3;
        mouse.kind = 6;
        mouse.name = "Test Mouse";
        var body = new Zone ();
        body.name = "Body";
        body.leds_min = body.leds_max = body.leds_count = 1;
        mouse.zones.add (body);
        mouse.led_names = { "Logo" };
        mouse.modes.add (make_mode ("Static", MODE_HAS_BRIGHTNESS, COLORS_MODE_SPECIFIC, 1));
        mouse.modes.add (make_mode ("Off", 0));
        devices.add (mouse);
    }
}
