// 应用跳转拦截模块配置、规则与日志的线程安全持久化实现。
#import "AJConfigStore.h"
#import "AJPreferencesIO.h"
#import <notify.h>

@implementation AJJumpRequest
@end

@implementation AJLogEntry

- (NSDictionary<NSString *, id> *)toDictionary {
    return @{
        @"sourceBundleID": self.sourceBundleID ?: @"",
        @"sourceAppName":  self.sourceAppName ?: @"",
        @"targetBundleID": self.targetBundleID ?: @"",
        @"targetAppName":  self.targetAppName ?: @"",
        @"urlString":      self.urlString ?: @"",
        @"jumpKind":       @(self.jumpKind),
        @"outcome":        @(self.outcome),
        @"timestamp":      @(self.timestamp),
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:NSDictionary.class]) return nil;
    NSString *targetID = [dict[@"targetBundleID"] isKindOfClass:NSString.class] ? dict[@"targetBundleID"] : @"";
    if (targetID.length == 0) return nil;
    AJLogEntry *entry = [[AJLogEntry alloc] init];
    entry.sourceBundleID = [dict[@"sourceBundleID"] isKindOfClass:NSString.class] ? dict[@"sourceBundleID"] : @"";
    entry.sourceAppName  = [dict[@"sourceAppName"] isKindOfClass:NSString.class] ? dict[@"sourceAppName"] : entry.sourceBundleID;
    entry.targetBundleID = targetID;
    entry.targetAppName  = [dict[@"targetAppName"] isKindOfClass:NSString.class] ? dict[@"targetAppName"] : targetID;
    NSString *url = [dict[@"urlString"] isKindOfClass:NSString.class] ? dict[@"urlString"] : nil;
    entry.urlString = url.length > 0 ? url : nil;
    entry.jumpKind  = [dict[@"jumpKind"] respondsToSelector:@selector(integerValue)] ? (AJJumpKind)[dict[@"jumpKind"] integerValue] : AJJumpKindURLScheme;
    entry.outcome   = [dict[@"outcome"] respondsToSelector:@selector(integerValue)] ? (AJLogOutcome)[dict[@"outcome"] integerValue] : AJLogOutcomeBlocked;
    entry.timestamp = [dict[@"timestamp"] respondsToSelector:@selector(doubleValue)] ? [dict[@"timestamp"] doubleValue] : 0;
    return entry;
}

@end

static BOOL AJBoolValue(NSDictionary *dict, NSString *key, BOOL fallback) {
    id value = dict[key];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : fallback;
}

static NSInteger AJIntegerValue(NSDictionary *dict, NSString *key, NSInteger fallback, NSInteger minValue, NSInteger maxValue) {
    id value = dict[key];
    NSInteger resolved = [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : fallback;
    if (resolved < minValue) return minValue;
    if (resolved > maxValue) return maxValue;
    return resolved;
}

static NSMutableDictionary<NSString *, NSNumber *> *AJLoadPolicyDictionary(id raw, BOOL requirePairKey) {
    NSMutableDictionary<NSString *, NSNumber *> *result = [NSMutableDictionary dictionary];
    if (![raw isKindOfClass:NSDictionary.class]) return result;
    [(NSDictionary *)raw enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
        if (![key isKindOfClass:NSString.class] || ![obj respondsToSelector:@selector(integerValue)]) return;
        if (requirePairKey && !AJSplitPairRuleKey(key, NULL, NULL)) return;
        if (!requirePairKey && [(NSString *)key length] == 0) return;
        result[key] = @(AJSanitizeExplicitPolicy([obj integerValue]));
    }];
    return result;
}

@interface AJConfigStore () {
    BOOL _enabled;
    AJPolicy _defaultPolicy;
    BOOL _interceptURLScheme;
    BOOL _interceptUniversalLink;
    BOOL _interceptAppStore;
    BOOL _interceptDirectLaunch;
    BOOL _filterSystemProcesses;
    NSInteger _promptTimeoutSeconds;
    NSInteger _onceGraceWindowSeconds;
    BOOL _autoBlockWhenLocked;
    BOOL _enableLogs;
}
@property (nonatomic, strong) NSObject *logLock;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *mutablePairRules;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *mutableSourceRules;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *mutableTargetRules;
@end

@implementation AJConfigStore

+ (instancetype)sharedStore {
    static AJConfigStore *store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        store = [[AJConfigStore alloc] init];
    });
    return store;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _logLock                = [[NSObject alloc] init];
        _enabled                = YES;
        _defaultPolicy          = AJPolicyAsk;
        _interceptURLScheme     = YES;
        _interceptUniversalLink = YES;
        _interceptAppStore      = YES;
        _interceptDirectLaunch  = YES;
        _filterSystemProcesses  = YES;
        _promptTimeoutSeconds   = AJDefaultPromptTimeoutSeconds;
        _onceGraceWindowSeconds = AJDefaultOnceGraceWindowSeconds;
        _autoBlockWhenLocked    = YES;
        _enableLogs             = YES;
        _mutablePairRules       = [NSMutableDictionary dictionary];
        _mutableSourceRules     = [NSMutableDictionary dictionary];
        _mutableTargetRules     = [NSMutableDictionary dictionary];
        [self reload];
    }
    return self;
}

#pragma mark - Thread-Safe Scalar Properties

- (BOOL)enabled { @synchronized(self) { return _enabled; } }
- (void)setEnabled:(BOOL)enabled { @synchronized(self) { _enabled = enabled; } }

- (AJPolicy)defaultPolicy { @synchronized(self) { return _defaultPolicy; } }
- (void)setDefaultPolicy:(AJPolicy)defaultPolicy { @synchronized(self) { _defaultPolicy = AJSanitizeExplicitPolicy(defaultPolicy); } }

- (BOOL)interceptURLScheme { @synchronized(self) { return _interceptURLScheme; } }
- (void)setInterceptURLScheme:(BOOL)v { @synchronized(self) { _interceptURLScheme = v; } }

- (BOOL)interceptUniversalLink { @synchronized(self) { return _interceptUniversalLink; } }
- (void)setInterceptUniversalLink:(BOOL)v { @synchronized(self) { _interceptUniversalLink = v; } }

- (BOOL)interceptAppStore { @synchronized(self) { return _interceptAppStore; } }
- (void)setInterceptAppStore:(BOOL)v { @synchronized(self) { _interceptAppStore = v; } }

- (BOOL)interceptDirectLaunch { @synchronized(self) { return _interceptDirectLaunch; } }
- (void)setInterceptDirectLaunch:(BOOL)v { @synchronized(self) { _interceptDirectLaunch = v; } }

- (BOOL)filterSystemProcesses { @synchronized(self) { return _filterSystemProcesses; } }
- (void)setFilterSystemProcesses:(BOOL)v { @synchronized(self) { _filterSystemProcesses = v; } }

- (NSInteger)promptTimeoutSeconds { @synchronized(self) { return _promptTimeoutSeconds; } }
- (void)setPromptTimeoutSeconds:(NSInteger)v {
    @synchronized(self) {
        _promptTimeoutSeconds = MAX(AJMinimumPromptTimeoutSeconds, MIN(AJMaximumPromptTimeoutSeconds, v));
    }
}

- (NSInteger)onceGraceWindowSeconds { @synchronized(self) { return _onceGraceWindowSeconds; } }
- (void)setOnceGraceWindowSeconds:(NSInteger)v {
    @synchronized(self) {
        _onceGraceWindowSeconds = MAX(0, MIN(AJMaximumOnceGraceWindowSeconds, v));
    }
}

- (BOOL)autoBlockWhenLocked { @synchronized(self) { return _autoBlockWhenLocked; } }
- (void)setAutoBlockWhenLocked:(BOOL)v { @synchronized(self) { _autoBlockWhenLocked = v; } }

- (BOOL)enableLogs { @synchronized(self) { return _enableLogs; } }
- (void)setEnableLogs:(BOOL)v { @synchronized(self) { _enableLogs = v; } }

- (NSDictionary<NSString *, NSNumber *> *)pairRules {
    @synchronized(self) { return [self.mutablePairRules copy]; }
}

- (NSDictionary<NSString *, NSNumber *> *)sourceRules {
    @synchronized(self) { return [self.mutableSourceRules copy]; }
}

- (NSDictionary<NSString *, NSNumber *> *)targetRules {
    @synchronized(self) { return [self.mutableTargetRules copy]; }
}

#pragma mark - Reload & Save

- (void)reload {
    // 先在锁外完成跨进程偏好读取与解析，再持锁原子替换全部字段，避免瞬时默认值竞态。
    id raw = AJReadPref(AJConfigKey);
    NSDictionary *dict = [raw isKindOfClass:NSDictionary.class] ? (NSDictionary *)raw : nil;

    BOOL enabled                = dict ? AJBoolValue(dict, @"enabled", YES) : YES;
    AJPolicy defaultPolicy      = (dict && [dict[@"defaultPolicy"] respondsToSelector:@selector(integerValue)])
                                    ? AJSanitizeExplicitPolicy([dict[@"defaultPolicy"] integerValue])
                                    : AJPolicyAsk;
    BOOL interceptURLScheme     = dict ? AJBoolValue(dict, @"interceptURLScheme", YES) : YES;
    BOOL interceptUniversalLink = dict ? AJBoolValue(dict, @"interceptUniversalLink", YES) : YES;
    BOOL interceptAppStore      = dict ? AJBoolValue(dict, @"interceptAppStore", YES) : YES;
    BOOL interceptDirectLaunch  = dict ? AJBoolValue(dict, @"interceptDirectLaunch", YES) : YES;
    BOOL filterSystemProcesses  = dict ? AJBoolValue(dict, @"filterSystemProcesses", YES) : YES;
    NSInteger timeout           = dict ? AJIntegerValue(dict, @"promptTimeoutSeconds", AJDefaultPromptTimeoutSeconds,
                                                        AJMinimumPromptTimeoutSeconds, AJMaximumPromptTimeoutSeconds)
                                       : AJDefaultPromptTimeoutSeconds;
    NSInteger grace             = dict ? AJIntegerValue(dict, @"onceGraceWindowSeconds", AJDefaultOnceGraceWindowSeconds,
                                                        0, AJMaximumOnceGraceWindowSeconds)
                                       : AJDefaultOnceGraceWindowSeconds;
    BOOL autoBlockWhenLocked    = dict ? AJBoolValue(dict, @"autoBlockWhenLocked", YES) : YES;
    BOOL enableLogs             = dict ? AJBoolValue(dict, @"enableLogs", YES) : YES;
    NSMutableDictionary *pairs   = dict ? AJLoadPolicyDictionary(dict[@"pairRules"], YES) : [NSMutableDictionary dictionary];
    NSMutableDictionary *sources = dict ? AJLoadPolicyDictionary(dict[@"sourceRules"], NO) : [NSMutableDictionary dictionary];
    NSMutableDictionary *targets = dict ? AJLoadPolicyDictionary(dict[@"targetRules"], NO) : [NSMutableDictionary dictionary];

    @synchronized(self) {
        _enabled                = enabled;
        _defaultPolicy          = defaultPolicy;
        _interceptURLScheme     = interceptURLScheme;
        _interceptUniversalLink = interceptUniversalLink;
        _interceptAppStore      = interceptAppStore;
        _interceptDirectLaunch  = interceptDirectLaunch;
        _filterSystemProcesses  = filterSystemProcesses;
        _promptTimeoutSeconds   = timeout;
        _onceGraceWindowSeconds = grace;
        _autoBlockWhenLocked    = autoBlockWhenLocked;
        _enableLogs             = enableLogs;
        _mutablePairRules       = pairs;
        _mutableSourceRules     = sources;
        _mutableTargetRules     = targets;
    }
}

- (BOOL)saveAndNotify {
    NSDictionary *payload = nil;
    @synchronized(self) {
        payload = @{
            @"enabled":                @(_enabled),
            @"defaultPolicy":          @(AJSanitizeExplicitPolicy(_defaultPolicy)),
            @"interceptURLScheme":     @(_interceptURLScheme),
            @"interceptUniversalLink": @(_interceptUniversalLink),
            @"interceptAppStore":      @(_interceptAppStore),
            @"interceptDirectLaunch":  @(_interceptDirectLaunch),
            @"filterSystemProcesses":  @(_filterSystemProcesses),
            @"promptTimeoutSeconds":   @(_promptTimeoutSeconds),
            @"onceGraceWindowSeconds": @(_onceGraceWindowSeconds),
            @"autoBlockWhenLocked":    @(_autoBlockWhenLocked),
            @"enableLogs":             @(_enableLogs),
            @"pairRules":              [self.mutablePairRules copy],
            @"sourceRules":            [self.mutableSourceRules copy],
            @"targetRules":            [self.mutableTargetRules copy],
        };
    }
    BOOL ok = AJWritePref(AJConfigKey, payload);
    if (ok) {
        notify_post(AJNotifyConfigChanged);
    }
    return ok;
}

#pragma mark - Rules

- (AJPolicy)pairPolicyForSource:(NSString *)sourceBundleID target:(NSString *)targetBundleID {
    NSString *key = AJPairRuleKey(sourceBundleID, targetBundleID);
    if (!key) return AJPolicyFollowDefault;
    @synchronized(self) {
        NSNumber *val = self.mutablePairRules[key];
        return val ? (AJPolicy)val.integerValue : AJPolicyFollowDefault;
    }
}

- (void)setPairPolicy:(AJPolicy)policy forSource:(NSString *)sourceBundleID target:(NSString *)targetBundleID {
    NSString *key = AJPairRuleKey(sourceBundleID, targetBundleID);
    if (!key) return;
    @synchronized(self) {
        if (policy == AJPolicyFollowDefault) {
            [self.mutablePairRules removeObjectForKey:key];
        } else {
            self.mutablePairRules[key] = @(AJSanitizeExplicitPolicy(policy));
        }
    }
    [self saveAndNotify];
}

- (AJPolicy)sourcePolicyForBundleID:(NSString *)sourceBundleID {
    if (![sourceBundleID isKindOfClass:NSString.class] || sourceBundleID.length == 0) return AJPolicyFollowDefault;
    @synchronized(self) {
        NSNumber *val = self.mutableSourceRules[sourceBundleID];
        return val ? (AJPolicy)val.integerValue : AJPolicyFollowDefault;
    }
}

- (void)setSourcePolicy:(AJPolicy)policy forBundleID:(NSString *)sourceBundleID {
    if (![sourceBundleID isKindOfClass:NSString.class] || sourceBundleID.length == 0) return;
    @synchronized(self) {
        if (policy == AJPolicyFollowDefault) {
            [self.mutableSourceRules removeObjectForKey:sourceBundleID];
        } else {
            self.mutableSourceRules[sourceBundleID] = @(AJSanitizeExplicitPolicy(policy));
        }
    }
    [self saveAndNotify];
}

- (AJPolicy)targetPolicyForBundleID:(NSString *)targetBundleID {
    if (![targetBundleID isKindOfClass:NSString.class] || targetBundleID.length == 0) return AJPolicyFollowDefault;
    @synchronized(self) {
        NSNumber *val = self.mutableTargetRules[targetBundleID];
        return val ? (AJPolicy)val.integerValue : AJPolicyFollowDefault;
    }
}

- (void)setTargetPolicy:(AJPolicy)policy forBundleID:(NSString *)targetBundleID {
    if (![targetBundleID isKindOfClass:NSString.class] || targetBundleID.length == 0) return;
    @synchronized(self) {
        if (policy == AJPolicyFollowDefault) {
            [self.mutableTargetRules removeObjectForKey:targetBundleID];
        } else {
            self.mutableTargetRules[targetBundleID] = @(AJSanitizeExplicitPolicy(policy));
        }
    }
    [self saveAndNotify];
}

- (void)resetAllRules {
    @synchronized(self) {
        [self.mutablePairRules removeAllObjects];
        [self.mutableSourceRules removeAllObjects];
        [self.mutableTargetRules removeAllObjects];
    }
    [self saveAndNotify];
}

#pragma mark - Logs (Isolated Lock)

- (NSArray<AJLogEntry *> *)readLogs {
    @synchronized(self.logLock) {
        id raw = AJReadPref(AJLogsKey);
        if (![raw isKindOfClass:NSArray.class]) return @[];
        NSMutableArray<AJLogEntry *> *entries = [NSMutableArray array];
        for (id item in (NSArray *)raw) {
            AJLogEntry *entry = [AJLogEntry fromDictionary:item];
            if (entry) [entries addObject:entry];
        }
        return [entries copy];
    }
}

- (void)appendLogEntry:(AJLogEntry *)entry {
    if (!entry || !self.enableLogs) return;
    @synchronized(self.logLock) {
        id raw = AJReadPref(AJLogsKey);
        NSMutableArray *list = [raw isKindOfClass:NSArray.class] ? [raw mutableCopy] : [NSMutableArray array];
        [list insertObject:[entry toDictionary] atIndex:0];
        if (list.count > AJMaxLogEntries) {
            [list removeObjectsInRange:NSMakeRange(AJMaxLogEntries, list.count - AJMaxLogEntries)];
        }
        AJWritePref(AJLogsKey, list);
    }
}

- (void)clearLogs {
    @synchronized(self.logLock) {
        AJWritePref(AJLogsKey, @[]);
    }
}

@end
