// 单个应用的总开关、类别开关和自定义备注。
#pragma once
#import <UIKit/UIKit.h>
/** 合并已注册、已观察与已有规则中的类别。 */
@interface NFAppDetailController : UITableViewController
/** 使用应用标识和显示名称创建设置页。 */
- (instancetype)initWithBundleID:(NSString *)bundle name:(NSString *)name;
@end
