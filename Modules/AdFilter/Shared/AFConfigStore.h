// 广告模块的独立配置、订阅与按应用分区的拦截日志。
#pragma once
#import <Foundation/Foundation.h>
#import "AFRuleEngine.h"

NS_ASSUME_NONNULL_BEGIN

/** 统一偏好配置；网络订阅在完整下载、解析及持久化成功后替换。 */
@interface AFConfigStore : NSObject
@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly) BOOL interceptSDK;
@property (nonatomic, readonly) BOOL enableLogs;
/** 返回当前进程共享配置存储。 */
+ (instancetype)sharedStore;
/** 从跨进程偏好重载配置，不修改现有运行时规则快照。 */
- (void)reload;
/** 返回经过类型校验的不可变配置。 */
- (NSDictionary *)configuration;
/** 合并最新持久配置，只在同步成功后更新内存并通知。 */
- (BOOL)updateConfiguration:(NSDictionary *)changes;
/** 从内置、订阅及手工规则创建不可变域名索引。 */
- (AFRuleEngine *)ruleEngine;
/** 规范化输入并加入黑名单或白名单；失败时返回具体错误。 */
- (BOOL)addDomain:(NSString *)input whitelist:(BOOL)white error:(NSError *_Nullable *_Nullable)error;
/** 移除手工规则，不修改内置或订阅数据。 */
- (BOOL)removeDomain:(NSString *)domain whitelist:(BOOL)white;
/** 下载并原子替换一个 HTTP(S) 订阅；失败保留原规则，主线程回调。 */
- (void)updateSubscription:(NSString *)input completion:(void (^)(NSError *_Nullable error))completion;
/** 删除订阅及其专属规则。 */
- (BOOL)removeSubscription:(NSString *)url;
/** 追加域名或 SDK 名称，不保存完整 URL；各应用独立日志键避免互相覆盖。 */
- (void)appendBlockedDomain:(NSString *)domain kind:(NSString *)kind;
/** 合并各应用日志并返回最近的 200 条。 */
- (NSArray<NSDictionary *> *)readLogs;
/** 清空当前可见日志，持久化清除时间防止并发旧日志重现。 */
- (BOOL)clearLogs;
@end

/** 广告取消统一使用 URL loading 标准错误，供协议与 SDK 回调共用。 */
FOUNDATION_EXPORT NSError *AFBlockedError(void);

NS_ASSUME_NONNULL_END
