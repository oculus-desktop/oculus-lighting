/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* A few ready colours and a button for any other */
public class Lighting.ColorRow : Gtk.Box {
    public signal void picked (uint32 color);

    private const string[] PRESETS = {
        "#ffffff", "#ff0000", "#ff8c00", "#ffd700", "#00ff00", "#00ffff", "#0000ff", "#8000ff", "#ff0080"
    };

    private Gtk.ColorDialogButton custom;
    private bool setting = false;

    construct {
        orientation = HORIZONTAL;
        spacing = 6;

        unowned var names = preset_names ();
        for (int i = 0; i < PRESETS.length; i++) {
            var color = Colors.from_hex (PRESETS[i]);
            var button = new Gtk.Button () {
                child = new Swatch (color, 20),
                tooltip_text = names[i]
            };
            button.add_css_class ("flat");
            button.update_property (Gtk.AccessibleProperty.LABEL, names[i], -1);
            button.clicked.connect (() => {
                value = color;
                picked (color);
            });
            append (button);
        }

        custom = new Gtk.ColorDialogButton (new Gtk.ColorDialog () { with_alpha = false }) {
            tooltip_text = _("Custom Color")
        };
        custom.notify["rgba"].connect (() => {
            if (!setting) {
                var rgba = custom.get_rgba ();
                picked (Colors.rgb ((uint) Math.round (rgba.red * 255), (uint) Math.round (rgba.green * 255),
                                    (uint) Math.round (rgba.blue * 255)));
            }
        });
        append (custom);
    }

    private static string[] names_cache;

    private static unowned string[] preset_names () {
        if (names_cache == null) {
            names_cache = {
                _("White"), _("Red"), _("Orange"), _("Yellow"), _("Green"), _("Cyan"), _("Blue"), _("Purple"), _("Pink")
            };
        }

        return names_cache;
    }

    /* What the custom button shows */
    public uint32 value {
        set {
            setting = true;
            var rgba = Gdk.RGBA ();
            rgba.red = Colors.red (value) / 255f;
            rgba.green = Colors.green (value) / 255f;
            rgba.blue = Colors.blue (value) / 255f;
            rgba.alpha = 1;
            custom.rgba = rgba;
            setting = false;
        }
    }
}

/* A round patch of one colour */
public class Lighting.Swatch : Gtk.DrawingArea {
    private uint32 _color;

    public uint32 color {
        get { return _color; }
        set {
            _color = value;
            queue_draw ();
        }
    }

    public Swatch (uint32 color, int size) {
        this.color = color;
        content_width = size;
        content_height = size;
        set_draw_func ((area, cr, width, height) => {
            var radius = double.min (width, height) / 2.0 - 0.5;
            cr.arc (width / 2.0, height / 2.0, radius, 0, 2 * Math.PI);
            cr.set_source_rgb (Colors.red (_color) / 255.0, Colors.green (_color) / 255.0,
                               Colors.blue (_color) / 255.0);
            cr.fill_preserve ();
            // An outline, so white shows on white and black on black
            cr.set_source_rgba (0.5, 0.5, 0.5, 0.7);
            cr.set_line_width (1);
            cr.stroke ();
        });
    }
}
