// 应用跳转拦截模块：类型、常量、规则键编码与链接安全截断定义。
#ifndef AJ_TYPES_H
#define AJ_TYPES_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/** 应用跳转拦截策略。 */
typedef NS_ENUM(NSInteger, AJPolicy) {
    AJPolicyFollowDefault = -1,
    AJPolicyAsk           = 0,
    AJPolicyAlwaysAllow   = 1,
    AJPolicyAlwaysBlock   = 2,
};

/** 跨 App 跳转类型分类。 */
typedef NS_ENUM(NSInteger, AJJumpKind) {
    AJJumpKindURLScheme     = 0,
    AJJumpKindUniversalLink = 1,
    AJJumpKindAppStore      = 2,
    AJJumpKindDirectLaunch  = 3,
};

/** 弹窗用户决策结果。 */
typedef NS_ENUM(NSInteger, AJPromptDecision) {
    AJPromptDecisionAllowOnce   = 1,
    AJPromptDecisionBlockOnce   = 2,
    AJPromptDecisionAlwaysAllow = 3,
    AJPromptDecisionAlwaysBlock = 4,
    AJPromptDecisionTimeout     = 5,
    AJPromptDecisionLockedBlock = 6,
};

/** 跳转记录最终状态。 */
typedef NS_ENUM(NSInteger, AJLogOutcome) {
    AJLogOutcomeAllowed        = 0,
    AJLogOutcomeBlocked        = 1,
    AJLogOutcomeAllowedOnce    = 2,
    AJLogOutcomeBlockedOnce    = 3,
    AJLogOutcomeTimeoutBlocked = 4,
    AJLogOutcomeLockedBlocked  = 5,
};

/** SpringBoard 侧能力探测位掩码，与合集首页 probeRequiredMask 对应。 */
typedef NS_OPTIONS(uint8_t, AJProbeStatus) {
    AJProbeAlive            = 1 << 0,
    AJProbeHooksInstalled   = 1 << 1,
    AJProbeCoreAPIAvailable = 1 << 2,
};

// 偏好域与键（与剪贴板模块完全隔离）
static NSString *const AJPrefsDomain = @"com.gainey.fuckios.appjump";
static NSString *const AJPrefsUser   = @"mobile";
static NSString *const AJConfigKey   = @"FuckiOS.AppJump.Config.v1";
static NSString *const AJLogsKey     = @"FuckiOS.AppJump.Logs.v1";

// Darwin 跨进程通知名
static const char *const AJNotifyConfigChanged       = "com.gainey.fuckios.appjump.configChanged";
static const char *const AJNotifyTestPromptRequest   = "com.gainey.fuckios.appjump.testPromptRequest";
static const char *const AJNotifyDismissTestPrompt   = "com.gainey.fuckios.appjump.dismissTestPrompt";
static const char *const AJNotifyProbeRequest        = "com.gainey.fuckios.appjump.daemonProbeRequest";
static const char *const AJNotifyProbeResponse       = "com.gainey.fuckios.appjump.daemonProbeResponse";

// 默认参数与上下界
static const NSInteger AJDefaultPromptTimeoutSeconds  = 15;
static const NSInteger AJMinimumPromptTimeoutSeconds  = 5;
static const NSInteger AJMaximumPromptTimeoutSeconds  = 60;
static const NSInteger AJDefaultOnceGraceWindowSeconds = 3;
static const NSInteger AJMaximumOnceGraceWindowSeconds = 30;
static const NSUInteger AJMaxLogEntries               = 100;
static NSString *const AJPairKeySeparator             = @"->";

/** 一次待判定的跨 App 跳转请求模型。 */
@interface AJJumpRequest : NSObject
@property (nonatomic, copy) NSString *requestID;
@property (nonatomic, copy) NSString *sourceBundleID;
@property (nonatomic, copy) NSString *targetBundleID;
@property (nonatomic, copy, nullable) NSString *urlString;
@property (nonatomic, copy, nullable) NSString *launchOrigin;
@property (nonatomic, assign) AJJumpKind jumpKind;
@property (nonatomic, assign) BOOL isTestPrompt;
@property (nonatomic, assign) NSInteger timeoutSeconds;
@property (nonatomic, assign) NSTimeInterval timestamp;
@end

/** 跳转拦截历史日志条目。 */
@interface AJLogEntry : NSObject
@property (nonatomic, copy) NSString *sourceBundleID;
@property (nonatomic, copy) NSString *sourceAppName;
@property (nonatomic, copy) NSString *targetBundleID;
@property (nonatomic, copy) NSString *targetAppName;
@property (nonatomic, copy, nullable) NSString *urlString;
@property (nonatomic, assign) AJJumpKind jumpKind;
@property (nonatomic, assign) AJLogOutcome outcome;
@property (nonatomic, assign) NSTimeInterval timestamp;

/** 序列化为可写入偏好列表的字典。 */
- (NSDictionary<NSString *, id> *)toDictionary;
/** 从持久化字典反序列化，字段非法时返回 nil。 */
+ (nullable instancetype)fromDictionary:(NSDictionary *)dict;
@end

/** 生成“来源 App → 目标 App”配对规则键；任一标识为空返回 nil。 */
static inline NSString * _Nullable AJPairRuleKey(NSString * _Nullable sourceBundleID, NSString * _Nullable targetBundleID) {
    if (![sourceBundleID isKindOfClass:NSString.class] || sourceBundleID.length == 0) return nil;
    if (![targetBundleID isKindOfClass:NSString.class] || targetBundleID.length == 0) return nil;
    return [NSString stringWithFormat:@"%@%@%@", sourceBundleID, AJPairKeySeparator, targetBundleID];
}

/** 拆分“来源 App → 目标 App”配对规则键，返回格式是否有效。 */
static inline BOOL AJSplitPairRuleKey(NSString * _Nullable key, NSString * _Nullable * _Nullable outSource, NSString * _Nullable * _Nullable outTarget) {
    if (![key isKindOfClass:NSString.class] || key.length == 0) return NO;
    NSRange range = [key rangeOfString:AJPairKeySeparator];
    if (range.location == NSNotFound || range.location == 0 || NSMaxRange(range) >= key.length) return NO;
    NSString *source = [key substringToIndex:range.location];
    NSString *target = [key substringFromIndex:NSMaxRange(range)];
    if (source.length == 0 || target.length == 0) return NO;
    if (outSource) *outSource = source;
    if (outTarget) *outTarget = target;
    return YES;
}

/** 将全局策略值规范到允许区间，非法值回退为询问。 */
static inline AJPolicy AJSanitizeExplicitPolicy(NSInteger rawValue) {
    if (rawValue == AJPolicyAlwaysAllow) return AJPolicyAlwaysAllow;
    if (rawValue == AJPolicyAlwaysBlock) return AJPolicyAlwaysBlock;
    return AJPolicyAsk;
}

/** 返回策略的中文显示文案。 */
static inline NSString *AJPolicyDisplayName(AJPolicy policy) {
    switch (policy) {
        case AJPolicyFollowDefault: return @"跟随默认";
        case AJPolicyAsk:           return @"询问";
        case AJPolicyAlwaysAllow:   return @"始终允许";
        case AJPolicyAlwaysBlock:   return @"始终拦截";
    }
    return @"询问";
}

/** 返回跳转类型的中文显示文案。 */
static inline NSString *AJJumpKindDisplayName(AJJumpKind kind) {
    switch (kind) {
        case AJJumpKindURLScheme:     return @"URL Scheme";
        case AJJumpKindUniversalLink: return @"通用链接";
        case AJJumpKindAppStore:      return @"App Store";
        case AJJumpKindDirectLaunch:  return @"应用拉起";
    }
    return @"应用跳转";
}

/** 返回日志状态的中文显示文案。 */
static inline NSString *AJLogOutcomeDisplayName(AJLogOutcome outcome) {
    switch (outcome) {
        case AJLogOutcomeAllowed:        return @"已放行";
        case AJLogOutcomeBlocked:        return @"已拦截";
        case AJLogOutcomeAllowedOnce:    return @"允许一次";
        case AJLogOutcomeBlockedOnce:    return @"本次拦截";
        case AJLogOutcomeTimeoutBlocked: return @"超时拦截";
        case AJLogOutcomeLockedBlocked:  return @"锁屏拦截";
    }
    return @"已拦截";
}

/** 将弹窗决策映射为日志状态。 */
static inline AJLogOutcome AJLogOutcomeForDecision(AJPromptDecision decision) {
    switch (decision) {
        case AJPromptDecisionAllowOnce:   return AJLogOutcomeAllowedOnce;
        case AJPromptDecisionAlwaysAllow: return AJLogOutcomeAllowed;
        case AJPromptDecisionBlockOnce:   return AJLogOutcomeBlockedOnce;
        case AJPromptDecisionAlwaysBlock: return AJLogOutcomeBlocked;
        case AJPromptDecisionTimeout:     return AJLogOutcomeTimeoutBlocked;
        case AJPromptDecisionLockedBlock: return AJLogOutcomeLockedBlocked;
    }
    return AJLogOutcomeBlocked;
}

/** 按完整 Unicode 字符簇截断超长跳转链接，避免切断多字节字符并控制载荷大小。 */
static inline NSString * _Nullable AJTruncatedURLPreview(NSString * _Nullable urlString, NSUInteger maxCharacters) {
    if (![urlString isKindOfClass:NSString.class] || urlString.length == 0) return nil;
    NSUInteger limit = maxCharacters > 0 ? maxCharacters : 140;
    NSMutableString *output = [NSMutableString string];
    __block NSUInteger count = 0;
    __block BOOL truncated = NO;
    [urlString enumerateSubstringsInRange:NSMakeRange(0, urlString.length)
                                  options:NSStringEnumerationByComposedCharacterSequences | NSStringEnumerationSubstringNotRequired
                               usingBlock:^(NSString * _Nullable substring, NSRange range, NSRange enclosingRange, BOOL *stop) {
        if (count >= limit || output.length + range.length > 2048) {
            truncated = YES;
            *stop = YES;
            return;
        }
        [output appendString:[urlString substringWithRange:range]];
        count++;
    }];
    if (truncated) [output appendString:@"…"];
    return [output copy];
}

NS_ASSUME_NONNULL_END

#endif /* AJ_TYPES_H */
