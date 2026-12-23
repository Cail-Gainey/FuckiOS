// 与 UIKit 分离的业务状态，便于验证验证码和队列行为。
#import "DNState.h"
#import <sys/utsname.h>

NSDictionary *DNDefaultConfig(void) {
    return @{@"enabled": @YES, @"mode": @"standard", @"persistent": @NO,
             @"dual": @YES, @"verification": @YES, @"landscape": @YES};
}
NSDictionary *DNNormalizedConfig(id value) {
    if (!value) return DNDefaultConfig();
    if (![value isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *result = [DNDefaultConfig() mutableCopy];
    for (NSString *key in result.allKeys) {
        id item = value[key];
        if (!item) continue;
        if ([key isEqualToString:@"mode"]) {
            if (![item isKindOfClass:NSString.class] || ![@[@"standard", @"minimal"] containsObject:item]) return nil;
        } else if (![item isKindOfClass:NSNumber.class] || ![@[@0, @1] containsObject:item]) return nil;
        result[key] = item;
    }
    return [result copy];
}
BOOL DNDeviceSupported(NSInteger major, NSString *machine) {
    return major == 16 && [@[@"iPhone15,2", @"iPhone15,3"] containsObject:machine];
}
NSString *DNMachineIdentifier(void) {
    struct utsname info;
    return uname(&info) == 0 ? [NSString stringWithUTF8String:info.machine] : @"";
}
NSString *DNVerificationCode(NSString *text) {
    if (!text.length || text.length > 8192) return nil;
    NSRegularExpression *keywords = [NSRegularExpression regularExpressionWithPattern:@"验证码|校验码|驗證碼|verification\\s+code|\\bcode\\b" options:NSRegularExpressionCaseInsensitive error:NULL];
    NSArray<NSTextCheckingResult *> *anchors = [keywords matchesInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!anchors.count) return nil;
    NSRegularExpression *tokens = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9])(?=[A-Za-z0-9]{4,8}(?![A-Za-z0-9]))[A-Za-z0-9]*[0-9][A-Za-z0-9]*(?![A-Za-z0-9])" options:0 error:NULL];
    NSString *best;
    NSUInteger nearest = NSUIntegerMax;
    BOOL bestFollowsKeyword = NO;
    NSCharacterSet *money = [NSCharacterSet characterSetWithCharactersInString:@"$¥￥€£"];
    NSRegularExpression *amountPrefix = [NSRegularExpression regularExpressionWithPattern:@"(?:金额|金額|余额|餘額|amount|total|price|RMB|CNY|USD|[$¥￥€£])\\s*[:：]?\\s*$" options:NSRegularExpressionCaseInsensitive error:NULL];
    for (NSTextCheckingResult *match in [tokens matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSRange range = match.range;
        NSString *token = [text substringWithRange:range];
        NSUInteger left = range.location, right = NSMaxRange(range);
        unichar before = left ? [text characterAtIndex:left - 1] : 0;
        unichar after = right < text.length ? [text characterAtIndex:right] : 0;
        // 数字连接符旁的候选可能来自手机号、日期、小数或金额。
        NSString *prefix = [text substringWithRange:NSMakeRange(left > 24 ? left - 24 : 0, MIN(left, 24))];
        if ([money characterIsMember:before] || [money characterIsMember:after] || before == '+' || before == '.' || after == '.'
            || after == 0x5143 || after == 0x5E74 || [amountPrefix firstMatchInString:prefix options:0 range:NSMakeRange(0, prefix.length)]) continue;
        BOOL fragment = (left > 1 && (before == '-' || before == '/' || before == ' ') && [[NSCharacterSet decimalDigitCharacterSet] characterIsMember:[text characterAtIndex:left - 2]])
            || (right + 1 < text.length && (after == '-' || after == '/' || after == ' ') && [[NSCharacterSet decimalDigitCharacterSet] characterIsMember:[text characterAtIndex:right + 1]]);
        if (fragment) continue;
        BOOL date = token.length == 8 && [token rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound
            && [[token substringToIndex:4] integerValue] >= 1900 && [[token substringToIndex:4] integerValue] <= 2099
            && [[token substringWithRange:NSMakeRange(4, 2)] integerValue] >= 1 && [[token substringWithRange:NSMakeRange(4, 2)] integerValue] <= 12
            && [[token substringFromIndex:6] integerValue] >= 1 && [[token substringFromIndex:6] integerValue] <= 31;
        if (date) continue;
        for (NSTextCheckingResult *anchor in anchors) {
            NSUInteger distance = right <= anchor.range.location ? anchor.range.location - right
                : left >= NSMaxRange(anchor.range) ? left - NSMaxRange(anchor.range) : 0;
            BOOL followsKeyword = left >= NSMaxRange(anchor.range);
            if (distance <= 48 && (distance < nearest || (distance == nearest && followsKeyword && !bestFollowsKeyword))) {
                nearest = distance; best = token; bestFollowsKeyword = followsKeyword;
            }
        }
    }
    return best;
}

@implementation DNNotice
- (instancetype)init {
    if ((self = [super init])) { _bundle = @""; _identifier = @""; _title = @""; _body = @""; _identifiers = [NSMutableSet set]; _records = [NSMutableDictionary dictionary]; }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    DNNotice *copy = [DNNotice new];
    copy.bundle = self.bundle; copy.identifier = self.identifier; copy.title = self.title; copy.body = self.body;
    copy.code = self.code; copy.request = self.request; copy.received = self.received; copy.deadline = self.deadline;
    copy.identifiers = [self.identifiers mutableCopy];
    copy.records = [self.records mutableCopy];
    return copy;
}
@end

@interface DNState ()
@property (nonatomic, strong, readwrite) DNNotice *main;
@property (nonatomic, strong, readwrite) DNNotice *secondary;
@property (nonatomic, strong) NSMutableArray<DNNotice *> *queue;
@end
@implementation DNState
- (instancetype)init { if ((self = [super init])) { _queue = [NSMutableArray array]; _dual = YES; } return self; }
- (NSArray *)pending { return [self.queue copy]; }
- (id)copyWithZone:(NSZone *)zone {
    DNState *copy = [DNState new]; copy.dual = self.dual;
    copy.main = [self.main copy]; copy.secondary = [self.secondary copy];
    for (DNNotice *notice in self.queue) [copy.queue addObject:[notice copy]];
    return copy;
}
- (void)setDual:(BOOL)dual {
    _dual = dual;
    if (!dual && self.secondary) { [self.queue insertObject:self.secondary atIndex:0]; self.secondary = nil; }
    if (dual && self.main && !self.secondary && self.queue.count) { self.secondary = self.queue.firstObject; [self.queue removeObjectAtIndex:0]; }
}
- (BOOL)accept:(DNNotice *)notice now:(NSTimeInterval)now config:(NSDictionary *)config {
    if (!notice.bundle.length || !notice.identifier.length) return NO;
    NSMutableArray *all = [self.queue mutableCopy];
    if (self.main) [all addObject:self.main];
    if (self.secondary) [all addObject:self.secondary];
    DNNotice *previous;
    for (DNNotice *item in all) if ([item.bundle isEqual:notice.bundle]) { previous = item; break; }
    if ((!previous && all.count >= 32) || (previous.identifiers.count >= 128 && ![previous.identifiers containsObject:notice.identifier])) return NO;
    DNNotice *merged = [notice copy];
    merged.identifiers = previous ? [previous.identifiers mutableCopy] : [NSMutableSet set];
    [merged.identifiers addObject:notice.identifier];
    merged.received = now;
    merged.deadline = merged.code.length ? now + 60 : [config[@"persistent"] boolValue] ? 0 : now + 5;
    merged.records = previous ? [previous.records mutableCopy] : [NSMutableDictionary dictionary];
    DNNotice *record = [notice copy]; record.received = now; record.deadline = merged.deadline; [record.records removeAllObjects];
    merged.records[notice.identifier] = record;
    if (previous == self.main) { self.main = merged; return YES; }
    if (previous == self.secondary) self.secondary = nil;
    else if (previous) [self.queue removeObjectIdenticalTo:previous];
    if (self.main) {
        if (self.dual) {
            if (self.secondary) { if (!self.secondary.code.length) self.secondary.deadline = 0; [self.queue addObject:self.secondary]; }
            self.secondary = self.main;
        } else {
            if (!self.main.code.length) self.main.deadline = 0;
            [self.queue addObject:self.main];
        }
    }
    self.main = merged;
    return YES;
}
- (void)dismissBundle:(NSString *)bundle {
    if ([self.main.bundle isEqual:bundle]) self.main = nil;
    if ([self.secondary.bundle isEqual:bundle]) self.secondary = nil;
    NSIndexSet *indexes = [self.queue indexesOfObjectsPassingTest:^BOOL(DNNotice *item, NSUInteger index, BOOL *stop) { return [item.bundle isEqual:bundle]; }];
    [self.queue removeObjectsAtIndexes:indexes];
    if (!self.main && self.secondary) { self.main = self.secondary; self.secondary = nil; }
    if (!self.main && self.queue.count) { self.main = self.queue.firstObject; [self.queue removeObjectAtIndex:0]; }
    if (self.dual && !self.secondary && self.queue.count) { self.secondary = self.queue.firstObject; [self.queue removeObjectAtIndex:0]; }
}
- (void)withdrawIdentifier:(NSString *)identifier {
    NSMutableArray *all = [self.queue mutableCopy];
    if (self.main) [all addObject:self.main]; if (self.secondary) [all addObject:self.secondary];
    for (DNNotice *notice in all) {
        if (![notice.identifiers containsObject:identifier]) continue;
        [notice.identifiers removeObject:identifier];
        [notice.records removeObjectForKey:identifier];
        if (!notice.identifiers.count) { [self dismissBundle:notice.bundle]; return; }
        if ([notice.identifier isEqual:identifier]) {
            DNNotice *latest;
            for (DNNotice *record in notice.records.allValues) if (!latest || record.received > latest.received) latest = record;
            if (!latest) { [self dismissBundle:notice.bundle]; return; }
            notice.identifier = latest.identifier; notice.title = latest.title; notice.body = latest.body; notice.code = latest.code;
            notice.request = latest.request; notice.received = latest.received;
            if (notice.code.length) notice.deadline = latest.deadline;
        }
    }
}
- (void)swap { if (!self.secondary) return; DNNotice *old = self.main; self.main = self.secondary; self.secondary = old; }
- (void)expireAt:(NSTimeInterval)now config:(NSDictionary *)config {
    NSMutableArray *all = [self.queue mutableCopy];
    if (self.main) [all addObject:self.main]; if (self.secondary) [all addObject:self.secondary];
    for (DNNotice *notice in all) if (notice.deadline > 0 && notice.deadline <= now) [self dismissBundle:notice.bundle];
    for (DNNotice *notice in @[self.main ?: NSNull.null, self.secondary ?: NSNull.null]) {
        if (![notice isKindOfClass:DNNotice.class]) continue;
        if (!notice.code.length) {
            if ([config[@"persistent"] boolValue]) notice.deadline = 0;
            else if (notice.deadline == 0) notice.deadline = now + 5;
        }
    }
}
- (void)clear { self.main = nil; self.secondary = nil; [self.queue removeAllObjects]; }
@end
