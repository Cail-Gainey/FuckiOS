// 应用跳转模块偏好读写封装，复用公共层 CFPreferences 工具并支持测试替身。
#ifndef AJ_PREFERENCES_IO_H
#define AJ_PREFERENCES_IO_H

#import "AJTypes.h"

#ifndef AJ_PREFS_OVERRIDDEN
#import "../../../Common/FIPreferencesIO.h"

NS_ASSUME_NONNULL_BEGIN

/** 读取应用跳转模块指定偏好键。 */
static inline id _Nullable AJReadPref(NSString *key) {
    return FIReadPreferenceObject(AJPrefsDomain, AJPrefsUser, key);
}

/** 写入并同步应用跳转模块指定偏好键。 */
static inline BOOL AJWritePref(NSString *key, id _Nullable value) {
    return FIWritePreferenceObject(AJPrefsDomain, AJPrefsUser, key, value);
}

NS_ASSUME_NONNULL_END
#endif /* AJ_PREFS_OVERRIDDEN */

#endif /* AJ_PREFERENCES_IO_H */
