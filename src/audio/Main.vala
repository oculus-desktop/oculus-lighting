/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Lighting {
    public int main (string[] args) {
        var type = "--test" in args ? BusType.SESSION : BusType.SYSTEM;
        var loop = new MainLoop ();
        Listener listener;
        try {
            listener = new Listener (Bus.get_sync (type));
        } catch (Error e) {
            printerr ("%s\n", e.message);
            return 1;
        }

        loop.run ();
        return 0;
    }
}
