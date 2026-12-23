// 拦截时故意不调用原加载：向 URL loading client 发送一次取消错误。
#import "AFBlockingProtocol.h"
#import "../Shared/AFConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"
#import <objc/runtime.h>

extern void MSHookMessageEx(Class, SEL, IMP, IMP *);
static AFRuleEngine *AFActiveRules;
static BOOL AFActiveLogs;

void AFConfigureBlockingProtocol(AFRuleEngine *engine, BOOL enableLogs) {
    AFActiveRules = engine;
    AFActiveLogs = enableLogs;
}

BOOL AFNetworkAPIsAvailable(void) {
    return FIAdFilterAPIsAvailable();
}

@interface AFBlockingProtocol ()
@property (nonatomic, assign) BOOL finished;
@end

@implementation AFBlockingProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return [AFActiveRules shouldBlockURL:request.URL]; }
+ (BOOL)canInitWithTask:(NSURLSessionTask *)task { return [self canInitWithRequest:task.currentRequest ?: task.originalRequest]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    @synchronized(self) {
        if (self.finished) return;
        self.finished = YES;
        [self.client URLProtocol:self didFailWithError:AFBlockedError()];
    }
    if (AFActiveLogs) {
        NSString *domain = self.request.URL.host.lowercaseString;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [[AFConfigStore sharedStore] appendBlockedDomain:domain kind:@"request"];
        });
    }
}
- (void)stopLoading { @synchronized(self) { self.finished = YES; } }
@end

BOOL AFInstallNetworkHooks(void) {
    if (!AFNetworkAPIsAvailable()) return NO;
    static BOOL success;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 类簇的具体 getter 可能覆盖基类；分别核对 getter 所属类并去重。
        NSArray *configs = @[NSURLSessionConfiguration.defaultSessionConfiguration, NSURLSessionConfiguration.ephemeralSessionConfiguration];
        NSMutableSet *installed = [NSMutableSet set];
        for (NSURLSessionConfiguration *config in configs) {
            Class cls = object_getClass(config);
            SEL selector = @selector(protocolClasses);
            Method method = class_getInstanceMethod(cls, selector);
            if (!method || method_getNumberOfArguments(method) != 2) continue;
            char *returnType = method_copyReturnType(method);
            BOOL valid = returnType && returnType[0] == '@';
            free(returnType);
            if (!valid) continue;
            // 找到真正声明该实现的类，避免继承方法被不同配置重复 Hook。
            while (class_getSuperclass(cls) && class_getInstanceMethod(class_getSuperclass(cls), selector) == method) cls = class_getSuperclass(cls);
            NSString *key = NSStringFromClass(cls);
            if ([installed containsObject:key]) continue;
            [installed addObject:key];
            __block IMP original = NULL;
            IMP replacement = imp_implementationWithBlock(^NSArray *(NSURLSessionConfiguration *receiver) {
                NSArray *protocols = ((id (*)(id, SEL))original)(receiver, selector);
                // background sessions 不支持自定义 NSURLProtocol。
                if (receiver.identifier.length || [protocols containsObject:AFBlockingProtocol.class]) return protocols;
                NSMutableArray *result = [NSMutableArray arrayWithObject:AFBlockingProtocol.class];
                if ([protocols isKindOfClass:NSArray.class]) [result addObjectsFromArray:protocols];
                return [result copy];
            });
            MSHookMessageEx(cls, selector, replacement, &original);
        }
        success = installed.count && [NSURLProtocol registerClass:AFBlockingProtocol.class];
    });
    return success;
}
