// 应用跳转模块回归测试：规则优先级、系统入口放行、临时窗口、配置持久化与日志上限。
#import <Foundation/Foundation.h>
#import "../Shared/AJTypes.h"
#import "../Shared/AJConfigStore.h"
#import "../Shared/AJRuleEngine.h"

static void AJCheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

static AJJumpRequest *AJMakeRequest(NSString *source, NSString *target, AJJumpKind kind, NSString * _Nullable origin) {
    AJJumpRequest *req = [[AJJumpRequest alloc] init];
    req.requestID      = [NSUUID UUID].UUIDString;
    req.sourceBundleID = source;
    req.targetBundleID = target;
    req.jumpKind       = kind;
    req.launchOrigin   = origin;
    return req;
}

int main(void) {
    @autoreleasepool {
        AJResetTestPrefs();
        AJConfigStore *store = [[AJConfigStore alloc] init];
        AJRuleEngine *engine = [[AJRuleEngine alloc] init];

        // 1. 默认配置与配对键编解码
        AJCheck(store.enabled && store.defaultPolicy == AJPolicyAsk, @"Defaults enabled and ask");
        NSString *pairKey = AJPairRuleKey(@"com.xingin.discover", @"com.taobao.taobao4iphone");
        AJCheck([pairKey isEqualToString:@"com.xingin.discover->com.taobao.taobao4iphone"], @"Pair key format");
        NSString *src = nil, *dst = nil;
        AJCheck(AJSplitPairRuleKey(pairKey, &src, &dst)
                && [src isEqualToString:@"com.xingin.discover"]
                && [dst isEqualToString:@"com.taobao.taobao4iphone"], @"Pair key roundtrip");
        AJCheck(!AJSplitPairRuleKey(@"invalid", NULL, NULL) && !AJSplitPairRuleKey(@"->dst", NULL, NULL), @"Invalid pair keys rejected");

        // 2. 系统入口放行 vs Safari / 信息 / 第三方 App 拦截
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.springboard", @"com.taobao.taobao4iphone", AJJumpKindDirectLaunch, nil) config:store now:100] == AJDecisionAllow,
                @"SpringBoard launcher bypassed");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.Spotlight", @"com.taobao.taobao4iphone", AJJumpKindDirectLaunch, nil) config:store now:100] == AJDecisionAllow,
                @"Spotlight bypassed");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.shortcuts", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAllow,
                @"Shortcuts bypassed");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.third.app", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, @"com.apple.springboard.homescreen") config:store now:100] == AJDecisionAllow,
                @"HomeScreen LaunchOrigin bypassed");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.third.app", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, @"com.third.widget.ad") config:store now:100] == AJDecisionAsk,
                @"Third-party LaunchOrigin containing widget is NOT falsely bypassed");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.mobilesafari", @"com.taobao.taobao4iphone", AJJumpKindUniversalLink, nil) config:store now:100] == AJDecisionAsk,
                @"Safari cross-app jump asks by default");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.SafariViewService", @"com.apple.AppStore", AJJumpKindAppStore, nil) config:store now:100] == AJDecisionAsk,
                @"SafariViewService App Store jump asks by default");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.MobileSMS", @"com.taobao.taobao4iphone", AJJumpKindUniversalLink, nil) config:store now:100] == AJDecisionAsk,
                @"Messages cross-app jump asks by default");

        // 3. 同 App 自跳与开关关闭放行
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.tencent.xin", @"com.tencent.xin", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAllow,
                @"Self-jump bypassed");
        store.enabled = NO;
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAllow,
                @"Disabled module bypasses all jumps");
        store.enabled = YES;

        // 4. 跳转类型独立开关
        store.interceptUniversalLink = NO;
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindUniversalLink, nil) config:store now:100] == AJDecisionAllow,
                @"Universal Link toggle disables UL interception");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAsk,
                @"URL Scheme remains intercepted");
        store.interceptUniversalLink = YES;

        // 5. 三层规则优先级：配对 > 来源 > 目标 > 全局
        store.defaultPolicy = AJPolicyAsk;
        [store setTargetPolicy:AJPolicyAlwaysBlock forBundleID:@"com.taobao.taobao4iphone"];
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionBlock,
                @"Target rule overrides global default");

        [store setSourcePolicy:AJPolicyAlwaysAllow forBundleID:@"com.xingin.discover"];
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAllow,
                @"Source rule overrides target rule");

        [store setPairPolicy:AJPolicyAlwaysBlock forSource:@"com.xingin.discover" target:@"com.taobao.taobao4iphone"];
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionBlock,
                @"Pair rule overrides source and target rules");

        // 持久化重载校验
        AJConfigStore *reloaded = [[AJConfigStore alloc] init];
        AJCheck([reloaded pairPolicyForSource:@"com.xingin.discover" target:@"com.taobao.taobao4iphone"] == AJPolicyAlwaysBlock, @"Pair rule persisted");
        AJCheck([reloaded sourcePolicyForBundleID:@"com.xingin.discover"] == AJPolicyAlwaysAllow, @"Source rule persisted");
        AJCheck([reloaded targetPolicyForBundleID:@"com.taobao.taobao4iphone"] == AJPolicyAlwaysBlock, @"Target rule persisted");

        [reloaded resetAllRules];
        AJCheck(reloaded.pairRules.count == 0 && reloaded.sourceRules.count == 0 && reloaded.targetRules.count == 0, @"Reset clears all rules");

        // 6. 临时决策窗口与过期清理
        [engine recordTemporaryDecision:AJPromptDecisionAllowOnce forSource:@"com.xingin.discover" target:@"com.taobao.taobao4iphone" now:200 graceWindow:3];
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:reloaded now:202] == AJDecisionAllow,
                @"Temporary allow-once active inside window");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:reloaded now:204] == AJDecisionAsk,
                @"Temporary allow-once expires after window");

        [engine recordTemporaryDecision:AJPromptDecisionBlockOnce forSource:@"com.xingin.discover" target:@"com.taobao.taobao4iphone" now:300 graceWindow:3];
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.xingin.discover", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:reloaded now:301] == AJDecisionBlock,
                @"Temporary block-once active inside window");

        // 7. 日志容量上限（100 条）与 Unicode URL 截断
        for (NSUInteger i = 0; i < 115; i++) {
            AJLogEntry *entry = [[AJLogEntry alloc] init];
            entry.sourceBundleID = @"com.src";
            entry.sourceAppName  = @"来源";
            entry.targetBundleID = @"com.dst";
            entry.targetAppName  = @"目标";
            entry.urlString      = [NSString stringWithFormat:@"tbopen://item/%lu", (unsigned long)i];
            entry.jumpKind       = AJJumpKindURLScheme;
            entry.outcome        = AJLogOutcomeBlocked;
            entry.timestamp      = 1000 + i;
            [reloaded appendLogEntry:entry];
        }
        NSArray<AJLogEntry *> *logs = [reloaded readLogs];
        AJCheck(logs.count == AJMaxLogEntries && [logs.firstObject.urlString isEqualToString:@"tbopen://item/114"], @"Logs capped at 100 newest-first");

        NSString *emojiURL = @"https://example.com/👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦";
        NSString *clipped = AJTruncatedURLPreview(emojiURL, 22);
        AJCheck([clipped isEqualToString:@"https://example.com/👨‍👩‍👧‍👦👨‍👩‍👧‍👦…"], @"Unicode emoji clusters stay intact during URL truncation");

        puts("PASS: AppJump rule engine, persistence, grace window, logs and URL truncation");
    }
    return 0;
}
