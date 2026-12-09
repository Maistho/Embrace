// (c) 2016-2024 Ricci Adams
// MIT License (or) 1-clause BSD License

#import "WorkerService.h"

#import "HugAudioFile.h"
#import "HugUtils.h"
#import "TrackKeys.h"
#import "LoudnessMeasurer.h"
#import "MetadataParser.h"

#import <iTunesLibrary/iTunesLibrary.h>
#import <os/lock.h>

static dispatch_queue_t sMetadataQueue           = nil;
static dispatch_queue_t sLibraryQueue            = nil;
static dispatch_queue_t sLoudnessImmediateQueue  = nil;
static dispatch_queue_t sLoudnessBackgroundQueue = nil;

// Accessed from the XPC connection queue and the worker queues,
// so only access these via the sIs/sMark functions below.
static NSMutableSet *sCancelledUUIDs = nil;
static NSMutableSet *sLoudnessUUIDs  = nil;
static os_unfair_lock sUUIDsLock = OS_UNFAIR_LOCK_INIT;


static void sMarkCancelled(NSUUID *UUID)
{
    if (!UUID) return;

    os_unfair_lock_lock(&sUUIDsLock);
    [sCancelledUUIDs addObject:UUID];
    os_unfair_lock_unlock(&sUUIDsLock);
}


static BOOL sIsCancelled(NSUUID *UUID)
{
    os_unfair_lock_lock(&sUUIDsLock);
    BOOL result = UUID && [sCancelledUUIDs containsObject:UUID];
    os_unfair_lock_unlock(&sUUIDsLock);

    return result;
}


// Returns YES if loudness should be read for UUID, and records that it has started
static BOOL sBeginLoudness(NSUUID *UUID)
{
    if (!UUID) return NO;

    os_unfair_lock_lock(&sUUIDsLock);

    BOOL result = ![sCancelledUUIDs containsObject:UUID] && ![sLoudnessUUIDs containsObject:UUID];
    if (result) [sLoudnessUUIDs addObject:UUID];

    os_unfair_lock_unlock(&sUUIDsLock);

    return result;
}


@interface Worker : NSObject <WorkerProtocol>

@end


@implementation Worker {
    ITLibrary *_library;
}

+ (void) initialize
{
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        sMetadataQueue           = dispatch_queue_create("metadata",            DISPATCH_QUEUE_SERIAL);
        sLibraryQueue            = dispatch_queue_create("library",             DISPATCH_QUEUE_SERIAL);
        sLoudnessImmediateQueue  = dispatch_queue_create("loudness-immediate",  DISPATCH_QUEUE_SERIAL);
        sLoudnessBackgroundQueue = dispatch_queue_create("loudness-background", DISPATCH_QUEUE_SERIAL);

        sCancelledUUIDs = [NSMutableSet set];
        sLoudnessUUIDs  = [NSMutableSet set];
    });
}


static NSDictionary *sReadMetadata(NSURL *internalURL, NSString *originalFilename)
{
    NSString *fallbackTitle = [originalFilename stringByDeletingPathExtension];

    MetadataParser *parser = [[MetadataParser alloc] initWithURL:internalURL fallbackTitle:fallbackTitle];
    
    return [parser metadata];
}


static NSDictionary *sReadLoudness(NSURL *internalURL)
{
    NSMutableDictionary *result = [NSMutableDictionary dictionary];

    HugAudioFile *audioFile = [[HugAudioFile alloc] initWithFileURL:internalURL];
  
    if ([audioFile open]) {
        NSInteger fileLengthFrames = [audioFile fileLengthFrames];
        AudioStreamBasicDescription format = [audioFile format];

        NSInteger framesRemaining = fileLengthFrames;

        LoudnessMeasurer *measurer = LoudnessMeasurerCreate(format.mChannelsPerFrame, format.mSampleRate, framesRemaining);

        AudioBufferList *fillBufferList = HugAudioBufferListCreate(format.mChannelsPerFrame, 4096 * 16, YES);

        BOOL ok = YES;
        while (ok) {
            UInt32 frameCount = (UInt32)framesRemaining;
            ok = [audioFile readFrames:&frameCount intoBufferList:fillBufferList];

            if (frameCount) {
                LoudnessMeasurerScanAudioBuffer(measurer, fillBufferList, frameCount);
            } else {
                break;
            }
            
            framesRemaining -= frameCount;

            if (framesRemaining == 0) {
                break;
            }
        }
       
        NSTimeInterval decodedDuration = fileLengthFrames / format.mSampleRate;
        
        [result setObject:@(decodedDuration)                       forKey:TrackKeyDecodedDuration];
        [result setObject:LoudnessMeasurerGetOverview(measurer)    forKey:TrackKeyOverviewData];
        [result setObject:@(100)                                   forKey:TrackKeyOverviewRate];
        [result setObject:@(LoudnessMeasurerGetLoudness(measurer)) forKey:TrackKeyTrackLoudness];
        [result setObject:@(LoudnessMeasurerGetPeak(measurer))     forKey:TrackKeyTrackPeak];

        HugAudioBufferListFree(fillBufferList, YES);
        LoudnessMeasurerFree(measurer);

    } else {
        if ([audioFile error]) {
            NSData *errorData = [NSKeyedArchiver archivedDataWithRootObject:[audioFile error] requiringSecureCoding:NO error:nil];
            [result setObject:errorData forKey:TrackKeyError];
        }
    }

    return result;
}


- (void) cancelUUID:(NSUUID *)UUID
{
    sMarkCancelled(UUID);
}


- (void) performTrackCommand: (WorkerTrackCommand) command
                        UUID: (NSUUID *) UUID
                bookmarkData: (NSData *) bookmarkData
            originalFilename: (NSString *) originalFilename
                       reply: (void (^)(NSDictionary *))reply
{
    NSError *error = nil;
    NSURL *internalURL = [NSURL URLByResolvingBookmarkData: bookmarkData
                                                   options: NSURLBookmarkResolutionWithoutUI
                                             relativeToURL: nil
                                       bookmarkDataIsStale: NULL
                                                     error: &error];

    if (error) NSLog(@"%@", error);

    if (command == WorkerTrackCommandReadMetadata) {
        // XPC messages from the app's main thread arrive at user-initiated QoS,
        // and the block would inherit that. AVAsset's synchronous getters wait on
        // AVFoundation threads at default QoS, which is a priority inversion.
        // Run metadata parsing at default QoS instead.
        dispatch_block_t block = dispatch_block_create_with_qos_class(DISPATCH_BLOCK_ENFORCE_QOS_CLASS, QOS_CLASS_DEFAULT, 0, ^{ @autoreleasepool {
            if (!sIsCancelled(UUID)) {
                reply(sReadMetadata(internalURL, originalFilename));
            }
        } });

        dispatch_async(sMetadataQueue, block);

    } else if (command == WorkerTrackCommandReadLoudness || command == WorkerTrackCommandReadLoudnessImmediate) {
        BOOL             isImmediate = (command == WorkerTrackCommandReadLoudnessImmediate);
        dispatch_queue_t queue       = isImmediate ? sLoudnessImmediateQueue : sLoudnessBackgroundQueue;

        dispatch_async(queue, ^{ @autoreleasepool {
            if (sBeginLoudness(UUID)) {
                NSDictionary *dictionary = sReadLoudness(internalURL);

                dispatch_async(dispatch_get_main_queue(), ^{
                    reply(dictionary);
                });
            }
        } });
    }
}


- (void) performLibraryParseWithReply:(void (^)(NSDictionary *))reply
{
    dispatch_async(sLibraryQueue, ^{
        if (!self->_library) {
            NSError *error = nil;
            self->_library = [ITLibrary libraryWithAPIVersion:@"1.0" error:&error];
            NSLog(@"%@", error);
        } else {
            [self->_library reloadData];
        }
        
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        
        for (ITLibMediaItem *mediaItem in [self->_library allMediaItems]) {
            NSUInteger startTime = [mediaItem startTime];
            NSUInteger stopTime  = [mediaItem stopTime];

            if (startTime || stopTime) {
                NSMutableDictionary *trackData = [NSMutableDictionary dictionaryWithCapacity:2];
                
                if (startTime) [trackData setObject:@(startTime / 1000.0) forKey:TrackKeyStartTime];
                if (stopTime)  [trackData setObject:@(stopTime  / 1000.0) forKey:TrackKeyStopTime];
                
                NSString *location = [[mediaItem location] path];
                if (location) [result setObject:trackData forKey:location];
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            reply(result);
        });
    });
}

@end


#pragma mark - WorkerDelegate

@interface WorkerDelegate : NSObject <NSXPCListenerDelegate>
@end


@implementation WorkerDelegate

- (BOOL) listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection
{
    NSXPCInterface *exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(WorkerProtocol)];
    [connection setExportedInterface:exportedInterface];
    
    Worker *exportedObject = [[Worker alloc] init];
    [connection setExportedObject:exportedObject];
    
    [connection resume];
    
    return YES;
}

@end


static WorkerDelegate *sWorkerDelegate = nil;

int main(int argc, const char *argv[])
{
    sWorkerDelegate = [[WorkerDelegate alloc] init];
    
    NSXPCListener *listener = [NSXPCListener serviceListener];
    [listener setDelegate:sWorkerDelegate];
    
    [listener resume];

    return 0;
}
