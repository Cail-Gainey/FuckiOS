// 应用跳转拦截模块配置与日志存储接口。
#ifndef AJ_CONFIG_STORE_H
#define AJ_CONFIG_STORE_H

#import <Foundation/Foundation.h>
#import "AJTypes.h"

NS_ASSUME_NONNULL_BEGIN

/** 管理应用跳转模块的全局开关、三层规则（配对/来源/目标）和拦截记录持久化。 */
@interface AJConfigStore : NSObject

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) AJPolicy defaultPolicy;
@property (nonatomic, assign) BOOL interceptURLScheme;
@property (nonatomic, assign) BOOL interceptUniversalLink;
@property (nonatomic, assign) BOOL interceptAppStore;
@property (nonatomic, assign) BOOL interceptDirectLaunch;
/** 开启时放行 Apple 系统进程作为来源或目标的跳转，默认开启。 */
@property (nonatomic, assign) BOOL filterSystemProcesses;
@property (nonatomic, assign) NSInteger promptTimeoutSeconds;
@property (nonatomic, assign) NSInteger onceGraceWindowSeconds;
@property (nonatomic, assign) BOOL autoBlockWhenLocked;
@property (nonatomic, assign) BOOL enableLogs;

/** 精确配对规则字典：键为 "sourceBundleID->targetBundleID"，值为 @(AJPolicy)。 */
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSNumber *> *pairRules;
/** 按来源 App 的默认规则字典：键为 sourceBundleID，值为 @(AJPolicy)。 */
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSNumber *> *sourceRules;
/** 按目标 App 的默认规则字典：键为 targetBundleID，值为 @(AJPolicy)。 */
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSNumber *> *targetRules;

+ (instancetype)sharedStore;

/** 从偏好域重新加载配置与规则。 */
- (void)reload;
/** 保存当前配置到偏好域并发送变更通知。 */
- (BOOL)saveAndNotify;

/** 查询指定“来源 → 目标”配对规则，未配置时返回 AJPolicyFollowDefault。 */
- (AJPolicy)pairPolicyForSource:(NSString *)sourceBundleID target:(NSString *)targetBundleID;
/** 设置或移除指定配对规则（AJPolicyFollowDefault 表示移除）并持久化通知。 */
- (void)setPairPolicy:(AJPolicy)policy forSource:(NSString *)sourceBundleID target:(NSString *)targetBundleID;

/** 查询指定来源 App 默认规则，未配置时返回 AJPolicyFollowDefault。 */
- (AJPolicy)sourcePolicyForBundleID:(NSString *)sourceBundleID;
/** 设置或移除指定来源 App 默认规则并持久化通知。 */
- (void)setSourcePolicy:(AJPolicy)policy forBundleID:(NSString *)sourceBundleID;

/** 查询指定目标 App 默认规则，未配置时返回 AJPolicyFollowDefault。 */
- (AJPolicy)targetPolicyForBundleID:(NSString *)targetBundleID;
/** 设置或移除指定目标 App 默认规则并持久化通知。 */
- (void)setTargetPolicy:(AJPolicy)policy forBundleID:(NSString *)targetBundleID;

/** 清除所有配对规则、来源规则与目标规则并通知生效。 */
- (void)resetAllRules;

/** 读取最近跳转日志（最新在前）。 */
- (NSArray<AJLogEntry *> *)readLogs;
/** 追加一条跳转日志（受 enableLogs 与容量上限约束）。 */
- (void)appendLogEntry:(AJLogEntry *)entry;
/** 清空全部跳转日志。 */
- (void)clearLogs;

@end

NS_ASSUME_NONNULL_END

#endif /* AJ_CONFIG_STORE_H */
