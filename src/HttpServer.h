#import <Foundation/Foundation.h>

/// Tiny LAN upload server (port 8080). Started on demand, protected by a random 6-digit PIN.
@interface HttpServer : NSObject
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, readonly) NSString *pin;
@property (nonatomic, readonly) NSString *urlString;   // http://192.168.x.x:8080 or nil
/// Called on the main thread after a file has been saved.
@property (nonatomic, copy) void (^onUpload)(void);
- (BOOL)start;
- (void)stop;
@end
