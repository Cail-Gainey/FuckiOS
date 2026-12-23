// 覆盖域名边界、订阅的原子替换与失败保留，以及跨应用日志分区。
#import "../Shared/AFConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"
#import "AFPreferencesShim.h"
#import <objc/runtime.h>

/** 注入下载结果的测试声明，调用生产订阅处理与持久化逻辑。 */
@interface AFSubscriptionDownload : NSObject
@property (nonatomic, copy) void (^completion)(NSData *, NSError *);
- (void)startURL:(NSURL *)url;
@end
static NSData *AFDownloadData;
static NSError *AFDownloadError;
static NSMutableArray *AFPendingDownloads;
static BOOL AFHoldDownloads;
static void AFFakeDownload(id receiver, SEL selector, NSURL *url) {
    if (AFHoldDownloads) [AFPendingDownloads addObject:receiver];
    else ((AFSubscriptionDownload *)receiver).completion(AFDownloadData, AFDownloadError);
}

static void AFRunSubscriptionTest(AFConfigStore *store, NSString *text, NSError *downloadError, BOOL success) {
    AFDownloadData = [text dataUsingEncoding:NSUTF8StringEncoding]; AFDownloadError = downloadError;
    __block BOOL finished = NO;
    NSDictionary *before = store.configuration[@"subscriptions"];
    [store updateSubscription:@"https://rules.example.test/hosts" completion:^(NSError *error) {
        AFCheck((error == nil) == success, @"Subscription success/failure result");
        AFCheck(NSThread.isMainThread, @"Subscription completes on main thread");
        if (!success) AFCheck([store.configuration[@"subscriptions"] isEqual:before], @"Failure preserves previous subscription");
        finished = YES;
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!finished && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    AFCheck(finished, @"Subscription callback finishes");
}

int main(void) {
    @autoreleasepool {
        AFTestReset();
        AFCheck([[AFRuleEngine normalizedDomain:@" HTTPS://Ads.Example.COM:443/path?q=1 "] isEqual:@"ads.example.com"], @"URL host and case normalized");
        AFCheck([[AFRuleEngine normalizedDomain:@"Example.com."] isEqual:@"example.com"], @"DNS terminal dot accepted");
        for (id invalid in @[@"localhost", @"127.0.0.1", @"-ads.example.com", @"example..com", @"*.example.com", @"a.example.com$third-party", @"ftp://example.com", @"https://user:pw@example.com", @"example.com..", @"bad example.com", @42]) {
            AFCheck(![AFRuleEngine normalizedDomain:invalid], [@"Invalid input rejected: " stringByAppendingFormat:@"%@", invalid]);
        }
        NSString *rules = @"\ufeff# comment\n0.0.0.0 Ads.Example.com track.example.com # comment\n::1 IPv6.example.com\n||mobile.example.com^\nplain.example.com\n@@||allow.example.com^\n||path.example.com/ads^\n||conditional.example.com^$script\n||wild*.example.com^\nhttps://url.example.com/ads\n1.2.3.4 mapped.example.com\ncosmetic.example.com##.banner\nexcept.example.com#@#.ad\n<script>html.example.com</script>\n[Adblock Plus 2.0]\n! metadata\n";
        NSSet *domains = [AFRuleEngine domainsFromText:rules];
        AFCheck([domains isEqual:[NSSet setWithArray:@[@"ads.example.com", @"track.example.com", @"ipv6.example.com", @"mobile.example.com", @"plain.example.com"]]], @"Strict hosts/ABP/plain parser does not widen conditional rules");
        AFRuleEngine *engine = [[AFRuleEngine alloc] initWithBlacklist:[NSSet setWithArray:@[@"example.com", @"deep.allowed.example.com"]]
            whitelist:[NSSet setWithArray:@[@"allowed.example.com"]]];
        AFCheck([engine shouldBlockDomain:@"ADS.Example.com."] && [engine shouldBlockURL:[NSURL URLWithString:@"https://a.b.example.com/x"]], @"Domain and all subdomains blocked");
        AFCheck(![engine shouldBlockDomain:@"deep.allowed.example.com"] && ![engine shouldBlockDomain:@"allowed.example.com"], @"White parent wins over deeper black rule");
        AFCheck(![engine shouldBlockDomain:@"notexample.com"] && ![engine shouldBlockDomain:@"example.com.attacker.test"]
            && ![engine shouldBlockURL:[NSURL URLWithString:@"file://example.com/path"]], @"Label boundary and HTTP scope");
        AFConfigStore *store = [AFConfigStore new];
        AFCheck(store.enabled && store.interceptSDK && store.enableLogs, @"Shared metadata defaults");
        AFCheck([store updateConfiguration:@{@"builtinEnabled": @NO, @"enableLogs": @NO}], @"Persist switches");
        NSError *error = nil;
        AFCheck([store addDomain:@"https://ads.example.com/path" whitelist:NO error:&error], @"Manual URL rule added");
        AFCheck(!store.enableLogs && [store.ruleEngine shouldBlockDomain:@"child.ads.example.com"], @"Rule edit preserves switches");
        AFCheck([store addDomain:@"ads.example.com" whitelist:YES error:&error] && ![store.ruleEngine shouldBlockDomain:@"ads.example.com"], @"Whitelist overrides manual block");
        AFCheck(![store addDomain:@"bad rule" whitelist:NO error:&error] && error, @"Invalid manual input leaves rules intact");
        NSDictionary *before = store.configuration;
        AFTestSetSynchronizeResult(NO);
        AFCheck(![store updateConfiguration:@{@"enabled": @NO}] && [store.configuration isEqual:before], @"Failed save keeps in-memory config");
        [store reload];
        AFCheck([store.configuration isEqual:before], @"Failed save rolls back pending CFPreferences cache before reload");
        AFTestSetSynchronizeResult(YES);
        AFConfigStore *another = [AFConfigStore new];
        [another updateConfiguration:@{@"interceptSDK": @NO}];
        [store updateConfiguration:@{@"enableLogs": @YES}];
        AFCheck(!store.interceptSDK, @"Merging latest config preserves edits from other store");
        AFCheck([store removeDomain:@"ads.example.com" whitelist:YES], @"Remove white rule");
        AFCheck([store.ruleEngine shouldBlockDomain:@"ads.example.com"], @"Black rule remains after white removed");

        Method start = class_getInstanceMethod(AFSubscriptionDownload.class, @selector(startURL:));
        method_setImplementation(start, (IMP)AFFakeDownload);
        AFRunSubscriptionTest(store, @"0.0.0.0 subscribed.example.com\n", nil, YES);
        AFCheck([store.ruleEngine shouldBlockDomain:@"subscribed.example.com"], @"Subscription merged into engine");
        AFRunSubscriptionTest(store, @"<html>not rules</html>", nil, NO);
        AFRunSubscriptionTest(store, nil, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil], NO);
        AFTestSetSynchronizeResult(NO);
        AFRunSubscriptionTest(store, @"replace.example.com", nil, NO);
        AFTestSetSynchronizeResult(YES);
        AFRunSubscriptionTest(store, @"replacement.example.com", nil, YES);
        AFCheck(![store.ruleEngine shouldBlockDomain:@"subscribed.example.com"] && [store.ruleEngine shouldBlockDomain:@"replacement.example.com"], @"Successful refresh replaces previous rules");
        AFHoldDownloads = YES; AFPendingDownloads = [NSMutableArray array];
        __block BOOL staleDone = NO;
        [store updateSubscription:@"https://rules.example.test/hosts" completion:^(NSError *result) { AFCheck(result != nil, @"Deleted in-flight update rejected"); staleDone = YES; }];
        AFCheck([store removeSubscription:@"https://rules.example.test/hosts"], @"Delete subscription");
        ((AFSubscriptionDownload *)AFPendingDownloads.firstObject).completion([@"stale.example.com" dataUsingEncoding:NSUTF8StringEncoding], nil);
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
        while (!staleDone && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        AFCheck(staleDone && [store.configuration[@"subscriptions"] count] == 0, @"Deleted subscription cannot reappear from old download");

        dispatch_apply(250, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t index) { [store appendBlockedDomain:@"logged.example.com" kind:@"request"]; });
        AFCheck([store readLogs].count == 200, @"Concurrent append capped to 200 entries");
        NSDictionary *log = [store readLogs].firstObject;
        AFCheck(!log[@"url"] && [log[@"domain"] isEqual:@"logged.example.com"], @"Logs store host only");
        NSDictionary *feature = FIAdFilterFeature();
        FIWritePreferenceObject(feature[@"domain"], feature[@"user"], @"FuckiOS.AdFilter.Logs.other.app", @[@{@"domain": @"other.example.com", @"bundleID": @"other.app", @"kind": @"request", @"timestamp": @(NSDate.date.timeIntervalSince1970 + 0.001)}]);
        AFCheck([[[store readLogs].firstObject objectForKey:@"bundleID"] isEqual:@"other.app"], @"Independent application log partitions merged by timestamp");
        // 清除时间必须晚于所有夹具记录。
        FIWritePreferenceObject(feature[@"domain"], feature[@"user"], @"FuckiOS.AdFilter.Logs.other.app", nil);
        AFCheck([store clearLogs] && [store readLogs].count == 0, @"Clear all app log partitions");
        [store updateConfiguration:@{@"enableLogs": @NO}]; [store appendBlockedDomain:@"ignored.example.com" kind:@"request"];
        AFCheck([store readLogs].count == 0, @"Logging switch respected");
        puts("PASS: domains/white priority, strict parser, config merge, subscription replacement/failure/deletion, concurrent partitioned logs");
    }
    return 0;
}
