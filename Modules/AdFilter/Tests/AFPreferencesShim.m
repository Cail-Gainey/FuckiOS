// 内存偏好夹具保留真实参数语义，并支持并发测试。
#import "AFPreferencesShim.h"
static NSMutableDictionary *AFValues;
static BOOL AFSuccess = YES;

void AFCheck(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
void AFTestReset(void) { AFValues = [NSMutableDictionary dictionary]; AFSuccess = YES; }
void AFTestSetSynchronizeResult(BOOL success) { AFSuccess = success; }
CFPropertyListRef AFTestCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) {
    AFCheck([(__bridge NSString *)domain isEqualToString:@"com.gainey.fuckios.adfilter"], @"Isolated preference domain");
    AFCheck(CFEqual(user, CFSTR("mobile")) && CFEqual(host, kCFPreferencesAnyHost), @"Mobile user and shared host");
    @synchronized(AFValues) { return CFBridgingRetain(AFValues[(__bridge NSString *)key]); }
}
void AFTestSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host) {
    @synchronized(AFValues) {
        if (value) AFValues[(__bridge NSString *)key] = (__bridge id)value;
        else [AFValues removeObjectForKey:(__bridge NSString *)key];
    }
}
Boolean AFTestSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host) { return AFSuccess; }
CFArrayRef AFTestCopyKeyList(CFStringRef domain, CFStringRef user, CFStringRef host) {
    @synchronized(AFValues) { return CFBridgingRetain(AFValues.allKeys); }
}
uint32_t AFTestNotifyPost(const char *name) { return NOTIFY_STATUS_OK; }
