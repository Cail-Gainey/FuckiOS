// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>

/** 重置内存中的偏好和调用记录，使测试不读取或改写真实配置。 */
void FCTestResetPreferences(void);
/** 模拟不同进程的当前用户，用于验证 daemon 与界面不会读写不同偏好槽位。 */
void FCTestSetCurrentPreferenceUser(NSString *user);
/** @param key 偏好键。 @param value 预置值；nil 表示删除。 */
void FCTestSetStoredPreference(NSString *key, id value);
/** @param key 偏好键。 @returns 内存中的偏好值。 */
id FCTestStoredPreference(NSString *key);
/** @returns 偏好访问及通知发布的调用顺序。 */
NSArray<NSString *> *FCTestPreferenceEvents(void);

/** 偏好读写替身保留 CF 所有权语义，并检查域、用户和主机范围。 */
CFPropertyListRef FCTestPreferencesCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) CF_RETURNS_RETAINED;
void FCTestPreferencesSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host);
Boolean FCTestPreferencesSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host);
uint32_t FCTestNotifyPost(const char *name);

#define CFPreferencesCopyValue FCTestPreferencesCopyValue
#define CFPreferencesSetValue FCTestPreferencesSetValue
#define CFPreferencesSynchronize FCTestPreferencesSynchronize
#define notify_post FCTestNotifyPost
