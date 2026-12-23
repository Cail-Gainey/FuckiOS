// 应用跳转规则判定引擎实现。
#import "AJRuleEngine.h"

@interface AJTemporaryDecision : NSObject
@property (nonatomic, assign) AJDecisionResult decision;
@property (nonatomic, assign) NSTimeInterval expiresAt;
@end

@implementation AJTemporaryDecision
@end

@interface AJRuleEngine ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, AJTemporaryDecision *> *temporaryDecisions;
@end

@implementation AJRuleEngine

- (instancetype)init {
    self = [super init];
    if (self) {
        _temporaryDecisions = [NSMutableDictionary dictionary];
    }
    return self;
}

+ (NSSet<NSString *> *)systemEntryBundleIdentifiers {
    static NSSet<NSString *> *entries = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 仅放行系统桌面、通知、Spotlight、小组件、控制中心、Siri 与快捷指令等系统入口，
        // 不放行 Safari、SafariViewService、信息、邮件等系统内置应用。
        entries = [NSSet setWithArray:@[
            @"com.apple.springboard",
            @"com.apple.Spotlight",
            @"com.apple.shortcuts",
            @"com.apple.WorkflowUI.BackgroundShortcutRunner",
            @"com.apple.shortcuts.runtime",
            @"com.apple.siri",
            @"com.apple.Siri",
            @"com.apple.assistantd",
            @"com.apple.siriactionsd",
            @"com.apple.ChronoCore",
            @"com.apple.chronod",
            @"com.apple.NotificationCenter",
            @"com.apple.UserNotifications",
            @"com.apple.usernoted",
            @"com.apple.ControlCenter",
            @"com.apple.LoginUI",
            @"com.apple.CoreAuthUI",
            @"com.apple.InCallService",
            @"com.apple.backboardd",
            @"com.apple.lsd",
            @"com.apple.LaunchServices",
        ]];
    });
    return entries;
}

+ (BOOL)isSystemEntrySourceBundleID:(nullable NSString *)sourceBundleID
                       launchOrigin:(nullable NSString *)launchOrigin {
    if (![sourceBundleID isKindOfClass:NSString.class] || sourceBundleID.length == 0) {
        return YES;
    }
    if ([[self systemEntryBundleIdentifiers] containsObject:sourceBundleID]) {
        return YES;
    }
    if ([sourceBundleID hasPrefix:@"com.apple.springboard."] ||
        [sourceBundleID hasPrefix:@"com.apple.shortcuts."]) {
        return YES;
    }
    if ([launchOrigin isKindOfClass:NSString.class] && launchOrigin.length > 0) {
        NSString *lower = launchOrigin.lowercaseString;
        // 仅放行明确的 Apple 系统入口前缀，避免第三方标识含普通词（如 widget/notification）误放行。
        NSArray<NSString *> *systemOriginPrefixes = @[
            @"com.apple.springboard",
            @"com.apple.spotlight",
            @"com.apple.shortcuts",
            @"com.apple.siri",
            @"com.apple.chrono",
            @"com.apple.notificationcenter",
            @"com.apple.usernotifications",
            @"com.apple.controlcenter",
            @"com.apple.coversheet",
            @"com.apple.lockscreen",
            @"sbslaunchorigin",
        ];
        for (NSString *prefix in systemOriginPrefixes) {
            if ([lower hasPrefix:prefix]) {
                return YES;
            }
        }
    }
    return NO;
}

+ (BOOL)shouldFilterSystemProcessForRequest:(AJJumpRequest *)request config:(AJConfigStore *)config {
    if (!request || !config.filterSystemProcesses) return NO;
    // 按 Apple 系统标识统一放行，不依赖某个服务名称或固定名单。
    return [request.sourceBundleID.lowercaseString hasPrefix:@"com.apple."]
        || [request.targetBundleID.lowercaseString hasPrefix:@"com.apple."]
        || [self isSystemEntrySourceBundleID:request.sourceBundleID launchOrigin:request.launchOrigin];
}

- (AJPolicy)effectivePolicyForSource:(NSString *)sourceBundleID
                              target:(NSString *)targetBundleID
                              config:(AJConfigStore *)config {
    if (!config) return AJPolicyAsk;
    AJPolicy pair = [config pairPolicyForSource:sourceBundleID target:targetBundleID];
    if (pair != AJPolicyFollowDefault) return pair;
    AJPolicy source = [config sourcePolicyForBundleID:sourceBundleID];
    if (source != AJPolicyFollowDefault) return source;
    AJPolicy target = [config targetPolicyForBundleID:targetBundleID];
    if (target != AJPolicyFollowDefault) return target;
    return AJSanitizeExplicitPolicy(config.defaultPolicy);
}

+ (BOOL)shouldInterceptJumpKind:(AJJumpKind)kind config:(AJConfigStore *)config {
    if (!config) return NO;
    switch (kind) {
        case AJJumpKindURLScheme:     return config.interceptURLScheme;
        case AJJumpKindUniversalLink: return config.interceptUniversalLink;
        case AJJumpKindAppStore:      return config.interceptAppStore;
        case AJJumpKindDirectLaunch:  return config.interceptDirectLaunch;
    }
    return YES;
}

- (AJDecisionResult)evaluateRequest:(AJJumpRequest *)request
                             config:(AJConfigStore *)config
                                now:(NSTimeInterval)now {
    if (!request || !config || !config.enabled) return AJDecisionAllow;
    if (request.targetBundleID.length == 0) return AJDecisionAllow;

    // 同 App 自跳直接放行，避免影响应用内部路由。
    if (request.sourceBundleID.length > 0 &&
        [request.sourceBundleID isEqualToString:request.targetBundleID]) {
        return AJDecisionAllow;
    }

    // 无法确认来源时继续放行；已识别系统进程的过滤由独立开关控制。
    if (request.sourceBundleID.length == 0 ||
        [AJRuleEngine shouldFilterSystemProcessForRequest:request config:config]) {
        return AJDecisionAllow;
    }

    if (![AJRuleEngine shouldInterceptJumpKind:request.jumpKind config:config]) {
        return AJDecisionAllow;
    }

    AJPolicy policy = [self effectivePolicyForSource:request.sourceBundleID target:request.targetBundleID config:config];
    if (policy == AJPolicyAlwaysAllow) return AJDecisionAllow;
    if (policy == AJPolicyAlwaysBlock) return AJDecisionBlock;

    NSString *key = AJPairRuleKey(request.sourceBundleID, request.targetBundleID);
    if (key) {
        @synchronized(self) {
            AJTemporaryDecision *cached = self.temporaryDecisions[key];
            if (cached) {
                if (now <= cached.expiresAt) {
                    return cached.decision;
                }
                [self.temporaryDecisions removeObjectForKey:key];
            }
        }
    }
    return AJDecisionAsk;
}

- (void)recordTemporaryDecision:(AJPromptDecision)decision
                      forSource:(NSString *)sourceBundleID
                         target:(NSString *)targetBundleID
                            now:(NSTimeInterval)now
                    graceWindow:(NSInteger)graceSeconds {
    if (graceSeconds <= 0) return;
    if (decision != AJPromptDecisionAllowOnce && decision != AJPromptDecisionBlockOnce) return;
    NSString *key = AJPairRuleKey(sourceBundleID, targetBundleID);
    if (!key) return;
    AJTemporaryDecision *entry = [[AJTemporaryDecision alloc] init];
    entry.decision  = (decision == AJPromptDecisionAllowOnce) ? AJDecisionAllow : AJDecisionBlock;
    entry.expiresAt = now + (NSTimeInterval)graceSeconds;
    @synchronized(self) {
        self.temporaryDecisions[key] = entry;
    }
}

- (void)clearTemporaryDecisions {
    @synchronized(self) {
        [self.temporaryDecisions removeAllObjects];
    }
}

@end
