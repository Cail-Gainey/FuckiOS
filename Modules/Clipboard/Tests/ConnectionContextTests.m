// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "../Daemon/FCPasteboardHeaders.h"

/** 模拟 iOS 16 服务对象保存的连接，无需连接真实 XPC 服务。 */
@interface FCTestPasteboardServicer : NSObject
@property (nonatomic, strong) id clientToServerConnection;
@end
@implementation FCTestPasteboardServicer
@end

/** 连接上下文变化时立即失败，避免静默跳过权限检查。 */
static void FCCheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

int main(void) {
    @autoreleasepool {
        __block NSXPCConnection *currentConnection = nil;
        Method method = class_getClassMethod(NSXPCConnection.class, @selector(currentConnection));
        IMP original = method_setImplementation(method, imp_implementationWithBlock(^id(id cls) { return currentConnection; }));
        NSXPCConnection *client = [[NSXPCConnection alloc] initWithMachServiceName:@"com.gainey.fuckios.clipboard.test.client" options:0];
        NSXPCConnection *unrelated = [[NSXPCConnection alloc] initWithMachServiceName:@"com.gainey.fuckios.clipboard.test.other" options:0];
        FCTestPasteboardServicer *servicer = [[FCTestPasteboardServicer alloc] init];
        servicer.clientToServerConnection = client;
        FCCheck(FCConnectionForPasteboardTarget(servicer) == client, @"Bound connection survives missing thread context");
        currentConnection = unrelated;
        FCCheck(FCConnectionForPasteboardTarget(servicer) == client, @"Bound client wins over unrelated thread context");
        FCCheck(FCConnectionForPasteboardTarget([[NSObject alloc] init]) == unrelated, @"Older server keeps currentConnection fallback");
        servicer.clientToServerConnection = @42;
        FCCheck(FCConnectionForPasteboardTarget(servicer) == nil, @"Invalid bound value cannot use an unrelated caller");
        currentConnection = nil;
        FCCheck(FCConnectionForPasteboardTarget(servicer) == nil, @"Unknown caller does not invent an identity");
        method_setImplementation(method, original);
        puts("PASS: stored client connection, missing/unrelated context, older-server fallback, invalid peer");
    }
    return 0;
}
