// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import "HugSpectrumAnalyzer.h"

#import <Accelerate/Accelerate.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>


const float HugSpectrumAnalyzerSilenceLevel = -120.0f;

struct HugSpectrumAnalyzer {
    double sampleRate;

    size_t frameCount;      // FFT size, a power of two
    vDSP_Length log2FrameCount;
    FFTSetup fftSetup;

    float *history;         // Circular, frameCount samples
    size_t historyIndex;    // Index of the oldest sample

    float *window;
    float  windowPowerSum;  // sum(window[i]^2)

    float *scratch;
    DSPSplitComplex split;
    float *power;           // frameCount / 2 bins
};


static size_t sGetFrameCount(double sampleRate)
{
    // About 0.3 seconds of audio. At 48 kHz this is 16384 samples, a bin
    // width of 2.9 Hz, which still resolves the 20 Hz third-octave band.
    double target = sampleRate * 0.3;

    size_t result = 1024;
    while (result < target && result < (1 << 20)) {
        result <<= 1;
    }

    return result;
}


HugSpectrumAnalyzer *HugSpectrumAnalyzerCreate(double sampleRate)
{
    if (!(sampleRate > 0)) return NULL;

    HugSpectrumAnalyzer *analyzer = calloc(1, sizeof(HugSpectrumAnalyzer));
    if (!analyzer) return NULL;

    size_t frameCount = sGetFrameCount(sampleRate);
    size_t halfCount  = frameCount / 2;

    analyzer->sampleRate     = sampleRate;
    analyzer->frameCount     = frameCount;
    analyzer->log2FrameCount = (vDSP_Length)log2((double)frameCount);
    analyzer->fftSetup       = vDSP_create_fftsetup(analyzer->log2FrameCount, kFFTRadix2);

    analyzer->history     = calloc(frameCount, sizeof(float));
    analyzer->window      = calloc(frameCount, sizeof(float));
    analyzer->scratch     = calloc(frameCount, sizeof(float));
    analyzer->split.realp = calloc(halfCount,  sizeof(float));
    analyzer->split.imagp = calloc(halfCount,  sizeof(float));
    analyzer->power       = calloc(halfCount,  sizeof(float));

    if (!analyzer->fftSetup || !analyzer->history || !analyzer->window || !analyzer->scratch ||
        !analyzer->split.realp || !analyzer->split.imagp || !analyzer->power
    ) {
        HugSpectrumAnalyzerFree(analyzer);
        return NULL;
    }

    vDSP_hann_window(analyzer->window, frameCount, vDSP_HANN_DENORM);
    vDSP_svesq(analyzer->window, 1, &analyzer->windowPowerSum, frameCount);

    return analyzer;
}


void HugSpectrumAnalyzerFree(HugSpectrumAnalyzer *analyzer)
{
    if (!analyzer) return;

    if (analyzer->fftSetup) vDSP_destroy_fftsetup(analyzer->fftSetup);

    free(analyzer->history);
    free(analyzer->window);
    free(analyzer->scratch);
    free(analyzer->split.realp);
    free(analyzer->split.imagp);
    free(analyzer->power);
    free(analyzer);
}


double HugSpectrumAnalyzerGetSampleRate(HugSpectrumAnalyzer *analyzer)
{
    return analyzer ? analyzer->sampleRate : 0;
}


size_t HugSpectrumAnalyzerGetFrameCount(HugSpectrumAnalyzer *analyzer)
{
    return analyzer ? analyzer->frameCount : 0;
}


void HugSpectrumAnalyzerReset(HugSpectrumAnalyzer *analyzer)
{
    if (!analyzer) return;

    memset(analyzer->history, 0, analyzer->frameCount * sizeof(float));
    analyzer->historyIndex = 0;
}


void HugSpectrumAnalyzerAppend(HugSpectrumAnalyzer *analyzer, const float *samples, size_t count)
{
    if (!analyzer || !samples || !count) return;

    size_t frameCount = analyzer->frameCount;

    // Only the newest frameCount samples matter
    if (count > frameCount) {
        samples += (count - frameCount);
        count = frameCount;
    }

    while (count > 0) {
        size_t toEnd  = frameCount - analyzer->historyIndex;
        size_t toCopy = count < toEnd ? count : toEnd;

        memcpy(analyzer->history + analyzer->historyIndex, samples, toCopy * sizeof(float));

        analyzer->historyIndex = (analyzer->historyIndex + toCopy) % frameCount;
        samples += toCopy;
        count   -= toCopy;
    }
}


static void sComputePower(HugSpectrumAnalyzer *analyzer)
{
    size_t frameCount = analyzer->frameCount;
    size_t halfCount  = frameCount / 2;
    size_t oldest     = analyzer->historyIndex;

    // Unroll the circular history, oldest first, and apply the window
    vDSP_vmul(analyzer->history + oldest, 1, analyzer->window, 1, analyzer->scratch, 1, frameCount - oldest);

    if (oldest > 0) {
        vDSP_vmul(analyzer->history, 1, analyzer->window + (frameCount - oldest), 1, analyzer->scratch + (frameCount - oldest), 1, oldest);
    }

    vDSP_ctoz((const DSPComplex *)analyzer->scratch, 2, &analyzer->split, 1, halfCount);
    vDSP_fft_zrip(analyzer->fftSetup, &analyzer->split, 1, analyzer->log2FrameCount, kFFTDirection_Forward);

    // vDSP_fft_zrip packs the Nyquist bin into imagp[0]. Drop it and DC.
    analyzer->split.realp[0] = 0;
    analyzer->split.imagp[0] = 0;

    // |X|^2. vDSP_fft_zrip returns twice the DFT, so scale by 1/4.
    vDSP_zvmags(&analyzer->split, 1, analyzer->power, 1, halfCount);

    // Convert each bin to its share of the signal's mean square (Parseval,
    // one-sided spectrum): 2 * |X|^2 / (N * sum(w^2)).
    float scale = (2.0f / 4.0f) / ((float)frameCount * analyzer->windowPowerSum);
    vDSP_vsmul(analyzer->power, 1, &scale, analyzer->power, 1, halfCount);
}


void HugSpectrumAnalyzerGetBandLevels(
    HugSpectrumAnalyzer *analyzer,
    const double *centerFrequencies,
    size_t bandCount,
    float *outLevels
) {
    if (!analyzer || !centerFrequencies || !outLevels || !bandCount) return;

    sComputePower(analyzer);

    size_t halfCount = analyzer->frameCount / 2;
    double binWidth  = analyzer->sampleRate / analyzer->frameCount;
    double nyquist   = analyzer->sampleRate / 2;

    for (size_t b = 0; b < bandCount; b++) {
        double center = centerFrequencies[b];

        // Edges at the geometric midpoints between neighboring centers.
        // The outermost bands mirror the edge they share with their neighbor.
        // A lone band spans one octave.
        double lower, upper;

        if (bandCount == 1) {
            lower = center / M_SQRT2;
            upper = center * M_SQRT2;

        } else if (b == 0) {
            upper = sqrt(center * centerFrequencies[b + 1]);
            lower = center * center / upper;

        } else if (b == bandCount - 1) {
            lower = sqrt(centerFrequencies[b - 1] * center);
            upper = center * center / lower;

        } else {
            lower = sqrt(centerFrequencies[b - 1] * center);
            upper = sqrt(center * centerFrequencies[b + 1]);
        }

        if (upper > nyquist) upper = nyquist;

        // Sum the power of each bin, weighted by how much of the bin's
        // frequency range [k - 0.5, k + 0.5] * binWidth lies in the band.
        // Narrow low bands then still get a share of the nearest bins.
        double meanSquare = 0;

        if (upper > lower) {
            long firstBin = (long)floor(lower / binWidth + 0.5);
            long lastBin  = (long)floor(upper / binWidth + 0.5);

            if (firstBin < 1) firstBin = 1;
            if (lastBin > (long)halfCount - 1) lastBin = (long)halfCount - 1;

            for (long k = firstBin; k <= lastBin; k++) {
                double binLower = (k - 0.5) * binWidth;
                double binUpper = (k + 0.5) * binWidth;

                double overlap = fmin(binUpper, upper) - fmax(binLower, lower);
                if (overlap <= 0) continue;

                meanSquare += analyzer->power[k] * (overlap / binWidth);
            }
        }

        // A full-scale sine has a mean square of 0.5
        float level = (meanSquare > 0) ? (float)(10.0 * log10(meanSquare / 0.5)) : HugSpectrumAnalyzerSilenceLevel;
        if (level < HugSpectrumAnalyzerSilenceLevel) level = HugSpectrumAnalyzerSilenceLevel;

        outLevels[b] = level;
    }
}
