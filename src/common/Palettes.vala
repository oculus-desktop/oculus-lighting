/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Color schemes: a few colors blended along a strip, so any number of lights gets a good result from one choice.
 * A scheme is named ("sunset") or written out ("custom:#ff0000,#0000ff"). Nothing here knows how many lights there are. */
namespace Lighting.Palettes {
    public const uint MIN_STOPS = 2;
    public const uint MAX_STOPS = 5;
    public const string CUSTOM_PREFIX = "custom:";

    private const string[] IDS = {
        "sunset", "ocean", "fire", "aurora", "candy", "forest", "ice", "ember"
    };

    private const string[] STOPS = {
        "#ffd200,#ff6a00,#e0115f,#6a0dad",
        "#00ffd0,#0080ff,#2a2aff",
        "#ffe000,#ff6a00,#ff0000",
        "#00ff87,#00c8ff,#a020f0",
        "#ff4fa3,#b84fff,#4fd8ff",
        "#00ff55,#a8ff00,#00a86b",
        "#ffffff,#7fdfff,#2a7fff",
        "#ff0000,#ffa500"
    };

    public unowned string[] ids () {
        return IDS;
    }

    public bool is_custom (string palette) {
        return palette.has_prefix (CUSTOM_PREFIX);
    }

    private bool valid_hex (string hex) {
        if (hex.length != 7 || hex[0] != '#') {
            return false;
        }

        for (int i = 1; i < 7; i++) {
            if (!hex[i].isxdigit ()) {
                return false;
            }
        }

        return true;
    }

    private uint32[]? parse (string list) {
        var parts = list.split (",");
        if (parts.length < MIN_STOPS || parts.length > MAX_STOPS) {
            return null;
        }

        var stops = new uint32[parts.length];
        for (int i = 0; i < parts.length; i++) {
            if (!valid_hex (parts[i])) {
                return null;
            }

            stops[i] = Colors.from_hex (parts[i]);
        }

        return stops;
    }

    /* The colors of @palette, or null for none or for something that is not a scheme */
    public uint32[]? resolve (string? palette) {
        if (palette == null || palette == "") {
            return null;
        }

        if (is_custom (palette)) {
            return parse (palette.substring (CUSTOM_PREFIX.length));
        }

        for (int i = 0; i < IDS.length; i++) {
            if (IDS[i] == palette) {
                return parse (STOPS[i]);
            }
        }

        return null;
    }

    /* "" (no scheme) or something that resolve() understands */
    public bool is_valid (string palette) {
        return palette == "" || resolve (palette) != null;
    }

    public string custom (uint32[] stops) {
        var text = new StringBuilder (CUSTOM_PREFIX);
        for (int i = 0; i < stops.length && i < MAX_STOPS; i++) {
            if (i > 0) {
                text.append_c (',');
            }

            text.append (Colors.to_hex (stops[i]));
        }

        return text.str;
    }

    /* The color @x of the way along the strip, 0 to 1. With @loop the last color blends back into the first, so a ring
     * has no seam. */
    public uint32 sample (uint32[] stops, double x, bool loop) {
        if (stops.length == 0) {
            return 0;
        }

        if (stops.length == 1) {
            return stops[0];
        }

        double position;
        int segments;
        if (loop) {
            position = (x - Math.floor (x)) * stops.length;
            segments = stops.length;
        } else {
            position = x.clamp (0.0, 1.0) * (stops.length - 1);
            segments = stops.length - 1;
        }

        var index = int.min ((int) Math.floor (position), segments - 1);
        var from = stops[index];
        var to = stops[(index + 1) % stops.length];
        return Colors.mix (from, to, position - index);
    }
}
