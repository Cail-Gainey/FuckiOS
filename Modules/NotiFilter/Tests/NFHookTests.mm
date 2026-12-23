// 执行 Logos 生成的生产 Hook，验证原调用、嵌套去重与异常后的深度恢复。
#define NFShouldBlockBulletin NFTestShouldBlockBulletin
#define NFHasCoreCapabilities NFTestHasCoreCapabilities
#define NFStartRuntime NFTestStartRuntime
#include "NFTweak.generated.mm"

static NSUInteger gDecisions, gPublished, gRequests;
static BOOL gBlock, gThrow;

/** Hook 决策替身仅控制结果，其余部分运行生产 Logos 代码。 */
BOOL NFTestShouldBlockBulletin(id bulletin) { gDecisions++; return gBlock; }
BOOL NFTestHasCoreCapabilities(void) { return NO; }
void NFTestStartRuntime(void) {}
CFPropertyListRef NFTestCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) { return NULL; }
void NFTestSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host) {}
Boolean NFTestSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host) { return YES; }
uint32_t NFTestNotifyPost(const char *name) { return NOTIFY_STATUS_OK; }

/** 两个原发布入口嵌套，模拟 BulletinBoard 中的发布转发。 */
@interface BBServer : NSObject
- (void)publishBulletin:(id)bulletin destinations:(unsigned long long)destinations;
- (void)publishBulletinRequest:(id)bulletin destinations:(unsigned long long)destinations;
@end
@implementation BBServer
- (void)publishBulletin:(id)bulletin destinations:(unsigned long long)destinations {
    gPublished++;
    if (gThrow) [NSException raise:@"Original" format:@"Original failure"];
    [self publishBulletinRequest:bulletin destinations:destinations];
}
- (void)publishBulletinRequest:(id)bulletin destinations:(unsigned long long)destinations { gRequests++; }
@end
/** 失败即退出，避免漏检重复发布或去重状态未恢复。 */
static void Check(BOOL valid) { if (!valid) { fputs("FAIL: production NotiFilter hook\n", stderr); exit(1); } }
int main(void) {
    @autoreleasepool {
        _logos_register_hook(BBServer.class, @selector(publishBulletin:destinations:),
            (IMP)&_logos_method$NFBulletinPublish$BBServer$publishBulletin$destinations$,
            (IMP *)&_logos_orig$NFBulletinPublish$BBServer$publishBulletin$destinations$);
        _logos_register_hook(BBServer.class, @selector(publishBulletinRequest:destinations:),
            (IMP)&_logos_method$NFBulletinRequestPublish$BBServer$publishBulletinRequest$destinations$,
            (IMP *)&_logos_orig$NFBulletinRequestPublish$BBServer$publishBulletinRequest$destinations$);
        BBServer *server = [BBServer new];
        [server publishBulletin:@"allowed" destinations:1];
        Check(gDecisions == 1 && gPublished == 1 && gRequests == 1 && gNFPublishDepth == 0);
        gBlock = YES; [server publishBulletin:@"blocked" destinations:1];
        Check(gDecisions == 2 && gPublished == 1 && gRequests == 1);
        gBlock = NO; [server publishBulletinRequest:@"direct" destinations:1];
        Check(gDecisions == 3 && gRequests == 2);
        gThrow = YES;
        @try { [server publishBulletin:@"throws" destinations:1]; Check(NO); }
        @catch (NSException *exception) { Check([exception.name isEqual:@"Original"]); }
        Check(gNFPublishDepth == 0);
        gThrow = NO; [server publishBulletin:@"recovered" destinations:1];
        Check(gDecisions == 5 && gPublished == 3 && gRequests == 3 && gNFPublishDepth == 0);
        puts("PASS: production Logos hooks preserve originals, block matches, deduplicate nested entry points and restore depth after exceptions");
    }
    return 0;
}
