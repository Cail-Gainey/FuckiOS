// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import "LoggingShim.h"
#import "../Shared/FCCompatibility.h"

static NSMutableArray<NSString *> *messages;

void FCTestLog(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    @synchronized (messages) { [messages addObject:message]; }
}

NSArray<NSString *> *FCTestLogMessages(void) {
    @synchronized (messages) { return [messages copy]; }
}

int main(void) {
    @autoreleasepool {
        messages = [NSMutableArray array];
        NSException *exception = [NSException exceptionWithName:@"TestException" reason:@"private API unavailable" userInfo:nil];
        static dispatch_once_t firstLocation;
        dispatch_apply(100, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t index) {
            FCLogCompatibilityException(exception, @"first", &firstLocation);
        });
        static dispatch_once_t secondLocation;
        FCLogCompatibilityException(exception, @"second", &secondLocation);
        NSArray<NSString *> *logs = FCTestLogMessages();
        if (logs.count != 2 || ![logs.firstObject containsString:@"TestException"] ||
            ![logs.firstObject containsString:@"private API unavailable"]) {
            fprintf(stderr, "FAIL: compatibility diagnostics must preserve evidence and log once per location\n");
            return 1;
        }
        puts("PASS: concurrent compatibility diagnostics log once per location and preserve evidence");
    }
    return 0;
}
