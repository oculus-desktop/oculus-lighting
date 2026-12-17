/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Ready-made color schemes, drawn as the strip they make, and a way to write one's own */
public class Lighting.PaletteRow : Gtk.Box {
    /* A scheme in the form the service takes: a name, or "custom:#rrggbb,#rrggbb" */
    public signal void picked (string palette);

    private Gtk.FlowBox flow;
    private Gtk.ToggleButton none_button;
    private Gtk.ToggleButton custom_button;
    private GradientSwatch custom_swatch;
    private Gtk.Box editor;
    private Gtk.Box stop_box;
    private Gtk.Button add_button;
    private Gtk.Button remove_button;
    private string[] ids = {};
    private Gtk.ToggleButton[] buttons = {};
    private uint32[] custom_stops = {};
    private bool setting = false;

    construct {
        orientation = VERTICAL;
        spacing = 12;

        flow = new Gtk.FlowBox () {
            selection_mode = NONE,
            max_children_per_line = 6,
            min_children_per_line = 2,
            column_spacing = 6,
            row_spacing = 6,
            homogeneous = true
        };
        append (flow);

        // Nothing selected: the plain color is in use
        none_button = new Gtk.ToggleButton ();

        foreach (unowned string id in Palettes.ids ()) {
            var name = id;
            var button = new Gtk.ToggleButton () {
                child = new GradientSwatch (Palettes.resolve (id), 76, 28),
                group = none_button,
                tooltip_text = label (id)
            };
            button.update_property (Gtk.AccessibleProperty.LABEL, label (id), -1);
            button.toggled.connect (() => {
                if (button.active && !setting) {
                    picked (name);
                }
            });
            ids += id;
            buttons += button;
            flow.append (button);
        }

        custom_swatch = new GradientSwatch (null, 76, 28);
        custom_button = new Gtk.ToggleButton () {
            group = none_button,
            tooltip_text = _("Pick your own colors")
        };
        var custom_content = new Gtk.Box (VERTICAL, 2);
        custom_content.append (custom_swatch);
        custom_content.append (new Gtk.Label (_("Custom")));
        custom_button.child = custom_content;
        custom_button.toggled.connect (() => {
            if (custom_button.active && !setting) {
                if (custom_stops.length < Palettes.MIN_STOPS) {
                    custom_stops = { Colors.rgb (255, 0, 128), Colors.rgb (0, 128, 255) };
                }

                rebuild_editor ();
                picked (Palettes.custom (custom_stops));
            }
        });
        flow.append (custom_button);

        stop_box = new Gtk.Box (HORIZONTAL, 6);
        add_button = new Gtk.Button.from_icon_name ("list-add-symbolic") {
            tooltip_text = _("Add a Color")
        };
        remove_button = new Gtk.Button.from_icon_name ("list-remove-symbolic") {
            tooltip_text = _("Remove a Color")
        };
        editor = new Gtk.Box (HORIZONTAL, 6) {
            visible = false
        };
        editor.append (stop_box);
        editor.append (remove_button);
        editor.append (add_button);
        append (editor);

        add_button.clicked.connect (() => {
            if (custom_stops.length < Palettes.MAX_STOPS) {
                // The new color continues the hue of the last one
                var more = custom_stops;
                more += Colors.hue (hue_of (custom_stops[custom_stops.length - 1]) + 0.2);
                custom_stops = more;
                changed_stops ();
            }
        });
        remove_button.clicked.connect (() => {
            if (custom_stops.length > Palettes.MIN_STOPS) {
                var fewer = new uint32[custom_stops.length - 1];
                for (int i = 0; i < fewer.length; i++) {
                    fewer[i] = custom_stops[i];
                }

                custom_stops = fewer;
                changed_stops ();
            }
        });
    }

    private static string label (string id) {
        switch (id) {
            case "sunset": return _("Sunset");
            case "ocean": return _("Ocean");
            case "fire": return _("Fire");
            case "aurora": return _("Aurora");
            case "candy": return _("Candy");
            case "forest": return _("Forest");
            case "ice": return _("Ice");
            case "ember": return _("Ember");
            default: return id;
        }
    }

    /* Roughly where a color sits on the color wheel, in turns */
    private static double hue_of (uint32 color) {
        double r = Colors.red (color) / 255.0;
        double g = Colors.green (color) / 255.0;
        double b = Colors.blue (color) / 255.0;
        var high = double.max (r, double.max (g, b));
        var low = double.min (r, double.min (g, b));
        var span = high - low;
        if (span == 0) {
            return 0;
        }

        double h;
        if (high == r) {
            h = Math.fmod ((g - b) / span, 6.0);
        } else if (high == g) {
            h = (b - r) / span + 2.0;
        } else {
            h = (r - g) / span + 4.0;
        }

        return h < 0 ? (h + 6.0) / 6.0 : h / 6.0;
    }

    private void changed_stops () {
        rebuild_editor ();
        picked (Palettes.custom (custom_stops));
    }

    private void rebuild_editor () {
        setting = true;
        while (stop_box.get_first_child () != null) {
            stop_box.remove (stop_box.get_first_child ());
        }

        for (int i = 0; i < custom_stops.length; i++) {
            var index = i;
            var button = new Gtk.ColorDialogButton (new Gtk.ColorDialog () { with_alpha = false });
            var rgba = Gdk.RGBA ();
            rgba.red = Colors.red (custom_stops[i]) / 255f;
            rgba.green = Colors.green (custom_stops[i]) / 255f;
            rgba.blue = Colors.blue (custom_stops[i]) / 255f;
            rgba.alpha = 1;
            button.rgba = rgba;
            button.tooltip_text = _("Color %d").printf (i + 1);
            button.notify["rgba"].connect (() => {
                if (!setting) {
                    var color = button.get_rgba ();
                    custom_stops[index] = Colors.rgb ((uint) Math.round (color.red * 255),
                                                       (uint) Math.round (color.green * 255),
                                                       (uint) Math.round (color.blue * 255));
                    custom_swatch.colors = custom_stops;
                    picked (Palettes.custom (custom_stops));
                }
            });
            stop_box.append (button);
        }

        custom_swatch.colors = custom_stops;
        add_button.sensitive = custom_stops.length < Palettes.MAX_STOPS;
        remove_button.sensitive = custom_stops.length > Palettes.MIN_STOPS;
        setting = false;
    }

    /* Shows which scheme is in use: "" for none */
    public string value {
        set {
            setting = true;
            var found = false;
            for (int i = 0; i < ids.length; i++) {
                if (ids[i] == value) {
                    buttons[i].active = true;
                    found = true;
                }
            }

            var custom = Palettes.is_custom (value);
            if (custom) {
                var stops = Palettes.resolve (value);
                if (stops != null) {
                    custom_stops = stops;
                    custom_button.active = true;
                    found = true;
                }
            }

            if (!found) {
                none_button.active = true;
            }

            setting = false;
            editor.visible = custom_button.active;
            if (custom_button.active) {
                rebuild_editor ();
            }
        }
    }
}

/* A small strip showing a scheme's colors blended */
public class Lighting.GradientSwatch : Gtk.DrawingArea {
    private uint32[]? _colors;

    public uint32[]? colors {
        get { return _colors; }
        set {
            _colors = value;
            queue_draw ();
        }
    }

    public GradientSwatch (uint32[]? colors, int width, int height) {
        _colors = colors;
        content_width = width;
        content_height = height;
        set_draw_func ((area, cr, w, h) => {
            var radius = 6.0;
            cr.new_sub_path ();
            cr.arc (w - radius, radius, radius, -Math.PI / 2, 0);
            cr.arc (w - radius, h - radius, radius, 0, Math.PI / 2);
            cr.arc (radius, h - radius, radius, Math.PI / 2, Math.PI);
            cr.arc (radius, radius, radius, Math.PI, 3 * Math.PI / 2);
            cr.close_path ();

            if (_colors != null && _colors.length > 0) {
                var pattern = new Cairo.Pattern.linear (0, 0, w, 0);
                for (int i = 0; i < _colors.length; i++) {
                    var offset = _colors.length > 1 ? (double) i / (_colors.length - 1) : 0.0;
                    pattern.add_color_stop_rgb (offset, Colors.red (_colors[i]) / 255.0,
                                                Colors.green (_colors[i]) / 255.0, Colors.blue (_colors[i]) / 255.0);
                }

                cr.set_source (pattern);
            } else {
                cr.set_source_rgb (0.5, 0.5, 0.5);
            }

            cr.fill_preserve ();
            cr.set_source_rgba (0.5, 0.5, 0.5, 0.7);
            cr.set_line_width (1);
            cr.stroke ();
        });
    }
}
