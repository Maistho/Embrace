// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import <Cocoa/Cocoa.h>
#import "ParametricEQUnit.h"

@class ParametricEQView;


@protocol ParametricEQViewDelegate <NSObject>

// Before the first change of a gesture (drag, scroll, add, remove), so the
// delegate can record an undo step
- (void) parametricEQViewWillEdit:(ParametricEQView *)view;

- (void) parametricEQViewDidEdit:(ParametricEQView *)view;
- (void) parametricEQViewSelectionDidChange:(ParametricEQView *)view;

// The pointer moved, or a drag changed what the status line should say
- (void) parametricEQViewHoverDidChange:(ParametricEQView *)view;

@end


// The graph of a ParametricEQUnit: frequency across, gain up and down.
// Shows the live spectrum, the combined EQ curve, and one draggable point
// per band.
//
//   Drag a point                 frequency and gain
//   Shift-drag                   fine adjustment
//   Option-drag                  listen to just that band while dragging
//   Scroll over a point          width (bells) or slope (shelves)
//   Double-click empty space     add a band there
//   Delete                       remove the selected band
//   Arrow keys                   nudge the selected band
//
@interface ParametricEQView : NSView

@property (nonatomic, strong) ParametricEQUnit *unit;
@property (nonatomic, weak) id<ParametricEQViewDelegate> delegate;

// -1 for none
@property (nonatomic) NSInteger selectedBandIndex;

// Redraws after the unit changed elsewhere
- (void) reloadData;

// Adds an "On" band in the first free slot and selects it. Returns its
// index, or -1 if all slots are in use. Doesn't call -parametricEQViewWillEdit:.
- (NSInteger) addBand:(ParametricEQBand)band;

- (IBAction) removeSelectedBand:(id)sender;

// What the pointer is over, for the status line
@property (nonatomic, readonly) double hoverFrequency;     // NAN if outside the graph
@property (nonatomic, readonly) NSInteger hoverBandIndex;  // -1 if none
@property (nonatomic, readonly, getter=isDragging) BOOL dragging;

// Live spectrum. The view analyzes at these frequencies (1/6 octave).
+ (NSInteger) spectrumBandCount;
+ (double) spectrumFrequencyAtIndex:(NSInteger)index;

// Levels in dB per spectrum band, already offset to octave-band levels.
// Pass NULL to hide.
- (void) setSpectrumInputLevels:(const float *)inputLevels outputLevels:(const float *)outputLevels;

// A frequency to point out above the graph, or NAN for none
@property (nonatomic) double markedFrequency;
@property (nonatomic, copy) NSString *markedFrequencyLabel;

+ (NSColor *) colorForBandAtIndex:(NSInteger)index;

@end


#pragma mark - Text

// "120 Hz", "1.2 kHz"
extern NSString *ParametricEQFormatFrequency(double frequency);

// "−4.5 dB", "0 dB", "+3 dB"
extern NSString *ParametricEQFormatGain(double gain);

// Parses "2k", "2.5 kHz", "800", "800hz". Returns NAN if unreadable.
extern double ParametricEQParseFrequency(NSString *string);

// Parses "-3", "−3 dB", "+2.5". Returns NAN if unreadable.
extern double ParametricEQParseGain(NSString *string);

// "Bell", "Bass Shelf", ...
extern NSString *ParametricEQTypeName(HugEQBandType type);

// One sentence on what the type does
extern NSString *ParametricEQTypeDescription(HugEQBandType type);

// Bandwidth in octaves of a bell with this Q
extern double ParametricEQOctavesForQ(double q);

// The range a frequency falls in ("Bass") and what it sounds like
extern NSString *ParametricEQRegionName(double frequency);
extern NSString *ParametricEQRegionDescription(double frequency);
