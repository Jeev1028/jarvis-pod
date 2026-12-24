#import "PlayerViewController.h"
#import "AudioEngine.h"
#import "HttpServer.h"
#import <WebKit/WebKit.h>

@interface PlayerViewController () <WKScriptMessageHandler, WKNavigationDelegate>
@property (nonatomic, strong) WKWebView *web;
@property (nonatomic, strong) AudioEngine *engine;
@property (nonatomic, strong) HttpServer *server;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) BOOL pageReady;
@property (nonatomic, assign) BOOL scanning;
@end

@implementation PlayerViewController

- (BOOL)prefersStatusBarHidden { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:2/255.0 green:6/255.0 blue:15/255.0 alpha:1];

    self.engine = [[AudioEngine alloc] init];
    __weak PlayerViewController *w = self;
    self.engine.onChange = ^{ [w pushState]; };

    self.server = [[HttpServer alloc] init];
    self.server.onUpload = ^{ [w rescan]; };

    WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
    [cfg.userContentController addScriptMessageHandler:self name:@"jp"];
    cfg.allowsInlineMediaPlayback = YES;
    self.web = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:cfg];
    self.web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.web.opaque = NO;
    self.web.backgroundColor = self.view.backgroundColor;
    self.web.scrollView.scrollEnabled = NO;
    self.web.scrollView.bounces = NO;
    self.web.navigationDelegate = self;
    [self.view addSubview:self.web];

    NSURL *dir = [[NSBundle mainBundle] URLForResource:@"web-ui" withExtension:nil];
    NSURL *index = [dir URLByAppendingPathComponent:@"index.html"];
    [self.web loadFileURL:index allowingReadAccessToURL:dir];

    // 20 Hz: metering + clock. Only while the app is in front; the lock screen uses MPNowPlayingInfoCenter instead.
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(tick) userInfo:nil repeats:YES];
}

#pragma mark - native -> JS

- (void)send:(NSDictionary *)msg {
    if (!self.pageReady) return;
    NSData *d = [NSJSONSerialization dataWithJSONObject:msg options:0 error:nil];
    if (!d) return;
    NSString *json = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    // U+2028/2029 are legal in JSON but break JS string literals in old engines.
    json = [json stringByReplacingOccurrencesOfString:@" " withString:@"\\u2028"];
    json = [json stringByReplacingOccurrencesOfString:@" " withString:@"\\u2029"];
    [self.web evaluateJavaScript:[NSString stringWithFormat:@"window.JP&&JP.recv(%@)", json] completionHandler:nil];
}

- (NSString *)artDataURL {
    UIImage *img = self.engine.artwork;
    if (!img) return @"";
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(240, 240), YES, 1);
    CGFloat s = MIN(img.size.width, img.size.height);
    CGFloat k = 240.0 / s;                                   // aspect-fill into a square
    CGFloat w = img.size.width * k, h = img.size.height * k;
    [img drawInRect:CGRectMake((240 - w) / 2, (240 - h) / 2, w, h)];
    UIImage *sq = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *jpg = UIImageJPEGRepresentation(sq, 0.8);
    return jpg ? [@"data:image/jpeg;base64," stringByAppendingString:[jpg base64EncodedStringWithOptions:0]] : @"";
}

- (void)pushState {
    NSInteger i = self.engine.currentIndex;
    JPTrack *t = (i >= 0 && i < (NSInteger)self.engine.tracks.count) ? self.engine.tracks[i] : nil;
    [self send:@{
        @"type": @"state",
        @"playing": @(self.engine.playing),
        @"shuffle": @(self.engine.shuffle),
        @"playlist": self.engine.playlist ?: @"",
        @"repeat": @(self.engine.repeat),
        @"index": @(i),
        @"title": t.title ?: @"",
        @"artist": t.artist ?: @"",
        @"album": t.album ?: @"",
        @"duration": @(self.engine.duration),
        @"art": [self artDataURL],
        @"count": @(self.engine.tracks.count)
    }];
}

- (void)pushList {
    NSMutableArray *rows = [NSMutableArray array];
    for (JPTrack *t in self.engine.tracks) {
        [rows addObject:@[t.title ?: @"", t.artist ?: @"", @(t.duration), t.playlist ?: @""]];
    }
    [self send:@{@"type": @"list", @"tracks": rows}];
}

- (void)pushServer {
    [self send:@{@"type": @"server", @"on": @(self.server.running), @"url": self.server.urlString ?: @"", @"pin": self.server.pin ?: @""}];
}

- (void)tick {
    if (!self.pageReady || [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    [self.engine refreshMeters];
    [self send:@{@"type": @"tick", @"t": @(self.engine.currentTime), @"l": @(self.engine.level)}];
}

#pragma mark - library

- (void)rescan {
    if (self.scanning) return;
    self.scanning = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *quick = [Library scanQuick];                  // the list appears at once, music can start
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.engine.tracks.count) { [self.engine setLibrary:quick]; [self pushList]; }
        });
        NSArray *tracks = [Library scan];                      // then real titles/artists/durations fill in
        dispatch_async(dispatch_get_main_queue(), ^{
            self.scanning = NO;
            [self.engine setLibrary:tracks];
            [self pushList];
        });
    });
}

#pragma mark - JS -> native

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    // 'ready' from JS is what really flips pageReady; nothing to do here.
}

- (void)userContentController:(WKUserContentController *)ucc didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.body isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *m = message.body;
    NSString *cmd = m[@"cmd"];
    if (![cmd isKindOfClass:[NSString class]]) return;
    double v = [m[@"v"] respondsToSelector:@selector(doubleValue)] ? [m[@"v"] doubleValue] : 0;

    if ([cmd isEqualToString:@"ready"]) {
        self.pageReady = YES;
        [self pushState]; [self pushList]; [self pushServer];
        if (self.engine.tracks.count == 0) [self rescan];
    }
    else if ([cmd isEqualToString:@"toggle"]) [self.engine toggle];
    else if ([cmd isEqualToString:@"play"]) [self.engine play];
    else if ([cmd isEqualToString:@"pause"]) [self.engine pause];
    else if ([cmd isEqualToString:@"next"]) [self.engine next];
    else if ([cmd isEqualToString:@"prev"]) [self.engine previous];
    else if ([cmd isEqualToString:@"seek"]) [self.engine seekToFraction:v];
    else if ([cmd isEqualToString:@"playIndex"]) [self.engine playIndex:(NSInteger)v];
    else if ([cmd isEqualToString:@"playlist"]) [self.engine setPlaylist:[m[@"v"] isKindOfClass:[NSString class]] ? m[@"v"] : nil];
    else if ([cmd isEqualToString:@"shuffle"]) [self.engine toggleShuffle];
    else if ([cmd isEqualToString:@"repeat"]) [self.engine cycleRepeat];
    else if ([cmd isEqualToString:@"rescan"]) [self rescan];
    else if ([cmd isEqualToString:@"serverOn"]) { [self.server start]; [self pushServer]; }
    else if ([cmd isEqualToString:@"serverOff"]) { [self.server stop]; [self pushServer]; }
}

- (void)dealloc { [self.timer invalidate]; }

@end
