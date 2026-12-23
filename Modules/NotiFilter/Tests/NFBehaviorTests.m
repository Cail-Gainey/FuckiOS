// 执行生产规则、解析器与存储代码，覆盖误拦、异常回退和并发持久化。
#import "../Shared/NFConfigStore.h"
#import "../Shared/NFPreferencesIO.h"
#import "../SpringBoard/NFBulletinParser.h"
#import "../SpringBoard/NFRuntime.h"

static NSMutableDictionary *gPreferences;
static NSMutableArray *gEvents;
static BOOL gWriteFails;
static BOOL gReadFails;

/** 偏好替身以域、用户和键隔离状态，保留 CF 所有权约定。 */
CFPropertyListRef NFTestCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) {
    @synchronized(NSObject.class) {
        NSString *slot = [NSString stringWithFormat:@"%@/%@/%@", domain, user, key];
        id value = gPreferences[slot];
        return value ? CFBridgingRetain(value) : NULL;
    }
}
void NFTestSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host) {
    @synchronized(NSObject.class) {
        if (gWriteFails) return;
        NSString *slot = [NSString stringWithFormat:@"%@/%@/%@", domain, user, key];
        if (value) gPreferences[slot] = [(__bridge id)value copy]; else [gPreferences removeObjectForKey:slot];
    }
}
Boolean NFTestSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host) { return !gWriteFails && !gReadFails; }
uint32_t NFTestNotifyPost(const char *name) {
    @synchronized(NSObject.class) { [gEvents addObject:@(name)]; }
    return NOTIFY_STATUS_OK;
}

/** 通知替身使用真实对象 getter，允许测试 nil、错类型与异常。 */
@interface BBBulletin : NSObject
@property (nonatomic, copy) id sectionID;
@property (nonatomic, copy) id categoryID;
@property (nonatomic, copy) id title;
@property (nonatomic, copy) id subtitle;
@property (nonatomic, copy) id message;
@end
@implementation BBBulletin
@end
/** 第二个入口使用不同签名，验证运行时不会把浮点参数当作整数 Hook。 */
@interface BBServer : NSObject
- (void)publishBulletin:(id)bulletin destinations:(unsigned long long)destinations;
- (void)publishBulletinRequest:(id)bulletin destinations:(double)destinations;
@end
@implementation BBServer
- (void)publishBulletin:(id)bulletin destinations:(unsigned long long)destinations {}
- (void)publishBulletinRequest:(id)bulletin destinations:(double)destinations {}
@end
/** Getter 抛出异常时必须让通知放行。 */
@interface NFThrowingBulletin : BBBulletin
@end
@implementation NFThrowingBulletin
- (id)title { [NSException raise:@"Fixture" format:@"Unavailable getter"]; return nil; }
@end
/** 标量 getter 不可被当作 Objective-C 对象调用。 */
@interface NFScalarBulletin : NSObject
- (NSInteger)sectionID;
@end
@implementation NFScalarBulletin
- (NSInteger)sectionID { return 7; }
@end

/** 断言失败立即退出，避免 CI 把部分执行视为成功。 */
static void Check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
/** 创建完整通知样本，正文只在内存中用于匹配。 */
static NSDictionary *Notification(NSString *title, NSString *category) {
    return @{@"bundleID": @"com.example.shop", @"categoryID": category, @"title": title, @"subtitle": @"", @"message": @""};
}

int main(void) {
    @autoreleasepool {
        gPreferences = [NSMutableDictionary dictionary]; gEvents = [NSMutableArray array];
        NFConfigStore *store = [NFConfigStore new];
        NSDictionary *sample = Notification(@"限时优惠券", @"SALE");
        Check([store.config[@"enabled"] boolValue] && [store.config[@"logOnly"] boolValue], @"Default safe recording mode");
        Check(!NFEvaluateNotification(sample, store.config), @"Apps require explicit opt-in");
        Check([store setFiltering:YES forBundleID:@"com.example.shop"], @"App rule persists");
        NSDictionary *decision = NFEvaluateNotification(sample, store.config);
        Check(decision && ![decision[@"blocked"] boolValue], @"Log-only matches remain allowed");
        Check([store setValue:@NO forConfigKey:@"logOnly"], @"Disable log-only mode");
        Check([NFEvaluateNotification(sample, store.config)[@"blocked"] boolValue], @"Marketing notification blocks");
        Check([store setCategory:@"SALE" allowed:NO forBundleID:@"com.example.shop"], @"Category blacklist persists");
        Check([NFEvaluateNotification(sample, store.config)[@"reason"] isEqual:@"类别：SALE"], @"Category wins over marketing words");
        Check([store setCategory:@" SALE " allowed:NO forBundleID:@"com.example.shop"]
            && [NFEvaluateNotification(Notification(@"普通通知", @" SALE "), store.config)[@"blocked"] boolValue], @"Category identifiers retain exact whitespace");
        for (NSString *word in @[@"验证码", @"订单", @"支付", @"安全", @"登录"]) {
            Check(!NFEvaluateNotification(Notification([word stringByAppendingString:@"限时优惠券"], @"SALE"), store.config), @"Allow words beat both blacklists");
        }
        Check(!NFEvaluateNotification(Notification(@"普通通知", @""), store.config), @"Uncategorized ordinary notification allowed");
        Check([NFEvaluateNotification(Notification(@"限时优惠券", @""), store.config)[@"blocked"] boolValue], @"Uncategorized marketing uses keywords");
        Check([store setValue:@[@"coupon"] forConfigKey:@"blockWords"], @"Custom block words");
        Check([NFEvaluateNotification(Notification(@"COUPON", @""), store.config)[@"blocked"] boolValue], @"Case-insensitive match");
        Check([store setValue:@[@"优惠券"] forConfigKey:@"blockWords"], @"Reset block word");
        NSMutableDictionary *split = [Notification(@"优惠", @"") mutableCopy]; split[@"message"] = @"券";
        Check(!NFEvaluateNotification(split, store.config), @"Fields cannot create fabricated keyword");
        Check([store setValue:@[] forConfigKey:@"allowWords"], @"Custom allow list can be empty");
        Check(!NFEvaluateNotification(Notification(@"验证码 123456 优惠券", @"SALE"), store.config), @"Verification codes always protected");
        Check([store setValue:NFDefaultConfig()[@"allowWords"] forConfigKey:@"allowWords"], @"Restore allow words");
        Check([store setValue:@[@" ", @" coupon ", @"coupon"] forConfigKey:@"blockWords"], @"Normalize empty and duplicate words");
        Check([store.config[@"blockWords"] isEqual:@[@"coupon"]], @"No empty-word match-all rule");
        for (id bad in @[@[], @{@"enabled": @"yes"}, @{@"logOnly": @2}, @{@"enabledApps": @"app"},
                         @{@"allowWords": @[@7]}, @{@"blockWords": NSNull.null}, @{@"blockCategories": @{@"app": @1}},
                         @{@"categoryNotes": @{@"app": @{@"SALE": @2}}}]) {
            Check(!NFNormalizedConfig(bad), @"Malformed configuration fails open as a whole");
        }
        Check(![store setValue:@[@7] forConfigKey:@"blockWords"], @"Settings reject corrupt writes");
        NFConfigStore *second = [NFConfigStore new];
        Check([second.config isEqual:store.config], @"Settings survive store recreation");
        Check([second setNote:@"促销" forCategory:@"SALE" bundleID:@"com.example.shop"], @"Category note persists");
        [store reload]; Check([store.config[@"categoryNotes"][@"com.example.shop"][@"SALE"] isEqual:@"促销"], @"Config reload observes external changes");
        NSUInteger events = gEvents.count;
        gWriteFails = YES;
        Check(![store setValue:@YES forConfigKey:@"logOnly"] && gEvents.count == events, @"Failed save does not publish success");
        gWriteFails = NO;

        BBBulletin *bulletin = [BBBulletin new]; bulletin.sectionID = @"com.example.shop"; bulletin.categoryID = @"SALE";
        bulletin.title = @"普通通知";
        NSDictionary *parsed = NFParseBulletin(bulletin);
        Check([parsed[@"subtitle"] isEqual:@""] && [parsed[@"message"] isEqual:@""], @"Nil optional fields normalize safely");
        Check(NFHasCoreCapabilities(), @"Valid publication and field signatures accepted");
        Check(!NFPublishMethodIsCompatible(class_getInstanceMethod(BBServer.class, @selector(publishBulletinRequest:destinations:))), @"Floating-point publication signature rejected");
        Check(!NFPublishMethodIsCompatible(NULL) && !NFParseBulletin([NFScalarBulletin new]), @"Missing method and scalar getters rejected");
        bulletin.title = @42; Check(!NFParseBulletin(bulletin), @"Unexpected field type fails open");
        bulletin.title = @"普通通知"; bulletin.sectionID = @""; Check(!NFParseBulletin(bulletin), @"Missing app identity fails open");
        bulletin.sectionID = @"com.example.shop";
        NFThrowingBulletin *throwing = [NFThrowingBulletin new]; throwing.sectionID = @"com.example.shop";
        Check(!NFParseBulletin(throwing) && !NFShouldBlockBulletin(throwing), @"Private getter exceptions are contained");
        [NFConfigStore.sharedStore reload];
        Check(NFShouldBlockBulletin(bulletin), @"Runtime blocks opted-in blacklisted category");
        gReadFails = YES; [NFConfigStore.sharedStore reload];
        Check(!NFShouldBlockBulletin(bulletin), @"Preference synchronization failure cannot use stale blocking rules");
        gReadFails = NO; [NFConfigStore.sharedStore reload];
        Check([store setValue:@YES forConfigKey:@"logOnly"], @"Live recording change"); [NFConfigStore.sharedStore reload];
        Check(!NFShouldBlockBulletin(bulletin), @"Runtime live reload allows log-only matches");
        Check([store setValue:@NO forConfigKey:@"enabled"], @"Disable module"); [NFConfigStore.sharedStore reload];
        Check(!NFShouldBlockBulletin(bulletin), @"Runtime total switch bypasses filter");
        NFWritePreference(FINotiFilterFeature()[@"configKey"], @{@"blockWords": @42}); [NFConfigStore.sharedStore reload];
        Check(!NFShouldBlockBulletin(bulletin), @"Corrupt persisted config bypasses runtime");
        NFWritePreference(FINotiFilterFeature()[@"configKey"], NFDefaultConfig()); [store reload];
        [NFConfigStore.sharedStore flushPending];
        Check([store clearLogs] && [store flushPending], @"Clear initial runtime logs");

        [store recordCategories:@[@"SALE", @"ORDER", @"SALE"] forBundleID:@"com.example.shop"];
        [store recordNotification:Notification(@"促销标题", @"SALE") decision:@{@"reason": @"类别：SALE", @"blocked": @NO}];
        [store recordNotification:Notification(@"验证码 123456", @"OTP") decision:@{@"reason": @"测试", @"blocked": @YES}];
        Check([store flushPending], @"Batch persistence succeeds");
        NSDictionary *categories = [store readCategories][@"com.example.shop"];
        Check(categories.count == 3 && [categories[@"SALE"] isEqual:@"促销标题"] && [categories[@"OTP"] isEqual:@""], @"Registered and observed categories merge without OTP sample");
        NSArray *logs = [store readLogs]; Check(logs.count == 1 && ![logs[0][@"blocked"] boolValue], @"Only rule matches recorded with outcome");
        NSData *stateData = [NSPropertyListSerialization dataWithPropertyList:NFReadPreference(NFStateKey) format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        NSString *stateText = [[NSString alloc] initWithData:stateData encoding:NSUTF8StringEncoding];
        Check(![stateText containsString:@"123456"] && ![stateText containsString:@"<key>message</key>"], @"No verification title or body persisted");
        NSMutableString *longTitle = [NSMutableString string];
        for (NSUInteger index = 0; index < 199; index++) [longTitle appendString:@"a"];
        [longTitle appendString:@"👨‍👩‍👧‍👦"];
        [store recordNotification:Notification(longTitle, @"SALE") decision:@{@"reason": @"标题测试", @"blocked": @YES}];
        Check([store flushPending] && [[store readLogs][0][@"title"] length] == 199, @"Title bounds preserve composed Unicode characters");
        dispatch_apply(1000, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
            [store recordNotification:Notification([NSString stringWithFormat:@"营销-%zu", index], [NSString stringWithFormat:@"CAT-%zu", index])
                decision:@{@"reason": @"类别：测试", @"blocked": @YES}];
        });
        Check([store flushPending] && [store readLogs].count == 500 && [[store readCategories][@"com.example.shop"] count] <= 128, @"Concurrent records and category catalog remain bounded");
        [store recordNotification:sample decision:@{@"reason": @"待写入", @"blocked": @YES}];
        Check([store clearLogs] && ![store readLogs].count, @"Clear is immediately visible in Preferences");
        Check([store flushPending] && ![store readLogs].count && ![NFReadPreference(NFStateKey)[@"logs"] count], @"Pending old records cannot return after clear, titles deleted from state");
        [store recordNotification:sample decision:@{@"reason": @"清空后的新通知", @"blocked": @YES}];
        Check([store flushPending] && [store readLogs].count == 1, @"New matches after clear remain visible");
        puts("PASS: NotiFilter rules, privacy, private ABI/parser guards, runtime reload, category merge, bounded concurrent storage and clear races");
    }
    return 0;
}
