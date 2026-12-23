// 模块偏好通道从统一元数据取域名与配置键，测试可覆盖底层读写。
#pragma once
#import "../../../Common/FIFeatureCatalog.h"
#import <notify.h>
static NSString * const NFStateKey = @"FuckiOS.NotiFilter.State.v1";
static NSString * const NFClearBeforeKey = @"FuckiOS.NotiFilter.ClearBefore.v1";
static NSString * const NFCategoryRequestKey = @"FuckiOS.NotiFilter.CategoryRequest.v1";
static const char *NFDataChanged = "com.gainey.fuckios.notifilter.dataChanged";
static const char *NFCategoryRequest = "com.gainey.fuckios.notifilter.categoryRequest";
static const char *NFLogsClearRequest = "com.gainey.fuckios.notifilter.logsClearRequest";
/** 同步失败时返回 nil，避免用缓存中的过期规则拦截通知。 */
static inline id NFReadPreference(NSString *key) {
    NSDictionary *feature = FINotiFilterFeature();
    CFStringRef domain = (__bridge CFStringRef)feature[@"domain"];
    CFStringRef user = (__bridge CFStringRef)feature[@"user"];
    if (!CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost)) return nil;
    CFPropertyListRef value = CFPreferencesCopyValue((__bridge CFStringRef)key, domain, user, kCFPreferencesAnyHost);
    return value ? CFBridgingRelease(value) : nil;
}
/** 写入 mobile 用户偏好并同步。 */
static inline BOOL NFWritePreference(NSString *key, id value) {
    NSDictionary *feature = FINotiFilterFeature();
    return FIWritePreferenceObject(feature[@"domain"], feature[@"user"], key, value);
}
