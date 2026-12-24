#import "AppDelegate.h"
#import "PlayerViewController.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [UIColor colorWithRed:2/255.0 green:6/255.0 blue:15/255.0 alpha:1];
    self.window.rootViewController = [[PlayerViewController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}

@end
