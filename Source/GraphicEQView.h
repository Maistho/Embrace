// (c) 2015-2024 Ricci Adams
// MIT License (or) 1-clause BSD License

@class AUAudioUnit;

@interface GraphicEQView : NSView

- (void) flatten;

- (void) reloadData;

@property (nonatomic) AUAudioUnit *audioUnit;
@property (nonatomic, readonly) NSInteger numberOfBands;

// Center frequency of a band, in Hz
- (double) centerFrequencyForBandAtIndex:(NSInteger)index;

// Live spectrum behind the sliders: numberOfBands levels each, in dB.
// 0 dB reaches the top of the track, GraphicEQViewSpectrumRange below it the
// bottom. Input levels draw as bars, output levels as a line.
// Pass NULL for both to hide the spectrum.
- (void) setSpectrumInputLevels:(const float *)inputLevels outputLevels:(const float *)outputLevels;

@end

extern const float GraphicEQViewSpectrumRange;
