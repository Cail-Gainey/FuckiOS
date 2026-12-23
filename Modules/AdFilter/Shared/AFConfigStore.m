// 配置只保存独立模块状态；日志按 bundle ID 分区，避免跨应用读改写同一数组。
#import "AFConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"
#import "../../../Common/FIPaths.h"
#import <notify.h>

static const NSUInteger AFMaximumSubscriptionBytes = 10 * 1024 * 1024;
static NSString *const AFLogPrefix = @"FuckiOS.AdFilter.Logs.";
static NSString *const AFLogClearKey = @"FuckiOS.AdFilter.LogsClearedAt";

NSError *AFBlockedError(void) {
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled
        userInfo:@{NSLocalizedDescriptionKey: @"广告加载已拦截"}];
}

static NSError *AFConfigurationError(NSString *message) {
    return [NSError errorWithDomain:@"com.gainey.fuckios.adfilter" code:1
        userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSArray<NSString *> *AFValidDomains(id raw) {
    if (![raw isKindOfClass:NSArray.class]) return @[];
    NSMutableSet *domains = [NSMutableSet set];
    for (id value in raw) {
        NSString *domain = [AFRuleEngine normalizedDomain:value];
        if (domain) [domains addObject:domain];
    }
    return [domains.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

static NSDictionary *AFSanitizedConfiguration(id raw) {
    NSDictionary *input = [raw isKindOfClass:NSDictionary.class] ? raw : @{};
    NSMutableDictionary *config = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"enabled", @"interceptSDK", @"enableLogs", @"builtinEnabled"]) {
        id value = input[key];
        config[key] = @([value respondsToSelector:@selector(boolValue)] ? [value boolValue] : YES);
    }
    config[@"blacklist"] = AFValidDomains(input[@"blacklist"]);
    config[@"whitelist"] = AFValidDomains(input[@"whitelist"]);
    NSMutableDictionary *subscriptions = [NSMutableDictionary dictionary];
    if ([input[@"subscriptions"] isKindOfClass:NSDictionary.class]) {
        [input[@"subscriptions"] enumerateKeysAndObjectsUsingBlock:^(id url, id domains, BOOL *stop) {
            if ([url isKindOfClass:NSString.class] && [domains isKindOfClass:NSArray.class]) subscriptions[url] = AFValidDomains(domains);
        }];
    }
    config[@"subscriptions"] = [subscriptions copy];
    return [config copy];
}

/** 有界订阅下载：边下载边检查体积，下载完成后才读入内存。 */
@interface AFSubscriptionDownload : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy) void (^completion)(NSData *_Nullable, NSError *_Nullable);
@property (nonatomic, strong) NSData *data;
@property (nonatomic, strong) NSError *failure;
/** 创建临时会话，禁用缓存，并在 30 秒或 10 MB 上限内下载。 */
- (void)startURL:(NSURL *)url;
@end

@implementation AFSubscriptionDownload
- (void)startURL:(NSURL *)url {
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForRequest = 15;
    config.timeoutIntervalForResource = 30;
    self.session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    [[self.session downloadTaskWithURL:url] resume];
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)bytesWritten
    totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)expected {
    if (total > (int64_t)AFMaximumSubscriptionBytes || expected > (int64_t)AFMaximumSubscriptionBytes) {
        self.failure = AFConfigurationError(@"订阅文件超过 10 MB");
        [task cancel];
    }
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *response = [task.response isKindOfClass:NSHTTPURLResponse.class] ? (id)task.response : nil;
    NSNumber *size = nil;
    [location getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSString *mime = response.MIMEType.lowercaseString;
    if (!response || response.statusCode != 200 || !size || size.unsignedLongLongValue > AFMaximumSubscriptionBytes
        || [mime containsString:@"html"] || [mime containsString:@"json"]) {
        self.failure = AFConfigurationError(@"订阅下载失败或文件过大");
        return;
    }
    self.data = [NSData dataWithContentsOfURL:location options:NSDataReadingMappedIfSafe error:nil];
    if (self.data.length > AFMaximumSubscriptionBytes) {
        self.data = nil;
        self.failure = AFConfigurationError(@"订阅文件超过 10 MB");
        return;
    }
    if (!self.data) self.failure = AFConfigurationError(@"无法读取订阅文件");
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSError *failure = self.failure ?: error;
    if (!self.data && !failure) failure = AFConfigurationError(@"订阅未返回有效数据");
    if (self.completion) self.completion(self.data, failure);
    self.completion = nil;
    [session finishTasksAndInvalidate];
    self.session = nil;
}
@end

@interface AFConfigStore ()
@property (nonatomic, copy) NSDictionary *currentConfiguration;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *subscriptionGenerations;
@end

@implementation AFConfigStore
+ (instancetype)sharedStore {
    static AFConfigStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [self new]; });
    return store;
}
- (instancetype)init {
    if ((self = [super init])) {
        _subscriptionGenerations = [NSMutableDictionary dictionary];
        [self reload];
    }
    return self;
}
- (void)reload {
    NSDictionary *feature = FIAdFilterFeature();
    @synchronized(self) {
        self.currentConfiguration = AFSanitizedConfiguration(FIReadPreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"]));
    }
}
- (NSDictionary *)configuration { @synchronized(self) { return self.currentConfiguration; } }
- (BOOL)enabled { return [self.configuration[@"enabled"] boolValue]; }
- (BOOL)interceptSDK { return [self.configuration[@"interceptSDK"] boolValue]; }
- (BOOL)enableLogs { return [self.configuration[@"enableLogs"] boolValue]; }
- (BOOL)updateConfiguration:(NSDictionary *)changes {
    NSDictionary *feature = FIAdFilterFeature();
    @synchronized(self) {
        id raw = FIReadPreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"]);
        NSMutableDictionary *config = [AFSanitizedConfiguration(raw) mutableCopy];
        [config addEntriesFromDictionary:changes];
        NSDictionary *sanitized = AFSanitizedConfiguration(config);
        if (!FIWritePreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"], sanitized)) {
            // CFPreferencesSetValue 会先污染进程缓存；同步失败也恢复原对象，避免随后 reload 误用新规则。
            FIWritePreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"], raw);
            return NO;
        }
        self.currentConfiguration = sanitized;
    }
    notify_post([feature[@"notification"] UTF8String]);
    return YES;
}
- (AFRuleEngine *)ruleEngine {
    NSDictionary *config = self.configuration;
    NSMutableSet *blacklist = [NSMutableSet setWithArray:config[@"blacklist"]];
    for (NSArray *domains in [config[@"subscriptions"] allValues]) [blacklist addObjectsFromArray:domains];
    if ([config[@"builtinEnabled"] boolValue]) {
        NSString *path = FCJBRootPath(@"/Library/Application Support/FuckiOS/AdFilter/BuiltinDomains.txt");
        NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        if (text) [blacklist unionSet:[AFRuleEngine domainsFromText:text]];
    }
    return [[AFRuleEngine alloc] initWithBlacklist:blacklist whitelist:[NSSet setWithArray:config[@"whitelist"]]];
}
- (BOOL)addDomain:(NSString *)input whitelist:(BOOL)white error:(NSError **)error {
    NSString *domain = [AFRuleEngine normalizedDomain:input];
    if (!domain) { if (error) *error = AFConfigurationError(@"请输入有效域名或 HTTP(S) 网址"); return NO; }
    @synchronized(self) {
        [self reload];
        NSString *key = white ? @"whitelist" : @"blacklist";
        NSMutableSet *domains = [NSMutableSet setWithArray:self.configuration[key]];
        [domains addObject:domain];
        if ([self updateConfiguration:@{key: domains.allObjects}]) return YES;
    }
    if (error) *error = AFConfigurationError(@"规则保存失败");
    return NO;
}
- (BOOL)removeDomain:(NSString *)domain whitelist:(BOOL)white {
    @synchronized(self) {
        [self reload];
        NSString *key = white ? @"whitelist" : @"blacklist";
        NSMutableArray *domains = [self.configuration[key] mutableCopy];
        [domains removeObject:domain];
        return [self updateConfiguration:@{key: domains}];
    }
}
- (void)updateSubscription:(NSString *)input completion:(void (^)(NSError *))completion {
    NSURL *url = [input isKindOfClass:NSString.class] ? [NSURL URLWithString:[input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]] : nil;
    if (!url.scheme.length || ![@[@"https", @"http"] containsObject:url.scheme.lowercaseString] || !url.host.length || url.user || url.password || input.length > 2048) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(AFConfigurationError(@"请输入有效 HTTP(S) 订阅地址")); });
        return;
    }
    NSString *key = url.absoluteString;
    __block NSUInteger generation;
    @synchronized(self) {
        generation = self.subscriptionGenerations[key].unsignedIntegerValue + 1;
        self.subscriptionGenerations[key] = @(generation);
    }
    AFSubscriptionDownload *download = [AFSubscriptionDownload new];
    download.completion = ^(NSData *data, NSError *error) {
        NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        NSSet *domains = text ? [AFRuleEngine domainsFromText:text] : nil;
        NSError *failure = error ?: (domains.count ? nil : AFConfigurationError(@"订阅没有有效域名，已保留原规则"));
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *result = failure;
            @synchronized(self) {
                if (self.subscriptionGenerations[key].unsignedIntegerValue != generation) result = AFConfigurationError(@"订阅更新已取消或被新请求替代");
                if (!result) {
                    [self reload];
                    NSMutableDictionary *subscriptions = [self.configuration[@"subscriptions"] mutableCopy];
                    subscriptions[key] = domains.allObjects;
                    if (![self updateConfiguration:@{@"subscriptions": subscriptions}]) result = AFConfigurationError(@"订阅保存失败，已保留原规则");
                }
            }
            completion(result);
        });
    };
    [download startURL:url];
}
- (BOOL)removeSubscription:(NSString *)url {
    @synchronized(self) {
        self.subscriptionGenerations[url] = @(self.subscriptionGenerations[url].unsignedIntegerValue + 1);
        [self reload];
        NSMutableDictionary *subscriptions = [self.configuration[@"subscriptions"] mutableCopy];
        [subscriptions removeObjectForKey:url];
        return [self updateConfiguration:@{@"subscriptions": subscriptions}];
    }
}
- (void)appendBlockedDomain:(NSString *)domain kind:(NSString *)kind {
    if (!self.enableLogs || ![domain isKindOfClass:NSString.class] || !domain.length) return;
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName;
    NSDictionary *feature = FIAdFilterFeature();
    NSString *key = [AFLogPrefix stringByAppendingString:bundle];
    @synchronized(self) {
        id raw = FIReadPreferenceObject(feature[@"domain"], feature[@"user"], key);
        NSMutableArray *logs = [raw isKindOfClass:NSArray.class] ? [raw mutableCopy] : [NSMutableArray array];
        [logs insertObject:@{@"domain": domain, @"kind": [kind isKindOfClass:NSString.class] ? kind : @"request", @"bundleID": bundle,
            @"timestamp": @(NSDate.date.timeIntervalSince1970)} atIndex:0];
        if (logs.count > 200) [logs removeObjectsInRange:NSMakeRange(200, logs.count - 200)];
        FIWritePreferenceObject(feature[@"domain"], feature[@"user"], key, logs);
    }
}
- (NSArray<NSDictionary *> *)readLogs {
    NSDictionary *feature = FIAdFilterFeature();
    id clearValue = FIReadPreferenceObject(feature[@"domain"], feature[@"user"], AFLogClearKey);
    NSTimeInterval cleared = [clearValue respondsToSelector:@selector(doubleValue)] ? [clearValue doubleValue] : 0;
    CFArrayRef rawKeys = CFPreferencesCopyKeyList((__bridge CFStringRef)feature[@"domain"], (__bridge CFStringRef)feature[@"user"], kCFPreferencesAnyHost);
    NSArray *keys = CFBridgingRelease(rawKeys);
    NSMutableArray *logs = [NSMutableArray array];
    for (id key in keys) {
        if (![key isKindOfClass:NSString.class] || ![key hasPrefix:AFLogPrefix]) continue;
        id raw = FIReadPreferenceObject(feature[@"domain"], feature[@"user"], key);
        if (![raw isKindOfClass:NSArray.class]) continue;
        for (id entry in raw) {
            if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"domain"] isKindOfClass:NSString.class]
                || ![entry[@"bundleID"] isKindOfClass:NSString.class] || ![entry[@"timestamp"] isKindOfClass:NSNumber.class]
                || ![entry[@"kind"] isKindOfClass:NSString.class]
                || [entry[@"timestamp"] doubleValue] <= cleared) continue;
            [logs addObject:entry];
        }
    }
    [logs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"timestamp"] compare:a[@"timestamp"]]; }];
    return logs.count > 200 ? [logs subarrayWithRange:NSMakeRange(0, 200)] : [logs copy];
}
- (BOOL)clearLogs {
    NSDictionary *feature = FIAdFilterFeature();
    // 时间屏障先落盘；并发写回旧数组也不会让已清除记录重现。
    if (!FIWritePreferenceObject(feature[@"domain"], feature[@"user"], AFLogClearKey, @(NSDate.date.timeIntervalSince1970))) return NO;
    CFArrayRef rawKeys = CFPreferencesCopyKeyList((__bridge CFStringRef)feature[@"domain"], (__bridge CFStringRef)feature[@"user"], kCFPreferencesAnyHost);
    for (id key in CFBridgingRelease(rawKeys)) {
        if ([key isKindOfClass:NSString.class] && [key hasPrefix:AFLogPrefix]) FIWritePreferenceObject(feature[@"domain"], feature[@"user"], key, nil);
    }
    return YES;
}
@end
