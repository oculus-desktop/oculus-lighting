/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The real Store, Engine and Service in this process, in front of the fake device server */
using Lighting;

public class Fake.Backend : Object {
    public Fake.Server server;
    public Store store;
    public Engine engine;
    public Service service;
    public DBusConnection bus;
    private uint object_id;
    private uint name_id;

    public Backend (bool check_callers = false, bool usual_devices = true) {
        var dir = Support.directory ();
        FileUtils.remove (Path.build_filename (dir, "state.json"));
        server = new Fake.Server (Support.socket_path ());
        if (usual_devices) {
            server.add_usual_devices ();
        }

        store = new Store (Path.build_filename (dir, "state.json"));
        engine = new Engine (store, server.path);
        try {
            bus = Bus.get_sync (BusType.SESSION);
            service = new Service (engine, bus, check_callers);
            object_id = bus.register_object ("/com/oculusdesktop/Lighting1", service);
        } catch (Error e) {
            error ("%s", e.message);
        }

        var has_name = false;
        name_id = Bus.own_name_on_connection (bus, "com.oculusdesktop.Lighting1", BusNameOwnerFlags.NONE,
                                              () => { has_name = true; });
        engine.start ();
        Support.wait_until (() => has_name && engine.devices.length == server.devices.length
                                  && engine.client.connected, "the backend");
    }

    public string key (string name) {
        foreach (unowned var device in engine.devices) {
            if (device.name == name) {
                return device.key;
            }
        }

        error ("No device %s", name);
    }

    public DeviceSettings? settings (string name) {
        return store.devices[key (name)];
    }

    public void stop () {
        bus.unregister_object (object_id);
        Bus.unown_name (name_id);
        server.stop ();
        engine.client.close ();
        store.flush ();
    }
}
