// 使用生产配置、解析和运行时，仅替换 UIKit 窗口与系统通知对象。
#import "../SpringBoard/DNRuntime.h"
#import "../SpringBoard/DNOverlay.h"
#import "../Shared/DNConfigStore.h"
static NSDictionary *gConfig;
static BOOL gLocked, gAllow = YES, gSuppressed, gShow = YES, gPrepare = YES, gLandscape;
static BOOL gExpanded;
static DNState *gRendered;
static DNOverlay *gOverlay;
static NSUInteger gHidden, gNative, gExecuted, gDanmaku;
static NSArray *gCopied;
static NSDictionary *gCopyOptions;

CFPropertyListRef DNTestCopy(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) { return CFBridgingRetain(gConfig); }
void DNTestSet(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host) { gConfig = (__bridge NSDictionary *)value; }
Boolean DNTestSync(CFStringRef domain, CFStringRef user, CFStringRef host) { return YES; }
uint32_t DNTestRegisterDispatch(const char *name, int *token, dispatch_queue_t queue, void (^handler)(int)) { return NOTIFY_STATUS_FAILED; }
uint32_t DNTestRegisterCheck(const char *name, int *token) { return NOTIFY_STATUS_FAILED; }
uint32_t DNTestPost(const char *name) { return NOTIFY_STATUS_OK; }
NSString *const UIPasteboardOptionLocalOnly = @"localOnly";
NSString *const UIPasteboardOptionExpirationDate = @"expirationDate";
@implementation UIPasteboard
+ (instancetype)generalPasteboard { return [self new]; }
- (void)setItems:(NSArray *)items options:(NSDictionary *)options { gCopied = items; gCopyOptions = options; }
@end
/** 窗口替身仍持有生产状态快照，用来观察失败事务是否污染状态。 */
@implementation DNOverlay
- (instancetype)init { if ((self = [super init])) gOverlay = self; return self; }
- (BOOL)prepare { return gPrepare; }
- (BOOL)landscape { return gLandscape; }
- (NSArray *)danmakuNotices { return @[]; }
- (BOOL)showState:(DNState *)state config:(NSDictionary *)config expanded:(BOOL)expanded {
    if (!gShow && state.main) return NO;
    gRendered = [state copy]; gExpanded = expanded; return YES;
}
- (BOOL)enqueueDanmaku:(DNNotice *)notice { gDanmaku++; return gShow; }
- (void)withdrawIdentifier:(NSString *)identifier {}
- (BOOL)updateOrientation { return NO; }
- (void)hide { gHidden++; gRendered = nil; }
@end
/** 锁屏管理与 NC 数据替身，保留生产读取和签名校验逻辑。 */
@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
@end
@implementation SBLockScreenManager
+ (instancetype)sharedInstance { return [self new]; }
- (BOOL)isUILocked { return gLocked; }
@end
@interface NCNotificationContent : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *message;
@end
@implementation NCNotificationContent
@end
@interface NCNotificationRequest : NSObject
@property (nonatomic, copy) NSString *sectionIdentifier;
@property (nonatomic, copy) NSString *notificationIdentifier;
@property (nonatomic, strong) NCNotificationContent *content;
@property (nonatomic, strong) id defaultAction;
@end
@implementation NCNotificationRequest
@end
/** 动作分发器保留确切 BOOL/block ABI；只记录调用，不启动 App。 */
@interface DNTestDelegate : NSObject
- (void)destination:(id)destination executeAction:(id)action forNotificationRequest:(id)request
    requestAuthentication:(BOOL)authentication withParameters:(id)parameters completion:(void (^)(BOOL))completion;
@end
@implementation DNTestDelegate
- (void)destination:(id)destination executeAction:(id)action forNotificationRequest:(id)request
    requestAuthentication:(BOOL)authentication withParameters:(id)parameters completion:(void (^)(BOOL))completion {
    if (!authentication) exit(1); gExecuted++;
}
@end
@interface SBNotificationBannerDestination : NSObject
@property (nonatomic, strong) id delegate;
- (void)postNotificationRequest:(id)request;
- (BOOL)canReceiveNotificationRequest:(id)request;
- (BOOL)_isContentSuppressedForNotificationRequest:(id)request;
@end
@implementation SBNotificationBannerDestination
- (void)postNotificationRequest:(id)request { gNative++; }
- (BOOL)canReceiveNotificationRequest:(id)request { return gAllow; }
- (BOOL)_isContentSuppressedForNotificationRequest:(id)request { return gSuppressed; }
@end
static void Check(BOOL valid, NSString *message) { if (!valid) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); } }
static NCNotificationRequest *Request(NSString *bundle, NSString *identifier, NSString *body) {
    NCNotificationRequest *request = [NCNotificationRequest new]; request.sectionIdentifier = bundle; request.notificationIdentifier = identifier;
    request.defaultAction = [NSObject new]; request.content = [NCNotificationContent new]; request.content.title = identifier; request.content.message = body; return request;
}
int main(void) {
    @autoreleasepool {
        DNStartRuntime();
        SBNotificationBannerDestination *destination = [SBNotificationBannerDestination new]; destination.delegate = [DNTestDelegate new];
        NCNotificationRequest *a = Request(@"A", @"a1", @"hello");
        gLocked = YES; Check(!DNPresent(destination, a), @"Locked notification stays native"); gLocked = NO;
        gAllow = NO; Check(!DNPresent(destination, a), @"System-denied destination stays native"); gAllow = YES;
        gSuppressed = YES; Check(!DNPresent(destination, a), @"Hidden preview is not exposed"); gSuppressed = NO;
        gPrepare = NO; Check(!DNPresent(destination, a), @"No active scene falls back"); gPrepare = YES;
        gShow = NO; Check(!DNPresent(destination, a), @"Window display failure falls back"); gShow = YES;
        Check(DNPresent(destination, a) && [gRendered.main.identifier isEqual:@"a1"], @"Production runtime commits successful display");
        NCNotificationRequest *b = Request(@"B", @"b1", @"hello"); gShow = NO;
        Check(!DNPresent(destination, b), @"Failed second display does not commit"); gShow = YES;
        gOverlay.swap(); Check([gRendered.main.identifier isEqual:@"a1"] && !gRendered.secondary, @"Failed UI transaction preserves old state");
        Check(DNPresent(destination, b) && [gRendered.secondary.identifier isEqual:@"a1"], @"Successful second display promotes old main");
        DNWithdraw(b); Check([gRendered.main.identifier isEqual:@"a1"], @"Production withdrawal fills next source");
        Check([DNConfigStore.sharedStore setValue:@"minimal" forConfigKey:@"mode"], @"Config is persisted through isolated preference shim");
        gOverlay.activate(@"A", NO); Check(gExpanded && gExecuted == 0, @"First minimal tap expands details");
        gOverlay.activate(@"A", NO); Check(gExecuted == 1 && !gRendered.main, @"Second minimal tap executes original authenticated action");
        NCNotificationRequest *sms = Request(@"com.apple.MobileSMS", @"sms1", @"验证码 123456");
        Check(DNPresent(destination, sms), @"SMS accepted"); gOverlay.copyCode(@"com.apple.MobileSMS", @"sms1");
        Check([gCopied[0][@"public.utf8-plain-text"] isEqual:@"123456"] && [gCopyOptions[@"localOnly"] boolValue]
            && [gCopyOptions[@"expirationDate"] isKindOfClass:NSDate.class], @"Code copy uses local-only expiring pasteboard");
        Check(DNPresent(destination, sms), @"Next SMS accepted"); gLocked = YES; gCopied = nil; gOverlay.copyCode(@"com.apple.MobileSMS", @"sms1");
        Check(!gCopied, @"Lock prevents copying"); DNHideForLock(); Check(gHidden > 0 && !gRendered, @"Lock clears window state"); gLocked = NO;
        gLandscape = YES; Check(DNPresent(destination, a) && gDanmaku == 1, @"Landscape uses danmaku");
        Check(DNPresent(destination, sms), @"First landscape SMS accepted");
        NCNotificationRequest *sms2 = Request(@"com.apple.MobileSMS", @"sms2", @"验证码 654321");
        Check(DNPresent(destination, sms2), @"Second landscape SMS accepted"); gCopied = nil;
        gOverlay.copyCode(@"com.apple.MobileSMS", @"sms1");
        Check([gCopied[0][@"public.utf8-plain-text"] isEqual:@"123456"], @"Tapping earlier code copies that notification, not latest SMS");
        gOverlay.copyCode(@"com.apple.MobileSMS", @"sms2");
        Check([gCopied[0][@"public.utf8-plain-text"] isEqual:@"654321"], @"Each code has independent identity");
        [DNConfigStore.sharedStore setValue:@NO forConfigKey:@"landscape"]; Check(!DNPresent(destination, b), @"Disabled landscape uses native banner");
        gLandscape = NO; [DNConfigStore.sharedStore setValue:@NO forConfigKey:@"enabled"]; Check(!DNPresent(destination, a), @"Disabled total switch stays native");
        [DNConfigStore.sharedStore setValue:@YES forConfigKey:@"enabled"];
        __block BOOL backgroundResult = YES; dispatch_semaphore_t finished = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ backgroundResult = DNPresent(destination, a); dispatch_semaphore_signal(finished); });
        Check(dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0, @"Background dispatch returns promptly");
        Check(!backgroundResult, @"Private background dispatch is never synchronously blocked by UI");
        puts("PASS: production Dynamic runtime gates, UI failure transaction, authenticated action, minimal expansion, withdrawal, copy privacy, lock and landscape routing");
    }
    return 0;
}
