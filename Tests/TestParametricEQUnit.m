// Tests ParametricEQUnit the way HugAudioEngine drives it: in-place
// rendering with a pull block, plus state saving and bypass.
//
// SOURCES: Source/ParametricEQUnit.m Source/HugParametricEQ.m
// FRAMEWORKS: AudioToolbox AVFoundation

#import "TestSupport.h"
#import "ParametricEQUnit.h"
#import <AVFoundation/AVFoundation.h>

static const double sSampleRate = 48000;
#define sFrameSize 512


static ParametricEQUnit *sMakeUnit(void)
{
    NSError *error = nil;
    ParametricEQUnit *unit = [[ParametricEQUnit alloc] initWithComponentDescription:[ParametricEQUnit componentDescription] error:&error];
    TEST_CHECK(unit && !error, @"init failed: %@", error);

    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:sSampleRate channels:2];

    [unit setMaximumFramesToRender:sFrameSize];
    TEST_CHECK([[[unit inputBusses]  objectAtIndexedSubscript:0] setFormat:format error:&error], @"%@", error);
    TEST_CHECK([[[unit outputBusses] objectAtIndexedSubscript:0] setFormat:format error:&error], @"%@", error);
    TEST_CHECK([unit allocateRenderResourcesAndReturnError:&error], @"allocate failed: %@", error);

    return unit;
}


// Renders a sine through unit for one second and returns the gain in dB
// over the last half
static double sMeasureGain(ParametricEQUnit *unit, double frequency, BOOL hostProvidesBuffers)
{
    AURenderBlock renderBlock = [unit renderBlock];

    __block double phase = 0;
    double step = 2 * M_PI * frequency / sSampleRate;

    AURenderPullInputBlock pull = ^AUAudioUnitStatus(AudioUnitRenderActionFlags *flags, const AudioTimeStamp *timestamp, AUAudioFrameCount frameCount, NSInteger bus, AudioBufferList *data) {
        float *left  = data->mBuffers[0].mData;
        float *right = data->mBuffers[1].mData;

        for (AUAudioFrameCount i = 0; i < frameCount; i++) {
            left[i] = right[i] = 0.25 * sin(phase);
            phase += step;
        }

        return noErr;
    };

    float left[sFrameSize], right[sFrameSize];

    struct { AudioBufferList list; AudioBuffer second; } buffers;
    double sum = 0;
    NSInteger measured = 0;
    NSInteger blocks = (NSInteger)(sSampleRate / sFrameSize);

    for (NSInteger b = 0; b < blocks; b++) {
        buffers.list.mNumberBuffers = 2;
        buffers.list.mBuffers[0] = (AudioBuffer){ 1, sFrameSize * sizeof(float), hostProvidesBuffers ? left  : NULL };
        buffers.list.mBuffers[1] = (AudioBuffer){ 1, sFrameSize * sizeof(float), hostProvidesBuffers ? right : NULL };

        AudioUnitRenderActionFlags flags = 0;
        AudioTimeStamp timestamp = {0};
        timestamp.mSampleTime = b * sFrameSize;
        timestamp.mFlags = kAudioTimeStampSampleTimeValid;

        AUAudioUnitStatus err = renderBlock(&flags, &timestamp, sFrameSize, 0, &buffers.list, pull);
        if (err) {
            TEST_CHECK(err == noErr, @"render failed: %d", (int)err);
            return NAN;
        }

        if (b >= blocks / 2) {
            const float *output = buffers.list.mBuffers[0].mData;
            for (AUAudioFrameCount i = 0; i < sFrameSize; i++) sum += output[i] * output[i];
            measured += sFrameSize;
        }
    }

    return 20 * log10(sqrt(sum / measured) / (0.25 / M_SQRT2));
}


TEST_CASE(testDefaultIsFlat)
{
    ParametricEQUnit *unit = sMakeUnit();

    ParametricEQBand bass   = [unit bandAtIndex:0];
    ParametricEQBand treble = [unit bandAtIndex:1];

    TEST_CHECK(bass.mode == ParametricEQBandModeOn && bass.type == HugEQBandTypeLowShelf && bass.gain == 0);
    TEST_CHECK(treble.mode == ParametricEQBandModeOn && treble.type == HugEQBandTypeHighShelf && treble.gain == 0);
    TEST_CHECK([unit bandAtIndex:2].mode == ParametricEQBandModeUnused);

    TEST_CHECK(fabs(sMeasureGain(unit, 100, YES)) < 0.05);
    TEST_CHECK(fabs(sMeasureGain(unit, 10000, YES)) < 0.05);
}


TEST_CASE(testRendersBands)
{
    ParametricEQUnit *unit = sMakeUnit();

    ParametricEQBand bass = ParametricEQBandMake(HugEQBandTypeLowShelf, 150, -6, HugEQCutQ);
    ParametricEQBand bell = ParametricEQBandMake(HugEQBandTypeBell, 3000, -9, 6);

    [unit setBand:bass atIndex:0];
    [unit setBand:bell atIndex:5];

    double frequencies[] = { 40, 150, 1000, 3000 };

    for (NSInteger f = 0; f < 4; f++) {
        double expected =
            HugEQBandGetResponse(ParametricEQBandGetFilterBand(bass), sSampleRate, frequencies[f]) +
            HugEQBandGetResponse(ParametricEQBandGetFilterBand(bell), sSampleRate, frequencies[f]);

        double inPlace  = sMeasureGain(unit, frequencies[f], YES);
        double provided = sMeasureGain(unit, frequencies[f], NO);

        TEST_CHECK(fabs(inPlace  - expected) < 0.1, @"%g Hz in place: %.2f dB, expected %.2f", frequencies[f], inPlace,  expected);
        TEST_CHECK(fabs(provided - expected) < 0.1, @"%g Hz unit buffers: %.2f dB, expected %.2f", frequencies[f], provided, expected);
    }

    // Off bands are shown but not applied
    bell.mode = ParametricEQBandModeOff;
    [unit setBand:bell atIndex:5];
    TEST_CHECK(fabs(sMeasureGain(unit, 3000, YES) - HugEQBandGetResponse(ParametricEQBandGetFilterBand(bass), sSampleRate, 3000)) < 0.1);
}


TEST_CASE(testBypassAndSolo)
{
    ParametricEQUnit *unit = sMakeUnit();
    [unit setBand:ParametricEQBandMake(HugEQBandTypeBell, 1000, -12, 2) atIndex:2];

    TEST_CHECK(sMeasureGain(unit, 1000, YES) < -11.9);

    [unit setShouldBypassEffect:YES];
    TEST_CHECK(fabs(sMeasureGain(unit, 1000, YES)) < 0.01);

    [unit setShouldBypassEffect:NO];
    [unit setSoloBandIndex:2];
    TEST_CHECK(fabs(sMeasureGain(unit, 1000, YES)) < 0.2, @"solo at center");
    TEST_CHECK(sMeasureGain(unit, 100, YES) < -15, @"solo far away");

    [unit setSoloBandIndex:-1];
    TEST_CHECK(sMeasureGain(unit, 1000, YES) < -11.9);
}


TEST_CASE(testFullStateRoundTrip)
{
    ParametricEQUnit *source = sMakeUnit();

    [source setBand:ParametricEQBandMake(HugEQBandTypeLowCut, 45, 0, HugEQCutQ) atIndex:0];
    [source setBand:ParametricEQBandMake(HugEQBandTypeBell, 2800, -5.5, 7) atIndex:3];

    ParametricEQBand off = ParametricEQBandMake(HugEQBandTypeHighShelf, 6000, -3, 0.9);
    off.mode = ParametricEQBandModeOff;
    [source setBand:off atIndex:1];

    [source setSoloBandIndex:3];

    // Effect saves fullState as a binary plist
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:[source fullState] format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    TEST_CHECK(data && !error, @"%@", error);

    NSDictionary *state = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:&error];

    ParametricEQUnit *destination = sMakeUnit();
    [destination setFullState:state];

    TEST_CHECK([[destination bandDictionaries] isEqual:[source bandDictionaries]]);
    TEST_CHECK([destination bandAtIndex:1].mode == ParametricEQBandModeOff);
    TEST_CHECK([destination bandAtIndex:3].q == 7);
    TEST_CHECK([destination soloBandIndex] == -1, @"solo should not be saved");

    // Parameter values follow, which Effect relies on to sync presets
    AUParameter *gain = [[destination parameterTree] parameterWithAddress:3 * 8 + 3];
    TEST_CHECK(fabsf([gain value] + 5.5f) < 0.001, @"gain parameter is %g", [gain value]);
}


TEST_CASE(testClampsAndRejectsJunk)
{
    ParametricEQUnit *unit = sMakeUnit();

    [unit setBand:ParametricEQBandMake(HugEQBandTypeBell, 5, 99, 100) atIndex:0];
    ParametricEQBand band = [unit bandAtIndex:0];
    TEST_CHECK(band.frequency == HugEQMinFrequency && band.gain == HugEQMaxGain && band.q == HugEQBandGetMaxQ(HugEQBandTypeBell));

    [unit setBandDictionaries:(id)@"junk"];
    TEST_CHECK([unit bandAtIndex:0].frequency == HugEQMinFrequency);

    [unit setBandDictionaries:@[ @{ @"mode": @"x", @"frequency": @500 } ]];
    TEST_CHECK([unit bandAtIndex:0].frequency == 500);
    TEST_CHECK([unit bandAtIndex:1].mode == ParametricEQBandModeUnused);

    [unit setBand:band atIndex:99];   // Ignored
    [unit setSoloBandIndex:42];
    TEST_CHECK([unit soloBandIndex] == -1);
}


int main(int argc, const char *argv[])
{
    TEST_RUN(testDefaultIsFlat);
    TEST_RUN(testRendersBands);
    TEST_RUN(testBypassAndSolo);
    TEST_RUN(testFullStateRoundTrip);
    TEST_RUN(testClampsAndRejectsJunk);
    TEST_FINISH();
}
