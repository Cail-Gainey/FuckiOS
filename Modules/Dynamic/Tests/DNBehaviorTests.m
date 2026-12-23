// 无 UIKit 的生产状态机测试：合并、容量、队列补位、期限与验证码隐私边界。
#import "../Shared/DNState.h"
#import "../SpringBoard/DNPrivate.h"

/** 测试失败即退出，输出可定位的行为断言。 */
static void Check(BOOL condition, NSString *message) { if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); } }
/** 创建固定内容的通知样本，不读取系统通知。 */
static DNNotice *Notice(NSString *bundle, NSString *identifier) {
    DNNotice *notice = [DNNotice new]; notice.bundle = bundle; notice.identifier = identifier;
    notice.title = identifier; notice.body = @"sample"; return notice;
}
/** 私有签名测试替身，仅用于 macOS 行为校验。 */
@interface DNShape : NSObject
- (void)valid:(id)value;
- (double)wrong:(id)value;
- (void)block:(void (^)(void))value;
- (void)words:(NSUInteger)value;
@end
@implementation DNShape
- (void)valid:(id)value {}
- (double)wrong:(id)value { return 0; }
- (void)block:(void (^)(void))value {}
- (void)words:(NSUInteger)value {}
@end
/** 为生产通知解析提供具备正确对象 getter 的私有类替身。 */
@interface NCNotificationContent : NSObject
@property (nonatomic, strong) id title;
@property (nonatomic, strong) id message;
@end
@implementation NCNotificationContent
@end
@interface NCNotificationRequest : NSObject
@property (nonatomic, strong) id sectionIdentifier;
@property (nonatomic, strong) id notificationIdentifier;
@property (nonatomic, strong) id content;
@property (nonatomic, strong) id defaultAction;
@end
@implementation NCNotificationRequest
@end

int main(void) {
    @autoreleasepool {
        NSDictionary *config = DNDefaultConfig();
        Check(config.count == 6 && [config[@"enabled"] boolValue] && ![config[@"persistent"] boolValue], @"Defaults match Dynamic.md");
        Check([DNNormalizedConfig(nil) isEqual:config] && !DNNormalizedConfig(@[]) && !DNNormalizedConfig(@{@"enabled": @"yes"})
            && !DNNormalizedConfig(@{@"dual": @2}) && !DNNormalizedConfig(@{@"mode": @"other"}), @"Malformed configuration fails open to native notification");
        Check(DNDeviceSupported(16, @"iPhone15,2") && DNDeviceSupported(16, @"iPhone15,3")
            && !DNDeviceSupported(15, @"iPhone15,3") && !DNDeviceSupported(17, @"iPhone15,3") && !DNDeviceSupported(16, @"iPhone14,3"), @"Only supported Island hardware on iOS 16");
        Check([DNVerificationCode(@"订单 987654，验证码 1234，金额 ￥9999") isEqual:@"1234"], @"Nearest keyword token wins");
        Check([DNVerificationCode(@"Your verification code is A1b2C3") isEqual:@"A1b2C3"], @"Alphanumeric English code");
        Check([DNVerificationCode(@"code 20261223, use ZX9A1") isEqual:@"ZX9A1"], @"Compact date rejected");
        for (NSString *text in @[@"普通短信 123456", @"验证码 13800138000", @"code 138-0013-8000", @"验证码 ￥1234", @"验证码 ￥ 1234", @"验证码 金额：1234", @"code 1234元", @"code 2026-12-23", @"code 1234.56", @"code ABCDEF", @"barcode 123456"])
            Check(!DNVerificationCode(text), [@"Reject non-code: " stringByAppendingString:text]);
        Check(!DNVerificationCode([@"验证码 " stringByPaddingToLength:9000 withString:@"1" startingAtIndex:0]), @"Oversized text rejected");
        DNState *state = [DNState new];
        Check([state accept:Notice(@"A", @"a1") now:100 config:config] && [state.main.bundle isEqual:@"A"], @"First notice becomes main");
        [state accept:Notice(@"A", @"a2") now:101 config:config]; [state accept:Notice(@"A", @"a2") now:101 config:config];
        Check(state.main.identifiers.count == 2 && !state.secondary, @"Same App merges, repeated request does not increment");
        [state accept:Notice(@"B", @"b1") now:102 config:config];
        Check([state.main.bundle isEqual:@"B"] && [state.secondary.bundle isEqual:@"A"], @"Previous source moves to secondary");
        [state accept:Notice(@"C", @"c1") now:103 config:config]; [state accept:Notice(@"D", @"d1") now:104 config:config];
        Check([state.pending[0].bundle isEqual:@"A"] && [state.pending[1].bundle isEqual:@"B"], @"Displaced sources retain FIFO order");
        [state swap]; Check([state.main.bundle isEqual:@"C"] && [state.secondary.bundle isEqual:@"D"], @"Secondary tap swaps sources");
        [state dismissBundle:@"C"]; Check([state.main.bundle isEqual:@"D"] && [state.secondary.bundle isEqual:@"A"], @"Dismiss promotes secondary and fills from queue");
        [state expireAt:104 config:config];
        Check(state.secondary.deadline == 109, @"Queued ordinary notification gets five seconds when visible");
        DNState *candidate = [state copy]; [candidate dismissBundle:@"D"];
        Check([state.main.bundle isEqual:@"D"] && ![candidate.main.bundle isEqual:@"D"], @"Failed UI transaction cannot mutate committed state");
        state = [DNState new]; state.dual = NO;
        [state accept:Notice(@"A", @"a1") now:100 config:config]; [state accept:Notice(@"B", @"b1") now:101 config:config];
        Check(!state.secondary && state.pending.count == 1, @"Secondary disabled queues earlier notice");
        state.dual = YES; Check([state.secondary.bundle isEqual:@"A"] && !state.pending.count, @"Re-enabling secondary immediately fills it"); state.dual = NO;
        [state expireAt:106 config:config]; Check([state.main.bundle isEqual:@"A"] && state.main.deadline == 111, @"Expiry fills next source and starts its visible timer");
        NSMutableDictionary *persistent = [config mutableCopy]; persistent[@"persistent"] = @YES;
        state = [DNState new]; [state accept:Notice(@"A", @"a1") now:100 config:persistent]; [state expireAt:10000 config:persistent];
        Check(state.main && state.main.deadline == 0, @"Persistent notice survives timeout");
        DNNotice *code = Notice(@"SMS", @"sms1"); code.code = @"123456";
        [state accept:code now:100 config:persistent]; [state expireAt:159 config:persistent]; Check([state.main.bundle isEqual:@"SMS"], @"Code retained before sixty seconds");
        [state expireAt:160 config:persistent]; Check([state.main.bundle isEqual:@"A"], @"Code expires after sixty seconds despite persistence");
        state = [DNState new]; [state accept:Notice(@"A", @"a1") now:100 config:persistent]; [state accept:Notice(@"A", @"a2") now:101 config:persistent];
        [state withdrawIdentifier:@"unrelated"]; Check(state.main.identifiers.count == 2, @"Unrelated withdrawal ignored");
        [state withdrawIdentifier:@"a2"]; Check([state.main.identifier isEqual:@"a1"] && state.main.identifiers.count == 1, @"Reading newest notice restores earlier unread request");
        [state withdrawIdentifier:@"a1"]; Check(!state.main, @"Final read clears source");
        for (NSUInteger index = 0; index < 32; index++) { NSString *name = @(index).stringValue; Check([state accept:Notice(name, name) now:100 config:config], @"Accept within source capacity"); }
        Check(![state accept:Notice(@"overflow", @"overflow") now:100 config:config], @"Overflow returns native fallback without dropping old notifications");
        [state clear]; Check(!state.main && !state.secondary && !state.pending.count, @"Lock cleanup clears all sources");
        state = [DNState new];
        for (NSUInteger index = 0; index < 128; index++) Check([state accept:Notice(@"A", @(index).stringValue) now:100 config:config], @"Bounded per-App identifier capacity");
        Check(![state accept:Notice(@"A", @"overflow") now:100 config:config], @"Per-App overflow falls back");
        Check(DNMethodMatches(DNShape.class, @selector(valid:), "v", "@") && !DNMethodMatches(DNShape.class, @selector(wrong:), "v", "@")
            && !DNMethodMatches(DNShape.class, @selector(words:), "v", "@") && !DNMethodMatches(DNShape.class, @selector(block:), "v", "@")
            && DNMethodMatches(DNShape.class, @selector(block:), "v", "%") && !DNMethodMatches(Nil, @selector(valid:), "v", "@"), @"Exact private API signatures reject unsafe casts");
        Check(DNIsLocked(), @"Missing lock API fails closed");
        NCNotificationRequest *request = [NCNotificationRequest new]; request.sectionIdentifier = @"com.apple.MobileSMS"; request.notificationIdentifier = @"sms";
        NCNotificationContent *content = [NCNotificationContent new]; content.title = @"短信"; content.message = @"验证码 123456"; request.content = content;
        Check([DNParseRequest(request, config).code isEqual:@"123456"], @"Production parser extracts SMS code");
        request.sectionIdentifier = @"third.party"; Check(!DNParseRequest(request, config).code, @"Third-party app text never treated as SMS code");
        content.message = @123; Check(!DNParseRequest(request, config), @"Wrong getter object type rejected");
        puts("PASS: Dynamic defaults, hardware gates, OTP parsing, FIFO/merge/read/expiry/capacity, transactional state and private signatures");
    }
    return 0;
}
