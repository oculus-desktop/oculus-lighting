/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* com.oculusdesktop.Lighting1. Apps update separately from the system image, so members are only ever added. Reading
 * is open to all; changing anything is for whoever is at the computer (polkit). */
[DBus (name = "com.oculusdesktop.Lighting1")]
public class Lighting.Service : Object {
    private const string ACTION = "com.oculusdesktop.lighting.control";

    /* Devices or their settings are different: call GetDevices again */
    public signal void changed ();

    /* 2: color schemes, the "palette" setting. 3: the audio source, its delay and gain, a meter and apps as sources. */
    public uint api_version { get { return 3; } }
    public bool available { get { return engine.client.connected; } }
    public bool detecting { get { return engine.detecting; } }
    public bool detect_smbus { get { return engine.store.detect_smbus; } }
    /* A music effect is on: the user's listener should send levels */
    public bool audio_wanted { get { return engine.wants_audio; } }
    /* What they listen to: a node name from AudioSources, or "" for the monitor of the default output */
    public string audio_source { owned get { return engine.store.audio_source; } }
    /* How late the lights follow the audio, in milliseconds, and how hard it drives them, 0 to 100 */
    public int audio_delay { get { return engine.store.audio_delay_ms; } }
    public int audio_gain { get { return engine.store.audio_gain; } }
    /* The listener should look for what can be heard even with no music effect on (someone is choosing) */
    public bool audio_scan { get { return scan_until > get_monotonic_time (); } }
    /* JSON, what the listener found that can be listened to */
    public string audio_sources { owned get { return AudioSources.to_json (found_sources); } }

    private Engine engine;
    private DBusConnection bus;
    private bool check_callers;
    private HashTable<string, int64?> heard = new HashTable<string, int64?> (str_hash, str_equal);
    private uint changed_source = 0;
    private int64 scan_until = 0;
    private uint scan_source = 0;
    private GenericArray<AudioSource> found_sources = new GenericArray<AudioSource> ();

    internal Service (Engine engine, DBusConnection bus, bool check_callers) {
        this.engine = engine;
        this.bus = bus;
        this.check_callers = check_callers;
        engine.changed.connect (() => announce ());
    }

    private void announce () {
        if (changed_source != 0) {
            return;
        }

        changed_source = Idle.add (() => {
            changed_source = 0;
            var properties = new VariantBuilder (new VariantType ("a{sv}"));
            properties.add ("{sv}", "Available", new Variant.boolean (available));
            properties.add ("{sv}", "Detecting", new Variant.boolean (detecting));
            properties.add ("{sv}", "DetectSmbus", new Variant.boolean (detect_smbus));
            properties.add ("{sv}", "AudioWanted", new Variant.boolean (audio_wanted));
            properties.add ("{sv}", "AudioSource", new Variant.string (audio_source));
            properties.add ("{sv}", "AudioSources", new Variant.string (audio_sources));
            properties.add ("{sv}", "AudioDelay", new Variant.int32 (audio_delay));
            properties.add ("{sv}", "AudioGain", new Variant.int32 (audio_gain));
            properties.add ("{sv}", "AudioScan", new Variant.boolean (audio_scan));
            try {
                bus.emit_signal (null, "/com/oculusdesktop/Lighting1", "org.freedesktop.DBus.Properties",
                                 "PropertiesChanged",
                                 new Variant ("(sa{sv}as)", "com.oculusdesktop.Lighting1", properties,
                                              (VariantBuilder?) null));
            } catch (Error e) {
                warning ("Announcing: %s", e.message);
            }

            changed ();
            return Source.REMOVE;
        });
    }

    private async void authorize (BusName sender) throws Error {
        if (!check_callers) {
            return;
        }

        var authority = yield Polkit.Authority.get_async ();
        var result = yield authority.check_authorization (new Polkit.SystemBusName (sender), ACTION, null,
                                                          Polkit.CheckAuthorizationFlags.NONE, null);
        if (!result.get_is_authorized ()) {
            throw new DBusError.ACCESS_DENIED ("Only someone at this computer can change its lighting");
        }
    }

    /* JSON: {"devices": [...]} */
    public string get_devices () throws Error {
        var list = new Json.Array ();
        foreach (unowned var device in engine.devices) {
            list.add_object_element (Wire.device_to_json (device, engine.store.devices[device.key]));
        }

        var root = new Json.Object ();
        root.set_array_member ("devices", list);
        return json_to_string (root);
    }

    /* Changes the named devices, or all of them for an empty list. @change is a JSON object with any of "on",
     * "effect", "color", "color2", "brightness", "speed", "zones", "leds" and "sizes". */
    public async void set_devices (string[] keys, string change, BusName sender) throws Error {
        // Copied before waiting: Vala does not keep array arguments across a yield
        var wanted = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned string key in keys) {
            wanted.add (key);
        }

        bool all = keys.length == 0;
        yield authorize (sender);

        var object = change.length <= 256 * 1024 ? json_parse_object (change) : null;
        if (object == null) {
            throw new DBusError.INVALID_ARGS ("Not a JSON object");
        }

        foreach (unowned var device in engine.devices) {
            if (all || wanted.contains (device.key)) {
                engine.update (device, object);
            }
        }

        announce ();
    }

    public async void set_detect_smbus (bool enabled, BusName sender) throws Error {
        yield authorize (sender);
        engine.set_detect_smbus (enabled);
    }

    /* Chooses what music effects listen to: a node name from AudioSources, or "" for the default output */
    public async void set_audio_source (string source, BusName sender) throws Error {
        yield authorize (sender);
        if (source != "" && !AudioSources.is_valid_id (source)) {
            throw new DBusError.INVALID_ARGS ("Not an audio source");
        }

        if (engine.store.audio_source != source) {
            engine.store.audio_source = source;
            engine.store.save ();
            announce ();
        }
    }

    /* How late the lights follow the audio (0 to 1000 ms) and how hard it drives them (0 to 100) */
    public async void set_audio_tuning (int delay_ms, int gain, BusName sender) throws Error {
        yield authorize (sender);
        engine.set_audio_tuning (delay_ms, gain);
        announce ();
    }

    /* Someone is choosing what to listen to: the listener looks for what can be heard for the next half minute */
    public void request_audio_scan () throws Error {
        var was = audio_scan;
        scan_until = get_monotonic_time () + 30 * TimeSpan.SECOND;
        if (scan_source != 0) {
            Source.remove (scan_source);
        }

        scan_source = Timeout.add_seconds (31, () => {
            scan_source = 0;
            announce ();
            return Source.REMOVE;
        });
        if (!was) {
            announce ();
        }
    }

    /* The newest loudness of each band, then the loudness and the strength of the last hit, for a meter */
    public double[] get_audio_levels () throws Error {
        return engine.queue.latest (get_monotonic_time ());
    }

    /* What can be listened to, from the listener in the session in front of the computer (JSON from AudioSources) */
    public async void feed_audio_sources (string sources, BusName sender) throws Error {
        yield check_session (sender);
        var fresh = AudioSources.from_json (sources);
        if (AudioSources.to_json (fresh) != audio_sources) {
            found_sources = fresh;
            announce ();
        }
    }

    /* Loudness per frequency band, 0 to 1, from the listener in the session in front of the computer. Called many
     * times a second, so who may is checked with logind now and then rather than with polkit every time. */
    public async void feed_audio_levels (double[] levels, BusName sender) throws Error {
        var copy = new double[int.min (levels.length, 32)];
        for (int i = 0; i < copy.length; i++) {
            copy[i] = levels[i];
        }

        yield check_session (sender);
        engine.feed_levels (copy);
    }

    /* Only the session in front of the computer may feed us; asked of logind now and then, not on every call */
    private async void check_session (string sender) throws Error {
        var until = heard[sender];
        if (check_callers && (until == null || until < get_monotonic_time ())) {
            if (!yield at_the_computer (sender)) {
                throw new DBusError.ACCESS_DENIED ("Not the active session");
            }

            if (heard.size () > 32) {
                heard.remove_all ();
            }

            heard[sender] = get_monotonic_time () + 2 * TimeSpan.SECOND;
        }
    }

    private async bool at_the_computer (string sender) throws Error {
        var reply = yield bus.call ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                    "GetConnectionUnixUser", new Variant ("(s)", sender), new VariantType ("(u)"),
                                    DBusCallFlags.NONE, -1);
        uint32 uid;
        reply.get ("(u)", out uid);

        reply = yield bus.call ("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager",
                                "GetUser", new Variant ("(u)", uid), new VariantType ("(o)"), DBusCallFlags.NONE, -1);
        string path;
        reply.get ("(o)", out path);

        reply = yield bus.call ("org.freedesktop.login1", path, "org.freedesktop.DBus.Properties", "Get",
                                new Variant ("(ss)", "org.freedesktop.login1.User", "State"),
                                new VariantType ("(v)"), DBusCallFlags.NONE, -1);
        return reply.get_child_value (0).get_variant ().get_string () == "active";
    }
}
