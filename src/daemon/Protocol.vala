/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The OpenRGB SDK protocol, version 6, as far as we use it. Integers are little-endian (the server writes them in its
 * own order, and runs on the same machine). */
namespace Lighting.Protocol {
    public const uint32 VERSION = 6;
    public const size_t HEADER_SIZE = 16;
    /* No packet we ask for is near this */
    public const uint32 MAX_SIZE = 8 * 1024 * 1024;

    public enum Packet {
        CONTROLLER_COUNT = 0,
        CONTROLLER_DATA = 1,
        ACK = 10,
        PROTOCOL_VERSION = 40,
        CLIENT_NAME = 50,
        CLIENT_FLAGS = 52,
        SERVER_FLAGS = 53,
        DEVICE_LIST_UPDATED = 100,
        DETECTION_STARTED = 101,
        DETECTION_COMPLETE = 103,
        RESCAN = 140,
        MODIFY_SETTINGS = 252,
        SAVE_SETTINGS = 254,
        RESIZE_ZONE = 1000,
        UPDATE_LEDS = 1050,
        UPDATE_MODE = 1101
    }

    public const uint32 CLIENT_SUPPORTS_RGBCONTROLLER = 1 << 0;
    public const uint32 CLIENT_SUPPORTS_SETTINGSMANAGER = 1 << 4;
    public const uint32 CLIENT_REQUEST_LOCAL = 1 << 16;

    public errordomain Error {
        MALFORMED
    }

    public class Writer {
        private ByteArray data = new ByteArray ();

        public void u16 (uint16 value) {
            uint8 bytes[2] = { (uint8) value, (uint8) (value >> 8) };
            data.append (bytes);
        }

        public void u32 (uint32 value) {
            uint8 bytes[4] = { (uint8) value, (uint8) (value >> 8), (uint8) (value >> 16), (uint8) (value >> 24) };
            data.append (bytes);
        }

        /* With its length, the terminating NUL included */
        public void str (string value) {
            u16 ((uint16) (value.length + 1));
            raw_string (value);
        }

        public void raw_string (string value) {
            data.append (value.data);
            uint8 nul[1] = { 0 };
            data.append (nul);
        }

        public void append (uint8[] bytes) {
            data.append (bytes);
        }

        public uint8[] steal () {
            return data.data[0:data.len];
        }
    }

    public class Reader {
        private uint8[] data;
        private size_t pos = 0;

        public Reader (uint8[] data) {
            this.data = data;
        }

        private void need (size_t count) throws Error {
            if (count > data.length - pos) {
                throw new Error.MALFORMED ("Packet ends early");
            }
        }

        public uint16 u16 () throws Error {
            need (2);
            var value = (uint16) (data[pos] | (data[pos + 1] << 8));
            pos += 2;
            return value;
        }

        public uint32 u32 () throws Error {
            need (4);
            var value = (uint32) data[pos] | ((uint32) data[pos + 1] << 8)
                        | ((uint32) data[pos + 2] << 16) | ((uint32) data[pos + 3] << 24);
            pos += 4;
            return value;
        }

        private string text (size_t length) throws Error {
            need (length);
            var builder = new StringBuilder ();
            for (size_t i = 0; i < length && data[pos + i] != 0; i++) {
                builder.append_c ((char) data[pos + i]);
            }

            pos += length;
            return builder.str.make_valid ();
        }

        public string str () throws Error {
            return text (u16 ());
        }

        public void skip (size_t count) throws Error {
            need (count);
            pos += count;
        }

        public uint32[] colors () throws Error {
            var count = u16 ();
            need (count * 4);
            var result = new uint32[count];
            for (int i = 0; i < count; i++) {
                result[i] = u32 ();
            }

            return result;
        }

        public Mode mode () throws Error {
            var mode = new Mode ();
            mode.name = str ();
            mode.flags = u32 ();
            mode.speed_min = u32 ();
            mode.speed_max = u32 ();
            mode.brightness_min = u32 ();
            mode.brightness_max = u32 ();
            mode.colors_min = u32 ();
            mode.colors_max = u32 ();
            mode.speed = u32 ();
            mode.brightness = u32 ();
            mode.direction = u32 ();
            mode.color_mode = u32 ();
            mode.colors = colors ();
            return mode;
        }

        private void matrix (Zone zone) throws Error {
            var size = u16 ();
            if (size == 0) {
                return;
            }

            var height = u32 ();
            var width = u32 ();
            if ((uint64) height * width > (size - 8) / 4) {
                throw new Error.MALFORMED ("Matrix larger than its data");
            }

            zone.matrix_height = height;
            zone.matrix_width = width;
            var cells = new uint32[height * width];
            for (int i = 0; i < cells.length; i++) {
                cells[i] = u32 ();
            }

            zone.matrix = cells;
        }

        private void segment () throws Error {
            str (); // name
            skip (12); // type, start, count
            skip (u16 ()); // matrix
            u32 (); // flags
        }

        private Zone zone () throws Error {
            var zone = new Zone ();
            zone.name = str ();
            zone.kind = u32 ();
            zone.leds_min = u32 ();
            zone.leds_max = u32 ();
            zone.leds_count = u32 ();
            matrix (zone);
            var segments = u16 ();
            for (int i = 0; i < segments; i++) {
                segment ();
            }

            zone.flags = u32 ();
            u32 (); // active mode of the zone
            var modes = u16 ();
            for (int i = 0; i < modes; i++) {
                mode ();
            }

            var display_name = str ();
            if (display_name != "") {
                zone.name = display_name;
            }

            return zone;
        }

        /* A CONTROLLER_DATA reply */
        public Device device () throws Error {
            u32 (); // size
            var device = new Device ();
            device.kind = (int) u32 ();
            device.name = str ();
            device.vendor = str ();
            device.description = str ();
            str (); // version
            device.serial = str ();
            device.location = str ();

            var modes = u16 ();
            device.active_mode = (int) u32 ();
            for (int i = 0; i < modes; i++) {
                device.modes.add (mode ());
            }

            var zones = u16 ();
            for (int i = 0; i < zones; i++) {
                device.zones.add (zone ());
            }

            var leds = u16 ();
            var names = new string[leds];
            for (int i = 0; i < leds; i++) {
                names[i] = str ();
            }

            device.led_names = names;
            device.colors = colors ();

            var alternates = u16 ();
            for (int i = 0; i < alternates; i++) {
                str ();
            }

            u32 (); // flags
            var display_name = str ();
            if (display_name != "") {
                device.name = display_name;
            }

            skip (u32 ()); // device-specific configuration
            return device;
        }
    }

    public uint8[] header (uint32 device, uint32 packet, uint32 size) {
        var writer = new Writer ();
        writer.append ("ORGB".data);
        writer.u32 (device);
        writer.u32 (packet);
        writer.u32 (size);
        return writer.steal ();
    }

    /* Every LED's colour. The payload starts with its own size. */
    public uint8[] update_leds (uint32[] colors) {
        var writer = new Writer ();
        writer.u32 ((uint32) (4 + 2 + colors.length * 4));
        writer.u16 ((uint16) colors.length);
        foreach (var color in colors) {
            writer.u32 (color);
        }

        return writer.steal ();
    }

    public uint8[] update_mode (int index, Mode mode) {
        var body = new Writer ();
        body.u32 (index);
        body.str (mode.name);
        body.u32 (mode.flags);
        body.u32 (mode.speed_min);
        body.u32 (mode.speed_max);
        body.u32 (mode.brightness_min);
        body.u32 (mode.brightness_max);
        body.u32 (mode.colors_min);
        body.u32 (mode.colors_max);
        body.u32 (mode.speed);
        body.u32 (mode.brightness);
        body.u32 (mode.direction);
        body.u32 (mode.color_mode);
        body.u16 ((uint16) mode.colors.length);
        foreach (var color in mode.colors) {
            body.u32 (color);
        }

        var payload = body.steal ();
        var writer = new Writer ();
        writer.u32 ((uint32) (payload.length + 4));
        writer.append (payload);
        return writer.steal ();
    }
}
