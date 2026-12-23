// 应用跳转模块：SpringBoard 弹窗调度、合并、能力探测与日志实现。
#import "AJPromptManager.h"
#import "AJPromptViewController.h"
#import "AJSpringBoardHeaders.h"
#import "../Shared/AJConfigStore.h"
#import "../../../Common/FICompatibility.h"
#import <notify.h>

@interface AJPromptWindow : UIWindow
@end

@implementation AJPromptWindow
- (BOOL)_canShowWhileLocked {
    return YES;
}
@end

@interface AJPendingPromptItem : NSObject
@property (nonatomic, strong) AJJumpRequest *request;
@property (nonatomic, copy, nullable) NSString *coalesceKey;
@property (nonatomic, strong) NSMutableArray<AJJumpDecisionHandler> *completions;
@end

@implementation AJPendingPromptItem
- (instancetype)initWithRequest:(AJJumpRequest *)request completion:(nullable AJJumpDecisionHandler)completion {
    self = [super init];
    if (self) {
        _request     = request;
        _coalesceKey = AJPairRuleKey(request.sourceBundleID, request.targetBundleID);
        _completions = [NSMutableArray array];
        if (completion) [_completions addObject:[completion copy]];
    }
    return self;
}
@end

@interface AJPromptManager ()
@property (nonatomic, strong) AJRuleEngine *ruleEngine;
@property (nonatomic, strong) dispatch_queue_t probeQueue;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL probeRegistered;
@property (nonatomic, copy, nullable) AJCapabilityProvider capabilityProvider;
@property (nonatomic, assign) int probeRequestToken;
@property (nonatomic, assign) int probeResponseToken;
@property (nonatomic, assign) int configNotifyToken;
@property (nonatomic, assign) int testPromptToken;
@property (nonatomic, assign) int dismissTestToken;
@property (nonatomic, assign) int lockStateToken;

@property (nonatomic, strong) NSMutableArray<AJPendingPromptItem *> *pendingQueue;
@property (nonatomic, strong, nullable) AJPendingPromptItem *activeItem;
@property (nonatomic, strong, nullable) AJPromptWindow *activeWindow;
@property (nonatomic, assign) BOOL isPresenting;
@end

@implementation AJPromptManager

+ (instancetype)sharedManager {
    static AJPromptManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AJPromptManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _ruleEngine         = [[AJRuleEngine alloc] init];
        _probeQueue         = dispatch_queue_create("com.gainey.fuckios.appjump.probe", DISPATCH_QUEUE_SERIAL);
        _pendingQueue       = [NSMutableArray array];
        _probeRequestToken  = NOTIFY_TOKEN_INVALID;
        _probeResponseToken = NOTIFY_TOKEN_INVALID;
        _configNotifyToken  = NOTIFY_TOKEN_INVALID;
        _testPromptToken    = NOTIFY_TOKEN_INVALID;
        _dismissTestToken   = NOTIFY_TOKEN_INVALID;
        _lockStateToken     = NOTIFY_TOKEN_INVALID;
    }
    return self;
}

- (void)registerCapabilityProbeWithProvider:(AJCapabilityProvider)provider {
    self.capabilityProvider = [provider copy];
    if (self.probeRegistered) return;
    self.probeRegistered = YES;

    notify_register_check(AJNotifyProbeResponse, &_probeResponseToken);
    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(AJNotifyProbeRequest, &_probeRequestToken, self.probeQueue, ^(int token) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        uint64_t sequence = 0;
        if (notify_get_state(token, &sequence) != NOTIFY_STATUS_OK || sequence == 0) return;
        AJProbeStatus status = self.capabilityProvider ? self.capabilityProvider() : AJProbeAlive;
        uint64_t packed = (sequence << 8) | (uint64_t)status;
        if (self.probeResponseToken != NOTIFY_TOKEN_INVALID) {
            notify_set_state(self.probeResponseToken, packed);
        }
        notify_post(AJNotifyProbeResponse);
    });
}

- (void)startListening {
    if (self.started) return;
    self.started = YES;

    [[AJConfigStore sharedStore] reload];
    notify_register_check("com.apple.springboard.lockstate", &_lockStateToken);

    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(AJNotifyConfigChanged, &_configNotifyToken, dispatch_get_main_queue(), ^(int token) {
        [[AJConfigStore sharedStore] reload];
        [weakSelf.ruleEngine clearTemporaryDecisions];
    });

    notify_register_dispatch(AJNotifyDismissTestPrompt, &_dismissTestToken, dispatch_get_main_queue(), ^(int token) {
        [weakSelf discardTestPrompts];
    });

    notify_register_dispatch(AJNotifyTestPromptRequest, &_testPromptToken, dispatch_get_main_queue(), ^(int token) {
        [weakSelf enqueueTestPrompt];
    });
}

- (AJDecisionResult)evaluateRequest:(AJJumpRequest *)request {
    return [self.ruleEngine evaluateRequest:request
                                     config:[AJConfigStore sharedStore]
                                        now:[NSDate date].timeIntervalSince1970];
}

- (void)recordImmediateOutcome:(AJLogOutcome)outcome forRequest:(AJJumpRequest *)request {
    if (!request || request.isTestPrompt) return;
    if (![AJConfigStore sharedStore].enableLogs) return;
    // 在后台队列解析应用名称并落盘，避免在 FBSystemService.queue 上同步回查 lsd。
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *sourceName = [self resolvedAppNameForBundleID:request.sourceBundleID];
        NSString *targetName = [self resolvedAppNameForBundleID:request.targetBundleID];
        [self appendLogWithOutcome:outcome request:request sourceName:sourceName targetName:targetName];
    });
}

- (void)requestUserDecisionForJump:(AJJumpRequest *)request completion:(AJJumpDecisionHandler)completion {
    if (!request || !completion) {
        if (completion) completion(NO);
        return;
    }
    AJJumpDecisionHandler completionCopy = [completion copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self enqueueRealRequestOnMainQueue:request completion:completionCopy];
    });
}

#pragma mark - Lock State & App Metadata

- (BOOL)isDeviceLocked {
    Class lsmCls = NSClassFromString(@"SBLockScreenManager");
    if (lsmCls) {
        AJSBLockScreenManager *mgr = nil;
        if ([lsmCls respondsToSelector:@selector(sharedInstanceIfExists)]) {
            mgr = [lsmCls sharedInstanceIfExists];
        } else if ([lsmCls respondsToSelector:@selector(sharedInstance)]) {
            mgr = [lsmCls sharedInstance];
        }
        if (mgr) {
            BOOL uiLocked = [mgr respondsToSelector:@selector(isUILocked)] && mgr.isUILocked;
            BOOL coverSheetVisible = [mgr respondsToSelector:@selector(isLockScreenVisible)] && mgr.isLockScreenVisible;
            return uiLocked || coverSheetVisible;
        }
    }
    if (self.lockStateToken != NOTIFY_TOKEN_INVALID) {
        uint64_t state = 0;
        if (notify_get_state(self.lockStateToken, &state) == NOTIFY_STATUS_OK) {
            return state != 0;
        }
    }
    return NO;
}

- (NSString *)resolvedAppNameForBundleID:(nullable NSString *)bundleID {
    if (bundleID.length == 0) return @"未知应用";
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    if (proxyCls && [proxyCls respondsToSelector:@selector(applicationProxyForIdentifier:)]) {
        @try {
            AJLSApplicationProxy *proxy = [proxyCls applicationProxyForIdentifier:bundleID];
            NSString *loc = [proxy respondsToSelector:@selector(localizedName)] ? proxy.localizedName : nil;
            if (loc.length > 0) return loc;
            NSString *item = [proxy respondsToSelector:@selector(itemName)] ? proxy.itemName : nil;
            if (item.length > 0) return item;
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"跳转弹窗应用名查询", &logOnce);
        }
    }
    return bundleID;
}

- (nullable UIImage *)resolvedAppIconForBundleID:(nullable NSString *)bundleID {
    if (bundleID.length == 0) return nil;
    if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        @try {
            return [UIImage _applicationIconImageForBundleIdentifier:bundleID format:2 scale:[UIScreen mainScreen].scale];
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"跳转弹窗应用图标查询", &logOnce);
        }
    }
    return nil;
}

#pragma mark - Queueing & Presentation (Main Queue)

- (void)enqueueTestPrompt {
    if (self.isPresenting || self.pendingQueue.count > 0) return;
    AJJumpRequest *req = [[AJJumpRequest alloc] init];
    req.requestID      = [NSUUID UUID].UUIDString;
    req.sourceBundleID = @"com.apple.mobilesafari";
    req.targetBundleID = @"com.apple.AppStore";
    req.urlString      = @"https://apps.apple.com/app/id000000000?test=fuckios-appjump";
    req.jumpKind       = AJJumpKindAppStore;
    req.isTestPrompt   = YES;
    req.timeoutSeconds = [AJConfigStore sharedStore].promptTimeoutSeconds;
    req.timestamp      = [NSDate date].timeIntervalSince1970;

    AJPendingPromptItem *item = [[AJPendingPromptItem alloc] initWithRequest:req completion:nil];
    [self.pendingQueue addObject:item];
    [self presentNextIfNeeded];
}

- (void)discardTestPrompts {
    NSIndexSet *tests = [self.pendingQueue indexesOfObjectsPassingTest:^BOOL(AJPendingPromptItem *item, NSUInteger idx, BOOL *stop) {
        return item.request.isTestPrompt;
    }];
    [self.pendingQueue removeObjectsAtIndexes:tests];
    if (self.activeItem.request.isTestPrompt) {
        AJPromptViewController *vc = (AJPromptViewController *)self.activeWindow.rootViewController;
        [vc cancelTestPrompt];
    }
}

- (void)enqueueRealRequestOnMainQueue:(AJJumpRequest *)request completion:(AJJumpDecisionHandler)completion {
    [self discardTestPrompts];

    AJConfigStore *config = [AJConfigStore sharedStore];
    if (config.autoBlockWhenLocked && [self isDeviceLocked]) {
        NSString *sourceName = [self resolvedAppNameForBundleID:request.sourceBundleID];
        NSString *targetName = [self resolvedAppNameForBundleID:request.targetBundleID];
        [self appendLogWithOutcome:AJLogOutcomeLockedBlocked request:request sourceName:sourceName targetName:targetName];
        completion(NO);
        return;
    }

    // 合并相同“来源 App → 目标 App”的并发请求，避免广告 SDK 短时间弹出多个重叠卡片。
    NSString *key = AJPairRuleKey(request.sourceBundleID, request.targetBundleID);
    if (key) {
        if (self.activeItem && !self.activeItem.request.isTestPrompt && [self.activeItem.coalesceKey isEqualToString:key]) {
            [self.activeItem.completions addObject:completion];
            return;
        }
        for (AJPendingPromptItem *queued in self.pendingQueue) {
            if (!queued.request.isTestPrompt && [queued.coalesceKey isEqualToString:key]) {
                [queued.completions addObject:completion];
                return;
            }
        }
    }

    request.timeoutSeconds = config.promptTimeoutSeconds;
    AJPendingPromptItem *item = [[AJPendingPromptItem alloc] initWithRequest:request completion:completion];
    [self.pendingQueue addObject:item];
    [self presentNextIfNeeded];
}

- (nullable UIWindowScene *)activeWindowScene {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *fallback = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
            if (!fallback) fallback = ws;
        }
        return fallback;
    }
    return nil;
}

- (void)presentNextIfNeeded {
    if (self.isPresenting || self.pendingQueue.count == 0) return;

    AJPendingPromptItem *item = self.pendingQueue.firstObject;
    [self.pendingQueue removeObjectAtIndex:0];
    AJJumpRequest *req = item.request;

    // 排队等待期间配置或锁屏状态可能已变化，出队展示前复检。
    if (!req.isTestPrompt) {
        AJConfigStore *config = [AJConfigStore sharedStore];
        AJDecisionResult latest = [self evaluateRequest:req];
        if (latest != AJDecisionAsk) {
            BOOL allowed = (latest == AJDecisionAllow);
            [self recordImmediateOutcome:(allowed ? AJLogOutcomeAllowed : AJLogOutcomeBlocked) forRequest:req];
            for (AJJumpDecisionHandler handler in [item.completions copy]) handler(allowed);
            [self presentNextIfNeeded];
            return;
        }
        if (config.autoBlockWhenLocked && [self isDeviceLocked]) {
            [self recordImmediateOutcome:AJLogOutcomeLockedBlocked forRequest:req];
            for (AJJumpDecisionHandler handler in [item.completions copy]) handler(NO);
            [self presentNextIfNeeded];
            return;
        }
    }

    self.isPresenting = YES;
    self.activeItem   = item;

    NSString *sourceName = [self resolvedAppNameForBundleID:req.sourceBundleID];
    NSString *targetName = [self resolvedAppNameForBundleID:req.targetBundleID];
    UIImage *sourceIcon  = [self resolvedAppIconForBundleID:req.sourceBundleID];
    UIImage *targetIcon  = [self resolvedAppIconForBundleID:req.targetBundleID];

    @try {
        UIWindowScene *scene = [self activeWindowScene];
        AJPromptWindow *window = scene
            ? [[AJPromptWindow alloc] initWithWindowScene:scene]
            : [[AJPromptWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        window.windowLevel = UIWindowLevelAlert + 505.0;
        window.backgroundColor = [UIColor clearColor];

        __weak typeof(self) weakSelf = self;
        AJPromptViewController *vc = [[AJPromptViewController alloc] initWithRequest:req
                                                                       sourceAppName:sourceName
                                                                       sourceAppIcon:sourceIcon
                                                                       targetAppName:targetName
                                                                       targetAppIcon:targetIcon
                                                                          completion:^(AJPromptDecision decision) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            [self finishActiveItem:item withDecision:decision sourceName:sourceName targetName:targetName];
        }];

        window.rootViewController = vc;
        self.activeWindow = window;
        [window makeKeyAndVisible];
        [vc presentAnimated];
    } @catch (NSException *ex) {
        static dispatch_once_t presentOnce;
        FCLogCompatibilityException(ex, @"跳转弹窗呈现异常", &presentOnce);
        [self finishActiveItem:item withDecision:AJPromptDecisionBlockOnce sourceName:sourceName targetName:targetName];
    }
}

- (void)finishActiveItem:(AJPendingPromptItem *)item
            withDecision:(AJPromptDecision)decision
              sourceName:(NSString *)sourceName
              targetName:(NSString *)targetName {
    self.activeWindow.hidden = YES;
    self.activeWindow.rootViewController = nil;
    if (@available(iOS 13.0, *)) {
        self.activeWindow.windowScene = nil;
    }
    self.activeWindow = nil;
    self.activeItem   = nil;
    self.isPresenting = NO;

    AJJumpRequest *req = item.request;
    BOOL allowed = (decision == AJPromptDecisionAllowOnce || decision == AJPromptDecisionAlwaysAllow);

    if (!req.isTestPrompt) {
        AJConfigStore *config = [AJConfigStore sharedStore];
        if (decision == AJPromptDecisionAlwaysAllow) {
            [config setPairPolicy:AJPolicyAlwaysAllow forSource:req.sourceBundleID target:req.targetBundleID];
        } else if (decision == AJPromptDecisionAlwaysBlock) {
            [config setPairPolicy:AJPolicyAlwaysBlock forSource:req.sourceBundleID target:req.targetBundleID];
        } else if (decision == AJPromptDecisionAllowOnce || decision == AJPromptDecisionBlockOnce) {
            [self.ruleEngine recordTemporaryDecision:decision
                                           forSource:req.sourceBundleID
                                              target:req.targetBundleID
                                                 now:[NSDate date].timeIntervalSince1970
                                         graceWindow:config.onceGraceWindowSeconds];
        }
        [self appendLogWithOutcome:AJLogOutcomeForDecision(decision) request:req sourceName:sourceName targetName:targetName];
    }

    NSArray<AJJumpDecisionHandler> *handlers = [item.completions copy];
    [item.completions removeAllObjects];
    for (AJJumpDecisionHandler handler in handlers) {
        handler(allowed);
    }

    [self presentNextIfNeeded];
}

- (void)appendLogWithOutcome:(AJLogOutcome)outcome
                     request:(AJJumpRequest *)request
                  sourceName:(NSString *)sourceName
                  targetName:(NSString *)targetName {
    if (![AJConfigStore sharedStore].enableLogs) return;
    AJLogEntry *entry = [[AJLogEntry alloc] init];
    entry.sourceBundleID = request.sourceBundleID ?: @"";
    entry.sourceAppName  = sourceName ?: (request.sourceBundleID ?: @"");
    entry.targetBundleID = request.targetBundleID ?: @"";
    entry.targetAppName  = targetName ?: (request.targetBundleID ?: @"");
    entry.urlString      = AJTruncatedURLPreview(request.urlString, 200);
    entry.jumpKind       = request.jumpKind;
    entry.outcome        = outcome;
    entry.timestamp      = [NSDate date].timeIntervalSince1970;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [[AJConfigStore sharedStore] appendLogEntry:entry];
    });
}

@end
