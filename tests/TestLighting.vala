/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

using Lighting;

private DeviceSettings settings_from (string json) {
    var settings = new DeviceSettings ();
    settings.merge (json_parse_object (json));
    return settings;
}

private void test_colors () {
    assert (Colors.from_hex ("#102030") == 0x00302010);
    assert (Colors.to_hex (0x00302010) == "#102030");
    assert (Colors.from_hex ("red", 7) == 7);
    assert (Colors.from_hex ("#12345g", 7) == 7);
    assert (Colors.scale (Colors.rgb (200, 100, 0), 0.5) == Colors.rgb (100, 50, 0));
    assert (Colors.hue (0) == Colors.rgb (255, 0, 0));
    assert (Colors.hue (1.0 / 3) == Colors.rgb (0, 255, 0));
}

private void test_settings () {
    var settings = settings_from ("""{"color":"#ff0000","brightness":400,"effect":"nonsense","speed":-3}""");
    assert (settings.color == Colors.rgb (255, 0, 0));
    assert (settings.brightness == 100);
    assert (settings.speed == 0);
    assert (settings.effect == EFFECT_SOLID);

    settings.merge (json_parse_object ("""{"zones":{"1":{"color":"#00ff00","effect":"breathing"}},
                                          "leds":{"3":"#0000ff","x":"#0000ff"}}"""));
    assert (settings.animated);
    assert (!settings.wants_audio);
    assert (settings.effect_for_zone (1) == EFFECT_BREATHING);
    assert (settings.effect_for_zone (0) == EFFECT_SOLID);
    assert (settings.leds.size () == 1);
    assert (Effects.base_color (settings, 1, 0) == Colors.rgb (0, 255, 0));
    assert (Effects.base_color (settings, 1, 3) == Colors.rgb (0, 0, 255));

    // Saved and read back
    var again = new DeviceSettings ();
    again.merge (settings.to_json ());
    again.merge (json_parse_object ("""{"zones":{"1":{"color":"#00ff00","effect":"breathing"}},
                                       "leds":{"3":"#0000ff"}}"""));
    assert (json_to_string (again.to_json ()) == json_to_string (settings.to_json ()));

    // One colour for the whole device replaces the parts
    settings.merge (json_parse_object ("""{"color":"#111111","effect":"solid"}"""));
    assert (settings.leds.size () == 0);
    assert (!settings.animated);
}

private void test_store () {
    string dir;
    try {
        dir = DirUtils.make_tmp ("lighting-test-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }

    var path = Path.build_filename (dir, "state.json");
    var store = new Store (path);
    store.detect_smbus = false;
    store.audio_source = "oculus-net.desktop.monitor";
    store.audio_delay_ms = 250;
    store.audio_gain = 70;
    store.devices["abc"] = settings_from ("""{"color":"#ff0000"}""");
    store.devices["abc"].merge (json_parse_object ("""{"leds":{"2":"#00ff00"},"sizes":{"0":30}}"""));
    store.flush ();

    var read = new Store (path);
    read.load ();
    assert (!read.detect_smbus);
    assert (read.audio_source == "oculus-net.desktop.monitor");
    assert (read.audio_delay_ms == 250 && read.audio_gain == 70);
    assert (read.devices["abc"].color == Colors.rgb (255, 0, 0));
    assert (read.devices["abc"].leds[2] == Colors.rgb (0, 255, 0));
    assert (read.devices["abc"].sizes[0] == 30);
    FileUtils.remove (path);
    DirUtils.remove (dir);
}

private const string DUMP = """[
  {"id": 29, "type": "PipeWire:Interface:Node", "info": {"props": {"node.name": "Dummy-Driver"}}},
  {"id": 66, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Sink",
     "node.name": "alsa_output.speakers", "node.description": "Speakers"}}},
  {"id": 40, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Source",
     "node.name": "alsa_input.webcam", "node.description": "Webcam"}}},
  {"id": 41, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Source",
     "node.name": "oculus-net.desktop.monitor", "node.description": "Desktop"}}},
  {"id": 42, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Source",
     "node.name": "-bad", "node.description": "Option in disguise"}}},
  {"id": 171, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Stream/Output/Audio",
     "node.name": "spotify"}}},
  {"id": 172, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Stream/Output/Audio",
     "node.name": "spotify", "application.name": "Spotify"}}},
  {"id": 173, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Stream/Output/Audio",
     "node.name": "Firefox", "application.name": "Spotify"}}},
  {"id": 127, "type": "PipeWire:Interface:Node", "info": {"props": {"media.class": "Audio/Source",
     "node.name": "oculus-lighting-audio"}}},
  {"id": 3, "type": "PipeWire:Interface:Port", "info": {}}
]""";

private void test_audio_sources () {
    // Outputs first, then audio from other computers, then inputs; streams, bad names and ourselves are left out
    var found = AudioSources.parse (DUMP);
    assert (found.length == 4);
    assert (found[0].id == "alsa_output.speakers" && found[0].kind == KIND_MONITOR && found[0].name == "Speakers");
    // A program's streams are one source
    assert (found[1].id == "app:Spotify" && found[1].kind == KIND_APP && found[1].nodes.length == 2);
    assert (found[2].id == "oculus-net.desktop.monitor" && found[2].kind == KIND_REMOTE);
    assert (found[3].id == "alsa_input.webcam" && found[3].kind == KIND_INPUT);
    assert (AudioSources.parse ("not json").length == 0);
    assert (AudioSources.parse ("{}").length == 0);

    // What goes over the bus comes back the same, and nonsense in it is dropped
    var again = AudioSources.from_json (AudioSources.to_json (found));
    assert (again.length == 4 && again[2].id == found[2].id && again[2].kind == KIND_REMOTE && again[1].kind == KIND_APP);
    assert (AudioSources.from_json ("""[{"id":"x","kind":"weird"},{"id":"-x","kind":"input"},{"kind":"input"},3]""").length == 0);
    assert (AudioSources.find (found, "alsa_input.webcam") != null);
    assert (AudioSources.find (found, "nothing") == null);

    assert (AudioSources.is_valid_id ("alsa_output.pci-0000_02_00.1.hdmi-stereo"));
    assert (!AudioSources.is_valid_id (""));
    assert (!AudioSources.is_valid_id ("--target"));
    assert (!AudioSources.is_valid_id ("a\nb"));
}

private void test_level_queue () {
    var queue = new LevelQueue ();
    int64 start = 1000 * TimeSpan.SECOND;
    assert (queue.at (start).length == 0);

    // No delay: what was just sent
    queue.push ({ 0.5, 0.2 }, start);
    assert (queue.at (start)[0] == 0.5);
    assert (queue.at (start + 600 * TimeSpan.MILLISECOND).length == 0);

    // A delay: the lights show what was heard that long ago, and nothing until then
    queue = new LevelQueue ();
    queue.delay_ms = 200;
    for (int i = 0; i < 10; i++) {
        queue.push ({ i / 10.0 }, start + i * 50 * TimeSpan.MILLISECOND);
    }

    assert (queue.at (start + 100 * TimeSpan.MILLISECOND).length == 0 || queue.at (start + 100 * TimeSpan.MILLISECOND)[0] == 0);
    assert (Math.fabs (queue.at (start + 450 * TimeSpan.MILLISECOND)[0] - 0.5) < 0.001);
    assert (Math.fabs (queue.latest (start + 450 * TimeSpan.MILLISECOND)[0] - 0.9) < 0.001);

    // Gain: 50 leaves the levels alone, more lifts them, less lowers them, and never past 1
    assert (LevelQueue.gain_factor (50) == 1.0);
    assert (LevelQueue.gain_factor (100) > 3.9 && LevelQueue.gain_factor (0) < 0.26);
    queue = new LevelQueue ();
    queue.gain = 100;
    queue.push ({ 0.5, 0.1 }, start);
    assert (queue.at (start)[0] == 1.0 && queue.at (start)[1] > 0.39);
    queue.gain = 0;
    queue.push ({ 0.5 }, start + 1);
    assert (queue.at (start + 1)[0] < 0.14);
}

private Device keyboard () {
    var device = new Device ();
    var zone = new Zone ();
    zone.name = "Keyboard";
    zone.leds_count = 4;
    device.zones.add (zone);
    device.led_names = { "1", "2", "3", "4" };
    return device;
}

private void test_effects () {
    var device = keyboard ();
    var positions = Effects.layout (device);
    assert (positions.length == 4);
    assert (positions[0].x == 0 && positions[3].x == 1);

    var settings = settings_from ("""{"color":"#ff0000","color2":"#0000ff"}""");
    var solid = Effects.render (positions, settings, 5.0, {}, 1.0);
    foreach (var color in solid) {
        assert (color == Colors.rgb (255, 0, 0));
    }

    assert (Effects.render (positions, settings, 0, {}, 0.5)[0] == Colors.rgb (128, 0, 0));
    settings.on = false;
    assert (Effects.render (positions, settings, 0, {}, 1.0)[0] == 0);
    settings.on = true;

    // Music effects show the base colour in silence, and only the loud bands otherwise
    settings.effect = EFFECT_SPECTRUM;
    assert (Effects.render (positions, settings, 0, {}, 1.0)[2] == Colors.rgb (255, 0, 0));
    double[] levels = { 1.0, 0.0, 0.0, 0.0 };
    var heard = Effects.render (positions, settings, 0, levels, 1.0);
    assert (heard[0] == Colors.rgb (255, 0, 0));
    assert (Colors.blue (heard[3]) < 20 && Colors.red (heard[3]) == 0);

    // The level meter climbs with loudness: nothing past the first LED when quiet, all of them when loud
    settings.effect = EFFECT_LEVEL;
    double[] quiet = { 0.3, 0.3, 0.3, 0.3 };
    double[] loud = { 1.0, 1.0, 1.0, 1.0 };
    var low = Effects.render (positions, settings, 0, quiet, 1.0);
    assert (low[0] != 0 && low[2] == 0 && low[3] == 0);
    foreach (var color in Effects.render (positions, settings, 0, loud, 1.0)) {
        assert (color != 0);
    }

    foreach (var effect in SOFTWARE_EFFECTS) {
        settings.effect = effect;
        assert (Effects.render (positions, settings, 1.25, levels, 1.0).length == 4);
    }
}

/* Music that stays loud still has to show when it gets louder, and a hit has to stand out from what came before */
private void test_loudness () {
    var spectrum = new Spectrum ();
    var block = new double[Spectrum.SAMPLES];
    double[] levels = {};
    double quiet_loudness = 1;
    double jump_loudness = 0;
    double steady_hit = 1;
    for (int n = 0; n < 120; n++) {
        // A quiet passage, then a loud one from block 60
        var amplitude = n < 60 ? 0.05 : 0.5;
        for (int i = 0; i < block.length; i++) {
            block[i] = amplitude * Math.sin (2 * Math.PI * 200 * (n * block.length + i) / Spectrum.RATE);
        }

        levels = spectrum.levels (block);
        if (n == 58) {
            quiet_loudness = levels[Spectrum.BANDS];
        }

        if (n == 62) {
            jump_loudness = levels[Spectrum.BANDS];
        }

        if (n == 100) {
            steady_hit = levels[Spectrum.BANDS + 1];
        }
    }

    // Steady music sits in the middle, getting louder reads as louder, and nothing is hitting once it has settled
    assert (quiet_loudness > 0.3 && quiet_loudness < 0.7);
    assert (jump_loudness > quiet_loudness + 0.3);
    assert (steady_hit < 0.2);

    // Silence gives nothing at all
    var quiet = new Spectrum ();
    foreach (var level in quiet.levels (new double[Spectrum.SAMPLES])) {
        assert (level == 0);
    }
}

private void test_rainbow_pulse () {
    var settings = settings_from ("""{"effect":"rainbow-pulse"}""");
    var positions = strip (8);
    assert (EFFECT_RAINBOW_PULSE in SOFTWARE_EFFECTS && is_music_effect (EFFECT_RAINBOW_PULSE));

    // The rainbow runs round the strip, whatever the music does
    var loud = Effects.render (positions, settings, 0, music (0.9, 0.9, 1.0, 0.0), 1.0);
    assert (loud[0] != loud[4] && loud[2] != loud[6]);

    // Quiet and loud are far apart, but the rainbow never goes fully dark
    var soft = Effects.render (positions, settings, 0, music (0.3, 0.3, 0.1, 0.0), 1.0);
    uint32 soft_sum = 0;
    uint32 loud_sum = 0;
    for (int i = 0; i < 8; i++) {
        assert (brightness (soft[i]) > 0);
        soft_sum += brightness (soft[i]);
        loud_sum += brightness (loud[i]);
    }

    assert (loud_sum > soft_sum * 2);

    // A hit moves the rainbow on
    var still = Effects.render (positions, settings, 0, music (0.5, 0.5, 0.5, 0.0), 1.0);
    var struck = Effects.render (positions, settings, 0, music (0.5, 0.5, 0.5, 1.0), 1.0);
    assert (still[0] != struck[0]);

    // It sweeps with time, and in silence still shows a (dimmer) rainbow
    var later = Effects.render (positions, settings, 1.0, music (0.9, 0.9, 1.0, 0.0), 1.0);
    assert (loud[0] != later[0]);
    var quiet = Effects.render (positions, settings, 0, {}, 1.0);
    assert (brightness (quiet[0]) > 0 && brightness (quiet[0]) < brightness (loud[0]) + 255);
}

/* The hiss of an idle output must not read as music */
private void test_idle_noise () {
    var spectrum = new Spectrum ();
    var block = new double[Spectrum.SAMPLES];
    double[] levels = {};
    for (int n = 0; n < 40; n++) {
        for (int i = 0; i < block.length; i++) {
            block[i] = 0.002 * Math.sin (2 * Math.PI * 1000 * (n * block.length + i) / Spectrum.RATE);
        }

        levels = spectrum.levels (block);
    }

    foreach (var level in levels) {
        assert (level == 0);
    }
}

private double[] music (double bass, double treble, double loud, double hit) {
    var levels = new double[Spectrum.BANDS + Spectrum.EXTRAS];
    for (int i = 0; i < Spectrum.BANDS; i++) {
        levels[i] = i < Spectrum.BANDS / 2 ? bass : treble;
    }

    levels[Spectrum.BANDS] = loud;
    levels[Spectrum.BANDS + 1] = hit;
    return levels;
}

private uint32 brightness (uint32 color) {
    return Colors.red (color) + Colors.green (color) + Colors.blue (color);
}

private void test_color_pulse () {
    var settings = settings_from ("""{"effect":"reactive"}""");
    var positions = strip (8);
    assert (EFFECT_REACTIVE in SOFTWARE_EFFECTS && is_music_effect (EFFECT_REACTIVE));

    // Quiet and loud are far apart, not a few percent
    var soft = Effects.render (positions, settings, 0, music (0.3, 0.3, 0.1, 0.0), 1.0);
    var strong = Effects.render (positions, settings, 0, music (0.9, 0.9, 1.0, 0.0), 1.0);
    uint32 soft_sum = 0;
    uint32 strong_sum = 0;
    for (int i = 0; i < 8; i++) {
        soft_sum += brightness (soft[i]);
        strong_sum += brightness (strong[i]);
    }

    assert (strong_sum > soft_sum * 4);

    // Low sounds and high sounds give different colors
    var deep = Effects.render (positions, settings, 0, music (1.0, 0.1, 0.8, 0.0), 1.0);
    var bright = Effects.render (positions, settings, 0, music (0.1, 1.0, 0.8, 0.0), 1.0);
    assert (deep[0] != bright[0]);

    // A hit lifts the lights even when the loudness is low
    var hit = Effects.render (positions, settings, 0, music (0.5, 0.5, 0.05, 1.0), 1.0);
    var none = Effects.render (positions, settings, 0, music (0.5, 0.5, 0.05, 0.0), 1.0);
    assert (brightness (hit[0]) > brightness (none[0]));

    // Sensitivity: the same music, brighter when turned up
    settings.merge (json_parse_object ("""{"sensitivity":0}"""));
    var low = Effects.render (positions, settings, 0, music (0.5, 0.5, 0.5, 0.0), 1.0);
    settings.merge (json_parse_object ("""{"sensitivity":100}"""));
    var high = Effects.render (positions, settings, 0, music (0.5, 0.5, 0.5, 0.0), 1.0);
    assert (brightness (high[0]) > brightness (low[0]));

    // With a color scheme the colors come from the scheme; in silence it shows the plain color
    settings.merge (json_parse_object ("""{"palette":"custom:#ff0000,#0000ff"}"""));
    var scheme = Effects.render (positions, settings, 0, music (0.9, 0.9, 1.0, 0.0), 1.0);
    assert (Colors.green (scheme[0]) == 0 && Colors.green (scheme[7]) == 0);
    settings.merge (json_parse_object ("""{"palette":"","color":"#112233"}"""));
    assert (Effects.render (positions, settings, 0, {}, 1.0)[0] == Colors.rgb (0x11, 0x22, 0x33));

    // A light the user painted keeps its own color, with a scheme or without one
    settings.merge (json_parse_object ("""{"leds":{"7":"#00ff00"}}"""));
    var kept = Effects.render (positions, settings, 0, music (0.9, 0.9, 1.0, 0.0), 1.0);
    assert (Colors.red (kept[7]) == 0 && Colors.blue (kept[7]) == 0 && Colors.green (kept[7]) > 0);

    // A listener that only sends the bands still works
    double[] bands_only = { 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5 };
    assert (Effects.render (positions, settings, 0, bands_only, 1.0).length == 8);
}

private void test_matrix_layout () {
    var device = new Device ();
    var zone = new Zone ();
    zone.leds_count = 3;
    zone.matrix_width = 3;
    zone.matrix_height = 2;
    zone.matrix = { 2, uint32.MAX, 0, uint32.MAX, 1, uint32.MAX };
    device.zones.add (zone);
    device.led_names = { "a", "b", "c" };
    var positions = Effects.layout (device);
    assert (positions[0].x == 1.0 && positions[1].x == 0.5 && positions[2].x == 0.0);
}

private void test_spectrum () {
    var spectrum = new Spectrum ();
    var silence = new double[Spectrum.SAMPLES];
    foreach (var level in spectrum.levels (silence)) {
        assert (level == 0);
    }

    // Anywhere in the range, not only at some favoured pitches, and the higher the note the higher the band
    int previous = -1;
    foreach (var frequency in new double[] { 60, 250, 777, 2100, 6000, 9000 }) {
        var heard = new Spectrum ();
        var tone = new double[Spectrum.SAMPLES];
        double[] levels = {};
        for (int block = 0; block < 2; block++) {
            for (int i = 0; i < tone.length; i++) {
                var at = block * tone.length + i;
                tone[i] = 0.5 * Math.sin (2 * Math.PI * frequency * at / Spectrum.RATE);
            }

            levels = heard.levels (tone);
        }

        assert (levels.length == Spectrum.BANDS + Spectrum.EXTRAS);
        int loudest = 0;
        for (int band = 1; band < Spectrum.BANDS; band++) {
            if (levels[band] > levels[loudest]) {
                loudest = band;
            }
        }

        assert (levels[loudest] == 1.0);
        assert (loudest > previous);
        previous = loudest;
    }
}

private void test_protocol () {
    var frame = Protocol.update_leds ({ 0x00030201 });
    assert (frame.length == 10);
    var reader = new Protocol.Reader (frame);
    try {
        assert (reader.u32 () == 10);
        assert (reader.u16 () == 1);
        assert (reader.u32 () == 0x00030201);
    } catch (Protocol.Error e) {
        assert_not_reached ();
    }

    var mode = new Mode ();
    mode.name = "Direct";
    mode.colors = { 5 };
    var packet = Protocol.update_mode (2, mode);
    var parsed = new Protocol.Reader (packet);
    try {
        assert (parsed.u32 () == packet.length);
        assert (parsed.u32 () == 2);
        var back = parsed.mode ();
        assert (back.name == "Direct" && back.colors.length == 1 && back.colors[0] == 5);
    } catch (Protocol.Error e) {
        assert_not_reached ();
    }

    // Truncated and lying packets are refused, not read past
    for (int length = 0; length < packet.length; length++) {
        try {
            var short_reader = new Protocol.Reader (packet[0:length]);
            short_reader.u32 ();
            short_reader.u32 ();
            short_reader.mode ();
            assert_not_reached ();
        } catch (Protocol.Error e) {
        }
    }
}

/* A device description captured from OpenRGB 1.1 (a virtual keyboard, see tests/README) */
private void test_device () {
    uint8[] data;
    try {
        FileUtils.get_data (Path.build_filename (Environment.get_variable ("FIXTURES") ?? "fixtures",
                                                 "keyboard.bin"), out data);
        var device = new Protocol.Reader (data).device ();
        assert (device.name == "Debug Keyboard");
        assert (device.led_count > 80);
        assert (device.colors.length == device.led_count);
        assert (device.find_per_led_mode () >= 0);
        uint in_zones = 0;
        foreach (unowned var zone in device.zones) {
            in_zones += zone.leds_count;
        }

        assert (in_zones == device.led_count);
        assert (device.zones[0].matrix.length == device.zones[0].matrix_width * device.zones[0].matrix_height);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

/* Resizing an ARGB header must not turn the board into another device, or its saved settings are lost */
private Effects.Position[] strip (uint count) {
    var device = new Device ();
    var zone = new Zone ();
    zone.name = "Strip";
    zone.leds_count = count;
    device.zones.add (zone);
    var names = new string[count];
    for (uint i = 0; i < count; i++) {
        names[i] = (i + 1).to_string ();
    }

    device.led_names = names;
    return Effects.layout (device);
}

private void test_palettes () {
    var red = Colors.rgb (255, 0, 0);
    var blue = Colors.rgb (0, 0, 255);

    // Only schemes we know, or two to five valid colors, are accepted
    assert (Palettes.resolve ("sunset").length >= 2);
    assert (Palettes.resolve ("nonsense") == null);
    assert (Palettes.resolve ("") == null);
    assert (Palettes.resolve ("custom:#ff0000") == null);
    assert (Palettes.resolve ("custom:#ff0000,#0000ff").length == 2);
    assert (Palettes.resolve ("custom:#ff0000,#00000g") == null);
    assert (Palettes.resolve ("custom:#111111,#222222,#333333,#444444,#555555,#666666") == null);
    foreach (unowned string id in Palettes.ids ()) {
        var stops = Palettes.resolve (id);
        assert (stops != null && stops.length >= 2 && stops.length <= Palettes.MAX_STOPS);
    }

    // Blending reaches both ends and the middle, and looping comes back to the start
    uint32[] two = { red, blue };
    assert (Palettes.sample (two, 0, false) == red);
    assert (Palettes.sample (two, 1, false) == blue);
    assert (Palettes.sample (two, 0.5, false) == Colors.rgb (128, 0, 128));
    assert (Palettes.sample (two, 0, true) == red);
    assert (Palettes.sample (two, 0.5, true) == blue);
    assert (Palettes.sample (two, 0.25, true) == Palettes.sample (two, 1.25, true));
    assert (Palettes.custom (two) == "custom:#ff0000,#0000ff");

    // Settings: a scheme replaces the color, a color replaces the scheme, junk is ignored
    var settings = settings_from ("""{"palette":"ocean"}""");
    assert (settings.palette == "ocean");
    settings.merge (json_parse_object ("""{"palette":"nonsense"}"""));
    assert (settings.palette == "ocean");
    settings.merge (json_parse_object ("""{"color":"#00ff00"}"""));
    assert (settings.palette == "");
    settings.merge (json_parse_object ("""{"palette":"fire","zones":{"1":{"palette":"ice"}}}"""));
    assert (settings.palette_for_zone (0) == "fire" && settings.palette_for_zone (1) == "ice");
    settings.merge (json_parse_object ("""{"zones":{"1":{"color":"#ff0000"}}}"""));
    assert (settings.palette_for_zone (1) == "");
    settings.merge (json_parse_object ("""{"zones":{"1":{"palette":"ice"}}}"""));
    var again = new DeviceSettings ();
    again.merge (settings.to_json ());
    again.merge (json_parse_object (json_to_string (settings.to_json ())));
    assert (json_to_string (again.to_json ()) == json_to_string (settings.to_json ()));

    // Any number of lights gets the whole scheme, first light to last
    var scheme = settings_from ("""{"palette":"custom:#ff0000,#0000ff","effect":"solid"}""");
    foreach (var count in new uint[] { 2, 8, 16, 64 }) {
        var frame = Effects.render (strip (count), scheme, 0, {}, 1.0);
        assert (frame.length == count);
        assert (frame[0] == red);
        assert (frame[count - 1] == blue);
    }

    // A light the user painted keeps its color
    scheme.merge (json_parse_object ("""{"leds":{"1":"#00ff00"}}"""));
    var painted = Effects.render (strip (4), scheme, 0, {}, 1.0);
    assert (painted[1] == Colors.rgb (0, 255, 0));
    assert (painted[0] == red && painted[3] == blue);

    // The sweep moves the scheme round the strip: it differs in time but each frame covers the scheme's colors
    scheme.merge (json_parse_object ("""{"effect":"gradient","leds":{"1":null}}"""));
    var first = Effects.render (strip (16), scheme, 0, {}, 1.0);
    var later = Effects.render (strip (16), scheme, 2.0, {}, 1.0);
    assert (first[0] != later[0]);
    foreach (var effect in SOFTWARE_EFFECTS) {
        scheme.effect = effect;
        assert (Effects.render (strip (16), scheme, 1.25, { 0.5, 0.5, 0.5, 0.5 }, 1.0).length == 16);
    }
}

private void test_key_survives_resize () {
    GenericArray<Device> before = new GenericArray<Device> ();
    GenericArray<Device> after = new GenericArray<Device> ();
    uint[] sizes = { 1, 16 };
    for (int pass = 0; pass < 2; pass++) {
        var device = new Device ();
        device.name = "Board";
        var header = new Zone ();
        header.name = "ARGB_V2_1";
        header.leds_min = 0;
        header.leds_max = 256;
        header.leds_count = sizes[pass];
        var fixed_zone = new Zone ();
        fixed_zone.name = "Chipset";
        fixed_zone.leds_min = 1;
        fixed_zone.leds_max = 1;
        fixed_zone.leds_count = 1;
        device.zones.add (header);
        device.zones.add (fixed_zone);
        device.led_names = new string[sizes[pass] + 1];
        (pass == 0 ? before : after).add (device);
    }

    Engine.assign_keys (before);
    Engine.assign_keys (after);
    assert (before[0].key == after[0].key);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/colors", test_colors);
    Test.add_func ("/settings", test_settings);
    Test.add_func ("/store", test_store);
    Test.add_func ("/audio-sources", test_audio_sources);
    Test.add_func ("/level-queue", test_level_queue);
    Test.add_func ("/effects", test_effects);
    Test.add_func ("/layout", test_matrix_layout);
    Test.add_func ("/spectrum", test_spectrum);
    Test.add_func ("/protocol", test_protocol);
    Test.add_func ("/device", test_device);
    Test.add_func ("/key", test_key_survives_resize);
    Test.add_func ("/palettes", test_palettes);
    Test.add_func ("/loudness", test_loudness);
    Test.add_func ("/pulse", test_color_pulse);
    Test.add_func ("/idle", test_idle_noise);
    Test.add_func ("/rainbow-pulse", test_rainbow_pulse);
    return Test.run ();
}
