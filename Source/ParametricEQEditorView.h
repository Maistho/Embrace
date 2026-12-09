// (c) 2026 Gustav Bylund
// MIT License (or) 1-clause BSD License

#import <Cocoa/Cocoa.h>
#import "ParametricEQUnit.h"

@class ParametricEQView;


// The whole parametric EQ editor: starting points, the graph, a status line
// that explains what's under the pointer, and controls for the selected
// point. Independent of Effect and Player, so it can be rendered on its own.
//
@interface ParametricEQEditorView : NSView

@property (nonatomic, strong) ParametricEQUnit *unit;
@property (nonatomic, weak) NSUndoManager *undoManager;

@property (nonatomic, readonly) ParametricEQView *graphView;

// Called with YES while "Hold to Hear Original" is pressed, NO on release
@property (nonatomic, copy) void (^compareHandler)(BOOL comparing);

// Redraws and updates the controls after the unit changed elsewhere
- (void) reloadData;

// Live spectrum, at ParametricEQView's spectrum frequencies. Pass NULL to hide.
// averageInputLevels feeds the "sticks out" hint while finding a sound.
- (void) setSpectrumInputLevels: (const float *) inputLevels
                   outputLevels: (const float *) outputLevels
             averageInputLevels: (const float *) averageInputLevels;

// Stops listening and leaves "find" mode; call when the window closes
- (void) stopListening;

@end
