// 只替换已经分发到横幅目的地的通知，通知中心和系统过滤流程保持原样。
#import "DNRuntime.h"
#import "DNPrivate.h"
#import "../Shared/DNConfigStore.h"
%group DynamicBanners
%hook SBNotificationBannerDestination
- (void)postNotificationRequest:(id)request {
    BOOL presented = NO;
    @try { presented = DNPresent(self, request); } @catch (__unused NSException *exception) {}
    if (presented) {
        // 有意替换原横幅：自定义窗口已成功显示；失败和不支持时必须调用原实现。
        return;
    }
    %orig;
}
- (void)withdrawNotificationRequest:(id)request {
    @try { DNWithdraw(request); } @catch (__unused NSException *exception) {}
    %orig;
}
%end
%end
%group DynamicUpdates
%hook SBNotificationBannerDestination
- (void)modifyNotificationRequest:(id)request {
    BOOL modified = NO;
    @try { modified = DNModify(self, request); } @catch (__unused NSException *exception) {}
    if (modified) return; // 已由自定义卡片接管，只更新卡片，避免重现系统横幅。
    %orig;
}
%end
%end
%group DynamicLock
%hook SBLockScreenManager
- (void)lockScreenViewControllerWillPresent {
    @try { DNHideForLock(); } @catch (__unused NSException *exception) {}
    %orig;
}
%end
%end
%ctor {
    @autoreleasepool {
        DNStartRuntime();
        if (![DNConfigStore.sharedStore.config[@"enabled"] boolValue] || !DNHasCapabilities()) return;
        %init(DynamicBanners);
        %init(DynamicLock);
        if (DNMethodMatches(NSClassFromString(@"SBNotificationBannerDestination"), NSSelectorFromString(@"modifyNotificationRequest:"), "v", "@")) {
            %init(DynamicUpdates);
        }
    }
}
