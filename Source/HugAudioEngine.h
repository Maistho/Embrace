// (c) 2018-2024 Ricci Adams
// MIT License (or) 1-clause BSD License

#import <Foundation/Foundation.h>
#import "HugAudioSource.h"

@class TrackScheduler, HugMeterData;

@interface HugAudioEngine : NSObject

- (BOOL) configureWithDeviceID:(AudioDeviceID)deviceID settings:(NSDictionary *)settings;

- (BOOL) playAudioFile: (HugAudioFile *) file
             startTime: (NSTimeInterval) startTime
              stopTime: (NSTimeInterval) stopTime
               padding: (NSTimeInterval) padding;

// Stops playback of the audio file
- (void) stopPlayback;

// Stops playback and reports HugPlaybackStatusPreparing until the next
// -playAudioFile:..., for use while the next file is being opened
- (void) prepareForPlayback;

// Stops the actual audio hardware
- (void) stopHardware;

// Full-scale, linear, 1.0 = 0dBFS
- (void) updatePreGain:(float)preGain;

// Full-scale, linear, 1.0 = 0dBFS
- (void) updateVolume:(float)volume;

// -1.0 = reverse, 0.0 = mono, 1.0 = normal stereo
- (void) updateStereoWidth:(float)stereoWidth;

// -1.0 = left, 0.0 = center, 1.0 = right
- (void) updateStereoBalance:(float)stereoBalance;

- (void) updateEffectAudioUnits:(NSArray<AUAudioUnit *> *)effectAudioUnits;

// Spectrum taps: capture the signal going into and out of one effect unit,
// mixed to mono, for live display. Pass nil to stop capturing.
// The unit must be one of the effect units for anything to be captured.
- (void) setSpectrumAudioUnit:(AUAudioUnit *)audioUnit;
@property (nonatomic, readonly) AUAudioUnit *spectrumAudioUnit;

// Calls block with the samples captured since the last call. Call from the
// main thread.
typedef void (^HugSpectrumSamplesBlock)(BOOL isOutput, const float *samples, NSInteger count, double sampleRate);
- (void) readSpectrumSamplesWithBlock:(HugSpectrumSamplesBlock)block;

// Graph -> Player
@property (nonatomic, copy) void (^updateBlock)(void);

@property (nonatomic, readonly) HugPlaybackStatus playbackStatus;
@property (nonatomic, readonly) NSTimeInterval timeElapsed;
@property (nonatomic, readonly) NSTimeInterval timeRemaining;

@property (nonatomic, readonly) HugMeterData *leftMeterData;
@property (nonatomic, readonly) HugMeterData *rightMeterData;

@property (nonatomic, readonly) float dangerLevel;

@property (nonatomic, readonly) NSTimeInterval lastOverloadTime;

@end


