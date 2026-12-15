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

    private double fraction (double value) {
        return value - Math.floor (value);
    }

    private bool silent (double[] levels) {
        foreach (var level in levels) {
            if (level > 0.02) {
                return false;
            }
        }

        return true;
    }

    /* How high a level meter stands, 0 to 1. The bands are relative to the loudest lately heard, and their average
     * hardly moves with music, so this follows the strongest four and stretches the range they play in. */
    private double meter (double[] levels) {
        double[] top = { 0, 0, 0, 0 };
        foreach (var level in levels) {
            var value = level;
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

    /* One LED. @levels are the loudness of each frequency band, 0 to 1, low to high; empty when nothing is heard. */
    public uint32 pixel (string effect, DeviceSettings settings, Position at, uint32 color, double time, double[] levels) {
        var turns = time * rate (settings.speed);
        switch (effect) {
            case EFFECT_BREATHING:
                return Colors.scale (color, 0.5 - 0.5 * Math.cos (turns * 2 * Math.PI));
            case EFFECT_COLOR_CYCLE:
                return Colors.hue (turns * 0.5);
            case EFFECT_RAINBOW:
                return Colors.hue (at.x - turns);
            case EFFECT_GRADIENT:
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

                var band = (int) Math.round (at.x.clamp (0, 1) * (levels.length - 1));
                return Colors.scale (Colors.mix (color, settings.color2, at.x), 0.05 + 0.95 * levels[band]);
            case EFFECT_BEAT:
                if (silent (levels)) {
                    return color;
                }

                double bass = 0;
                var low = int.min (3, levels.length);
                for (int i = 0; i < low; i++) {
                    bass = double.max (bass, levels[i]);
                }

                return Colors.scale (color, 0.08 + 0.92 * bass * bass);
            case EFFECT_LEVEL:
                if (silent (levels)) {
                    return color;
                }

                // Each area fades in over its own stretch of the meter rather than snapping on
                var lit = ((meter (levels) - at.x * 0.75) / 0.25).clamp (0, 1);
                return Colors.scale (Colors.mix (color, settings.color2, at.x), lit);
            default:
                return color;
        }
    }

    /* The whole device. @dim scales the result, for modes that have no brightness of their own. */
    public uint32[] render (Position[] positions, DeviceSettings settings, double time, double[] levels, double dim) {
        var frame = new uint32[positions.length];
        for (int i = 0; i < positions.length; i++) {
            var at = positions[i];
            var effect = settings.effect_for_zone (at.zone);
            var color = base_color (settings, at.zone, at.index);
            frame[i] = settings.on ? Colors.scale (pixel (effect, settings, at, color, time, levels), dim) : 0;
        }

        return frame;
    }
}
