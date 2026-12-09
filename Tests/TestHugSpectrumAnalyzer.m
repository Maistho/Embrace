// Tests for HugSpectrumAnalyzer, which drives the graphic EQ's live spectrum.
//
// SOURCES: Source/HugSpectrumAnalyzer.m
// FRAMEWORKS: Accelerate

#import "TestSupport.h"
#import "HugSpectrumAnalyzer.h"

#include <math.h>


static void sGetOctaveCenters(double *out)
{
    for (NSInteger i = 0; i < 10; i++) out[i] = 32.0 * pow(2, i);
}


static void sGetThirdOctaveCenters(double *out)
{
    for (NSInteger i = 0; i < 31; i++) out[i] = 1000.0 * pow(2, (i - 17) / 3.0);
}


static void sAppendSine(HugSpectrumAnalyzer *analyzer, double frequency, double amplitude, size_t count)
{
    double sampleRate = HugSpectrumAnalyzerGetSampleRate(analyzer);
    float *samples = malloc(count * sizeof(float));

    for (size_t i = 0; i < count; i++) {
        samples[i] = amplitude * sin(2 * M_PI * frequency * i / sampleRate);
    }

    HugSpectrumAnalyzerAppend(analyzer, samples, count);
    free(samples);
}


static NSInteger sIndexOfMax(const float *levels, NSInteger count)
{
    NSInteger result = 0;
    for (NSInteger i = 1; i < count; i++) {
        if (levels[i] > levels[result]) result = i;
    }
    return result;
}


TEST_CASE(testFullScaleSineReadsZeroDecibels)
{
    double rates[] = { 44100, 48000, 96000, 192000 };

    for (NSInteger r = 0; r < 4; r++) {
        HugSpectrumAnalyzer *analyzer = HugSpectrumAnalyzerCreate(rates[r]);
        sAppendSine(analyzer, 1024, 1.0, HugSpectrumAnalyzerGetFrameCount(analyzer));

        double centers[10];
        float levels[10];
        sGetOctaveCenters(centers);
        HugSpectrumAnalyzerGetBandLevels(analyzer, centers, 10, levels);

        TEST_CHECK(fabsf(levels[5]) < 0.25, @"%g Hz: 1 kHz band read %g dB", rates[r], levels[5]);

        for (NSInteger i = 0; i < 10; i++) {
            if (labs(i - 5) >= 2) {
                TEST_CHECK(levels[i] < -60, @"%g Hz: band %ld read %g dB", rates[r], (long)i, levels[i]);
            }
        }

        HugSpectrumAnalyzerFree(analyzer);
    }
}


TEST_CASE(testHalfAmplitudeReadsMinusSixDecibels)
{
    HugSpectrumAnalyzer *analyzer = HugSpectrumAnalyzerCreate(48000);
    sAppendSine(analyzer, 256, 0.5, HugSpectrumAnalyzerGetFrameCount(analyzer));

    double centers[10];
    float levels[10];
    sGetOctaveCenters(centers);
    HugSpectrumAnalyzerGetBandLevels(analyzer, centers, 10, levels);

    TEST_CHECK(fabsf(levels[3] - (-6.02f)) < 0.25, @"256 Hz band read %g dB", levels[3]);

    HugSpectrumAnalyzerFree(analyzer);
}


TEST_CASE(testEachThirdOctaveBandFindsItsSine)
{
    double centers[31];
    float levels[31];
    sGetThirdOctaveCenters(centers);

    HugSpectrumAnalyzer *analyzer = HugSpectrumAnalyzerCreate(48000);

    for (NSInteger b = 0; b < 31; b++) {
        if (centers[b] >= 24000) continue;

        HugSpectrumAnalyzerReset(analyzer);
        sAppendSine(analyzer, centers[b], 1.0, HugSpectrumAnalyzerGetFrameCount(analyzer));
        HugSpectrumAnalyzerGetBandLevels(analyzer, centers, 31, levels);

        TEST_CHECK(sIndexOfMax(levels, 31) == b, @"%g Hz sine was loudest in band %ld", centers[b], (long)sIndexOfMax(levels, 31));
        TEST_CHECK(levels[b] > -3.0, @"%g Hz band read %g dB", centers[b], levels[b]);
    }

    HugSpectrumAnalyzerFree(analyzer);
}


TEST_CASE(testSineOnBandEdgeIsNotCountedTwice)
{
    // A sine on the edge between two bands should split its energy between
    // them, not appear in full in both.
    double centers[10];
    float levels[10];
    sGetOctaveCenters(centers);

    HugSpectrumAnalyzer *analyzer = HugSpectrumAnalyzerCreate(48000);

    double edge = sqrt(centers[5] * centers[6]);
    sAppendSine(analyzer, edge, 1.0, HugSpectrumAnalyzerGetFrameCount(analyzer));
    HugSpectrumAnalyzerGetBandLevels(analyzer, centers, 10, levels);

    double total = 0;
    for (NSInteger i = 0; i < 10; i++) total += pow(10, levels[i] / 10.0);

    TEST_CHECK(fabs(10 * log10(total)) < 0.25, @"bands sum to %g dB", 10 * log10(total));
    TEST_CHECK(fabsf(levels[5] - levels[6]) < 1.0, @"edge sine split %g / %g dB", levels[5], levels[6]);

    HugSpectrumAnalyzerFree(analyzer);
}


TEST_CASE(testWhiteNoiseRisesThreeDecibelsPerOctave)
{
    // White noise has equal power per Hz, so each octave band
    // (twice as wide as the one below) should read about 3 dB higher.
    HugSpectrumAnalyzer *analyzer = HugSpectrumAnalyzerCreate(48000);
    size_t count = HugSpectrumAnalyzerGetFrameCount(analyzer);

    double centers[10];
    float levels[10];
    float average[10] = { 0 };
    sGetOctaveCenters(centers);

    srand48(1);
    NSInteger runs = 20;

    for (NSInteger run = 0; run < runs; run++) {
        float *samples = malloc(count * sizeof(float));
        for (size_t i = 0; i < count; i++) samples[i] = (drand48() * 2 - 1) * 0.5;

        HugSpectrumAnalyzerAppend(analyzer, samples, count);
        free(samples);

        HugSpectrumAnalyzerGetBandLevels(analyzer, centers, 10, levels);
        for (NSInteger i = 0; i < 10; i++) average[i] += levels[i] / runs;
    }

    for (NSInteger i = 2; i < 9; i++) {
        float step = average[i + 1] - average[i];
        TEST_CHECK(fabsf(step - 3.01f) < 0.75, @"band %ld -> %ld rose %g dB", (long)i, (long)(i + 1), step);
    }

    HugSpectrumAnalyzerFree(analyzer);
}


TEST_CASE(testChunkedAppendMatchesSingleAppend)
{
    HugSpectrumAnalyzer *whole   = HugSpectrumAnalyzerCreate(44100);
    HugSpectrumAnalyzer *chunked = HugSpectrumAnalyzerCreate(44100);

    size_t frameCount = HugSpectrumAnalyzerGetFrameCount(whole);
    size_t total = frameCount * 2 + 777;

    float *samples = malloc(total * sizeof(float));
    for (size_t i = 0; i < total; i++) {
        samples[i] = 0.3 * sin(2 * M_PI * 440 * i / 44100.0) + 0.1 * sin(2 * M_PI * 5000 * i / 44100.0);
    }

    HugSpectrumAnalyzerAppend(whole, samples, total);

    for (size_t offset = 0; offset < total; ) {
        size_t chunk = MIN((size_t)1013, total - offset);
        HugSpectrumAnalyzerAppend(chunked, samples + offset, chunk);
        offset += chunk;
    }

    double centers[31];
    float wholeLevels[31], chunkedLevels[31];
    sGetThirdOctaveCenters(centers);

    HugSpectrumAnalyzerGetBandLevels(whole,   centers, 31, wholeLevels);
    HugSpectrumAnalyzerGetBandLevels(chunked, centers, 31, chunkedLevels);

    for (NSInteger i = 0; i < 31; i++) {
        TEST_CHECK(fabsf(wholeLevels[i] - chunkedLevels[i]) < 0.01, @"band %ld: %g vs %g", (long)i, wholeLevels[i], chunkedLevels[i]);
    }

    free(samples);
    HugSpectrumAnalyzerFree(whole);
    HugSpectrumAnalyzerFree(chunked);
}


TEST_CASE(testSilenceAndReset)
{
    HugSpectrumAnalyzer *analyzer = HugSpectrumAnalyzerCreate(48000);

    double centers[10];
    float levels[10];
    sGetOctaveCenters(centers);

    HugSpectrumAnalyzerGetBandLevels(analyzer, centers, 10, levels);
    for (NSInteger i = 0; i < 10; i++) {
        TEST_CHECK(levels[i] == HugSpectrumAnalyzerSilenceLevel, @"band %ld read %g dB on silence", (long)i, levels[i]);
    }

    sAppendSine(analyzer, 1024, 1.0, HugSpectrumAnalyzerGetFrameCount(analyzer));
    HugSpectrumAnalyzerReset(analyzer);
    HugSpectrumAnalyzerGetBandLevels(analyzer, centers, 10, levels);
    TEST_CHECK(levels[5] == HugSpectrumAnalyzerSilenceLevel, @"1 kHz band read %g dB after reset", levels[5]);

    TEST_CHECK(HugSpectrumAnalyzerCreate(0) == NULL);

    HugSpectrumAnalyzerFree(analyzer);
}


int main(int argc, const char *argv[])
{
    TEST_RUN(testFullScaleSineReadsZeroDecibels);
    TEST_RUN(testHalfAmplitudeReadsMinusSixDecibels);
    TEST_RUN(testEachThirdOctaveBandFindsItsSine);
    TEST_RUN(testSineOnBandEdgeIsNotCountedTwice);
    TEST_RUN(testWhiteNoiseRisesThreeDecibelsPerOctave);
    TEST_RUN(testChunkedAppendMatchesSingleAppend);
    TEST_RUN(testSilenceAndReset);
    TEST_FINISH();
}
