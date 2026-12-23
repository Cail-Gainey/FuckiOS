// 回归测试隔离系统偏好与 Darwin 通知，避免修改宿主机状态。
#pragma once
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
CFPropertyListRef AFTestCopyValue(CFStringRef, CFStringRef, CFStringRef, CFStringRef) CF_RETURNS_RETAINED;
void AFTestSetValue(CFStringRef, CFPropertyListRef, CFStringRef, CFStringRef, CFStringRef);
Boolean AFTestSynchronize(CFStringRef, CFStringRef, CFStringRef);
CFArrayRef AFTestCopyKeyList(CFStringRef, CFStringRef, CFStringRef) CF_RETURNS_RETAINED;
uint32_t AFTestNotifyPost(const char *);
#define CFPreferencesCopyValue AFTestCopyValue
#define CFPreferencesSetValue AFTestSetValue
#define CFPreferencesSynchronize AFTestSynchronize
#define CFPreferencesCopyKeyList AFTestCopyKeyList
#define notify_post AFTestNotifyPost

/** 测试断言失败时打印证据并停止当前用例。 */
void AFCheck(BOOL condition, NSString *message);
/** 清空隔离偏好、通知和保存失败状态。 */
void AFTestReset(void);
/** 指定同步是否成功，覆盖持久化失败分支。 */
void AFTestSetSynchronizeResult(BOOL success);
