// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCPromptManager.h"
#import "FCPromptViewController.h"
#import "FCSpringBoardHeaders.h"
#import "../Shared/FCTypes.h"
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCIPCProtocol.h"
#import "../Shared/FCCompatibility.h"
#import <notify.h>

@interface FCPromptWindow : UIWindow
@end

@implementation FCPromptWindow

- (BOOL)_canShowWhileLocked {
    return YES;
}

@end

@interface FCPromptManager ()
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) int configNotifyToken;
@property (nonatomic, assign) int requestNotifyToken;
@property (nonatomic, assign) int testRequestNotifyToken;
@property (nonatomic, assign) int testDismissNotifyToken;
@property (nonatomic, assign) int ackPostToken;
@property (nonatomic, assign) int responsePostToken;
@property (nonatomic, assign) int lockStateToken;

@property (nonatomic, strong) NSMutableArray<FCPromptRequest *> *pendingQueue;
@property (nonatomic, copy, nullable) NSString *lastHandledRequestID;
@property (nonatomic, strong, nullable) FCPromptWindow *activeWindow;
@property (nonatomic, strong, nullable) FCPromptRequest *activeRequest;
@property (nonatomic, assign) BOOL isPresenting;
@end

@implementation FCPromptManager

+ (instancetype)sharedManager {
    static FCPromptManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[FCPromptManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _pendingQueue       = [NSMutableArray array];
        _configNotifyToken  = NOTIFY_TOKEN_INVALID;
        _requestNotifyToken = NOTIFY_TOKEN_INVALID;
        _testRequestNotifyToken = NOTIFY_TOKEN_INVALID;
        _testDismissNotifyToken = NOTIFY_TOKEN_INVALID;
        _ackPostToken       = NOTIFY_TOKEN_INVALID;
        _responsePostToken  = NOTIFY_TOKEN_INVALID;
        _lockStateToken     = NOTIFY_TOKEN_INVALID;
    }
    return self;
}

- (void)startListening {
    if (self.started) return;
    self.started = YES;

    [[FCConfigStore sharedStore] reload];

    notify_register_check(FCNotifyPromptAck, &_ackPostToken);
    notify_register_check(FCNotifyPromptResponse, &_responsePostToken);
    notify_register_check("com.apple.springboard.lockstate", &_lockStateToken);

    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(FCNotifyDismissTestPrompt, &_testDismissNotifyToken, dispatch_get_main_queue(), ^(int token) {
        [weakSelf discardTestPrompts];
    });
    notify_register_dispatch(FCNotifyConfigChanged, &_configNotifyToken, dispatch_get_main_queue(), ^(int token) {
        [[FCConfigStore sharedStore] reload];
    });

    notify_register_dispatch(FCNotifyPromptRequest, &_requestNotifyToken, dispatch_get_main_queue(), ^(int token) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self discardTestPrompts];
        uint64_t sequence = 0;
        if (notify_get_state(token, &sequence) != NOTIFY_STATUS_OK) return;
        [self handleIncomingPromptRequest:[FCIPCProtocol readPendingRequestForSequence:sequence] expectedTestPrompt:NO];
    });

    notify_register_dispatch(FCNotifyTestPromptRequest, &_testRequestNotifyToken, dispatch_get_main_queue(), ^(int token) {
        uint64_t sequence = 0;
        if (notify_get_state(token, &sequence) != NOTIFY_STATUS_OK) return;
        FCPromptRequest *request = [FCIPCProtocol readPendingTestRequestForSequence:sequence];
        [weakSelf handleIncomingPromptRequest:request expectedTestPrompt:YES];
    });
}

#pragma mark - Lock State & App Metadata Resolution

- (BOOL)isDeviceLocked {
    Class lsmCls = NSClassFromString(@"SBLockScreenManager");
    if (lsmCls) {
        FCSBLockScreenManager *mgr = nil;
        if ([lsmCls respondsToSelector:@selector(sharedInstanceIfExists)]) {
            mgr = [lsmCls sharedInstanceIfExists];
        } else if ([lsmCls respondsToSelector:@selector(sharedInstance)]) {
            mgr = [lsmCls sharedInstance];
        }
        if (mgr && [mgr respondsToSelector:@selector(isUILocked)]) {
            return mgr.isUILocked;
        }
    }
    if (self.lockStateToken != NOTIFY_TOKEN_INVALID) {
        uint64_t state = 0;
        if (notify_get_state(self.lockStateToken, &state) == NOTIFY_STATUS_OK) {
            return (state != 0);
        }
    }
    return NO;
}

- (NSString *)resolvedAppNameForRequest:(FCPromptRequest *)req {
    if (req.bundleID.length > 0) {
        Class proxyCls = NSClassFromString(@"LSApplicationProxy");
        if (proxyCls && [proxyCls respondsToSelector:@selector(applicationProxyForIdentifier:)]) {
            @try {
                FCLSApplicationProxy *proxy = [proxyCls applicationProxyForIdentifier:req.bundleID];
                NSString *loc = [proxy respondsToSelector:@selector(localizedName)] ? proxy.localizedName : nil;
                if (loc.length > 0) return loc;
                NSString *item = [proxy respondsToSelector:@selector(itemName)] ? proxy.itemName : nil;
                if (item.length > 0) return item;
            } @catch (NSException *ex) {
                static dispatch_once_t logOnce;
                FCLogCompatibilityException(ex, @"弹窗应用名称查询", &logOnce);
                // Fallback below
            }
        }
    }
    if (req.fallbackAppName.length > 0) return req.fallbackAppName;
    return req.bundleID.length > 0 ? req.bundleID : @"未知应用";
}

- (nullable UIImage *)resolvedAppIconForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return nil;
    if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        @try {
            CGFloat scale = [UIScreen mainScreen].scale;
            return [UIImage _applicationIconImageForBundleIdentifier:bundleID format:2 scale:scale];
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"弹窗应用图标查询", &logOnce);
            return nil;
        }
    }
    return nil;
}

#pragma mark - IPC Handling & Window Presentation

- (void)sendAckForRequest:(FCPromptRequest *)req {
    if (req.isTestPrompt) return;
    if (self.ackPostToken != NOTIFY_TOKEN_INVALID) {
        notify_set_state(self.ackPostToken, req.requestSeq);
    }
    notify_post(FCNotifyPromptAck);
}

- (void)sendResponse:(FCPromptDecision)decision forRequest:(FCPromptRequest *)req appName:(NSString *)appName {
    if (!req.isTestPrompt) {
        FCPromptResponse *resp = [[FCPromptResponse alloc] init];
        resp.requestSeq = req.requestSeq;
        resp.requestID  = req.requestID;
        resp.decision   = decision;
        [FCIPCProtocol writePendingResponse:resp];

        if (self.responsePostToken != NOTIFY_TOKEN_INVALID) {
            uint64_t packed = [FCIPCProtocol packResponseStateWithSeq:req.requestSeq decision:decision];
            notify_set_state(self.responsePostToken, packed);
        }
        notify_post(FCNotifyPromptResponse);

        // Log the interactive prompt outcome with full localized app display name
        FCLogOutcome outcome = FCLogOutcomeForPromptDecision(decision, FCLogOutcomeBlocked);
        FCLogEntry *entry = [[FCLogEntry alloc] init];
        entry.bundleID  = req.bundleID;
        entry.appName   = appName;
        entry.operation = req.operation;
        entry.outcome   = outcome;
        entry.dataType  = req.dataType;
        entry.preview   = req.preview;
        entry.timestamp = [[NSDate date] timeIntervalSince1970];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [[FCConfigStore sharedStore] appendLogEntry:entry];
        });
    }
}

/** 真实通知到达时先移除测试，即使请求读取失败也不让测试冒充真实弹窗。 */
- (void)discardTestPrompts {
    NSIndexSet *tests = [self.pendingQueue indexesOfObjectsPassingTest:^BOOL(FCPromptRequest *request, NSUInteger index, BOOL *stop) {
        return request.isTestPrompt;
    }];
    [self.pendingQueue removeObjectsAtIndexes:tests];
    if (self.activeRequest.isTestPrompt) {
        FCPromptViewController *controller = (FCPromptViewController *)self.activeWindow.rootViewController;
        self.activeRequest = nil;
        [controller cancelTestPrompt];
    }
}

- (void)handleIncomingPromptRequest:(FCPromptRequest *)req expectedTestPrompt:(BOOL)isTestPrompt {
    if (!req || req.requestID.length == 0 || req.isTestPrompt != isTestPrompt) return;
    if (isTestPrompt && (self.isPresenting || self.pendingQueue.count > 0)) return;
    if ([self.lastHandledRequestID isEqualToString:req.requestID]) {
        return;
    }
    self.lastHandledRequestID = req.requestID;
    if (!isTestPrompt) [self discardTestPrompts];

    // Immediately ACK so pasted knows SpringBoard UI is alive and handling this prompt
    [self sendAckForRequest:req];

    // If device is locked and autoBlockWhenLocked is ON, silently block non-test requests
    if (!req.isTestPrompt && [FCConfigStore sharedStore].autoBlockWhenLocked && [self isDeviceLocked]) {
        NSString *appName = [self resolvedAppNameForRequest:req];
        [self sendResponse:FCPromptDecisionLockedBlock forRequest:req appName:appName];
        return;
    }

    [self.pendingQueue addObject:req];
    [self presentNextIfNeeded];
}

- (nullable UIWindowScene *)activeWindowScene {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *fallback = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState == UISceneActivationStateForegroundActive) {
                return ws;
            }
            if (!fallback) {
                fallback = ws;
            }
        }
        return fallback;
    }
    return nil;
}

- (void)presentNextIfNeeded {
    if (self.isPresenting || self.pendingQueue.count == 0) {
        return;
    }

    FCPromptRequest *req = self.pendingQueue.firstObject;
    [self.pendingQueue removeObjectAtIndex:0];
    self.isPresenting = YES;
    self.activeRequest = req;

    NSString *appName = [self resolvedAppNameForRequest:req];
    UIImage *appIcon  = [self resolvedAppIconForBundleID:req.bundleID];

    FCPromptWindow *window = nil;
    UIWindowScene *scene = [self activeWindowScene];
    if (scene) {
        window = [[FCPromptWindow alloc] initWithWindowScene:scene];
    } else {
        window = [[FCPromptWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }
    window.windowLevel = UIWindowLevelAlert + 500.0;
    window.backgroundColor = [UIColor clearColor];

    __weak typeof(self) weakSelf = self;
    FCPromptViewController *vc = [[FCPromptViewController alloc] initWithRequest:req
                                                                         appName:appName
                                                                         appIcon:appIcon
                                                                      completion:^(FCPromptDecision decision) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;

        self.activeWindow.hidden = YES;
        self.activeWindow.rootViewController = nil;
        self.activeWindow = nil;
        self.activeRequest = nil;
        self.isPresenting = NO;

        [self sendResponse:decision forRequest:req appName:appName];
        [self presentNextIfNeeded];
    }];

    window.rootViewController = vc;
    self.activeWindow = window;
    [window makeKeyAndVisible];
    [vc presentAnimated];
}

@end
