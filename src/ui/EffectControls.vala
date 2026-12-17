/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Effect, colours, brightness and speed, for one device or several */
public class Lighting.EffectControls : Gtk.Box {
    /* Settings to change, as the service takes them */
    public signal void change (Json.Object values);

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

        music_note = new Gtk.Label (_("Follows whatever this computer is playing. Shows the color alone when it is quiet.")) {
            wrap = true,
            xalign = 0
        };
        music_note.add_css_class (Granite.CssClass.DIM);
        append (music_note);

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
