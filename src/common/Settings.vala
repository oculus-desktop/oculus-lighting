/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Lighting {
    public const string EFFECT_SOLID = "solid";
    public const string EFFECT_BREATHING = "breathing";
    public const string EFFECT_COLOR_CYCLE = "color-cycle";
    public const string EFFECT_RAINBOW = "rainbow";
    public const string EFFECT_GRADIENT = "gradient";
    public const string EFFECT_TWINKLE = "twinkle";
    public const string EFFECT_SPECTRUM = "spectrum";
    public const string EFFECT_BEAT = "beat";
    public const string EFFECT_LEVEL = "level";
    public const string EFFECT_REACTIVE = "reactive";
    public const string EFFECT_RAINBOW_PULSE = "rainbow-pulse";
    /* "hardware:Wave": a mode the device runs by itself */
    public const string HARDWARE_PREFIX = "hardware:";

    public const string[] SOFTWARE_EFFECTS = {
        EFFECT_BREATHING, EFFECT_COLOR_CYCLE, EFFECT_RAINBOW, EFFECT_GRADIENT, EFFECT_TWINKLE,
        EFFECT_SPECTRUM, EFFECT_BEAT, EFFECT_LEVEL, EFFECT_REACTIVE, EFFECT_RAINBOW_PULSE
    };

    public bool is_music_effect (string effect) {
        return effect == EFFECT_SPECTRUM || effect == EFFECT_BEAT || effect == EFFECT_LEVEL || effect == EFFECT_REACTIVE
            || effect == EFFECT_RAINBOW_PULSE;
    }

    public bool is_animated (string effect) {
        return effect in SOFTWARE_EFFECTS;
    }

    public class ZoneSettings : Object {
        /* Null: the device's */
        public string? effect;
        public string? color;
        /* Null: the device's, unless this zone has a color of its own. "" is no scheme. */
        public string? palette;
    }

    /* What the user chose for one device. A device with none is left as its maker set it. */
    public class DeviceSettings : Object {
        public bool on = true;
        public string effect = EFFECT_SOLID;
        public uint32 color = Colors.rgb (255, 255, 255);
        public uint32 color2 = Colors.rgb (0, 0, 255);
        /* A color scheme ("sunset", "custom:#ff0000,#0000ff") spread along each strip, or "" for the single color */
        public string palette = "";
        public uint brightness = 100;
        public uint speed = 50;
        /* How strongly the lights answer the music, 0 to 100 */
        public uint sensitivity = 60;
        public HashTable<uint, ZoneSettings> zones = new HashTable<uint, ZoneSettings> (direct_hash, direct_equal);
        /* LED index to colour */
        public HashTable<uint, uint32> leds = new HashTable<uint, uint32> (direct_hash, direct_equal);
        /* Zone index to the number of LEDs on a header whose length we can't detect */
        public HashTable<uint, uint> sizes = new HashTable<uint, uint> (direct_hash, direct_equal);

        public string effect_for_zone (uint zone) {
            var own = zones[zone];
            return own != null && own.effect != null ? own.effect : effect;
        }

        /* The scheme a zone shows: its own, or the device's unless the zone was given a plain color */
        public string palette_for_zone (uint zone) {
            var own = zones[zone];
            if (own != null && own.palette != null) {
                return own.palette;
            }

            return own != null && own.color != null ? "" : palette;
        }

        public bool animated {
            get {
                if (!on || effect.has_prefix (HARDWARE_PREFIX)) {
                    return false;
                }

                bool result = is_animated (effect);
                zones.foreach ((index, zone) => {
                    result = result || (zone.effect != null && is_animated (zone.effect));
                });
                return result;
            }
        }

        public bool wants_audio {
            get {
                if (!on || effect.has_prefix (HARDWARE_PREFIX)) {
                    return false;
                }

                bool result = is_music_effect (effect);
                zones.foreach ((index, zone) => {
                    result = result || (zone.effect != null && is_music_effect (zone.effect));
                });
                return result;
            }
        }

        /* Changes only what @object names, so a client can send one setting. "zones", "leds" and "sizes" are merged
         * entry by entry; a null entry removes it. Values that make no sense are ignored. */
        public void merge (Json.Object object) {
            if (object.has_member ("on")) {
                on = object.get_boolean_member_with_default ("on", on);
            }

            var new_effect = object.get_string_member_with_default ("effect", effect);
            if (new_effect == EFFECT_SOLID || is_animated (new_effect)
                || (new_effect.has_prefix (HARDWARE_PREFIX) && new_effect.length < 128)) {
                effect = new_effect;
                if (object.has_member ("effect")) {
                    // One effect for the whole device replaces what zones had of their own
                    zones.foreach ((index, zone) => { zone.effect = null; });
                }
            }

            if (object.has_member ("color")) {
                color = Colors.from_hex (object.get_string_member_with_default ("color", ""), color);
                // Likewise a colour for the whole device
                zones.foreach ((index, zone) => { zone.color = null; zone.palette = null; });
                leds.remove_all ();
            }

            if (object.has_member ("palette")) {
                var wanted = object.get_string_member_with_default ("palette", "?");
                if (Palettes.is_valid (wanted)) {
                    palette = wanted;
                    zones.foreach ((index, zone) => { zone.palette = null; });
                }
            } else if (object.has_member ("color")) {
                // Choosing one color replaces the scheme
                palette = "";
            }

            color2 = Colors.from_hex (object.get_string_member_with_default ("color2", ""), color2);
            brightness = (uint) object.get_int_member_with_default ("brightness", brightness).clamp (0, 100);
            speed = (uint) object.get_int_member_with_default ("speed", speed).clamp (0, 100);
            sensitivity = (uint) object.get_int_member_with_default ("sensitivity", sensitivity).clamp (0, 100);

            merge_member (object, "zones", (index, node) => {
                if (node.is_null ()) {
                    zones.remove (index);
                    return;
                }

                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    return;
                }

                var zone_object = node.get_object ();
                var zone = zones[index] ?? new ZoneSettings ();
                var zone_effect = zone_object.get_string_member_with_default ("effect", "");
                if (zone_effect == EFFECT_SOLID || is_animated (zone_effect)) {
                    zone.effect = zone_effect;
                }

                var zone_color = zone_object.get_string_member_with_default ("color", "");
                if (zone_color != "") {
                    zone.color = Colors.to_hex (Colors.from_hex (zone_color, color));
                    // A plain color for the zone replaces any scheme it had
                    zone.palette = null;
                }

                var zone_palette = zone_object.get_string_member_with_default ("palette", "?");
                if (Palettes.is_valid (zone_palette)) {
                    zone.palette = zone_palette;
                }

                zones[index] = zone;
            });

            merge_member (object, "leds", (index, node) => {
                if (node.is_null ()) {
                    leds.remove (index);
                } else if (node.get_value_type () == typeof (string)) {
                    leds[index] = Colors.from_hex (node.get_string (), color);
                }
            });

            merge_member (object, "sizes", (index, node) => {
                if (node.get_value_type () == typeof (int64)) {
                    sizes[index] = (uint) node.get_int ().clamp (0, 1024);
                }
            });
        }

        private delegate void Entry (uint index, Json.Node node);

        private static void merge_member (Json.Object object, string member, Entry apply) {
            if (!object.has_member (member) || object.get_member (member).get_node_type () != Json.NodeType.OBJECT) {
                return;
            }

            var entries = object.get_object_member (member);
            foreach (unowned string name in entries.get_members ()) {
                uint64 index;
                if (uint64.try_parse (name, out index) && index < 4096) {
                    apply ((uint) index, entries.get_member (name));
                }
            }
        }

        public Json.Object to_json () {
            var object = new Json.Object ();
            object.set_boolean_member ("on", on);
            object.set_string_member ("effect", effect);
            object.set_string_member ("color", Colors.to_hex (color));
            object.set_string_member ("color2", Colors.to_hex (color2));
            object.set_string_member ("palette", palette);
            object.set_int_member ("brightness", brightness);
            object.set_int_member ("speed", speed);
            object.set_int_member ("sensitivity", sensitivity);

            var zone_object = new Json.Object ();
            zones.foreach ((index, zone) => {
                var entry = new Json.Object ();
                if (zone.effect != null) {
                    entry.set_string_member ("effect", zone.effect);
                }

                if (zone.color != null) {
                    entry.set_string_member ("color", zone.color);
                }

                if (zone.palette != null) {
                    entry.set_string_member ("palette", zone.palette);
                }

                zone_object.set_object_member (index.to_string (), entry);
            });
            object.set_object_member ("zones", zone_object);

            var led_object = new Json.Object ();
            leds.foreach ((index, led) => led_object.set_string_member (index.to_string (), Colors.to_hex (led)));
            object.set_object_member ("leds", led_object);

            var size_object = new Json.Object ();
            sizes.foreach ((index, size) => size_object.set_int_member (index.to_string (), size));
            object.set_object_member ("sizes", size_object);

            return object;
        }
    }

    public string json_to_string (Json.Object object) {
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (object);
        return Json.to_string (node, false);
    }

    /* Null if @text isn't a JSON object */
    public Json.Object? json_parse_object (string text) {
        try {
            var node = Json.from_string (text);
            return node != null && node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : null;
        } catch (Error e) {
            return null;
        }
    }
}
