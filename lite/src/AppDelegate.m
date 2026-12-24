#import "AppDelegate.h"
#import "LiteViewController.h"
#import <AVFoundation/AVFoundation.h>

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    [[AVAudioSession sharedInstance] setActive:YES error:nil];
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [UIColor colorWithRed:2/255.0 green:6/255.0 blue:15/255.0 alpha:1];
    self.window.rootViewController = [[LiteViewController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}
@end
