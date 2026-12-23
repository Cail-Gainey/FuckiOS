// 验证生产探测动作唤起 pasted、保持请求状态、重试漏收通知并正确报告超时。
#import "ProbeDispatchFixture.h"
#import "PreferencesShim.h"

static NSMutableDictionary<NSNumber *, NSDictionary *> *registrations;
static NSMutableDictionary<NSString *, NSNumber *> *states;
static NSMutableArray<FCPromptRequest *> *deliveredRequests;
static int nextToken;
static BOOL daemonAwake;
static BOOL wakeAllowed;
static BOOL stateSurvivedWake;
static NSUInteger wakeCount;
static NSUInteger droppedRequests;
static NSUInteger daemonRequests;

uint32_t FCProbeRegisterCheck(const char *name, int *token) {
    @synchronized(registrations) {
        *token = ++nextToken;
        registrations[@(*token)] = @{@"name": [NSString stringWithUTF8String:name]};
    }
    return NOTIFY_STATUS_OK;
}
uint32_t FCProbeRegisterDispatch(const char *name, int *token, dispatch_queue_t queue, void (^callback)(int)) {
    FCProbeRegisterCheck(name, token);
    @synchronized(registrations) {
        registrations[@(*token)] = @{@"name": [NSString stringWithUTF8String:name], @"callback": [callback copy]};
    }
    return NOTIFY_STATUS_OK;
}
uint32_t FCProbeCancel(int token) {
    @synchronized(registrations) {
        NSString *name = registrations[@(token)][@"name"];
        [registrations removeObjectForKey:@(token)];
        if (name) {
            BOOL retained = NO;
            for (NSDictionary *entry in registrations.allValues) retained |= [entry[@"name"] isEqual:name];
            if (!retained) [states removeObjectForKey:name];
        }
    }
    return NOTIFY_STATUS_OK;
}
uint32_t FCProbeGetState(int token, uint64_t *state) {
    @synchronized(registrations) {
        NSString *name = registrations[@(token)][@"name"];
        if (!name) return NOTIFY_STATUS_INVALID_TOKEN;
        *state = [states[name] unsignedLongLongValue];
    }
    return NOTIFY_STATUS_OK;
}
uint32_t FCProbeSetState(int token, uint64_t state) {
    @synchronized(registrations) {
        NSString *name = registrations[@(token)][@"name"];
        if (!name) return NOTIFY_STATUS_INVALID_TOKEN;
        states[name] = @(state);
    }
    return NOTIFY_STATUS_OK;
}
uint32_t FCProbePost(const char *rawName) {
    NSString *name = [NSString stringWithUTF8String:rawName];
    if ([name isEqualToString:@(FCNotifyDaemonProbeRequest)] && daemonAwake) {
        daemonRequests++;
        if (droppedRequests) { droppedRequests--; return NOTIFY_STATUS_OK; }
        @synchronized(registrations) {
            uint64_t sequence = [states[name] unsignedLongLongValue];
            if (!sequence) return NOTIFY_STATUS_OK;
            NSString *response = @(FCNotifyDaemonProbeResponse);
            states[response] = @((sequence << 8) | FCDaemonProbeAlive | FCDaemonProbeHooksInstalled | FCDaemonProbePayloadReadable);
            [registrations enumerateKeysAndObjectsUsingBlock:^(NSNumber *token, NSDictionary *entry, BOOL *stop) {
                if (![entry[@"name"] isEqual:response]) return;
                void (^callback)(int) = entry[@"callback"];
                if (callback) dispatch_async(dispatch_get_main_queue(), ^{ callback(token.intValue); });
            }];
        }
    } else if ([name isEqualToString:@(FCNotifyTestPromptRequest)]) {
        [deliveredRequests addObject:[FCIPCProtocol readPendingTestRequest]];
    }
    return NOTIFY_STATUS_OK;
}

@implementation UIApplication
+ (instancetype)sharedApplication { static UIApplication *app; if (!app) app = [self new]; return app; }
@end
@implementation UIPasteboard
+ (instancetype)generalPasteboard { static UIPasteboard *pasteboard; if (!pasteboard) pasteboard = [self new]; return pasteboard; }
- (BOOL)hasStrings {
    @synchronized(registrations) {
        wakeCount++;
        stateSurvivedWake = [states[@(FCNotifyDaemonProbeRequest)] unsignedLongLongValue] != 0;
        if (wakeAllowed) {
            daemonAwake = YES;
            int subscriber = NOTIFY_TOKEN_INVALID;
            FCProbeRegisterCheck(FCNotifyDaemonProbeRequest, &subscriber);
        }
    }
    return NO;
}
@end

/** 为每个场景建立独立通知状态，保留真实 GCD 排队与超时行为。 */
static FCRootListController *FCNewProbeController(BOOL canWake, NSUInteger drops) {
    FCTestResetPreferences();
    registrations = [NSMutableDictionary dictionary];
    states = [NSMutableDictionary dictionary];
    deliveredRequests = [NSMutableArray array];
    daemonAwake = NO;
    wakeAllowed = canWake;
    stateSurvivedWake = NO;
    wakeCount = 0;
    daemonRequests = 0;
    droppedRequests = drops;
    UIApplication.sharedApplication.applicationState = UIApplicationStateActive;
    FCRootListController *controller = [FCRootListController new];
    controller.testContextActive = YES;
    return controller;
}

/** 运行主队列直到生产动作投递测试弹窗，不依赖精确毫秒时序。 */
static BOOL FCWaitForProbe(void) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!deliveredRequests.count && deadline.timeIntervalSinceNow > 0) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
    }
    return deliveredRequests.count > 0;
}

/** 探测行为出错时立即终止，防止界面测试掩盖实际服务连接失败。 */
static void FCCheck(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}

int main(void) {
    @autoreleasepool {
        FCRootListController *controller = FCNewProbeController(YES, 0);
        [controller triggerTestPopup];
        FCCheck(FCWaitForProbe(), "probe action eventually posts the UI test");
        FCCheck(wakeCount == 1 && stateSurvivedWake, "probe wakes pasted while retaining the request state");
        FCCheck([deliveredRequests.lastObject.preview containsString:@"实际拦截服务和请求通信均已连接"],
                "late-starting daemon reports connected instead of a false timeout");
        FCCheck(FCTestStoredPreference(FCConfigPrefKey) == nil, "probe never changes clipboard policies");

        controller = FCNewProbeController(YES, 1);
        [controller triggerTestPopup];
        FCCheck(FCWaitForProbe() && daemonRequests == 2, "one dropped request is recovered by a bounded retry");
        FCCheck([deliveredRequests.lastObject.preview containsString:@"实际拦截服务和请求通信均已连接"],
                "retried request preserves the current probe sequence");

        controller = FCNewProbeController(NO, 0);
        [controller triggerTestPopup];
        FCCheck(FCWaitForProbe(), "unavailable daemon does not hang the UI test");
        FCCheck([deliveredRequests.lastObject.preview containsString:@"实际拦截服务未回应"],
                "real connection failure remains visible");
        FCCheck(registrations.count == 0, "timeout cancels all probe and test request tokens");
        puts("PASS: production probe wakes pasted, keeps state alive, retries once, reports genuine timeout");
    }
    return 0;
}
