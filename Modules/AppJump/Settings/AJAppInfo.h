// 应用跳转模块设置页：已安装应用信息模型与图标缓存接口。
#ifndef AJ_APP_INFO_H
#define AJ_APP_INFO_H

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/** 设置页展示单个已安装应用的轻量模型。 */
@interface AJAppInfo : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, assign) BOOL isSystemApp;

/** 枚举设备可见已安装应用（第三方优先、按名称排序）。 */
+ (NSArray<AJAppInfo *> *)loadInstalledApplications;
/** 查询并缓存应用图标；私有方法不可用时返回 nil。 */
+ (nullable UIImage *)iconForBundleID:(NSString *)bundleID;
/** 根据 BundleID 查询本地化显示名称，查询失败时返回 BundleID。 */
+ (NSString *)displayNameForBundleID:(NSString *)bundleID;

@end

NS_ASSUME_NONNULL_END

#endif /* AJ_APP_INFO_H */
