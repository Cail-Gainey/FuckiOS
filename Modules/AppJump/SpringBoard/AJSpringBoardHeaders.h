// 应用跳转模块：SpringBoard 与 FrontBoard 私有类最小声明。
#ifndef AJ_SPRINGBOARD_HEADERS_H
#define AJ_SPRINGBOARD_HEADERS_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/** FrontBoard 串行调度队列最小接口。 */
@interface AJFBSSerialQueue : NSObject
- (void)performAsync:(void (^)(void))block;
@end

/** FrontBoard 进程描述最小接口。 */
@interface AJFBProcess : NSObject
@property (nonatomic, readonly, copy, nullable) NSString *bundleIdentifier;
@property (nonatomic, readonly) pid_t pid;
@end

/** FrontBoard 打开应用选项最小接口。 */
@interface AJFBSOpenApplicationOptions : NSObject
@property (nonatomic, readonly, copy, nullable) NSDictionary<NSString *, id> *dictionary;
@property (nonatomic, readonly, nullable) NSURL *url;
@end

/** FrontBoard 系统服务最小接口。 */
@interface FBSystemService : NSObject
@property (nonatomic, readonly, nullable) AJFBSSerialQueue *queue;
- (void)_activateBundleID:(nullable NSString *)bundleID
                requestID:(nullable id)requestID
                isTrusted:(BOOL)isTrusted
                  options:(nullable id)options
                   source:(nullable id)source
           originalSource:(nullable id)originalSource
               withResult:(nullable void (^)(NSError * _Nullable error))result;
@end

/** 锁屏状态管理器最小接口。 */
@interface AJSBLockScreenManager : NSObject
+ (nullable instancetype)sharedInstance;
+ (nullable instancetype)sharedInstanceIfExists;
@property (nonatomic, readonly) BOOL isUILocked;
@property (nonatomic, readonly) BOOL isLockScreenVisible;
@end

/** LaunchServices 应用代理最小接口。 */
@interface AJLSApplicationProxy : NSObject
+ (nullable instancetype)applicationProxyForIdentifier:(NSString *)identifier;
- (nullable NSString *)localizedName;
- (nullable NSString *)itemName;
@end

/** 私有应用图标获取接口，运行时须先校验 respondsToSelector。 */
@interface UIImage (AJPrivateIcons)
+ (nullable UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                                        format:(int)format
                                                         scale:(CGFloat)scale;
@end

@interface SpringBoard : UIApplication
- (void)applicationDidFinishLaunching:(id)application;
@end

NS_ASSUME_NONNULL_END

#endif /* AJ_SPRINGBOARD_HEADERS_H */
