// 测试替换 CFPreferences 与 Darwin 发布，保证不修改宿主机配置。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#ifdef __cplusplus
extern "C" {
#endif
CFPropertyListRef NFTestCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) CF_RETURNS_RETAINED;
void NFTestSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host);
Boolean NFTestSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host);
uint32_t NFTestNotifyPost(const char *name);
#ifdef __cplusplus
}
#endif
#define CFPreferencesCopyValue NFTestCopyValue
#define CFPreferencesSetValue NFTestSetValue
#define CFPreferencesSynchronize NFTestSynchronize
#define notify_post NFTestNotifyPost
