/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Keeps the hardware showing what the user chose: applies settings when devices appear, and draws the effects. */
public class Lighting.Engine : Object {
    private const uint FRAME_MS = 33;
    /* SMBus devices take this many ticks a frame */
    private const uint SMBUS_DIVIDER = 3;

    public signal void changed ();

    public Store store { get; construct; }
    public SdkClient client { get; construct; }
    public GenericArray<Device> devices { get; private set; default = new GenericArray<Device> (); }
    public bool detecting { get; private set; }
    public bool wants_audio { get; private set; }

    private string socket_path;
    private uint timer = 0;
    private uint tick = 0;
    private uint reconnect = 0;
    private uint refresh_source = 0;
    private uint rescan_source = 0;
    private bool refreshing = false;
    private bool refresh_again = false;
    private bool suspended = false;
    public LevelQueue queue { get; private set; default = new LevelQueue (); }
    private class Frame {
        public uint32[] colors;
    }

    private HashTable<string, Frame> last_frames = new HashTable<string, Frame> (str_hash, str_equal);

    public Engine (Store store, string socket_path) {
        Object (store: store, client: new SdkClient ());
        this.socket_path = socket_path;
        queue.delay_ms = store.audio_delay_ms;
        queue.gain = store.audio_gain;
    }

    construct {
        client.devices_changed.connect (() => schedule_refresh ());
        client.detection.connect ((running) => {
            detecting = running;
            if (!running) {
                schedule_refresh ();
            }

            changed ();
        });
        client.disconnected.connect (() => {
            devices = new GenericArray<Device> ();
            detecting = false;
            update_timer ();
            changed ();
            schedule_reconnect ();
        });
    }

    public void start () {
        connect_server.begin ();
    }

    private async void connect_server () {
        try {
            yield client.open (socket_path);
            client.set_detect_smbus (store.detect_smbus);
            yield refresh ();
        } catch (Error e) {
            debug ("Connecting to the device server: %s", e.message);
            client.close ();
            schedule_reconnect ();
        }
    }

    private void schedule_reconnect () {
        if (reconnect == 0) {
            reconnect = Timeout.add_seconds (3, () => {
                reconnect = 0;
                connect_server.begin ();
                return Source.REMOVE;
            });
        }
    }

    /* The server announces the list several times while it looks for devices */
    private void schedule_refresh () {
        if (refresh_source != 0) {
            Source.remove (refresh_source);
        }

        refresh_source = Timeout.add (500, () => {
            refresh_source = 0;
            refresh.begin ();
            return Source.REMOVE;
        });
    }

    private async void refresh () {
        if (refreshing) {
            refresh_again = true;
            return;
        }

        refreshing = true;
        do {
            refresh_again = false;
            try {
                var found = yield client.get_devices ();
                assign_keys (found);
                devices = found;
                apply_all ();
                changed ();
            } catch (Error e) {
                warning ("Listing devices: %s", e.message);
            }
        } while (refresh_again && client.connected);

        refreshing = false;
    }

    /* Something that stays the same across restarts. Paths and bus numbers don't; identical devices are told apart
     * by their order. */
    public static void assign_keys (GenericArray<Device> devices) {
        var seen = new HashTable<string, uint> (str_hash, str_equal);
        foreach (unowned var device in devices) {
            // Resizable zones (an ARGB header) are left out: resizing one must not turn the device into another
            uint fixed_leds = 0;
            foreach (unowned var zone in device.zones) {
                if (!zone.resizable) {
                    fixed_leds += zone.leds_count;
                }
            }

            var text = "%d\n%s\n%s\n%s\n%u".printf (device.kind, device.vendor, device.name, device.serial,
                                                    fixed_leds);
            var key = Checksum.compute_for_string (ChecksumType.SHA256, text).substring (0, 16);
            var count = seen[key];
            seen[key] = count + 1;
            device.key = count == 0 ? key : "%s-%u".printf (key, count);
        }
    }

    public Device? find (string key) {
        foreach (unowned var device in devices) {
            if (device.key == key) {
                return device;
            }
        }

        return null;
    }

    public void apply_all () {
        last_frames.remove_all ();
        foreach (unowned var device in devices) {
            apply (device);
        }

        update_timer ();
    }

    public void update (Device device, Json.Object change) {
        var settings = store.devices[device.key];
        if (settings == null) {
            settings = new DeviceSettings ();
            store.devices[device.key] = settings;
        }

        settings.merge (change);
        store.save ();
        last_frames.remove (device.key);
        apply (device);
        update_timer ();
    }

    private static uint scale_range (uint min, uint max, uint percent) {
        // Some devices give the range backwards: a smaller value is faster
        return (uint) Math.round (min + ((double) max - min) * percent / 100.0);
    }

    /* Puts the device in mode @index with the user's brightness and speed. Returns how much the colours have to be
     * dimmed by hand, for modes without a brightness of their own. */
    private double set_mode (Device device, int index, DeviceSettings settings) {
        var mode = device.modes[index].copy ();
        double dim = settings.brightness / 100.0;
        if ((mode.flags & MODE_HAS_BRIGHTNESS) != 0) {
            mode.brightness = scale_range (mode.brightness_min, mode.brightness_max, settings.brightness);
            dim = 1.0;
        }

        if ((mode.flags & MODE_HAS_SPEED) != 0) {
            mode.speed = scale_range (mode.speed_min, mode.speed_max, settings.speed);
        }

        if (mode.color_mode == COLORS_MODE_SPECIFIC && mode.colors.length > 0) {
            var colors = mode.colors;
            colors[0] = Colors.scale (settings.color, dim);
            if (colors.length > 1) {
                colors[1] = Colors.scale (settings.color2, dim);
            }

            mode.colors = colors;
        }

        client.update_mode (device.sdk_id, index, mode);
        device.active_mode = index;
        return dim;
    }

    private void apply (Device device) {
        var settings = store.devices[device.key];
        if (settings == null || !client.connected) {
            return;
        }

        bool resized = false;
        settings.sizes.foreach ((zone, size) => {
            if (zone < device.zones.length) {
                var info = device.zones[zone];
                var wanted = size.clamp (info.leds_min, info.leds_max);
                if (info.resizable && wanted != info.leds_count) {
                    client.resize_zone (device.sdk_id, zone, wanted);
                    resized = true;
                }
            }
        });
        if (resized) {
            // The device has other LEDs now; settings are applied again when they have been read
            schedule_refresh ();
            return;
        }

        if (!settings.on) {
            var off = device.find_mode ("Off");
            if (off >= 0) {
                set_mode (device, off, settings);
                return;
            }
        } else if (settings.effect.has_prefix (HARDWARE_PREFIX)) {
            var index = device.find_mode (settings.effect.substring (HARDWARE_PREFIX.length));
            if (index >= 0) {
                set_mode (device, index, settings);
            }

            return;
        }

        var per_led = device.find_per_led_mode ();
        if (per_led >= 0) {
            var dim = set_mode (device, per_led, settings);
            client.update_leds (device.sdk_id, Effects.render (Effects.layout (device), settings, now (),
                                                               current_levels (), dim));
            return;
        }

        // Devices that only have one colour for everything
        var index = device.find_mode ("Static");
        if (index >= 0) {
            var one = new DeviceSettings ();
            one.merge (settings.to_json ());
            if (!settings.on) {
                one.color = one.color2 = 0;
            }

            set_mode (device, index, one);
        }
    }

    private static double now () {
        return get_monotonic_time () / (double) TimeSpan.SECOND;
    }

    private double[] current_levels () {
        return queue.at (get_monotonic_time ());
    }

    public void feed_levels (double[] new_levels) {
        queue.push (new_levels, get_monotonic_time ());
    }

    /* How late the lights follow the audio (0 to 1000 ms) and how hard it drives them (0 to 100) */
    public void set_audio_tuning (int delay_ms, int gain) {
        store.audio_delay_ms = delay_ms.clamp (0, LevelQueue.MAX_DELAY_MS);
        store.audio_gain = gain.clamp (0, 100);
        queue.delay_ms = store.audio_delay_ms;
        queue.gain = store.audio_gain;
        store.save ();
        changed ();
    }

    /* The timer only runs while something moves */
    private void update_timer () {
        bool animated = false;
        bool audio = false;
        foreach (unowned var device in devices) {
            var settings = store.devices[device.key];
            if (settings != null && device.find_per_led_mode () >= 0) {
                animated = animated || settings.animated;
                audio = audio || settings.wants_audio;
            }
        }

        if (audio != wants_audio) {
            wants_audio = audio;
            changed ();
        }

        if (animated && !suspended && timer == 0) {
            timer = Timeout.add (FRAME_MS, () => {
                draw ();
                return Source.CONTINUE;
            });
        } else if ((!animated || suspended) && timer != 0) {
            Source.remove (timer);
            timer = 0;
        }
    }

    private void draw () {
        tick++;
        var time = now ();
        foreach (unowned var device in devices) {
            var settings = store.devices[device.key];
            if (settings == null || !settings.animated || (device.on_smbus && tick % SMBUS_DIVIDER != 0)
                || client.busy (device.sdk_id)) {
                continue;
            }

            var index = device.find_per_led_mode ();
            if (index < 0) {
                continue;
            }

            var dim = (device.modes[index].flags & MODE_HAS_BRIGHTNESS) != 0 ? 1.0 : settings.brightness / 100.0;
            var frame = Effects.render (Effects.layout (device), settings, time, current_levels (), dim);
            var last = last_frames[device.key];
            // Don't keep writing what is already there (silence, a solid zone)
            if (last != null && last.colors.length == frame.length
                && Memory.cmp (last.colors, frame, frame.length * sizeof (uint32)) == 0) {
                continue;
            }

            client.update_leds (device.sdk_id, frame);
            var sent = new Frame ();
            sent.colors = (owned) frame;
            last_frames[device.key] = sent;
        }
    }

    public void set_detect_smbus (bool enabled) {
        if (store.detect_smbus == enabled) {
            return;
        }

        store.detect_smbus = enabled;
        store.save ();
        client.set_detect_smbus (enabled);
        client.rescan ();
        changed ();
    }

    /* A device was plugged in or out */
    public void hardware_changed () {
        if (rescan_source != 0) {
            Source.remove (rescan_source);
        }

        rescan_source = Timeout.add_seconds (2, () => {
            rescan_source = 0;
            client.rescan ();
            return Source.REMOVE;
        });
    }

    public void prepare_for_sleep (bool sleeping) {
        suspended = sleeping;
        update_timer ();
        if (!sleeping) {
            // Handles to USB devices can be stale after sleep; detection ends by applying everything again
            hardware_changed ();
        }
    }
}
