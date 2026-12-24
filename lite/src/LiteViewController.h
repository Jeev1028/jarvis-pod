#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
@interface LiteViewController : UIViewController <WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler>
@end
