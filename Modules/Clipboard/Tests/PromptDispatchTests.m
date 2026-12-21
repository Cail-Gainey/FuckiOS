// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "PromptDispatchFixture.h"
#import "PreferencesShim.h"
#import "NotifyShim.h"

static NSUInteger ackCount;
static uint64_t ackSequence;

/** 当前测试仅模拟 ACK；完整元数据传输由独立通知状态替身验证。 */
uint32_t FCTestNotifyGetState(int token, uint64_t *state) {
    *state = ackSequence;
    return NOTIFY_STATUS_OK;
}

uint32_t FCTestNotifySetState(int token, uint64_t state) {
    ackCount += 1;
    ackSequence = state;
    return NOTIFY_STATUS_OK;
}

@implementation FCPromptWindow
@end
@implementation FCPromptViewController
- (void)cancelTestPrompt { self.cancelCount += 1; }
@end

/** 提供受控的窗口和锁屏依赖，不代替被测的接收、ACK 与队列业务。 */
@implementation FCPromptManager (FCTestPresentation)
- (BOOL)isDeviceLocked { return self.locked; }
- (NSString *)resolvedAppNameForRequest:(FCPromptRequest *)request { return request.bundleID; }
- (void)sendResponse:(FCPromptDecision)decision forRequest:(FCPromptRequest *)request appName:(NSString *)appName {
    self.responseCount += 1;
    self.lastDecision = decision;
}
- (void)presentNextIfNeeded { self.presentationCount += 1; }
@end

/** 每个场景使用独立的管理器和 ACK 计数。 */
static FCPromptManager *FCNewManager(void) {
    ackCount = 0;
    ackSequence = 0;
    FCPromptManager *manager = [[FCPromptManager alloc] init];
    manager.pendingQueue = [NSMutableArray array];
    manager.ackPostToken = 1;
    return manager;
}

/** 构造明确的真实/测试请求，保留实际应用身份字段。 */
static FCPromptRequest *FCRequest(BOOL isTest, NSString *identifier) {
    FCPromptRequest *request = [[FCPromptRequest alloc] init];
    request.requestID = identifier;
    request.requestSeq = 123;
    request.bundleID = isTest ? @"com.apple.mobilesafari" : @"com.example.real-app";
    request.preview = isTest ? @"fixed test" : @"real clipboard";
    request.isTestPrompt = isTest;
    return request;
}

/** 在请求类型、身份或路由发生变化时立即失败。 */
static void FCCheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

int main(void) {
    @autoreleasepool {
        FCTestResetPreferences();
        FCPromptManager *manager = FCNewManager();
        [manager handleIncomingPromptRequest:FCRequest(YES, @"old-test") expectedTestPrompt:NO];
        FCCheck(manager.pendingQueue.count == 0 && ackCount == 0, @"Real channel rejects test payload before ACK");
        [manager handleIncomingPromptRequest:FCRequest(NO, @"wrong-channel") expectedTestPrompt:YES];
        FCCheck(manager.pendingQueue.count == 0 && ackCount == 0, @"Test channel rejects real payload");

        FCPromptRequest *real = FCRequest(NO, @"real");
        [manager handleIncomingPromptRequest:real expectedTestPrompt:NO];
        FCCheck(manager.pendingQueue.firstObject == real && !manager.pendingQueue.firstObject.isTestPrompt &&
                [manager.pendingQueue.firstObject.bundleID isEqualToString:@"com.example.real-app"] &&
                ackCount == 1 && ackSequence == 123, @"Real request keeps its identity and receives its own ACK");

        manager = FCNewManager();
        manager.isPresenting = YES;
        manager.activeRequest = FCRequest(YES, @"active-test");
        manager.activeWindow = [[FCPromptWindow alloc] init];
        FCPromptViewController *controller = [[FCPromptViewController alloc] init];
        manager.activeWindow.rootViewController = controller;
        [manager.pendingQueue addObject:FCRequest(YES, @"queued-test")];
        [manager handleIncomingPromptRequest:real expectedTestPrompt:NO];
        FCCheck(manager.pendingQueue.count == 1 && manager.pendingQueue.firstObject == real && controller.cancelCount == 1,
                @"Real request removes queued tests and cancels the active test");

        manager = FCNewManager();
        manager.isPresenting = YES;
        manager.activeRequest = FCRequest(YES, @"test-before-unreadable-request");
        manager.activeWindow = [[FCPromptWindow alloc] init];
        controller = [[FCPromptViewController alloc] init];
        manager.activeWindow.rootViewController = controller;
        [manager.pendingQueue addObject:FCRequest(YES, @"queued-test")];
        [manager discardTestPrompts];
        [manager handleIncomingPromptRequest:nil expectedTestPrompt:NO];
        FCCheck(manager.pendingQueue.count == 0 && manager.activeRequest == nil && controller.cancelCount == 1 && ackCount == 0,
                @"Unreadable real notification still discards test prompts without a false ACK");

        manager = FCNewManager();
        manager.isPresenting = YES;
        manager.activeRequest = real;
        [manager handleIncomingPromptRequest:FCRequest(YES, @"late-test") expectedTestPrompt:YES];
        FCCheck(manager.pendingQueue.count == 0 && manager.presentationCount == 0 && ackCount == 0,
                @"Late test cannot queue behind an active real prompt");
        [manager.pendingQueue addObject:real];
        [manager discardTestPrompts];
        FCCheck(manager.activeRequest == real && manager.pendingQueue.firstObject == real && ackCount == 0,
                @"Test dismissal never cancels or responds to a real prompt");

        manager = FCNewManager();
        FCPromptRequest *test = FCRequest(YES, @"manual-test");
        [manager handleIncomingPromptRequest:test expectedTestPrompt:YES];
        [manager handleIncomingPromptRequest:test expectedTestPrompt:YES];
        FCCheck(manager.pendingQueue.count == 1 && manager.pendingQueue.firstObject == test && ackCount == 0,
                @"Manual test shows once and never ACKs a real request");

        manager = FCNewManager();
        manager.locked = YES;
        [manager handleIncomingPromptRequest:real expectedTestPrompt:NO];
        FCCheck(ackCount == 1 && manager.responseCount == 1 && manager.lastDecision == FCPromptDecisionLockedBlock &&
                manager.pendingQueue.count == 0, @"Locked real request preserves the blocking rule");
        puts("PASS: production prompt dispatch rejects wrong types; real requests keep identity and preempt tests");
    }
    return 0;
}
