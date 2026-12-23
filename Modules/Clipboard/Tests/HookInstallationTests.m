// 执行生产 Hook 安装器，验证 oneway 读写方法、原实现和不兼容签名的处理。
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "../../../Common/FICompatibility.h"

static BOOL enabled = YES;
static NSUInteger installedHooks;
static NSUInteger interceptedCalls;
static NSUInteger originalCalls;

/** 只替代安装器依赖的配置与计数，不改写生产签名检查。 */
@interface FCConfigStore : NSObject
+ (instancetype)sharedStore;
- (BOOL)enabled;
@end
@implementation FCConfigStore
+ (instancetype)sharedStore { static FCConfigStore *store; if (!store) store = [self new]; return store; }
- (BOOL)enabled { return enabled; }
@end

/** 保存生产安装器实际报告的 Hook 数量。 */
@interface FCDaemonIPC : NSObject
+ (instancetype)sharedIPC;
- (void)setInstalledHookCount:(NSUInteger)count;
@end
@implementation FCDaemonIPC
+ (instancetype)sharedIPC { static FCDaemonIPC *ipc; if (!ipc) ipc = [self new]; return ipc; }
- (void)setInstalledHookCount:(NSUInteger)count { installedHooks = count; }
@end

#include "HookInstallationTypes.inc"

/** 替代权限弹窗，核对生产 trampoline 传入的参数并调用保存的原实现。 */
static void FCHandleInterceptedCall(FCHookMetadata *meta, id target, const uintptr_t *arguments) {
    if (meta.argCount != 2 || meta.objectArgMask != 3 || meta.completionArgIdx != 1 || !meta.origIMP) {
        fprintf(stderr, "FAIL: hook must retain argument metadata and original implementation\n");
        exit(1);
    }
    if ((meta.kind == FCHookKindSavePasteboard && meta.collectionArgIdx != 0)
        || (meta.kind == FCHookKindReadItem && meta.nameArgIdx != 0)) {
        fprintf(stderr, "FAIL: read and write argument slots must match the selector\n");
        exit(1);
    }
    interceptedCalls++;
    ((void (*)(id, SEL, uintptr_t, uintptr_t))meta.origIMP)(target, meta.selector, arguments[0], arguments[1]);
}

/** 原生粘贴授权去重不属于此测试；读写 Hook 仍执行完整生产安装流程。 */
static void FCHookIOS16NativeAuthMethodIfPresent(Class cls, Method method, NSString *name) {}

/** 用 Objective-C runtime 替代 Substrate，真正替换方法并返回原实现。 */
static void MSHookMessageEx(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, selector);
    *original = method_setImplementation(method, replacement);
}

#include "HookInstallationProduction.inc"

/** 模拟 XPC 协议中的 oneway 读取与写入入口。 */
@interface FCTestOnewayServer : NSObject
- (oneway void)savePasteboard:(id)collection completionBlock:(void (^)(void))completion;
- (oneway void)requestItemFromPasteboardWithName:(id)name completionBlock:(void (^)(void))completion;
@end
@implementation FCTestOnewayServer
- (oneway void)savePasteboard:(id)collection completionBlock:(void (^)(void))completion { originalCalls++; completion(); }
- (oneway void)requestItemFromPasteboardWithName:(id)name completionBlock:(void (^)(void))completion { originalCalls++; completion(); }
@end

/** 普通 void 方法仍应按同一流程安装。 */
@interface FCTestVoidServer : NSObject
- (void)savePasteboard:(id)collection completionBlock:(void (^)(void))completion;
- (void)requestItemFromPasteboardWithName:(id)name completionBlock:(void (^)(void))completion;
@end
@implementation FCTestVoidServer
- (void)savePasteboard:(id)collection completionBlock:(void (^)(void))completion { originalCalls++; completion(); }
- (void)requestItemFromPasteboardWithName:(id)name completionBlock:(void (^)(void))completion { originalCalls++; completion(); }
@end

/** 子类通过父类提供真实剪贴板入口。 */
@interface FCTestInheritedServer : FCTestVoidServer
@end
@implementation FCTestInheritedServer
@end

/** 浮点参数与对象返回值不能套用字长传参 trampoline。 */
@interface FCTestUnsafeServer : NSObject
- (void)savePasteboard:(double)value completionBlock:(void (^)(void))completion;
- (id)requestItemFromPasteboardWithName:(id)name completionBlock:(void (^)(void))completion;
@end
@implementation FCTestUnsafeServer
- (void)savePasteboard:(double)value completionBlock:(void (^)(void))completion { originalCalls++; completion(); }
- (id)requestItemFromPasteboardWithName:(id)name completionBlock:(void (^)(void))completion { originalCalls++; completion(); return name; }
@end

/** Hook 安装回归立即失败，避免仅验证能力探测而遗漏真实安装器。 */
static void FCCheck(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}

int main(void) {
    @autoreleasepool {
        SEL write = @selector(savePasteboard:completionBlock:);
        Method method = class_getInstanceMethod(FCTestOnewayServer.class, write);
        char *returnType = method_copyReturnType(method);
        FCCheck(returnType && strcmp(returnType, "Vv") == 0, "fixture has the oneway void encoding");
        free(returnType);
        FCCheck(FIMethodHasWordArguments(method, FCMaxHookArgs), "probe accepts the oneway write method");

        enabled = NO;
        FCHookPasteboardServerClass(FCTestOnewayServer.class);
        FCCheck(installedHooks == 0, "disabled module installs no hooks");
        enabled = YES;
        FCHookPasteboardServerClass(FCTestOnewayServer.class);
        FCCheck(installedHooks == 2, "installer hooks both oneway read and write methods accepted by probe");

        __block NSUInteger completions = 0;
        FCTestOnewayServer *server = [FCTestOnewayServer new];
        [server savePasteboard:@[] completionBlock:^{ completions++; }];
        [server requestItemFromPasteboardWithName:@"general" completionBlock:^{ completions++; }];
        FCCheck(interceptedCalls == 2 && originalCalls == 2 && completions == 2,
                "oneway read and write enter the trampoline and preserve original callbacks");
        FCHookPasteboardServerClass(FCTestOnewayServer.class);
        FCCheck(installedHooks == 2, "repeated discovery does not hook the same class twice");

        FCHookPasteboardServerClass(FCTestInheritedServer.class);
        FCCheck(installedHooks == 4, "inherited plain void read and write methods remain supported");
        FCTestInheritedServer *inherited = [FCTestInheritedServer new];
        [inherited savePasteboard:@[] completionBlock:^{ completions++; }];
        [inherited requestItemFromPasteboardWithName:@"general" completionBlock:^{ completions++; }];
        FCCheck(interceptedCalls == 4 && originalCalls == 4 && completions == 4,
                "plain void methods preserve original implementations and callbacks");
        FCHookPasteboardServerClass(FCTestUnsafeServer.class);
        FCCheck(installedHooks == 4, "unsafe argument and return types install no hooks");
        FCTestUnsafeServer *unsafe = [FCTestUnsafeServer new];
        [unsafe savePasteboard:1.5 completionBlock:^{ completions++; }];
        FCCheck([[unsafe requestItemFromPasteboardWithName:@"general" completionBlock:^{ completions++; }] isEqual:@"general"],
                "rejected method keeps its object return value");
        FCCheck(interceptedCalls == 4 && originalCalls == 6 && completions == 6,
                "rejected methods execute their original implementations");
        puts("PASS: production installer hooks oneway and inherited void read/write methods, rejects unsafe signatures, preserves originals");
    }
    return 0;
}
