// 运行时测试不访问用户偏好或注册真实系统通知监听。
#pragma once
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
CFPropertyListRef DNTestCopy(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) CF_RETURNS_RETAINED;
void DNTestSet(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host);
Boolean DNTestSync(CFStringRef domain, CFStringRef user, CFStringRef host);
uint32_t DNTestRegisterDispatch(const char *name, int *token, dispatch_queue_t queue, void (^handler)(int));
uint32_t DNTestRegisterCheck(const char *name, int *token);
uint32_t DNTestPost(const char *name);
#define CFPreferencesCopyValue DNTestCopy
#define CFPreferencesSetValue DNTestSet
#define CFPreferencesSynchronize DNTestSync
#define notify_register_dispatch DNTestRegisterDispatch
#define notify_register_check DNTestRegisterCheck
#define notify_post DNTestPost
