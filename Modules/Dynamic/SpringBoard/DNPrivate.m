// 签名检查与类型检查保护 SpringBoard，不使用 KVC 读取未知私有字段。
#import "DNPrivate.h"
#import <objc/message.h>

/** 去掉 Objective-C 类型修饰符，仅接受明确的类型编码。 */
static const char *DNType(const char *type) { while (type && *type && strchr("rnNoORV", *type)) type++; return type ?: ""; }
BOOL DNMethodMatches(Class cls, SEL selector, const char *result, const char *arguments) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!method || method_getNumberOfArguments(method) != strlen(arguments) + 2) return NO;
    char *raw = method_copyReturnType(method);
    const char *type = DNType(raw);
    BOOL valid = result[0] == 'b' ? (*type == 'B' || *type == 'c')
        : *type == result[0] && (result[0] != '@' || type[1] != '?');
    free(raw);
    for (NSUInteger index = 0; valid && index < strlen(arguments); index++) {
        raw = method_copyArgumentType(method, (unsigned int)index + 2); type = DNType(raw);
        if (arguments[index] == 'b') valid = *type == 'B' || *type == 'c';
        else if (arguments[index] == '%') valid = strcmp(type, "@?") == 0;
        else valid = *type == arguments[index] && (arguments[index] != '@' || type[1] != '?');
        free(raw);
    }
    return valid;
}
id DNObject(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || !DNMethodMatches(object_getClass(object), selector, "@", "")) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(object, selector); }
    @catch (__unused NSException *exception) { return nil; }
}
BOOL DNIsLocked(void) {
    Class cls = NSClassFromString(@"SBLockScreenManager");
    if (!DNMethodMatches(object_getClass(cls), NSSelectorFromString(@"sharedInstance"), "@", "")) return YES;
    @try {
        id manager = ((id (*)(id, SEL))objc_msgSend)(cls, NSSelectorFromString(@"sharedInstance"));
        if (!DNMethodMatches(object_getClass(manager), NSSelectorFromString(@"isUILocked"), "b", "")) return YES;
        return ((BOOL (*)(id, SEL))objc_msgSend)(manager, NSSelectorFromString(@"isUILocked"));
    } @catch (__unused NSException *exception) { return YES; }
}
BOOL DNHasCapabilities(void) {
    if (!DNDeviceSupported(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion, DNMachineIdentifier())) return NO;
    Class banner = NSClassFromString(@"SBNotificationBannerDestination"), request = NSClassFromString(@"NCNotificationRequest");
    Class content = NSClassFromString(@"NCNotificationContent"), lock = NSClassFromString(@"SBLockScreenManager");
    if (!DNMethodMatches(banner, NSSelectorFromString(@"postNotificationRequest:"), "v", "@")
        || !DNMethodMatches(banner, NSSelectorFromString(@"withdrawNotificationRequest:"), "v", "@")
        || !DNMethodMatches(banner, NSSelectorFromString(@"canReceiveNotificationRequest:"), "b", "@")
        || !DNMethodMatches(banner, NSSelectorFromString(@"_isContentSuppressedForNotificationRequest:"), "b", "@")
        || !DNMethodMatches(object_getClass(lock), NSSelectorFromString(@"sharedInstance"), "@", "")
        || !DNMethodMatches(lock, NSSelectorFromString(@"isUILocked"), "b", "")
        || !DNMethodMatches(lock, NSSelectorFromString(@"lockScreenViewControllerWillPresent"), "v", "")) return NO;
    for (NSString *name in @[@"sectionIdentifier", @"notificationIdentifier", @"content", @"defaultAction"])
        if (!DNMethodMatches(request, NSSelectorFromString(name), "@", "")) return NO;
    for (NSString *name in @[@"title", @"message"])
        if (!DNMethodMatches(content, NSSelectorFromString(name), "@", "")) return NO;
    return YES;
}
DNNotice *DNParseRequest(id request, NSDictionary *config) {
    Class cls = NSClassFromString(@"NCNotificationRequest");
    if (!cls || ![request isKindOfClass:cls]) return nil;
    id bundle = DNObject(request, @"sectionIdentifier"), identifier = DNObject(request, @"notificationIdentifier");
    id content = DNObject(request, @"content"), title = DNObject(content, @"title"), body = DNObject(content, @"message");
    Class contentClass = NSClassFromString(@"NCNotificationContent");
    if (!contentClass || ![content isKindOfClass:contentClass] || ![bundle isKindOfClass:NSString.class] || ![identifier isKindOfClass:NSString.class] || ![bundle length]
        || ![identifier length] || [bundle length] > 512 || [identifier length] > 512
        || (title && ![title isKindOfClass:NSString.class]) || (body && ![body isKindOfClass:NSString.class])
        || [title length] > 8192 || [body length] > 8192) return nil;
    DNNotice *notice = [DNNotice new]; notice.bundle = bundle; notice.identifier = identifier;
    notice.title = title ?: @""; notice.body = body ?: @""; notice.request = request;
    if ([bundle isEqualToString:@"com.apple.MobileSMS"] && [config[@"verification"] boolValue])
        notice.code = DNVerificationCode([NSString stringWithFormat:@"%@ %@", notice.title, notice.body]);
    return notice;
}
