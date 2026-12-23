// 黑白名单、URL 订阅和拦截记录共用一份简洁的系统列表界面。
#pragma once
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
/** 按列表类型显示模块数据，输入和删除均使用统一配置存储。 */
@interface AFRulesListController : UITableViewController
/** 指定 blacklist、whitelist、subscriptions 或 logs 作为当前列表。 */
- (instancetype)initWithKind:(NSString *)kind;
@end
NS_ASSUME_NONNULL_END
