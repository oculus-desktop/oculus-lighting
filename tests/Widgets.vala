/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Finding widgets, and looking at what they draw */
/* Granite asks the accounts service which user this is; on the private bus this answers */
[DBus (name = "org.freedesktop.Accounts")]
public class Widgets.Accounts : Object {
    public ObjectPath find_user_by_name (string name) throws Error {
        return new ObjectPath ("/org/freedesktop/Accounts/TestUser");
    }

    public ObjectPath find_user_by_id (int64 uid) throws Error {
        return new ObjectPath ("/org/freedesktop/Accounts/User%lld".printf (uid));
    }
}

namespace Widgets {
    /* From a thread of its own: Granite waits for the answer without running the main loop */
    public void provide_accounts () {
        var ready = 0;
        new Thread<void> ("accounts", () => {
            var context = new MainContext ();
            context.push_thread_default ();
            try {
                var bus = new DBusConnection.for_address_sync (Environment.get_variable ("DBUS_SYSTEM_BUS_ADDRESS"),
                    DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
                bus.register_object ("/org/freedesktop/Accounts", new Accounts ());
                Bus.own_name_on_connection (bus, "org.freedesktop.Accounts", BusNameOwnerFlags.NONE,
                                            () => { AtomicInt.set (ref ready, 1); });
                new MainLoop (context).run ();
            } catch (Error e) {
                error ("%s", e.message);
            }
        });
        Support.wait_until (() => AtomicInt.get (ref ready) == 1, "the accounts stand-in");
    }

    private void collect (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> found) {
        if (widget.get_type ().is_a (type)) {
            found.add (widget);
        }

        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            collect (child, type, found);
        }
    }

    /* Every widget of @type inside @root, in order */
    public GenericArray<Gtk.Widget> all (Gtk.Widget root, Type type) {
        var found = new GenericArray<Gtk.Widget> ();
        collect (root, type, found);
        return found;
    }

    public Gtk.Widget one (Gtk.Widget root, Type type, int index = 0) {
        var found = all (root, type);
        if (index >= found.length) {
            error ("No %s number %d", type.name (), index);
        }

        return found[index];
    }

    public Gtk.Button button (Gtk.Widget root, string label) {
        foreach (unowned var widget in all (root, typeof (Gtk.Button))) {
            if (((Gtk.Button) widget).label == label) {
                return (Gtk.Button) widget;
            }
        }

        error ("No button %s", label);
    }

    public bool has_text (Gtk.Widget root, string text) {
        foreach (unowned var widget in all (root, typeof (Gtk.Label))) {
            if (((Gtk.Label) widget).label == text && shown (widget)) {
                return true;
            }
        }

        return false;
    }

    /* Visible, and everything it is in too, up to @root */
    public bool shown (Gtk.Widget widget, Gtk.Widget? root = null) {
        for (Gtk.Widget? at = widget; at != null && at != root; at = at.parent) {
            if (!at.visible) {
                return false;
            }
        }

        return true;
    }

    public Gtk.Window present (Gtk.Widget widget, int width = 500, int height = 400) {
        var window = new Gtk.Window () {
            child = widget,
            default_width = width,
            default_height = height
        };
        window.present ();
        Support.wait_until (() => widget.get_width () > 0, "a window");
        return window;
    }

    /* How many pixels of the widget as drawn are close to this color */
    public uint pixels (Gtk.Widget widget, uint red, uint green, uint blue) {
        var data = picture (widget);
        uint count = 0;
        for (int i = 0; i < data.length; i += 4) {
            // Stored as blue, green, red, alpha
            if (data[i + 3] > 200 && ((int) data[i] - (int) blue).abs () < 30
                && ((int) data[i + 1] - (int) green).abs () < 30 && ((int) data[i + 2] - (int) red).abs () < 30) {
                count++;
            }
        }

        return count;
    }

    /* The widget as drawn, four bytes a pixel; empty when it draws nothing */
    public uint8[] picture (Gtk.Widget widget) {
        var width = widget.get_width ();
        var height = widget.get_height ();
        var paintable = new Gtk.WidgetPaintable (widget);
        // The paintable holds what the last frame drew, so wait for a new one to be painted. A busy machine can take
        // longer over that than any fixed delay.
        var clock = widget.get_frame_clock ();
        var painted = false;
        var handler = clock.after_paint.connect (() => painted = true);
        widget.queue_draw ();
        Support.wait_until (() => painted, "a frame");
        clock.disconnect (handler);
        // And the paintable takes it over shortly after
        Support.wait_ms (100);
        var snapshot = new Gtk.Snapshot ();
        paintable.snapshot (snapshot, width, height);
        var node = snapshot.to_node ();
        if (node == null) {
            return new uint8[0];
        }

        var area = Graphene.Rect ();
        area.init (0, 0, width, height);
        var texture = widget.get_native ().get_renderer ().render_texture (node, area);
        var data = new uint8[width * height * 4];
        texture.download (data, width * 4);
        return data;
    }

    public Object controller (Gtk.Widget widget, Type type) {
        var list = widget.observe_controllers ();
        for (uint i = 0; i < list.get_n_items (); i++) {
            var item = list.get_item (i);
            if (item.get_type ().is_a (type)) {
                return item;
            }
        }

        error ("No %s", type.name ());
    }
}
