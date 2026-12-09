// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import <AudioToolbox/AudioToolbox.h>
#import "HugParametricEQ.h"

// The effect type name of the parametric EQ, as EffectType reports it
extern NSString * const ParametricEQUnitEffectName;

typedef NS_ENUM(NSInteger, ParametricEQBandMode) {
    ParametricEQBandModeUnused = 0,  // Slot is free, not shown
    ParametricEQBandModeOn     = 1,
    ParametricEQBandModeOff    = 2   // Shown, but not applied
};

typedef struct {
    ParametricEQBandMode mode;
    HugEQBandType type;
    float frequency;
    float gain;
    float q;
} ParametricEQBand;

extern ParametricEQBand ParametricEQBandMake(HugEQBandType type, float frequency, float gain, float q);

// The band as the filters see it: enabled only when on, values clamped
extern HugEQBand ParametricEQBandGetFilterBand(ParametricEQBand band);


// Embrace's own parametric equalizer, an in-process AUAudioUnit around
// HugParametricEQ. Its state lives in the parameter tree, so presets,
// saved effects and Effect's state syncing work as for Apple's units.
//
@interface ParametricEQUnit : AUAudioUnit

// Registers the component so EffectType lists it. Safe to call repeatedly.
+ (void) registerComponent;
+ (AudioComponentDescription) componentDescription;

@property (nonatomic, readonly) NSInteger maximumNumberOfBands;

- (ParametricEQBand) bandAtIndex:(NSInteger)index;
- (void) setBand:(ParametricEQBand)band atIndex:(NSInteger)index;

// Plays only the given band's region (see HugParametricEQSetSoloBand).
// -1 for none. Not saved.
@property (nonatomic) NSInteger soloBandIndex;

// The sample rate of the output, for drawing the response
@property (nonatomic, readonly) double sampleRate;

// All bands, for undo and presets
@property (nonatomic, copy) NSArray<NSDictionary *> *bandDictionaries;

@end
