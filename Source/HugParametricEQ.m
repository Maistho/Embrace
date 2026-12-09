// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import "HugParametricEQ.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>


const float HugEQMinFrequency = 20;
const float HugEQMaxFrequency = 20000;
const float HugEQMaxGain      = 18;
const float HugEQCutQ         = 0.70710678f;

// Parameters are smoothed and filters recomputed every this many frames
static const int sSubBlockSize = 32;

// Time constant for parameter smoothing and crossfades
static const double sSmoothingTime = 0.02;


typedef struct {
    double b0, b1, b2, a1, a2;
} Coefficients;

typedef struct {
    double z1, z2;
} FilterState;

typedef struct {
    HugEQBand target;

    // Current, smoothed values
    HugEQBandType type;
    double logFrequency;
    double gain;
    double logQ;
    double mix;     // 0 = band has no effect, 1 = fully applied

    // Values the coefficients were computed from
    double computedLogFrequency;
    double computedGain;
    double computedLogQ;
    HugEQBandType computedType;
    bool hasCoefficients;

    Coefficients coefficients;
    FilterState  state[2];
} Band;

struct HugParametricEQ {
    double sampleRate;
    double smoothing;   // Per sub-block

    Band bands[HugParametricEQMaxBands];

    int    soloTarget;
    int    soloBand;
    double soloMix;
    Coefficients soloCoefficients;
    FilterState  soloState[2];

    bool needsSnap;
};


#pragma mark - Bands

float HugEQBandGetMinQ(HugEQBandType type)
{
    switch (type) {
    case HugEQBandTypeLowShelf:
    case HugEQBandTypeHighShelf: return 0.3f;
    case HugEQBandTypeLowCut:
    case HugEQBandTypeHighCut:   return HugEQCutQ;
    default:                     return 0.2f;
    }
}


float HugEQBandGetMaxQ(HugEQBandType type)
{
    switch (type) {
    case HugEQBandTypeLowShelf:
    case HugEQBandTypeHighShelf: return 1.5f;
    case HugEQBandTypeLowCut:
    case HugEQBandTypeHighCut:   return HugEQCutQ;
    default:                     return 16.0f;
    }
}


float HugEQBandGetDefaultQ(HugEQBandType type)
{
    switch (type) {
    case HugEQBandTypeBell: return 1.0f;
    default:                return HugEQCutQ;
    }
}


static float sClamp(float value, float minValue, float maxValue)
{
    if (!(value >= minValue)) return minValue;  // Also catches NaN
    if (value > maxValue) return maxValue;
    return value;
}


HugEQBand HugEQBandClamp(HugEQBand band)
{
    if (band.type < 0 || band.type >= HugEQBandTypeCount) {
        band.type = HugEQBandTypeBell;
    }

    band.frequency = sClamp(band.frequency, HugEQMinFrequency, HugEQMaxFrequency);
    band.gain      = sClamp(band.gain, -HugEQMaxGain, HugEQMaxGain);
    band.q         = sClamp(band.q, HugEQBandGetMinQ(band.type), HugEQBandGetMaxQ(band.type));

    return band;
}


static Coefficients sMakeCoefficients(HugEQBandType type, double frequency, double gain, double q, double sampleRate)
{
    // Keep well below Nyquist, where the bilinear transform cramps the response
    double maxFrequency = sampleRate * 0.45;
    if (frequency > maxFrequency) frequency = maxFrequency;

    double w0    = 2 * M_PI * frequency / sampleRate;
    double cosw  = cos(w0);
    double alpha = sin(w0) / (2 * q);
    double A     = pow(10, gain / 40);
    double sqrtA = sqrt(A);

    double b0, b1, b2, a0, a1, a2;

    switch (type) {
    case HugEQBandTypeLowShelf:
        b0 =      A * ((A + 1) - (A - 1) * cosw + 2 * sqrtA * alpha);
        b1 =  2 * A * ((A - 1) - (A + 1) * cosw);
        b2 =      A * ((A + 1) - (A - 1) * cosw - 2 * sqrtA * alpha);
        a0 =           (A + 1) + (A - 1) * cosw + 2 * sqrtA * alpha;
        a1 =     -2 * ((A - 1) + (A + 1) * cosw);
        a2 =           (A + 1) + (A - 1) * cosw - 2 * sqrtA * alpha;
        break;

    case HugEQBandTypeHighShelf:
        b0 =      A * ((A + 1) + (A - 1) * cosw + 2 * sqrtA * alpha);
        b1 = -2 * A * ((A - 1) + (A + 1) * cosw);
        b2 =      A * ((A + 1) + (A - 1) * cosw - 2 * sqrtA * alpha);
        a0 =           (A + 1) - (A - 1) * cosw + 2 * sqrtA * alpha;
        a1 =      2 * ((A - 1) - (A + 1) * cosw);
        a2 =           (A + 1) - (A - 1) * cosw - 2 * sqrtA * alpha;
        break;

    case HugEQBandTypeLowCut:
        b0 =  (1 + cosw) / 2;
        b1 = -(1 + cosw);
        b2 =  (1 + cosw) / 2;
        a0 =   1 + alpha;
        a1 =  -2 * cosw;
        a2 =   1 - alpha;
        break;

    case HugEQBandTypeHighCut:
        b0 = (1 - cosw) / 2;
        b1 =  1 - cosw;
        b2 = (1 - cosw) / 2;
        a0 =  1 + alpha;
        a1 = -2 * cosw;
        a2 =  1 - alpha;
        break;

    case HugEQBandTypeBell:
    default:
        b0 =  1 + alpha * A;
        b1 = -2 * cosw;
        b2 =  1 - alpha * A;
        a0 =  1 + alpha / A;
        a1 = -2 * cosw;
        a2 =  1 - alpha / A;
        break;
    }

    Coefficients result = { b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0 };
    return result;
}


// Band-pass with 0 dB peak gain
static Coefficients sMakeBandPassCoefficients(double frequency, double q, double sampleRate)
{
    double maxFrequency = sampleRate * 0.45;
    if (frequency > maxFrequency) frequency = maxFrequency;

    double w0    = 2 * M_PI * frequency / sampleRate;
    double alpha = sin(w0) / (2 * q);
    double a0    = 1 + alpha;

    Coefficients result = { alpha / a0, 0, -alpha / a0, (-2 * cos(w0)) / a0, (1 - alpha) / a0 };
    return result;
}


static double sGetMagnitude(Coefficients c, double frequency, double sampleRate)
{
    double w = 2 * M_PI * frequency / sampleRate;

    double cos1 = cos(w), cos2 = cos(2 * w);
    double sin1 = sin(w), sin2 = sin(2 * w);

    double numReal = c.b0 + c.b1 * cos1 + c.b2 * cos2;
    double numImag = -(c.b1 * sin1 + c.b2 * sin2);
    double denReal = 1 + c.a1 * cos1 + c.a2 * cos2;
    double denImag = -(c.a1 * sin1 + c.a2 * sin2);

    double num = numReal * numReal + numImag * numImag;
    double den = denReal * denReal + denImag * denImag;

    return sqrt(num / den);
}


double HugEQBandGetResponse(HugEQBand band, double sampleRate, double frequency)
{
    if (!band.enabled || !(sampleRate > 0) || !(frequency > 0)) return 0;

    band = HugEQBandClamp(band);

    Coefficients c = sMakeCoefficients(band.type, band.frequency, band.gain, band.q, sampleRate);
    double magnitude = sGetMagnitude(c, frequency, sampleRate);

    return magnitude > 0 ? 20 * log10(magnitude) : -200;
}


#pragma mark - Processing

HugParametricEQ *HugParametricEQCreate(double sampleRate)
{
    if (!(sampleRate > 0)) return NULL;

    HugParametricEQ *eq = calloc(1, sizeof(HugParametricEQ));
    if (!eq) return NULL;

    eq->sampleRate = sampleRate;
    eq->smoothing  = 1 - exp(-sSubBlockSize / (sSmoothingTime * sampleRate));
    eq->soloTarget = -1;
    eq->soloBand   = -1;
    eq->needsSnap  = true;

    for (int i = 0; i < HugParametricEQMaxBands; i++) {
        HugEQBand band = { false, HugEQBandTypeBell, 1000, 0, 1 };
        eq->bands[i].target = band;
    }

    return eq;
}


void HugParametricEQFree(HugParametricEQ *eq)
{
    free(eq);
}


void HugParametricEQSetBands(HugParametricEQ *eq, const HugEQBand *bands, int count)
{
    if (!eq) return;

    for (int i = 0; i < HugParametricEQMaxBands; i++) {
        if (bands && i < count) {
            eq->bands[i].target = HugEQBandClamp(bands[i]);
        } else {
            eq->bands[i].target.enabled = false;
        }
    }
}


void HugParametricEQSetSoloBand(HugParametricEQ *eq, int index)
{
    if (!eq) return;
    eq->soloTarget = (index >= 0 && index < HugParametricEQMaxBands) ? index : -1;
}


static void sSnapBand(Band *band)
{
    band->type         = band->target.type;
    band->logFrequency = log(band->target.frequency);
    band->gain         = band->target.gain;
    band->logQ         = log(band->target.q);
}


void HugParametricEQReset(HugParametricEQ *eq)
{
    if (!eq) return;
    eq->needsSnap = true;
}


static void sClearState(FilterState *state)
{
    memset(state, 0, sizeof(FilterState) * 2);
}


static double sApproach(double current, double target, double amount)
{
    double result = current + (target - current) * amount;
    return fabs(target - result) < 1e-6 ? target : result;
}


// Moves the bands toward their targets by one sub-block and updates coefficients
static void sUpdateBands(HugParametricEQ *eq, double *startMix, double *endMix, double *soloStartMix, double *soloEndMix)
{
    double amount = eq->smoothing;

    if (eq->needsSnap) {
        amount = 1;
    }

    for (int i = 0; i < HugParametricEQMaxBands; i++) {
        Band *band = &eq->bands[i];
        HugEQBand *target = &band->target;

        startMix[i] = band->mix;

        if (eq->needsSnap) {
            sSnapBand(band);
            band->mix = target->enabled ? 1 : 0;
            sClearState(band->state);

        } else {
            // A silent band jumps to its target, so turning it on doesn't sweep
            if (band->mix == 0) {
                if (band->type != target->type) sClearState(band->state);
                sSnapBand(band);
            }

            // A band changing type fades out, switches, then fades in
            double targetMix = (target->enabled && band->type == target->type) ? 1 : 0;
            band->mix = sApproach(band->mix, targetMix, amount);

            band->logFrequency = sApproach(band->logFrequency, log(target->frequency), amount);
            band->gain         = sApproach(band->gain,         target->gain,           amount);
            band->logQ         = sApproach(band->logQ,         log(target->q),         amount);
        }

        endMix[i] = band->mix;

        bool changed = !band->hasCoefficients ||
            band->computedType         != band->type         ||
            band->computedLogFrequency != band->logFrequency ||
            band->computedGain         != band->gain         ||
            band->computedLogQ         != band->logQ;

        if (changed && (band->mix > 0 || startMix[i] > 0)) {
            band->coefficients = sMakeCoefficients(band->type, exp(band->logFrequency), band->gain, exp(band->logQ), eq->sampleRate);

            band->computedType         = band->type;
            band->computedLogFrequency = band->logFrequency;
            band->computedGain         = band->gain;
            band->computedLogQ         = band->logQ;
            band->hasCoefficients      = true;
        }

        // Flush tiny values so silence doesn't leave denormals behind
        for (int c = 0; c < 2; c++) {
            if (fabs(band->state[c].z1) < 1e-25) band->state[c].z1 = 0;
            if (fabs(band->state[c].z2) < 1e-25) band->state[c].z2 = 0;
        }
    }

    // Solo: fade out, switch to the new band, fade in
    *soloStartMix = eq->soloMix;

    if (eq->soloBand != eq->soloTarget && eq->soloMix == 0) {
        eq->soloBand = eq->soloTarget;
        sClearState(eq->soloState);
    }

    double soloTargetMix = (eq->soloBand >= 0 && eq->soloBand == eq->soloTarget) ? 1 : 0;
    eq->soloMix = eq->needsSnap ? soloTargetMix : sApproach(eq->soloMix, soloTargetMix, amount);

    *soloEndMix = eq->soloMix;

    if (eq->soloBand >= 0 && (eq->soloMix > 0 || *soloStartMix > 0)) {
        Band *band = &eq->bands[eq->soloBand];
        double frequency = exp(band->logFrequency);

        switch (band->type) {
        case HugEQBandTypeLowShelf:
        case HugEQBandTypeLowCut:
            eq->soloCoefficients = sMakeCoefficients(HugEQBandTypeHighCut, frequency, 0, HugEQCutQ, eq->sampleRate);
            break;

        case HugEQBandTypeHighShelf:
        case HugEQBandTypeHighCut:
            eq->soloCoefficients = sMakeCoefficients(HugEQBandTypeLowCut, frequency, 0, HugEQCutQ, eq->sampleRate);
            break;

        case HugEQBandTypeBell:
        default:
            eq->soloCoefficients = sMakeBandPassCoefficients(frequency, fmax(exp(band->logQ), 0.7), eq->sampleRate);
            break;
        }
    }

    eq->needsSnap = false;
}


static inline double sProcessSample(const Coefficients *c, FilterState *s, double x)
{
    // Transposed direct form II
    double y = c->b0 * x + s->z1;
    s->z1 = c->b1 * x - c->a1 * y + s->z2;
    s->z2 = c->b2 * x - c->a2 * y;
    return y;
}


void HugParametricEQProcess(HugParametricEQ *eq, float *left, float *right, int frameCount)
{
    if (!eq || !left) return;

    float *channels[2] = { left, right };
    int channelCount = right ? 2 : 1;

    double startMix[HugParametricEQMaxBands];
    double endMix[HugParametricEQMaxBands];

    for (int offset = 0; offset < frameCount; offset += sSubBlockSize) {
        int count = frameCount - offset;
        if (count > sSubBlockSize) count = sSubBlockSize;

        double soloStartMix, soloEndMix;
        sUpdateBands(eq, startMix, endMix, &soloStartMix, &soloEndMix);

        bool soloActive = (eq->soloBand >= 0) && (soloStartMix > 0 || soloEndMix > 0);

        for (int c = 0; c < channelCount; c++) {
            float *samples = channels[c] + offset;

            for (int f = 0; f < count; f++) {
                double t = (f + 1) / (double)count;
                double input = samples[f];
                double x = input;

                for (int b = 0; b < HugParametricEQMaxBands; b++) {
                    double mixStart = startMix[b];
                    double mixEnd   = endMix[b];
                    if (mixStart == 0 && mixEnd == 0) continue;

                    Band *band = &eq->bands[b];
                    double y = sProcessSample(&band->coefficients, &band->state[c], x);

                    if (mixStart == 1 && mixEnd == 1) {
                        x = y;
                    } else {
                        double mix = mixStart + (mixEnd - mixStart) * t;
                        x += mix * (y - x);
                    }
                }

                if (soloActive) {
                    double solo = sProcessSample(&eq->soloCoefficients, &eq->soloState[c], input);
                    double mix = soloStartMix + (soloEndMix - soloStartMix) * t;
                    x += mix * (solo - x);
                }

                samples[f] = (float)x;
            }
        }

        // Silent bands keep no history, so they restart cleanly
        for (int b = 0; b < HugParametricEQMaxBands; b++) {
            if (endMix[b] == 0) sClearState(eq->bands[b].state);
        }

        if (soloEndMix == 0) sClearState(eq->soloState);
    }
}
