/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The user's half of the music effects. The system service cannot hear a user's audio; this reads the monitor of the
 * default output (what is playing, never a microphone unless the user picked one), and only while a music effect is on.
 * Only the loudness of sixteen frequency bands leaves the process. */
namespace Lighting {
    public class Listener : Object {
        private const string NAME = "com.oculusdesktop.Lighting1";
        private const string PATH = "/com/oculusdesktop/Lighting1";
        /* How often to look for audio that came or went, while listening */
        private const uint SCAN_SECONDS = 4;
        /* A second of silent blocks. The service takes levels it no longer hears from as silence, so there is no need
         * to go on sending zeros. */
        private const uint SILENT_BLOCKS = Spectrum.RATE / Spectrum.SAMPLES;

        private DBusConnection bus;
        private Subprocess? recorder;
        private Cancellable? cancellable;
        private Spectrum spectrum = new Spectrum ();
        private bool wanted = false;
        /* Someone is choosing what to listen to, so look for what can be heard even if nothing is recorded */
        private bool scan_wanted = false;
        /* What the user chose: a node name, or "" for the monitor of the default output */
        private string chosen = "";
        /* What the recorder is listening to now, in the same words */
        private string heard = "";
        private GenericArray<AudioSource> known = new GenericArray<AudioSource> ();
        private string published = "";
        private uint scan_source = 0;
        private bool scanning = false;
        private uint silent_blocks = 0;

        public Listener (DBusConnection bus) {
            this.bus = bus;
            bus.signal_subscribe (NAME, "org.freedesktop.DBus.Properties", "PropertiesChanged", PATH, null,
                                  DBusSignalFlags.NONE, () => check.begin ());
            Bus.watch_name_on_connection (bus, NAME, BusNameWatcherFlags.NONE,
                                          () => check.begin (), () => set_wanted (false));
        }

        private async void check () {
            try {
                var reply = yield bus.call (NAME, PATH, "org.freedesktop.DBus.Properties", "GetAll",
                                            new Variant ("(s)", NAME), new VariantType ("(a{sv})"),
                                            DBusCallFlags.NO_AUTO_START, -1);
                var properties = reply.get_child_value (0);
                var source = properties.lookup_value ("AudioSource", VariantType.STRING);
                var wants = properties.lookup_value ("AudioWanted", VariantType.BOOLEAN);
                var looking = properties.lookup_value ("AudioScan", VariantType.BOOLEAN);
                scan_wanted = looking != null && looking.get_boolean ();
                var choice = source != null ? source.get_string () : "";
                // An older service has no choice to make
                chosen = choice == "" || AudioSources.is_valid_id (choice) ? choice : "";
                set_wanted (wants != null && wants.get_boolean ());
                if (wanted) {
                    switch_if_needed ();
                } else if (scan_wanted) {
                    watch_sources ();
                }
            } catch (Error e) {
                debug ("Asking whether to listen: %s", e.message);
                set_wanted (false);
            }
        }

        private void set_wanted (bool value) {
            if (wanted == value) {
                return;
            }

            wanted = value;
            if (wanted) {
                begin_listening.begin ();
            } else {
                stop ();
                watch_sources ();
            }
        }

        /* Looks for what can be heard now and then, while recording or while someone is choosing */
        private void watch_sources () {
            if ((wanted || scan_wanted) && scan_source == 0) {
                scan.begin ();
                scan_source = Timeout.add_seconds (SCAN_SECONDS, () => {
                    if (!wanted && !scan_wanted) {
                        scan_source = 0;
                        return Source.REMOVE;
                    }

                    scan.begin ((obj, res) => {
                        scan.end (res);
                        switch_if_needed ();
                        keep_linked.begin ();
                    });
                    return Source.CONTINUE;
                });
            }
        }

        /* What to record: the choice if it is there, else the monitor of the default output */
        private string target () {
            return chosen != "" && AudioSources.find (known, chosen) != null ? chosen : "";
        }

        private async void begin_listening () {
            // The choice has to be matched with what is there before recording starts
            yield scan ();
            if (wanted && recorder == null) {
                start ();
            }

            watch_sources ();
        }

        /* A program's sound is not a device: its streams are linked to our recorder, and again when it makes new ones */
        private async void keep_linked () {
            if (recorder == null || !heard.has_prefix (APP_PREFIX)) {
                return;
            }

            var app = AudioSources.find (known, heard);
            if (app == null) {
                return;
            }

            try {
                var list = new Subprocess (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE, "pw-link", "-o");
                var output = yield read_text (list);
                foreach (unowned string line in output.split ("\n")) {
                    foreach (unowned string node in app.nodes) {
                        if (line.has_prefix (node + ":output_")) {
                            // "File exists" when it is already linked: fine
                            var link = new Subprocess (SubprocessFlags.STDERR_SILENCE, "pw-link", line,
                                                       "oculus-lighting-audio:input_MONO");
                            yield link.wait_async ();
                        }
                    }
                }
            } catch (Error e) {
                debug ("Linking an app: %s", e.message);
            }
        }

        /* The choice came, went or changed while listening */
        private void switch_if_needed () {
            if (wanted && recorder != null && heard != target ()) {
                stop ();
                start ();
            }
        }

        /* A program's output. Device names are not always valid UTF-8 (a headset called "Pok\xe9mon"), so bad bytes are
         * replaced rather than failing the whole read. */
        private async string read_text (Subprocess process) throws Error {
            Bytes? output;
            yield process.communicate_async (null, null, out output, null);
            if (output == null || output.length == 0) {
                return "";
            }

            var text = new StringBuilder ();
            text.append_len ((string) output.get_data (), (ssize_t) output.length);
            return text.str.make_valid ();
        }

        /* Looks for what can be listened to, and tells the service when that is different */
        private async void scan () {
            if (scanning) {
                return;
            }

            scanning = true;
            try {
                var dump = new Subprocess (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE, "pw-dump");
                var output = yield read_text (dump);
                if (output != "") {
                    known = AudioSources.parse (output);
                    var text = AudioSources.to_json (known);
                    if (text != published) {
                        published = text;
                        try {
                            yield bus.call (NAME, PATH, NAME, "FeedAudioSources", new Variant ("(s)", text), null,
                                            DBusCallFlags.NO_AUTO_START, -1);
                        } catch (Error e) {
                            // An older service, or another user is at the computer
                            published = "";
                            debug ("Telling the service what can be heard: %s", e.message);
                        }
                    }
                }
            } catch (Error e) {
                debug ("Looking for audio: %s", e.message);
            }

            scanning = false;
        }

        private void start () {
            heard = target ();
            var properties = "node.name = oculus-lighting-audio";
            var arguments = new string[] {
                "pw-record", "--raw", "--rate", "%d".printf (Spectrum.RATE), "--channels", "1", "--format", "s16",
                "--latency", "30ms"
            };
            var kind = heard != "" ? AudioSources.find (known, heard).kind : KIND_MONITOR;
            if (kind == KIND_APP) {
                // Connected to nothing by itself; keep_linked() joins it to the program's streams
                properties += " node.autoconnect = false";
            } else if (heard != "") {
                arguments += "--target";
                arguments += heard;
            }

            // The monitor of an output, not a source: with no target it follows the default output as that changes.
            // Passive, so that listening alone does not keep the sound card awake: it hears whatever makes it run.
            if (kind == KIND_MONITOR) {
                properties = "stream.capture.sink = true node.passive = true " + properties;
            }

            arguments += "-P";
            arguments += "{ %s }".printf (properties);
            arguments += "-";

            try {
                recorder = new Subprocess.newv (arguments, SubprocessFlags.STDOUT_PIPE);
            } catch (Error e) {
                warning ("Starting pw-record: %s", e.message);
                return;
            }

            cancellable = new Cancellable ();
            silent_blocks = 0;
            read.begin (recorder.get_stdout_pipe (), cancellable);
            if (kind == KIND_APP) {
                // The recorder's ports take a moment to appear
                Timeout.add (500, () => {
                    keep_linked.begin ();
                    return Source.REMOVE;
                });
            }
        }

        private void stop () {
            if (cancellable != null) {
                cancellable.cancel ();
                cancellable = null;
            }

            if (recorder != null) {
                recorder.force_exit ();
                recorder = null;
            }
        }

        private bool worth_sending (double[] levels) {
            foreach (var level in levels) {
                if (level > 0) {
                    silent_blocks = 0;
                    return true;
                }
            }

            if (silent_blocks >= SILENT_BLOCKS) {
                return false;
            }

            silent_blocks++;
            return true;
        }

        private async void read (InputStream input, Cancellable stopping) {
            var buffer = new uint8[Spectrum.SAMPLES * 2];
            try {
                while (!stopping.is_cancelled ()) {
                    size_t count;
                    yield input.read_all_async (buffer, Priority.DEFAULT, stopping, out count);
                    if (count < buffer.length) {
                        break;
                    }

                    var samples = new double[Spectrum.SAMPLES];
                    for (int i = 0; i < Spectrum.SAMPLES; i++) {
                        samples[i] = (int16) (buffer[i * 2] | (buffer[i * 2 + 1] << 8)) / 32768.0;
                    }

                    var levels = spectrum.levels (samples);
                    if (!worth_sending (levels)) {
                        continue;
                    }

                    var values = new Variant[levels.length];
                    for (int i = 0; i < levels.length; i++) {
                        values[i] = new Variant.double (levels[i]);
                    }

                    // Refused while another user is at the computer, which is fine
                    bus.call.begin (NAME, PATH, NAME, "FeedAudioLevels",
                                    new Variant.tuple ({ new Variant.array (VariantType.DOUBLE, values) }), null,
                                    DBusCallFlags.NO_AUTO_START, -1);
                }
            } catch (Error e) {
                if (!(e is IOError.CANCELLED)) {
                    warning ("Listening: %s", e.message);
                }
            }

            // It ended by itself (no sound server yet): try again while still wanted
            if (!stopping.is_cancelled ()) {
                Timeout.add_seconds (5, () => {
                    if (wanted && cancellable == stopping) {
                        stop ();
                        start ();
                    }

                    return Source.REMOVE;
                });
            }
        }
    }
}
