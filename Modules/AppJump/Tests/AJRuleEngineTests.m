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
        AJCheck(store.filterSystemProcesses, @"Missing legacy filter setting defaults to enabled");
        NSString *pairKey = AJPairRuleKey(@"com.xingin.discover", @"com.taobao.taobao4iphone");
        AJCheck([pairKey isEqualToString:@"com.xingin.discover->com.taobao.taobao4iphone"], @"Pair key format");
        NSString *src = nil, *dst = nil;
        AJCheck(AJSplitPairRuleKey(pairKey, &src, &dst)
                && [src isEqualToString:@"com.xingin.discover"]
                && [dst isEqualToString:@"com.taobao.taobao4iphone"], @"Pair key roundtrip");
        AJCheck(!AJSplitPairRuleKey(@"invalid", NULL, NULL) && !AJSplitPairRuleKey(@"->dst", NULL, NULL), @"Invalid pair keys rejected");

        // 2. 开启系统过滤后放行系统入口、Apple 应用与服务，第三方跳转继续拦截。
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
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.mobilesafari", @"com.taobao.taobao4iphone", AJJumpKindUniversalLink, nil) config:store now:100] == AJDecisionAllow,
                @"Safari source follows enabled system filtering");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.SafariViewService", @"com.apple.AppStore", AJJumpKindAppStore, nil) config:store now:100] == AJDecisionAllow,
                @"SafariViewService and App Store follow enabled system filtering");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.MobileSMS", @"com.taobao.taobao4iphone", AJJumpKindUniversalLink, nil) config:store now:100] == AJDecisionAllow,
                @"Messages source follows enabled system filtering");

        // 系统进程作为来源或目标均放行，不局限于信息扩展服务。
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.MobileSMS", @"com.apple.iMessageAppsViewService", AJJumpKindDirectLaunch, nil) config:store now:100] == AJDecisionAllow,
                @"Messages system view service target bypassed");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.iMessageAppViewService", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAllow,
                @"Messages system view service source bypassed");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.imessageappsviewservice", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAllow,
                @"Messages system service matching tolerates identifier case");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.third.imessageappsviewservice", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAsk,
                @"Third-party service lookalike is not filtered");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.new-system-service", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAllow,
                @"Other Apple system sources do not require a whitelist entry");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.third.app", @"com.apple.new-system-service", AJJumpKindDirectLaunch, nil) config:store now:100] == AJDecisionAllow,
                @"Other Apple system targets do not require a whitelist entry");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.applelike.app", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAsk,
                @"Similar third-party namespace does not match Apple prefix");
        AJJumpRequest *serviceJump = AJMakeRequest(@"com.apple.MobileSMS", @"com.apple.iMessageAppsViewService", AJJumpKindDirectLaunch, nil);
        AJCheck([AJRuleEngine shouldFilterSystemProcessForRequest:serviceJump config:store],
                @"Permission and logging use the same system target filter");
        [store setPairPolicy:AJPolicyAlwaysBlock forSource:serviceJump.sourceBundleID target:serviceJump.targetBundleID];
        AJCheck([engine evaluateRequest:serviceJump config:store now:100] == AJDecisionAllow,
                @"Enabled system filter takes priority over a block rule");
        store.filterSystemProcesses = NO;
        AJCheck([engine evaluateRequest:serviceJump config:store now:100] == AJDecisionBlock,
                @"Disabling system filter restores explicit block rules");
        AJCheck(![AJRuleEngine shouldFilterSystemProcessForRequest:serviceJump config:store],
                @"Disabling system filter restores jump logging");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.iMessageAppViewService", @"com.taobao.taobao4iphone", AJJumpKindURLScheme, nil) config:store now:100] == AJDecisionAsk,
                @"Disabling system filter restores default ask for service sources");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.springboard", @"com.taobao.taobao4iphone", AJJumpKindDirectLaunch, nil) config:store now:100] == AJDecisionAsk,
                @"System entry filtering is controlled by the option");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.apple.mobilesafari", @"com.taobao.taobao4iphone", AJJumpKindUniversalLink, nil) config:store now:100] == AJDecisionAsk,
                @"Disabling system filter restores interception for Safari");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"com.third.app", @"com.apple.AppStore", AJJumpKindAppStore, nil) config:store now:100] == AJDecisionAsk,
                @"Disabling system filter restores interception for App Store targets");
        AJCheck([engine evaluateRequest:AJMakeRequest(@"", @"com.taobao.taobao4iphone", AJJumpKindDirectLaunch, nil) config:store now:100] == AJDecisionAllow,
                @"Unknown source remains safely allowed with filtering disabled");
        AJCheck([store saveAndNotify], @"Disabled system filter saved");
        AJConfigStore *filterReloaded = [[AJConfigStore alloc] init];
        AJCheck(!filterReloaded.filterSystemProcesses, @"Disabled system filter persists across reload");
        store.filterSystemProcesses = YES;
        [store setPairPolicy:AJPolicyFollowDefault forSource:serviceJump.sourceBundleID target:serviceJump.targetBundleID];
        [filterReloaded reload];
        AJCheck(filterReloaded.filterSystemProcesses, @"Re-enabled system filter persists across reload");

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
