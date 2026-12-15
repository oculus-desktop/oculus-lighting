/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Colours as OpenRGB carries them: 0x00BBGGRR */
namespace Lighting.Colors {
    public uint32 rgb (uint r, uint g, uint b) {
        return (uint32) ((r & 0xff) | ((g & 0xff) << 8) | ((b & 0xff) << 16));
    }

    public uint red (uint32 c) { return c & 0xff; }
    public uint green (uint32 c) { return (c >> 8) & 0xff; }
    public uint blue (uint32 c) { return (c >> 16) & 0xff; }

    public uint32 scale (uint32 c, double factor) {
        var f = factor.clamp (0.0, 1.0);
        return rgb ((uint) Math.round (red (c) * f), (uint) Math.round (green (c) * f), (uint) Math.round (blue (c) * f));
    }

    public uint32 mix (uint32 a, uint32 b, double t) {
        var f = t.clamp (0.0, 1.0);
        return rgb ((uint) Math.round (red (a) + ((double) red (b) - red (a)) * f),
                    (uint) Math.round (green (a) + ((double) green (b) - green (a)) * f),
                    (uint) Math.round (blue (a) + ((double) blue (b) - blue (a)) * f));
    }

    /* Full saturation and value; hue in turns */
    public uint32 hue (double turns) {
        var h = (turns - Math.floor (turns)) * 6.0;
        var x = (uint) Math.round (255.0 * (1.0 - Math.fabs (Math.fmod (h, 2.0) - 1.0)));
        switch ((int) h) {
            case 0: return rgb (255, x, 0);
            case 1: return rgb (x, 255, 0);
            case 2: return rgb (0, 255, x);
            case 3: return rgb (0, x, 255);
            case 4: return rgb (x, 0, 255);
            default: return rgb (255, 0, x);
        }
    }

    public string to_hex (uint32 c) {
        return "#%02x%02x%02x".printf (red (c), green (c), blue (c));
    }

    /* "#rrggbb"; anything else is @fallback */
    public uint32 from_hex (string? hex, uint32 fallback = 0) {
        if (hex == null || hex.length != 7 || hex[0] != '#') {
            return fallback;
        }

        for (int i = 1; i < 7; i++) {
            if (!hex[i].isxdigit ()) {
                return fallback;
            }
        }

        var value = (uint) uint64.parse (hex.substring (1), 16);
        return rgb (value >> 16, value >> 8, value);
    }
}
