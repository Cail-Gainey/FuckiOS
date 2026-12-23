// 使用有界内存缓冲批量写入；通知发布路径不执行磁盘读写。
#import "NFConfigStore.h"
#import "NFPreferencesIO.h"

@interface NFConfigStore ()
@property (atomic, copy, readwrite) NSDictionary *config;
@property (nonatomic, strong) NSObject *pendingLock;
@property (nonatomic, strong) NSObject *flushLock;
@property (nonatomic, strong) NSMutableDictionary *pendingCategories;
@property (nonatomic, strong) NSMutableArray *pendingLogs;
@property (nonatomic, assign) BOOL flushScheduled;
@end

@implementation NFConfigStore
+ (instancetype)sharedStore {
    static NFConfigStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [self new]; });
    return store;
}
- (instancetype)init {
    if ((self = [super init])) {
        _pendingLock = [NSObject new];
        _flushLock = [NSObject new];
        _pendingCategories = [NSMutableDictionary dictionary];
        _pendingLogs = [NSMutableArray array];
        [self reload];
    }
    return self;
}
- (void)reload {
    @try { self.config = NFNormalizedConfig(NFReadPreference(FINotiFilterFeature()[@"configKey"])); }
    @catch (__unused NSException *exception) { self.config = nil; }
}
- (BOOL)setValue:(id)value forConfigKey:(NSString *)key {
    if (!NFDefaultConfig()[key]) return NO;
    @synchronized(self) {
        NSDictionary *latest = NFNormalizedConfig(NFReadPreference(FINotiFilterFeature()[@"configKey"]));
        if (!latest) return NO;
        NSMutableDictionary *updated = [latest mutableCopy];
        updated[key] = value;
        NSDictionary *validated = NFNormalizedConfig(updated);
        if (!validated || !NFWritePreference(FINotiFilterFeature()[@"configKey"], validated)) return NO;
        self.config = validated;
        notify_post([FINotiFilterFeature()[@"notification"] UTF8String]);
        return YES;
    }
}
- (BOOL)setFiltering:(BOOL)enabled forBundleID:(NSString *)bundle {
    if (!bundle.length || bundle.length > 512) return NO;
    [self reload];
    NSMutableOrderedSet *apps = [NSMutableOrderedSet orderedSetWithArray:self.config[@"enabledApps"] ?: @[]];
    if (enabled) [apps addObject:bundle]; else [apps removeObject:bundle];
    return [self setValue:apps.array forConfigKey:@"enabledApps"];
}
- (BOOL)setCategory:(NSString *)category allowed:(BOOL)allowed forBundleID:(NSString *)bundle {
    if (!bundle.length || !category.length) return NO;
    [self reload];
    NSMutableDictionary *map = [self.config[@"blockCategories"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableOrderedSet *list = [NSMutableOrderedSet orderedSetWithArray:map[bundle] ?: @[]];
    if (allowed) [list removeObject:category]; else [list addObject:category];
    if (list.count) map[bundle] = list.array; else [map removeObjectForKey:bundle];
    return [self setValue:map forConfigKey:@"blockCategories"];
}
- (BOOL)setNote:(NSString *)note forCategory:(NSString *)category bundleID:(NSString *)bundle {
    if (!bundle.length || !category.length) return NO;
    [self reload];
    NSMutableDictionary *map = [self.config[@"categoryNotes"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *notes = [map[bundle] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (note.length) notes[category] = note; else [notes removeObjectForKey:category];
    if (notes.count) map[bundle] = notes; else [map removeObjectForKey:bundle];
    return [self setValue:map forConfigKey:@"categoryNotes"];
}
- (NSDictionary *)readCategories {
    id state = NFReadPreference(NFStateKey);
    id categories = [state isKindOfClass:NSDictionary.class] ? state[@"categories"] : nil;
    if (![categories isKindOfClass:NSDictionary.class]) return @{};
    NSMutableDictionary *clean = [NSMutableDictionary dictionary];
    for (id bundle in categories) {
        if (![bundle isKindOfClass:NSString.class] || ![categories[bundle] isKindOfClass:NSDictionary.class]) continue;
        NSMutableDictionary *entries = [NSMutableDictionary dictionary];
        for (id category in categories[bundle]) {
            id sample = categories[bundle][category];
            if ([category isKindOfClass:NSString.class] && [sample isKindOfClass:NSString.class]) entries[category] = sample;
            if (entries.count >= 128) break;
        }
        clean[bundle] = entries;
        if (clean.count >= 256) break;
    }
    return clean;
}
- (NSArray *)readLogs {
    id state = NFReadPreference(NFStateKey);
    id raw = [state isKindOfClass:NSDictionary.class] ? state[@"logs"] : nil;
    if (![raw isKindOfClass:NSArray.class]) return @[];
    id clear = NFReadPreference(NFClearBeforeKey);
    NSTimeInterval before = [clear isKindOfClass:NSNumber.class] ? [clear doubleValue] : 0;
    NSMutableArray *logs = [NSMutableArray array];
    for (id entry in raw) {
        if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"timestamp"] isKindOfClass:NSNumber.class]
            || [entry[@"timestamp"] doubleValue] <= before) continue;
        BOOL valid = YES;
        for (NSString *key in @[@"bundleID", @"categoryID", @"title", @"reason"]) {
            if (![entry[key] isKindOfClass:NSString.class]) valid = NO;
        }
        if (valid && [entry[@"blocked"] isKindOfClass:NSNumber.class]) [logs addObject:entry];
        if (logs.count >= 500) break;
    }
    return logs;
}
- (BOOL)clearLogs {
    BOOL success = NFWritePreference(NFClearBeforeKey, @(NSDate.date.timeIntervalSince1970));
    if (success) { notify_post(NFLogsClearRequest); notify_post(NFDataChanged); }
    return success;
}

/** 合并观察结果并安排一次延迟写入；所有缓冲均受应用、类别和记录上限约束。 */
- (void)enqueueCategories:(NSArray *)categories bundleID:(NSString *)bundle sample:(NSString *)sample log:(NSDictionary *)log {
    if (!bundle.length || bundle.length > 512) return;
    @synchronized(self.pendingLock) {
        NSMutableDictionary *entries = self.pendingCategories[bundle];
        if (!entries && self.pendingCategories.count < 256) {
            entries = [NSMutableDictionary dictionary];
            self.pendingCategories[bundle] = entries;
        }
        for (NSString *category in categories) {
            if (category.length > 512) continue;
            if (entries[category] || entries.count < 128) {
                if (sample.length || !entries[category]) entries[category] = sample;
            }
        }
        if (log) {
            [self.pendingLogs insertObject:log atIndex:0];
            if (self.pendingLogs.count > 500) [self.pendingLogs removeLastObject];
        }
        if (self.flushScheduled) return;
        self.flushScheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [self flushPending];
        });
    }
}
- (void)recordCategories:(NSArray<NSString *> *)categories forBundleID:(NSString *)bundle {
    NSArray *valid = NFStringList(categories);
    if (valid.count) [self enqueueCategories:[NSOrderedSet orderedSetWithArray:categories].array bundleID:bundle sample:@"" log:nil];
}
- (void)recordNotification:(NSDictionary *)notification decision:(NSDictionary *)decision {
    NSString *bundle = notification[@"bundleID"];
    NSString *category = notification[@"categoryID"];
    // 敏感通知仅发现类别，不持久化标题；正文在所有分支均不保存。
    BOOL sensitive = NFContainsVerificationCode(notification);
    NSString *title = sensitive ? @"" : notification[@"title"];
    if (title.length > 200) {
        NSRange boundary = [title rangeOfComposedCharacterSequenceAtIndex:199];
        title = [title substringToIndex:NSMaxRange(boundary) > 200 ? boundary.location : 200];
    }
    NSDictionary *log = decision && !sensitive ? @{@"timestamp": @(NSDate.date.timeIntervalSince1970),
        @"bundleID": bundle, @"categoryID": category, @"title": title,
        @"reason": decision[@"reason"], @"blocked": decision[@"blocked"]} : nil;
    [self enqueueCategories:@[category] bundleID:bundle sample:title log:log];
}
- (BOOL)flushPending {
    // 独立写入锁不会阻塞通知路径的缓冲锁，磁盘访问只在后台发生。
    @synchronized(self.flushLock) {
        NSDictionary *pendingCategories;
        NSArray *pendingLogs;
        @synchronized(self.pendingLock) {
            NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];
            for (NSString *bundle in self.pendingCategories) snapshot[bundle] = [self.pendingCategories[bundle] copy];
            pendingCategories = snapshot;
            pendingLogs = [self.pendingLogs copy];
            [self.pendingCategories removeAllObjects];
            [self.pendingLogs removeAllObjects];
            self.flushScheduled = NO;
        }
        NSMutableDictionary *categories = [[self readCategories] mutableCopy];
        for (NSString *bundle in pendingCategories) {
            if (!categories[bundle] && categories.count >= 256) continue;
            NSMutableDictionary *entries = [categories[bundle] mutableCopy] ?: [NSMutableDictionary dictionary];
            for (NSString *category in pendingCategories[bundle]) {
                NSString *sample = pendingCategories[bundle][category];
                if (!entries[category] && entries.count >= 128) continue;
                if (sample.length || !entries[category]) entries[category] = sample;
            }
            categories[bundle] = entries;
        }
        NSMutableArray *logs = [pendingLogs mutableCopy];
        [logs addObjectsFromArray:[self readLogs]];
        id clear = NFReadPreference(NFClearBeforeKey);
        NSTimeInterval before = [clear isKindOfClass:NSNumber.class] ? [clear doubleValue] : 0;
        NSIndexSet *expired = [logs indexesOfObjectsPassingTest:^BOOL(NSDictionary *entry, NSUInteger index, BOOL *stop) {
            return [entry[@"timestamp"] doubleValue] <= before;
        }];
        [logs removeObjectsAtIndexes:expired];
        if (logs.count > 500) [logs removeObjectsInRange:NSMakeRange(500, logs.count - 500)];
        BOOL success = NFWritePreference(NFStateKey, @{@"categories": categories, @"logs": logs});
        if (success) notify_post(NFDataChanged);
        return success;
    }
}
@end
