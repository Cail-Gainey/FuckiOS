// 应用跳转模块设置页：Preferences 与 LaunchServices 私有声明（不依赖剪贴板模块）。
#ifndef AJ_PREFERENCES_HEADERS_H
#define AJ_PREFERENCES_HEADERS_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AJPSCellType) {
    AJPSGroupCell    = 0,
    AJPSLinkCell     = 1,
    AJPSLinkListCell = 2,
    AJPSSwitchCell   = 6,
    AJPSButtonCell   = 13,
};

@interface PSSpecifier : NSObject
@property (nonatomic, strong, nullable) NSString *identifier;
@property (nonatomic, strong, nullable) NSString *name;
@property (nonatomic, assign) SEL buttonAction;
+ (instancetype)groupSpecifierWithName:(nullable NSString *)name;
+ (instancetype)preferenceSpecifierNamed:(nullable NSString *)name
                                  target:(nullable id)target
                                     set:(nullable SEL)setter
                                     get:(nullable SEL)getter
                                  detail:(nullable Class)detail
                                    cell:(NSInteger)cellType
                                    edit:(nullable Class)edit;
- (void)setProperty:(nullable id)value forKey:(NSString *)key;
- (nullable id)propertyForKey:(NSString *)key;
- (void)setValues:(NSArray *)values titles:(NSArray<NSString *> *)titles;
@end

@interface PSListController : UIViewController <UITableViewDelegate, UITableViewDataSource> {
    NSArray *_specifiers;
}
@property (nonatomic, strong, readonly) UITableView *table;
- (NSArray<PSSpecifier *> *)specifiers;
- (void)reloadSpecifiers;
- (nullable PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface AJPrefsLSApplicationProxy : NSObject
@property (nonatomic, readonly, nullable) NSString *bundleIdentifier;
@property (nonatomic, readonly, nullable) NSString *applicationType;
@property (nonatomic, readonly, nullable) NSArray<NSString *> *appTags;
+ (nullable instancetype)applicationProxyForIdentifier:(NSString *)identifier;
- (nullable NSString *)localizedName;
- (nullable NSString *)itemName;
@end

@interface AJPrefsLSApplicationWorkspace : NSObject
+ (nullable instancetype)defaultWorkspace;
- (nullable NSArray<AJPrefsLSApplicationProxy *> *)allInstalledApplications;
@end

@interface UIImage (AJPrefsPrivateIcons)
+ (nullable UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                                        format:(int)format
                                                         scale:(CGFloat)scale;
@end

NS_ASSUME_NONNULL_END

#endif /* AJ_PREFERENCES_HEADERS_H */
