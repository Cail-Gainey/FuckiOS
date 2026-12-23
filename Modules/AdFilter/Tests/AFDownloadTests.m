// 直接执行生产下载 delegate，验证 HTTP、格式、大小和重复完成的边界。
#import "AFPreferencesShim.h"

/** 生产下载类的测试声明，不替换下载后校验逻辑。 */
@interface AFSubscriptionDownload : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, copy) void (^completion)(NSData *, NSError *);
@end
/** 可观察取消次数的任务夹具。 */
@interface AFMockDownloadTask : NSObject
@property (nonatomic, strong) NSURLResponse *response;
@property (nonatomic, assign) NSUInteger cancellations;
/** 记录生产 delegate 发起的取消。 */
- (void)cancel;
@end
@implementation AFMockDownloadTask
- (void)cancel { self.cancellations++; }
@end

/** 会话结束夹具避免修改系统 sharedSession。 */
@interface AFMockSession : NSObject
/** 记录测试会话完成，不触发真实网络或全局会话变更。 */
- (void)finishTasksAndInvalidate;
@end
@implementation AFMockSession
- (void)finishTasksAndInvalidate {}
@end

static void AFVerifyDownload(NSURL *file, NSInteger status, NSString *mime, BOOL shouldSucceed) {
    AFSubscriptionDownload *download = [AFSubscriptionDownload new];
    AFMockDownloadTask *task = [AFMockDownloadTask new];
    if (status) task.response = [[NSHTTPURLResponse alloc] initWithURL:[NSURL URLWithString:@"https://rules.example.test/"] statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type": mime}];
    __block NSUInteger calls = 0;
    download.completion = ^(NSData *data, NSError *error) { AFCheck((data != nil && !error) == shouldSucceed, @"Download validates response/status/mime/size"); calls++; };
    [download URLSession:(id)[AFMockSession new] downloadTask:(id)task didFinishDownloadingToURL:file];
    [download URLSession:(id)[AFMockSession new] task:(id)task didCompleteWithError:nil];
    [download URLSession:(id)[AFMockSession new] task:(id)task didCompleteWithError:nil];
    AFCheck(calls == 1, @"Download completion called exactly once");
}

int main(void) {
    @autoreleasepool {
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *file = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"hosts"]];
        [@"0.0.0.0 ads.example.com\n" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
        AFVerifyDownload(file, 200, @"text/plain", YES);
        AFVerifyDownload(file, 404, @"text/plain", NO);
        AFVerifyDownload(file, 0, @"text/plain", NO);
        AFVerifyDownload(file, 200, @"text/html", NO);
        AFVerifyDownload(file, 200, @"application/json", NO);
        [[NSMutableData dataWithLength:10 * 1024 * 1024 + 1] writeToURL:file atomically:YES];
        AFVerifyDownload(file, 200, @"text/plain", NO);
        AFSubscriptionDownload *download = [AFSubscriptionDownload new];
        AFMockDownloadTask *task = [AFMockDownloadTask new];
        [download URLSession:(id)[AFMockSession new] downloadTask:(id)task didWriteData:1 totalBytesWritten:10 * 1024 * 1024 + 1 totalBytesExpectedToWrite:-1];
        AFCheck(task.cancellations == 1, @"Unknown-length oversized download cancelled during transfer");
        __block BOOL callback = NO;
        download.completion = ^(NSData *data, NSError *error) { AFCheck(error != nil && !data, @"Oversize cancellation preserves specific failure"); callback = YES; };
        [download URLSession:(id)[AFMockSession new] task:(id)task didCompleteWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]];
        AFCheck(callback, @"Cancelled download finishes");
        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
        puts("PASS: production download status/mime/size guards, streaming cancellation, one-shot completion");
    }
    return 0;
}
