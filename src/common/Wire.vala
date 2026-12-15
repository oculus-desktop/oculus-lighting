/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The JSON that GetDevices returns, both ways */
namespace Lighting.Wire {
    public Json.Object device_to_json (Device device, DeviceSettings? settings) {
        var object = new Json.Object ();
        object.set_string_member ("key", device.key);
        object.set_string_member ("name", device.name);
        object.set_string_member ("vendor", device.vendor);
        object.set_int_member ("kind", device.kind);
        object.set_boolean_member ("smbus", device.on_smbus);
        object.set_boolean_member ("effects", device.find_per_led_mode () >= 0);

        var modes = new Json.Array ();
        var per_led = device.find_per_led_mode ();
        for (int i = 0; i < device.modes.length; i++) {
            var mode = device.modes[i];
            // The modes we drive ourselves are not effects to offer
            if (i == per_led || mode.name == "Direct" || mode.name == "Custom" || mode.name == "Static"
                || mode.name == "Off") {
                continue;
            }

            var entry = new Json.Object ();
            entry.set_string_member ("name", mode.name);
            entry.set_boolean_member ("color", mode.color_mode == COLORS_MODE_SPECIFIC);
            entry.set_boolean_member ("speed", (mode.flags & MODE_HAS_SPEED) != 0);
            modes.add_object_element (entry);
        }

        object.set_array_member ("modes", modes);

        var zones = new Json.Array ();
        foreach (unowned var zone in device.zones) {
            var entry = new Json.Object ();
            entry.set_string_member ("name", zone.name);
            entry.set_int_member ("count", zone.leds_count);
            entry.set_int_member ("min", zone.leds_min);
            entry.set_int_member ("max", zone.leds_max);
            entry.set_int_member ("width", zone.matrix_width);
            var matrix = new Json.Array ();
            foreach (var cell in zone.matrix) {
                matrix.add_int_element (cell == uint32.MAX ? -1 : (int64) cell);
            }

            entry.set_array_member ("matrix", matrix);
            zones.add_object_element (entry);
        }

        object.set_array_member ("zones", zones);

        var leds = new Json.Array ();
        foreach (unowned string name in device.led_names) {
            leds.add_string_element (name);
        }

        object.set_array_member ("leds", leds);

        if (settings != null) {
            object.set_object_member ("settings", settings.to_json ());
        }

        return object;
    }
}
