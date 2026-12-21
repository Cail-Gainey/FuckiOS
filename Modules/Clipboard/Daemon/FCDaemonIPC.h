// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import "../Shared/FCTypes.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^FCDecisionCallback)(BOOL allowed, FCLogOutcome outcome);

/// Daemon-side coordinator in `pasted`:
/// - Evaluates per-app & global rules (including single-use AllowOnce/BlockOnce auto-revert)
/// - Coalesces concurrent requests from the same app + operation onto a single popup
/// - Caches short-lived "once" grace/cooldown windows to prevent multi-representation popup spam
/// - Communicates asynchronously with SpringBoard (never blocking pasted's XPC queue!)
/// - Falls back to CFUserNotification if SpringBoard does not ACK (e.g. Safe Mode)
@interface FCDaemonIPC : NSObject

+ (instancetype)sharedIPC;

/** 记录实际安装的 Hook 数量，供测试入口验证真实拦截链路。
 * @param count 已安装的 Hook 数量。
 */
- (void)setInstalledHookCount:(NSUInteger)count;

/** 绑定只读能力检查，功能关闭时也能响应设置页的一次性探测。 */
- (void)setCapabilityProvider:(FCDaemonProbeStatus (^)(void))provider;

/// Evaluates an incoming clipboard operation asynchronously.
/// `callback` may be invoked immediately (sync) for fast-path Allow/Block rules,
/// or asynchronously on a background queue once the user answers the popup.
- (void)evaluateOperation:(FCOperationType)operation
                 bundleID:(NSString *)bundleID
          fallbackAppName:(nullable NSString *)fallbackAppName
            isApplication:(BOOL)isApplication
           pasteboardUUID:(nullable NSString *)pasteboardUUID
                itemIndex:(NSUInteger)itemIndex
                 dataType:(nullable NSString *)dataType
                  preview:(nullable NSString *)preview
          isAuthenticated:(BOOL)isAuthenticated
               completion:(FCDecisionCallback)callback;

/// Caches the most recent allowed write text preview in memory for subsequent Read prompts.
- (void)updateLastClipboardPreview:(nullable NSString *)preview dataType:(nullable NSString *)dataType;
- (nullable NSString *)cachedClipboardPreview;

/// Tracks a brief read-approval token for iOS 16 native paste prompt de-duplication.
- (BOOL)hasRecentReadApprovalForPID:(pid_t)pid;
- (void)markRecentReadApprovalForPID:(pid_t)pid;

@end

NS_ASSUME_NONNULL_END
