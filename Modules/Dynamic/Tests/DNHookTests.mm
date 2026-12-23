// 执行生产 Logos Hook，锁定显示失败回退、成功替换、撤回原调用与锁屏先清 UI。
#define DNPresent DNTestPresent
#define DNModify DNTestModify
#define DNWithdraw DNTestWithdraw
#define DNHideForLock DNTestHideForLock
#define DNStartRuntime DNTestStartRuntime
#define DNHasCapabilities DNTestHasCapabilities
#include "DNTweak.generated.mm"
static BOOL gPresented, gModified, gThrow;
static NSUInteger gOriginal, gModifyOriginal, gWithdrawOriginal, gWithdrawUI, gLockUI, gLockOriginal;
BOOL DNTestPresent(id destination, id request) { if (gThrow) [NSException raise:@"UIFailure" format:@"test"]; return gPresented; }
BOOL DNTestModify(id destination, id request) { return gModified; }
void DNTestWithdraw(id request) { gWithdrawUI++; }
void DNTestHideForLock(void) { gLockUI++; }
void DNTestStartRuntime(void) {}
BOOL DNTestHasCapabilities(void) { return NO; }
@implementation DNConfigStore
+ (instancetype)sharedStore { return [self new]; }
- (NSDictionary *)config { return @{@"enabled": @NO}; }
- (void)reload {}
- (BOOL)setValue:(id)value forConfigKey:(NSString *)key { return NO; }
@end
/** SpringBoard 横幅方法替身，原实现只记录调用。 */
@interface SBNotificationBannerDestination : NSObject
- (void)postNotificationRequest:(id)request;
- (void)modifyNotificationRequest:(id)request;
- (void)withdrawNotificationRequest:(id)request;
@end
@implementation SBNotificationBannerDestination
- (void)postNotificationRequest:(id)request { gOriginal++; }
- (void)modifyNotificationRequest:(id)request { gModifyOriginal++; }
- (void)withdrawNotificationRequest:(id)request { if (gWithdrawUI != gWithdrawOriginal + 1) exit(1); gWithdrawOriginal++; }
@end
/** 锁屏原实现必须在 UI 清理之后执行。 */
@interface SBLockScreenManager : NSObject
- (void)lockScreenViewControllerWillPresent;
@end
@implementation SBLockScreenManager
- (void)lockScreenViewControllerWillPresent { if (gLockUI != gLockOriginal + 1) exit(1); gLockOriginal++; }
@end
static void Check(BOOL valid) { if (!valid) exit(1); }
int main(void) {
    @autoreleasepool {
        _logos_register_hook(SBNotificationBannerDestination.class, @selector(postNotificationRequest:), (IMP)&_logos_method$DynamicBanners$SBNotificationBannerDestination$postNotificationRequest$, (IMP *)&_logos_orig$DynamicBanners$SBNotificationBannerDestination$postNotificationRequest$);
        _logos_register_hook(SBNotificationBannerDestination.class, @selector(withdrawNotificationRequest:), (IMP)&_logos_method$DynamicBanners$SBNotificationBannerDestination$withdrawNotificationRequest$, (IMP *)&_logos_orig$DynamicBanners$SBNotificationBannerDestination$withdrawNotificationRequest$);
        _logos_register_hook(SBNotificationBannerDestination.class, @selector(modifyNotificationRequest:), (IMP)&_logos_method$DynamicUpdates$SBNotificationBannerDestination$modifyNotificationRequest$, (IMP *)&_logos_orig$DynamicUpdates$SBNotificationBannerDestination$modifyNotificationRequest$);
        _logos_register_hook(SBLockScreenManager.class, @selector(lockScreenViewControllerWillPresent), (IMP)&_logos_method$DynamicLock$SBLockScreenManager$lockScreenViewControllerWillPresent, (IMP *)&_logos_orig$DynamicLock$SBLockScreenManager$lockScreenViewControllerWillPresent);
        SBNotificationBannerDestination *banner = [SBNotificationBannerDestination new];
        [banner postNotificationRequest:@"unsupported"]; Check(gOriginal == 1);
        gPresented = YES; [banner postNotificationRequest:@"shown"]; Check(gOriginal == 1);
        gPresented = NO; [banner postNotificationRequest:@"failed"]; Check(gOriginal == 2);
        gThrow = YES; [banner postNotificationRequest:@"exception"]; Check(gOriginal == 3); gThrow = NO;
        [banner modifyNotificationRequest:@"native"]; Check(gModifyOriginal == 1);
        gModified = YES; [banner modifyNotificationRequest:@"island"]; Check(gModifyOriginal == 1);
        [banner withdrawNotificationRequest:@"read"]; Check(gWithdrawOriginal == 1 && gWithdrawUI == 1);
        [[SBLockScreenManager new] lockScreenViewControllerWillPresent]; Check(gLockOriginal == 1 && gLockUI == 1);
        puts("PASS: production Dynamic Logos hooks preserve native fallback, avoid duplicate banners, withdraw originals and hide before lock");
    }
    return 0;
}
