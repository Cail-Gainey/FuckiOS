// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import "FCTypes.h"

NS_ASSUME_NONNULL_BEGIN

/// Per-app policy pair (Read & Write independently configurable).
@interface FCAppRule : NSObject
@property (nonatomic, assign) FCPolicy readPolicy;
@property (nonatomic, assign) FCPolicy writePolicy;

+ (instancetype)ruleWithRead:(FCPolicy)readPolicy write:(FCPolicy)writePolicy;
+ (instancetype)defaultFollowingRule;
- (NSDictionary<NSString *, NSNumber *> *)toDictionary;
+ (instancetype)fromDictionary:(nullable NSDictionary *)dict;
- (BOOL)isDefault;
@end

/// Single clipboard interception log entry.
@interface FCLogEntry : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, assign) FCOperationType operation;
@property (nonatomic, assign) FCLogOutcome outcome;
@property (nonatomic, copy) NSString *dataType;
@property (nonatomic, copy, nullable) NSString *preview;
@property (nonatomic, assign) NSTimeInterval timestamp;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(nullable NSDictionary *)dict;
@end

/// Sandbox-safe shared configuration & log store backed by CFPreferences (`com.apple.Pasteboard`).
@interface FCConfigStore : NSObject

+ (instancetype)sharedStore;

/// Reloads configuration from cfprefsd (call on Darwin configChanged notification).
- (void)reload;

/// Global toggles & defaults
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) FCPolicy defaultReadPolicy;
@property (nonatomic, assign) FCPolicy defaultWritePolicy;
@property (nonatomic, assign) BOOL showContentPreview;
@property (nonatomic, assign) NSInteger promptTimeoutSeconds;     // default: 15
@property (nonatomic, assign) NSInteger onceGraceWindowSeconds;   // default: 3
@property (nonatomic, assign) BOOL autoBlockWhenLocked;           // default: YES
@property (nonatomic, assign) BOOL bypassIOS16NativeAlert;        // default: YES
@property (nonatomic, assign) BOOL allowAuthenticatedPaste;       // default: NO
@property (nonatomic, assign) BOOL strictBlockMetadata;           // default: YES
@property (nonatomic, assign) BOOL ignoreSystemDaemons;           // default: YES
/// 开启后直接放行已识别系统服务，默认关闭以保留既有规则。
@property (nonatomic, assign) BOOL filterSystemServices;
@property (nonatomic, assign) BOOL enableLogs;                    // default: YES

/// Per-app rules
- (FCAppRule *)ruleForBundleID:(NSString *)bundleID;
- (FCPolicy)effectivePolicyForBundleID:(NSString *)bundleID operation:(FCOperationType)operation;
- (void)setPolicy:(FCPolicy)policy forBundleID:(NSString *)bundleID operation:(FCOperationType)operation;
- (void)setRule:(FCAppRule *)rule forBundleID:(NSString *)bundleID;
- (void)removeRuleForBundleID:(NSString *)bundleID;
- (void)resetAllAppRules;
- (NSDictionary<NSString *, FCAppRule *> *)allConfiguredRules;

/// System exemption helpers
- (BOOL)isCriticalSystemProcess:(NSString *)bundleID;
- (BOOL)shouldIgnoreBundleID:(NSString *)bundleID isApplication:(BOOL)isApp;
/** 使用服务标识与已解析的进程名过滤系统服务，保留普通应用规则。
 * @param bundleID 已解析的调用者标识。
 * @param processName 进程名称；无法获取时为 nil。
 * @param isApp 是否识别为应用。
 * @returns 是否直接放行。
 */
- (BOOL)shouldIgnoreBundleID:(NSString *)bundleID processName:(nullable NSString *)processName isApplication:(BOOL)isApp;

/// Saves current config to CFPreferences and broadcasts Darwin notification.
- (void)saveAndNotify;

/// Activity logs (ring buffer, newest first, max 200 entries)
- (NSArray<FCLogEntry *> *)recentLogs;
- (void)appendLogEntry:(FCLogEntry *)entry;
- (void)clearLogs;

@end

NS_ASSUME_NONNULL_END
