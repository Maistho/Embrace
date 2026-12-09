// Tests for HugParametricEQ, the filters behind the parametric EQ effect.
//
// SOURCES: Source/HugParametricEQ.m

#import "TestSupport.h"
#import "HugParametricEQ.h"

#include <math.h>


static const double sSampleRate = 48000;


static HugEQBand sBand(HugEQBandType type, float frequency, float gain, float q)
{
    HugEQBand band = { true, type, frequency, gain, q };
    return band;
}


// Runs a sine through eq and returns the gain in dB, measured after the
// filters and smoothing have settled
static double sMeasureGain(HugParametricEQ *eq, double frequency)
{
    int settle = 24000, measure = 24000;
    int total = settle + measure;

    float *left  = malloc(total * sizeof(float));
    float *right = malloc(total * sizeof(float));

    for (int i = 0; i < total; i++) {
        left[i] = right[i] = 0.25 * sin(2 * M_PI * frequency * i / sSampleRate);
    }

    // Process in uneven chunks, like a render callback would
    for (int offset = 0; offset < total; ) {
        int count = MIN(509, total - offset);
        HugParametricEQProcess(eq, left + offset, right + offset, count);
        offset += count;
    }

    double sum = 0;
    for (int i = settle; i < total; i++) sum += left[i] * left[i];

    double rms = sqrt(sum / measure);
    double inputRMS = 0.25 / M_SQRT2;

    free(left);
    free(right);

    return 20 * log10(rms / inputRMS);
}


TEST_CASE(testResponseMatchesProcessing)
{
    // The curve the editor draws must be what the audio actually gets
    HugEQBand bands[] = {
        sBand(HugEQBandTypeBell,      1000,  6,  1.0),
        sBand(HugEQBandTypeBell,      3000, -9,  8.0),
        sBand(HugEQBandTypeLowShelf,   150, -5,  0.707),
        sBand(HugEQBandTypeHighShelf, 8000,  4,  1.2),
        sBand(HugEQBandTypeLowCut,      80,  0,  HugEQCutQ),
        sBand(HugEQBandTypeHighCut,   5000,  0,  HugEQCutQ),
    };

    double frequencies[] = { 40, 80, 150, 400, 1000, 2900, 3000, 5000, 8000, 15000 };

    for (NSInteger b = 0; b < 6; b++) {
        for (NSInteger f = 0; f < 10; f++) {
            HugParametricEQ *eq = HugParametricEQCreate(sSampleRate);
            HugParametricEQSetBands(eq, &bands[b], 1);

            double measured = sMeasureGain(eq, frequencies[f]);
            double expected = HugEQBandGetResponse(bands[b], sSampleRate, frequencies[f]);

            TEST_CHECK(fabs(measured - expected) < 0.1, @"band %ld at %g Hz: measured %.2f dB, response says %.2f dB", (long)b, frequencies[f], measured, expected);

            HugParametricEQFree(eq);
        }
    }
}


TEST_CASE(testBandsCombine)
{
    HugEQBand bands[] = {
        sBand(HugEQBandTypeLowShelf,   120, -4, 0.707),
        sBand(HugEQBandTypeBell,       300, -3, 1.0),
        sBand(HugEQBandTypeHighShelf, 7000, -3, 0.707),
    };

    double frequencies[] = { 60, 300, 1000, 12000 };

    for (NSInteger f = 0; f < 4; f++) {
        HugParametricEQ *eq = HugParametricEQCreate(sSampleRate);
        HugParametricEQSetBands(eq, bands, 3);

        double expected = 0;
        for (NSInteger b = 0; b < 3; b++) expected += HugEQBandGetResponse(bands[b], sSampleRate, frequencies[f]);

        double measured = sMeasureGain(eq, frequencies[f]);
        TEST_CHECK(fabs(measured - expected) < 0.1, @"%g Hz: measured %.2f dB, expected %.2f dB", frequencies[f], measured, expected);

        HugParametricEQFree(eq);
    }
}


TEST_CASE(testDesignedLevels)
{
    // Bell reaches its gain at its center
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeBell, 1000, -6, 2), sSampleRate, 1000) + 6) < 0.01);

    // Shelves reach their gain far from the corner, and half of it at the corner
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeLowShelf, 200, -6, 0.707), sSampleRate, 20) + 6) < 0.1);
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeLowShelf, 200, -6, 0.707), sSampleRate, 200) + 3) < 0.01);
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeLowShelf, 200, -6, 0.707), sSampleRate, 5000)) < 0.1);
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeHighShelf, 4000, 6, 0.707), sSampleRate, 20000) - 6) < 0.2);

    // Cuts are -3 dB at the cutoff and fall 12 dB per octave
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeLowCut, 100, 0, HugEQCutQ), sSampleRate, 100) + 3.01) < 0.05);
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeLowCut, 100, 0, HugEQCutQ), sSampleRate, 25) + 24) < 0.5);
    TEST_CHECK(fabs(HugEQBandGetResponse(sBand(HugEQBandTypeHighCut, 2000, 0, HugEQCutQ), sSampleRate, 2000) + 3.01) < 0.05);

    // Disabled bands do nothing
    HugEQBand off = sBand(HugEQBandTypeBell, 1000, 12, 1);
    off.enabled = false;
    TEST_CHECK(HugEQBandGetResponse(off, sSampleRate, 1000) == 0);
}


TEST_CASE(testDisabledBandsAreBitExact)
{
    HugEQBand band = sBand(HugEQBandTypeBell, 1000, 12, 1);
    band.enabled = false;

    HugParametricEQ *eq = HugParametricEQCreate(sSampleRate);
    HugParametricEQSetBands(eq, &band, 1);

    float samples[1000], original[1000];
    for (int i = 0; i < 1000; i++) samples[i] = original[i] = sin(i * 0.1) * 0.5;

    HugParametricEQProcess(eq, samples, NULL, 1000);
    TEST_CHECK(memcmp(samples, original, sizeof(samples)) == 0);

    HugParametricEQFree(eq);
}


// Largest jump between neighboring samples of a low sine while the EQ
// changes, relative to the sine's own largest jump
static double sMeasureWorstStep(void (^change)(HugParametricEQ *eq, int block))
{
    HugParametricEQ *eq = HugParametricEQCreate(sSampleRate);

    int blockSize = 512, blocks = 200;
    float block[512];
    double phase = 0, step = 2 * M_PI * 100 / sSampleRate;
    double previous = 0, worst = 0;

    for (int b = 0; b < blocks; b++) {
        change(eq, b);

        for (int i = 0; i < blockSize; i++) {
            block[i] = 0.5 * sin(phase);
            phase += step;
        }

        HugParametricEQProcess(eq, block, NULL, blockSize);

        for (int i = 0; i < blockSize; i++) {
            if (b > 0 || i > 0) worst = fmax(worst, fabs(block[i] - previous));
            previous = block[i];
        }
    }

    HugParametricEQFree(eq);

    double sineStep = 0.5 * step;
    return worst / sineStep;
}


TEST_CASE(testChangesDontClick)
{
    // A click shows up as a sample-to-sample jump far larger than the
    // sine's. Smoothing keeps it within a small factor of the sine's.
    double gainJump = sMeasureWorstStep(^(HugParametricEQ *eq, int block) {
        HugEQBand band = sBand(HugEQBandTypeLowShelf, 200, (block / 20) % 2 ? 12 : -12, 0.707);
        HugParametricEQSetBands(eq, &band, 1);
    });

    double toggle = sMeasureWorstStep(^(HugParametricEQ *eq, int block) {
        HugEQBand band = sBand(HugEQBandTypeLowCut, 400, 0, HugEQCutQ);
        band.enabled = (block / 20) % 2;
        HugParametricEQSetBands(eq, &band, 1);
    });

    double typeChange = sMeasureWorstStep(^(HugParametricEQ *eq, int block) {
        HugEQBand band = sBand((block / 20) % 2 ? HugEQBandTypeLowCut : HugEQBandTypeLowShelf, 300, 9, 0.707);
        HugParametricEQSetBands(eq, &band, 1);
    });

    double solo = sMeasureWorstStep(^(HugParametricEQ *eq, int block) {
        HugEQBand band = sBand(HugEQBandTypeBell, 1000, 0, 4);
        HugParametricEQSetBands(eq, &band, 1);
        HugParametricEQSetSoloBand(eq, (block / 20) % 2 ? 0 : -1);
    });

    TEST_CHECK(gainJump   < 4, @"gain change step ratio %.2f", gainJump);
    TEST_CHECK(toggle     < 4, @"on/off step ratio %.2f", toggle);
    TEST_CHECK(typeChange < 4, @"type change step ratio %.2f", typeChange);
    TEST_CHECK(solo       < 4, @"solo step ratio %.2f", solo);

    // Sanity check that the measurement catches an unsmoothed jump
    double reset = sMeasureWorstStep(^(HugParametricEQ *eq, int block) {
        HugEQBand band = sBand(HugEQBandTypeLowShelf, 200, (block / 20) % 2 ? 12 : -12, 0.707);
        HugParametricEQSetBands(eq, &band, 1);
        if (block % 20 == 0) HugParametricEQReset(eq);
    });

    TEST_CHECK(reset > 4, @"unsmoothed step ratio %.2f", reset);
}


TEST_CASE(testSoloIsolatesTheBand)
{
    HugEQBand bell = sBand(HugEQBandTypeBell, 2000, -6, 4);
    HugEQBand lowShelf = sBand(HugEQBandTypeLowShelf, 200, -6, 0.707);

    HugParametricEQ *eq = HugParametricEQCreate(sSampleRate);

    HugParametricEQSetBands(eq, &bell, 1);
    HugParametricEQSetSoloBand(eq, 0);

    // Soloing plays the band's region at full level, whatever its gain
    TEST_CHECK(fabs(sMeasureGain(eq, 2000)) < 0.2, @"solo at center: %.2f dB", sMeasureGain(eq, 2000));
    TEST_CHECK(sMeasureGain(eq, 500) < -15, @"solo far below: %.2f dB", sMeasureGain(eq, 500));

    HugParametricEQSetBands(eq, &lowShelf, 1);
    TEST_CHECK(sMeasureGain(eq, 50) > -1, @"low shelf solo below corner: %.2f dB", sMeasureGain(eq, 50));
    TEST_CHECK(sMeasureGain(eq, 2000) < -30, @"low shelf solo above: %.2f dB", sMeasureGain(eq, 2000));

    HugParametricEQSetSoloBand(eq, -1);
    double expected = HugEQBandGetResponse(lowShelf, sSampleRate, 50);
    TEST_CHECK(fabs(sMeasureGain(eq, 50) - expected) < 0.1, @"after solo: %.2f dB", sMeasureGain(eq, 50));

    HugParametricEQFree(eq);
}


TEST_CASE(testClamp)
{
    HugEQBand band = HugEQBandClamp(sBand(HugEQBandTypeBell, 5, 40, 100));
    TEST_CHECK(band.frequency == HugEQMinFrequency && band.gain == HugEQMaxGain && band.q == HugEQBandGetMaxQ(HugEQBandTypeBell));

    band = HugEQBandClamp(sBand(HugEQBandTypeLowCut, 50000, -40, 5));
    TEST_CHECK(band.frequency == HugEQMaxFrequency && band.gain == -HugEQMaxGain && band.q == HugEQCutQ);

    band = HugEQBandClamp(sBand((HugEQBandType)99, NAN, NAN, NAN));
    TEST_CHECK(band.type == HugEQBandTypeBell && band.frequency == HugEQMinFrequency && isfinite(band.gain) && isfinite(band.q));

    // Above 0.45 * sample rate the filter stays stable instead of failing
    double response = HugEQBandGetResponse(sBand(HugEQBandTypeHighShelf, 20000, 6, 0.707), 22050, 1000);
    TEST_CHECK(isfinite(response), @"response at low sample rate: %g", response);
}


int main(int argc, const char *argv[])
{
    TEST_RUN(testResponseMatchesProcessing);
    TEST_RUN(testBandsCombine);
    TEST_RUN(testDesignedLevels);
    TEST_RUN(testDisabledBandsAreBitExact);
    TEST_RUN(testChangesDontClick);
    TEST_RUN(testSoloIsolatesTheBand);
    TEST_RUN(testClamp);
    TEST_FINISH();
}
