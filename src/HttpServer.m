#import "HttpServer.h"
#import "Library.h"
#import <UIKit/UIKit.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <arpa/inet.h>
#import <ifaddrs.h>
#import <unistd.h>
#import <fcntl.h>

static const int kPort = 8080;
static const long long kMaxUpload = 800LL * 1024 * 1024;

@interface HttpServer ()
@property (nonatomic, assign) int listenFd;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, copy) NSString *pin;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, assign) UIBackgroundTaskIdentifier bgTask;
@end

@implementation HttpServer

- (instancetype)init {
    if ((self = [super init])) {
        _listenFd = -1;
        _queue = dispatch_queue_create("jp.http", DISPATCH_QUEUE_CONCURRENT);
    }
    return self;
}

- (NSString *)urlString {
    if (!self.running) return nil;
    struct ifaddrs *list = NULL;
    NSString *found = nil;
    if (getifaddrs(&list) == 0) {
        for (struct ifaddrs *a = list; a; a = a->ifa_next) {
            if (!a->ifa_addr || a->ifa_addr->sa_family != AF_INET) continue;
            if (strcmp(a->ifa_name, "en0") != 0) continue;       // Wi-Fi
            char buf[INET_ADDRSTRLEN];
            inet_ntop(AF_INET, &((struct sockaddr_in *)a->ifa_addr)->sin_addr, buf, sizeof buf);
            found = [NSString stringWithUTF8String:buf];
        }
        freeifaddrs(list);
    }
    return found ? [NSString stringWithFormat:@"http://%@:%d", found, kPort] : nil;
}

- (BOOL)start {
    if (self.running) return YES;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return NO;
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof addr);
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons(kPort);
    if (bind(fd, (struct sockaddr *)&addr, sizeof addr) != 0 || listen(fd, 8) != 0) { close(fd); return NO; }
    self.listenFd = fd;
    self.running = YES;
    self.pin = [NSString stringWithFormat:@"%06u", arc4random_uniform(1000000)];
    // Keep serving for a while after the app is backgrounded.
    self.bgTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
        [[UIApplication sharedApplication] endBackgroundTask:self.bgTask];
        self.bgTask = UIBackgroundTaskInvalid;
    }];
    dispatch_async(self.queue, ^{
        while (self.running) {
            int c = accept(fd, NULL, NULL);
            if (c < 0) { if (!self.running) break; continue; }
            dispatch_async(self.queue, ^{ [self serve:c]; close(c); });
        }
    });
    return YES;
}

- (void)stop {
    if (!self.running) return;
    self.running = NO;
    if (self.listenFd >= 0) { shutdown(self.listenFd, SHUT_RDWR); close(self.listenFd); self.listenFd = -1; }
    self.pin = nil;
    if (self.bgTask != UIBackgroundTaskInvalid && self.bgTask != 0) {
        [[UIApplication sharedApplication] endBackgroundTask:self.bgTask];
        self.bgTask = UIBackgroundTaskInvalid;
    }
}

#pragma mark - tiny HTTP

static BOOL writeAll(int fd, const void *p, size_t n) {
    const char *b = p;
    while (n) {
        ssize_t w = send(fd, b, n, 0);
        if (w <= 0) return NO;
        b += w; n -= (size_t)w;
    }
    return YES;
}

static void respond(int fd, int code, NSString *type, NSData *body) {
    NSString *status = code == 200 ? @"OK" : code == 400 ? @"Bad Request" : code == 401 ? @"Unauthorized" : code == 404 ? @"Not Found" : code == 413 ? @"Payload Too Large" : @"Error";
    NSString *head = [NSString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n", code, status, type, (unsigned long)body.length];
    writeAll(fd, head.UTF8String, strlen(head.UTF8String));
    if (body.length) writeAll(fd, body.bytes, body.length);
}

static void respondJSON(int fd, int code, id obj) {
    respond(fd, code, @"application/json", [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil]);
}

/// Percent-decode a query value.
static NSString *queryValue(NSString *query, NSString *key) {
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        if ([[pair substringToIndex:eq.location] isEqualToString:key]) {
            NSString *v = [[pair substringFromIndex:eq.location + 1] stringByReplacingOccurrencesOfString:@"+" withString:@" "];
            return [v stringByRemovingPercentEncoding] ?: @"";
        }
    }
    return nil;
}

/// Only a plain file name with a known audio extension is accepted.
/// "Rock/Live/../x" -> "Rock/Live/x": only plain folder names, at most 3 deep, never hidden or escaping the music folder.
static NSString *safeFolder(NSString *raw) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *c in [raw componentsSeparatedByString:@"/"]) {
        NSString *n = [c stringByReplacingOccurrencesOfString:@"\\" withString:@"_"];
        n = [n stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        while ([n hasPrefix:@"."]) n = [n substringFromIndex:1];
        if (n.length == 0 || n.length > 100) continue;
        [parts addObject:n];
        if (parts.count == 3) break;
    }
    return [parts componentsJoinedByString:@"/"];
}

static NSString *safeName(NSString *raw) {
    NSString *n = raw.lastPathComponent;
    n = [n stringByReplacingOccurrencesOfString:@"\\" withString:@"_"];
    n = n.lastPathComponent;
    while ([n hasPrefix:@"."]) n = [n substringFromIndex:1];
    if (n.length == 0 || n.length > 200) return nil;
    if (![[Library audioExtensions] containsObject:n.pathExtension.lowercaseString]) return nil;
    return n;
}

- (void)serve:(int)fd {
    struct timeval tv = { .tv_sec = 30, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);

    // Read the header block (max 16 KB).
    NSMutableData *buf = [NSMutableData data];
    NSRange sep = NSMakeRange(NSNotFound, 0);
    NSData *crlf2 = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    char chunk[4096];
    while (sep.location == NSNotFound && buf.length < 16384) {
        ssize_t n = recv(fd, chunk, sizeof chunk, 0);
        if (n <= 0) return;
        [buf appendBytes:chunk length:(NSUInteger)n];
        sep = [buf rangeOfData:crlf2 options:0 range:NSMakeRange(0, buf.length)];
    }
    if (sep.location == NSNotFound) { respondJSON(fd, 400, @{@"error": @"bad request"}); return; }

    NSString *head = [[NSString alloc] initWithData:[buf subdataWithRange:NSMakeRange(0, sep.location)] encoding:NSISOLatin1StringEncoding];
    NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
    NSArray *first = [lines.firstObject componentsSeparatedByString:@" "];
    if (first.count < 2) { respondJSON(fd, 400, @{@"error": @"bad request"}); return; }
    NSString *method = first[0], *target = first[1];
    NSString *path = target, *query = @"";
    NSRange q = [target rangeOfString:@"?"];
    if (q.location != NSNotFound) { path = [target substringToIndex:q.location]; query = [target substringFromIndex:q.location + 1]; }

    long long contentLength = 0;
    for (NSString *l in lines) {
        if ([l.lowercaseString hasPrefix:@"content-length:"]) contentLength = [[l substringFromIndex:15] longLongValue];
    }

    // The page itself needs no PIN (it asks for it); the API does.
    if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/"]) {
        NSString *file = [[NSBundle mainBundle] pathForResource:@"upload" ofType:@"html" inDirectory:@"web-ui"];
        NSData *html = file ? [NSData dataWithContentsOfFile:file] : nil;
        if (html) respond(fd, 200, @"text/html; charset=utf-8", html); else respondJSON(fd, 404, @{@"error": @"missing page"});
        return;
    }
    NSString *k = queryValue(query, @"k");
    NSString *pin = self.pin;
    if (!pin || !k || ![k isEqualToString:pin]) { respondJSON(fd, 401, @{@"error": @"wrong PIN"}); return; }

    if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/api/list"]) {
        NSMutableArray *names = [NSMutableArray array];
        NSString *dir = [Library musicDirectory];
        for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
            if ([[Library audioExtensions] containsObject:f.pathExtension.lowercaseString]) [names addObject:f];
        }
        respondJSON(fd, 200, @{@"files": names});
        return;
    }

    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/api/upload"]) {
        NSString *name = safeName(queryValue(query, @"name") ?: @"");
        if (!name) { respondJSON(fd, 400, @{@"error": @"unsupported file type (mp3, m4a, aac, wav, aif, caf)"}); return; }
        if (contentLength <= 0 || contentLength > kMaxUpload) { respondJSON(fd, 413, @{@"error": @"file too large"}); return; }

        NSString *root = [Library musicDirectory];
        NSString *folder = safeFolder(queryValue(query, @"dir") ?: @"");
        NSString *dir = folder.length ? [root stringByAppendingPathComponent:folder] : root;
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *tmp = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@".upload-%u.part", arc4random()]];
        [[NSFileManager defaultManager] createFileAtPath:tmp contents:nil attributes:nil];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:tmp];
        if (!fh) { respondJSON(fd, 500, @{@"error": @"cannot write"}); return; }

        long long got = 0;
        NSUInteger bodyStart = sep.location + 4;
        if (buf.length > bodyStart) {                      // body bytes that arrived with the headers
            NSData *first = [buf subdataWithRange:NSMakeRange(bodyStart, MIN(buf.length - bodyStart, (NSUInteger)contentLength))];
            [fh writeData:first];
            got += first.length;
        }
        static char big[65536];
        BOOL ok = YES;
        while (got < contentLength) {
            size_t want = (size_t)MIN((long long)sizeof big, contentLength - got);
            ssize_t n = recv(fd, big, want, 0);
            if (n <= 0) { ok = NO; break; }
            [fh writeData:[NSData dataWithBytes:big length:(NSUInteger)n]];
            got += n;
        }
        [fh closeFile];
        NSFileManager *fm = [NSFileManager defaultManager];
        if (!ok) { [fm removeItemAtPath:tmp error:nil]; return; }

        NSString *dest = [dir stringByAppendingPathComponent:name];
        NSUInteger n = 1;
        while ([fm fileExistsAtPath:dest]) {               // never overwrite
            dest = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ (%lu).%@", name.stringByDeletingPathExtension, (unsigned long)n++, name.pathExtension]];
        }
        NSError *err = nil;
        if (![fm moveItemAtPath:tmp toPath:dest error:&err]) {
            [fm removeItemAtPath:tmp error:nil];
            respondJSON(fd, 500, @{@"error": @"cannot save"});
            return;
        }
        respondJSON(fd, 200, @{@"ok": @YES, @"name": dest.lastPathComponent});
        dispatch_async(dispatch_get_main_queue(), ^{ if (self.onUpload) self.onUpload(); });
        return;
    }
    respondJSON(fd, 404, @{@"error": @"not found"});
}

@end
