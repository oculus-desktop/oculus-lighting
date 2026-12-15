/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The loudness of sixteen bands, spaced as we hear them, from a block of samples */
public class Lighting.Spectrum : Object {
    public const int RATE = 24000;
    /* About 30 blocks a second */
    public const int SAMPLES = 800;
    public const int BANDS = 16;

    /* The transform looks back a little further than one block, to tell low notes apart */
    private const int SIZE = 1024;

    private double[] history = new double[SIZE];
    private double[] smoothed = new double[BANDS];
    /* The loudest recently heard, so quiet music still moves the lights */
    private double peak = 0.05;

    /* Radix 2, in place */
    private static void transform (double[] re, double[] im) {
        var n = re.length;
        for (int i = 1, j = 0; i < n; i++) {
            var bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) {
                j ^= bit;
            }

            j |= bit;
            if (i < j) {
                var swap = re[i];
                re[i] = re[j];
                re[j] = swap;
                swap = im[i];
                im[i] = im[j];
                im[j] = swap;
            }
        }

        for (int length = 2; length <= n; length <<= 1) {
            var angle = -2.0 * Math.PI / length;
            for (int start = 0; start < n; start += length) {
                for (int k = 0; k < length / 2; k++) {
                    var across = Math.cos (angle * k);
                    var along = Math.sin (angle * k);
                    int even = start + k, odd = even + length / 2;
                    var x = re[odd] * across - im[odd] * along;
                    var y = re[odd] * along + im[odd] * across;
                    re[odd] = re[even] - x;
                    im[odd] = im[even] - y;
                    re[even] += x;
                    im[even] += y;
                }
            }
        }
    }

    /* Where a band begins: 40 Hz to 10 kHz */
    private static double edge (int band) {
        return 40.0 * Math.pow (250.0, (double) band / BANDS);
    }

    public double[] levels (double[] samples) {
        var fresh = int.min (samples.length, SIZE);
        for (int i = 0; i < SIZE - fresh; i++) {
            history[i] = history[i + fresh];
        }

        for (int i = 0; i < fresh; i++) {
            history[SIZE - fresh + i] = samples[samples.length - fresh + i];
        }

        var re = new double[SIZE];
        var im = new double[SIZE];
        for (int i = 0; i < SIZE; i++) {
            // Hann window, against leaking into the other bands
            re[i] = history[i] * (0.5 - 0.5 * Math.cos (2.0 * Math.PI * i / (SIZE - 1)));
        }

        transform (re, im);

        var result = new double[BANDS];
        for (int band = 0; band < BANDS; band++) {
            // The strongest note anywhere in the band; a narrow low band still gets one bin
            var first = int.max (1, (int) Math.round (edge (band) * SIZE / RATE));
            var last = int.min (SIZE / 2, int.max (first + 1, (int) Math.round (edge (band + 1) * SIZE / RATE)));
            for (int bin = first; bin < last; bin++) {
                result[band] = double.max (result[band], Math.sqrt (re[bin] * re[bin] + im[bin] * im[bin]) * 4.0 / SIZE);
            }
        }

        double loudest = 0;
        foreach (var value in result) {
            loudest = double.max (loudest, value);
        }

        peak = double.max (double.max (loudest, peak * 0.995), 0.05);
        for (int band = 0; band < BANDS; band++) {
            // Quick to rise, slower to fall; below the noise floor is nothing
            var value = result[band] < 0.001 ? 0 : (result[band] / peak).clamp (0, 1);
            smoothed[band] = value > smoothed[band] ? value : smoothed[band] * 0.75 + value * 0.25;
            result[band] = smoothed[band] < 0.005 ? 0 : smoothed[band];
        }

        return result;
    }
}
