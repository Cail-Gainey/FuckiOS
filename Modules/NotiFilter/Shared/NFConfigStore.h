// 配置原子快照、类别发现与最多 500 条本地记录。
#pragma once
#import "NFRuleEngine.h"
NS_ASSUME_NONNULL_BEGIN
/** 设置与运行时各自持有配置快照；只有 SpringBoard 负责追加发现数据。 */
@interface NFConfigStore : NSObject
@property (atomic, copy, readonly, nullable) NSDictionary *config;
/** 返回进程内共享存储并加载配置。 */
+ (instancetype)sharedStore;
/** 重新加载配置；损坏配置置空，规则引擎随即放行。 */
- (void)reload;
/** 基于最新持久化配置修改一个字段，成功后发送实时重载通知。 */
- (BOOL)setValue:(id)value forConfigKey:(NSString *)key;
/** 修改单个应用开关，保留其他应用规则。 */
- (BOOL)setFiltering:(BOOL)enabled forBundleID:(NSString *)bundle;
/** 修改类别开关，空类别仅按关键词判断。 */
- (BOOL)setCategory:(NSString *)category allowed:(BOOL)allowed forBundleID:(NSString *)bundle;
/** 保存类别自定义备注。 */
- (BOOL)setNote:(NSString *)note forCategory:(NSString *)category bundleID:(NSString *)bundle;
/** 读取持久化类别目录（bundleID → categoryID → 示例标题）。 */
- (NSDictionary *)readCategories;
/** 读取最近命中记录，自动应用跨进程清空时间。 */
- (NSArray<NSDictionary *> *)readLogs;
/** 清空记录，以时间界限消除与运行时批量写入的竞态。 */
- (BOOL)clearLogs;
/** 合并已注册类别，不在通知发布队列执行磁盘写入。 */
- (void)recordCategories:(NSArray<NSString *> *)categories forBundleID:(NSString *)bundle;
/** 记录已解析通知的类别与命中结果；不保存正文或验证码标题。 */
- (void)recordNotification:(NSDictionary *)notification decision:(nullable NSDictionary *)decision;
/** 将有界缓冲写入偏好；运行时自动批量调用，测试可主动等待完成。 */
- (BOOL)flushPending;
@end
NS_ASSUME_NONNULL_END
