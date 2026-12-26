/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Lighting.MainWindow : Gtk.ApplicationWindow {
    private class DeviceRow : Gtk.ListBoxRow {
        public string key;
        public Gtk.Label name_label;

        public DeviceRow (DeviceInfo info) {
            key = info.key;
            var icon = new Gtk.Image.from_icon_name (info.icon_name) {
                icon_size = LARGE
            };
            name_label = new Gtk.Label (info.device.name) {
                ellipsize = END,
                xalign = 0
            };
            var box = new Gtk.Box (HORIZONTAL, 6) {
                margin_top = 6,
                margin_bottom = 6,
                margin_start = 6,
                margin_end = 6
            };
            box.append (icon);
            box.append (name_label);
            child = box;
            tooltip_text = info.device.name;
        }
    }

    private Client client;
    private Gtk.Stack stack;
    private Granite.Placeholder placeholder;
    private Gtk.ListBox list;
    private DevicePane pane;
    private Granite.Toast toast;
    private bool rebuilding = false;

    public MainWindow (Gtk.Application application) {
        Object (application: application, title: _("Lighting"));
    }

    construct {
        client = new Client ();

        list = new Gtk.ListBox () {
            selection_mode = MULTIPLE,
            vexpand = true
        };
        list.add_css_class (Granite.STYLE_CLASS_SIDEBAR);
        list.update_property (Gtk.AccessibleProperty.LABEL, _("Devices"), -1);

        var select_all = new Gtk.Button.with_label (_("Select All")) {
            tooltip_text = _("Give every device the same effect"),
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 6,
            margin_end = 6
        };
        select_all.clicked.connect (() => list.select_all ());

        var sidebar_header = new Gtk.HeaderBar () {
            show_title_buttons = false,
            title_widget = new Gtk.Label ("")
        };
        sidebar_header.pack_start (new Gtk.WindowControls (START));
        sidebar_header.add_css_class (Granite.STYLE_CLASS_FLAT);

        var sidebar = new Gtk.Box (VERTICAL, 0);
        sidebar.add_css_class (Granite.STYLE_CLASS_SIDEBAR);
        sidebar.append (sidebar_header);
        sidebar.append (new Gtk.ScrolledWindow () {
            child = list,
            hscrollbar_policy = NEVER
        });
        sidebar.append (select_all);

        pane = new DevicePane (client);

        var paned = new Gtk.Paned (HORIZONTAL) {
            start_child = sidebar,
            resize_start_child = false,
            shrink_start_child = false,
            end_child = pane,
            shrink_end_child = false,
            position = 220
        };

        placeholder = new Granite.Placeholder (_("Looking for Lights…")) {
            icon = new ThemedIcon ("com.oculusdesktop.settings.lighting"),
            vexpand = true
        };
        var empty_header = new Gtk.HeaderBar () {
            title_widget = new Gtk.Label ("")
        };
        empty_header.add_css_class (Granite.STYLE_CLASS_FLAT);
        var empty = new Gtk.Box (VERTICAL, 0);
        empty.append (empty_header);
        empty.append (placeholder);

        // Stained Glass lets the window be see-through, so what is not a header bar or the sidebar is painted
        add_css_class ("glass");
        empty.add_css_class (Granite.STYLE_CLASS_BACKGROUND);
        pane.add_css_class (Granite.STYLE_CLASS_BACKGROUND);

        stack = new Gtk.Stack ();
        stack.add_named (empty, "empty");
        stack.add_named (paned, "devices");

        toast = new Granite.Toast ("");
        var overlay = new Gtk.Overlay () {
            child = stack
        };
        overlay.add_overlay (toast);
        child = overlay;
        // The header bars are inside the content, one for each side
        titlebar = new Gtk.Grid () { visible = false };

        list.selected_rows_changed.connect (() => {
            if (!rebuilding) {
                show_selection ();
            }
        });
        client.updated.connect (update);
        client.failed.connect ((message) => {
            toast.title = message;
            toast.send_notification ();
        });
        update ();
    }

    private void update () {
        if (client.devices.length == 0) {
            if (!client.loaded || client.detecting) {
                placeholder.title = _("Looking for Lights…");
                placeholder.description = "";
            } else if (!client.available) {
                placeholder.title = _("Lighting Is Not Available");
                placeholder.description = _("The lighting service is not running. Restarting the computer may help.");
            } else {
                placeholder.title = _("No Lights Found");
                placeholder.description = _("Connect a device with lights. Not every keyboard or computer lets its lights be controlled.");
            }

            stack.visible_child_name = "empty";
            return;
        }

        var selected = selected_keys ();
        var have = new GenericArray<string> ();
        for (var row = list.get_row_at_index (0); row != null; row = list.get_row_at_index (have.length)) {
            have.add (((DeviceRow) row).key);
        }

        var same = have.length == client.devices.length;
        for (int i = 0; same && i < have.length; i++) {
            same = have[i] == client.devices[i].key;
        }

        if (!same) {
            rebuilding = true;
            list.remove_all ();
            foreach (unowned var info in client.devices) {
                var row = new DeviceRow (info);
                list.append (row);
                if (info.key in selected) {
                    list.select_row (row);
                }
            }

            if (list.get_selected_rows ().length () == 0) {
                list.select_row (list.get_row_at_index (0));
            }

            rebuilding = false;
        }

        stack.visible_child_name = "devices";
        if (!client.busy) {
            show_selection ();
        }
    }

    private string[] selected_keys () {
        string[] keys = {};
        foreach (unowned var row in list.get_selected_rows ()) {
            keys += ((DeviceRow) row).key;
        }

        return keys;
    }

    private void show_selection () {
        var devices = new GenericArray<DeviceInfo> ();
        foreach (var key in selected_keys ()) {
            var info = client.find (key);
            if (info != null) {
                devices.add (info);
            }
        }

        pane.show_devices (devices);
    }
}
