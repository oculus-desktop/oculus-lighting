/*
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Whether the Lighting app is here, and installing it from the Oculus remote. One for all pages. */
public class Lighting.AppInstaller : Object {
    private const string APP_ID = "com.oculusdesktop.Lighting";

    private static AppInstaller? instance = null;

    public signal void changed ();

    public bool installing { get; private set; default = false; }

    public DesktopAppInfo? app {
        owned get {
            return new DesktopAppInfo (APP_ID + ".desktop");
        }
    }

    private AppInfoMonitor monitor;

    public static unowned AppInstaller get_default () {
        if (instance == null) {
            instance = new AppInstaller ();
        }

        return instance;
    }

    construct {
        monitor = AppInfoMonitor.get ();
        monitor.changed.connect (() => changed ());
    }

    /* Flatpak asks for a password itself if this user needs one */
    public async void install () throws Error {
        if (installing) {
            return;
        }

        installing = true;
        changed ();
        try {
            var process = new Subprocess (
                STDOUT_SILENCE | STDERR_PIPE,
                "flatpak", "install", "--system", "--assumeyes", "oculus", APP_ID
            );
            string? errors;
            yield process.communicate_utf8_async (null, null, null, out errors);
            if (!process.get_successful ()) {
                throw new IOError.FAILED ((errors ?? "").strip ());
            }
        } finally {
            installing = false;
            changed ();
        }
    }
}
