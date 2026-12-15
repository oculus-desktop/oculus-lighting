/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* A drawing of a device's lights, showing what they do now. Lights are selected with the pointer, or with the arrow
 * keys and Space. */
public class Lighting.DeviceCanvas : Gtk.DrawingArea {
    public signal void selection_changed ();

    private struct Cell {
        public uint led;
        public uint zone;
        /* In cell units from the drawing's corner */
        public double x;
        public double y;
    }

    private const int ROW_LENGTH = 24;
    private const double MAX_CELL = 44;

    private DeviceInfo? info;
    private int zone = -1;
    private Cell[] cells = {};
    private double columns = 1;
    private double rows = 1;
    private HashTable<uint, bool> chosen = new HashTable<uint, bool> (direct_hash, direct_equal);
    private HashTable<uint, bool> before_drag = new HashTable<uint, bool> (direct_hash, direct_equal);
    private int cursor = 0;
    private double drag_x;
    private double drag_y;
    private double drag_width;
    private double drag_height;
    private bool dragging = false;
    private uint tick = 0;

    construct {
        focusable = true;
        content_height = 200;
        hexpand = true;
        has_tooltip = true;
        update_property (Gtk.AccessibleProperty.LABEL, _("Lights of the device"), -1);
        set_draw_func (draw);

        var drag = new Gtk.GestureDrag ();
        drag.drag_begin.connect ((x, y) => {
            grab_focus ();
            drag_x = x;
            drag_y = y;
            drag_width = drag_height = 0;
            dragging = true;
            before_drag.remove_all ();
            var state = drag.get_current_event_state ();
            if ((state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK)) != 0) {
                chosen.foreach ((led, value) => before_drag[led] = true);
            }

            select_area ();
        });
        drag.drag_update.connect ((x, y) => {
            drag_width = x;
            drag_height = y;
            select_area ();
        });
        drag.drag_end.connect (() => {
            dragging = false;
            queue_draw ();
            selection_changed ();
        });
        add_controller (drag);

        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect (on_key);
        add_controller (keys);

        query_tooltip.connect ((x, y, keyboard, tooltip) => {
            foreach (var cell in cells) {
                var box = area (cell, get_width ());
                if (x >= box.x && x < box.x + box.width && y >= box.y && y < box.y + box.height) {
                    tooltip.set_text (info.device.led_names[cell.led]);
                    return true;
                }
            }

            return false;
        });

        resize.connect ((width, height) => fit (width));
    }

    public uint[] selected () {
        uint[] result = {};
        foreach (var cell in cells) {
            if (cell.led in chosen) {
                result += cell.led;
            }
        }

        return result;
    }

    public void clear_selection () {
        chosen.remove_all ();
        queue_draw ();
    }

    /* @only_zone shows that zone alone as active */
    public void set_info (DeviceInfo? device_info, int only_zone) {
        info = device_info;
        zone = only_zone;
        arrange ();
        fit (get_width ());
        queue_draw ();
        animate ();
    }

    private void arrange () {
        cells = {};
        columns = 1;
        rows = 0;
        if (info == null) {
            return;
        }

        unowned var device = info.device;
        uint first = 0;
        foreach (unowned var part in device.zones) {
            var count = uint.min (part.leds_count, device.led_count - uint.min (first, device.led_count));
            var index = 0;
            for (int i = 0; i < device.zones.length; i++) {
                if (device.zones[i] == part) {
                    index = i;
                }
            }

            if (count == 0) {
                continue;
            }

            if (part.matrix_width > 1 && part.matrix.length >= part.matrix_width) {
                for (uint at = 0; at < part.matrix.length; at++) {
                    var led = part.matrix[at];
                    if (led < count) {
                        cells += Cell () {
                            led = first + led, zone = index,
                            x = at % part.matrix_width, y = rows + at / part.matrix_width
                        };
                    }
                }

                columns = double.max (columns, part.matrix_width);
                rows += part.matrix.length / part.matrix_width;
            } else {
                for (uint i = 0; i < count; i++) {
                    cells += Cell () { led = first + i, zone = index, x = i % ROW_LENGTH, y = rows + i / ROW_LENGTH };
                }

                columns = double.max (columns, uint.min (count, ROW_LENGTH));
                rows += (count + ROW_LENGTH - 1) / ROW_LENGTH;
            }

            // Room between zones
            rows += 0.5;
            first += count;
        }

        rows = double.max (rows - 0.5, 0);
        cursor = cursor.clamp (0, int.max (cells.length - 1, 0));
    }

    private double cell_size (int width) {
        return double.min (width / columns, MAX_CELL);
    }

    private void fit (int width) {
        var height = (int) Math.ceil (rows * cell_size (width > 0 ? width : 600));
        if (height != content_height) {
            // Not from inside a size allocation
            Idle.add (() => {
                content_height = height;
                return Source.REMOVE;
            });
        }
    }

    private Gdk.Rectangle area (Cell cell, int width) {
        var size = cell_size (width);
        var left = (width - columns * size) / 2;
        return { (int) (left + cell.x * size) + 1, (int) (cell.y * size) + 1, (int) size - 2, (int) size - 2 };
    }

    /* Redraws while the lights are moving */
    private void animate () {
        var moving = info != null && info.settings != null && info.settings.animated;
        if (moving && tick == 0) {
            tick = Timeout.add (50, () => {
                if (get_mapped ()) {
                    queue_draw ();
                }

                return Source.CONTINUE;
            });
        } else if (!moving && tick != 0) {
            Source.remove (tick);
            tick = 0;
        }
    }

    private void select_area () {
        var left = double.min (drag_x, drag_x + drag_width);
        var right = double.max (drag_x, drag_x + drag_width);
        var top = double.min (drag_y, drag_y + drag_height);
        var bottom = double.max (drag_y, drag_y + drag_height);

        chosen.remove_all ();
        before_drag.foreach ((led, value) => chosen[led] = true);
        if (info != null && info.effects) {
            for (int i = 0; i < cells.length; i++) {
                var box = area (cells[i], get_width ());
                if (box.x <= right && box.x + box.width >= left && box.y <= bottom && box.y + box.height >= top) {
                    chosen[cells[i].led] = true;
                    cursor = i;
                }
            }
        }

        queue_draw ();
    }

    private bool on_key (uint key, uint code, Gdk.ModifierType state) {
        if (cells.length == 0 || info == null || !info.effects) {
            return false;
        }

        var control = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
        switch (key) {
            case Gdk.Key.Left:
                cursor = int.max (cursor - 1, 0);
                break;
            case Gdk.Key.Right:
                cursor = int.min (cursor + 1, cells.length - 1);
                break;
            case Gdk.Key.Up:
            case Gdk.Key.Down:
                move_row (key == Gdk.Key.Up ? -1 : 1);
                break;
            case Gdk.Key.space:
                var led = cells[cursor].led;
                if (led in chosen) {
                    chosen.remove (led);
                } else {
                    chosen[led] = true;
                }

                selection_changed ();
                break;
            case Gdk.Key.a:
                if (!control) {
                    return false;
                }

                foreach (var cell in cells) {
                    chosen[cell.led] = true;
                }

                selection_changed ();
                break;
            case Gdk.Key.Escape:
                chosen.remove_all ();
                selection_changed ();
                break;
            default:
                return false;
        }

        queue_draw ();
        return true;
    }

    private void move_row (int direction) {
        var from = cells[cursor];
        double best = double.MAX;
        for (int i = 0; i < cells.length; i++) {
            var down = (cells[i].y - from.y) * direction;
            if (down > 0) {
                var distance = down * 100 + Math.fabs (cells[i].x - from.x);
                if (distance < best) {
                    best = distance;
                    cursor = i;
                }
            }
        }
    }

    private void draw (Gtk.DrawingArea self, Cairo.Context cr, int width, int height) {
        if (info == null) {
            return;
        }

        var settings = info.settings;
        uint32[] frame = {};
        if (settings != null && !settings.effect.has_prefix (HARDWARE_PREFIX)) {
            frame = Effects.render (Effects.layout (info.device), settings, get_monotonic_time () / 1000000.0, {}, 1);
        }

        var accent = get_color ();
        for (int i = 0; i < cells.length; i++) {
            var cell = cells[i];
            var box = area (cell, width);
            var faded = zone >= 0 && cell.zone != zone;
            var alpha = faded ? 0.25 : 1.0;

            rounded (cr, box.x, box.y, box.width, box.height, 4);
            double brightness = 0.5;
            if (cell.led < frame.length) {
                var color = frame[cell.led];
                cr.set_source_rgba (Colors.red (color) / 255.0, Colors.green (color) / 255.0,
                                    Colors.blue (color) / 255.0, alpha);
                brightness = (Colors.red (color) * 0.299 + Colors.green (color) * 0.587 + Colors.blue (color) * 0.114)
                             / 255.0;
            } else {
                // What the maker set, which we don't know
                cr.set_source_rgba (0.5, 0.5, 0.5, 0.35 * alpha);
            }

            cr.fill_preserve ();
            cr.set_source_rgba (0.5, 0.5, 0.5, 0.7 * alpha);
            cr.set_line_width (1);
            cr.stroke ();

            if (info.device.led_names[cell.led].has_prefix ("Key: ") && box.width >= 20) {
                var layout = create_pango_layout (info.device.led_names[cell.led].substring (5));
                layout.set_width (box.width * Pango.SCALE);
                layout.set_ellipsize (END);
                layout.set_alignment (CENTER);
                var font = Pango.FontDescription.from_string ("Sans");
                font.set_absolute_size (box.width * 0.28 * Pango.SCALE);
                layout.set_font_description (font);
                int text_width, text_height;
                layout.get_pixel_size (out text_width, out text_height);
                var shade = brightness > 0.55 && cell.led < frame.length ? 0.0 : 1.0;
                if (cell.led >= frame.length) {
                    Gdk.cairo_set_source_rgba (cr, accent);
                } else {
                    cr.set_source_rgba (shade, shade, shade, alpha);
                }

                cr.move_to (box.x, box.y + (box.height - text_height) / 2.0);
                Pango.cairo_show_layout (cr, layout);
            }

            var focused = has_visible_focus () && i == cursor;
            if (cell.led in chosen || focused) {
                rounded (cr, box.x - 0.5, box.y - 0.5, box.width + 1, box.height + 1, 5);
                Gdk.cairo_set_source_rgba (cr, accent);
                cr.set_line_width (cell.led in chosen ? 3 : 1.5);
                cr.stroke ();
            }
        }

        if (dragging && (Math.fabs (drag_width) > 2 || Math.fabs (drag_height) > 2)) {
            cr.rectangle (drag_x, drag_y, drag_width, drag_height);
            Gdk.cairo_set_source_rgba (cr, accent);
            cr.set_line_width (1);
            cr.stroke ();
        }
    }

    private static void rounded (Cairo.Context cr, double x, double y, double width, double height, double radius) {
        cr.new_sub_path ();
        cr.arc (x + width - radius, y + radius, radius, -Math.PI / 2, 0);
        cr.arc (x + width - radius, y + height - radius, radius, 0, Math.PI / 2);
        cr.arc (x + radius, y + height - radius, radius, Math.PI / 2, Math.PI);
        cr.arc (x + radius, y + radius, radius, Math.PI, Math.PI * 1.5);
        cr.close_path ();
    }
}
