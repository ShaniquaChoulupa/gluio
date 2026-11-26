// ReMusic - experiment: get Google sign-in working in old YouTube Music (3.47.4, iOS 10).
// Idea borrowed from TubeReplacer (GPLv3, (c) Preloading): use Google's "lite" sign-in
// page, hide the browser-upgrade box, and present a newer User-Agent.
// It also writes a list of the app's class names so we can see what to hook next.
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static NSString *const kRMUserAgent =
    @"Mozilla/5.0 (iPhone; CPU iPhone OS 10_3 like Mac OS X) AppleWebKit/603.1.30 "
    @"(KHTML, like Gecko) Version/10.0 Mobile/14E277 Safari/602.1";

static NSString *RMLog = nil; // collected log lines, saved with the class list

static void RMNote(NSString *line) {
    NSLog(@"[ReMusic] %@", line);
    if (!RMLog) RMLog = @"";
    RMLog = [RMLog stringByAppendingFormat:@"%@\n", line];
}

static NSURLRequest *RMFix(NSURLRequest *request) {
    NSURL *url = request.URL;
    NSString *host = url.host ?: @"";
    if (![host isEqualToString:@"accounts.google.com"]) return request;

    NSMutableURLRequest *r = [request mutableCopy];
    NSString *abs = url.absoluteString;
    RMNote([NSString stringWithFormat:@"sign-in URL: %@", abs]);

    // use the lite (old-browser friendly) flow for the normal ServiceLogin page
    if ([abs rangeOfString:@"ServiceLogin"].location != NSNotFound &&
        [abs rangeOfString:@"flowName="].location == NSNotFound) {
        NSString *joiner = ([abs rangeOfString:@"?"].location == NSNotFound) ? @"?" : @"&";
        NSString *fixed = [NSString stringWithFormat:@"%@%@flowName=WebLiteSignIn", abs, joiner];
        NSURL *fixedURL = [NSURL URLWithString:fixed];
        if (fixedURL) {
            r.URL = fixedURL;
            RMNote([NSString stringWithFormat:@"rewrote to: %@", fixed]);
        }
    }

    NSString *old = [r valueForHTTPHeaderField:@"Cookie"];
    NSString *cookie = old.length ? [old stringByAppendingString:@"; hideBrowserUpgradeBox=true"]
                                  : @"hideBrowserUpgradeBox=true";
    [r setValue:cookie forHTTPHeaderField:@"Cookie"];
    [r setValue:kRMUserAgent forHTTPHeaderField:@"User-Agent"];
    return r;
}

%hook UIWebView
- (void)loadRequest:(NSURLRequest *)request {
    %orig(RMFix(request));
}
%end

%hook WKWebView
- (id)loadRequest:(NSURLRequest *)request {
    return %orig(RMFix(request));
}
%end

// ---- write the app's class names + sign-in related methods to a file ----
static void RMDumpClasses(void) {
    NSMutableString *out = [NSMutableString string];
    NSString *exe = [[NSBundle mainBundle] executablePath];
    unsigned int count = 0;
    const char **names = objc_copyClassNamesForImage([exe UTF8String], &count);
    NSMutableArray *list = [NSMutableArray array];
    for (unsigned int i = 0; i < count; i++) [list addObject:[NSString stringWithUTF8String:names[i]]];
    free(names);
    [list sortUsingSelector:@selector(compare:)];

    [out appendFormat:@"# ReMusic class dump, app %@ (%@)\n",
        [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
        [[NSBundle mainBundle] bundleIdentifier]];
    [out appendFormat:@"# %u classes\n\n", count];

    // classes we care about for sign-in: print their methods too
    NSArray *keys = @[@"SSO", @"GTMOAuth2", @"GIPSign", @"Gaia", @"GAIA", @"Login", @"SignIn", @"Signin", @"Auth", @"Account", @"Identity"];
    [out appendString:@"## sign-in related classes (with methods)\n"];
    for (NSString *name in list) {
        BOOL match = NO;
        for (NSString *k in keys) if ([name rangeOfString:k].location != NSNotFound) { match = YES; break; }
        if (!match) continue;
        [out appendFormat:@"\n@interface %@\n", name];
        Class c = NSClassFromString(name);
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        for (unsigned int i = 0; i < mc; i++) [out appendFormat:@"- %@\n", NSStringFromSelector(method_getName(ms[i]))];
        free(ms);
    }
    [out appendString:@"\n## all classes in the app\n"];
    for (NSString *name in list) [out appendFormat:@"%@\n", name];
    [out appendFormat:@"\n## log\n%@", RMLog ?: @""];

    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *path = [dir stringByAppendingPathComponent:@"ReMusic-classes.txt"];
    NSError *err = nil;
    BOOL ok = [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err];
    NSLog(@"[ReMusic] class list %@ at %@ (%@)", ok ? @"saved" : @"NOT saved", path, err);

    dispatch_async(dispatch_get_main_queue(), ^{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"ReMusic loaded"
                                                    message:ok ? [NSString stringWithFormat:@"Class list saved:\n%@", path]
                                                               : @"Could not save the class list."
                                                   delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
        [a show];
#pragma clang diagnostic pop
    });
}

%ctor {
    NSLog(@"[ReMusic] loaded");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        RMDumpClasses();
    });
}
