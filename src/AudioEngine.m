#import "AudioEngine.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>

@interface AudioEngine () <AVAudioPlayerDelegate>
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *order;   // play order: indices into tracks
@property (nonatomic, assign) NSInteger pos;                        // position inside order
@property (nonatomic, assign) BOOL resumeAfterInterruption;
@property (nonatomic, assign) NSInteger loadToken;
@property (nonatomic, strong) AVAudioPlayer *nextPlayer;               // the following song, already loaded and timed to start the instant this one ends
@property (nonatomic, assign) NSInteger nextPos;
@property (nonatomic, assign) NSInteger nextIndex;
@property (nonatomic, assign) BOOL wantPlaying;                       // the user wants sound: a stopped player then means the song ended
@end

@implementation AudioEngine {
    NSArray<JPTrack *> *_tracks;
    NSInteger _currentIndex;
    UIImage *_artwork;
    float _level;
}

- (instancetype)init {
    if ((self = [super init])) {
        _tracks = @[];
        _currentIndex = -1;
        _order = [NSMutableArray array];
        AVAudioSession *s = [AVAudioSession sharedInstance];
        [s setCategory:AVAudioSessionCategoryPlayback error:nil];
        [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
        [s setActive:YES error:nil];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [nc addObserver:self selector:@selector(routeChange:) name:AVAudioSessionRouteChangeNotification object:nil];
        [self setupRemoteCommands];
        // Safety net: if a song ends and the delegate callback never arrives (screen locked, route change...), move on anyway.
        [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(watchdog) userInfo:nil repeats:YES];
    }
    return self;
}

#pragma mark - state

- (NSArray<JPTrack *> *)tracks { return _tracks; }
- (NSInteger)currentIndex { return _currentIndex; }
- (BOOL)playing { return self.player.playing; }
- (UIImage *)artwork { return _artwork; }
- (float)level { return _level; }
- (NSTimeInterval)currentTime { return self.player ? self.player.currentTime : 0; }
- (NSTimeInterval)duration {
    if (self.player) return self.player.duration;
    return (_currentIndex >= 0 && _currentIndex < (NSInteger)_tracks.count) ? _tracks[_currentIndex].duration : 0;
}

- (void)changed {
    [self updateNowPlaying];
    if (self.onChange) self.onChange();
}

#pragma mark - queue (Fisher-Yates)

- (void)shuffleOrder:(NSMutableArray<NSNumber *> *)o {
    for (NSInteger i = (NSInteger)o.count - 1; i > 0; i--) {
        NSUInteger j = arc4random_uniform((uint32_t)(i + 1));
        [o exchangeObjectAtIndex:i withObjectAtIndex:j];
    }
}

- (NSMutableArray<NSNumber *> *)sequential {
    NSMutableArray *o = [NSMutableArray arrayWithCapacity:_tracks.count];
    for (NSInteger i = 0; i < (NSInteger)_tracks.count; i++) {
        if (_playlist && ![_tracks[i].playlist isEqualToString:_playlist]) continue;
        [o addObject:@(i)];
    }
    return o;
}

/// Rebuilds the order for the current shuffle setting; the playing track stays where it is (first when shuffled).
- (void)rebuildOrder {
    NSMutableArray *o = [self sequential];
    if (self.shuffle) {
        [self shuffleOrder:o];
        if (_currentIndex >= 0) {
            NSUInteger at = [o indexOfObject:@(_currentIndex)];
            if (at != NSNotFound && at != 0) [o exchangeObjectAtIndex:at withObjectAtIndex:0];
        }
        self.pos = 0;
    } else {
        NSUInteger at = _currentIndex >= 0 ? [o indexOfObject:@(_currentIndex)] : NSNotFound;
        self.pos = at == NSNotFound ? 0 : (NSInteger)at;
    }
    self.order = o;
}

/// A whole new shuffled pass (every song plays once before any repeats); the first song is never the one that just played.
- (void)reshuffleAvoiding:(NSInteger)last {
    NSMutableArray *o = [self sequential];
    [self shuffleOrder:o];
    if (o.count > 1 && [o[0] integerValue] == last) [o exchangeObjectAtIndex:0 withObjectAtIndex:1];
    self.order = o;
    self.pos = 0;
}

- (void)setPlaylist:(NSString *)name {
    NSString *n = name.length ? name : nil;
    if ((n == _playlist) || [n isEqualToString:_playlist]) return;
    _playlist = [n copy];
    [self rebuildOrder];
    [self changed];
    [self scheduleNext];
}

- (void)setLibrary:(NSArray<JPTrack *> *)tracks {
    NSString *playingPath = (_currentIndex >= 0 && _currentIndex < (NSInteger)_tracks.count) ? _tracks[_currentIndex].path : nil;
    _tracks = tracks ?: @[];
    NSInteger idx = -1;
    if (playingPath) {
        for (NSInteger i = 0; i < (NSInteger)_tracks.count; i++) {
            if ([_tracks[i].path isEqualToString:playingPath]) { idx = i; break; }
        }
    }
    if (idx < 0 && self.player) {            // the playing file was deleted
        [self.player stop];
        self.player = nil;
        self.wantPlaying = NO;
        _artwork = nil;
    }
    _currentIndex = idx;
    [self rebuildOrder];
    [self changed];
    [self scheduleNext];
}

- (void)watchdog {
    if (self.wantPlaying && self.player && !self.player.playing && !self.resumeAfterInterruption) {
        [self advance:YES];
    }
}

#pragma mark - transport

- (void)playIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_tracks.count) return;
    NSUInteger at = [_order indexOfObject:@(index)];
    if (at == NSNotFound) { [self rebuildOrder]; at = [_order indexOfObject:@(index)]; }
    if (at == NSNotFound) { _playlist = nil; [self rebuildOrder]; at = [_order indexOfObject:@(index)]; }
    if (at != NSNotFound) self.pos = (NSInteger)at;
    [self loadAndPlay:index attempts:0];
}

- (void)loadAndPlay:(NSInteger)index attempts:(NSInteger)attempts {
    if (index < 0 || index >= (NSInteger)_tracks.count) return;
    JPTrack *t = _tracks[index];
    NSError *err = nil;
    AVAudioPlayer *p = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:t.path] error:&err];
    if (!p) {                                 // unreadable file: skip it, but never loop forever
        if (attempts + 1 < (NSInteger)_tracks.count) {
            NSInteger nextPos = self.pos + 1;
            if (nextPos >= (NSInteger)_order.count) nextPos = 0;
            self.pos = nextPos;
            [self loadAndPlay:[_order[nextPos] integerValue] attempts:attempts + 1];
        } else {
            [self.player stop];
            self.player = nil;
            self.wantPlaying = NO;
            [self changed];
        }
        return;
    }
    [self.player stop];
    [self cancelNext];
    p.delegate = self;
    p.meteringEnabled = YES;
    p.numberOfLoops = (self.repeat == JPRepeatOne) ? -1 : 0;
    [p prepareToPlay];
    self.player = p;
    _currentIndex = index;
    _artwork = nil;
    [p play];
    self.wantPlaying = YES;
    [self changed];
    [self scheduleNext];
    [self loadArtworkFor:t];
}

- (void)loadArtworkFor:(JPTrack *)t {
    NSInteger token = ++self.loadToken;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *art = [Library artworkForTrack:t];
        if (art && art.size.width > 300) {    // keep memory small on a 1 GB device
            CGFloat k = 300.0 / art.size.width;
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(300, art.size.height * k), YES, 1);
            [art drawInRect:CGRectMake(0, 0, 300, art.size.height * k)];
            art = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (token != self.loadToken) return;
            _artwork = art;
            [self changed];
        });
    });
}

#pragma mark - gapless hand-off (keeps working with the screen locked)

/// The follow-on song is loaded now and set to start at the exact moment the current one ends, timed by the audio hardware,
/// so it does not depend on the app being awake when the song finishes.
- (void)cancelNext {
    [self.nextPlayer stop];
    self.nextPlayer = nil;
}

- (void)scheduleNext {
    [self cancelNext];
    if (!self.player || !self.player.playing || self.repeat == JPRepeatOne || !_order.count) return;
    NSInteger np;
    if (self.pos + 1 < (NSInteger)_order.count) np = self.pos + 1;
    else if (!self.shuffle && self.repeat != JPRepeatOff) np = 0;
    else return;
    NSInteger ti = [_order[np] integerValue];
    if (ti < 0 || ti >= (NSInteger)_tracks.count) return;
    NSTimeInterval remaining = self.player.duration - self.player.currentTime;
    if (remaining < 0.6) return;
    AVAudioPlayer *n = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:_tracks[ti].path] error:nil];
    if (!n) return;
    n.meteringEnabled = YES;
    [n prepareToPlay];
    [n playAtTime:n.deviceCurrentTime + remaining];
    self.nextPlayer = n;
    self.nextPos = np;
    self.nextIndex = ti;
}

/// The song ended and the next one is already running: take it over.
- (BOOL)adoptNext {
    AVAudioPlayer *n = self.nextPlayer;
    if (!n) return NO;
    self.nextPlayer = nil;
    [self.player stop];
    n.delegate = self;
    n.numberOfLoops = 0;
    self.player = n;
    self.pos = self.nextPos;
    _currentIndex = self.nextIndex;
    _artwork = nil;
    if (!n.playing) [n play];
    self.wantPlaying = YES;
    [self changed];
    [self scheduleNext];
    [self loadArtworkFor:_tracks[_currentIndex]];
    return YES;
}

- (void)play {
    if (self.player) {
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        [self.player play];
        self.wantPlaying = YES;
        [self changed];
        [self scheduleNext];
    } else if (_tracks.count) {
        [self playIndex:(_currentIndex >= 0 ? _currentIndex : (_order.count ? [_order[(self.shuffle ? 0 : MIN(MAX(self.pos, 0), (NSInteger)_order.count - 1))] integerValue] : 0))];
    }
}

- (void)pause {
    if (self.player.playing) { [self.player pause]; [self cancelNext]; self.wantPlaying = NO; [self changed]; }
}

- (void)toggle { if (self.player.playing) [self pause]; else [self play]; }

- (void)advance:(BOOL)automatic {
    if (!_tracks.count) return;
    if (automatic && [self adoptNext]) return;
    NSInteger last = _currentIndex;
    if (self.pos + 1 < (NSInteger)_order.count) {
        self.pos += 1;
    } else {                                   // end of the pass
        if (automatic && self.repeat == JPRepeatOff) {
            [self.player stop];
            self.player = nil;                 // finished: stay on this song, stopped
            self.wantPlaying = NO;
            [self changed];
            return;
        }
        if (self.shuffle) [self reshuffleAvoiding:last]; else self.pos = 0;
    }
    [self loadAndPlay:[_order[self.pos] integerValue] attempts:0];
}

- (void)next { [self advance:NO]; }

- (void)previous {
    if (!_tracks.count) return;
    if (self.player && self.player.currentTime > 3) { self.player.currentTime = 0; [self changed]; return; }
    if (self.pos > 0) self.pos -= 1;
    else if (self.repeat == JPRepeatAll) self.pos = (NSInteger)_order.count - 1;
    [self loadAndPlay:[_order[self.pos] integerValue] attempts:0];
}

- (void)seekToFraction:(double)f {
    if (!self.player) return;
    f = MAX(0, MIN(1, f));
    self.player.currentTime = f * self.player.duration;
    [self changed];
    [self scheduleNext];
}

- (void)toggleShuffle {
    _shuffle = !_shuffle;
    [self rebuildOrder];
    [self changed];
    [self scheduleNext];
}

- (void)cycleRepeat {
    _repeat = (JPRepeat)((_repeat + 1) % 3);
    self.player.numberOfLoops = (_repeat == JPRepeatOne) ? -1 : 0;
    [self changed];
    [self scheduleNext];
}

#pragma mark - AVAudioPlayerDelegate and system events

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    if (player != self.player) return;
    if (self.repeat == JPRepeatOne) { player.currentTime = 0; [player play]; [self changed]; return; }
    [self advance:YES];
}

- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if (player == self.player) [self advance:YES];
}

- (void)interruption:(NSNotification *)n {
    NSUInteger type = [n.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
    if (type == AVAudioSessionInterruptionTypeBegan) {
        self.resumeAfterInterruption = self.player.playing;
        [self cancelNext];
        self.wantPlaying = NO;
        [self changed];
    } else {
        NSUInteger opts = [n.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];
        if (self.resumeAfterInterruption && (opts & AVAudioSessionInterruptionOptionShouldResume)) {
            [[AVAudioSession sharedInstance] setActive:YES error:nil];
            [self.player play];
            self.wantPlaying = YES;
            [self scheduleNext];
        }
        self.resumeAfterInterruption = NO;
        [self changed];
    }
}

- (void)routeChange:(NSNotification *)n {
    NSUInteger reason = [n.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (reason == AVAudioSessionRouteChangeReasonOldDeviceUnavailable) {   // headphones pulled out
        dispatch_async(dispatch_get_main_queue(), ^{ [self pause]; });
    }
}

#pragma mark - metering

- (void)refreshMeters {
    if (!self.player.playing) { _level += (0 - _level) * 0.3f; return; }
    [self.player updateMeters];
    float avg = [self.player averagePowerForChannel:0];
    float peak = [self.player peakPowerForChannel:0];
    float db = MAX(avg, peak - 8);                       // peaks help the visual feel lively
    float v = (db + 50.0f) / 50.0f;
    _level = MAX(0, MIN(1, v));
}

#pragma mark - lock screen, Control Center, headphones

- (void)setupRemoteCommands {
    MPRemoteCommandCenter *c = [MPRemoteCommandCenter sharedCommandCenter];
    __weak AudioEngine *w = self;
    [c.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { [w play]; return MPRemoteCommandHandlerStatusSuccess; }];
    [c.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { [w pause]; return MPRemoteCommandHandlerStatusSuccess; }];
    [c.togglePlayPauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { [w toggle]; return MPRemoteCommandHandlerStatusSuccess; }];
    [c.nextTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { [w next]; return MPRemoteCommandHandlerStatusSuccess; }];
    [c.previousTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { [w previous]; return MPRemoteCommandHandlerStatusSuccess; }];
    [c.changePlaybackPositionCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
        MPChangePlaybackPositionCommandEvent *pe = (MPChangePlaybackPositionCommandEvent *)e;
        AudioEngine *s = w;
        if (!s || !s.player) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
        s.player.currentTime = pe.positionTime;
        [s changed];
        [s scheduleNext];
        return MPRemoteCommandHandlerStatusSuccess;
    }];
}

- (void)updateNowPlaying {
    MPNowPlayingInfoCenter *center = [MPNowPlayingInfoCenter defaultCenter];
    if (_currentIndex < 0 || _currentIndex >= (NSInteger)_tracks.count) { center.nowPlayingInfo = nil; return; }
    JPTrack *t = _tracks[_currentIndex];
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[MPMediaItemPropertyTitle] = t.title ?: @"";
    info[MPMediaItemPropertyArtist] = t.artist ?: @"";
    info[MPMediaItemPropertyAlbumTitle] = t.album ?: @"";
    info[MPMediaItemPropertyPlaybackDuration] = @(self.duration);
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(self.currentTime);
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(self.player.playing ? 1.0 : 0.0);
    UIImage *art = _artwork;
    if (art) {
        info[MPMediaItemPropertyArtwork] = [[MPMediaItemArtwork alloc] initWithBoundsSize:art.size requestHandler:^UIImage *(CGSize size) { return art; }];
    }
    center.nowPlayingInfo = info;
}

@end
