/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Lighting {
    /* OpenRGB's mode flags, colour modes, zone and device types */
    public const uint MODE_HAS_SPEED = 1 << 0;
    public const uint MODE_HAS_BRIGHTNESS = 1 << 4;
    public const uint MODE_HAS_PER_LED_COLOR = 1 << 5;
    public const uint MODE_HAS_COLOR = 1 << 6;
    public const uint COLORS_PER_LED = 1;
    public const uint COLORS_MODE_SPECIFIC = 2;
    public const uint ZONE_SINGLE = 0;
    public const uint ZONE_FLAG_RESIZABLE = 1 << 1;
    public const int DEVICE_UNKNOWN = 21;

    public class Mode : Object {
        public string name = "";
        public uint flags;
        public uint speed_min;
        public uint speed_max;
        public uint brightness_min;
        public uint brightness_max;
        public uint colors_min;
        public uint colors_max;
        public uint speed;
        public uint brightness;
        public uint direction;
        public uint color_mode;
        public uint32[] colors = {};

        public Mode copy () {
            var other = new Mode ();
            other.name = name;
            other.flags = flags;
            other.speed_min = speed_min;
            other.speed_max = speed_max;
            other.brightness_min = brightness_min;
            other.brightness_max = brightness_max;
            other.colors_min = colors_min;
            other.colors_max = colors_max;
            other.speed = speed;
            other.brightness = brightness;
            other.direction = direction;
            other.color_mode = color_mode;
            other.colors = colors;
            return other;
        }
    }

    public class Zone : Object {
        public string name = "";
        public uint kind;
        public uint leds_min;
        public uint leds_max;
        public uint leds_count;
        public uint flags;
        public uint matrix_width;
        public uint matrix_height;
        /* LED index within the zone for each cell, uint32.MAX where there is none */
        public uint32[] matrix = {};

        public bool resizable {
            get { return leds_max > leds_min; }
        }
    }

    public class Device : Object {
        /* The server's ID, which changes when devices are detected again */
        public uint32 sdk_id;
        /* Ours, which doesn't */
        public string key = "";
        public int kind = DEVICE_UNKNOWN;
        public string name = "";
        public string vendor = "";
        public string description = "";
        public string serial = "";
        public string location = "";
        public int active_mode;
        public GenericArray<Mode> modes = new GenericArray<Mode> ();
        public GenericArray<Zone> zones = new GenericArray<Zone> ();
        public string[] led_names = {};
        public uint32[] colors = {};

        /* On SMBus: writes are slow, and it is what the motherboard and RAM switch turns off */
        public bool on_smbus {
            get { return location.has_prefix ("I2C:"); }
        }

        public uint led_count {
            get { return led_names.length; }
        }

        /* The mode in which we set every LED ourselves, if there is one */
        public int find_per_led_mode () {
            int fallback = -1;
            for (int i = 0; i < modes.length; i++) {
                if ((modes[i].flags & MODE_HAS_PER_LED_COLOR) == 0) {
                    continue;
                }

                if (modes[i].name == "Direct") {
                    return i;
                }

                if (fallback < 0) {
                    fallback = i;
                }
            }

            return fallback;
        }

        public int find_mode (string mode_name) {
            for (int i = 0; i < modes.length; i++) {
                if (modes[i].name == mode_name) {
                    return i;
                }
            }

            return -1;
        }
    }
}
