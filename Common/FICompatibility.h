#ifndef FC_COMPATIBILITY_H
#define FC_COMPATIBILITY_H

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

/** 检查 void 方法的参数均可由 arm64 字长传递，拒绝浮点与按值结构体。 */
static inline BOOL FIMethodHasWordArguments(Method _Nullable method, NSUInteger maximumArguments) {
    if (!method) return NO;
    char *returnType = method_copyReturnType(method);
    const char *returnCursor = returnType;
    while (returnCursor && *returnCursor && strchr("rnNoORV", *returnCursor)) returnCursor++;
    BOOL valid = returnCursor && returnCursor[0] == 'v';
    free(returnType);
    unsigned int count = method_getNumberOfArguments(method);
    if (!valid || count < 3 || count - 2 > maximumArguments) return NO;
    for (unsigned int index = 2; index < count; index++) {
        char *type = method_copyArgumentType(method, index);
        const char *cursor = type;
        while (cursor && *cursor && strchr("rnNoORV", *cursor)) cursor++;
        valid = cursor && *cursor && strchr("@#:BcCsSiIlLqQ*^", *cursor);
        free(type);
        if (!valid) return NO;
    }
    return YES;
}

/** 保留私有 API 的原有回退，同时让每个失败位置仅报告一次，避免高频日志。
 * @param exception 被捕获的兼容异常。
 * @param context 失败位置及操作说明。
 * @param onceToken 调用位置专用的静态令牌。
 */
static inline void FCLogCompatibilityException(NSException *exception, NSString *context, dispatch_once_t *onceToken) {
    dispatch_once(onceToken, ^{
        NSLog(@"[FuckClip] 兼容调用失败（%@）：%@，%@", context, exception.name, exception.reason ?: @"无详细原因");
    });
}

NS_ASSUME_NONNULL_END

#endif /* FC_COMPATIBILITY_H */
