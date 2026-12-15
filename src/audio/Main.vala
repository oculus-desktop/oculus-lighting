/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The user's half of the music effects. The system service cannot hear a user's audio; this reads the monitor of the
 * default output (what is playing, never a microphone), and only while a music effect is on. Only the loudness of
 * sixteen frequency bands leaves the process. */
namespace Lighting {
    public class Listener : Object {
        private const string NAME = "com.oculusdesktop.Lighting1";
        private const string PATH = "/com/oculusdesktop/Lighting1";

        private DBusConnection bus;
        private Subprocess? recorder;
        private Cancellable? cancellable;
        private Spectrum spectrum = new Spectrum ();
        private bool wanted = false;

        public Listener (DBusConnection bus) {
            this.bus = bus;
            bus.signal_subscribe (NAME, "org.freedesktop.DBus.Properties", "PropertiesChanged", PATH, null,
                                  DBusSignalFlags.NONE, () => check.begin ());
            Bus.watch_name_on_connection (bus, NAME, BusNameWatcherFlags.NONE,
                                          () => check.begin (), () => set_wanted (false));
        }

        private async void check () {
            try {
                var reply = yield bus.call (NAME, PATH, "org.freedesktop.DBus.Properties", "Get",
                                            new Variant ("(ss)", NAME, "AudioWanted"), new VariantType ("(v)"),
                                            DBusCallFlags.NO_AUTO_START, -1);
                set_wanted (reply.get_child_value (0).get_variant ().get_boolean ());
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
                start ();
            } else {
                stop ();
            }
        }

        private void start () {
            try {
                recorder = new Subprocess (SubprocessFlags.STDOUT_PIPE,
                    "pw-record", "--raw", "--rate", "%d".printf (Spectrum.RATE), "--channels", "1", "--format", "s16",
                    "--latency", "30ms",
                    // The sink's monitor, not a source: it follows the default output as that changes
                    "-P", "{ stream.capture.sink = true node.name = oculus-lighting-audio }", "-");
            } catch (Error e) {
                warning ("Starting pw-record: %s", e.message);
                return;
            }

            cancellable = new Cancellable ();
            read.begin (recorder.get_stdout_pipe (), cancellable);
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

    public int main (string[] args) {
        var type = "--test" in args ? BusType.SESSION : BusType.SYSTEM;
        var loop = new MainLoop ();
        Listener listener;
        try {
            listener = new Listener (Bus.get_sync (type));
        } catch (Error e) {
            printerr ("%s\n", e.message);
            return 1;
        }

        loop.run ();
        return 0;
    }
}
