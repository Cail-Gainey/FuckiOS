// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "PreferencesShim.h"
#import "../Shared/FCTypes.h"

static NSMutableDictionary *preferences;
static NSMutableArray<NSString *> *events;
static NSString *currentPreferenceUser;

/** 将 CFPreferences 的用户范围映射为独立存储，保留真实 API 的隔离语义。 */
static NSString *FCTestStorageKey(NSString *key, CFStringRef user) {
    NSString *username = CFEqual(user, kCFPreferencesCurrentUser) ? currentPreferenceUser : (__bridge NSString *)user;
    return [NSString stringWithFormat:@"%@:%@", username, key];
}

void FCTestResetPreferences(void) {
    preferences = [NSMutableDictionary dictionary];
    events = [NSMutableArray array];
    currentPreferenceUser = @"mobile";
}

void FCTestSetCurrentPreferenceUser(NSString *user) {
    currentPreferenceUser = [user copy];
}

void FCTestSetStoredPreference(NSString *key, id value) {
    @synchronized (preferences) {
        preferences[FCTestStorageKey(key, (__bridge CFStringRef)FCPreferencesUser)] = value;
    }
}

id FCTestStoredPreference(NSString *key) {
    @synchronized (preferences) {
        return preferences[FCTestStorageKey(key, (__bridge CFStringRef)FCPreferencesUser)];
    }
}

NSArray<NSString *> *FCTestPreferenceEvents(void) {
    @synchronized (preferences) {
        return [events copy];
    }
}

/** 保证配置、请求和日志都使用界面的 mobile 用户作用域。 */
static void FCCheckPreferenceScope(CFStringRef domain, CFStringRef user, CFStringRef host) {
    if (!CFEqual(domain, (__bridge CFStringRef)FCPreferencesDomain) ||
        (!CFEqual(user, (__bridge CFStringRef)FCPreferencesUser) && !CFEqual(user, kCFPreferencesCurrentUser)) ||
        !CFEqual(host, kCFPreferencesAnyHost)) {
        fprintf(stderr, "FAIL: preference scope changed\n");
        exit(1);
    }
}

CFPropertyListRef FCTestPreferencesCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) {
    FCCheckPreferenceScope(domain, user, host);
    @synchronized (preferences) {
        [events addObject:@"copy"];
        return CFBridgingRetain(preferences[FCTestStorageKey((__bridge NSString *)key, user)]);
    }
}

void FCTestPreferencesSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host) {
    FCCheckPreferenceScope(domain, user, host);
    @synchronized (preferences) {
        [events addObject:@"set"];
        preferences[FCTestStorageKey((__bridge NSString *)key, user)] = (__bridge id)value;
    }
}

Boolean FCTestPreferencesSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host) {
    FCCheckPreferenceScope(domain, user, host);
    @synchronized (preferences) { [events addObject:@"sync"]; }
    return true;
}

uint32_t FCTestNotifyPost(const char *name) {
    @synchronized (preferences) {
        [events addObject:[@"notify:" stringByAppendingString:[NSString stringWithUTF8String:name]]];
    }
    return NOTIFY_STATUS_OK;
}
