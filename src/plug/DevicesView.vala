/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Lighting.DevicesView : Gtk.Box {
    private Client client;
    private Gtk.Stack root_stack;
    private Gtk.Stack pages_stack;
    private Granite.Placeholder placeholder;
    private Gtk.Widget detection;
    private Gtk.Switch detection_switch;
    private Granite.Toast toast;
    private HashTable<string, DevicePage> pages = new HashTable<string, DevicePage> (str_hash, str_equal);
    private bool loading = false;

    construct {
        client = new Client ();

        var headerbar = new Adw.HeaderBar () {
            show_title = false
        };
        headerbar.add_css_class (Granite.STYLE_CLASS_FLAT);

        placeholder = new Granite.Placeholder (_("Looking for Lights…")) {
            icon = new ThemedIcon ("com.oculusdesktop.settings.lighting"),
            vexpand = true
        };

        detection_switch = new Gtk.Switch () {
            valign = CENTER
        };
        detection = new Adw.Clamp () {
            child = DevicePage.detection_row (detection_switch),
            maximum_size = 500,
            margin_start = 12,
            margin_end = 12,
            margin_bottom = 24
        };
        detection_switch.notify["active"].connect (() => {
            if (!loading) {
                client.set_smbus.begin (detection_switch.active);
            }
        });

        var empty_box = new Gtk.Box (VERTICAL, 0);
        empty_box.append (headerbar);
        empty_box.append (placeholder);
        empty_box.append (detection);

        pages_stack = new Gtk.Stack ();

        var sidebar = new Switchboard.SettingsSidebar (pages_stack) {
            show_title_buttons = true
        };

        var paned = new Gtk.Paned (HORIZONTAL) {
            start_child = sidebar,
            resize_start_child = false,
            shrink_start_child = false,
            end_child = pages_stack,
            shrink_end_child = false
        };

        var schema_source = SettingsSchemaSource.get_default ().lookup ("io.elementary.settings", true);
        if (schema_source != null && schema_source.has_key ("sidebar-position")) {
            var settings = new Settings ("io.elementary.settings");
            settings.bind ("sidebar-position", paned, "position", DEFAULT);
        }

        root_stack = new Gtk.Stack () {
            vexpand = true,
            hexpand = true
        };
        root_stack.add_named (empty_box, "empty");
        root_stack.add_named (paned, "devices");

        toast = new Granite.Toast ("");

        var overlay = new Gtk.Overlay () {
            child = root_stack
        };
        overlay.add_overlay (toast);

        orientation = VERTICAL;
        append (overlay);

        client.updated.connect (update);
        client.failed.connect ((message) => {
            toast.title = message;
            toast.send_notification ();
        });
        update ();
    }

    private void update () {
        loading = true;
        detection_switch.active = client.detect_smbus;
        loading = false;
        detection.visible = client.available;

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
        }

        // Rows of devices that are gone
        var gone = new GenericArray<string> ();
        pages.foreach ((key, page) => {
            if (client.devices.length == 0 || (key != "" && client.find (key) == null)) {
                gone.add (key);
            }
        });
        foreach (unowned string key in gone) {
            pages_stack.remove (pages[key]);
            pages.remove (key);
        }

        if (client.devices.length > 0) {
            if (!pages.contains ("")) {
                add_page (new DevicePage (client, "", _("All Devices"), "com.oculusdesktop.settings.lighting"));
            }

            foreach (unowned var info in client.devices) {
                if (!pages.contains (info.key)) {
                    add_page (new DevicePage (client, info.key, info.device.name, info.icon_name));
                }
            }

            if (!client.busy) {
                pages.foreach ((key, page) => page.refresh ());
            }
        }

        root_stack.visible_child_name = client.devices.length == 0 ? "empty" : "devices";
    }

    private void add_page (DevicePage page) {
        pages[page.key] = page;
        pages_stack.add_child (page);
    }
}
