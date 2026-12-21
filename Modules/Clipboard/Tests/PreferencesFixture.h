// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import "PreferencesDeclarations.h"

/** 记录真实导航方法的推入结果，不创建 UIKit 窗口。 */
@interface FCTestNavigationController : NSObject
@property (nonatomic, strong) id lastController;
@property (nonatomic, assign) NSUInteger pushCount;
- (void)pushViewController:(id)controller animated:(BOOL)animated;
@end

/** 表格替身仅记录选择取消，保持点击路由的调用形态。 */
@interface UITableView : NSObject
@property (nonatomic, assign) NSUInteger deselectionCount;
- (void)deselectRowAtIndexPath:(NSIndexPath *)indexPath animated:(BOOL)animated;
@end

/** 为设置控制器提供说明项和导航状态，动作主体来自生产代码。 */
@interface PSListController : NSObject {
    NSArray<PSSpecifier *> *_specifiers;
}
@property (nonatomic, strong) FCTestNavigationController *navigationController;
@property (nonatomic, assign) NSUInteger defaultSelectionCount;
- (NSArray<PSSpecifier *> *)specifiers;
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
@end

/** 应用和日志页面替身用于验证推入的是对应页面类。 */
@interface FCAppListController : NSObject
@end
@interface FCLogListController : NSObject
@end
@interface FCRootListController : PSListController
@end

/** 测试只读取这些未执行的动作标识，实际动作保持在生产控制器中。 */
@interface NSObject (FCTestUninvokedPreferenceActions)
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (void)triggerTestPopup;
- (void)confirmResetAllRules;
- (void)dismissTestPrompts:(NSNotification *)notification;
@end
