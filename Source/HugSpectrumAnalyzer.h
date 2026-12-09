// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#pragma once

#include <CoreFoundation/CoreFoundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Measures how much energy a mono signal has in a set of frequency bands.
//
// Samples are appended as they arrive. Analysis uses the most recent
// HugSpectrumAnalyzerGetFrameCount() samples (about 0.3 seconds), windowed
// with a Hann window. Not thread-safe: use one analyzer per thread.

typedef struct HugSpectrumAnalyzer HugSpectrumAnalyzer;

extern HugSpectrumAnalyzer *HugSpectrumAnalyzerCreate(double sampleRate);
extern void HugSpectrumAnalyzerFree(HugSpectrumAnalyzer *analyzer);

extern double HugSpectrumAnalyzerGetSampleRate(HugSpectrumAnalyzer *analyzer);
extern size_t HugSpectrumAnalyzerGetFrameCount(HugSpectrumAnalyzer *analyzer);

// Clears the sample history to silence
extern void HugSpectrumAnalyzerReset(HugSpectrumAnalyzer *analyzer);

extern void HugSpectrumAnalyzerAppend(HugSpectrumAnalyzer *analyzer, const float *samples, size_t count);

// Writes one level per band to outLevels, in dB relative to a full-scale sine
// wave (a full-scale sine centered in a band reads 0 dB). Silence reads
// HugSpectrumAnalyzerSilenceLevel.
//
// Bands are given by their center frequencies, in ascending order. Each band
// extends to the geometric midpoint between its center and its neighbors'.
//
extern void HugSpectrumAnalyzerGetBandLevels(
    HugSpectrumAnalyzer *analyzer,
    const double *centerFrequencies,
    size_t bandCount,
    float *outLevels
);

extern const float HugSpectrumAnalyzerSilenceLevel;

#ifdef __cplusplus
}
#endif
