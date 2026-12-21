// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#ifndef FC_TYPES_H
#define FC_TYPES_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sandbox-safe CFPreferences domain shared by pasted, SpringBoard, and Preferences.app.
/// 配置与界面属于 mobile 用户；daemon 不应依赖自身的当前用户范围。
static NSString *const FCPreferencesDomain       = @"com.apple.Pasteboard";
static NSString *const FCPreferencesUser         = @"mobile";
static NSString *const FCConfigPrefKey           = @"FuckiOS.Clipboard.Config.v1";
static NSString *const FCLogsPrefKey             = @"FuckiOS.Clipboard.Logs.v1";
static NSString *const FCPendingRequestPrefKey   = @"FuckiOS.Clipboard.IPC.PendingRequest";
static NSString *const FCPendingResponsePrefKey  = @"FuckiOS.Clipboard.IPC.PendingResponse";
static NSString *const FCPendingTestRequestPrefKey = @"FuckiOS.Clipboard.IPC.PendingTestRequest";

/// Darwin notifications for real-time cross-process sync & prompt IPC.
static const char *const FCNotifyConfigChanged   = "com.gainey.fuckios.clipboard.configChanged";
static const char *const FCNotifyLogsChanged     = "com.gainey.fuckios.clipboard.logsChanged";
static const char *const FCNotifyPromptRequest   = "com.gainey.fuckios.clipboard.promptRequest";
static const char *const FCNotifyPromptAck       = "com.gainey.fuckios.clipboard.promptAck";
static const char *const FCNotifyPromptResponse  = "com.gainey.fuckios.clipboard.promptResponse";
static const char *const FCNotifyTestPromptRequest = "com.gainey.fuckios.clipboard.testPromptRequest";
static const char *const FCNotifyDismissTestPrompt = "com.gainey.fuckios.clipboard.dismissTestPrompt";
static const char *const FCNotifyDaemonProbeRequest = "com.gainey.fuckios.clipboard.daemonProbeRequest";
static const char *const FCNotifyDaemonProbeResponse = "com.gainey.fuckios.clipboard.daemonProbeResponse";

typedef NS_OPTIONS(uint8_t, FCDaemonProbeStatus) {
    FCDaemonProbeAlive = 1 << 0,
    FCDaemonProbeHooksInstalled = 1 << 1,
    FCDaemonProbePayloadReadable = 1 << 2,
    FCDaemonProbeReadsSupported = 1 << 3,
    FCDaemonProbeWritesSupported = 1 << 4,
};

/// General system pasteboard internal identifier in Pasteboard.framework.
static NSString *const FCGeneralPasteboardName   = @"com.apple.UIKit.pboard.general";

/// 配置、IPC 和弹窗共享的时间边界；数值保持原有业务规则。
static const NSInteger FCDefaultPromptTimeoutSeconds = 15;
static const NSInteger FCMinimumPromptTimeoutSeconds = 5;
static const NSInteger FCMaximumPromptTimeoutSeconds = 60;
static const NSInteger FCDefaultGraceWindowSeconds = 3;
static const NSInteger FCMaximumGraceWindowSeconds = 30;

/// Clipboard operation type.
typedef NS_ENUM(NSInteger, FCOperationType) {
    FCOperationRead  = 0,
    FCOperationWrite = 1,
};

/// 5-state permission policy (+ FollowDefault for per-app overrides).
/// - Ask:         Always prompt with the 4-button popup.
/// - AllowOnce:   Silently allow the next single operation, then automatically revert to Ask.
/// - BlockOnce:   Silently block the next single operation, then automatically revert to Ask.
/// - AlwaysAllow: Always allow silently.
/// - AlwaysBlock: Always block silently.
typedef NS_ENUM(NSInteger, FCPolicy) {
    FCPolicyFollowDefault = -1,
    FCPolicyAsk           = 0,
    FCPolicyAllowOnce     = 1,
    FCPolicyBlockOnce     = 2,
    FCPolicyAlwaysAllow   = 3,
    FCPolicyAlwaysBlock   = 4,
};

/// Popup button decision returned from SpringBoard to pasted.
typedef NS_ENUM(NSInteger, FCPromptDecision) {
    FCPromptDecisionAllowOnce   = 1,
    FCPromptDecisionBlockOnce   = 2,
    FCPromptDecisionAlwaysAllow = 3,
    FCPromptDecisionAlwaysBlock = 4,
    FCPromptDecisionTimeout     = 5,
    FCPromptDecisionLockedBlock = 6,
};

/// Log outcome recorded for Settings activity history.
typedef NS_ENUM(NSInteger, FCLogOutcome) {
    FCLogOutcomeAllowed           = 0,
    FCLogOutcomeAllowedOnce       = 1,
    FCLogOutcomeAllowedAlways     = 2,
    FCLogOutcomeBlocked           = 3,
    FCLogOutcomeBlockedOnce       = 4,
    FCLogOutcomeBlockedAlways     = 5,
    FCLogOutcomeBlockedTimeout    = 6,
    FCLogOutcomeBlockedLocked     = 7,
};

static inline NSString *FCOperationDisplayName(FCOperationType op) {
    return (op == FCOperationWrite) ? @"写入" : @"读取";
}

static inline NSString *FCPolicyDisplayName(FCPolicy policy) {
    switch (policy) {
        case FCPolicyFollowDefault: return @"跟随默认";
        case FCPolicyAsk:           return @"询问";
        case FCPolicyAllowOnce:     return @"允许一次";
        case FCPolicyBlockOnce:     return @"拦截";
        case FCPolicyAlwaysAllow:   return @"始终允许";
        case FCPolicyAlwaysBlock:   return @"始终拦截";
    }
    return @"询问";
}

static inline NSString *FCLogOutcomeDisplayName(FCLogOutcome outcome) {
    switch (outcome) {
        case FCLogOutcomeAllowed:        return @"已允许";
        case FCLogOutcomeAllowedOnce:    return @"允许一次";
        case FCLogOutcomeAllowedAlways:  return @"始终允许";
        case FCLogOutcomeBlocked:        return @"已拦截";
        case FCLogOutcomeBlockedOnce:    return @"拦截";
        case FCLogOutcomeBlockedAlways:  return @"始终拦截";
        case FCLogOutcomeBlockedTimeout: return @"超时拦截";
        case FCLogOutcomeBlockedLocked:  return @"锁屏拦截";
    }
    return @"已拦截";
}

static inline BOOL FCLogOutcomeIsAllowed(FCLogOutcome outcome) {
    return (outcome == FCLogOutcomeAllowed ||
            outcome == FCLogOutcomeAllowedOnce ||
            outcome == FCLogOutcomeAllowedAlways);
}

/** 统一已知弹窗决策的日志映射，保留调用端原有的未知值处理。
 * @param decision 弹窗决策。
 * @param fallback 未知决策使用的日志结果。
 * @returns 对应的日志结果。
 */
static inline FCLogOutcome FCLogOutcomeForPromptDecision(FCPromptDecision decision, FCLogOutcome fallback) {
    switch (decision) {
        case FCPromptDecisionAllowOnce:   return FCLogOutcomeAllowedOnce;
        case FCPromptDecisionBlockOnce:   return FCLogOutcomeBlockedOnce;
        case FCPromptDecisionAlwaysAllow: return FCLogOutcomeAllowedAlways;
        case FCPromptDecisionAlwaysBlock: return FCLogOutcomeBlockedAlways;
        case FCPromptDecisionTimeout:     return FCLogOutcomeBlockedTimeout;
        case FCPromptDecisionLockedBlock: return FCLogOutcomeBlockedLocked;
    }
    return fallback;
}

static inline NSString *FCFriendlyTypeDescription(NSString * _Nullable uti) {
    if (uti.length == 0) {
        return @"剪贴板数据";
    }
    NSString *lower = uti.lowercaseString;
    if ([lower containsString:@"plain-text"] || [lower containsString:@"utf8"] || [lower containsString:@"utf16"] || [lower isEqualToString:@"public.text"]) {
        return @"纯文本";
    }
    if ([lower containsString:@"url"] || [lower containsString:@"uri"]) {
        return @"网页链接";
    }
    if ([lower containsString:@"rtf"] || [lower containsString:@"html"]) {
        return @"富文本";
    }
    if ([lower containsString:@"image"] || [lower containsString:@"png"] || [lower containsString:@"jpeg"] || [lower containsString:@"jpg"] || [lower containsString:@"gif"] || [lower containsString:@"heic"] || [lower containsString:@"tiff"]) {
        return @"图片";
    }
    if ([lower containsString:@"color"]) {
        return @"颜色";
    }
    if ([lower containsString:@"movie"] || [lower containsString:@"video"] || [lower containsString:@"mpeg"]) {
        return @"视频";
    }
    if ([lower containsString:@"audio"] || [lower containsString:@"mp3"]) {
        return @"音频";
    }
    if ([lower containsString:@"pdf"]) {
        return @"PDF 文档";
    }
    if ([lower containsString:@"file-url"] || [lower containsString:@"vcard"]) {
        return @"文件/联系人";
    }
    return uti;
}

NS_ASSUME_NONNULL_END

#endif /* FC_TYPES_H */
