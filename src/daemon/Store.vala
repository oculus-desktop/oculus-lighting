/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The user's choices, on disk. Lighting hardware forgets them at power-off. */
public class Lighting.Store : Object {
    public bool detect_smbus { get; set; default = true; }
    public HashTable<string, DeviceSettings> devices = new HashTable<string, DeviceSettings> (str_hash, str_equal);

    private string path;
    private uint save_source = 0;

    public Store (string path) {
        this.path = path;
    }

    public void load () {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            if (!(e is FileError.NOENT)) {
                warning ("Reading %s: %s", path, e.message);
            }

            return;
        }

        var root = json_parse_object (text);
        if (root == null) {
            warning ("%s is damaged, starting afresh", path);
            return;
        }

        detect_smbus = root.get_boolean_member_with_default ("detect_smbus", true);
        if (root.has_member ("devices") && root.get_member ("devices").get_node_type () == Json.NodeType.OBJECT) {
            var entries = root.get_object_member ("devices");
            foreach (unowned string key in entries.get_members ()) {
                if (entries.get_member (key).get_node_type () == Json.NodeType.OBJECT) {
                    var settings = new DeviceSettings ();
                    settings.merge (entries.get_object_member (key));
                    // merge() lets one colour replace the parts; reading back keeps both
                    settings.merge (parts_of (entries.get_object_member (key)));
                    devices[key] = settings;
                }
            }
        }
    }

    private static Json.Object parts_of (Json.Object object) {
        var parts = new Json.Object ();
        foreach (unowned string name in new string[] { "zones", "leds", "sizes" }) {
            if (object.has_member (name)) {
                parts.set_member (name, object.get_member (name).copy ());
            }
        }

        return parts;
    }

    /* Soon, so that dragging a slider writes the file once */
    public void save () {
        if (save_source == 0) {
            save_source = Timeout.add (1000, () => {
                save_source = 0;
                flush ();
                return Source.REMOVE;
            });
        }
    }

    public void flush () {
        if (save_source != 0) {
            Source.remove (save_source);
            save_source = 0;
        }

        var root = new Json.Object ();
        root.set_boolean_member ("detect_smbus", detect_smbus);
        var entries = new Json.Object ();
        devices.foreach ((key, settings) => entries.set_object_member (key, settings.to_json ()));
        root.set_object_member ("devices", entries);

        try {
            FileUtils.set_contents (path, json_to_string (root));
        } catch (FileError e) {
            warning ("Writing %s: %s", path, e.message);
        }
    }
}
