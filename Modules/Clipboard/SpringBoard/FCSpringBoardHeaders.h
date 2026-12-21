// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#ifndef FC_SPRINGBOARD_HEADERS_H
#define FC_SPRINGBOARD_HEADERS_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface UIImage (FCPrivateIcons)
+ (nullable UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                                        format:(int)format
                                                         scale:(CGFloat)scale;
@end

@interface FCLSApplicationProxy : NSObject
+ (nullable instancetype)applicationProxyForIdentifier:(NSString *)identifier;
- (nullable NSString *)localizedName;
- (nullable NSString *)itemName;
@property (nonatomic, readonly, nullable) NSString *bundleIdentifier;
@end

@interface FCSBLockScreenManager : NSObject
+ (nullable instancetype)sharedInstance;
+ (nullable instancetype)sharedInstanceIfExists;
@property (nonatomic, readonly) BOOL isUILocked;
@property (nonatomic, readonly) BOOL isLockScreenVisible;
@end

@interface SpringBoard : UIApplication
- (void)applicationDidFinishLaunching:(id)application;
@end

NS_ASSUME_NONNULL_END

#endif /* FC_SPRINGBOARD_HEADERS_H */
