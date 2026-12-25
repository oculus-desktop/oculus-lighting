/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* One device, or with an empty key all of them */
public class Lighting.DevicePage : Switchboard.SettingsPage {
    public Client client { get; construct; }
    public string key { get; construct; }

    private EffectControls controls;
    private Gtk.Label setup_note;
    private Gtk.Button app_button;
    private Gtk.Switch? detection_switch;
    private bool loading = false;

    public DevicePage (Client client, string key, string title, string icon_name) {
        Object (
            client: client,
            key: key,
            title: title,
            description: key == "" ?
                _("Choose the colors and effects for all your lights.") :
                _("Choose the colors and effects for this device's lights."),
            icon: new ThemedIcon (icon_name),
            activatable: true,
            show_end_title_buttons: true
        );
    }

    construct {
        controls = new EffectControls ();
        controls.change.connect ((values) => client.change (keys (), values));
        controls.audio_source_picked.connect ((id) => client.choose_audio_source.begin (id));
        controls.audio_tuned.connect ((delay, gain) => client.tune_audio.begin (delay, gain));
        controls.levels_func = () => {
            return client.audio_levels ();
        };

        setup_note = new Gtk.Label (_("Some lights here need to know how many there are before effects show on them. Set the number in the Lighting app.")) {
            wrap = true,
            xalign = 0,
            visible = false
        };
        setup_note.add_css_class (Granite.CssClass.DIM);

        setup_note = new Gtk.Label (_("Some lights here need to know how many there are before effects show on them. Set the number in the Lighting app.")) {
            wrap = true,
            xalign = 0,
            visible = false
        };
        setup_note.add_css_class (Granite.CssClass.DIM);

        var box = new Gtk.Box (VERTICAL, 18);
        box.append (setup_note);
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

        app_button = add_button ("");
        app_button.clicked.connect (() => open_or_install.begin ());
        AppInstaller.get_default ().changed.connect (update_app_button);
        update_app_button ();
    }

    /* The app is not part of the system: the button installs it, and opens it from then on */
    private void update_app_button () {
        unowned var installer = AppInstaller.get_default ();
        app_button.sensitive = !installer.installing;
        if (installer.installing) {
            var box = new Gtk.Box (HORIZONTAL, 6);
            box.append (new Gtk.Spinner () { spinning = true });
            box.append (new Gtk.Label (_("Installing Lighting…")));
            app_button.child = box;
        } else if (installer.app != null) {
            app_button.label = _("Customize in Lighting…");
        } else {
            app_button.label = _("Install Lighting App");
        }
    }

    private async void open_or_install () {
        unowned var installer = AppInstaller.get_default ();
        var app = installer.app;
        try {
            if (app != null) {
                app.launch (null, get_display ().get_app_launch_context ());
            } else {
                yield installer.install ();
            }
        } catch (Error e) {
            warning ("Lighting app: %s", e.message);
            var dialog = new Granite.MessageDialog.with_image_from_icon_name (
                app != null ? _("Lighting could not be opened") : _("Lighting could not be installed"),
                app != null ? "" : _("Check your internet connection and try again."),
                "dialog-error"
            ) {
                modal = true,
                transient_for = (Gtk.Window) get_root ()
            };
            dialog.show_error_details (e.message);
            dialog.response.connect (() => dialog.destroy ());
            dialog.present ();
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

        bool unset = false;
        foreach (unowned var info in devices) {
            unset = unset || info.has_unset_zone;
        }

        setup_note.visible = unset;
        controls.schemes = client.api_version >= 2;
        controls.load (devices);
        controls.load_audio (client.api_version >= 3, client.audio_source, client.audio_sources);
        controls.load_tuning (client.audio_delay, client.audio_gain);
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
