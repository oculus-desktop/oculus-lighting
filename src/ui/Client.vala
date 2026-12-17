/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The service, as the Settings page and the app see it */
[DBus (name = "com.oculusdesktop.Lighting1")]
private interface Lighting.Remote : Object {
    public signal void changed ();

    public abstract bool available { get; }
    public abstract bool detecting { get; }
    public abstract bool detect_smbus { get; }
    public abstract uint api_version { get; }
    public abstract string audio_source { owned get; }
    public abstract string audio_sources { owned get; }
    public abstract int audio_delay { get; }
    public abstract int audio_gain { get; }

    public abstract async string get_devices () throws Error;
    public abstract async void set_devices (string[] keys, string change) throws Error;
    public abstract async void set_detect_smbus (bool enabled) throws Error;
    public abstract async void set_audio_source (string source) throws Error;
    public abstract async void set_audio_tuning (int delay_ms, int gain) throws Error;
    public abstract void request_audio_scan () throws Error;
    public abstract double[] get_audio_levels () throws Error;
}

public class Lighting.DeviceInfo : Object {
    public Device device = new Device ();
    /* Modes the device runs by itself */
    public string[] hardware_modes = {};
    /* We can set each LED, so our own effects work */
    public bool effects;
    /* Null while the user has not changed anything */
    public DeviceSettings? settings;

    public unowned string key {
        get { return device.key; }
    }

    /* A header that can be any length does not know how many lights are plugged into it, so until it is told, effects
     * have nothing to show on. A deliberate single light counts as told. */
    public bool zone_unset (uint zone) {
        if (zone >= device.zones.length || !device.zones[zone].resizable) {
            return false;
        }

        var told = settings != null && settings.sizes.contains (zone);
        var size = told ? settings.sizes.lookup (zone) : device.zones[zone].leds_count;
        return size == 0 || (!told && size <= 1);
    }

    /* Some header here has not been told its length */
    public bool has_unset_zone {
        get {
            for (uint i = 0; i < device.zones.length; i++) {
                if (zone_unset (i)) {
                    return true;
                }
            }

            return false;
        }
    }

    public string icon_name {
        owned get {
            switch (device.kind) {
                case 0: return "computer";
                case 1: return "computer";
                case 2: return "video-display";
                case 5: return "input-keyboard";
                case 6: return "input-mouse";
                case 8: return "audio-headphones";
                case 10: return "input-gaming";
                case 12: return "audio-speakers";
                case 19: return "computer-laptop";
                case 20: return "video-display";
                default: return "dialog-information";
            }
        }
    }

    public static DeviceInfo from_json (Json.Object object) {
        var info = new DeviceInfo ();
        var device = info.device;
        device.key = object.get_string_member_with_default ("key", "");
        device.name = object.get_string_member_with_default ("name", "");
        device.vendor = object.get_string_member_with_default ("vendor", "");
        device.kind = (int) object.get_int_member_with_default ("kind", DEVICE_UNKNOWN);
        info.effects = object.get_boolean_member_with_default ("effects", false);

        if (object.has_member ("modes")) {
            var modes = object.get_array_member ("modes");
            var names = new string[modes.get_length ()];
            for (uint i = 0; i < names.length; i++) {
                names[i] = modes.get_object_element (i).get_string_member_with_default ("name", "");
            }

            info.hardware_modes = names;
        }

        if (object.has_member ("zones")) {
            var zones = object.get_array_member ("zones");
            for (uint i = 0; i < zones.get_length (); i++) {
                var entry = zones.get_object_element (i);
                var zone = new Zone ();
                zone.name = entry.get_string_member_with_default ("name", "");
                zone.leds_count = (uint) entry.get_int_member_with_default ("count", 0);
                zone.leds_min = (uint) entry.get_int_member_with_default ("min", zone.leds_count);
                zone.leds_max = (uint) entry.get_int_member_with_default ("max", zone.leds_count);
                zone.matrix_width = (uint) entry.get_int_member_with_default ("width", 0);
                if (entry.has_member ("matrix")) {
                    var matrix = entry.get_array_member ("matrix");
                    var cells = new uint32[matrix.get_length ()];
                    for (uint cell = 0; cell < cells.length; cell++) {
                        var value = matrix.get_int_element (cell);
                        cells[cell] = value < 0 ? uint32.MAX : (uint32) value;
                    }

                    zone.matrix = cells;
                }

                device.zones.add (zone);
            }
        }

        if (object.has_member ("leds")) {
            var leds = object.get_array_member ("leds");
            var names = new string[leds.get_length ()];
            for (uint i = 0; i < names.length; i++) {
                names[i] = leds.get_string_element (i);
            }

            device.led_names = names;
        }

        if (object.has_member ("settings")) {
            info.settings = new DeviceSettings ();
            var settings = object.get_object_member ("settings");
            info.settings.merge (settings);
            // One colour for everything replaces the parts, so read those again on top
            var parts = new Json.Object ();
            foreach (unowned string name in new string[] { "zones", "leds", "sizes" }) {
                if (settings.has_member (name)) {
                    parts.set_member (name, settings.get_member (name).copy ());
                }
            }

            info.settings.merge (parts);
        }

        return info;
    }
}

public class Lighting.Client : Object {
    /* The devices, their settings or the service's state changed */
    public signal void updated ();
    public signal void failed (string message);

    public GenericArray<DeviceInfo> devices { get; private set; default = new GenericArray<DeviceInfo> (); }
    /* The service is there and has the device server */
    public bool available { get; private set; }
    public bool detecting { get; private set; }
    public bool detect_smbus { get; private set; default = true; }
    /* What the service understands: 2 has color schemes. An older one has none, so none are offered. */
    public uint api_version { get; private set; default = 1; }
    /* What the music effects listen to ("" for the monitor of the default output) and what else could be. Needs
     * version 3; the list is empty until a music effect has been on. */
    public string audio_source { get; private set; default = ""; }
    public GenericArray<AudioSource> audio_sources { get; private set; default = new GenericArray<AudioSource> (); }
    /* How late the lights follow the audio (ms) and how hard it drives them (0 to 100, 50 as it is) */
    public int audio_delay { get; private set; default = 0; }
    public int audio_gain { get; private set; default = 50; }
    private int64 scan_asked = 0;
    /* Set once the first answer is in, so views don't flash "nothing found" */
    public bool loaded { get; private set; }

    private class Change {
        public string[] keys;
        public Json.Object change;
    }

    private Remote? remote;
    private bool loading = false;
    private bool load_again = false;
    private HashTable<string, Change> pending = new HashTable<string, Change> (str_hash, str_equal);
    private uint send_source = 0;
    private uint sending = 0;

    /* A change of ours is still on its way, so what the service says may be older than what the controls show */
    public bool busy {
        get { return send_source != 0 || sending > 0; }
    }

    construct {
        connect_service.begin ();
    }

    private async void connect_service () {
        // Tests serve on the session bus
        var bus = Environment.get_variable ("OCULUS_LIGHTING_TEST") != null ? BusType.SESSION : BusType.SYSTEM;
        try {
            remote = yield Bus.get_proxy (bus, "com.oculusdesktop.Lighting1", "/com/oculusdesktop/Lighting1");
            remote.changed.connect (() => load.begin ());
            ((DBusProxy) remote).notify["g-name-owner"].connect (() => load.begin ());
            yield load ();
        } catch (Error e) {
            warning ("Reaching the lighting service: %s", e.message);
            loaded = true;
            updated ();
        }
    }

    private async void load () {
        if (loading) {
            load_again = true;
            return;
        }

        loading = true;
        do {
            load_again = false;
            var found = new GenericArray<DeviceInfo> ();
            try {
                var root = json_parse_object (yield remote.get_devices ());
                if (root != null && root.has_member ("devices")) {
                    var list = root.get_array_member ("devices");
                    for (uint i = 0; i < list.get_length (); i++) {
                        found.add (DeviceInfo.from_json (list.get_object_element (i)));
                    }
                }

                available = remote.available;
                detecting = remote.detecting;
                detect_smbus = remote.detect_smbus;
                api_version = remote.api_version;
                if (api_version >= 3) {
                    audio_source = remote.audio_source;
                    audio_sources = AudioSources.from_json (remote.audio_sources);
                    audio_delay = remote.audio_delay;
                    audio_gain = remote.audio_gain;
                }
            } catch (Error e) {
                debug ("Listing devices: %s", e.message);
                available = false;
                detecting = false;
            }

            devices = found;
        } while (load_again);

        loading = false;
        loaded = true;
        look_for_audio ();
        updated ();
    }

    public DeviceInfo? find (string key) {
        foreach (unowned var info in devices) {
            if (info.key == key) {
                return info;
            }
        }

        return null;
    }

    /* Changes the settings of @keys, or of every device for an empty list. Calls close together, as from a slider,
     * are sent as one. */
    public void change (string[] keys, Json.Object values) {
        var id = string.joinv (",", keys);
        var entry = pending[id];
        if (entry == null) {
            entry = new Change ();
            entry.keys = keys;
            entry.change = new Json.Object ();
            pending[id] = entry;
        }

        foreach (unowned string name in values.get_members ()) {
            /* Owned by @values; a plain var would free it */
            unowned var node = values.get_member (name);
            if (node.get_node_type () == Json.NodeType.OBJECT && entry.change.has_member (name)) {
                var merged = entry.change.get_object_member (name);
                var more = node.get_object ();
                foreach (unowned string inner in more.get_members ()) {
                    merged.set_member (inner, more.get_member (inner).copy ());
                }
            } else {
                entry.change.set_member (name, node.copy ());
            }
        }

        if (send_source == 0) {
            send_source = Timeout.add (80, () => {
                send_source = 0;
                send.begin ();
                return Source.REMOVE;
            });
        }
    }

    private async void send () {
        var batch = new GenericArray<Change> ();
        pending.foreach ((id, entry) => batch.add (entry));
        pending.remove_all ();
        sending++;
        foreach (unowned var entry in batch) {
            try {
                yield remote.set_devices (entry.keys, json_to_string (entry.change));
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                failed (e.message);
            }
        }

        sending--;
        if (!busy) {
            yield load ();
        }
    }

    /* Sets how late the lights follow the audio and how hard it drives them */
    public async void tune_audio (int delay_ms, int gain) {
        try {
            yield remote.set_audio_tuning (delay_ms, gain);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            failed (e.message);
        }
    }

    /* Asks for the list of what can be heard to be kept current for a while; fine to call often */
    public void look_for_audio () {
        var now = get_monotonic_time ();
        if (api_version >= 3 && now - scan_asked > 20 * TimeSpan.SECOND && remote != null) {
            scan_asked = now;
            try {
                remote.request_audio_scan ();
            } catch (Error e) {
                debug ("Asking to look for audio: %s", e.message);
            }
        }
    }

    /* The loudness of each band now, for a meter; empty when nothing is heard */
    public double[] audio_levels () {
        try {
            return remote != null && api_version >= 3 ? remote.get_audio_levels () : new double[0];
        } catch (Error e) {
            return new double[0];
        }
    }

    public async void choose_audio_source (string source) {
        try {
            yield remote.set_audio_source (source);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            failed (e.message);
        }
    }

    public async void set_smbus (bool enabled) {
        try {
            yield remote.set_detect_smbus (enabled);
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            failed (e.message);
        }
    }
}
