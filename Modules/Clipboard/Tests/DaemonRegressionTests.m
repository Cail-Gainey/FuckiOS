// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCIPCProtocol.h"
#import "../Daemon/FCDaemonIPC.h"
#import "../Daemon/FCBlockHelper.h"
#import "NotifyShim.h"
#import "PreferencesShim.h"

static uint64_t notificationState;
static uint64_t postedNotificationState;
static NSUInteger responseReads;
static FCPromptResponse *fallbackResponse;
static FCConfigStore *testStore;

uint32_t FCTestNotifyGetState(int token, uint64_t *state) {
    *state = notificationState;
    return NOTIFY_STATUS_OK;
}

uint32_t FCTestNotifySetState(int token, uint64_t state) {
    postedNotificationState = state;
    return NOTIFY_STATUS_OK;
}

/** 用内存策略验证 daemon，避免改写用户的剪贴板规则。 */
@interface FCTestConfigStore : FCConfigStore
@property (nonatomic, assign) FCPolicy testPolicy;
@property (nonatomic, strong) dispatch_semaphore_t policyChanged;
@end

@implementation FCTestConfigStore
- (BOOL)enabled { return YES; }
- (BOOL)enableLogs { return NO; }
- (NSInteger)onceGraceWindowSeconds { return 3; }
- (BOOL)allowAuthenticatedPaste { return NO; }
- (BOOL)shouldIgnoreBundleID:(NSString *)bundleID isApplication:(BOOL)isApp {
    return [super shouldIgnoreBundleID:bundleID isApplication:isApp];
}
- (FCPolicy)effectivePolicyForBundleID:(NSString *)bundleID operation:(FCOperationType)operation {
    return self.testPolicy;
}
- (void)setPolicy:(FCPolicy)policy forBundleID:(NSString *)bundleID operation:(FCOperationType)operation {
    self.testPolicy = policy;
    if (self.policyChanged) dispatch_semaphore_signal(self.policyChanged);
}
@end

@interface FCDaemonIPC (FCTestPrivate)
- (void)registerDarwinObservers;
- (void)handlePromptResponseNotification:(int)token;
- (void)handleProbeNotification:(int)token;
- (FCPromptDecision)sendPromptAndWaitForBundleID:(NSString *)bundleID
                              fallbackAppName:(NSString *)fallbackAppName
                                    operation:(FCOperationType)operation
                                     dataType:(NSString *)dataType
                                      preview:(NSString *)preview
                         handledBySpringBoard:(BOOL *)handled;
@end

/** 控制弹窗结束时机，使并发合并测试不依赖系统 UI。 */
@interface FCTestDaemonIPC : FCDaemonIPC
@property (nonatomic, strong) dispatch_semaphore_t promptStarted;
@property (nonatomic, strong) dispatch_semaphore_t promptRelease;
@property (nonatomic, assign) NSUInteger promptCount;
@property (nonatomic, assign) FCPromptDecision nextDecision;
@end

@implementation FCTestDaemonIPC
- (void)registerDarwinObservers {}
- (FCPromptDecision)sendPromptAndWaitForBundleID:(NSString *)bundleID
                              fallbackAppName:(NSString *)fallbackAppName
                                    operation:(FCOperationType)operation
                                     dataType:(NSString *)dataType
                                      preview:(NSString *)preview
                         handledBySpringBoard:(BOOL *)handled {
    self.promptCount += 1;
    dispatch_semaphore_signal(self.promptStarted);
    dispatch_semaphore_wait(self.promptRelease, DISPATCH_TIME_FOREVER);
    *handled = YES;
    return self.nextDecision;
}
@end

/** 在行为契约发生变化时立即失败。 */
static void FCCheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

/** 使用真实策略评估器验证剪贴板读取流程。 */
static void FCEvaluate(FCDaemonIPC *ipc, FCDecisionCallback callback) {
    [ipc evaluateOperation:FCOperationRead bundleID:@"com.example.test"
          fallbackAppName:@"Test" isApplication:YES pasteboardUUID:@"clipboard-1" itemIndex:0
                 dataType:@"public.plain-text" preview:nil isAuthenticated:NO completion:callback];
}

int main(void) {
    @autoreleasepool {
        FCTestResetPreferences();
        testStore = [[FCTestConfigStore alloc] init];
        method_setImplementation(class_getClassMethod(FCConfigStore.class, @selector(sharedStore)),
                                 imp_implementationWithBlock(^id(id cls) { return testStore; }));
        method_setImplementation(class_getClassMethod(FCIPCProtocol.class, @selector(readPendingResponse)),
                                 imp_implementationWithBlock(^id(id cls) {
            responseReads += 1;
            return fallbackResponse;
        }));

        FCTestDaemonIPC *ipc = [[FCTestDaemonIPC alloc] init];
        [ipc setValue:@42 forKey:@"activeRequestSeq"];
        [ipc setValue:@"request-42" forKey:@"activeRequestID"];
        notificationState = [FCIPCProtocol packResponseStateWithSeq:42 decision:FCPromptDecisionAllowOnce];
        [ipc handlePromptResponseNotification:1];
        FCCheck([[ipc valueForKey:@"activeRequestResolved"] boolValue], @"Packed response resolves request");
        FCCheck([[ipc valueForKey:@"activeRequestDecision"] integerValue] == FCPromptDecisionAllowOnce,
                @"Packed response keeps allow decision");
        FCCheck(responseReads == 1, @"Original response path reads preferences");

        [ipc handlePromptResponseNotification:1];
        FCCheck(responseReads == 2, @"Original duplicate response also reads preferences");

        [ipc setValue:@NO forKey:@"activeRequestResolved"];
        notificationState = [FCIPCProtocol packResponseStateWithSeq:41 decision:FCPromptDecisionAlwaysAllow];
        [ipc handlePromptResponseNotification:1];
        FCCheck(![[ipc valueForKey:@"activeRequestResolved"] boolValue], @"Stale response cannot authorize request");
        FCCheck(responseReads == 3, @"Stale state consults preferences fallback");

        fallbackResponse = [[FCPromptResponse alloc] init];
        fallbackResponse.requestID = @"request-42";
        fallbackResponse.requestSeq = 42;
        fallbackResponse.decision = FCPromptDecisionBlockOnce;
        notificationState = 0;
        [ipc handlePromptResponseNotification:1];
        FCCheck([[ipc valueForKey:@"activeRequestDecision"] integerValue] == FCPromptDecisionBlockOnce,
                @"Missing state uses the matching fallback response");

        ipc = [[FCTestDaemonIPC alloc] init];
        ipc.promptStarted = dispatch_semaphore_create(0);
        ipc.promptRelease = dispatch_semaphore_create(0);
        ipc.nextDecision = FCPromptDecisionAllowOnce;
        dispatch_semaphore_t completed = dispatch_semaphore_create(0);
        for (NSUInteger i = 0; i < 100; i++) {
            FCEvaluate(ipc, ^(BOOL allowed, FCLogOutcome outcome) {
                FCCheck(allowed && outcome == FCLogOutcomeAllowedOnce, @"All coalesced requests receive the decision");
                dispatch_semaphore_signal(completed);
            });
        }
        FCCheck(dispatch_semaphore_wait(ipc.promptStarted, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0,
                @"Prompt starts without blocking the caller");
        dispatch_semaphore_signal(ipc.promptRelease);
        for (NSUInteger i = 0; i < 100; i++) {
            FCCheck(dispatch_semaphore_wait(completed, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0,
                    @"Each coalesced completion is delivered");
        }
        FCCheck(ipc.promptCount == 1, @"100 clipboard subqueries produce one prompt");
        __block BOOL graceAllowed = NO;
        FCEvaluate(ipc, ^(BOOL allowed, FCLogOutcome outcome) { graceAllowed = allowed; });
        FCCheck(graceAllowed && ipc.promptCount == 1, @"Grace window prevents a second prompt");

        NSArray<NSNumber *> *decisions = @[@1, @2, @3, @4, @5, @6, @255];
        NSArray<NSNumber *> *outcomes = @[@(FCLogOutcomeAllowedOnce), @(FCLogOutcomeBlockedOnce),
            @(FCLogOutcomeAllowedAlways), @(FCLogOutcomeBlockedAlways), @(FCLogOutcomeBlockedTimeout),
            @(FCLogOutcomeBlockedLocked), @(FCLogOutcomeBlockedTimeout)];
        for (NSUInteger i = 0; i < decisions.count; i++) {
            ((FCTestConfigStore *)testStore).testPolicy = FCPolicyAsk;
            ipc = [[FCTestDaemonIPC alloc] init];
            ipc.promptStarted = dispatch_semaphore_create(0);
            ipc.promptRelease = dispatch_semaphore_create(0);
            dispatch_semaphore_signal(ipc.promptRelease);
            ipc.nextDecision = (FCPromptDecision)decisions[i].integerValue;
            dispatch_semaphore_t decisionCompleted = dispatch_semaphore_create(0);
            FCEvaluate(ipc, ^(BOOL allowed, FCLogOutcome outcome) {
                FCCheck(outcome == outcomes[i].integerValue && allowed == (i == 0 || i == 2),
                        @"Each prompt decision preserves allowance and log outcome");
                dispatch_semaphore_signal(decisionCompleted);
            });
            FCCheck(dispatch_semaphore_wait(decisionCompleted, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0,
                    @"Each prompt decision completes");
            FCPolicy expectedPolicy = (i == 2) ? FCPolicyAlwaysAllow : (i == 3) ? FCPolicyAlwaysBlock : FCPolicyAsk;
            FCCheck(((FCTestConfigStore *)testStore).testPolicy == expectedPolicy, @"Only persistent decisions update policy");
        }

        for (NSUInteger i = 0; i < 2; i++) {
            FCTestConfigStore *store = (FCTestConfigStore *)testStore;
            store.testPolicy = i == 0 ? FCPolicyAllowOnce : FCPolicyBlockOnce;
            store.policyChanged = dispatch_semaphore_create(0);
            ipc = [[FCTestDaemonIPC alloc] init];
            __block BOOL onceCompleted = NO;
            FCEvaluate(ipc, ^(BOOL allowed, FCLogOutcome outcome) {
                onceCompleted = YES;
                FCCheck(allowed == (i == 0) && outcome == (i == 0 ? FCLogOutcomeAllowedOnce : FCLogOutcomeBlockedOnce),
                        @"Stored one-shot rules return the correct decision");
            });
            FCCheck(onceCompleted && ipc.promptCount == 0, @"Stored one-shot rules complete synchronously");
            FCCheck(dispatch_semaphore_wait(store.policyChanged, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0,
                    @"One-shot rule asynchronously reverts");
            FCCheck(store.testPolicy == FCPolicyAsk, @"One-shot rule reverts to Ask");
            __block BOOL graceCompleted = NO;
            FCEvaluate(ipc, ^(BOOL allowed, FCLogOutcome outcome) {
                graceCompleted = YES;
                FCCheck(allowed == (i == 0), @"One-shot grace preserves the decision");
            });
            FCCheck(graceCompleted && ipc.promptCount == 0, @"One-shot grace does not prompt");
            store.policyChanged = nil;
        }

        for (NSUInteger i = 0; i < 2; i++) {
            ((FCTestConfigStore *)testStore).testPolicy = i == 0 ? FCPolicyAlwaysAllow : FCPolicyAlwaysBlock;
            ipc = [[FCTestDaemonIPC alloc] init];
            __block BOOL persistentCompleted = NO;
            FCEvaluate(ipc, ^(BOOL allowed, FCLogOutcome outcome) {
                persistentCompleted = YES;
                FCCheck(allowed == (i == 0) && outcome == (i == 0 ? FCLogOutcomeAllowedAlways : FCLogOutcomeBlockedAlways),
                        @"Persistent rules return the correct decision");
            });
            FCCheck(persistentCompleted && ipc.promptCount == 0, @"Persistent rules complete without a prompt");
        }

        __block BOOL denialDelivered = NO;
        [FCBlockHelper invokeDeniedCompletionBlock:^(id data, id url, NSError *error) {
            denialDelivered = (data == nil && url == nil && error.code == 11);
        } fallbackKind:FCBlockFallbackReadItem description:@"Blocked"];
        FCCheck(denialDelivered, @"Denied read delivers the expected empty payload and error");
        __block BOOL metadataDenialDelivered = NO;
        [FCBlockHelper invokeDeniedCompletionBlock:^(id data, id url, id metadata, NSError *error) {
            metadataDenialDelivered = (data == nil && url == nil && metadata == nil && error.code == 11);
        } fallbackKind:FCBlockFallbackReadItem description:@"Blocked"];
        FCCheck(metadataDenialDelivered, @"iOS 16 read reply preserves its metadata argument and trailing error");

        FCTestConfigStore *serviceStore = (FCTestConfigStore *)testStore;
        serviceStore.filterSystemServices = YES;
        serviceStore.ignoreSystemDaemons = NO;
        for (NSNumber *decision in @[@(FCPromptDecisionAllowOnce), @(FCPromptDecisionBlockOnce),
                                    @(FCPromptDecisionAlwaysAllow), @(FCPromptDecisionAlwaysBlock)]) {
            serviceStore.testPolicy = FCPolicyAsk;
            ipc = [[FCTestDaemonIPC alloc] init];
            ipc.promptStarted = dispatch_semaphore_create(0);
            ipc.promptRelease = dispatch_semaphore_create(0);
            ipc.nextDecision = (FCPromptDecision)decision.integerValue;
            dispatch_semaphore_signal(ipc.promptRelease);
            dispatch_semaphore_t appCompleted = dispatch_semaphore_create(0);
            FCEvaluate(ipc, ^(BOOL allowed, FCLogOutcome outcome) { dispatch_semaphore_signal(appCompleted); });
            FCCheck(dispatch_semaphore_wait(appCompleted, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0,
                    @"Application decision completes before system requests");
            for (NSString *identifier in @[@"com.apple.suggestd", @"com.apple.duetexpertd"]) {
                for (NSNumber *operation in @[@(FCOperationRead), @(FCOperationWrite)]) {
                    __block BOOL serviceCompleted = NO;
                    [ipc evaluateOperation:(FCOperationType)operation.integerValue bundleID:identifier
                          fallbackAppName:identifier.pathExtension isApplication:YES pasteboardUUID:nil itemIndex:0 dataType:nil preview:nil
                          isAuthenticated:NO completion:^(BOOL allowed, FCLogOutcome outcome) {
                        serviceCompleted = YES;
                        FCCheck(allowed && outcome == FCLogOutcomeAllowed, @"System service is allowed after either app decision");
                    }];
                    FCCheck(serviceCompleted && ipc.promptCount == 1, @"System service does not create a second prompt");
                }
            }
            serviceStore.testPolicy = FCPolicyAlwaysBlock;
            __block BOOL normalCompleted = NO;
            [ipc evaluateOperation:FCOperationRead bundleID:@"com.example.suggestd" fallbackAppName:@"suggestd"
                  isApplication:YES pasteboardUUID:nil itemIndex:0 dataType:nil preview:nil isAuthenticated:NO completion:^(BOOL allowed, FCLogOutcome outcome) {
                normalCompleted = YES;
                FCCheck(!allowed && outcome == FCLogOutcomeBlockedAlways, @"Ordinary app remains blocked by its policy");
            }];
            FCCheck(normalCompleted, @"Ordinary app policy is evaluated normally");
        }
        serviceStore.filterSystemServices = NO;

        ipc = [[FCTestDaemonIPC alloc] init];
        [ipc setInstalledHookCount:2];
        [ipc setValue:@1 forKey:@"probePostToken"];
        FCPromptRequest *testRequest = [[FCPromptRequest alloc] init];
        testRequest.requestID = @"probe"; testRequest.requestSeq = 123;
        testRequest.bundleID = @"app"; testRequest.isTestPrompt = YES;
        [FCIPCProtocol writePendingTestRequest:testRequest];
        notificationState = 123;
        [ipc handleProbeNotification:1];
        FCCheck((postedNotificationState >> 8) == 123 && (postedNotificationState & 0xFF) ==
                (FCDaemonProbeAlive | FCDaemonProbeHooksInstalled | FCDaemonProbePayloadReadable),
                @"Probe confirms daemon, installed hooks and readable request");
        notificationState = 124;
        [ipc handleProbeNotification:1];
        FCCheck((postedNotificationState & FCDaemonProbePayloadReadable) == 0,
                @"Stale payload cannot report successful communication");
        ipc = [[FCTestDaemonIPC alloc] init];
        [ipc setValue:@1 forKey:@"probePostToken"];
        notificationState = 123;
        [ipc handleProbeNotification:1];
        FCCheck((postedNotificationState & FCDaemonProbeHooksInstalled) == 0,
                @"Loaded daemon without hooks cannot report interception ready");
        notificationState = 0;
        postedNotificationState = UINT64_MAX;
        [ipc handleProbeNotification:1];
        FCCheck(postedNotificationState == UINT64_MAX, @"Empty probe has no response");
        puts("PASS: response matching/fallback, all decisions, one-shot/persistent rules, 100-request coalescing, grace, denied reply");
    }
    return 0;
}
