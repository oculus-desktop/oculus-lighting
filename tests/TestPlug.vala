/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The System Settings page, against the real service with a fake device server, and a fake flatpak */
using Lighting;

private DevicePage page (Gtk.Widget view, string key) {
    foreach (unowned var widget in Widgets.all (view, typeof (DevicePage))) {
        if (((DevicePage) widget).key == key) {
            return (DevicePage) widget;
        }
    }

    error ("No page %s", key);
}

private Gtk.Switch detection (Gtk.Widget root) {
    foreach (unowned var widget in Widgets.all (root, typeof (Gtk.Switch))) {
        var header = widget.get_prev_sibling () as Granite.HeaderLabel;
        if (header != null && header.label == "Motherboard and Memory Lights") {
            return (Gtk.Switch) widget;
        }
    }

    error ("No detection switch");
}

private Gtk.Button app_button (DevicePage page) {
    foreach (unowned var widget in Widgets.all (page, typeof (Gtk.Button))) {
        var button = (Gtk.Button) widget;
        if (button.label != null && button.label.contains ("Lighting")) {
            return button;
        }
    }

    error ("No app button");
}

private void test_plug () {
    var plug = get_plug (Module.open (null, ModuleFlags.LAZY));
    assert_cmpstr (plug.code_name, CompareOperator.EQ, "com.oculusdesktop.settings.lighting");
    assert_true (plug.supported_settings.has_key ("hardware/lighting"));
    var done = false;
    plug.search.begin ("rgb", (obj, res) => {
        var results = plug.search.end (res);
        assert_cmpint (results.size, CompareOperator.EQ, 2);
        assert_true (results.has_key ("Lighting → RGB effects"));
        done = true;
    });
    Support.wait_until (() => done, "the search");
    var view = plug.get_widget ();
    assert_true (view is DevicesView);
    assert_true (plug.get_widget () == view);
}

private void test_states () {
    var view = new DevicesView ();
    var window = Widgets.present (view, 900, 700);
    Support.wait_until (() => Widgets.has_text (view, "Lighting Is Not Available"), "no service");
    var toggle = detection (view);
    assert_false (Widgets.shown (toggle, view));
    window.destroy ();

    var backend = new Fake.Daemon (false);
    view = new DevicesView ();
    window = Widgets.present (view, 900, 700);
    Support.wait_until (() => Widgets.has_text (view, "No Lights Found"), "no lights");
    // Detection can still be changed with nothing found
    toggle = detection (view);
    assert_true (Widgets.shown (toggle, view));
    assert_true (toggle.active);
    toggle.active = false;
    Support.wait_until (() => !backend.property ("DetectSmbus").get_boolean (), "detection off");
    backend.server.send (0, Protocol.Packet.DETECTION_STARTED, {});
    Support.wait_until (() => Widgets.has_text (view, "Looking for Lights…"), "looking");
    window.destroy ();
    backend.stop ();
}

/* The page open on the usual devices, in front of a service of its own */
private Fake.Daemon? backend = null;
private DevicesView? view = null;
private Gtk.Window? window = null;

private void page_up () {
    backend = new Fake.Daemon ();
    view = new DevicesView ();
    window = Widgets.present (view, 900, 700);
    Support.wait_until (() => Widgets.all (view, typeof (DevicePage)).length == 4, "the pages");
}

private void page_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (backend == null) {
        return;
    }

    window.destroy ();
    backend.stop ();
    window = null;
    view = null;
    backend = null;
}

private void test_pages () {
    var all = page (view, "");
    var keyboard = page (view, backend.key ("Test Keyboard"));
    Support.wait_until (() => all.status == "3 devices", "the status");
    assert_cmpstr (keyboard.title, CompareOperator.EQ, "Test Keyboard");
    assert_cmpstr (keyboard.status, CompareOperator.EQ, "Not changed");

    // The board's header has no length yet
    var note = "Some lights here need to know how many there are before effects show on them. Set the number in the Lighting app.";
    var board = page (view, backend.key ("Test Board"));
    var shown = false;
    foreach (unowned var widget in Widgets.all (board, typeof (Gtk.Label))) {
        shown = shown || (((Gtk.Label) widget).label == note && widget.visible);
    }

    assert_true (shown);
    foreach (unowned var widget in Widgets.all (keyboard, typeof (Gtk.Label))) {
        assert_true (((Gtk.Label) widget).label != note || !widget.visible);
    }

    var controls = (EffectControls) Widgets.one (keyboard, typeof (EffectControls));
    var effect = (Gtk.DropDown) Widgets.one (controls, typeof (Gtk.DropDown));
    effect.selected = 1;
    Support.wait_until (() => keyboard.status == "Breathing", "the effect");
    assert_true (backend.settings ("Test Keyboard").effect == EFFECT_BREATHING);
    assert_null (backend.settings ("Test Mouse"));

    keyboard.status_switch.active = false;
    Support.wait_until (() => keyboard.status == "Off", "off");
    assert_false (backend.settings ("Test Keyboard").on);
    assert_false (controls.sensitive);

    all.status_switch.active = false;
    Support.wait_until (() => backend.settings ("Test Mouse") != null && !backend.settings ("Test Mouse").on, "all off");

    var toggle = detection (all);
    toggle.active = false;
    Support.wait_until (() => !backend.property ("DetectSmbus").get_boolean (), "detection off");

    // A device that goes loses its page
    backend.server.devices.remove_index (2);
    backend.server.send (0, Protocol.Packet.DEVICE_LIST_UPDATED, {});
    Support.wait_until (() => Widgets.all (view, typeof (DevicePage)).length == 3, "the page to go");
    Support.wait_until (() => all.status == "2 devices", "the count");
}

private void test_app_button () {
    var dir = Support.directory ();
    var calls = Path.build_filename (dir, "flatpak-calls");
    var fail = Path.build_filename (dir, "fail");
    Support.fake_program ("flatpak", """echo "$*" >> '%s'
sleep 0.3
if [ -e '%s' ]; then echo 'error: no network' >&2; exit 1; fi
""".printf (calls, fail));

    var all = page (view, "");
    var button = app_button (all);
    assert_cmpstr (button.label, CompareOperator.EQ, "Install Lighting App");
    assert_null (AppInstaller.get_default ().app);

    button.clicked ();
    Support.wait_until (() => !button.sensitive, "installing");
    assert_true (Widgets.has_text (button, "Installing Lighting…"));
    // Asking again while it runs does nothing
    AppInstaller.get_default ().install.begin ();
    Support.wait_until (() => button.sensitive, "installed");
    assert_cmpstr (Support.read_file (calls), CompareOperator.EQ, "install --system --assumeyes oculus com.oculusdesktop.Lighting\n");

    Support.write_file (fail, "");
    button = app_button (all);
    button.clicked ();
    var toplevels = Gtk.Window.get_toplevels ();
    Granite.MessageDialog? dialog = null;
    Support.wait_until (() => {
        for (uint i = 0; i < toplevels.get_n_items (); i++) {
            var found = toplevels.get_item (i) as Granite.MessageDialog;
            if (found != null && found.visible) {
                dialog = found;
            }
        }

        return dialog != null;
    }, "the error");
    assert_cmpstr (dialog.primary_text, CompareOperator.EQ, "Lighting could not be installed");
    assert_true (dialog.transient_for == window);
    dialog.response (Gtk.ResponseType.CLOSE);
    assert_cmpstr (app_button (all).label, CompareOperator.EQ, "Install Lighting App");

    // Once the app is there the button opens it
    var opened = Path.build_filename (dir, "opened");
    Support.fake_program ("fake-lighting", "touch '%s'\n".printf (opened));
    var applications = Path.build_filename (Environment.get_variable ("XDG_DATA_HOME"), "applications");
    DirUtils.create_with_parents (applications, 0700);
    Support.write_file (Path.build_filename (applications, "com.oculusdesktop.Lighting.desktop"),
                        "[Desktop Entry]\nType=Application\nName=Lighting\nExec=%s\n".printf (
                            Path.build_filename (dir, "bin", "fake-lighting")));
    Support.wait_until (() => app_button (all).label == "Customize in Lighting…", "the app to be seen", 30);
    app_button (all).clicked ();
    Support.wait_until (() => FileUtils.test (opened, FileTest.EXISTS), "the app to open");
}

public int main (string[] args) {
    // A Lighting app installed on this computer must be neither seen nor opened
    Environment.set_variable ("XDG_DATA_DIRS", "/usr/share", true);
    if (!Support.isolate () || !Gtk.init_check ()) {
        return 77;
    }

    Test.init (ref args);
    // The failed install is warned about
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Widgets.provide_accounts ();
    Adw.init ();
    Granite.init ();
    Test.add_func ("/plug/plug", test_plug);
    Test.add_func ("/plug/states", test_states);
    var shown = new TestSuite ("plug");
    shown.add (new TestCase ("pages", page_up, test_pages, page_down));
    shown.add (new TestCase ("app-button", page_up, test_app_button, page_down));
    TestSuite.get_root ().add_suite ((owned) shown);
    var status = Test.run ();
    Support.finish ();
    return status;
}
