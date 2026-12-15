/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Lighting {
    private static string? socket_path = null;
    private static string? state_path = null;
    private static bool testing = false;

    private const OptionEntry[] OPTIONS = {
        { "socket", 0, 0, OptionArg.FILENAME, ref socket_path, "The device server's socket", "PATH" },
        { "state", 0, 0, OptionArg.FILENAME, ref state_path, "Where settings are kept", "FILE" },
        { "test", 0, 0, OptionArg.NONE, ref testing,
          "For tests: serve on the session bus and let anybody on it change things", null },
        { null }
    };

    public int main (string[] args) {
        var context = new OptionContext ("- Oculus Lighting service");
        context.add_main_entries (OPTIONS, null);
        try {
            context.parse (ref args);
        } catch (OptionError e) {
            printerr ("%s\n", e.message);
            return 2;
        }

        var store = new Store (state_path ?? "/var/lib/oculus-lighting/state.json");
        store.load ();
        var engine = new Engine (store, socket_path ?? "/run/oculus-rgb/openrgb.sock");
        var loop = new MainLoop ();
        Service? service = null;
        int status = 0;

        var bus_type = testing ? BusType.SESSION : BusType.SYSTEM;
        Bus.own_name (bus_type, "com.oculusdesktop.Lighting1", BusNameOwnerFlags.NONE,
            (connection) => {
                service = new Service (engine, connection, !testing);
                try {
                    connection.register_object ("/com/oculusdesktop/Lighting1", service);
                } catch (IOError e) {
                    critical ("Registering: %s", e.message);
                    status = 1;
                    loop.quit ();
                }

                watch_sleep (connection, engine);
                engine.start ();
            },
            null,
            () => {
                critical ("Could not get the name com.oculusdesktop.Lighting1");
                status = 1;
                loop.quit ();
            });

        var udev = new GUdev.Client ({ "hidraw" });
        udev.uevent.connect ((action, device) => {
            if (action == "add" || action == "remove") {
                engine.hardware_changed ();
            }
        });

        foreach (var signum in new int[] { Posix.Signal.INT, Posix.Signal.TERM }) {
            Unix.signal_add (signum, () => {
                loop.quit ();
                return Source.REMOVE;
            });
        }

        loop.run ();
        store.flush ();
        return status;
    }

    private void watch_sleep (DBusConnection connection, Engine engine) {
        connection.signal_subscribe ("org.freedesktop.login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
                                     "/org/freedesktop/login1", null, DBusSignalFlags.NONE,
                                     (bus, sender, path, iface, name, parameters) => {
            bool sleeping;
            parameters.get ("(b)", out sleeping);
            engine.prepare_for_sleep (sleeping);
        });
    }
}
