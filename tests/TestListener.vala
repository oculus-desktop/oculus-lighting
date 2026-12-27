/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The music listener, with stand-ins for pw-dump, pw-record and pw-link and for the service. No sound server is
 * reached and nothing is recorded. */
using Lighting;

private const string NAME = "com.oculusdesktop.Lighting1";
private const string PATH = "/com/oculusdesktop/Lighting1";

[DBus (name = "com.oculusdesktop.Lighting1")]
private class FakeService : Object {
    public bool audio_wanted { get; set; }
    public bool audio_scan { get; set; }
    public string audio_source { get; set; default = ""; }

    [DBus (visible = false)]
    public string sources = "";
    [DBus (visible = false)]
    public uint told = 0;
    [DBus (visible = false)]
    public uint fed = 0;
    [DBus (visible = false)]
    public double loudest = 0;

    public void feed_audio_sources (string json) throws Error {
        sources = json;
        told++;
    }

    public void feed_audio_levels (double[] levels) throws Error {
        assert_cmpint (levels.length, CompareOperator.EQ, Spectrum.BANDS + Spectrum.EXTRAS);
        foreach (var level in levels) {
            loudest = double.max (loudest, level);
        }

        fed++;
    }
}

private const string DUMP = """[
  {"type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Sink",
     "node.name": "speakers", "node.description": "Speakers"}}},
  {"type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Source",
     "node.name": "webcam", "node.description": "Webcam"}}},
  {"type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Stream/Output/Audio",
     "node.name": "player", "application.name": "Player"}}}
]""";

private string recordings () {
    return Support.read_file (Path.build_filename (Support.directory (), "recorded"));
}

private string links () {
    return Support.read_file (Path.build_filename (Support.directory (), "linked"));
}

private uint lines (string text) {
    return text == "" ? 0 : text.split ("\n").length - 1;
}

private string last_recording () {
    var all = recordings ().split ("\n");
    return all.length > 1 ? all[all.length - 2] : "";
}

private void announce (DBusConnection bus) {
    try {
        bus.emit_signal (null, PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                         new Variant ("(sa{sv}as)", NAME, (VariantBuilder?) null, (VariantBuilder?) null));
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private void test_listens () {
    var dir = Support.directory ();
    var dump = Path.build_filename (dir, "dump.json");
    var tone = Path.build_filename (dir, "tone.raw");
    Support.write_file (dump, DUMP);

    // A second of a 440 Hz tone, then three of silence from a recorder that stays open
    var samples = new uint8[Spectrum.RATE * 2 * 4];
    for (int i = 0; i < Spectrum.RATE; i++) {
        var value = (int16) (16000 * Math.sin (2 * Math.PI * 440 * i / Spectrum.RATE));
        samples[i * 2] = (uint8) value;
        samples[i * 2 + 1] = (uint8) (value >> 8);
    }

    try {
        FileUtils.set_data (tone, samples);
    } catch (FileError e) {
        error ("%s", e.message);
    }

    Support.fake_program ("pw-dump", "cat '%s'\n".printf (dump));
    Support.fake_program ("pw-record", "echo \"$*\" >> '%s/recorded'\ncat '%s'\nexec sleep 60\n".printf (dir, tone));
    Support.fake_program ("pw-link", """if [ "$1" = -o ]; then
  printf 'player:output_FL\nplayer:output_FR\nother:output_FL\n'
else
  echo "$1 $2" >> '%s/linked'
fi
""".printf (dir));

    DBusConnection bus;
    var service = new FakeService ();
    var has_name = false;
    try {
        bus = Bus.get_sync (BusType.SESSION);
        bus.register_object (PATH, service);
    } catch (Error e) {
        error ("%s", e.message);
    }

    var name_id = Bus.own_name_on_connection (bus, NAME, BusNameOwnerFlags.NONE, () => { has_name = true; });
    Support.wait_until (() => has_name, "the fake service");

    var listener = new Listener (bus);
    Support.wait_ms (300);
    // Nothing is looked at or recorded until asked
    assert_cmpint64 ((int64) service.told, CompareOperator.EQ, 0);
    assert_cmpstr (recordings (), CompareOperator.EQ, "");

    // Someone is choosing: what can be heard is found, still with nothing recorded
    service.audio_scan = true;
    announce (bus);
    Support.wait_until (() => service.told == 1, "the sources");
    var found = AudioSources.from_json (service.sources);
    assert_cmpint (found.length, CompareOperator.EQ, 3);
    assert_cmpstr (found[0].id, CompareOperator.EQ, "speakers");
    assert_cmpstr (found[1].id, CompareOperator.EQ, "app:Player");
    assert_cmpstr (found[2].id, CompareOperator.EQ, "webcam");
    assert_cmpstr (recordings (), CompareOperator.EQ, "");

    // A music effect goes on: what is playing is recorded and its loudness sent
    service.audio_scan = false;
    service.audio_wanted = true;
    announce (bus);
    Support.wait_until (() => service.fed >= 20, "levels");
    assert_cmpint64 ((int64) lines (recordings ()), CompareOperator.EQ, 1);
    assert_true (last_recording ().contains ("stream.capture.sink = true"));
    assert_false (last_recording ().contains ("--target"));
    assert_cmpfloat (service.loudest, CompareOperator.EQ, 1.0);
    // Passive: listening does not keep the sound card awake
    assert_true (last_recording ().contains ("node.passive = true"));
    // 120 blocks arrive: the tone, its tail and a second of silence are sent, and the rest of the silence is not
    Support.wait_ms (500);
    var sent = service.fed;
    assert_cmpint64 ((int64) sent, CompareOperator.GE, 60);
    assert_cmpint64 ((int64) sent, CompareOperator.LT, 100);

    // A microphone the user picked
    service.audio_source = "webcam";
    announce (bus);
    Support.wait_until (() => lines (recordings ()) == 2, "the chosen input");
    assert_true (last_recording ().contains ("--target webcam"));
    assert_false (last_recording ().contains ("capture.sink"));
    // A microphone runs only while something captures from it
    assert_false (last_recording ().contains ("node.passive"));

    // One program: connected to nothing by itself, then linked to its streams
    service.audio_source = "app:Player";
    announce (bus);
    Support.wait_until (() => lines (recordings ()) == 3 && lines (links ()) >= 2, "the links");
    assert_true (last_recording ().contains ("node.autoconnect = false"));
    assert_false (last_recording ().contains ("--target"));
    assert_true (links ().contains ("player:output_FL oculus-lighting-audio:input_MONO"));
    assert_true (links ().contains ("player:output_FR oculus-lighting-audio:input_MONO"));
    assert_false (links ().contains ("other:"));

    // Something that is not there falls back to what is playing; so does a name that is not safe to pass on
    service.audio_source = "gone";
    announce (bus);
    Support.wait_until (() => lines (recordings ()) == 4, "the fallback");
    assert_false (last_recording ().contains ("--target"));
    service.audio_source = "--help";
    announce (bus);
    Support.wait_ms (300);
    assert_cmpint64 ((int64) lines (recordings ()), CompareOperator.EQ, 4);

    // A device that appears with a name that is not text is still listed, and the chosen one is picked up
    service.audio_source = "headset";
    var parts = DUMP.replace ("webcam", "headset").split ("Webcam");
    Support.write_file (dump, parts[0] + "Pok\xe9mon" + parts[1]);
    announce (bus);
    Support.wait_until (() => last_recording ().contains ("--target headset"), "the new device", 20);
    assert_true (service.sources.contains ("headset"));
    assert_true (service.sources.validate ());

    // Off again: the recorder stops and no more levels are sent
    service.audio_wanted = false;
    announce (bus);
    Support.wait_ms (500);
    var fed = service.fed;
    Support.wait_ms (300);
    assert_true (service.fed == fed);

    // On, and then the service disappears
    service.audio_wanted = true;
    announce (bus);
    Support.wait_until (() => service.fed > fed, "levels again");
    Bus.unown_name (name_id);
    Support.wait_ms (500);
    fed = service.fed;
    Support.wait_ms (300);
    assert_true (service.fed == fed);
}

public int main (string[] args) {
    if (!Support.isolate ()) {
        return 77;
    }

    Test.init (ref args);
    Test.add_func ("/listener", test_listens);
    var status = Test.run ();
    Support.finish ();
    return status;
}
