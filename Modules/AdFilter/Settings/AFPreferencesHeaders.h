// 广告模块设置仅使用现有 PreferenceLoader 的最小声明，不引用其他功能模块。
#pragma once
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, AFPSCellType) {
    AFPSGroupCell = 0, AFPSLinkCell = 1, AFPSSwitchCell = 6,
};

/** PreferenceLoader 的必要 specifier 声明；私有 API 兼容性待实机验证。 */
@interface PSSpecifier : NSObject
@property (nonatomic, copy, nullable) NSString *identifier;
+ (instancetype)groupSpecifierWithName:(nullable NSString *)name;
+ (instancetype)preferenceSpecifierNamed:(nullable NSString *)name target:(nullable id)target
    set:(nullable SEL)setter get:(nullable SEL)getter detail:(nullable Class)detail cell:(NSInteger)cell edit:(nullable Class)edit;
- (void)setProperty:(nullable id)value forKey:(NSString *)key;
- (nullable id)propertyForKey:(NSString *)key;
@end

/** 唯一设置 bundle 中广告子页使用的列表基类。 */
@interface PSListController : UIViewController <UITableViewDelegate, UITableViewDataSource> {
    NSArray *_specifiers;
}
@property (nonatomic, strong, readonly) UITableView *table;
- (NSArray *)specifiers;
- (void)reloadSpecifiers;
- (nullable PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath;
@end
NS_ASSUME_NONNULL_END
