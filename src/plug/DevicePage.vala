/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* One device, or with an empty key all of them */
public class Lighting.DevicePage : Switchboard.SettingsPage {
    private const string APP_ID = "com.oculusdesktop.Lighting";

    public Client client { get; construct; }
    public string key { get; construct; }

    private EffectControls controls;
    private Gtk.Switch? detection_switch;
    private bool loading = false;

    public DevicePage (Client client, string key, string title, string icon_name) {
        Object (
            client: client,
            key: key,
            title: title,
            icon: new ThemedIcon (icon_name),
            activatable: true,
            show_end_title_buttons: true
        );
    }

    construct {
        controls = new EffectControls ();
        controls.change.connect ((values) => client.change (keys (), values));

        var box = new Gtk.Box (VERTICAL, 18);
        box.append (controls);

        if (key == "") {
            detection_switch = new Gtk.Switch () {
                valign = CENTER
            };
            box.append (detection_row (detection_switch));
            detection_switch.notify["active"].connect (() => {
                if (!loading) {
                    client.set_smbus.begin (detection_switch.active);
                }
            });
        }

        child = box;

        status_switch.notify["active"].connect (() => {
            controls.sensitive = status_switch.active;
            if (!loading) {
                var values = new Json.Object ();
                values.set_boolean_member ("on", status_switch.active);
                client.change (keys (), values);
            }
        });

        // The app arrives with the first boot's downloads, so it may not be there
        var app = new DesktopAppInfo (APP_ID + ".desktop");
        if (app != null) {
            var button = add_button (_("Customize in Lighting…"));
            button.clicked.connect (() => {
                try {
                    app.launch (null, get_display ().get_app_launch_context ());
                } catch (Error e) {
                    warning ("Opening Lighting: %s", e.message);
                }
            });
        }
    }

    /* A switch that stays where the detection can be turned on again even when nothing is found */
    public static Gtk.Widget detection_row (Gtk.Switch toggle) {
        var header = new Granite.HeaderLabel (_("Motherboard and Memory Lights")) {
            secondary_text = _("Turn off if your computer misbehaves. Finding these lights means talking to hardware that some makers do not document."),
            mnemonic_widget = toggle,
            hexpand = true
        };

        var row = new Gtk.Box (HORIZONTAL, 12);
        row.append (header);
        row.append (toggle);
        return row;
    }

    private string[] keys () {
        string[] result = {};
        if (key != "") {
            result += key;
        }

        return result;
    }

    public void refresh () {
        var devices = new GenericArray<DeviceInfo> ();
        foreach (unowned var info in client.devices) {
            if (key == "" || info.key == key) {
                devices.add (info);
            }
        }

        if (devices.length == 0) {
            return;
        }

        // Lights nobody has changed are still doing what the maker set them to
        bool on = false;
        foreach (unowned var info in devices) {
            on = on || info.settings == null || info.settings.on;
        }

        loading = true;
        status_switch.active = on;
        controls.sensitive = on;
        if (detection_switch != null) {
            detection_switch.active = client.detect_smbus;
        }

        controls.load (devices);
        loading = false;

        if (key != "") {
            var settings = devices[0].settings;
            if (settings == null) {
                status = _("Not changed");
            } else if (!settings.on) {
                status = _("Off");
            } else {
                status = EffectControls.effect_label (settings.effect);
            }
        } else {
            status = ngettext ("%d device", "%d devices", devices.length).printf (devices.length);
        }
    }
}
