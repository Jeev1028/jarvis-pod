#import <UIKit/UIKit.h>

@interface JPTrack : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, assign) double duration;
/// Folder the file sits in, relative to the music folder ("Rock / Live" for Rock/Live/x.mp3); "" for loose files. Each folder is a playlist.
@property (nonatomic, copy) NSString *playlist;
@end

@interface Library : NSObject
/// Where uploads and the default music folder live: /var/mobile/Documents/Music if the app may write there, else Documents/Music in its own container.
+ (NSString *)musicDirectory;
/// Folders that are scanned (the music directory, the app's Documents, /var/mobile/Documents/Music). Slow: call off the main thread.
+ (NSArray<JPTrack *> *)scan;
/// Instant version: file names and cached tags only, so the list can show at once.
+ (NSArray<JPTrack *> *)scanQuick;
/// Embedded cover art for a track (nil if none). Slow-ish: call off the main thread.
+ (UIImage *)artworkForTrack:(JPTrack *)track;
+ (NSSet<NSString *> *)audioExtensions;
@end
