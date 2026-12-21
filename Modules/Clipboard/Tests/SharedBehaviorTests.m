// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import "PreferencesShim.h"
#import "NotificationStateShim.h"
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCIPCProtocol.h"

/** 在契约被改变时立即失败，避免后续断言掩盖首个差异。 */
static void FCCheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

/** 锁定配置键、默认值、值转换和原有的超时边界。 */
static void FCTestConfiguration(void) {
    FCTestResetPreferences();
    FCConfigStore *store = [[FCConfigStore alloc] init];
    [store saveAndNotify];
    NSDictionary *expected = @{
        @"enabled": @YES, @"defaultReadPolicy": @0, @"defaultWritePolicy": @0,
        @"showContentPreview": @YES, @"promptTimeoutSeconds": @15, @"onceGraceWindowSeconds": @3,
        @"autoBlockWhenLocked": @YES, @"bypassIOS16NativeAlert": @YES, @"allowAuthenticatedPaste": @NO,
        @"strictBlockMetadata": @YES, @"ignoreSystemDaemons": @YES, @"filterSystemServices": @NO, @"enableLogs": @YES, @"appRules": @{}
    };
    FCCheck([FCTestStoredPreference(FCConfigPrefKey) isEqual:expected], @"Default configuration schema");
    FCCheck([FCTestPreferenceEvents() isEqual:@[@"sync", @"copy", @"set", @"sync", @"notify:com.gainey.fuckios.clipboard.configChanged"]],
            @"Configuration read/write/notify order");

    FCTestSetStoredPreference(FCConfigPrefKey, @{
        @"enabled": @NO, @"defaultReadPolicy": @3, @"defaultWritePolicy": @4,
        @"showContentPreview": @NO, @"promptTimeoutSeconds": @100, @"onceGraceWindowSeconds": @(-5),
        @"autoBlockWhenLocked": @NO, @"bypassIOS16NativeAlert": @NO, @"allowAuthenticatedPaste": @YES,
        @"strictBlockMetadata": @NO, @"ignoreSystemDaemons": @NO, @"filterSystemServices": @YES, @"enableLogs": @NO,
        @"appRules": @{ @"valid": @{ @"read": @4, @"write": @(-1) }, @"ignored": @"bad" }
    });
    FCTestSetCurrentPreferenceUser(@"root");
    [store reload];
    FCCheck(!store.enabled && store.defaultReadPolicy == FCPolicyAlwaysAllow && store.defaultWritePolicy == FCPolicyAlwaysBlock,
            @"Stored read/write defaults");
    FCCheck(!store.showContentPreview && !store.autoBlockWhenLocked && !store.bypassIOS16NativeAlert && store.allowAuthenticatedPaste &&
            !store.strictBlockMetadata && !store.ignoreSystemDaemons && store.filterSystemServices && !store.enableLogs, @"Stored boolean configuration");
    FCCheck(store.promptTimeoutSeconds == 60 && store.onceGraceWindowSeconds == 0, @"Timeout and grace upper/lower bounds");
    FCCheck(store.allConfiguredRules.count == 1, @"Malformed rules are ignored");
    FCTestSetCurrentPreferenceUser(@"mobile");

    FCTestSetStoredPreference(FCConfigPrefKey, @{ @"promptTimeoutSeconds": @(-1), @"onceGraceWindowSeconds": @100 });
    [store reload];
    FCCheck(store.promptTimeoutSeconds == 5 && store.onceGraceWindowSeconds == 30, @"Other timeout and grace bounds");
    FCTestSetStoredPreference(FCConfigPrefKey, @[]);
    [store reload];
    [store saveAndNotify];
    FCCheck([FCTestStoredPreference(FCConfigPrefKey) isEqual:expected], @"Malformed configuration restores defaults");
}

/** 锁定读写分离、规则复制、默认继承及系统豁免优先级。 */
static void FCTestRules(void) {
    FCTestResetPreferences();
    FCConfigStore *store = [[FCConfigStore alloc] init];
    store.defaultReadPolicy = FCPolicyAlwaysAllow;
    store.defaultWritePolicy = FCPolicyAlwaysBlock;
    FCCheck([store effectivePolicyForBundleID:@"app" operation:FCOperationRead] == FCPolicyAlwaysAllow &&
            [store effectivePolicyForBundleID:@"app" operation:FCOperationWrite] == FCPolicyAlwaysBlock, @"Independent default policies");
    FCAppRule *rule = [FCAppRule ruleWithRead:FCPolicyBlockOnce write:FCPolicyFollowDefault];
    [store setRule:rule forBundleID:@"app"];
    rule.readPolicy = FCPolicyAsk;
    FCCheck([store ruleForBundleID:@"app"].readPolicy == FCPolicyBlockOnce, @"Setting a rule copies caller data");
    FCAppRule *copy = [store ruleForBundleID:@"app"];
    copy.writePolicy = FCPolicyAsk;
    FCCheck([store ruleForBundleID:@"app"].writePolicy == FCPolicyFollowDefault, @"Reading a rule returns a copy");
    [store setPolicy:FCPolicyAlwaysAllow forBundleID:@"app" operation:FCOperationWrite];
    FCCheck([store ruleForBundleID:@"app"].readPolicy == FCPolicyBlockOnce &&
            [store ruleForBundleID:@"app"].writePolicy == FCPolicyAlwaysAllow, @"Updating write preserves read");
    FCCheck(![store shouldIgnoreBundleID:@"app" isApplication:NO], @"Explicit rule overrides daemon exemption");
    FCCheck([store shouldIgnoreBundleID:@"other" isApplication:NO] && ![store shouldIgnoreBundleID:@"other" isApplication:YES],
            @"Only unconfigured daemons are exempt");
    [store setPolicy:FCPolicyAlwaysBlock forBundleID:@"com.apple.springboard" operation:FCOperationRead];
    FCCheck([store shouldIgnoreBundleID:@"com.apple.springboard" isApplication:YES], @"Critical process exemption wins");
    store.enabled = NO;
    FCCheck([store effectivePolicyForBundleID:@"app" operation:FCOperationRead] == FCPolicyAlwaysAllow, @"Global off permits access");
    [store setRule:[FCAppRule defaultFollowingRule] forBundleID:@"app"];
    FCCheck(store.allConfiguredRules[@"app"] == nil, @"Default-following rules are omitted");
    [store resetAllAppRules];
    FCCheck(store.allConfiguredRules.count == 0, @"Reset removes all overrides");
}

/** 验证系统服务识别独立于旧后台忽略开关，且不会放行名称相似的普通应用。 */
static void FCTestSystemServiceFiltering(void) {
    FCTestResetPreferences();
    FCConfigStore *store = [[FCConfigStore alloc] init];
    store.ignoreSystemDaemons = NO;
    FCCheck(!store.filterSystemServices && ![store shouldIgnoreBundleID:@"com.apple.suggestd" isApplication:YES],
            @"New service filter defaults off");
    store.filterSystemServices = YES;
    FCCheck([store shouldIgnoreBundleID:@"com.apple.suggestd" isApplication:YES] &&
            [store shouldIgnoreBundleID:@"com.apple.duetexpertd" isApplication:YES] &&
            [store shouldIgnoreBundleID:@"com.apple.CoreDuet.duetexpertd" isApplication:YES],
            @"Known system identities are filtered even if classified as apps");
    FCCheck([store shouldIgnoreBundleID:@"com.apple.Suggestions" processName:@"suggestd" isApplication:NO] &&
            [store shouldIgnoreBundleID:@"pid.42.duetexpertd" isApplication:NO], @"Non-app service names and PID fallback are recognized");
    FCCheck(![store shouldIgnoreBundleID:@"com.example.suggestd" processName:@"suggestd" isApplication:YES] &&
            ![store shouldIgnoreBundleID:@"com.apple.mobilesafari" processName:@"suggestd" isApplication:YES] &&
            ![store shouldIgnoreBundleID:@"suggestd" isApplication:YES] &&
            ![store shouldIgnoreBundleID:@"pid.bad.suggestd" isApplication:NO] &&
            ![store shouldIgnoreBundleID:@"com.example.suggestd" processName:@"suggestd" isApplication:NO],
            @"Ordinary apps and unverified lookalikes are not exempted");
    [store setPolicy:FCPolicyAlwaysBlock forBundleID:@"com.example.suggestd" operation:FCOperationRead];
    FCCheck(![store shouldIgnoreBundleID:@"com.example.suggestd" processName:@"suggestd" isApplication:YES] &&
            [store effectivePolicyForBundleID:@"com.example.suggestd" operation:FCOperationRead] == FCPolicyAlwaysBlock,
            @"Normal app rule is preserved under service filtering");
    [store setPolicy:FCPolicyAlwaysBlock forBundleID:@"com.apple.suggestd" operation:FCOperationRead];
    FCCheck([store shouldIgnoreBundleID:@"com.apple.suggestd" isApplication:YES], @"Enabled filter directly permits identified services");
    store.filterSystemServices = NO;
    FCCheck(![store shouldIgnoreBundleID:@"com.apple.suggestd" isApplication:YES], @"Disabling filter restores explicit service rules");
}

/** 锁定请求、响应的字典结构，以及偏好访问和 packed state 的兼容行为。 */
static void FCTestProtocol(void) {
    FCTestResetPreferences();
    FCPromptRequest *req = [[FCPromptRequest alloc] init];
    req.requestSeq = 42; req.requestID = @"request"; req.bundleID = @"app"; req.operation = FCOperationWrite;
    req.dataType = @"text"; req.fallbackAppName = @"App"; req.preview = @"Preview"; req.timestamp = 123;
    FCTestSetCurrentPreferenceUser(@"root");
    [FCIPCProtocol writePendingRequest:req];
    FCCheck([FCTestPreferenceEvents() isEqual:@[@"set", @"sync"]], @"IPC writes before synchronizing");
    FCTestSetCurrentPreferenceUser(@"mobile");
    FCPromptRequest *restored = [FCIPCProtocol readPendingRequest];
    FCCheck([restored.toDictionary isEqual:req.toDictionary], @"Request round trip preserves schema");
    FCCheck([FCTestPreferenceEvents() isEqual:@[@"set", @"sync", @"sync", @"copy"]], @"IPC synchronizes before reading");
    FCCheck(restored.timeoutSeconds == 15 && [restored.preview isEqualToString:@"Preview"], @"Request default timeout and preview");
    req.preview = @""; req.fallbackAppName = @"";
    FCCheck(req.toDictionary[@"preview"] == nil && req.toDictionary[@"fallbackAppName"] == nil, @"Empty optional fields are omitted");
    FCCheck([FCPromptRequest fromDictionary:@{}] == nil && [FCPromptResponse fromDictionary:@{}] == nil, @"Missing identifiers reject payloads");
    FCPromptResponse *response = [[FCPromptResponse alloc] init];
    response.requestID = @"request"; response.requestSeq = 42; response.decision = FCPromptDecisionBlockOnce;
    [FCIPCProtocol writePendingResponse:response];
    FCCheck([[FCIPCProtocol readPendingResponse].toDictionary isEqual:response.toDictionary], @"Response round trip preserves schema");
    FCPromptRequest *testRequest = [[FCPromptRequest alloc] init];
    testRequest.requestID = @"test-request"; testRequest.requestSeq = 43;
    testRequest.bundleID = @"test-app"; testRequest.isTestPrompt = YES;
    [FCIPCProtocol writePendingTestRequest:testRequest];
    FCCheck([[FCIPCProtocol readPendingTestRequest].requestID isEqualToString:@"test-request"] &&
            [[FCIPCProtocol readPendingRequest].requestID isEqualToString:@"request"],
            @"Test requests do not overwrite the real request mailbox");
    FCCheck([FCIPCProtocol readPendingRequestForSequence:42] != nil &&
            [FCIPCProtocol readPendingRequestForSequence:43] == nil &&
            [FCIPCProtocol readPendingRequestForSequence:0] == nil, @"Real notifications must match the live sequence");
    FCCheck([FCIPCProtocol readPendingTestRequestForSequence:43] != nil &&
            [FCIPCProtocol readPendingTestRequestForSequence:42] == nil, @"Test notifications must match their own sequence");
    [FCIPCProtocol writePendingRequest:testRequest];
    FCCheck([FCIPCProtocol readPendingRequest] == nil && [FCIPCProtocol readPendingRequestForSequence:43] == nil,
            @"Old test payload in the real mailbox is rejected instead of presented");
    [FCIPCProtocol writePendingTestRequest:req];
    FCCheck([FCIPCProtocol readPendingTestRequest] == nil && [FCIPCProtocol readPendingTestRequestForSequence:42] == nil,
            @"Real payload in the test mailbox is rejected");
    [FCIPCProtocol writePendingRequest:req];
    [FCIPCProtocol writePendingTestRequest:testRequest];
    for (uint64_t seq = 0; seq < 10; seq++) {
        for (NSInteger decision = 1; decision <= 6; decision++) {
            uint64_t decodedSeq = UINT64_MAX;
            FCPromptDecision decodedDecision = 0;
            uint64_t packed = [FCIPCProtocol packResponseStateWithSeq:seq decision:(FCPromptDecision)decision];
            [FCIPCProtocol unpackResponseState:packed outSeq:&decodedSeq outDecision:&decodedDecision];
            FCCheck(decodedSeq == seq && decodedDecision == decision, @"Packed response round trip");
        }
    }
    FCCheck(FCLogOutcomeForPromptDecision((FCPromptDecision)255, FCLogOutcomeBlockedTimeout) == FCLogOutcomeBlockedTimeout &&
            FCLogOutcomeForPromptDecision((FCPromptDecision)255, FCLogOutcomeBlocked) == FCLogOutcomeBlocked,
            @"Daemon and UI keep their different unknown-decision defaults");
}

/** 锁定日志容量、时间顺序和清空通知，不依赖真实偏好磁盘。 */
static void FCTestLogs(void) {
    FCTestResetPreferences();
    FCTestSetCurrentPreferenceUser(@"root");
    FCConfigStore *store = [[FCConfigStore alloc] init];
    for (NSUInteger i = 0; i < 201; i++) {
        FCLogEntry *entry = [[FCLogEntry alloc] init];
        entry.bundleID = @"app"; entry.timestamp = i;
        [store appendLogEntry:entry];
    }
    FCTestSetCurrentPreferenceUser(@"mobile");
    FCCheck(store.recentLogs.count == 200 && store.recentLogs.firstObject.timestamp == 200 &&
            store.recentLogs.lastObject.timestamp == 1, @"Logs retain the newest 200 entries");
    [store clearLogs];
    FCCheck(store.recentLogs.count == 0, @"Clearing logs removes entries");
    store.enableLogs = NO;
    [store appendLogEntry:[[FCLogEntry alloc] init]];
    FCCheck(store.recentLogs.count == 0, @"Disabled logging does not append");
}

/** 重现偏好残留测试内容，验证真实请求仍可传递且不会泄露剪贴板预览。 */
static void FCTestMetadataTransport(void) {
    FCTestResetPreferences();
    FCPromptRequest *request = [[FCPromptRequest alloc] init];
    request.requestID = @"real-metadata"; request.requestSeq = 500;
    request.bundleID = @"com.example.real"; request.fallbackAppName = @"实际应用 · 🧪";
    request.operation = FCOperationRead; request.dataType = @"纯文本";
    request.preview = @"PRIVATE_CLIPBOARD_SENTINEL_987654";
    FCCheck([FCIPCProtocol publishRequestMetadata:request], @"Real metadata is published independently of preferences");

    FCPromptRequest *oldTest = [[FCPromptRequest alloc] init];
    oldTest.requestID = @"stale-test"; oldTest.requestSeq = 12;
    oldTest.bundleID = @"com.apple.mobilesafari"; oldTest.isTestPrompt = YES;
    [FCIPCProtocol writePendingRequest:oldTest];
    FCPromptRequest *received = [FCIPCProtocol readPendingRequestForSequence:500];
    FCCheck(received && !received.isTestPrompt && [received.bundleID isEqualToString:request.bundleID] &&
            [received.requestID isEqualToString:request.requestID] && received.preview == nil,
            @"Stale test preferences cannot replace the real metadata request");
    FCCheck([received.fallbackAppName isEqualToString:request.fallbackAppName] && [received.dataType isEqualToString:@"纯文本"],
            @"Unicode app metadata survives opaque notification state chunks");
    FCCheck([FCIPCProtocol readPendingRequestForSequence:501] == nil, @"Metadata cannot serve a different sequence");
    oldTest.isTestPrompt = NO;
    oldTest.requestSeq = 500;
    [FCIPCProtocol writePendingRequest:oldTest];
    FCCheck([[FCIPCProtocol readPendingRequestForSequence:500].requestID isEqualToString:request.requestID],
            @"Fresh metadata wins over a stale same-sequence preference record");

    NSDictionary *published = FCTestNotificationStates();
    NSUInteger length = [published[@"com.gainey.fuckios.clipboard.requestMetadata.length"] unsignedIntegerValue];
    NSMutableData *wire = [NSMutableData dataWithLength:length];
    for (NSUInteger offset = 0; offset < length; offset += sizeof(uint64_t)) {
        NSString *name = [NSString stringWithFormat:@"com.gainey.fuckios.clipboard.requestMetadata.chunk.%lu", (unsigned long)(offset / sizeof(uint64_t))];
        uint64_t chunk = [published[name] unsignedLongLongValue];
        memcpy((uint8_t *)wire.mutableBytes + offset, &chunk, MIN(sizeof(chunk), length - offset));
    }
    NSData *secret = [request.preview dataUsingEncoding:NSUTF8StringEncoding];
    FCCheck([wire rangeOfData:secret options:0 range:NSMakeRange(0, wire.length)].location == NSNotFound,
            @"Notification transport never contains clipboard preview bytes");
    [FCIPCProtocol writePendingRequest:request];
    FCCheck([[FCIPCProtocol readPendingRequestForSequence:500].preview isEqualToString:request.preview],
            @"Normal preference transport preserves content preview");

    FCTestSetStoredPreference(FCPendingRequestPrefKey, nil);
    FCTestSetNamedNotificationState(@"com.gainey.fuckios.clipboard.requestMetadata.sequence", 0);
    FCCheck([FCIPCProtocol readPendingRequestForSequence:500] == nil, @"Partial metadata is not presented");
    FCTestSetNamedNotificationState(@"com.gainey.fuckios.clipboard.requestMetadata.sequence", 500);
    FCTestSetNamedNotificationState(@"com.gainey.fuckios.clipboard.requestMetadata.length", UINT64_MAX);
    FCCheck([FCIPCProtocol readPendingRequestForSequence:500] == nil, @"Oversized metadata is rejected");
    FCCheck([FCIPCProtocol publishRequestMetadata:request], @"A fresh publication replaces invalid metadata");
    FCTestSetNamedNotificationState(@"com.gainey.fuckios.clipboard.requestMetadata.length", 8);
    FCTestSetNamedNotificationState(@"com.gainey.fuckios.clipboard.requestMetadata.chunk.0", 0);
    FCCheck([FCIPCProtocol readPendingRequestForSequence:500] == nil, @"Malformed metadata is rejected");
    FCCheck([FCIPCProtocol publishRequestMetadata:request], @"Publication recovers after malformed metadata");
    oldTest.isTestPrompt = YES;
    FCCheck(![FCIPCProtocol publishRequestMetadata:oldTest], @"Test payload cannot enter the real metadata transport");
    FCTestAllowNotificationWrites(NO);
    request.requestSeq = 502;
    FCCheck(![FCIPCProtocol publishRequestMetadata:request] && [FCIPCProtocol readPendingRequestForSequence:502] == nil,
            @"Write failure cannot replay old metadata as the new request");
    FCTestAllowNotificationWrites(YES);
}

int main(void) {
    @autoreleasepool {
        FCTestConfiguration();
        FCTestRules();
        FCTestSystemServiceFiltering();
        FCTestProtocol();
        FCTestLogs();
        FCTestMetadataTransport();
        puts("PASS: configuration/rules, IPC type/sequence, metadata fallback without clipboard bytes, log capacity");
    }
    return 0;
}
