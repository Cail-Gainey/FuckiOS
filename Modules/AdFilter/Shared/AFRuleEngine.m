// 域名规则只表达整域封锁，不推测 ABP 路径或选项的含义。
#import "AFRuleEngine.h"
#import <arpa/inet.h>

static NSString *AFValidatedDomain(NSString *input) {
    if (![input isKindOfClass:NSString.class]) return nil;
    NSString *domain = input.lowercaseString;
    // 只允许一个 DNS 尾点；多个尾点属于无效域名。
    if ([domain hasSuffix:@"."]) domain = [domain substringToIndex:domain.length - 1];
    if (domain.length > 253 || [domain rangeOfString:@"."].location == NSNotFound) return nil;
    unsigned char address[16];
    if (inet_pton(AF_INET, domain.UTF8String, address) == 1 || inet_pton(AF_INET6, domain.UTF8String, address) == 1) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"];
    NSArray<NSString *> *labels = [domain componentsSeparatedByString:@"."];
    for (NSString *label in labels) {
        if (!label.length || label.length > 63 || [label hasPrefix:@"-"] || [label hasSuffix:@"-"]
            || [label rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return nil;
    }
    if ([labels.lastObject rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]].location == NSNotFound) return nil;
    return domain;
}

@interface AFRuleEngine ()
@property (nonatomic, copy) NSSet<NSString *> *blacklist;
@property (nonatomic, copy) NSSet<NSString *> *whitelist;
@end

@implementation AFRuleEngine
+ (NSString *)normalizedDomain:(id)input {
    if (![input isKindOfClass:NSString.class]) return nil;
    NSString *text = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length || [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return nil;
    if ([text rangeOfString:@"://"].location != NSNotFound || [text containsString:@"/"] || [text containsString:@":"]) {
        NSURL *url = [NSURL URLWithString:[text containsString:@"://"] ? text : [@"https://" stringByAppendingString:text]];
        if (!url.scheme.length || ![@[@"http", @"https"] containsObject:url.scheme.lowercaseString] || url.user || url.password) return nil;
        return AFValidatedDomain(url.host);
    }
    return AFValidatedDomain(text);
}

+ (NSSet<NSString *> *)domainsFromText:(NSString *)text {
    NSMutableSet<NSString *> *domains = [NSMutableSet set];
    [text enumerateLinesUsingBlock:^(NSString *raw, BOOL *stop) {
        NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([line hasPrefix:@"\ufeff"]) line = [line substringFromIndex:1];
        if (!line.length || [line hasPrefix:@"#"] || [line hasPrefix:@"!"] || [line hasPrefix:@"["] || [line hasPrefix:@"@@"]) return;
        NSRange comment = [line rangeOfString:@"#"];
        if (comment.location != NSNotFound && comment.location > 0
            && ![NSCharacterSet.whitespaceCharacterSet characterIsMember:[line characterAtIndex:comment.location - 1]]) return;
        NSArray<NSString *> *candidates;
        if ([line hasPrefix:@"||"]) {
            if (![line hasSuffix:@"^"]) return;
            candidates = @[[line substringWithRange:NSMakeRange(2, line.length - 3)]];
        } else {
            line = [[line componentsSeparatedByString:@"#"] firstObject];
            NSMutableArray *words = [NSMutableArray array];
            for (NSString *word in [line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
                if (word.length) [words addObject:word];
            }
            if (words.count > 1) {
                if (![@[@"0.0.0.0", @"127.0.0.1", @"::", @"::1"] containsObject:words.firstObject]) return;
                [words removeObjectAtIndex:0];
            }
            candidates = words;
        }
        for (NSString *candidate in candidates) {
            NSString *domain = AFValidatedDomain(candidate);
            if (domain) [domains addObject:domain];
        }
    }];
    return [domains copy];
}

- (instancetype)initWithBlacklist:(NSSet<NSString *> *)blacklist whitelist:(NSSet<NSString *> *)whitelist {
    if ((self = [super init])) {
        _blacklist = [blacklist copy];
        _whitelist = [whitelist copy];
    }
    return self;
}

- (BOOL)shouldBlockURL:(NSURL *)url {
    return url.scheme.length && [@[@"http", @"https"] containsObject:url.scheme.lowercaseString] && [self shouldBlockDomain:url.host];
}

- (BOOL)shouldBlockDomain:(NSString *)input {
    NSString *domain = AFValidatedDomain(input);
    BOOL blocked = NO;
    while (domain.length) {
        if ([self.whitelist containsObject:domain]) return NO;
        blocked |= [self.blacklist containsObject:domain];
        NSRange separator = [domain rangeOfString:@"."];
        if (separator.location == NSNotFound) break;
        domain = [domain substringFromIndex:separator.location + 1];
    }
    return blocked;
}
@end
