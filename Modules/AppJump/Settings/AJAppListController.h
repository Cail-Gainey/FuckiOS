// 应用跳转模块设置页：应用列表与选择器控制器接口。
#ifndef AJ_APP_LIST_CONTROLLER_H
#define AJ_APP_LIST_CONTROLLER_H

#import <UIKit/UIKit.h>
#import "AJAppInfo.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^AJAppSelectionHandler)(AJAppInfo *appInfo);

/** 浏览已安装应用以配置按应用默认规则，或作为配对规则选择器使用。 */
@interface AJAppListController : UITableViewController

/** 若设置回调，则点击应用时触发回调而不跳转详情页（用于新增配对规则选来源/目标）。 */
- (instancetype)initWithTitle:(nullable NSString *)title selectionHandler:(nullable AJAppSelectionHandler)handler;

@end

NS_ASSUME_NONNULL_END

#endif /* AJ_APP_LIST_CONTROLLER_H */
