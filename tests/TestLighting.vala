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
    store.devices["abc"] = settings_from ("""{"color":"#ff0000"}""");
    store.devices["abc"].merge (json_parse_object ("""{"leds":{"2":"#00ff00"},"sizes":{"0":30}}"""));
    store.flush ();

    var read = new Store (path);
    read.load ();
    assert (!read.detect_smbus);
    assert (read.devices["abc"].color == Colors.rgb (255, 0, 0));
    assert (read.devices["abc"].leds[2] == Colors.rgb (0, 255, 0));
    assert (read.devices["abc"].sizes[0] == 30);
    FileUtils.remove (path);
    DirUtils.remove (dir);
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

        int loudest = 0;
        for (int band = 1; band < levels.length; band++) {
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
    Test.add_func ("/effects", test_effects);
    Test.add_func ("/layout", test_matrix_layout);
    Test.add_func ("/spectrum", test_spectrum);
    Test.add_func ("/protocol", test_protocol);
    Test.add_func ("/device", test_device);
    Test.add_func ("/key", test_key_survives_resize);
    return Test.run ();
}
