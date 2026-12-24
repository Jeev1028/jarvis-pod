#import "Library.h"
#import <AVFoundation/AVFoundation.h>

@implementation JPTrack
@end

@implementation Library

+ (NSSet<NSString *> *)audioExtensions {
    // AVAudioPlayer on iOS 10 cannot play FLAC (added in iOS 11), so it is not listed.
    return [NSSet setWithObjects:@"mp3", @"m4a", @"aac", @"wav", @"aif", @"aiff", @"caf", nil];
}

+ (NSString *)documentsDirectory {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

+ (BOOL)isWritableDirectory:(NSString *)dir {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:dir isDirectory:&isDir]) {
        if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    } else if (!isDir) {
        return NO;
    }
    return [fm isWritableFileAtPath:dir];
}

+ (NSString *)musicDirectory {
    NSString *shared = @"/var/mobile/Documents/Music";
    if ([self isWritableDirectory:shared]) return shared;
    NSString *own = [[self documentsDirectory] stringByAppendingPathComponent:@"Music"];
    [self isWritableDirectory:own];
    return own;
}

+ (void)collect:(NSString *)root maxDepth:(NSInteger)maxDepth into:(NSMutableArray<NSString *> *)out seen:(NSMutableSet<NSString *> *)seen {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:root isDirectory:&isDir] || !isDir) return;
    NSSet *exts = [self audioExtensions];
    NSDirectoryEnumerator *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:root]
                         includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                                            options:NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants
                                       errorHandler:^BOOL(NSURL *u, NSError *e) { return YES; }];
    for (NSURL *u in en) {
        if (en.level > maxDepth) { [en skipDescendants]; continue; }
        NSNumber *reg = nil;
        [u getResourceValue:&reg forKey:NSURLIsRegularFileKey error:nil];
        if (!reg.boolValue) continue;
        if (![exts containsObject:u.pathExtension.lowercaseString]) continue;
        NSString *p = u.path.stringByStandardizingPath;
        if ([seen containsObject:p]) continue;
        [seen addObject:p];
        [out addObject:p];
    }
}

+ (NSString *)playlistForPath:(NSString *)p {
    for (NSString *root in @[[self musicDirectory], @"/var/mobile/Documents/Music"]) {
        NSString *pre = [root stringByAppendingString:@"/"];
        if ([p hasPrefix:pre]) {
            NSString *dir = [[p substringFromIndex:pre.length] stringByDeletingLastPathComponent];
            return [[dir pathComponents] componentsJoinedByString:@" / "];
        }
    }
    return @"";
}

+ (NSString *)cachePath {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"jp-meta.plist"];
}

+ (NSMutableArray<NSString *> *)allPaths {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    [self collect:[self musicDirectory] maxDepth:4 into:paths seen:seen];
    [self collect:@"/var/mobile/Documents/Music" maxDepth:4 into:paths seen:seen];
    // With the no-container entitlement "Documents" is /var/mobile/Documents (huge): only look two levels down there.
    [self collect:[self documentsDirectory] maxDepth:2 into:paths seen:seen];
    return paths;
}

+ (NSString *)stampForPath:(NSString *)p {
    NSDictionary *at = [[NSFileManager defaultManager] attributesOfItemAtPath:p error:nil];
    return [NSString stringWithFormat:@"%llu-%.0f", [at fileSize], [[at fileModificationDate] timeIntervalSince1970]];
}

+ (void)sort:(NSMutableArray<JPTrack *> *)tracks {
    [tracks sortUsingComparator:^NSComparisonResult(JPTrack *a, JPTrack *b) {
        NSComparisonResult r = [a.artist caseInsensitiveCompare:b.artist];
        return r != NSOrderedSame ? r : [a.title caseInsensitiveCompare:b.title];
    }];
}

/// Instant: file names plus whatever tags were remembered from last time. No audio files are opened.
+ (NSArray<JPTrack *> *)scanQuick {
    NSDictionary *cache = [NSDictionary dictionaryWithContentsOfFile:[self cachePath]] ?: @{};
    NSMutableArray<JPTrack *> *tracks = [NSMutableArray array];
    for (NSString *p in [self allPaths]) {
        JPTrack *t = [[JPTrack alloc] init];
        t.path = p;
        NSDictionary *c = cache[p];
        BOOL fresh = c && [c[@"s"] isEqualToString:[self stampForPath:p]];
        t.title = fresh ? c[@"t"] : nil;
        t.artist = fresh ? (c[@"a"] ?: @"") : @"";
        t.album = fresh ? (c[@"b"] ?: @"") : @"";
        t.duration = fresh ? [c[@"d"] doubleValue] : 0;
        if (t.title.length == 0) t.title = p.lastPathComponent.stringByDeletingPathExtension;
        t.playlist = [self playlistForPath:p];
        [tracks addObject:t];
    }
    [self sort:tracks];
    return tracks;
}

/// Full: reads tags for new or changed files only (the rest come from the cache), then saves the cache.
+ (NSArray<JPTrack *> *)scan {
    NSDictionary *cache = [NSDictionary dictionaryWithContentsOfFile:[self cachePath]] ?: @{};
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSMutableArray<JPTrack *> *tracks = [NSMutableArray array];
    for (NSString *p in [self allPaths]) {
        @autoreleasepool {
            JPTrack *t = [[JPTrack alloc] init];
            t.path = p;
            NSString *stamp = [self stampForPath:p];
            NSDictionary *c = cache[p];
            if (c && [c[@"s"] isEqualToString:stamp]) {
                t.title = c[@"t"]; t.artist = c[@"a"]; t.album = c[@"b"]; t.duration = [c[@"d"] doubleValue];
            } else {
                AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p] options:nil];
                for (AVMetadataItem *m in asset.commonMetadata) {
                    NSString *key = m.commonKey;
                    if ([key isEqualToString:AVMetadataCommonKeyTitle] && !t.title) t.title = m.stringValue;
                    else if ([key isEqualToString:AVMetadataCommonKeyArtist] && !t.artist) t.artist = m.stringValue;
                    else if ([key isEqualToString:AVMetadataCommonKeyAlbumName] && !t.album) t.album = m.stringValue;
                }
                double d = CMTimeGetSeconds(asset.duration);
                t.duration = (isnan(d) || isinf(d) || d < 0) ? 0 : d;
            }
            if (t.title.length == 0) t.title = p.lastPathComponent.stringByDeletingPathExtension;
            t.playlist = [self playlistForPath:p];
            if (!t.artist) t.artist = @"";
            if (!t.album) t.album = @"";
            out[p] = @{@"s": stamp, @"t": t.title, @"a": t.artist, @"b": t.album, @"d": @(t.duration)};
            [tracks addObject:t];
        }
    }
    [out writeToFile:[self cachePath] atomically:YES];
    [self sort:tracks];
    return tracks;
}

+ (UIImage *)artworkForTrack:(JPTrack *)track {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:track.path] options:nil];
    for (AVMetadataItem *m in asset.commonMetadata) {
        if (![m.commonKey isEqualToString:AVMetadataCommonKeyArtwork]) continue;
        NSData *data = m.dataValue;
        if (!data && [m.value isKindOfClass:[NSData class]]) data = (NSData *)m.value;
        if (!data && [m.value isKindOfClass:[NSDictionary class]]) data = ((NSDictionary *)m.value)[@"data"];
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        if (img) return img;
    }
    for (NSString *fmt in asset.availableMetadataFormats) {      // MP3 ID3 / iTunes tags that commonMetadata missed
        for (AVMetadataItem *m in [asset metadataForFormat:fmt]) {
            NSString *k = [m.key isKindOfClass:[NSString class]] ? (NSString *)m.key : nil;
            if (![m.commonKey isEqualToString:AVMetadataCommonKeyArtwork] && ![k isEqualToString:@"APIC"] && ![k isEqualToString:@"PIC"] && ![k isEqualToString:@"covr"]) continue;
            NSData *data = m.dataValue;
            if (!data && [m.value isKindOfClass:[NSData class]]) data = (NSData *)m.value;
            if (!data && [m.value isKindOfClass:[NSDictionary class]]) data = ((NSDictionary *)m.value)[@"data"];
            UIImage *img = data ? [UIImage imageWithData:data] : nil;
            if (img) return img;
        }
    }
    return nil;
}

@end
