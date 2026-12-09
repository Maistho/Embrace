// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import "ParametricEQUnit.h"

#import <AVFoundation/AVFoundation.h>
#include <stdatomic.h>

NSString * const ParametricEQUnitEffectName = @"Parametric EQ";

static NSString * const sStateKey       = @"EmbraceParametricEQ";
static NSString * const sBandsKey       = @"bands";
static NSString * const sModeKey        = @"mode";
static NSString * const sTypeKey        = @"type";
static NSString * const sFrequencyKey   = @"frequency";
static NSString * const sGainKey        = @"gain";
static NSString * const sQKey           = @"q";

// Parameter addresses: each band has a block of sFieldCount
enum {
    sFieldMode      = 0,
    sFieldType      = 1,
    sFieldFrequency = 2,
    sFieldGain      = 3,
    sFieldQ         = 4,
    sFieldCount     = 8
};

static const AUParameterAddress sSoloAddress = 1000;

#define kBandCount HugParametricEQMaxBands
#define kMaxChannels 2


static AUParameterAddress sGetAddress(NSInteger band, NSInteger field)
{
    return (AUParameterAddress)(band * sFieldCount + field);
}


ParametricEQBand ParametricEQBandMake(HugEQBandType type, float frequency, float gain, float q)
{
    ParametricEQBand band = { ParametricEQBandModeOn, type, frequency, gain, q };
    return band;
}


HugEQBand ParametricEQBandGetFilterBand(ParametricEQBand band)
{
    HugEQBand result = { band.mode == ParametricEQBandModeOn, band.type, band.frequency, band.gain, band.q };
    return HugEQBandClamp(result);
}


// Shared between the main thread and the render block
typedef struct {
    _Atomic float values[kBandCount * sFieldCount];
    _Atomic int   solo;
    _Atomic bool  bypass;
    _Atomic bool  needsReset;

    HugParametricEQ *eq;
    float *buffers[kMaxChannels];
    AUAudioFrameCount maxFrames;
} RenderState;


@implementation ParametricEQUnit {
    RenderState *_renderState;

    AUAudioUnitBus      *_inputBus;
    AUAudioUnitBus      *_outputBus;
    AUAudioUnitBusArray *_inputBusArray;
    AUAudioUnitBusArray *_outputBusArray;

    AUParameterTree *_parameterTree;
}


+ (AudioComponentDescription) componentDescription
{
    AudioComponentDescription description = {0};

    description.componentType         = kAudioUnitType_Effect;
    description.componentSubType      = 'Empq';
    description.componentManufacturer = 'Embr';

    return description;
}


+ (void) registerComponent
{
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [AUAudioUnit registerSubclass: self
               asComponentDescription: [self componentDescription]
                                 name: [NSString stringWithFormat:@"Embrace: %@", ParametricEQUnitEffectName]
                              version: 1];
    });
}


#pragma mark - Lifecycle

- (instancetype) initWithComponentDescription:(AudioComponentDescription)componentDescription options:(AudioComponentInstantiationOptions)options error:(NSError **)outError
{
    if ((self = [super initWithComponentDescription:componentDescription options:options error:outError])) {
        _renderState = calloc(1, sizeof(RenderState));
        _renderState->solo = -1;

        AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:2];

        _inputBus  = [[AUAudioUnitBus alloc] initWithFormat:format error:outError];
        _outputBus = [[AUAudioUnitBus alloc] initWithFormat:format error:outError];
        if (!_inputBus || !_outputBus) return nil;

        _inputBusArray  = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self busType:AUAudioUnitBusTypeInput  busses:@[ _inputBus  ]];
        _outputBusArray = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self busType:AUAudioUnitBusTypeOutput busses:@[ _outputBus ]];

        [self setMaximumFramesToRender:4096];

        _parameterTree = [self _makeParameterTree];
        [self _setDefaultBands];
    }

    return self;
}


- (void) dealloc
{
    if (_renderState) {
        HugParametricEQFree(_renderState->eq);
        for (NSInteger i = 0; i < kMaxChannels; i++) free(_renderState->buffers[i]);
        free(_renderState);
    }
}


- (void) _setDefaultBands
{
    // Bass and treble, flat, so the obvious first move is dragging them
    [self setBand:ParametricEQBandMake(HugEQBandTypeLowShelf,   120, 0, HugEQCutQ) atIndex:0];
    [self setBand:ParametricEQBandMake(HugEQBandTypeHighShelf, 8000, 0, HugEQCutQ) atIndex:1];

    ParametricEQBand unused = ParametricEQBandMake(HugEQBandTypeBell, 1000, 0, 1);
    unused.mode = ParametricEQBandModeUnused;

    for (NSInteger i = 2; i < kBandCount; i++) {
        [self setBand:unused atIndex:i];
    }
}


#pragma mark - Parameters

- (AUParameterTree *) _makeParameterTree
{
    AudioUnitParameterOptions flags =
        kAudioUnitParameterFlag_IsReadable |
        kAudioUnitParameterFlag_IsWritable;

    NSArray *modeNames = @[ @"Unused", @"On", @"Off" ];
    NSArray *typeNames = @[ @"Bell", @"Low Shelf", @"High Shelf", @"Low Cut", @"High Cut" ];

    NSMutableArray *groups = [NSMutableArray array];

    for (NSInteger b = 0; b < kBandCount; b++) {
        NSString *prefix = [NSString stringWithFormat:@"band%ld", (long)(b + 1)];
        NSString *namePrefix = [NSString stringWithFormat:@"Band %ld", (long)(b + 1)];

        AUParameter *(^make)(NSString *, NSString *, NSInteger, AUValue, AUValue, AudioUnitParameterUnit, AudioUnitParameterOptions, NSArray *) =
        ^(NSString *identifier, NSString *name, NSInteger field, AUValue minValue, AUValue maxValue, AudioUnitParameterUnit unit, AudioUnitParameterOptions extraFlags, NSArray *valueStrings) {
            return [AUParameterTree createParameterWithIdentifier: [NSString stringWithFormat:@"%@%@", prefix, identifier]
                                                             name: [NSString stringWithFormat:@"%@ %@", namePrefix, name]
                                                          address: sGetAddress(b, field)
                                                              min: minValue
                                                              max: maxValue
                                                             unit: unit
                                                         unitName: nil
                                                            flags: flags | extraFlags
                                                     valueStrings: valueStrings
                                              dependentParameters: nil];
        };

        NSArray *children = @[
            make(@"Mode",      @"Mode",      sFieldMode,      0, 2, kAudioUnitParameterUnit_Indexed, 0, modeNames),
            make(@"Type",      @"Type",      sFieldType,      0, HugEQBandTypeCount - 1, kAudioUnitParameterUnit_Indexed, 0, typeNames),
            make(@"Frequency", @"Frequency", sFieldFrequency, HugEQMinFrequency, HugEQMaxFrequency, kAudioUnitParameterUnit_Hertz, kAudioUnitParameterFlag_DisplayLogarithmic, nil),
            make(@"Gain",      @"Gain",      sFieldGain,      -HugEQMaxGain, HugEQMaxGain, kAudioUnitParameterUnit_Decibels, 0, nil),
            make(@"Q",         @"Q",         sFieldQ,         HugEQBandGetMinQ(HugEQBandTypeBell), HugEQBandGetMaxQ(HugEQBandTypeBell), kAudioUnitParameterUnit_Generic, kAudioUnitParameterFlag_DisplayLogarithmic, nil),
        ];

        [groups addObject:[AUParameterTree createGroupWithIdentifier:prefix name:namePrefix children:children]];
    }

    AUParameter *solo = [AUParameterTree createParameterWithIdentifier: @"solo"
                                                                  name: @"Solo Band"
                                                               address: sSoloAddress
                                                                   min: -1
                                                                   max: kBandCount - 1
                                                                  unit: kAudioUnitParameterUnit_Generic
                                                              unitName: nil
                                                                 flags: flags | kAudioUnitParameterFlag_OmitFromPresets
                                                          valueStrings: nil
                                                   dependentParameters: nil];
    [solo setValue:-1];
    [groups addObject:solo];

    AUParameterTree *tree = [AUParameterTree createTreeWithChildren:groups];

    RenderState *renderState = _renderState;

    [tree setImplementorValueObserver:^(AUParameter *parameter, AUValue value) {
        AUParameterAddress address = [parameter address];

        if (address == sSoloAddress) {
            atomic_store(&renderState->solo, (int)lrintf(value));
        } else if (address < kBandCount * sFieldCount) {
            atomic_store(&renderState->values[address], value);
        }
    }];

    [tree setImplementorValueProvider:^AUValue(AUParameter *parameter) {
        AUParameterAddress address = [parameter address];

        if (address == sSoloAddress) {
            return atomic_load(&renderState->solo);
        } else if (address < kBandCount * sFieldCount) {
            return atomic_load(&renderState->values[address]);
        }

        return 0;
    }];

    return tree;
}


- (AUParameter *) _parameterForBand:(NSInteger)band field:(NSInteger)field
{
    return [_parameterTree parameterWithAddress:sGetAddress(band, field)];
}


- (NSInteger) maximumNumberOfBands
{
    return kBandCount;
}


- (ParametricEQBand) bandAtIndex:(NSInteger)index
{
    ParametricEQBand band = {0};
    if (index < 0 || index >= kBandCount) return band;

    _Atomic float *values = &_renderState->values[sGetAddress(index, 0)];

    band.mode      = (ParametricEQBandMode)lrintf(atomic_load(&values[sFieldMode]));
    band.type      = (HugEQBandType)lrintf(atomic_load(&values[sFieldType]));
    band.frequency = atomic_load(&values[sFieldFrequency]);
    band.gain      = atomic_load(&values[sFieldGain]);
    band.q         = atomic_load(&values[sFieldQ]);

    return band;
}


- (void) setBand:(ParametricEQBand)band atIndex:(NSInteger)index
{
    if (index < 0 || index >= kBandCount) return;

    if (band.mode < ParametricEQBandModeUnused || band.mode > ParametricEQBandModeOff) {
        band.mode = ParametricEQBandModeOn;
    }

    HugEQBand clamped = ParametricEQBandGetFilterBand(band);

    // Set through the parameters, so observers (the editor, hosts) hear about it
    [[self _parameterForBand:index field:sFieldMode]      setValue:band.mode         originator:NULL];
    [[self _parameterForBand:index field:sFieldType]      setValue:clamped.type      originator:NULL];
    [[self _parameterForBand:index field:sFieldFrequency] setValue:clamped.frequency originator:NULL];
    [[self _parameterForBand:index field:sFieldGain]      setValue:clamped.gain      originator:NULL];
    [[self _parameterForBand:index field:sFieldQ]         setValue:clamped.q         originator:NULL];
}


- (NSInteger) soloBandIndex
{
    return atomic_load(&_renderState->solo);
}


- (void) setSoloBandIndex:(NSInteger)soloBandIndex
{
    if (soloBandIndex < 0 || soloBandIndex >= kBandCount) soloBandIndex = -1;
    [[_parameterTree parameterWithAddress:sSoloAddress] setValue:soloBandIndex originator:NULL];
}


- (double) sampleRate
{
    return [[_outputBus format] sampleRate];
}


- (NSArray<NSDictionary *> *) bandDictionaries
{
    NSMutableArray *result = [NSMutableArray array];

    for (NSInteger i = 0; i < kBandCount; i++) {
        ParametricEQBand band = [self bandAtIndex:i];

        [result addObject:@{
            sModeKey:      @(band.mode),
            sTypeKey:      @(band.type),
            sFrequencyKey: @(band.frequency),
            sGainKey:      @(band.gain),
            sQKey:         @(band.q)
        }];
    }

    return result;
}


- (void) setBandDictionaries:(NSArray<NSDictionary *> *)bandDictionaries
{
    if (![bandDictionaries isKindOfClass:[NSArray class]]) return;

    for (NSInteger i = 0; i < kBandCount; i++) {
        NSDictionary *dictionary = i < [bandDictionaries count] ? [bandDictionaries objectAtIndex:i] : nil;

        ParametricEQBand band = ParametricEQBandMake(HugEQBandTypeBell, 1000, 0, 1);
        band.mode = ParametricEQBandModeUnused;

        if ([dictionary isKindOfClass:[NSDictionary class]]) {
            NSNumber *(^number)(NSString *) = ^(NSString *key) {
                id value = [dictionary objectForKey:key];
                return [value isKindOfClass:[NSNumber class]] ? value : nil;
            };

            if (number(sModeKey))      band.mode      = [number(sModeKey) integerValue];
            if (number(sTypeKey))      band.type      = (HugEQBandType)[number(sTypeKey) intValue];
            if (number(sFrequencyKey)) band.frequency = [number(sFrequencyKey) floatValue];
            if (number(sGainKey))      band.gain      = [number(sGainKey) floatValue];
            if (number(sQKey))         band.q         = [number(sQKey) floatValue];
        }

        [self setBand:band atIndex:i];
    }
}


#pragma mark - State

- (NSDictionary *) fullState
{
    NSMutableDictionary *state = [[super fullState] mutableCopy];
    if (!state) state = [NSMutableDictionary dictionary];

    [state setObject:@{ sBandsKey: [self bandDictionaries] } forKey:sStateKey];

    return state;
}


- (void) setFullState:(NSDictionary *)fullState
{
    [super setFullState:fullState];

    NSDictionary *eqState = [fullState objectForKey:sStateKey];

    if ([eqState isKindOfClass:[NSDictionary class]]) {
        [self setBandDictionaries:[eqState objectForKey:sBandsKey]];
    }

    // AUAudioUnit restores every parameter, but soloing is never saved
    [self setSoloBandIndex:-1];
}


#pragma mark - AUAudioUnit

- (AUParameterTree *) parameterTree
{
    return _parameterTree;
}


- (AUAudioUnitBusArray *) inputBusses
{
    return _inputBusArray;
}


- (AUAudioUnitBusArray *) outputBusses
{
    return _outputBusArray;
}


- (NSArray<NSNumber *> *) channelCapabilities
{
    return @[ @1, @1, @2, @2 ];
}


- (BOOL) canProcessInPlace
{
    return YES;
}


- (BOOL) shouldBypassEffect
{
    return atomic_load(&_renderState->bypass);
}


- (void) setShouldBypassEffect:(BOOL)shouldBypassEffect
{
    if ([self shouldBypassEffect] == shouldBypassEffect) return;

    // Filter history from before the bypass would be stale
    atomic_store(&_renderState->needsReset, true);
    atomic_store(&_renderState->bypass, shouldBypassEffect);
}


- (BOOL) allocateRenderResourcesAndReturnError:(NSError **)outError
{
    if (![super allocateRenderResourcesAndReturnError:outError]) {
        return NO;
    }

    AVAudioFormat *format = [_outputBus format];

    if ([format channelCount] > kMaxChannels || [format channelCount] != [[_inputBus format] channelCount]) {
        if (outError) *outError = [NSError errorWithDomain:NSOSStatusErrorDomain code:kAudioUnitErr_FormatNotSupported userInfo:nil];
        [super deallocateRenderResources];
        return NO;
    }

    [self _freeRenderResources];

    AUAudioFrameCount maxFrames = [self maximumFramesToRender];

    _renderState->eq = HugParametricEQCreate([format sampleRate]);
    _renderState->maxFrames = maxFrames;

    for (NSInteger i = 0; i < kMaxChannels; i++) {
        _renderState->buffers[i] = calloc(maxFrames, sizeof(float));
    }

    return _renderState->eq != NULL;
}


- (void) _freeRenderResources
{
    HugParametricEQFree(_renderState->eq);
    _renderState->eq = NULL;

    for (NSInteger i = 0; i < kMaxChannels; i++) {
        free(_renderState->buffers[i]);
        _renderState->buffers[i] = NULL;
    }

    _renderState->maxFrames = 0;
}


- (void) deallocateRenderResources
{
    [self _freeRenderResources];
    [super deallocateRenderResources];
}


- (void) reset
{
    [super reset];
    atomic_store(&_renderState->needsReset, true);
}


- (AUInternalRenderBlock) internalRenderBlock
{
    RenderState *state = _renderState;

    return ^AUAudioUnitStatus(
        AudioUnitRenderActionFlags *actionFlags,
        const AudioTimeStamp *timestamp,
        AUAudioFrameCount frameCount,
        NSInteger outputBusNumber,
        AudioBufferList *outputData,
        const AURenderEvent *realtimeEventListHead,
        AURenderPullInputBlock pullInputBlock
    ) {
        if (!pullInputBlock) return kAudioUnitErr_NoConnection;
        if (!state->eq) return kAudioUnitErr_Uninitialized;
        if (frameCount > state->maxFrames) return kAudioUnitErr_TooManyFramesToProcess;

        UInt32 bufferCount = outputData->mNumberBuffers;
        if (bufferCount > kMaxChannels) return kAudioUnitErr_FormatNotSupported;

        // Hosts may ask us to provide the buffers
        for (UInt32 i = 0; i < bufferCount; i++) {
            if (!outputData->mBuffers[i].mData) {
                outputData->mBuffers[i].mData = state->buffers[i];
            }

            outputData->mBuffers[i].mDataByteSize = frameCount * sizeof(float);
        }

        AudioUnitRenderActionFlags pullFlags = 0;
        AUAudioUnitStatus err = pullInputBlock(&pullFlags, timestamp, frameCount, 0, outputData);
        if (err != noErr) return err;

        if (atomic_load(&state->bypass)) return noErr;

        HugEQBand bands[kBandCount];

        for (int b = 0; b < kBandCount; b++) {
            _Atomic float *values = &state->values[b * sFieldCount];

            ParametricEQBand band = {
                (ParametricEQBandMode)lrintf(atomic_load(&values[sFieldMode])),
                (HugEQBandType)lrintf(atomic_load(&values[sFieldType])),
                atomic_load(&values[sFieldFrequency]),
                atomic_load(&values[sFieldGain]),
                atomic_load(&values[sFieldQ])
            };

            bands[b] = ParametricEQBandGetFilterBand(band);
        }

        HugParametricEQSetBands(state->eq, bands, kBandCount);
        HugParametricEQSetSoloBand(state->eq, atomic_load(&state->solo));

        if (atomic_exchange(&state->needsReset, false)) {
            HugParametricEQReset(state->eq);
        }

        float *left  = bufferCount > 0 ? outputData->mBuffers[0].mData : NULL;
        float *right = bufferCount > 1 ? outputData->mBuffers[1].mData : NULL;

        HugParametricEQProcess(state->eq, left, right, frameCount);

        return noErr;
    };
}


@end
