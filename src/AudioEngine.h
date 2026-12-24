#import <UIKit/UIKit.h>
#import "Library.h"

typedef NS_ENUM(NSInteger, JPRepeat) { JPRepeatOff = 0, JPRepeatAll = 1, JPRepeatOne = 2 };

/// Owns playback, the queue, shuffle/repeat, Now Playing and the remote commands. Everything here is native so it keeps working with the screen locked.
@interface AudioEngine : NSObject
@property (nonatomic, readonly) NSArray<JPTrack *> *tracks;
@property (nonatomic, readonly) NSInteger currentIndex;      // index into tracks, -1 if none
@property (nonatomic, readonly) BOOL playing;
@property (nonatomic, readonly, copy) NSString *playlist;     // nil = the whole library; otherwise only that folder is queued
@property (nonatomic, readonly) BOOL shuffle;
@property (nonatomic, readonly) JPRepeat repeat;
@property (nonatomic, readonly) UIImage *artwork;            // of the current track, loaded in the background (nil until ready or if none)
@property (nonatomic, readonly) NSTimeInterval currentTime;
@property (nonatomic, readonly) NSTimeInterval duration;
/// Metering 0...1 (average, peak) of what is playing right now.
@property (nonatomic, readonly) float level;
/// Called on the main thread when the track, play state, shuffle, repeat or artwork changes.
@property (nonatomic, copy) void (^onChange)(void);

- (void)setLibrary:(NSArray<JPTrack *> *)tracks;
- (void)setPlaylist:(NSString *)name;                          // nil or @"" = everything
- (void)playIndex:(NSInteger)index;
- (void)toggle;
- (void)play;
- (void)pause;
- (void)next;
- (void)previous;
- (void)seekToFraction:(double)f;
- (void)toggleShuffle;
- (void)cycleRepeat;
- (void)refreshMeters;
@end
