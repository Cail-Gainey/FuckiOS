// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#ifndef FC_PREFERENCES_HEADERS_H
#define FC_PREFERENCES_HEADERS_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Minimal self-contained declarations for Apple's private Preferences.framework
// so Prefs compiles cleanly with any Theos or Xcode iOS SDK.

typedef NS_ENUM(NSInteger, PSCellType) {
    PSGroupCell = 0,
    PSLinkCell = 1,
    PSLinkListCell = 2,
    PSListItemCell = 3,
    PSTitleValueCell = 4,
    PSSliderCell = 5,
    PSSwitchCell = 6,
    PSStaticTextCell = 7,
    PSEditTextCell = 8,
    PSSegmentCell = 9,
    PSGiantIconCell = 10,
    PSGiantCell = 11,
    PSSecureEditTextCell = 12,
    PSButtonCell = 13,
    PSEditTextViewCell = 14,
};

@interface PSSpecifier : NSObject
@property (nonatomic, strong, nullable) NSString *name;
@property (nonatomic, strong, nullable) NSString *identifier;
@property (nonatomic, assign) PSCellType cellType;
@property (nonatomic, assign, nullable) Class detailControllerClass;
@property (nonatomic, assign, nullable) SEL buttonAction;
+ (instancetype)preferenceSpecifierNamed:(nullable NSString *)title
                                  target:(nullable id)target
                                     set:(nullable SEL)set
                                     get:(nullable SEL)get
                                  detail:(nullable Class)detail
                                    cell:(PSCellType)cell
                                    edit:(nullable Class)edit;
+ (instancetype)groupSpecifierWithName:(nullable NSString *)name;
+ (instancetype)emptyGroupSpecifier;
- (void)setProperty:(nullable id)value forKey:(NSString *)key;
- (nullable id)propertyForKey:(NSString *)key;
- (void)setValues:(NSArray *)values titles:(NSArray<NSString *> *)titles;
@end

@interface PSListController : UIViewController <UITableViewDelegate, UITableViewDataSource> {
    NSArray<PSSpecifier *> *_specifiers;
}
@property (nonatomic, strong, readonly) UITableView *table;
- (NSArray<PSSpecifier *> *)specifiers;
- (nullable PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath;
- (void)reloadSpecifiers;
- (void)reloadSpecifierID:(NSString *)specifierID animated:(BOOL)animated;
- (nullable id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(nullable id)value specifier:(PSSpecifier *)specifier;
@end

@interface UIImage (FCPrefsPrivateIcons)
+ (nullable UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                                        format:(int)format
                                                         scale:(CGFloat)scale;
@end

@interface FCPrefsLSApplicationProxy : NSObject
@property (nonatomic, readonly, nullable) NSString *bundleIdentifier;
@property (nonatomic, readonly, nullable) NSString *applicationType; // "User" / "System" / "Hidden"
@property (nonatomic, readonly, nullable) NSArray<NSString *> *appTags;
- (nullable NSString *)localizedName;
- (nullable NSString *)itemName;
@end

@interface FCPrefsLSApplicationWorkspace : NSObject
+ (nullable instancetype)defaultWorkspace;
- (nullable NSArray<FCPrefsLSApplicationProxy *> *)allInstalledApplications;
@end

NS_ASSUME_NONNULL_END

#endif /* FC_PREFERENCES_HEADERS_H */
