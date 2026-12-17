/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Lighting {
    /* Holds the loudness the listener sends for a moment, so the lights can follow audio that comes out late (a
     * Bluetooth speaker, another computer), and sets how hard the music drives them. */
    public class LevelQueue : Object {
        public const int MAX_DELAY_MS = 1000;
        /* Levels older than this count as silence */
        public const int64 STALE = 500 * TimeSpan.MILLISECOND;

        private class Entry {
            public int64 at;
            public double[] levels;
        }

        private Queue<Entry> entries = new Queue<Entry> ();

        /* How late the lights follow, in milliseconds */
        public int delay_ms { get; set; default = 0; }
        /* 0 to 100; 50 leaves the levels as they are, below turns the music down, above up */
        public int gain { get; set; default = 50; }

        public static double gain_factor (int gain) {
            return Math.pow (2.0, (gain.clamp (0, 100) - 50) / 25.0);
        }

        public void push (double[] levels, int64 now) {
            var entry = new Entry ();
            var factor = gain_factor (gain);
            entry.at = now;
            entry.levels = new double[int.min (levels.length, 32)];
            for (int i = 0; i < entry.levels.length; i++) {
                entry.levels[i] = levels[i].is_finite () ? (levels[i] * factor).clamp (0, 1) : 0;
            }

            entries.push_tail (entry);
            // Nothing older than the longest delay and the stale time is ever wanted
            var oldest = now - (MAX_DELAY_MS * TimeSpan.MILLISECOND + STALE);
            while (entries.length > 1 && entries.peek_head ().at < oldest) {
                entries.pop_head ();
            }
        }

        /* What the lights should show at @now: the newest levels that are at least the delay old. Empty when there are
         * none yet, or the last of them is stale. */
        public double[] at (int64 now) {
            var wanted = now - delay_ms.clamp (0, MAX_DELAY_MS) * TimeSpan.MILLISECOND;
            Entry? found = null;
            foreach (var entry in entries.head) {
                if (entry.at <= wanted) {
                    found = entry;
                } else {
                    break;
                }
            }

            if (found == null || wanted - found.at > STALE) {
                return new double[0];
            }

            return found.levels;
        }

        /* The newest levels, for a meter, ignoring the delay */
        public double[] latest (int64 now) {
            var entry = entries.peek_tail ();
            return entry != null && now - entry.at < STALE ? entry.levels : new double[0];
        }
    }
}
