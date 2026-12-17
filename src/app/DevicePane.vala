/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The right side: a drawing of the lights and what they should do */
public class Lighting.DevicePane : Gtk.Box {
    public Client client { get; construct; }

    private GenericArray<DeviceInfo> devices = new GenericArray<DeviceInfo> ();
    /* -1 while the whole device is being set */
    private int zone = -1;
    private string shown = "";
    private bool loading = false;

    private Gtk.Label title_label;
    private Gtk.Switch on_switch;
    private Gtk.Box zone_box;
    private DeviceCanvas canvas;
    private Gtk.Box canvas_box;
    private Gtk.Box paint_box;
    private Granite.HeaderLabel paint_header;
    private ColorRow paint_row;
    private EffectControls controls;
    private Gtk.Box size_box;
    private Gtk.SpinButton size_spin;
    private Gtk.Button find_button;
    private Gtk.Label setup_hint;

    public DevicePane (Client client) {
        Object (client: client);
    }

    construct {
        orientation = VERTICAL;

        title_label = new Gtk.Label ("") {
            ellipsize = END
        };
        title_label.add_css_class (Granite.STYLE_CLASS_TITLE_LABEL);
        on_switch = new Gtk.Switch () {
            valign = CENTER,
            tooltip_text = _("Lights on")
        };
        on_switch.update_property (Gtk.AccessibleProperty.LABEL, _("Lights on"), -1);

        var header = new Gtk.HeaderBar () {
            title_widget = title_label,
            show_title_buttons = false
        };
        header.add_css_class (Granite.STYLE_CLASS_FLAT);
        header.pack_end (new Gtk.WindowControls (END));
        header.pack_end (on_switch);
        append (header);

        zone_box = new Gtk.Box (HORIZONTAL, 0) {
            halign = CENTER
        };
        zone_box.add_css_class (Granite.STYLE_CLASS_LINKED);

        canvas = new DeviceCanvas ();

        var hint = new Gtk.Label (_("Click or drag over lights to paint them. Hold Ctrl to add to the selection.")) {
            wrap = true,
            justify = CENTER
        };
        hint.add_css_class (Granite.CssClass.DIM);

        canvas_box = new Gtk.Box (VERTICAL, 12);
        canvas_box.append (zone_box);
        canvas_box.append (canvas);
        canvas_box.append (hint);

        paint_row = new ColorRow ();
        paint_header = new Granite.HeaderLabel ("") {
            mnemonic_widget = paint_row
        };
        var clear = new Gtk.Button.with_label (_("Remove Paint")) {
            halign = START
        };
        paint_box = new Gtk.Box (VERTICAL, 6);
        paint_box.append (paint_header);
        paint_box.append (paint_row);
        paint_box.append (clear);

        controls = new EffectControls ();

        size_spin = new Gtk.SpinButton.with_range (0, 1024, 1) {
            halign = START
        };
        var size_header = new Granite.HeaderLabel (_("Number of Lights")) {
            secondary_text = _("How many are on the strip or fan plugged in here"),
            mnemonic_widget = size_spin
        };
        find_button = new Gtk.Button.with_label (_("Find the End…")) {
            tooltip_text = _("Walk a light along the strip to count how many there are")
        };
        var size_row = new Gtk.Box (HORIZONTAL, 12);
        size_row.append (size_spin);
        size_row.append (find_button);
        size_box = new Gtk.Box (VERTICAL, 6);
        size_box.append (size_header);
        size_box.append (size_row);

        setup_hint = new Gtk.Label (_("Set the number of lights on this strip or fan to choose an effect for it. If you do not know it, “Find the End” will count them.")) {
            wrap = true,
            xalign = 0
        };
        setup_hint.add_css_class (Granite.CssClass.DIM);

        var content = new Gtk.Box (VERTICAL, 24) {
            margin_start = 12,
            margin_end = 12,
            margin_bottom = 24
        };
        content.append (canvas_box);
        content.append (paint_box);
        content.append (setup_hint);
        content.append (controls);
        content.append (size_box);

        append (new Gtk.ScrolledWindow () {
            child = new Adw.Clamp () {
                child = content,
                maximum_size = 800
            },
            hscrollbar_policy = NEVER,
            vexpand = true
        });

        on_switch.notify["active"].connect (() => {
            if (!loading) {
                var values = new Json.Object ();
                values.set_boolean_member ("on", on_switch.active);
                client.change (keys (), values);
            }
        });
        controls.change.connect (apply);
        controls.audio_source_picked.connect ((id) => client.choose_audio_source.begin (id));
        controls.audio_tuned.connect ((delay, gain) => client.tune_audio.begin (delay, gain));
        controls.levels_func = () => {
            return client.audio_levels ();
        };
        canvas.selection_changed.connect (() => refresh ());
        paint_row.picked.connect ((color) => paint (Colors.to_hex (color)));
        clear.clicked.connect (() => paint (null));
        find_button.clicked.connect (() => {
            if (devices.length == 1 && zone >= 0 && get_root () is Gtk.Window) {
                var dialog = new FindEndDialog ((Gtk.Window) get_root (), client, devices[0], zone);
                dialog.present ();
            }
        });
        size_spin.value_changed.connect (() => {
            if (!loading && zone >= 0) {
                var sizes = new Json.Object ();
                sizes.set_int_member (zone.to_string (), (int) size_spin.value);
                var values = new Json.Object ();
                values.set_object_member ("sizes", sizes);
                client.change (keys (), values);
            }
        });
    }

    private string[] keys () {
        string[] result = {};
        foreach (unowned var info in devices) {
            result += info.key;
        }

        return result;
    }

    public void show_devices (GenericArray<DeviceInfo> selected) {
        devices = selected;
        var now = string.joinv (",", keys ());
        if (now != shown) {
            shown = now;
            zone = -1;
            canvas.clear_selection ();
            build_zones ();
        } else if (devices.length == 1 && count_zone_buttons () != devices[0].device.zones.length + 1
                   && devices[0].device.zones.length > 1) {
            build_zones ();
        }

        refresh ();
    }

    private uint count_zone_buttons () {
        uint count = 0;
        for (var child = zone_box.get_first_child (); child != null; child = child.get_next_sibling ()) {
            count++;
        }

        return count;
    }

    private void build_zones () {
        while (zone_box.get_first_child () != null) {
            zone_box.remove (zone_box.get_first_child ());
        }

        if (devices.length != 1 || devices[0].device.zones.length < 2) {
            return;
        }

        var whole = new Gtk.ToggleButton.with_label (_("Whole Device")) {
            active = true
        };
        whole.toggled.connect (() => {
            if (whole.active) {
                select_zone (-1);
            }
        });
        zone_box.append (whole);

        for (int i = 0; i < devices[0].device.zones.length; i++) {
            var index = i;
            var button = new Gtk.ToggleButton.with_label (devices[0].device.zones[i].name) {
                group = whole
            };
            button.toggled.connect (() => {
                if (button.active) {
                    select_zone (index);
                }
            });
            zone_box.append (button);
        }
    }

    private void select_zone (int index) {
        zone = index;
        canvas.clear_selection ();
        refresh ();
    }

    private void refresh () {
        if (devices.length == 0) {
            title_label.label = _("Select a Device");
            on_switch.visible = false;
            canvas_box.visible = false;
            paint_box.visible = false;
            controls.visible = false;
            size_box.visible = false;
            setup_hint.visible = false;
            return;
        }

        loading = true;
        var single = devices.length == 1 ? devices[0] : null;
        title_label.label = single != null
            ? single.device.name
            : ngettext ("%d Device", "%d Devices", devices.length).printf (devices.length);

        bool on = false;
        foreach (unowned var info in devices) {
            on = on || info.settings == null || info.settings.on;
        }

        on_switch.visible = true;
        on_switch.active = on;
        controls.visible = true;
        controls.sensitive = on;
        controls.schemes = client.api_version >= 2;

        // Keys can only be painted on one device at a time, and one whose LEDs we can set
        var paintable = single != null && single.effects;
        canvas_box.visible = single != null && single.device.led_count > 0 || paintable;
        canvas_box.sensitive = on;
        canvas.set_info (single, zone);

        var painted = canvas.selected ();
        paint_box.visible = paintable && painted.length > 0;
        if (painted.length > 0 && paintable) {
            paint_header.label = painted.length == 1
                ? single.device.led_names[painted[0]]
                : ngettext ("%d Light", "%d Lights", painted.length).printf (painted.length);
            var settings = single.settings ?? new DeviceSettings ();
            paint_row.value = Effects.base_color (settings, 0, painted[0]);
            controls.visible = false;
        }

        size_box.visible = false;
        setup_hint.visible = false;
        if (single != null && zone >= 0 && zone < single.device.zones.length) {
            var info = single.device.zones[zone];
            bool unset = false;
            if (info.resizable) {
                size_box.visible = painted.length == 0;
                size_spin.set_range (info.leds_min, info.leds_max);
                // What was asked for, not what the server reports yet: it takes a moment to catch up, and showing the
                // old count meant every click started again from it
                var chosen = single.settings != null && single.settings.sizes.contains ((uint) zone);
                var asked = chosen ? single.settings.sizes.lookup ((uint) zone) : 0;
                var size = chosen ? asked.clamp (info.leds_min, info.leds_max) : info.leds_count;
                size_spin.value = size;
                // A header cannot count what is plugged into it, so until it is told there is nothing to show effects on
                unset = single.zone_unset ((uint) zone);
                setup_hint.visible = unset && painted.length == 0;
            }

            controls.zone_only = true;
            var whole = single.settings ?? new DeviceSettings ();
            var part = new DeviceInfo ();
            part.effects = single.effects;
            part.settings = new DeviceSettings ();
            part.settings.effect = whole.effect_for_zone (zone);
            part.settings.color = Effects.base_color (whole, zone, uint.MAX);
            part.settings.palette = whole.palette_for_zone (zone);
            var parts = new GenericArray<DeviceInfo> ();
            parts.add (part);
            controls.load (parts);
            if (unset) {
                controls.visible = false;
            }
        } else {
            controls.zone_only = false;
            controls.load (devices);
            controls.load_audio (client.api_version >= 3, client.audio_source, client.audio_sources);
            controls.load_tuning (client.audio_delay, client.audio_gain);
        }

        loading = false;
    }

    /* A change from the controls, for the whole device or the zone that is selected */
    private void apply (Json.Object values) {
        if (zone < 0) {
            client.change (keys (), values);
            return;
        }

        var part = new Json.Object ();
        foreach (unowned string name in new string[] { "effect", "color", "palette" }) {
            if (values.has_member (name)) {
                part.set_member (name, values.get_member (name).copy ());
            }
        }

        var zones = new Json.Object ();
        zones.set_object_member (zone.to_string (), part);
        var change = new Json.Object ();
        change.set_boolean_member ("on", true);
        change.set_object_member ("zones", zones);
        client.change (keys (), change);
    }

    /* Null removes the paint */
    private void paint (string? color) {
        if (loading || devices.length != 1) {
            return;
        }

        var leds = new Json.Object ();
        foreach (var led in canvas.selected ()) {
            if (color != null) {
                leds.set_string_member (led.to_string (), color);
            } else {
                leds.set_null_member (led.to_string ());
            }
        }

        var values = new Json.Object ();
        if (color != null) {
            values.set_boolean_member ("on", true);
            // These effects pick their own colors, so paint would not show
            var effect = devices[0].settings != null ? devices[0].settings.effect : EFFECT_SOLID;
            if (effect == EFFECT_RAINBOW || effect == EFFECT_COLOR_CYCLE || effect == EFFECT_RAINBOW_PULSE
                || effect.has_prefix (HARDWARE_PREFIX)) {
                values.set_string_member ("effect", EFFECT_SOLID);
            }
        }

        values.set_object_member ("leds", leds);
        client.change (keys (), values);
    }
}
