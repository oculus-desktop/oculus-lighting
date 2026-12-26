/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The service against a fake device server: what reaches the hardware, what the bus says, and who may change it */
using Lighting;

private const string NAME = "com.oculusdesktop.Lighting1";
private const string PATH = "/com/oculusdesktop/Lighting1";

/* A fresh service in front of a fresh fake server for each case that asks for one */
private Fake.Backend? backend = null;

private void backend_up () {
    backend = new Fake.Backend ();
}

private void backend_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (backend == null) {
        return;
    }

    backend.stop ();
    backend = null;
}

private void change (Fake.Backend backend, string device, string json) {
    backend.engine.update (backend.engine.find (backend.key (device)), json_parse_object (json));
}

private void test_applies_settings () {
    var server = backend.server;
    // Nothing is written to a device the user has not touched
    assert_cmpint64 ((int64) server.count (Protocol.Packet.UPDATE_MODE), CompareOperator.EQ, 0);
    assert_cmpint64 ((int64) server.count (Protocol.Packet.UPDATE_LEDS), CompareOperator.EQ, 0);

    change (backend, "Test Keyboard", """{"color":"#ff0000","brightness":50}""");
    Support.wait_until (() => server.leds (1).length == 5, "the keyboard's colors");
    assert_cmpstr (server.mode (1).name, CompareOperator.EQ, "Direct");
    // Direct has no brightness of its own, so the colors are dimmed
    foreach (var color in server.leds (1)) {
        assert_true (color == Colors.rgb (128, 0, 0));
    }

    change (backend, "Test Keyboard", """{"on":false}""");
    Support.wait_until (() => server.mode (1).name == "Off", "lights off");

    change (backend, "Test Keyboard",
            """{"on":true,"effect":"hardware:Wave","color":"#00ff00","color2":"#0000ff","brightness":50,"speed":30}""");
    Support.wait_until (() => server.mode (1).name == "Wave", "the built in effect");
    var wave = server.mode (1);
    assert_cmpint64 ((int64) wave.brightness, CompareOperator.EQ, 100);
    assert_cmpint64 ((int64) wave.speed, CompareOperator.EQ, 3);
    // It has a brightness of its own, so the colors are left alone
    assert_true (wave.colors[0] == Colors.rgb (0, 255, 0));
    assert_true (wave.colors[1] == Colors.rgb (0, 0, 255));

    // One color for everything
    change (backend, "Test Mouse", """{"color":"#0000ff","brightness":25}""");
    Support.wait_until (() => server.mode (3) != null, "the mouse");
    assert_cmpstr (server.mode (3).name, CompareOperator.EQ, "Static");
    assert_cmpint64 ((int64) (server.mode (3).brightness), CompareOperator.EQ, 50);
    assert_true (server.mode (3).colors[0] == Colors.rgb (0, 0, 255));
    change (backend, "Test Mouse", """{"on":false}""");
    Support.wait_until (() => server.mode (3).name == "Off", "the mouse off");
}

private void test_resizes_header () {
    var key = backend.key ("Test Board");
    change (backend, "Test Board", """{"color":"#ff0000","sizes":{"0":12,"9":3}}""");
    Support.wait_until (() => backend.server.leds (2).length == 14, "the longer header");
    assert_cmpint64 ((int64) (backend.engine.find (key).zones[0].leds_count), CompareOperator.EQ, 12);
    // Resizing does not make it another device
    assert_true (backend.key ("Test Board") == key);
    assert_cmpint64 ((int64) backend.server.count (Protocol.Packet.RESIZE_ZONE), CompareOperator.EQ, 1);
}

private void test_animates () {
    var server = backend.server;
    change (backend, "Test Keyboard", """{"effect":"rainbow","speed":100}""");
    Support.wait_until (() => server.count (Protocol.Packet.UPDATE_LEDS) >= 4, "frames");

    backend.engine.prepare_for_sleep (true);
    Support.wait_ms (100);
    var asleep = server.count (Protocol.Packet.UPDATE_LEDS);
    Support.wait_ms (200);
    assert_true (server.count (Protocol.Packet.UPDATE_LEDS) == asleep);

    // Waking draws again and looks for devices anew
    backend.engine.prepare_for_sleep (false);
    Support.wait_until (() => server.count (Protocol.Packet.UPDATE_LEDS) > asleep + 2, "frames after sleep");
    Support.wait_until (() => server.count (Protocol.Packet.RESCAN) == 1, "a rescan");

    // A still effect is written once
    change (backend, "Test Keyboard", """{"effect":"solid"}""");
    Support.wait_ms (100);
    var still = server.count (Protocol.Packet.UPDATE_LEDS);
    Support.wait_ms (200);
    assert_true (server.count (Protocol.Packet.UPDATE_LEDS) == still);
}

private void test_waits_for_slow_device () {
    var server = backend.server;
    server.acknowledge = false;
    change (backend, "Test Keyboard", """{"effect":"rainbow","speed":100}""");
    Support.wait_ms (300);
    // The mode and the first frame, and no more until the device has caught up
    assert_cmpint64 ((int64) server.count (Protocol.Packet.UPDATE_LEDS), CompareOperator.EQ, 1);
}

private void test_follows_the_server () {
    var server = backend.server;
    var engine = backend.engine;
    uint changes = 0;
    engine.changed.connect (() => changes++);

    server.send (0, Protocol.Packet.DETECTION_STARTED, {});
    Support.wait_until (() => engine.detecting, "detection to start");
    var listed = server.count (Protocol.Packet.CONTROLLER_COUNT);
    server.devices.remove_index (2);
    server.send (0, Protocol.Packet.DETECTION_COMPLETE, {});
    server.send (0, Protocol.Packet.DEVICE_LIST_UPDATED, {});
    Support.wait_until (() => !engine.detecting && engine.devices.length == 2, "the new list");
    // Announcements close together are read once
    assert_true (server.count (Protocol.Packet.CONTROLLER_COUNT) == listed + 1);
    assert_cmpint64 ((int64) changes, CompareOperator.GE, 2);

    server.drop ();
    Support.wait_until (() => !engine.client.connected, "the loss to be seen");
    assert_cmpint (engine.devices.length, CompareOperator.EQ, 0);
    assert_false (engine.detecting);
    Support.wait_until (() => server.connections == 2 && engine.devices.length == 2, "a reconnect");
}

private void test_refuses_bad_server () {
    var dir = Support.directory ();
    var server = new Fake.Server (Path.build_filename (dir, "old.sock"));
    server.version = 3;
    var store = new Store (Path.build_filename (dir, "old-state.json"));
    var engine = new Engine (store, server.path);
    engine.start ();
    Support.wait_until (() => server.count (Protocol.Packet.PROTOCOL_VERSION) == 1 && !engine.client.connected,
                        "an old server to be left");
    assert_cmpint64 ((int64) server.count (Protocol.Packet.CLIENT_FLAGS), CompareOperator.EQ, 0);
    // It tries again, and a current server is then accepted
    server.version = Protocol.VERSION;
    Support.wait_until (() => server.count (Protocol.Packet.CONTROLLER_COUNT) == 1, "a second try");
    assert_true (engine.client.connected);

    // Something that is not a packet ends the connection
    server.send_raw ("this is not a packet".data);
    Support.wait_until (() => !engine.client.connected, "garbage to be refused");
    Support.wait_until (() => engine.client.connected, "a reconnect");

    // So does a packet claiming to be huge
    server.send_raw (Protocol.header (0, Protocol.Packet.ACK, Protocol.MAX_SIZE + 1));
    Support.wait_until (() => !engine.client.connected, "a huge packet to be refused");
    server.stop ();
    engine.client.close ();
}

private Variant? call (DBusConnection bus, string method, Variant? args, out DBusError? failure,
                       string iface = NAME) {
    var done = false;
    Variant? reply = null;
    DBusError? problem = null;
    bus.call.begin (NAME, PATH, iface, method, args, null, DBusCallFlags.NONE, -1, null, (obj, res) => {
        try {
            reply = bus.call.end (res);
        } catch (Error e) {
            problem = new DBusError.FAILED (DBusError.get_remote_error (e) ?? e.message);
        }

        done = true;
    });
    Support.wait_until (() => done, method);
    failure = problem;
    return reply;
}

private Variant ok (DBusConnection bus, string method, Variant? args, string iface = NAME) {
    DBusError? failure;
    var reply = call (bus, method, args, out failure, iface);
    if (failure != null) {
        error ("%s: %s", method, failure.message);
    }

    return reply;
}

private string refusal (DBusConnection bus, string method, Variant? args) {
    DBusError? failure;
    call (bus, method, args, out failure);
    assert_true (failure != null);
    return failure.message;
}

private Variant property (DBusConnection bus, string name) {
    var reply = ok (bus, "Get", new Variant ("(ss)", NAME, name), "org.freedesktop.DBus.Properties");
    return reply.get_child_value (0).get_variant ();
}

private Variant keys (string[] list) {
    return new Variant.strv (list);
}

private DBusConnection other_connection () {
    try {
        return new DBusConnection.for_address_sync (Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private void test_bus_interface () {
    var bus = other_connection ();
    var said = new GenericSet<string> (str_hash, str_equal);
    bus.signal_subscribe (null, "org.freedesktop.DBus.Properties", "PropertiesChanged", PATH, null,
                          DBusSignalFlags.NONE, (c, sender, path, iface, name, args) => {
        var changed = args.get_child_value (1);
        for (int i = 0; i < changed.n_children (); i++) {
            string property;
            Variant value;
            changed.get_child (i, "{sv}", out property, out value);
            said.add (property);
        }
    });

    assert_cmpint64 ((int64) property (bus, "ApiVersion").get_uint32 (), CompareOperator.EQ, 3);
    assert_true (property (bus, "Available").get_boolean ());

    var json = ok (bus, "GetDevices", null).get_child_value (0).get_string ();
    var list = json_parse_object (json).get_array_member ("devices");
    assert_cmpint64 ((int64) list.get_length (), CompareOperator.EQ, 3);
    var first = list.get_object_element (0);
    assert_cmpstr (first.get_string_member ("name"), CompareOperator.EQ, "Test Keyboard");
    assert_true (first.get_boolean_member ("effects"));
    // The modes we drive ourselves are not offered
    assert_cmpint64 ((int64) first.get_array_member ("modes").get_length (), CompareOperator.EQ, 1);
    assert_false (first.has_member ("settings"));

    var keyboard = backend.key ("Test Keyboard");
    ok (bus, "SetDevices", new Variant ("(@ass)", keys ({ keyboard }), """{"color":"#ff0000"}"""));
    assert_true (backend.settings ("Test Keyboard").color == Colors.rgb (255, 0, 0));
    assert_null (backend.settings ("Test Mouse"));
    ok (bus, "SetDevices", new Variant ("(@ass)", keys ({}), """{"effect":"spectrum"}"""));
    assert_true (backend.settings ("Test Mouse").effect == EFFECT_SPECTRUM);
    Support.wait_until (() => "AudioWanted" in said, "the announcement");
    assert_true (property (bus, "AudioWanted").get_boolean ());
    assert_cmpstr (refusal (bus, "SetDevices", new Variant ("(@ass)", keys ({}), "[1]")), CompareOperator.EQ, "org.freedesktop.DBus.Error.InvalidArgs");

    ok (bus, "SetAudioSource", new Variant ("(s)", "alsa_input.test"));
    assert_cmpstr (property (bus, "AudioSource").get_string (), CompareOperator.EQ, "alsa_input.test");
    assert_cmpstr (refusal (bus, "SetAudioSource", new Variant ("(s)", "--target")), CompareOperator.EQ, "org.freedesktop.DBus.Error.InvalidArgs");
    assert_cmpstr (backend.store.audio_source, CompareOperator.EQ, "alsa_input.test");

    ok (bus, "SetAudioTuning", new Variant ("(ii)", 5000, -3));
    assert_cmpint (property (bus, "AudioDelay").get_int32 (), CompareOperator.EQ, LevelQueue.MAX_DELAY_MS);
    assert_cmpint (property (bus, "AudioGain").get_int32 (), CompareOperator.EQ, 0);
    ok (bus, "SetAudioTuning", new Variant ("(ii)", 0, 50));

    assert_false (property (bus, "AudioScan").get_boolean ());
    ok (bus, "RequestAudioScan", null);
    ok (bus, "RequestAudioScan", null);
    assert_true (property (bus, "AudioScan").get_boolean ());

    var sources = """[{"id":"sink","name":"Speakers","kind":"monitor"},{"id":"-bad","kind":"monitor"}]""";
    ok (bus, "FeedAudioSources", new Variant ("(s)", sources));
    var kept = AudioSources.from_json (property (bus, "AudioSources").get_string ());
    assert_cmpint (kept.length, CompareOperator.EQ, 1);
    assert_cmpstr (kept[0].name, CompareOperator.EQ, "Speakers");

    double[] levels = new double[40];
    levels[0] = 0.75;
    var array = new Variant[40];
    for (int i = 0; i < 40; i++) {
        array[i] = new Variant.double (levels[i]);
    }

    ok (bus, "FeedAudioLevels", new Variant.tuple ({ new Variant.array (VariantType.DOUBLE, array) }));
    var meter = ok (bus, "GetAudioLevels", null).get_child_value (0);
    assert_cmpint64 ((int64) meter.n_children (), CompareOperator.EQ, 32);
    assert_cmpfloat (meter.get_child_value (0).get_double (), CompareOperator.EQ, 0.75);

    assert_true (!property (bus, "DetectSmbus").get_boolean () == false);
    ok (bus, "SetDetectSmbus", new Variant ("(b)", false));
    assert_false (backend.store.detect_smbus);
    Support.wait_until (() => backend.server.count (Protocol.Packet.RESCAN) == 1, "the rescan");
    var setting = backend.server.last (Protocol.Packet.MODIFY_SETTINGS);
    assert_true (((string) setting.payload).contains ("\"oculus_detect_i2c\":false"));
    ok (bus, "SetDetectSmbus", new Variant ("(b)", false));
    Support.wait_ms (100);
    assert_cmpint64 ((int64) backend.server.count (Protocol.Packet.RESCAN), CompareOperator.EQ, 1);
}

private struct Subject {
    public string kind;
    public HashTable<string, Variant> details;
}

private struct Verdict {
    public bool authorized;
    public bool challenge;
    public HashTable<string, string> details;
}

[DBus (name = "org.freedesktop.PolicyKit1.Authority")]
private class FakePolkit : Object {
    [DBus (visible = false)]
    public bool allow = false;
    [DBus (visible = false)]
    public string asked = "";

    public Verdict check_authorization (Subject subject, string action_id, HashTable<string, string> details,
                                        uint32 flags, string cancellation_id) throws Error {
        asked = action_id;
        return Verdict () {
            authorized = allow, challenge = false, details = new HashTable<string, string> (str_hash, str_equal)
        };
    }
}

[DBus (name = "org.freedesktop.login1.Manager")]
private class FakeLogind : Object {
    [DBus (visible = false)]
    public uint asked = 0;

    public ObjectPath get_user (uint32 uid) throws Error {
        asked++;
        return new ObjectPath ("/org/freedesktop/login1/user/test");
    }
}

[DBus (name = "org.freedesktop.login1.User")]
private class FakeUser : Object {
    public string state { get; set; default = "online"; }
}

/* A service that checks its callers, with stand-ins for polkit and logind on the system bus */
private FakePolkit? polkit = null;
private FakeLogind? logind = null;
private FakeUser? user = null;
private DBusConnection? system_bus = null;
private uint[] system_names;

private void permission_up () {
    polkit = new FakePolkit ();
    logind = new FakeLogind ();
    user = new FakeUser ();
    system_bus = other_connection ();
    var names = 0;
    try {
        system_bus.register_object ("/org/freedesktop/PolicyKit1/Authority", polkit);
        system_bus.register_object ("/org/freedesktop/login1", logind);
        system_bus.register_object ("/org/freedesktop/login1/user/test", user);
    } catch (IOError e) {
        error ("%s", e.message);
    }

    system_names = {};
    foreach (unowned string name in new string[] { "org.freedesktop.PolicyKit1", "org.freedesktop.login1" }) {
        system_names += Bus.own_name_on_connection (system_bus, name, BusNameOwnerFlags.NONE, () => { names++; });
    }

    Support.wait_until (() => names == 2, "the fake system services");
    backend = new Fake.Backend (true);
}

private void permission_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (system_bus == null) {
        return;
    }

    backend_down ();
    foreach (var id in system_names) {
        Bus.unown_name (id);
    }

    system_bus = null;
}

private void test_who_may_change () {
    var bus = other_connection ();

    var everything = new Variant ("(@ass)", keys ({}), """{"color":"#ff0000"}""");
    assert_cmpstr (refusal (bus, "SetDevices", everything), CompareOperator.EQ, "org.freedesktop.DBus.Error.AccessDenied");
    assert_cmpstr (polkit.asked, CompareOperator.EQ, "com.oculusdesktop.lighting.control");
    assert_cmpint64 ((int64) backend.store.devices.size (), CompareOperator.EQ, 0);
    refusal (bus, "SetDetectSmbus", new Variant ("(b)", false));
    refusal (bus, "SetAudioSource", new Variant ("(s)", "sink"));
    refusal (bus, "SetAudioTuning", new Variant ("(ii)", 10, 10));
    assert_true (backend.store.detect_smbus);
    assert_cmpstr (backend.store.audio_source, CompareOperator.EQ, "");
    assert_cmpint (backend.store.audio_delay_ms, CompareOperator.EQ, 0);
    // Reading is open to all
    ok (bus, "GetDevices", null);

    polkit.allow = true;
    ok (bus, "SetDevices", everything);
    assert_cmpint64 ((int64) backend.store.devices.size (), CompareOperator.EQ, 3);

    // Audio only from the session in front of the computer
    var sources = new Variant ("(s)", """[{"id":"sink","name":"Speakers","kind":"monitor"}]""");
    assert_cmpstr (refusal (bus, "FeedAudioSources", sources), CompareOperator.EQ, "org.freedesktop.DBus.Error.AccessDenied");
    assert_cmpstr (backend.service.audio_sources, CompareOperator.EQ, "[]");
    user.state = "active";
    ok (bus, "FeedAudioSources", sources);
    var asked = logind.asked;
    // Asked of logind now and then, not on every call
    ok (bus, "FeedAudioSources", sources);
    assert_true (logind.asked == asked);
    assert_true (backend.service.audio_sources.contains ("Speakers"));
}

/* The client the Settings page and the app use */
private void test_client () {
    var backend = new Fake.Daemon ();
    var client = new Client ();
    var failures = new GenericArray<string> ();
    client.failed.connect ((message) => failures.add (message));
    Support.wait_until (() => client.loaded && client.devices.length == 3, "the devices");
    assert_true (client.available);
    assert_false (client.detecting);
    assert_true (client.detect_smbus);
    assert_cmpint64 ((int64) client.api_version, CompareOperator.EQ, 3);
    assert_cmpint (client.audio_delay, CompareOperator.EQ, 0);
    assert_cmpint (client.audio_gain, CompareOperator.EQ, 50);
    assert_cmpstr (client.audio_source, CompareOperator.EQ, "");

    var keyboard = backend.key ("Test Keyboard");
    var info = client.find (keyboard);
    assert_cmpstr (info.icon_name, CompareOperator.EQ, "input-keyboard");
    assert_true (info.effects);
    assert_null (info.settings);
    assert_cmpint (info.hardware_modes.length, CompareOperator.EQ, 1);
    assert_cmpstr (info.hardware_modes[0], CompareOperator.EQ, "Wave");
    assert_cmpint (info.device.zones[0].matrix.length, CompareOperator.EQ, 6);
    assert_cmpint64 ((int64) info.device.zones[0].matrix[4], CompareOperator.EQ, (int64) uint32.MAX);
    assert_null (client.find ("nothing"));
    var board = client.find (backend.key ("Test Board"));
    assert_true (board.zone_unset (0));
    assert_false (board.zone_unset (1));
    assert_false (board.zone_unset (7));
    assert_true (board.has_unset_zone);
    assert_cmpstr (board.icon_name, CompareOperator.EQ, "computer");
    assert_false (info.has_unset_zone);

    // Changes made close together arrive as one, merged
    client.change ({ keyboard }, json_parse_object ("""{"brightness":30,"zones":{"0":{"color":"#ff0000"}}}"""));
    client.change ({ keyboard }, json_parse_object ("""{"brightness":40,"leds":{"1":"#00ff00"}}"""));
    client.change ({ keyboard }, json_parse_object ("""{"zones":{"1":{"effect":"breathing"}}}"""));
    assert_true (client.busy);
    Support.wait_until (() => !client.busy && client.find (keyboard).settings != null, "the change");
    var settings = client.find (keyboard).settings;
    assert_cmpint64 ((int64) settings.brightness, CompareOperator.EQ, 40);
    assert_true (settings.effect_for_zone (1) == EFFECT_BREATHING);
    assert_cmpstr (settings.zones[0].color, CompareOperator.EQ, "#ff0000");
    assert_true (settings.leds[1] == Colors.rgb (0, 255, 0));
    assert_null (client.find (backend.key ("Test Mouse")).settings);

    client.change ({ backend.key ("Test Board") }, json_parse_object ("""{"sizes":{"0":1}}"""));
    Support.wait_until (() => !client.find (backend.key ("Test Board")).zone_unset (0), "one light to count as told");

    client.tune_audio.begin (120, 80);
    Support.wait_until (() => client.audio_delay == 120 && client.audio_gain == 80, "the tuning");
    client.choose_audio_source.begin ("sink");
    Support.wait_until (() => client.audio_source == "sink", "the source");
    client.choose_audio_source.begin ("-bad");
    Support.wait_until (() => failures.length == 1, "a refusal");
    // Said without the bus's own prefix
    assert_cmpstr (failures[0], CompareOperator.EQ, "Not an audio source");
    client.set_smbus.begin (false);
    Support.wait_until (() => !client.detect_smbus, "the switch");

    assert_cmpint (client.audio_levels ().length, CompareOperator.EQ, 0);
    backend.feed_levels (0.5);
    assert_cmpfloat (client.audio_levels ()[0], CompareOperator.GT, 0);

    // The service going away
    backend.stop ();
    Support.wait_until (() => !client.available && client.devices.length == 0, "the service to go");
    client.tune_audio.begin (1, 1);
    client.set_smbus.begin (true);
    client.change ({}, json_parse_object ("""{"on":true}"""));
    Support.wait_until (() => failures.length == 4, "the failures to be said");
}

/* The installed daemon, as systemd runs it but on the private bus and with the fake server */
private void test_daemon_program () {
    var dir = Support.directory ();
    var server = new Fake.Server (Path.build_filename (dir, "daemon.sock"));
    server.add_usual_devices ();
    var state = Path.build_filename (dir, "daemon-state.json");
    var program = Environment.get_variable ("LIGHTINGD");
    try {
        var bad = new Subprocess (SubprocessFlags.STDERR_SILENCE, program, "--nonsense");
        bad.wait ();
        assert_cmpint (bad.get_exit_status (), CompareOperator.EQ, 2);

        var daemon = new Subprocess (SubprocessFlags.NONE, program, "--test", "--socket", server.path, "--state", state);
        var bus = other_connection ();
        var present = false;
        Bus.watch_name_on_connection (bus, NAME, BusNameWatcherFlags.NONE, () => { present = true; });
        Support.wait_until (() => present && server.count (Protocol.Packet.CONTROLLER_DATA) == 3, "the daemon");
        ok (bus, "SetDevices", new Variant ("(@ass)", keys ({}), """{"color":"#ff0000"}"""));

        // Waking from sleep looks for devices again
        var login = other_connection ();
        login.emit_signal (null, "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
                           new Variant ("(b)", true));
        // Only signals from logind's name count
        var named = false;
        Bus.own_name_on_connection (login, "org.freedesktop.login1", BusNameOwnerFlags.REPLACE,
                                    () => { named = true; });
        Support.wait_until (() => named, "logind's name");
        login.emit_signal (null, "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
                           new Variant ("(b)", false));
        Support.wait_until (() => server.count (Protocol.Packet.RESCAN) >= 1, "a rescan after sleep");

        daemon.send_signal (Posix.Signal.TERM);
        var ended = false;
        daemon.wait_async.begin (null, () => { ended = true; });
        Support.wait_until (() => ended, "the daemon to stop");
        assert_cmpint (daemon.get_exit_status (), CompareOperator.EQ, 0);
    } catch (Error e) {
        error ("%s", e.message);
    }

    // What was chosen is on disk when it stops
    var store = new Store (state);
    store.load ();
    assert_cmpint64 ((int64) store.devices.size (), CompareOperator.EQ, 3);
    server.stop ();
}

private void test_damaged_state () {
    var path = Path.build_filename (Support.directory (), "damaged.json");
    Support.write_file (path, "{ not json");
    var store = new Store (path);
    Test.expect_message ("oculus-lighting", LogLevelFlags.LEVEL_WARNING, "*damaged*");
    store.load ();
    Test.assert_expected_messages ();
    assert_cmpint64 ((int64) store.devices.size (), CompareOperator.EQ, 0);
    assert_true (store.detect_smbus);
    assert_cmpint (store.audio_gain, CompareOperator.EQ, 50);

    Support.write_file (path, """{"audio_source":"-x","audio_delay_ms":99999,"audio_gain":-1,"devices":{"a":3}}""");
    store.load ();
    assert_cmpstr (store.audio_source, CompareOperator.EQ, "");
    assert_cmpint (store.audio_delay_ms, CompareOperator.EQ, LevelQueue.MAX_DELAY_MS);
    assert_cmpint (store.audio_gain, CompareOperator.EQ, 0);
    assert_cmpint64 ((int64) store.devices.size (), CompareOperator.EQ, 0);
}

public int main (string[] args) {
    if (!Support.isolate ()) {
        return 77;
    }

    Test.init (ref args);
    // Losing the server is warned about, and is what some of these are for
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    var engine = new TestSuite ("engine");
    engine.add (new TestCase ("applies", backend_up, test_applies_settings, backend_down));
    engine.add (new TestCase ("resize", backend_up, test_resizes_header, backend_down));
    engine.add (new TestCase ("animates", backend_up, test_animates, backend_down));
    engine.add (new TestCase ("slow-device", backend_up, test_waits_for_slow_device, backend_down));
    engine.add (new TestCase ("server", backend_up, test_follows_the_server, backend_down));
    TestSuite.get_root ().add_suite ((owned) engine);
    Test.add_func ("/engine/bad-server", test_refuses_bad_server);
    var service = new TestSuite ("service");
    service.add (new TestCase ("interface", backend_up, test_bus_interface, backend_down));
    service.add (new TestCase ("permission", permission_up, test_who_may_change, permission_down));
    TestSuite.get_root ().add_suite ((owned) service);
    Test.add_func ("/store/damaged", test_damaged_state);
    // Last: a client stays on the bus once made, and asks some things without running the main loop, which would
    // stall a service living in this process
    Test.add_func ("/programs/client", test_client);
    Test.add_func ("/programs/daemon", test_daemon_program);
    var status = Test.run ();
    Support.finish ();
    return status;
}
