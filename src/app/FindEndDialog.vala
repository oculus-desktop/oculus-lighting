/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* A header cannot tell how many lights are on it, so this walks one white light along a long stretch of it: the light
 * vanishes after the last real one, and the person says when it is on that one. */
public class Lighting.FindEndDialog : Gtk.Window {
    private const uint PROBE_LIGHTS = 64;
    private const uint STEP_MS = 300;

    private Client client;
    private string key;
    private uint zone;
    /* What the device had before we started, put back when we are done */
    private Json.Object snapshot;
    private uint before;
    /* Index of the zone's first light among all of the device's */
    private uint start = 0;
    private uint probe;
    private uint position = 1;
    private int lit = -1;
    private bool ready = false;
    private bool finished = false;
    private uint auto_source = 0;
    private ulong updated_id = 0;

    private Gtk.Label where_label;
    private Gtk.Button back_button;
    private Gtk.Button next_button;
    private Gtk.ToggleButton play_button;
    private Gtk.Button done_button;

    public signal void chosen (uint count);

    public FindEndDialog (Gtk.Window parent, Client client, DeviceInfo info, uint zone) {
        Object (transient_for: parent, modal: true, title: _("Find the End"), resizable: false);
        this.client = client;
        this.key = info.key;
        this.zone = zone;

        var settings = info.settings ?? new DeviceSettings ();
        snapshot = settings.to_json ();
        for (uint i = 0; i < zone; i++) {
            start += info.device.zones[i].leds_count;
        }

        var part = info.device.zones[zone];
        probe = uint.min (PROBE_LIGHTS, part.leds_max);
        before = settings.sizes.contains (zone) ? settings.sizes[zone] : part.leds_count;

        var intro = new Gtk.Label (_("One white light will travel along the strip. Press Next until it is on the last light of your fan or strip, then choose “This Is the Last One”. If it disappears, press Back.")) {
            wrap = true,
            max_width_chars = 44,
            xalign = 0
        };

        where_label = new Gtk.Label ("") {
            halign = CENTER
        };
        where_label.add_css_class (Granite.STYLE_CLASS_TITLE_LABEL);

        back_button = new Gtk.Button.with_label (_("Back"));
        next_button = new Gtk.Button.with_label (_("Next"));
        play_button = new Gtk.ToggleButton.with_label (_("Play")) {
            tooltip_text = _("Move on by itself")
        };
        var steps = new Gtk.Box (HORIZONTAL, 6) {
            halign = CENTER
        };
        steps.add_css_class (Granite.STYLE_CLASS_LINKED);
        steps.append (back_button);
        steps.append (play_button);
        steps.append (next_button);

        var cancel_button = new Gtk.Button.with_label (_("Cancel"));
        done_button = new Gtk.Button.with_label (_("This Is the Last One"));
        done_button.add_css_class (Granite.STYLE_CLASS_SUGGESTED_ACTION);
        var actions = new Gtk.Box (HORIZONTAL, 6) {
            halign = END
        };
        actions.append (cancel_button);
        actions.append (done_button);

        var box = new Gtk.Box (VERTICAL, 18) {
            margin_top = 18,
            margin_bottom = 18,
            margin_start = 18,
            margin_end = 18
        };
        box.append (intro);
        box.append (where_label);
        box.append (steps);
        box.append (actions);
        child = box;
        default_widget = done_button;

        back_button.clicked.connect (() => move_to (position - 1));
        next_button.clicked.connect (() => move_to (position + 1));
        play_button.toggled.connect (() => {
            if (play_button.active) {
                auto_source = Timeout.add (STEP_MS, () => {
                    move_to (position >= probe ? 1 : position + 1);
                    return Source.CONTINUE;
                });
            } else {
                stop_playing ();
            }
        });
        cancel_button.clicked.connect (() => close ());
        done_button.clicked.connect (() => {
            var count = position;
            finish (count);
            chosen (count);
            close ();
        });
        close_request.connect (() => {
            finish (before);
            return false;
        });
        updated_id = client.updated.connect (check_ready);

        update ();
        begin ();
        check_ready ();
    }

    ~FindEndDialog () {
        stop_playing ();
    }

    private string[] keys () {
        return { key };
    }

    private void begin () {
        // Everything else on the device is left alone: only this strip goes dark, with a size long enough to see its end
        var part = new Json.Object ();
        part.set_string_member ("effect", EFFECT_SOLID);
        part.set_string_member ("color", "#000000");
        var zones = new Json.Object ();
        zones.set_object_member (zone.to_string (), part);
        var sizes = new Json.Object ();
        sizes.set_int_member (zone.to_string (), probe);

        var change = new Json.Object ();
        change.set_boolean_member ("on", true);
        change.set_string_member ("effect", EFFECT_SOLID);
        change.set_object_member ("zones", zones);
        change.set_object_member ("sizes", sizes);
        client.change (keys (), change);
    }

    /* The service takes a moment to lengthen the strip; the light can only be seen once it has */
    private void check_ready () {
        if (ready || finished) {
            return;
        }

        foreach (unowned var info in client.devices) {
            if (info.key == key && zone < info.device.zones.length && info.device.zones[zone].leds_count >= probe) {
                ready = true;
                move_to (1);
                return;
            }
        }
    }

    private void move_to (uint wanted) {
        if (!ready || finished) {
            return;
        }

        position = wanted.clamp (1, probe);
        var leds = new Json.Object ();
        if (lit >= 0) {
            leds.set_null_member (lit.to_string ());
        }

        lit = (int) (start + position - 1);
        leds.set_string_member (lit.to_string (), "#ffffff");
        var change = new Json.Object ();
        change.set_object_member ("leds", leds);
        client.change (keys (), change);
        update ();
    }

    private void update () {
        where_label.label = ready ? _("Light %u").printf (position) : _("Getting ready…");
        back_button.sensitive = ready && position > 1;
        next_button.sensitive = ready && position < probe;
        play_button.sensitive = ready;
        done_button.sensitive = ready;
    }

    private void stop_playing () {
        if (auto_source != 0) {
            Source.remove (auto_source);
            auto_source = 0;
        }
    }

    /* Puts the device back as it was, with @count lights on the strip */
    private void finish (uint count) {
        if (finished) {
            return;
        }

        finished = true;
        stop_playing ();
        if (updated_id != 0) {
            client.disconnect (updated_id);
            updated_id = 0;
        }

        var change = json_parse_object (json_to_string (snapshot));
        if (change == null) {
            return;
        }

        var sizes = change.get_object_member ("sizes");
        sizes.set_int_member (zone.to_string (), count);
        // The light we were showing goes, unless it was painted before
        var leds = change.get_object_member ("leds");
        if (lit >= 0 && !leds.has_member (lit.to_string ())) {
            leds.set_null_member (lit.to_string ());
        }

        client.change (keys (), change);
    }
}
