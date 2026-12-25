/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Shared by the tests: a private bus standing in for both the session and the system bus, private folders, and
 * waiting on the main loop. Nothing here reaches the computer's own services. */
[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

namespace Support {
    public delegate bool Condition ();

    private TestDBus? test_bus = null;
    private string? root = null;

    /* False where no private bus can be had; the test is then skipped */
    public bool isolate () {
        try {
            root = DirUtils.make_tmp ("lighting-test-XXXXXX");
        } catch (FileError e) {
            error ("%s", e.message);
        }

        foreach (unowned string name in new string[] { "HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME",
                                                       "XDG_RUNTIME_DIR" }) {
            var dir = Path.build_filename (root, name.down ());
            DirUtils.create (dir, 0700);
            Environment.set_variable (name, dir, true);
        }

        // Until there is a private bus, no bus at all
        Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/nonexistent", true);
        Environment.set_variable ("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent", true);
        if (Environment.find_program_in_path ("dbus-daemon") == null) {
            remove_tree (File.new_for_path (root));
            return false;
        }

        // Starting a private bus forgets the display, which is the test runner's own
        var display = Environment.get_variable ("DISPLAY");
        var authority = Environment.get_variable ("XAUTHORITY");
        test_bus = new TestDBus (TestDBusFlags.NONE);
        test_bus.up ();
        if (display != null) {
            Environment.set_variable ("DISPLAY", display, true);
        }

        if (authority != null) {
            Environment.set_variable ("XAUTHORITY", authority, true);
        }
        Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", test_bus.get_bus_address (), true);
        Environment.set_variable ("OCULUS_LIGHTING_TEST", "1", true);
        return true;
    }

    private uint sockets = 0;

    /* A new path each time: an engine a test has finished with goes on trying its old one */
    public string socket_path () {
        return Path.build_filename (root, "openrgb-%u.sock".printf (sockets++));
    }

    public string directory () {
        return root;
    }

    public void finish () {
        test_bus.stop ();
        remove_tree (File.new_for_path (root));
    }

    private void remove_tree (File file) {
        try {
            if (file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.DIRECTORY) {
                var children = file.enumerate_children ("standard::name", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                FileInfo? info;
                while ((info = children.next_file ()) != null) {
                    remove_tree (file.get_child (info.get_name ()));
                }
            }

            file.delete ();
        } catch (Error e) {
            debug ("Cleaning up: %s", e.message);
        }
    }

    /* Runs the main loop until @condition holds; a test that waits this long has failed */
    public void wait_until (Condition condition, string what, int seconds = 15) {
        var deadline = get_monotonic_time () + seconds * TimeSpan.SECOND;
        var waker = Timeout.add (10, () => Source.CONTINUE);
        while (!condition ()) {
            if (get_monotonic_time () > deadline) {
                error ("Timed out waiting for %s", what);
            }

            MainContext.default ().iteration (true);
        }

        Source.remove (waker);
    }

    public void wait_ms (int ms) {
        var until = get_monotonic_time () + ms * TimeSpan.MILLISECOND;
        wait_until (() => get_monotonic_time () >= until, "time to pass");
    }

    /* A program of ours, first on PATH */
    public void fake_program (string name, string script) {
        var bin = Path.build_filename (root, "bin");
        DirUtils.create (bin, 0700);
        var path = Path.build_filename (bin, name);
        try {
            FileUtils.set_contents (path, "#!/bin/sh\n" + script);
        } catch (FileError e) {
            error ("%s", e.message);
        }

        FileUtils.chmod (path, 0700);
        var search = Environment.get_variable ("PATH");
        if (!search.has_prefix (bin + ":")) {
            Environment.set_variable ("PATH", bin + ":" + search, true);
        }
    }

    public string read_file (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text;
        } catch (FileError e) {
            return "";
        }
    }

    public void write_file (string path, string text) {
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            error ("%s", e.message);
        }
    }
}
