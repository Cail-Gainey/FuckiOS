// 配置仅保存控件值，通知内容始终不写磁盘。
#pragma once
#import "DNState.h"
/** 设置和 SpringBoard 共享的独立配置域。 */
@interface DNConfigStore : NSObject
@property (atomic, copy, readonly) NSDictionary *config;
/** 返回进程内配置快照。 */
+ (instancetype)sharedStore;
/** 重新读取最新持久化配置。 */
- (void)reload;
/** 修改合法字段并通知运行时刷新。 */
- (BOOL)setValue:(id)value forConfigKey:(NSString *)key;
@end
