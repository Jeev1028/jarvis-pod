#import "LiteViewController.h"

// The link is typed in once on the phone and kept in NSUserDefaults. It is never built into the app,
// because this package is public and the link is the first of Jarvis Lite's locks.
static NSString *const kURL = @"jarvis.lite.url";

@interface LiteViewController ()
@property (strong) WKWebView *web;
@end

@implementation LiteViewController

- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:2/255.0 green:6/255.0 blue:15/255.0 alpha:1];
    WKWebViewConfiguration *c = [[WKWebViewConfiguration alloc] init];
    c.allowsInlineMediaPlayback = YES;
    c.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;   // Jarvis' spoken reply can start by itself
    self.web = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:c];
    self.web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.web.opaque = NO;
    self.web.backgroundColor = self.view.backgroundColor;
    self.web.scrollView.backgroundColor = self.view.backgroundColor;
    self.web.UIDelegate = self;
    self.web.navigationDelegate = self;
    [self.view addSubview:self.web];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(changeLink:)];
    lp.numberOfTouchesRequired = 2;                 // hold two fingers for a second to change the link
    lp.minimumPressDuration = 1.0;
    lp.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:lp];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.web.URL || self.presentedViewController) return;
    NSString *u = [[NSUserDefaults standardUserDefaults] stringForKey:kURL];
    if (u.length) [self load:u]; else [self askLink:nil];
}

- (void)load:(NSString *)u {
    NSURL *url = [NSURL URLWithString:u];
    if (url) [self.web loadRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20]];
}

- (void)changeLink:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan && !self.presentedViewController) [self askLink:nil];
}

- (void)askLink:(NSString *)note {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Jarvis Lite link"
        message:(note ?: @"Paste the private link you were given. Only you should have it.") preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"https://...";
        tf.keyboardType = UIKeyboardTypeURL;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.text = [[NSUserDefaults standardUserDefaults] stringForKey:kURL];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Open" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *u = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![u hasPrefix:@"http://"] && ![u hasPrefix:@"https://"]) { [self askLink:@"The link must start with https://"]; return; }
        [[NSUserDefaults standardUserDefaults] setObject:u forKey:kURL];
        [self load:u];
    }]];
    if ([[NSUserDefaults standardUserDefaults] stringForKey:kURL])
        [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - web delegates

// The page asks for the password with window.prompt(); WKWebView drops that unless we answer it.
- (void)webView:(WKWebView *)w runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)def
    initiatedByFrame:(WKFrameInfo *)f completionHandler:(void (^)(NSString *))done {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Jarvis" message:prompt preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.secureTextEntry = [prompt rangeOfString:@"password" options:NSCaseInsensitiveSearch].location != NSNotFound;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.text = def;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { done(a.textFields.firstObject.text); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { done(nil); }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)webView:(WKWebView *)w runJavaScriptAlertPanelWithMessage:(NSString *)m initiatedByFrame:(WKFrameInfo *)f completionHandler:(void (^)(void))done {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { done(); }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)failed:(NSError *)e {
    if (e.code == NSURLErrorCancelled) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Can't reach Jarvis"
        message:@"Check your connection and that Jarvis is running on the PC." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Retry" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [self load:[[NSUserDefaults standardUserDefaults] stringForKey:kURL]]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Change link" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self askLink:nil]; }]];
    if (!self.presentedViewController) [self presentViewController:a animated:YES completion:nil];
}
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e { [self failed:e]; }
- (void)webView:(WKWebView *)w didFailNavigation:(WKNavigation *)n withError:(NSError *)e { [self failed:e]; }

@end
