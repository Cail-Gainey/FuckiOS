// 不使用 KVC，不把未知返回类型当作对象调用。
#import "NFBulletinParser.h"
#import <objc/message.h>

/** 获取去掉类型修饰符后的编码首字符。 */
static char NFTypeCode(const char *type) {
    while (type && *type && strchr("rnNoORV", *type)) type++;
    return type ? *type : '\0';
}
BOOL NFPublishMethodIsCompatible(Method method) {
    if (!method || method_getNumberOfArguments(method) != 4) return NO;
    char *result = method_copyReturnType(method);
    char *bulletin = method_copyArgumentType(method, 2);
    char *destinations = method_copyArgumentType(method, 3);
    BOOL valid = NFTypeCode(result) == 'v' && NFTypeCode(bulletin) == '@' && NFTypeCode(destinations) == 'Q';
    free(result); free(bulletin); free(destinations);
    return valid;
}
/** 验证无参数对象 getter 后才允许 objc_msgSend。 */
static BOOL NFObjectGetterIsCompatible(Class cls, SEL selector) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    char *type = method_copyReturnType(method);
    BOOL valid = NFTypeCode(type) == '@';
    free(type);
    return valid;
}
BOOL NFBulletinClassIsCompatible(Class cls) {
    if (!cls) return NO;
    for (NSString *name in @[@"sectionID", @"categoryID", @"title", @"subtitle", @"message"]) {
        if (!NFObjectGetterIsCompatible(cls, NSSelectorFromString(name))) return NO;
    }
    return YES;
}
NSDictionary *NFParseBulletin(id bulletin) {
    if (!bulletin || !NFBulletinClassIsCompatible(object_getClass(bulletin))) return nil;
    @try {
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        for (NSString *name in @[@"sectionID", @"categoryID", @"title", @"subtitle", @"message"]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(bulletin, NSSelectorFromString(name));
            if (value && ![value isKindOfClass:NSString.class]) return nil;
            NSString *text = value ?: @"";
            NSUInteger limit = [name isEqualToString:@"sectionID"] || [name isEqualToString:@"categoryID"] ? 512 : 65536;
            if (text.length > limit) return nil;
            result[[name isEqualToString:@"sectionID"] ? @"bundleID" : name] = [text copy];
        }
        return [result[@"bundleID"] length] ? [result copy] : nil;
    } @catch (__unused NSException *exception) { return nil; }
}
