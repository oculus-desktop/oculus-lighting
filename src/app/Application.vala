/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Lighting.Application : Gtk.Application {
    public static GLib.Settings settings;

    public Application () {
        Object (application_id: "com.oculusdesktop.Lighting", flags: ApplicationFlags.DEFAULT_FLAGS);
    }

    construct {
        Intl.setlocale (LocaleCategory.ALL, "");
        Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        Intl.textdomain (GETTEXT_PACKAGE);
    }

    protected override void startup () {
        base.startup ();
        Granite.init ();
        settings = new GLib.Settings ("com.oculusdesktop.Lighting");

        var quit_action = new SimpleAction ("quit", null);
        quit_action.activate.connect (() => quit ());
        add_action (quit_action);
        set_accels_for_action ("app.quit", { "<Control>q" });
        set_accels_for_action ("window.close", { "<Control>w" });
    }

    protected override void activate () {
        if (active_window == null) {
            var window = new MainWindow (this);
            settings.bind ("window-width", window, "default-width", DEFAULT);
            settings.bind ("window-height", window, "default-height", DEFAULT);
            settings.bind ("window-maximized", window, "maximized", DEFAULT);
        }

        active_window.present ();
    }

    public static int main (string[] args) {
        return new Application ().run (args);
    }
}
