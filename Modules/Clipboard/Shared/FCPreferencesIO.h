// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#ifndef FC_PREFERENCES_IO_H
#define FC_PREFERENCES_IO_H

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import "FCTypes.h"
#import "../../../Common/FIPreferencesIO.h"

NS_ASSUME_NONNULL_BEGIN

/** 读取前同步偏好，保持配置与 IPC 使用相同的域和用户范围。
 * @param key 偏好键。
 * @returns 保存的对象；不存在时返回 nil。
 */
static inline id _Nullable FCReadPreferenceObject(NSString *key) {
    return FIReadPreferenceObject(FCPreferencesDomain, FCPreferencesUser, key);
}

/** 写入后同步偏好；通知仍由调用方按原业务顺序发布。
 * @param key 偏好键。
 * @param value 保存的对象；nil 保留 CFPreferences 的删除语义。
 */
static inline void FCWritePreferenceObject(NSString *key, id _Nullable value) {
    if (!FIWritePreferenceObject(FCPreferencesDomain, FCPreferencesUser, key, value)) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ NSLog(@"[FuckiOS] 无法同步剪贴板配置"); });
    }
}

NS_ASSUME_NONNULL_END

#endif /* FC_PREFERENCES_IO_H */
