// 第三方 App 内部广告拦截入口；系统进程、扩展、关闭和不支持的系统不安装 Hook。
#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>
#import "AFBlockingProtocol.h"
#import "AFSDKHooks.h"
#import "AFRuntime.h"
#import "../Shared/AFConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"

static atomic_bool AFSDKScanScheduled;
static void AFImageAdded(const struct mach_header *header, intptr_t slide) {
    // dyld 回调只排队，不在 loader 锁中访问 Objective-C SDK 类或安装 Hook。
    if (atomic_exchange(&AFSDKScanScheduled, true)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        atomic_store(&AFSDKScanScheduled, false);
        AFInstallSDKHooks();
    });
}

void AFInitializeForApplication(NSInteger major, NSBundle *bundle, AFConfigStore *store) {
    NSString *identifier = bundle.bundleIdentifier;
    if (!FIFeatureSupportsMajorVersion(FIAdFilterFeature(), major) || !AFNetworkAPIsAvailable()
        || !identifier.length || [identifier hasPrefix:@"com.apple."]
        || ![bundle.bundleURL.pathExtension isEqualToString:@"app"]) return;
    if (!store.enabled) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        AFConfigureBlockingProtocol(store.ruleEngine, store.enableLogs);
        if (!AFInstallNetworkHooks()) return;
        if (store.interceptSDK) {
            AFInstallSDKHooks();
            _dyld_register_func_for_add_image(AFImageAdded);
        }
    });
}

#ifndef AF_RUNTIME_TESTING
__attribute__((constructor)) static void AFInitialize(void) {
    @autoreleasepool {
        AFInitializeForApplication(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            NSBundle.mainBundle, AFConfigStore.sharedStore);
    }
}
#endif
