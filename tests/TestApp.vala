/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The app's windows and controls, against the real service with a fake device server on a private bus */
using Lighting;

private Gtk.DropDown dropdown (Gtk.Widget root, int index) {
    return (Gtk.DropDown) Widgets.one (root, typeof (Gtk.DropDown), index);
}

private string[] items (Gtk.DropDown list) {
    string[] result = {};
    var model = (Gtk.StringList) list.model;
    for (uint i = 0; i < model.get_n_items (); i++) {
        result += model.get_string (i);
    }

    return result;
}

private void choose (Gtk.DropDown list, string item) {
    var all = items (list);
    for (uint i = 0; i < all.length; i++) {
        if (all[i] == item) {
            list.selected = i;
            return;
        }
    }

    error ("No item %s", item);
}

private Gtk.Scale scale (Gtk.Widget root, int index) {
    return (Gtk.Scale) Widgets.one (root, typeof (Gtk.Scale), index);
}

private bool section_shown (Gtk.Widget root, string title) {
    foreach (unowned var widget in Widgets.all (root, typeof (Granite.HeaderLabel))) {
        if (((Granite.HeaderLabel) widget).label == title) {
            return Widgets.shown (widget, root);
        }
    }

    error ("No section %s", title);
}

private void test_color_row () {
    var row = new ColorRow ();
    uint32[] picked = {};
    row.picked.connect ((color) => picked += color);
    var window = Widgets.present (row);

    var red = (Gtk.Button) Widgets.one (row, typeof (Gtk.Button), 1);
    assert_cmpstr (red.tooltip_text, CompareOperator.EQ, "Red");
    assert_cmpint64 ((int64) Widgets.pixels (red, 255, 0, 0), CompareOperator.GT, 100);
    red.clicked ();
    assert_cmpint (picked.length, CompareOperator.EQ, 1);
    assert_true (picked[0] == Colors.rgb (255, 0, 0));

    var custom = (Gtk.ColorDialogButton) Widgets.one (row, typeof (Gtk.ColorDialogButton));
    // The button shows the color without that counting as a choice
    assert_cmpfloat (Math.fabs (custom.get_rgba ().red - 1), CompareOperator.LT, 0.01);
    assert_cmpfloat (custom.get_rgba ().green, CompareOperator.LT, 0.01);
    row.value = Colors.rgb (0, 255, 0);
    assert_cmpfloat (custom.get_rgba ().green, CompareOperator.GT, 0.99);
    assert_cmpint (picked.length, CompareOperator.EQ, 1);

    var rgba = Gdk.RGBA ();
    rgba.parse ("#102030");
    custom.rgba = rgba;
    assert_cmpint (picked.length, CompareOperator.EQ, 2);
    assert_true (picked[1] == Colors.rgb (16, 32, 48));
    window.destroy ();
}

private void test_palette_row () {
    var row = new PaletteRow ();
    string[] picked = {};
    row.picked.connect ((palette) => picked += palette);
    var window = Widgets.present (row, 700);
    var schemes = Widgets.all (row, typeof (Gtk.ToggleButton));
    var add = (Gtk.Button) null;
    var remove = (Gtk.Button) null;
    foreach (unowned var widget in Widgets.all (row, typeof (Gtk.Button))) {
        if (widget.tooltip_text == "Add a Color") {
            add = (Gtk.Button) widget;
        } else if (widget.tooltip_text == "Remove a Color") {
            remove = (Gtk.Button) widget;
        }
    }

    row.value = "ocean";
    var ocean = (Gtk.ToggleButton) schemes[1];
    assert_cmpstr (ocean.tooltip_text, CompareOperator.EQ, "Ocean");
    assert_true (ocean.active);
    assert_cmpint (picked.length, CompareOperator.EQ, 0);
    assert_false (add.parent.visible);
    row.value = "";
    assert_false (ocean.active);

    ((Gtk.ToggleButton) schemes[2]).active = true;
    assert_cmpint (picked.length, CompareOperator.EQ, 1);
    assert_cmpstr (picked[0], CompareOperator.EQ, "fire");

    var custom = (Gtk.ToggleButton) schemes[schemes.length - 1];
    custom.active = true;
    assert_cmpstr (picked[picked.length - 1], CompareOperator.EQ, "custom:#ff0080,#0080ff");
    var editor = add.parent;
    // The choice comes back from the service, which is what opens the editor
    row.value = picked[picked.length - 1];
    assert_cmpint (picked.length, CompareOperator.EQ, 2);
    assert_true (editor.visible);
    assert_true (add.sensitive);
    assert_false (remove.sensitive);
    // Removing below two colors does nothing
    remove.clicked ();
    assert_cmpint (picked.length, CompareOperator.EQ, 2);

    add.clicked ();
    add.clicked ();
    add.clicked ();
    add.clicked ();
    assert_cmpint64 ((int64) (Widgets.all (editor, typeof (Gtk.ColorDialogButton)).length), CompareOperator.EQ, (int64) Palettes.MAX_STOPS);
    assert_false (add.sensitive);
    assert_true (remove.sensitive);
    assert_cmpint64 ((int64) (Palettes.resolve (picked[picked.length - 1]).length), CompareOperator.EQ, (int64) Palettes.MAX_STOPS);
    remove.clicked ();
    assert_cmpint (Palettes.resolve (picked[picked.length - 1]).length, CompareOperator.EQ, 4);

    var first = (Gtk.ColorDialogButton) Widgets.one (editor, typeof (Gtk.ColorDialogButton));
    var rgba = Gdk.RGBA ();
    rgba.parse ("#00ff00");
    first.rgba = rgba;
    assert_true (picked[picked.length - 1].has_prefix ("custom:#00ff00,#0080ff,"));
    assert_cmpint64 ((int64) Widgets.pixels (custom, 0, 255, 0), CompareOperator.GT, 0);

    var before = picked.length;
    row.value = "custom:#ffff00,#ffff00";
    assert_cmpint (picked.length, CompareOperator.EQ, before);
    assert_true (custom.active);
    assert_true (editor.visible);
    assert_cmpint (Widgets.all (editor, typeof (Gtk.ColorDialogButton)).length, CompareOperator.EQ, 2);
    assert_cmpint64 ((int64) Widgets.pixels (custom, 255, 255, 0), CompareOperator.GT, 100);
    row.value = "nonsense";
    assert_false (custom.active);
    assert_false (editor.visible);
    window.destroy ();
}

private DeviceInfo info (string json) {
    return DeviceInfo.from_json (json_parse_object (json));
}

private GenericArray<DeviceInfo> one (DeviceInfo device) {
    var list = new GenericArray<DeviceInfo> ();
    list.add (device);
    return list;
}

private void test_effect_controls () {
    var controls = new EffectControls ();
    var changes = new GenericArray<string> ();
    controls.change.connect ((values) => changes.add (json_to_string (values)));
    string[] sources_picked = {};
    controls.audio_source_picked.connect ((id) => sources_picked += id);
    var tuned = 0;
    var tuned_delay = 0;
    var tuned_gain = 0;
    controls.audio_tuned.connect ((delay, gain) => {
        tuned++;
        tuned_delay = delay;
        tuned_gain = gain;
    });
    controls.levels_func = () => { return { 0.25, 0.75 }; };
    controls.schemes = true;

    var keyboard = info ("""{"name":"K","effects":true,"modes":[{"name":"Wave"}],
                             "settings":{"effect":"gradient","brightness":40,"speed":20,"sensitivity":80}}""");
    controls.load (one (keyboard));
    var effect = dropdown (controls, 0);
    assert_cmpstr (items (effect)[effect.selected], CompareOperator.EQ, "Gradient Sweep");
    assert_true ("Wave (built into the device)" in items (effect));
    assert_cmpint (changes.length, CompareOperator.EQ, 0);
    assert_cmpfloat (scale (controls, 2).get_value (), CompareOperator.EQ, 40);
    assert_cmpfloat (scale (controls, 3).get_value (), CompareOperator.EQ, 20);
    assert_cmpfloat (scale (controls, 4).get_value (), CompareOperator.EQ, 80);
    assert_true (section_shown (controls, "Color"));
    assert_true (section_shown (controls, "Second Color"));
    assert_true (section_shown (controls, "Color Scheme"));
    assert_true (section_shown (controls, "Speed"));
    assert_false (section_shown (controls, "Sensitivity"));
    assert_false (section_shown (controls, "Light Delay"));

    choose (effect, "Rainbow Wave");
    assert_cmpstr (changes[0], CompareOperator.EQ, """{"effect":"rainbow","on":true}""");
    assert_false (section_shown (controls, "Color"));
    assert_false (section_shown (controls, "Color Scheme"));
    assert_false (section_shown (controls, "Second Color"));
    assert_true (section_shown (controls, "Speed"));
    choose (effect, "Wave (built into the device)");
    assert_cmpstr (changes[1], CompareOperator.EQ, """{"effect":"hardware:Wave","on":true}""");
    assert_true (section_shown (controls, "Color"));
    assert_false (section_shown (controls, "Color Scheme"));
    assert_true (section_shown (controls, "Speed"));

    choose (effect, "Music: Spectrum");
    assert_true (section_shown (controls, "Sensitivity"));
    assert_false (section_shown (controls, "Speed"));
    // Nothing can be chosen to listen to until the service says it can
    assert_false (section_shown (controls, "Listen To"));

    var found = AudioSources.from_json ("""[{"id":"sink","name":"Speakers","kind":"monitor"},
        {"id":"app:P","name":"P","kind":"app"},{"id":"net","name":"Desk","kind":"remote"},
        {"id":"mic","name":"Mic","kind":"input"}]""");
    controls.load_audio (true, "gone", found);
    var audio = dropdown (controls, 1);
    assert_cmpstr (string.joinv ("|", items (audio)), CompareOperator.EQ, "What Is Playing on This Computer|What Is Playing on Speakers|"
            + "Only P|Desk (Another Computer)|Input: Mic|gone (Not Available)");
    assert_cmpint64 ((int64) audio.selected, CompareOperator.EQ, 5);
    assert_cmpint (sources_picked.length, CompareOperator.EQ, 0);
    assert_true (section_shown (controls, "Listen To"));
    assert_true (section_shown (controls, "Music Level"));
    choose (audio, "Input: Mic");
    assert_cmpint (sources_picked.length, CompareOperator.EQ, 1);
    assert_cmpstr (sources_picked[0], CompareOperator.EQ, "mic");

    controls.load_tuning (250, 70);
    assert_cmpint (tuned, CompareOperator.EQ, 0);
    assert_cmpfloat (scale (controls, 0).get_value (), CompareOperator.EQ, 250);
    assert_cmpfloat (scale (controls, 1).get_value (), CompareOperator.EQ, 70);
    assert_true (Widgets.has_text (controls, "250 ms"));
    scale (controls, 0).set_value (300);
    scale (controls, 1).set_value (60);
    assert_cmpint (tuned, CompareOperator.EQ, 2);
    assert_cmpint (tuned_delay, CompareOperator.EQ, 300);
    assert_cmpint (tuned_gain, CompareOperator.EQ, 60);

    var window = Widgets.present (controls, 500, 900);
    var bar = (Gtk.LevelBar) Widgets.one (controls, typeof (Gtk.LevelBar), 1);
    Support.wait_until (() => bar.value == 0.75, "the meter");
    assert_cmpfloat (((Gtk.LevelBar) Widgets.one (controls, typeof (Gtk.LevelBar), 5)).value, CompareOperator.EQ, 0);

    var count = changes.length;
    scale (controls, 2).set_value (55);
    scale (controls, 3).set_value (65);
    scale (controls, 4).set_value (75);
    assert_cmpstr (changes[count], CompareOperator.EQ, """{"brightness":55}""");
    assert_cmpstr (changes[count + 1], CompareOperator.EQ, """{"speed":65}""");
    assert_cmpstr (changes[count + 2], CompareOperator.EQ, """{"sensitivity":75}""");
    var first = (ColorRow) Widgets.one (controls, typeof (ColorRow), 0);
    var second = (ColorRow) Widgets.one (controls, typeof (ColorRow), 1);
    ((Gtk.Button) Widgets.one (first, typeof (Gtk.Button), 1)).clicked ();
    ((Gtk.Button) Widgets.one (second, typeof (Gtk.Button), 6)).clicked ();
    assert_cmpstr (changes[changes.length - 2], CompareOperator.EQ, """{"color":"#ff0000","on":true}""");
    assert_cmpstr (changes[changes.length - 1], CompareOperator.EQ, """{"color2":"#0000ff","on":true}""");
    var palettes = Widgets.one (controls, typeof (PaletteRow));
    ((Gtk.ToggleButton) Widgets.one (palettes, typeof (Gtk.ToggleButton), 0)).active = true;
    assert_cmpstr (changes[changes.length - 1], CompareOperator.EQ, """{"palette":"sunset","on":true}""");

    // One zone: only the effect and its colors. Several devices: no built in effects.
    controls.zone_only = true;
    controls.load (one (keyboard));
    assert_false (section_shown (controls, "Brightness"));
    assert_false (section_shown (controls, "Speed"));
    controls.zone_only = false;
    var plain = info ("""{"name":"M","effects":false,"modes":[{"name":"Wave"}]}""");
    var both = one (plain);
    both.add (info ("""{"name":"N"}"""));
    controls.load (both);
    assert_cmpstr (string.joinv ("|", items (effect)), CompareOperator.EQ, "Solid Color");
    window.destroy ();

    foreach (unowned string id in SOFTWARE_EFFECTS) {
        assert_false (EffectControls.effect_label (id).contains ("built into"));
    }
}

private void test_device_kinds () {
    int[] kinds = { 0, 1, 2, 5, 6, 8, 10, 12, 19, 20, 21 };
    string[] icons = { "computer", "computer", "video-display", "input-keyboard", "input-mouse", "audio-headphones",
                       "input-gaming", "audio-speakers", "computer-laptop", "video-display", "dialog-information" };
    for (int i = 0; i < kinds.length; i++) {
        assert_true (info ("{\"kind\":%d}".printf (kinds[i])).icon_name == icons[i]);
    }
}

private bool key (DeviceCanvas canvas, uint value, Gdk.ModifierType state = 0) {
    var handled = false;
    Signal.emit_by_name (Widgets.controller (canvas, typeof (Gtk.EventControllerKey)), "key-pressed", value, 0, state,
                         out handled);
    return handled;
}

private string chosen (DeviceCanvas canvas) {
    var text = new StringBuilder ();
    foreach (var led in canvas.selected ()) {
        text.append_printf ("%u ", led);
    }

    return text.str;
}

private void test_canvas () {
    var canvas = new DeviceCanvas ();
    var selections = 0;
    canvas.selection_changed.connect (() => selections++);
    var window = Widgets.present (canvas, 300, 250);
    assert_false (key (canvas, Gdk.Key.space));

    // A matrix of five keys with a gap, and a second zone below it
    var device = info ("""{"name":"K","effects":true,
        "zones":[{"name":"Keys","count":5,"width":3,"matrix":[0,1,2,3,-1,4]},{"name":"Bar","count":2},{"name":"None","count":0}],
        "leds":["Key: A","Key: B","Key: C","Key: D","Key: E","Bar 1","Bar 2"],
        "settings":{"color":"#ff0000"}}""");
    canvas.set_info (device, -1);
    Support.wait_until (() => canvas.content_height > 100, "the drawing's height");
    Support.wait_until (() => canvas.get_height () >= canvas.content_height, "the layout");
    var lit = Widgets.pixels (canvas, 255, 0, 0);
    assert_cmpint64 ((int64) lit, CompareOperator.GT, 5000);

    // Only the chosen zone is drawn at full strength
    canvas.set_info (device, 1);
    assert_true (Widgets.pixels (canvas, 255, 0, 0) < lit / 2);
    canvas.set_info (device, -1);

    assert_true (key (canvas, Gdk.Key.space));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "0 ");
    assert_cmpint (selections, CompareOperator.EQ, 1);
    assert_true (key (canvas, Gdk.Key.Right));
    assert_true (key (canvas, Gdk.Key.space));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "0 1 ");
    assert_true (key (canvas, Gdk.Key.Left));
    assert_true (key (canvas, Gdk.Key.space));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "1 ");
    // Down goes to the key below, then to the next zone; up comes back
    assert_true (key (canvas, Gdk.Key.Down));
    assert_true (key (canvas, Gdk.Key.space));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "1 3 ");
    assert_true (key (canvas, Gdk.Key.Down));
    assert_true (key (canvas, Gdk.Key.space));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "1 3 5 ");
    assert_true (key (canvas, Gdk.Key.Up));
    assert_true (key (canvas, Gdk.Key.space));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "1 5 ");
    assert_true (key (canvas, Gdk.Key.Escape));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "");
    assert_false (key (canvas, Gdk.Key.a));
    assert_true (key (canvas, Gdk.Key.a, Gdk.ModifierType.CONTROL_MASK));
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "0 1 2 3 4 5 6 ");
    assert_false (key (canvas, Gdk.Key.b));
    canvas.clear_selection ();
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "");

    // Dragging over everything, then over one light
    var drag = Widgets.controller (canvas, typeof (Gtk.GestureDrag));
    var before = selections;
    Signal.emit_by_name (drag, "drag-begin", 0.0, 0.0);
    Signal.emit_by_name (drag, "drag-update", (double) canvas.get_width (), (double) canvas.get_height ());
    Widgets.pixels (canvas, 255, 0, 0);
    Signal.emit_by_name (drag, "drag-end", (double) canvas.get_width (), (double) canvas.get_height ());
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "0 1 2 3 4 5 6 ");
    assert_true (selections == before + 1);

    // Three columns of at most 44 pixels, in the middle
    var left = (canvas.get_width () - 3 * 44) / 2.0;
    Signal.emit_by_name (drag, "drag-begin", left + 44 + 20, 20.0);
    Signal.emit_by_name (drag, "drag-end", 0.0, 0.0);
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "1 ");

    // The tooltip names the light under the pointer
    var names = false;
    var tooltip = (Gtk.Tooltip) Object.new (typeof (Gtk.Tooltip));
    Signal.emit_by_name (canvas, "query-tooltip", (int) left + 20, 20, false, tooltip, out names);
    assert_true (names);
    Signal.emit_by_name (canvas, "query-tooltip", 1, 1, false, tooltip, out names);
    assert_false (names);

    // Lights the maker set are drawn gray, and ones we cannot set cannot be chosen
    var fixed_device = info ("""{"name":"F","zones":[{"name":"Z","count":30}],"leds":["1","2","3"]}""");
    canvas.clear_selection ();
    canvas.set_info (fixed_device, -1);
    assert_false (key (canvas, Gdk.Key.space));
    Signal.emit_by_name (drag, "drag-begin", 0.0, 0.0);
    Signal.emit_by_name (drag, "drag-update", 300.0, 200.0);
    Signal.emit_by_name (drag, "drag-end", 300.0, 200.0);
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "");
    assert_cmpint64 ((int64) Widgets.pixels (canvas, 255, 0, 0), CompareOperator.EQ, 0);

    // A moving effect changes what is drawn
    var moving = info ("""{"name":"R","effects":true,"zones":[{"name":"Z","count":1}],"leds":["1"],
                           "settings":{"effect":"color-cycle","speed":100}}""");
    canvas.set_info (moving, -1);
    Support.wait_ms (100);
    var first = new Bytes (Widgets.picture (canvas));
    var changed = false;
    for (int i = 0; i < 20 && !changed; i++) {
        Support.wait_ms (70);
        changed = first.compare (new Bytes (Widgets.picture (canvas))) != 0;
    }

    assert_true (changed);
    canvas.set_info (null, -1);
    assert_cmpstr (chosen (canvas), CompareOperator.EQ, "");
    window.destroy ();
}

private MainWindow open_window (Gtk.Application application) {
    var window = new MainWindow (application);
    window.default_width = 900;
    window.default_height = 900;
    window.present ();
    return window;
}

private void test_window_states () {
    // No service at all
    var window = open_window (application);
    Support.wait_until (() => Widgets.has_text (window, "Lighting Is Not Available"), "no service");
    window.destroy ();

    var backend = new Fake.Daemon (false);
    window = open_window (application);
    Support.wait_until (() => Widgets.has_text (window, "No Lights Found"), "no lights");
    backend.server.send (0, Protocol.Packet.DETECTION_STARTED, {});
    Support.wait_until (() => Widgets.has_text (window, "Looking for Lights…"), "looking");
    window.destroy ();
    backend.stop ();
}

private Gtk.ListBoxRow row (Gtk.ListBox list, string name) {
    for (int i = 0; list.get_row_at_index (i) != null; i++) {
        if (list.get_row_at_index (i).tooltip_text == name) {
            return list.get_row_at_index (i);
        }
    }

    error ("No row %s", name);
}

private void only (Gtk.ListBox list, string name) {
    list.unselect_all ();
    list.select_row (row (list, name));
}

/* A service of its own for a case, and the window it has open on that service's devices */
private Gtk.Application application;
private Fake.Daemon? backend = null;
private MainWindow? window = null;
private Gtk.ListBox? list = null;
private DevicePane? pane = null;

private void daemon_up () {
    backend = new Fake.Daemon ();
}

private void daemon_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (backend == null) {
        return;
    }

    backend.stop ();
    backend = null;
}

private void window_up () {
    daemon_up ();
    window = open_window (application);
    list = (Gtk.ListBox) Widgets.one (window, typeof (Gtk.ListBox));
    Support.wait_until (() => list.get_row_at_index (2) != null, "the devices");
    pane = (DevicePane) Widgets.one (window, typeof (DevicePane));
}

private void window_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (window == null) {
        return;
    }

    window.destroy ();
    window = null;
    list = null;
    pane = null;
    daemon_down ();
}

private void test_window () {
    var on = (Gtk.Switch) Widgets.one (pane, typeof (Gtk.Switch));
    var controls = (EffectControls) Widgets.one (pane, typeof (EffectControls));
    var canvas = (DeviceCanvas) Widgets.one (pane, typeof (DeviceCanvas));
    var spin = (Gtk.SpinButton) Widgets.one (pane, typeof (Gtk.SpinButton));

    // The first device is selected to start with
    assert_cmpint64 ((int64) list.get_selected_rows ().length (), CompareOperator.EQ, 1);
    assert_true (Widgets.has_text (pane, "Test Keyboard"));
    assert_true (on.active);
    assert_true (controls.visible);

    Widgets.button (window, "Select All").clicked ();
    Support.wait_until (() => Widgets.has_text (pane, "3 Devices"), "all of them");
    on.active = false;
    Support.wait_until (() => backend.chosen () == 3, "all off");
    assert_false (backend.settings ("Test Mouse").on);
    assert_false (backend.settings ("Test Board").on);
    Support.wait_until (() => !controls.sensitive, "the controls to go gray");
    on.active = true;
    Support.wait_until (() => backend.settings ("Test Mouse").on, "all on");

    only (list, "Test Keyboard");
    Support.wait_until (() => Widgets.has_text (pane, "Test Keyboard"), "the keyboard");
    choose (dropdown (controls, 0), "Breathing");
    Support.wait_until (() => backend.settings ("Test Keyboard").effect == EFFECT_BREATHING, "the effect");
    assert_true (backend.settings ("Test Mouse").effect == EFFECT_SOLID);

    // Listening and its tuning are for the whole computer
    choose (dropdown (controls, 0), "Music: Beat Pulse");
    Support.wait_until (() => backend.settings ("Test Keyboard").effect == EFFECT_BEAT, "a music effect");
    scale (controls, 0).set_value (150);
    Support.wait_until (() => backend.property ("AudioDelay").get_int32 () == 150, "the delay");
    // Something chosen earlier that is not there now stays listed
    pane.client.choose_audio_source.begin ("mic");
    Support.wait_until (() => "mic (Not Available)" in items (dropdown (controls, 1)), "the source shown");
    choose (dropdown (controls, 1), "What Is Playing on This Computer");
    Support.wait_until (() => backend.property ("AudioSource").get_string () == "", "the source");

    // Painting a light: the rainbow would hide it, so the device goes solid
    choose (dropdown (controls, 0), "Rainbow Wave");
    Support.wait_until (() => backend.settings ("Test Keyboard").effect == EFFECT_RAINBOW, "rainbow");
    Support.wait_ms (300);
    key (canvas, Gdk.Key.Right);
    key (canvas, Gdk.Key.space);
    assert_false (controls.visible);
    assert_true (Widgets.has_text (pane, "Key: B"));
    var paint = (ColorRow) Widgets.one (pane, typeof (ColorRow), 0);
    ((Gtk.Button) Widgets.one (paint, typeof (Gtk.Button), 4)).clicked ();
    Support.wait_until (() => backend.settings ("Test Keyboard").leds.contains (1), "the paint");
    assert_true (backend.settings ("Test Keyboard").leds[1] == Colors.rgb (0, 255, 0));
    assert_true (backend.settings ("Test Keyboard").effect == EFFECT_SOLID);
    key (canvas, Gdk.Key.Right);
    key (canvas, Gdk.Key.space);
    assert_true (Widgets.has_text (pane, "2 Lights"));
    Widgets.button (pane, "Remove Paint").clicked ();
    Support.wait_until (() => backend.settings ("Test Keyboard").leds.size () == 0, "the paint gone");

    // A header of unknown length asks for it before offering effects
    only (list, "Test Board");
    Support.wait_until (() => Widgets.has_text (pane, "Test Board"), "the board");
    assert_false (Widgets.shown (spin, pane));
    var header = (Gtk.ToggleButton) null;
    var chipset = (Gtk.ToggleButton) null;
    var whole = (Gtk.ToggleButton) null;
    foreach (unowned var widget in Widgets.all (pane, typeof (Gtk.ToggleButton))) {
        var button = (Gtk.ToggleButton) widget;
        if (button.label == "Header") {
            header = button;
        } else if (button.label == "Chipset") {
            chipset = button;
        } else if (button.label == "Whole Device") {
            whole = button;
        }
    }

    header.active = true;
    assert_true (Widgets.shown (spin, pane));
    assert_false (controls.visible);
    assert_cmpfloat (spin.value, CompareOperator.EQ, 0);
    spin.value = 8;
    Support.wait_until (() => backend.zone_length ("Test Board", 0) == 8, "the header's length");
    Support.wait_until (() => controls.visible, "the effects");
    assert_cmpfloat (spin.value, CompareOperator.EQ, 8);

    // What is chosen for a zone stays with that zone
    choose (dropdown (controls, 0), "Twinkle");
    Support.wait_until (() => backend.settings ("Test Board").zones[0] != null
                              && backend.settings ("Test Board").zones[0].effect == EFFECT_TWINKLE, "the zone");
    assert_true (backend.settings ("Test Board").effect == EFFECT_SOLID);
    chipset.active = true;
    assert_false (Widgets.shown (spin, pane));
    assert_true (controls.visible);
    assert_cmpstr (items (dropdown (controls, 0))[dropdown (controls, 0).selected], CompareOperator.EQ, "Solid Color");
    whole.active = true;
    assert_false (Widgets.shown (spin, pane));
    assert_true (section_shown (controls, "Brightness"));

    // A refusal is shown
    var toast = (Granite.Toast) Widgets.one (window, typeof (Granite.Toast));
    var client = pane.client;
    client.choose_audio_source.begin ("-bad");
    Support.wait_until (() => toast.title == "Not an audio source", "the message");

    // Devices coming and going keep the selection
    backend.server.devices.remove_index (0);
    backend.server.send (0, Protocol.Packet.DEVICE_LIST_UPDATED, {});
    Support.wait_until (() => list.get_row_at_index (2) == null, "one device fewer");
    assert_cmpstr (((Gtk.ListBoxRow) list.get_selected_rows ().data).tooltip_text, CompareOperator.EQ, "Test Board");
    only (list, "Test Mouse");
    Support.wait_until (() => Widgets.has_text (pane, "Test Mouse"), "the mouse");
    assert_cmpint (items (dropdown (controls, 0)).length, CompareOperator.EQ, 1);
    list.unselect_all ();
    Support.wait_until (() => Widgets.has_text (pane, "Select a Device"), "nothing selected");
    assert_false (controls.visible);
    assert_false (on.visible);
}

private FindEndDialog dialog () {
    var windows = Gtk.Window.get_toplevels ();
    for (uint i = 0; i < windows.get_n_items (); i++) {
        var window = windows.get_item (i) as FindEndDialog;
        if (window != null && window.visible) {
            return window;
        }
    }

    error ("No dialog");
}

/* The one light that is white, or -1 */
private int white (DeviceSettings settings) {
    int found = -1;
    settings.leds.foreach ((led, color) => {
        if (color == Colors.rgb (255, 255, 255)) {
            assert_cmpint (found, CompareOperator.EQ, -1);
            found = (int) led;
        }
    });
    return found;
}

private void test_find_end () {
    only (list, "Test Board");
    Support.wait_until (() => Widgets.has_text (pane, "Test Board"), "the board");
    foreach (unowned var widget in Widgets.all (pane, typeof (Gtk.ToggleButton))) {
        if (((Gtk.ToggleButton) widget).label == "Header") {
            ((Gtk.ToggleButton) widget).active = true;
        }
    }

    Widgets.button (pane, "Find the End…").clicked ();
    var find = dialog ();
    uint counted = 0;
    find.chosen.connect ((count) => counted = count);
    var next = Widgets.button (find, "Next");
    var back = Widgets.button (find, "Back");
    assert_false (next.sensitive);
    assert_true (Widgets.has_text (find, "Getting ready…"));

    // The strip is made long and dark, then one light shows
    Support.wait_until (() => Widgets.has_text (find, "Light 1"), "the strip to be ready", 30);
    Support.wait_until (() => white (backend.settings ("Test Board")) == 0, "the first light");
    var during = backend.settings ("Test Board");
    assert_cmpint64 ((int64) during.sizes[0], CompareOperator.EQ, 64);
    assert_cmpstr (during.zones[0].color, CompareOperator.EQ, "#000000");
    assert_false (back.sensitive);
    assert_true (next.sensitive);

    next.clicked ();
    next.clicked ();
    Support.wait_until (() => white (backend.settings ("Test Board")) == 2, "the third light");
    back.clicked ();
    Support.wait_until (() => white (backend.settings ("Test Board")) == 1, "the second light");
    assert_true (Widgets.has_text (find, "Light 2"));

    Gtk.ToggleButton play = null;
    foreach (unowned var widget in Widgets.all (find, typeof (Gtk.ToggleButton))) {
        play = (Gtk.ToggleButton) widget;
    }

    play.active = true;
    Support.wait_until (() => Widgets.has_text (find, "Light 4"), "it to move by itself");
    play.active = false;
    Support.wait_ms (400);
    assert_true (Widgets.has_text (find, "Light 4"));

    Widgets.button (find, "This Is the Last One").clicked ();
    assert_cmpint64 ((int64) counted, CompareOperator.EQ, 4);
    Support.wait_until (() => backend.settings ("Test Board").sizes[0] == 4
                              && white (backend.settings ("Test Board")) == -1, "the device as it was");
    Support.wait_until (() => backend.zone_length ("Test Board", 0) == 4, "the length set");

    // Cancelling puts the old length back
    Support.wait_ms (300);
    Widgets.button (pane, "Find the End…").clicked ();
    var again = dialog ();
    Support.wait_until (() => Widgets.has_text (again, "Light 1"), "ready again", 30);
    Widgets.button (again, "Next").clicked ();
    Support.wait_until (() => white (backend.settings ("Test Board")) == 1, "its light");
    Widgets.button (again, "Cancel").clicked ();
    Support.wait_until (() => backend.settings ("Test Board").sizes[0] == 4
                              && white (backend.settings ("Test Board")) == -1, "cancelled");
}

/* The built app, started on the private bus */
private void test_program () {
    var schemas = Path.build_filename (Support.directory (), "schemas");
    DirUtils.create (schemas, 0700);
    try {
        var compile = new Subprocess (SubprocessFlags.NONE, "glib-compile-schemas", "--targetdir", schemas,
                                      Environment.get_variable ("LIGHTING_SCHEMAS"));
        compile.wait_check ();
        var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
        launcher.setenv ("GSETTINGS_SCHEMA_DIR", schemas, true);
        var app = launcher.spawnv ({ Environment.get_variable ("LIGHTING_APP") });
        var bus = Bus.get_sync (BusType.SESSION);
        var present = false;
        Bus.watch_name_on_connection (bus, "com.oculusdesktop.Lighting", BusNameWatcherFlags.NONE,
                                      () => { present = true; });
        // Its window asks the service for what can be heard
        Support.wait_until (() => present && backend.property ("AudioScan").get_boolean (), "the app");

        bus.call.begin ("com.oculusdesktop.Lighting", "/com/oculusdesktop/Lighting", "org.gtk.Actions", "Activate",
                        new Variant ("(sava{sv})", "quit", null, null), null, DBusCallFlags.NONE, -1);
        var ended = false;
        app.wait_async.begin (null, () => { ended = true; });
        Support.wait_until (() => ended, "the app to quit");
        assert_true (app.get_successful ());
    } catch (Error e) {
        error ("%s", e.message);
    }
}

public int main (string[] args) {
    if (!Support.isolate () || !Gtk.init_check ()) {
        return 77;
    }

    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Widgets.provide_accounts ();
    Adw.init ();
    Granite.init ();
    application = new Gtk.Application ("com.oculusdesktop.LightingTest", ApplicationFlags.NON_UNIQUE);
    try {
        application.register ();
    } catch (Error e) {
        error ("%s", e.message);
    }

    Test.add_func ("/widgets/color-row", test_color_row);
    Test.add_func ("/widgets/palette-row", test_palette_row);
    Test.add_func ("/widgets/effect-controls", test_effect_controls);
    Test.add_func ("/widgets/device-kinds", test_device_kinds);
    Test.add_func ("/app/canvas", test_canvas);
    Test.add_func ("/app/window-states", test_window_states);
    var app = new TestSuite ("app");
    app.add (new TestCase ("window", window_up, test_window, window_down));
    app.add (new TestCase ("find-end", window_up, test_find_end, window_down));
    app.add (new TestCase ("program", daemon_up, test_program, daemon_down));
    TestSuite.get_root ().add_suite ((owned) app);
    var status = Test.run ();
    Support.finish ();
    return status;
}
