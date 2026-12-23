// 测试专用内存偏好替身，确保本机回归测试不读写宿主机用户偏好。
#ifndef AJ_PREFS_TEST_SHIM_H
#define AJ_PREFS_TEST_SHIM_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

static NSMutableDictionary<NSString *, id> *AJTestPrefBackingStore(void) {
    static NSMutableDictionary<NSString *, id> *store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        store = [NSMutableDictionary dictionary];
    });
    return store;
}

static inline void AJResetTestPrefs(void) {
    [AJTestPrefBackingStore() removeAllObjects];
}

static inline id _Nullable AJReadPref(NSString *key) {
    return AJTestPrefBackingStore()[key];
}

static inline BOOL AJWritePref(NSString *key, id _Nullable value) {
    if (value) {
        AJTestPrefBackingStore()[key] = value;
    } else {
        [AJTestPrefBackingStore() removeObjectForKey:key];
    }
    return YES;
}

NS_ASSUME_NONNULL_END

#endif /* AJ_PREFS_TEST_SHIM_H */
