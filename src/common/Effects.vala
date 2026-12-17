/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* What every LED should show at a given moment. Time comes from one clock, so devices with the same effect move
 * together. */
namespace Lighting.Effects {
    public struct Position {
        public uint zone;
        /* Left to right within the zone, 0 to 1 */
        public double x;
        /* Among all LEDs, so neighbours in different zones don't twinkle together */
        public uint index;
    }

    /* Where each of the device's LEDs sits */
    public Position[] layout (Device device) {
        var positions = new Position[device.led_count];
        uint first = 0;
        for (uint z = 0; z < device.zones.length && first < positions.length; z++) {
            var zone = device.zones[z];
            var count = uint.min (zone.leds_count, positions.length - first);
            for (uint i = 0; i < count; i++) {
                positions[first + i] = { z, count > 1 ? (double) i / (count - 1) : 0.5, first + i };
            }

            if (zone.matrix_width > 1) {
                for (uint cell = 0; cell < zone.matrix.length; cell++) {
                    var led = zone.matrix[cell];
                    if (led < count) {
                        positions[first + led].x = (double) (cell % zone.matrix_width) / (zone.matrix_width - 1);
                    }
                }
            }

            first += count;
        }

        for (uint i = first; i < positions.length; i++) {
            positions[i] = { 0, 0.5, i };
        }

        return positions;
    }

    private class SchemeColors {
        public uint32[]? colors;
    }

    /* The colour the user gave this LED, before any effect */
    public uint32 base_color (DeviceSettings settings, uint zone, uint led) {
        uint32 value;
        if (settings.leds.lookup_extended (led, null, out value)) {
            return value;
        }

        var own = settings.zones[zone];
        return own != null && own.color != null ? Colors.from_hex (own.color, settings.color) : settings.color;
    }

    /* Cycles per second for a speed of 0 to 100 */
    private double rate (uint speed) {
        return 0.05 + speed / 100.0 * 0.95;
    }

    /* How many frequency bands the listener sends; anything after them is loudness and beat strength */
    private const int BANDS = 16;

    /* How much more or less the lights answer than the music asks for */
    private double gain (DeviceSettings settings) {
        return 0.4 + settings.sensitivity / 100.0 * 2.2;
    }

    /* Lights look much brighter than the power they get, so a straight scale hides most of the range */
    private double shape (double level) {
        var l = level.clamp (0, 1);
        return 0.03 + 0.97 * l * l;
    }

    private int band_count (double[] levels) {
        return int.min (levels.length, BANDS);
    }

    /* How loud it is, 0 to 1 */
    private double loudness (double[] levels) {
        return levels.length > BANDS ? levels[BANDS] : meter (levels);
    }

    /* How hard something just hit, 0 to 1 */
    private double strike (double[] levels) {
        return levels.length > BANDS + 1 ? levels[BANDS + 1] : 0.0;
    }

    /* Low sounds against high ones, 0 to 1 */
    private double tilt (double[] levels) {
        var count = band_count (levels);
        if (count < 8) {
            return 0.5;
        }

        double low = 0, high = 0;
        for (int i = 0; i < count / 4; i++) {
            low += levels[i];
        }

        for (int i = count / 2; i < count; i++) {
            high += levels[i];
        }

        low /= count / 4;
        high /= count - count / 2;
        var balance = high / (low + high + 0.02);
        return (0.5 + (balance - 0.5) * 1.6).clamp (0, 1);
    }

    private double fraction (double value) {
        return value - Math.floor (value);
    }

    private bool silent (double[] levels) {
        for (int i = 0; i < band_count (levels); i++) {
            if (levels[i] > 0.02) {
                return false;
            }
        }

        return true;
    }

    /* How high a level meter stands, 0 to 1. The bands are relative to the loudest lately heard, and their average
     * hardly moves with music, so this follows the strongest four and stretches the range they play in. */
    private double meter (double[] levels) {
        double[] top = { 0, 0, 0, 0 };
        for (int j = 0; j < band_count (levels); j++) {
            var value = levels[j];
            for (int i = 0; i < top.length; i++) {
                if (value > top[i]) {
                    var lower = top[i];
                    top[i] = value;
                    value = lower;
                }
            }
        }

        return (((top[0] + top[1] + top[2] + top[3]) / 4 - 0.2) / 0.55).clamp (0, 1);
    }

    /* The color along a strip: the scheme, or from one color to the second */
    private uint32 spread (uint32[]? scheme, uint32 color, uint32 color2, double x) {
        return scheme != null ? Palettes.sample (scheme, x, false) : Colors.mix (color, color2, x);
    }

    /* One LED. @levels are the loudness of each frequency band, 0 to 1, low to high; empty when nothing is heard.
     * @scheme is the zone's color scheme, null when the LED has a color of its own; @color is then already the scheme's
     * color for this LED. */
    public uint32 pixel (string effect, DeviceSettings settings, Position at, uint32 color, double time, double[] levels,
                         uint32[]? scheme = null) {
        var turns = time * rate (settings.speed);
        switch (effect) {
            case EFFECT_BREATHING:
                return Colors.scale (color, 0.5 - 0.5 * Math.cos (turns * 2 * Math.PI));
            case EFFECT_COLOR_CYCLE:
                return Colors.hue (turns * 0.5);
            case EFFECT_RAINBOW:
                return Colors.hue (at.x - turns);
            case EFFECT_GRADIENT:
                if (scheme != null) {
                    // The whole scheme travels round the strip, and its last color blends back into its first
                    return Palettes.sample (scheme, at.x - turns, true);
                }

                var t = fraction ((at.x - turns) * 0.5) * 2;
                return Colors.mix (color, settings.color2, t > 1 ? 2 - t : t);
            case EFFECT_TWINKLE:
                // Each LED has its own, steady, phase
                var phase = fraction (Math.sin (at.index * 12.9898) * 43758.5453);
                var glow = Math.sin (fraction (turns + phase) * 2 * Math.PI);
                return Colors.scale (color, 0.15 + 0.85 * Math.pow (double.max (glow, 0), 6));
            case EFFECT_SPECTRUM:
                if (silent (levels)) {
                    return color;
                }

                var band = (int) Math.round (at.x.clamp (0, 1) * (band_count (levels) - 1));
                return Colors.scale (spread (scheme, color, settings.color2, at.x), shape (levels[band] * gain (settings)));
            case EFFECT_BEAT:
                if (silent (levels)) {
                    return color;
                }

                double bass = 0;
                var low = int.min (3, levels.length);
                for (int i = 0; i < low; i++) {
                    bass = double.max (bass, levels[i]);
                }

                return Colors.scale (color, shape (bass * gain (settings)));
            case EFFECT_LEVEL:
                if (silent (levels)) {
                    return color;
                }

                // Each area fades in over its own stretch of the meter rather than snapping on
                var lit = ((double.min (loudness (levels) * gain (settings) * 0.6, 1.0) - at.x * 0.75) / 0.25).clamp (0, 1);
                return Colors.scale (spread (scheme, color, settings.color2, at.x), lit);
            case EFFECT_REACTIVE:
                if (silent (levels)) {
                    return color;
                }

                // Loudness and hits set the brightness, each light leans a little on its own band, and the balance of
                // low and high sounds moves the color along the scheme (or the rainbow, without one)
                var hit = strike (levels);
                var drive = double.max (Math.pow (loudness (levels), 1.5), hit);
                var own = levels[(int) Math.round (at.x.clamp (0, 1) * (band_count (levels) - 1))];
                var level = (0.7 * drive + 0.3 * own) * gain (settings);
                var where = (0.1 * at.x + 0.8 * tilt (levels) + 0.1 * hit).clamp (0, 1);
                // A light the user painted keeps its own color; the rest follow the scheme, or the rainbow without one
                var tone = scheme != null ? Palettes.sample (scheme, where, false)
                    : (settings.leds.contains (at.index) ? color : Colors.hue (where * 0.8));
                return Colors.scale (tone, shape (level));
            case EFFECT_RAINBOW_PULSE:
                // The rainbow keeps sweeping round; loudness and hits set how bright it is, and a hit nudges it on
                if (silent (levels)) {
                    return Colors.scale (Colors.hue (at.x - turns), 0.35);
                }

                var punch = strike (levels);
                var beat = double.max (Math.pow (loudness (levels), 1.5), punch);
                var mine = levels[(int) Math.round (at.x.clamp (0, 1) * (band_count (levels) - 1))];
                var glow = (0.7 * beat + 0.3 * mine) * gain (settings);
                return Colors.scale (Colors.hue (at.x - turns + 0.12 * punch), 0.18 + 0.82 * shape (glow));
            default:
                return color;
        }
    }

    /* The whole device. @dim scales the result, for modes that have no brightness of their own. */
    public uint32[] render (Position[] positions, DeviceSettings settings, double time, double[] levels, double dim) {
        var frame = new uint32[positions.length];
        var schemes = new HashTable<uint, SchemeColors> (direct_hash, direct_equal);
        for (int i = 0; i < positions.length; i++) {
            var at = positions[i];
            var effect = settings.effect_for_zone (at.zone);

            var known = schemes[at.zone];
            if (known == null) {
                known = new SchemeColors ();
                known.colors = Palettes.resolve (settings.palette_for_zone (at.zone));
                schemes[at.zone] = known;
            }

            // A light the user painted keeps its color; the others take the scheme's
            uint32[]? scheme = settings.leds.contains (at.index) ? null : known.colors;
            var color = scheme != null ? Palettes.sample (scheme, at.x, false) : base_color (settings, at.zone, at.index);
            frame[i] = settings.on ? Colors.scale (pixel (effect, settings, at, color, time, levels, scheme), dim) : 0;
        }

        return frame;
    }
}
