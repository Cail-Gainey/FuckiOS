// 白名单优先，配置或输入异常时一律放行；匹配不区分大小写。
#import "NFRuleEngine.h"

NSDictionary *NFDefaultConfig(void) {
    return @{@"enabled": @YES, @"logOnly": @YES, @"enabledApps": @[],
             @"allowWords": @[@"验证码", @"订单", @"支付", @"安全", @"登录"],
             @"blockWords": @[@"优惠券", @"限时", @"秒杀", @"大促"],
             @"blockCategories": @{}, @"categoryNotes": @{}};
}

NSArray<NSString *> *NFStringList(id raw) {
    if (![raw isKindOfClass:NSArray.class] || [raw count] > 2048) return nil;
    NSMutableOrderedSet *result = [NSMutableOrderedSet orderedSet];
    for (id value in raw) {
        if (![value isKindOfClass:NSString.class] || [value length] > 512) return nil;
        NSString *word = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (word.length) [result addObject:word];
    }
    return result.array;
}

NSDictionary *NFNormalizedConfig(id raw) {
    if (!raw) return NFDefaultConfig();
    if (![raw isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *config = [NFDefaultConfig() mutableCopy];
    for (NSString *key in @[@"enabled", @"logOnly"]) {
        id value = raw[key];
        if (value && (![value isKindOfClass:NSNumber.class] ||
                      ([value doubleValue] != 0 && [value doubleValue] != 1))) return nil;
        if (value) config[key] = @([value boolValue]);
    }
    for (NSString *key in @[@"enabledApps", @"allowWords", @"blockWords"]) {
        if (!raw[key]) continue;
        NSArray *list = NFStringList(raw[key]);
        if (!list) return nil;
        config[key] = list;
    }
    for (NSString *key in @[@"blockCategories", @"categoryNotes"]) {
        id map = raw[key];
        if (!map) continue;
        if (![map isKindOfClass:NSDictionary.class] || [map count] > 2048) return nil;
        NSMutableDictionary *clean = [NSMutableDictionary dictionary];
        for (id bundle in map) {
            if (![bundle isKindOfClass:NSString.class] || ![bundle length] || [bundle length] > 512) return nil;
            if ([key isEqualToString:@"blockCategories"]) {
                NSArray *list = NFStringList(map[bundle]);
                if (!list) return nil;
                // 类别 ID 属于精确标识，不能像关键词一样去掉首尾空格。
                clean[bundle] = [NSOrderedSet orderedSetWithArray:map[bundle]].array;
            } else {
                id notes = map[bundle];
                if (![notes isKindOfClass:NSDictionary.class] || [notes count] > 2048) return nil;
                for (id category in notes) {
                    if (![category isKindOfClass:NSString.class] || [category length] > 512 ||
                        ![notes[category] isKindOfClass:NSString.class] || [notes[category] length] > 512) return nil;
                }
                clean[bundle] = [notes copy];
            }
        }
        config[key] = clean;
    }
    return [config copy];
}

/** 逐字段匹配，避免把标题末尾与正文开头拼成一个不存在的关键词。 */
static NSString *NFMatchedWord(NSArray *words, NSDictionary *notification) {
    for (NSString *word in words) {
        for (NSString *key in @[@"title", @"subtitle", @"message"]) {
            NSString *text = notification[key];
            if ([text isKindOfClass:NSString.class] &&
                [text rangeOfString:word options:NSCaseInsensitiveSearch].location != NSNotFound) return word;
        }
    }
    return nil;
}

BOOL NFContainsVerificationCode(NSDictionary *notification) {
    return NFMatchedWord(@[@"验证码", @"校验码", @"动态码", @"verification code", @"one-time code", @"otp"], notification) != nil;
}

NSDictionary *NFEvaluateNotification(NSDictionary *notification, NSDictionary *config) {
    if (![notification isKindOfClass:NSDictionary.class] || !config || ![config[@"enabled"] boolValue]) return nil;
    NSString *bundle = notification[@"bundleID"];
    if (![bundle isKindOfClass:NSString.class] || !bundle.length || ![config[@"enabledApps"] containsObject:bundle]) return nil;
    for (NSString *key in @[@"categoryID", @"title", @"subtitle", @"message"]) {
        if (![notification[key] isKindOfClass:NSString.class]) return nil;
    }
    if (NFContainsVerificationCode(notification) || NFMatchedWord(config[@"allowWords"], notification)) return nil;
    NSString *category = notification[@"categoryID"];
    NSString *reason = nil;
    if (category.length && [config[@"blockCategories"][bundle] containsObject:category]) {
        reason = [@"类别：" stringByAppendingString:category];
    } else {
        NSString *word = NFMatchedWord(config[@"blockWords"], notification);
        if (word) reason = [@"关键词：" stringByAppendingString:word];
    }
    return reason ? @{@"reason": reason, @"blocked": @(![config[@"logOnly"] boolValue])} : nil;
}
