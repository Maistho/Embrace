// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#pragma once

#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// A parametric equalizer made of up to HugParametricEQMaxBands biquad
// filters in series (RBJ "Audio EQ Cookbook" designs).
//
// Band changes are smoothed over a few tens of milliseconds, so dragging a
// band while music plays doesn't click. Turning a band on or off, or
// changing its type, crossfades.

typedef CF_ENUM(int32_t, HugEQBandType) {
    HugEQBandTypeBell      = 0,  // Boosts or cuts around a frequency
    HugEQBandTypeLowShelf  = 1,  // Boosts or cuts everything below a frequency
    HugEQBandTypeHighShelf = 2,  // Boosts or cuts everything above a frequency
    HugEQBandTypeLowCut    = 3,  // Removes everything below a frequency (12 dB/octave)
    HugEQBandTypeHighCut   = 4,  // Removes everything above a frequency (12 dB/octave)
};

enum {
    HugEQBandTypeCount      = 5,
    HugParametricEQMaxBands = 12
};

typedef struct {
    bool          enabled;
    HugEQBandType type;
    float         frequency;  // Hz
    float         gain;       // dB, ignored by cuts
    float         q;          // Bells: width, shelves: slope, cuts: resonance
} HugEQBand;

extern const float HugEQMinFrequency;   // 20 Hz
extern const float HugEQMaxFrequency;   // 20 kHz
extern const float HugEQMaxGain;        // +/- 18 dB
extern const float HugEQCutQ;           // Butterworth, no resonance bump

// Clamps frequency, gain and Q to the ranges allowed for the band's type
extern HugEQBand HugEQBandClamp(HugEQBand band);

extern float HugEQBandGetMinQ(HugEQBandType type);
extern float HugEQBandGetMaxQ(HugEQBandType type);
extern float HugEQBandGetDefaultQ(HugEQBandType type);

// Magnitude response in dB of one band at a frequency, for a sample rate.
// This is the exact response of the filter HugParametricEQProcess() runs
// once smoothing has settled. Disabled bands return 0.
extern double HugEQBandGetResponse(HugEQBand band, double sampleRate, double frequency);


typedef struct HugParametricEQ HugParametricEQ;

extern HugParametricEQ *HugParametricEQCreate(double sampleRate);
extern void HugParametricEQFree(HugParametricEQ *eq);

// Render thread. The filters move toward these bands over ~20 ms.
// Bands past count are turned off.
extern void HugParametricEQSetBands(HugParametricEQ *eq, const HugEQBand *bands, int count);

// Render thread. Replaces the output with only the part of the input the
// band acts on, to help find a frequency by ear. Pass -1 to stop.
extern void HugParametricEQSetSoloBand(HugParametricEQ *eq, int index);

// Jumps to the current bands without smoothing and clears filter history
extern void HugParametricEQReset(HugParametricEQ *eq);

// Processes in place. right may be NULL for mono.
extern void HugParametricEQProcess(HugParametricEQ *eq, float *left, float *right, int frameCount);

#ifdef __cplusplus
}
#endif
