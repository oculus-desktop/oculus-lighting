/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Lighting {
    /* Nodes made for audio coming from, or going to, another computer carry this in their name */
    public const string NET_PREFIX = "oculus-net.";

    public const string KIND_MONITOR = "monitor";
    public const string KIND_REMOTE = "remote";
    public const string KIND_INPUT = "input";
    /* One program's sound, whatever it plays to. Its id is "app:" and the name it gives itself. */
    public const string KIND_APP = "app";
    public const string APP_PREFIX = "app:";

    /* Something the music effects can listen to */
    public class AudioSource : Object {
        /* The PipeWire node name; "" is the default, the monitor of whatever is the default output */
        public string id { get; set; default = ""; }
        public string name { get; set; default = ""; }
        /* "monitor": what an output is playing; "remote": from another computer; "input": a microphone or line in */
        public string kind { get; set; default = KIND_MONITOR; }
        /* For a program: the PipeWire nodes it is playing through now. Not sent anywhere. */
        public string[] nodes = {};
    }

    public class AudioSources : Object {
        /* Longest node name we pass on to the recorder */
        private const int MAX_ID = 256;

        /* A node name safe to hand to the recorder as an argument. It is also checked against what is really there. */
        public static bool is_valid_id (string id) {
            if (id.length == 0 || id.length > MAX_ID || id.has_prefix ("-") || !id.validate ()) {
                return false;
            }

            for (int i = 0; i < id.length; i++) {
                if (id[i] < 0x20 || id[i] == 0x7f) {
                    return false;
                }
            }

            return true;
        }

        /* The output nodes that PipeWire lists (`pw-dump`), as things to listen to. Sinks come first, then audio from
         * other computers, then inputs, each in the order given. */
        public static GenericArray<AudioSource> parse (string dump) {
            var monitors = new GenericArray<AudioSource> ();
            var apps = new GenericArray<AudioSource> ();
            var remotes = new GenericArray<AudioSource> ();
            var inputs = new GenericArray<AudioSource> ();

            Json.Node? root = null;
            try {
                root = Json.from_string (dump);
            } catch (Error e) {
                debug ("Not a PipeWire dump: %s", e.message);
            }

            if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                foreach (var element in root.get_array ().get_elements ()) {
                    if (element.get_node_type () != Json.NodeType.OBJECT) {
                        continue;
                    }

                    var props = properties_of (element.get_object ());
                    if (props == null) {
                        continue;
                    }

                    var media_class = props.get_string_member_with_default ("media.class", "");
                    var node_name = props.get_string_member_with_default ("node.name", "");
                    if (media_class == "Stream/Output/Audio") {
                        add_app (apps, props, node_name);
                        continue;
                    }

                    if ((media_class != "Audio/Sink" && media_class != "Audio/Source") || !is_valid_id (node_name)
                        || node_name == "oculus-lighting-audio") {
                        continue;
                    }

                    var source = new AudioSource ();
                    source.id = node_name;
                    source.name = props.get_string_member_with_default ("node.description",
                        props.get_string_member_with_default ("node.nick", node_name));
                    if (media_class == "Audio/Sink") {
                        source.kind = KIND_MONITOR;
                        monitors.add (source);
                    } else if (node_name.has_prefix (NET_PREFIX) || node_name.has_prefix ("tunnel.")) {
                        source.kind = KIND_REMOTE;
                        remotes.add (source);
                    } else if (node_name.has_suffix (".monitor")) {
                        continue;
                    } else {
                        source.kind = KIND_INPUT;
                        inputs.add (source);
                    }
                }
            }

            var all = new GenericArray<AudioSource> ();
            foreach (var list in new GenericArray<AudioSource>[] { monitors, apps, remotes, inputs }) {
                foreach (var source in list) {
                    all.add (source);
                }
            }

            return all;
        }

        /* A program may play through several streams; they are one source, and the program's own name is its identity */
        private static void add_app (GenericArray<AudioSource> apps, Json.Object props, string node_name) {
            var app = props.get_string_member_with_default ("application.name", "");
            if (app == "" || !is_valid_id (APP_PREFIX + app) || !is_valid_id (node_name) || node_name.contains (":")
                || app == "oculus-lighting-audio") {
                return;
            }

            var found = find (apps, APP_PREFIX + app);
            if (found == null) {
                found = new AudioSource ();
                found.id = APP_PREFIX + app;
                found.name = app;
                found.kind = KIND_APP;
                apps.add (found);
            }

            var list = found.nodes;
            list += node_name;
            found.nodes = list;
        }

        private static Json.Object? properties_of (Json.Object object) {
            if (object.get_string_member_with_default ("type", "") != "PipeWire:Interface:Node"
                || !object.has_member ("info") || object.get_member ("info").get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }

            var info = object.get_object_member ("info");
            if (!info.has_member ("props") || info.get_member ("props").get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }

            return info.get_object_member ("props");
        }

        /* [{"id","name","kind"}], as the service sends it */
        public static string to_json (GenericArray<AudioSource> sources) {
            var list = new Json.Array ();
            foreach (var source in sources) {
                var entry = new Json.Object ();
                entry.set_string_member ("id", source.id);
                entry.set_string_member ("name", source.name);
                entry.set_string_member ("kind", source.kind);
                list.add_object_element (entry);
            }

            var node = new Json.Node (Json.NodeType.ARRAY);
            node.set_array (list);
            return Json.to_string (node, false);
        }

        /* What came over the bus: entries that make no sense are left out */
        public static GenericArray<AudioSource> from_json (string text) {
            var sources = new GenericArray<AudioSource> ();
            Json.Node? root = null;
            try {
                root = text.length <= 256 * 1024 ? Json.from_string (text) : null;
            } catch (Error e) {
                return sources;
            }

            if (root == null || root.get_node_type () != Json.NodeType.ARRAY) {
                return sources;
            }

            foreach (var element in root.get_array ().get_elements ()) {
                if (sources.length >= 64 || element.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }

                var entry = element.get_object ();
                var kind = entry.get_string_member_with_default ("kind", "");
                var id = entry.get_string_member_with_default ("id", "");
                if (!is_valid_id (id) || (kind != KIND_MONITOR && kind != KIND_REMOTE && kind != KIND_INPUT && kind != KIND_APP)) {
                    continue;
                }

                var source = new AudioSource ();
                source.id = id;
                source.kind = kind;
                var name = entry.get_string_member_with_default ("name", id);
                source.name = name.length <= 256 && name.validate () ? name : id;
                sources.add (source);
            }

            return sources;
        }

        public static AudioSource? find (GenericArray<AudioSource> sources, string id) {
            foreach (var source in sources) {
                if (source.id == id) {
                    return source;
                }
            }

            return null;
        }
    }
}
