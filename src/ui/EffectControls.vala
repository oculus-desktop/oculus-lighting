/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Effect, colours, brightness and speed, for one device or several */
public class Lighting.EffectControls : Gtk.Box {
    /* Settings to change, as the service takes them */
    public signal void change (Json.Object values);
    /* How late the lights follow the audio (ms) and how hard it drives them (0 to 100). For the whole computer. */
    public signal void audio_tuned (int delay_ms, int gain);
    /* What the music effects should listen to: a node name, or "" for the default output. For the whole computer. */
    public signal void audio_source_picked (string id);

    private Gtk.DropDown effect_dropdown;
    private Gtk.StringList effect_names;
    private string[] effect_ids = {};
    private Gtk.Box color_box;
    private Gtk.Box color2_box;
    private Gtk.Box palette_box;
    private Gtk.Box brightness_box;
    private Gtk.Box speed_box;
    private Gtk.Box sensitivity_box;
    private Gtk.Label music_note;
    private Gtk.Box audio_box;
    private Gtk.DropDown audio_dropdown;
    private Gtk.StringList audio_names;
    private string[] audio_ids = {};
    private bool audio_supported = false;
    private Gtk.Scale delay_scale;
    private Gtk.Scale gain_scale;
    private Gtk.Label delay_label;
    private Gtk.Box tuning_box;
    private Gtk.Box meter;
    private Gtk.LevelBar[] bars = {};
    private uint meter_source = 0;
    /* Returns the loudness of each band now, for the meter */
    public delegate double[] LevelsFunc ();
    public LevelsFunc? levels_func;
    private ColorRow color_row;
    private ColorRow color2_row;
    private PaletteRow palette_row;
    /* The scheme in use ("" for the single color) and whether this device can show one */
    private string palette_value = "";
    private bool can_palette = false;
    private Gtk.Scale brightness_scale;
    private Gtk.Scale speed_scale;
    private Gtk.Scale sensitivity_scale;
    private bool loading = false;

    /* For one zone of a device: only the effect and its color can differ from the rest */
    public bool zone_only { get; set; }

    /* The service can take color schemes */
    public bool schemes { get; set; }

    construct {
        orientation = VERTICAL;
        spacing = 18;

        effect_names = new Gtk.StringList (null);
        effect_dropdown = new Gtk.DropDown (effect_names, null) {
            halign = START
        };
        append (section (_("Effect"), effect_dropdown));

        music_note = new Gtk.Label (_("Follows the audio chosen below. Shows the color alone when it is quiet.")) {
            wrap = true,
            xalign = 0
        };
        music_note.add_css_class (Granite.CssClass.DIM);
        append (music_note);

        audio_names = new Gtk.StringList (null);
        audio_dropdown = new Gtk.DropDown (audio_names, null) {
            halign = START
        };
        audio_box = section (_("Listen To"), audio_dropdown);
        append (audio_box);

        delay_scale = new Gtk.Scale.with_range (HORIZONTAL, 0, LevelQueue.MAX_DELAY_MS, 10) {
            hexpand = true,
            draw_value = false
        };
        delay_scale.add_mark (0, Gtk.PositionType.BOTTOM, _("In time"));
        delay_label = new Gtk.Label ("") {
            xalign = 0
        };
        delay_label.add_css_class (Granite.CssClass.DIM);
        gain_scale = percent_scale ();
        gain_scale.add_mark (50, Gtk.PositionType.BOTTOM, _("As heard"));
        var delay_note = new Gtk.Label (_("Make the lights wait if the sound comes out later, as from Bluetooth speakers or another computer.")) {
            wrap = true,
            xalign = 0
        };
        delay_note.add_css_class (Granite.CssClass.DIM);
        meter = new Gtk.Box (HORIZONTAL, 3) {
            homogeneous = true,
            height_request = 48
        };
        for (int i = 0; i < 16; i++) {
            var bar = new Gtk.LevelBar.for_interval (0, 1) {
                orientation = VERTICAL,
                inverted = true,
                hexpand = true
            };
            bars += bar;
            meter.append (bar);
        }

        tuning_box = new Gtk.Box (VERTICAL, 6);
        tuning_box.append (new Granite.HeaderLabel (_("Light Delay")));
        tuning_box.append (delay_scale);
        tuning_box.append (delay_label);
        tuning_box.append (delay_note);
        tuning_box.append (new Granite.HeaderLabel (_("Music Level")));
        tuning_box.append (gain_scale);
        tuning_box.append (meter);
        append (tuning_box);

        color_row = new ColorRow ();
        color_box = section (_("Color"), color_row);
        append (color_box);

        palette_row = new PaletteRow ();
        palette_box = section (_("Color Scheme"), palette_row);
        append (palette_box);

        color2_row = new ColorRow ();
        color2_box = section (_("Second Color"), color2_row);
        append (color2_box);

        brightness_scale = percent_scale ();
        brightness_box = section (_("Brightness"), brightness_scale);
        append (brightness_box);

        speed_scale = percent_scale ();
        speed_box = section (_("Speed"), speed_scale);
        append (speed_box);

        sensitivity_scale = percent_scale ();
        sensitivity_box = section (_("Sensitivity"), sensitivity_scale);
        append (sensitivity_box);

        effect_dropdown.notify["selected"].connect (() => {
            var id = selected_effect ();
            show_for (id);
            if (!loading && id != null) {
                send_string ("effect", id);
            }
        });
        delay_scale.value_changed.connect (() => {
            delay_label.label = _("%d ms").printf ((int) delay_scale.get_value ());
            if (!loading) {
                audio_tuned ((int) delay_scale.get_value (), (int) gain_scale.get_value ());
            }
        });
        gain_scale.value_changed.connect (() => {
            if (!loading) {
                audio_tuned ((int) delay_scale.get_value (), (int) gain_scale.get_value ());
            }
        });
        map.connect (() => {
            if (meter_source == 0) {
                meter_source = Timeout.add (100, () => {
                    update_meter ();
                    return Source.CONTINUE;
                });
            }
        });
        unmap.connect (() => {
            if (meter_source != 0) {
                Source.remove (meter_source);
                meter_source = 0;
            }
        });
        audio_dropdown.notify["selected"].connect (() => {
            var index = audio_dropdown.selected;
            if (!loading && index < audio_ids.length) {
                audio_source_picked (audio_ids[index]);
            }
        });
        color_row.picked.connect ((color) => send_string ("color", Colors.to_hex (color)));
        palette_row.picked.connect ((palette) => send_string ("palette", palette));
        color2_row.picked.connect ((color) => send_string ("color2", Colors.to_hex (color)));
        brightness_scale.value_changed.connect (() => send_int ("brightness", (int) brightness_scale.get_value ()));
        speed_scale.value_changed.connect (() => send_int ("speed", (int) speed_scale.get_value ()));
        sensitivity_scale.value_changed.connect (() => send_int ("sensitivity", (int) sensitivity_scale.get_value ()));
    }

    private static Gtk.Box section (string title, Gtk.Widget widget) {
        var header = new Granite.HeaderLabel (title) {
            mnemonic_widget = widget
        };
        var box = new Gtk.Box (VERTICAL, 6);
        box.append (header);
        box.append (widget);
        return box;
    }

    private static Gtk.Scale percent_scale () {
        var scale = new Gtk.Scale.with_range (HORIZONTAL, 0, 100, 5) {
            hexpand = true,
            draw_value = false
        };
        return scale;
    }

    private void send_string (string name, string value) {
        if (!loading) {
            var object = new Json.Object ();
            object.set_string_member (name, value);
            // Choosing a color turns the lights on
            object.set_boolean_member ("on", true);
            change (object);
        }
    }

    private void send_int (string name, int value) {
        if (!loading) {
            var object = new Json.Object ();
            object.set_int_member (name, value);
            change (object);
        }
    }

    private unowned string? selected_effect () {
        var index = effect_dropdown.selected;
        return index < effect_ids.length ? effect_ids[index] : null;
    }

    private void show_for (string? id) {
        if (id == null) {
            return;
        }

        var hardware = id.has_prefix (HARDWARE_PREFIX);
        color_box.visible = id != EFFECT_RAINBOW && id != EFFECT_COLOR_CYCLE && id != EFFECT_REACTIVE
            && id != EFFECT_RAINBOW_PULSE;
        palette_box.visible = can_palette && id != EFFECT_RAINBOW && id != EFFECT_COLOR_CYCLE
            && id != EFFECT_RAINBOW_PULSE && !hardware;
        // A scheme brings all its own colors
        color2_box.visible = !zone_only && palette_value == ""
            && (id == EFFECT_GRADIENT || id == EFFECT_SPECTRUM || id == EFFECT_LEVEL);
        brightness_box.visible = !zone_only;
        speed_box.visible = !zone_only
            && (hardware || id == EFFECT_RAINBOW_PULSE || (is_animated (id) && !is_music_effect (id)));
        music_note.visible = is_music_effect (id);
        sensitivity_box.visible = !zone_only && is_music_effect (id);
        audio_box.visible = audio_supported && !zone_only && is_music_effect (id);
        tuning_box.visible = audio_box.visible;
    }

    private void update_meter () {
        if (!tuning_box.visible || levels_func == null) {
            return;
        }

        var levels = levels_func ();
        for (int i = 0; i < bars.length; i++) {
            bars[i].value = i < levels.length ? levels[i] : 0;
        }
    }

    /* The delay and gain the service has now */
    public void load_tuning (int delay_ms, int gain) {
        loading = true;
        delay_scale.set_value (delay_ms);
        gain_scale.set_value (gain);
        loading = false;
    }

    public static string audio_source_label (AudioSource source) {
        switch (source.kind) {
            case KIND_MONITOR: return _("What Is Playing on %s").printf (source.name);
            case KIND_APP: return _("Only %s").printf (source.name);
            case KIND_REMOTE: return _("%s (Another Computer)").printf (source.name);
            default: return _("Input: %s").printf (source.name);
        }
    }

    /* Shows what the music effects listen to and what else they could. @supported: the service can choose. */
    public void load_audio (bool supported, string chosen, GenericArray<AudioSource> sources) {
        loading = true;
        audio_supported = supported;

        var ids = new string[] { "" };
        var labels = new string[] { _("What Is Playing on This Computer") };
        foreach (var source in sources) {
            ids += source.id;
            labels += audio_source_label (source);
        }

        // A choice that is not there now (a computer that went away) stays visible, so it is not changed by accident
        if (chosen != "" && AudioSources.find (sources, chosen) == null) {
            ids += chosen;
            labels += _("%s (Not Available)").printf (chosen);
        }

        if (string.joinv ("\n", ids) != string.joinv ("\n", audio_ids) || string.joinv ("\n", labels) != string.joinv ("\n", labels_shown ())) {
            audio_ids = ids;
            string[] terminated = labels;
            terminated += null;
            audio_names.splice (0, audio_names.n_items, terminated);
        }

        uint selected = 0;
        for (uint i = 0; i < audio_ids.length; i++) {
            if (audio_ids[i] == chosen) {
                selected = i;
            }
        }

        audio_dropdown.selected = selected;
        var id = selected_effect ();
        audio_box.visible = audio_supported && !zone_only && id != null && is_music_effect (id);
        tuning_box.visible = audio_box.visible;
        loading = false;
    }

    private string[] labels_shown () {
        string[] shown = {};
        for (uint i = 0; i < audio_names.n_items; i++) {
            shown += audio_names.get_string (i);
        }

        return shown;
    }

    public static string effect_label (string id) {
        switch (id) {
            case EFFECT_SOLID: return _("Solid Color");
            case EFFECT_BREATHING: return _("Breathing");
            case EFFECT_COLOR_CYCLE: return _("Color Cycle");
            case EFFECT_RAINBOW: return _("Rainbow Wave");
            case EFFECT_GRADIENT: return _("Gradient Sweep");
            case EFFECT_TWINKLE: return _("Twinkle");
            case EFFECT_SPECTRUM: return _("Music: Spectrum");
            case EFFECT_BEAT: return _("Music: Beat Pulse");
            case EFFECT_LEVEL: return _("Music: Level Meter");
            case EFFECT_REACTIVE: return _("Music: Color Pulse");
            case EFFECT_RAINBOW_PULSE: return _("Music: Rainbow Pulse");
            default: return _("%s (built into the device)").printf (id.substring (HARDWARE_PREFIX.length));
        }
    }

    /* Shows what @devices have now. The device's own effects are offered for one device only. */
    public void load (GenericArray<DeviceInfo> devices) {
        loading = true;

        bool effects = false;
        DeviceSettings? current = null;
        foreach (unowned var info in devices) {
            effects = effects || info.effects;
            if (current == null) {
                current = info.settings;
            }
        }

        string[] ids = { EFFECT_SOLID };
        if (effects) {
            foreach (unowned string id in SOFTWARE_EFFECTS) {
                ids += id;
            }
        }

        if (devices.length == 1) {
            foreach (unowned string mode in devices[0].hardware_modes) {
                ids += HARDWARE_PREFIX + mode;
            }
        }

        if (string.joinv ("\n", ids) != string.joinv ("\n", effect_ids)) {
            var labels = new string[ids.length];
            for (int i = 0; i < ids.length; i++) {
                labels[i] = effect_label (ids[i]);
            }

            effect_ids = ids;
            string[] terminated = labels;
            terminated += null;
            effect_names.splice (0, effect_names.n_items, terminated);
        }

        var settings = current ?? new DeviceSettings ();
        uint selected = 0;
        for (uint i = 0; i < effect_ids.length; i++) {
            if (effect_ids[i] == settings.effect) {
                selected = i;
            }
        }

        can_palette = effects && schemes;
        palette_value = settings.palette;
        palette_row.value = settings.palette;
        effect_dropdown.selected = selected;
        show_for (effect_ids[selected]);
        color_row.value = settings.color;
        color2_row.value = settings.color2;
        brightness_scale.set_value (settings.brightness);
        speed_scale.set_value (settings.speed);
        sensitivity_scale.set_value (settings.sensitivity);

        loading = false;
    }
}
