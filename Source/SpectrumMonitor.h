// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import <Foundation/Foundation.h>

@class Effect;

// Feeds an effect editor the live spectrum of the music going into and out
// of its effect, measured in a set of frequency bands.
//
// While the window is visible, the monitor asks Player to capture around
// the effect and updates at the display's frame rate. With several editor
// windows open, the frontmost one gets the spectrum.
//
@interface SpectrumMonitor : NSObject

- (instancetype) initWithEffect:(Effect *)effect window:(NSWindow *)window view:(NSView *)view;

// Band center frequencies in Hz, ascending. levelOffset is added to every
// level, e.g. to show narrow bands at the level of octave bands.
- (void) setCenterFrequencies:(const double *)frequencies count:(NSInteger)count levelOffset:(float)levelOffset;

// Called on every display frame while active
@property (nonatomic, copy) void (^updateHandler)(SpectrumMonitor *monitor);

@property (nonatomic, readonly) NSInteger count;

// Levels in dB, with release ballistics. -INFINITY where there is no signal.
@property (nonatomic, readonly) const float *inputLevels;
@property (nonatomic, readonly) const float *outputLevels;

// Input levels averaged over the last few seconds, in dB
@property (nonatomic, readonly) const float *averageInputLevels;

// YES if any band has signal
@property (nonatomic, readonly) BOOL hasLevels;

// Stops capturing; call before the window goes away for good
- (void) invalidate;

@end
