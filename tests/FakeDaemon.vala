/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The built service as its own process, on the private bus, in front of the fake device server. The windows ask it
 * some things without waiting on the main loop, so it cannot live in the test's process. What it holds is read back
 * the way any client reads it. */
using Lighting;

public class Fake.Daemon : Object {
    private const string NAME = "com.oculusdesktop.Lighting1";
    private const string PATH = "/com/oculusdesktop/Lighting1";

    public Fake.Server server;
    private DBusConnection bus;
    private Subprocess process;

    public Daemon (bool usual_devices = true) {
        var dir = Support.directory ();
        var state = Path.build_filename (dir, "state.json");
        FileUtils.remove (state);
        server = new Fake.Server (Support.socket_path ());
        if (usual_devices) {
            server.add_usual_devices ();
        }

        try {
            bus = Bus.get_sync (BusType.SESSION);
            process = new Subprocess (SubprocessFlags.NONE, Environment.get_variable ("LIGHTINGD"), "--test",
                                      "--socket", server.path, "--state", state);
        } catch (Error e) {
            error ("%s", e.message);
        }

        Support.wait_until (() => owned_by_someone () && devices ().get_length () == server.devices.length
                                  && property ("Available").get_boolean (), "the service");
    }

    private bool owned_by_someone () {
        try {
            var reply = bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                       "NameHasOwner", new Variant ("(s)", NAME), null, DBusCallFlags.NONE, -1);
            return reply.get_child_value (0).get_boolean ();
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    private Variant call (string iface, string method, Variant? args) {
        try {
            return bus.call_sync (NAME, PATH, iface, method, args, null, DBusCallFlags.NONE, -1);
        } catch (Error e) {
            error ("%s: %s", method, e.message);
        }
    }

    public Variant property (string name) {
        var reply = call ("org.freedesktop.DBus.Properties", "Get", new Variant ("(ss)", NAME, name));
        return reply.get_child_value (0).get_variant ();
    }

    private Json.Array devices () {
        var json = call (NAME, "GetDevices", null).get_child_value (0).get_string ();
        return json_parse_object (json).get_array_member ("devices");
    }

    private Json.Object device (string name) {
        var list = devices ();
        for (uint i = 0; i < list.get_length (); i++) {
            if (list.get_object_element (i).get_string_member ("name") == name) {
                return list.get_object_element (i);
            }
        }

        error ("No device %s", name);
    }

    public string key (string name) {
        return device (name).get_string_member ("key");
    }

    /* Null while nothing has been chosen for the device */
    public DeviceSettings? settings (string name) {
        return DeviceInfo.from_json (device (name)).settings;
    }

    /* How many devices have something chosen */
    public uint chosen () {
        var list = devices ();
        uint count = 0;
        for (uint i = 0; i < list.get_length (); i++) {
            count += list.get_object_element (i).has_member ("settings") ? 1 : 0;
        }

        return count;
    }

    public uint zone_length (string name, uint zone) {
        return DeviceInfo.from_json (device (name)).device.zones[zone].leds_count;
    }

    public void feed_levels (double level) {
        call (NAME, "FeedAudioLevels", new Variant.tuple ({ new Variant.array (VariantType.DOUBLE,
                                                                               { new Variant.double (level) }) }));
    }

    public void stop () {
        process.send_signal (Posix.Signal.TERM);
        var ended = false;
        process.wait_async.begin (null, () => { ended = true; });
        Support.wait_until (() => ended && !owned_by_someone (), "the service to stop");
        assert_true (process.get_successful ());
        server.stop ();
    }
}
