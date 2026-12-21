// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCConfigStore.h"
#import "FCPreferencesIO.h"
#import <notify.h>

static const NSUInteger FCMaxLogEntries = 200;

@implementation FCAppRule

+ (instancetype)ruleWithRead:(FCPolicy)readPolicy write:(FCPolicy)writePolicy {
    FCAppRule *rule = [[FCAppRule alloc] init];
    rule.readPolicy = readPolicy;
    rule.writePolicy = writePolicy;
    return rule;
}

+ (instancetype)defaultFollowingRule {
    return [self ruleWithRead:FCPolicyFollowDefault write:FCPolicyFollowDefault];
}

- (NSDictionary<NSString *, NSNumber *> *)toDictionary {
    return @{
        @"read": @(self.readPolicy),
        @"write": @(self.writePolicy),
    };
}

+ (instancetype)fromDictionary:(nullable NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return [self defaultFollowingRule];
    }
    NSNumber *r = dict[@"read"];
    NSNumber *w = dict[@"write"];
    FCPolicy rp = [r isKindOfClass:[NSNumber class]] ? (FCPolicy)r.integerValue : FCPolicyFollowDefault;
    FCPolicy wp = [w isKindOfClass:[NSNumber class]] ? (FCPolicy)w.integerValue : FCPolicyFollowDefault;
    return [self ruleWithRead:rp write:wp];
}

- (BOOL)isDefault {
    return (self.readPolicy == FCPolicyFollowDefault && self.writePolicy == FCPolicyFollowDefault);
}

@end

@implementation FCLogEntry

- (NSDictionary *)toDictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:7];
    d[@"bundleID"]  = self.bundleID ?: @"";
    d[@"appName"]   = self.appName ?: (self.bundleID ?: @"未知应用");
    d[@"operation"] = @(self.operation);
    d[@"outcome"]   = @(self.outcome);
    d[@"dataType"]  = self.dataType ?: @"";
    d[@"timestamp"] = @(self.timestamp);
    if (self.preview.length > 0) {
        d[@"preview"] = self.preview;
    }
    return [d copy];
}

+ (nullable instancetype)fromDictionary:(nullable NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    FCLogEntry *e = [[FCLogEntry alloc] init];
    e.bundleID  = [dict[@"bundleID"] isKindOfClass:[NSString class]] ? dict[@"bundleID"] : @"";
    e.appName   = [dict[@"appName"] isKindOfClass:[NSString class]] ? dict[@"appName"] : e.bundleID;
    e.operation = [dict[@"operation"] isKindOfClass:[NSNumber class]] ? (FCOperationType)[dict[@"operation"] integerValue] : FCOperationRead;
    e.outcome   = [dict[@"outcome"] isKindOfClass:[NSNumber class]] ? (FCLogOutcome)[dict[@"outcome"] integerValue] : FCLogOutcomeBlocked;
    e.dataType  = [dict[@"dataType"] isKindOfClass:[NSString class]] ? dict[@"dataType"] : @"";
    e.preview   = [dict[@"preview"] isKindOfClass:[NSString class]] ? dict[@"preview"] : nil;
    e.timestamp = [dict[@"timestamp"] isKindOfClass:[NSNumber class]] ? [dict[@"timestamp"] doubleValue] : 0;
    return e;
}

@end

@interface FCConfigStore ()
@property (nonatomic, strong) dispatch_queue_t lockQueue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, FCAppRule *> *appRules;
@property (nonatomic, strong) NSSet<NSString *> *criticalProcesses;
@property (nonatomic, strong) NSSet<NSString *> *systemServiceNames;
@end

@implementation FCConfigStore {
    BOOL _enabled;
    FCPolicy _defaultReadPolicy;
    FCPolicy _defaultWritePolicy;
    BOOL _showContentPreview;
    NSInteger _promptTimeoutSeconds;
    NSInteger _onceGraceWindowSeconds;
    BOOL _autoBlockWhenLocked;
    BOOL _bypassIOS16NativeAlert;
    BOOL _allowAuthenticatedPaste;
    BOOL _strictBlockMetadata;
    BOOL _ignoreSystemDaemons;
    BOOL _filterSystemServices;
    BOOL _enableLogs;
}

+ (instancetype)sharedStore {
    static FCConfigStore *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[FCConfigStore alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lockQueue = dispatch_queue_create("com.gainey.fuckios.clipboard.configStore", DISPATCH_QUEUE_SERIAL);
        _appRules = [NSMutableDictionary dictionary];
        // Critical system processes that must never be blocked to avoid deadlocks or broken system UX.
        _criticalProcesses = [NSSet setWithArray:@[
            @"com.apple.springboard",
            @"com.apple.SpringBoard",
            @"com.apple.pasteboard.pasted",
            @"com.apple.Pasteboard",
            @"com.apple.backboardd",
            @"com.apple.Preferences",
            @"com.apple.InputUI",
            @"com.apple.UIKit.KeyboardManagement",
            @"com.apple.AccessibilityUIServer",
            @"com.apple.UserNotificationsUI",
            @"com.apple.loginwindow",
        ]];
        // 限定建议、智能分析和跨设备后台服务，不扩大为所有 Apple 应用。
        _systemServiceNames = [NSSet setWithArray:@[
            @"suggestd", @"duetexpertd", @"coreduetd", @"knowledge-agent",
            @"proactiveeventtrackerd", @"contextstored", @"intelligenced",
            @"assistantd", @"siriknowledged", @"sharingd", @"useractivityd",
        ]];
        [self applyDefaultsLocked];
        [self reload];
    }
    return self;
}

- (void)applyDefaultsLocked {
    _enabled = YES;
    _defaultReadPolicy = FCPolicyAsk;
    _defaultWritePolicy = FCPolicyAsk;
    _showContentPreview = YES;
    _promptTimeoutSeconds = FCDefaultPromptTimeoutSeconds;
    _onceGraceWindowSeconds = FCDefaultGraceWindowSeconds;
    _autoBlockWhenLocked = YES;
    _bypassIOS16NativeAlert = YES;
    _allowAuthenticatedPaste = NO;
    _strictBlockMetadata = YES;
    _ignoreSystemDaemons = YES;
    _filterSystemServices = NO;
    _enableLogs = YES;
    [_appRules removeAllObjects];
}

static BOOL FCBoolVal(NSDictionary *dict, NSString *key, BOOL fallback) {
    id v = dict[key];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : fallback;
}

static NSInteger FCIntVal(NSDictionary *dict, NSString *key, NSInteger fallback) {
    id v = dict[key];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : fallback;
}

- (void)reload {
    id raw = FCReadPreferenceObject(FCConfigPrefKey);
    dispatch_sync(self.lockQueue, ^{
        [self applyDefaultsLocked];
        if (![raw isKindOfClass:[NSDictionary class]]) {
            return;
        }
        NSDictionary *d = (NSDictionary *)raw;
        self->_enabled                 = FCBoolVal(d, @"enabled", YES);
        self->_defaultReadPolicy       = (FCPolicy)FCIntVal(d, @"defaultReadPolicy", FCPolicyAsk);
        self->_defaultWritePolicy      = (FCPolicy)FCIntVal(d, @"defaultWritePolicy", FCPolicyAsk);
        self->_showContentPreview      = FCBoolVal(d, @"showContentPreview", YES);
        self->_promptTimeoutSeconds    = MAX(FCMinimumPromptTimeoutSeconds, MIN(FCMaximumPromptTimeoutSeconds,
                                            FCIntVal(d, @"promptTimeoutSeconds", FCDefaultPromptTimeoutSeconds)));
        self->_onceGraceWindowSeconds  = MAX(0, MIN(FCMaximumGraceWindowSeconds,
                                            FCIntVal(d, @"onceGraceWindowSeconds", FCDefaultGraceWindowSeconds)));
        self->_autoBlockWhenLocked     = FCBoolVal(d, @"autoBlockWhenLocked", YES);
        self->_bypassIOS16NativeAlert  = FCBoolVal(d, @"bypassIOS16NativeAlert", YES);
        self->_allowAuthenticatedPaste = FCBoolVal(d, @"allowAuthenticatedPaste", NO);
        self->_strictBlockMetadata     = FCBoolVal(d, @"strictBlockMetadata", YES);
        self->_ignoreSystemDaemons     = FCBoolVal(d, @"ignoreSystemDaemons", YES);
        self->_filterSystemServices    = FCBoolVal(d, @"filterSystemServices", NO);
        self->_enableLogs              = FCBoolVal(d, @"enableLogs", YES);

        NSDictionary *rules = d[@"appRules"];
        if ([rules isKindOfClass:[NSDictionary class]]) {
            [rules enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                if ([key isKindOfClass:[NSString class]] && [obj isKindOfClass:[NSDictionary class]]) {
                    FCAppRule *rule = [FCAppRule fromDictionary:obj];
                    if (!rule.isDefault) {
                        self.appRules[(NSString *)key] = rule;
                    }
                }
            }];
        }
    });
}

- (NSDictionary *)serializeLocked {
    NSMutableDictionary *serializedRules = [NSMutableDictionary dictionaryWithCapacity:self.appRules.count];
    [self.appRules enumerateKeysAndObjectsUsingBlock:^(NSString *bundleID, FCAppRule *rule, BOOL *stop) {
        if (!rule.isDefault) {
            serializedRules[bundleID] = [rule toDictionary];
        }
    }];
    return @{
        @"enabled":                 @(_enabled),
        @"defaultReadPolicy":       @(_defaultReadPolicy),
        @"defaultWritePolicy":      @(_defaultWritePolicy),
        @"showContentPreview":      @(_showContentPreview),
        @"promptTimeoutSeconds":    @(_promptTimeoutSeconds),
        @"onceGraceWindowSeconds":  @(_onceGraceWindowSeconds),
        @"autoBlockWhenLocked":     @(_autoBlockWhenLocked),
        @"bypassIOS16NativeAlert":  @(_bypassIOS16NativeAlert),
        @"allowAuthenticatedPaste": @(_allowAuthenticatedPaste),
        @"strictBlockMetadata":     @(_strictBlockMetadata),
        @"ignoreSystemDaemons":     @(_ignoreSystemDaemons),
        @"filterSystemServices":    @(_filterSystemServices),
        @"enableLogs":              @(_enableLogs),
        @"appRules":                serializedRules,
    };
}

- (void)saveAndNotify {
    __block NSDictionary *snapshot = nil;
    dispatch_sync(self.lockQueue, ^{
        snapshot = [self serializeLocked];
    });
    FCWritePreferenceObject(FCConfigPrefKey, snapshot);
    notify_post(FCNotifyConfigChanged);
}

#pragma mark - Thread-safe Properties

#define FC_SYNTH_PROP(TYPE, GETTER, SETTER, IVAR) \
- (TYPE)GETTER { \
    __block TYPE val; \
    dispatch_sync(self.lockQueue, ^{ val = self->IVAR; }); \
    return val; \
} \
- (void)SETTER:(TYPE)val { \
    dispatch_sync(self.lockQueue, ^{ self->IVAR = val; }); \
}

FC_SYNTH_PROP(BOOL, enabled, setEnabled, _enabled)
FC_SYNTH_PROP(FCPolicy, defaultReadPolicy, setDefaultReadPolicy, _defaultReadPolicy)
FC_SYNTH_PROP(FCPolicy, defaultWritePolicy, setDefaultWritePolicy, _defaultWritePolicy)
FC_SYNTH_PROP(BOOL, showContentPreview, setShowContentPreview, _showContentPreview)
FC_SYNTH_PROP(NSInteger, promptTimeoutSeconds, setPromptTimeoutSeconds, _promptTimeoutSeconds)
FC_SYNTH_PROP(NSInteger, onceGraceWindowSeconds, setOnceGraceWindowSeconds, _onceGraceWindowSeconds)
FC_SYNTH_PROP(BOOL, autoBlockWhenLocked, setAutoBlockWhenLocked, _autoBlockWhenLocked)
FC_SYNTH_PROP(BOOL, bypassIOS16NativeAlert, setBypassIOS16NativeAlert, _bypassIOS16NativeAlert)
FC_SYNTH_PROP(BOOL, allowAuthenticatedPaste, setAllowAuthenticatedPaste, _allowAuthenticatedPaste)
FC_SYNTH_PROP(BOOL, strictBlockMetadata, setStrictBlockMetadata, _strictBlockMetadata)
FC_SYNTH_PROP(BOOL, ignoreSystemDaemons, setIgnoreSystemDaemons, _ignoreSystemDaemons)
FC_SYNTH_PROP(BOOL, filterSystemServices, setFilterSystemServices, _filterSystemServices)
FC_SYNTH_PROP(BOOL, enableLogs, setEnableLogs, _enableLogs)

#undef FC_SYNTH_PROP

#pragma mark - Per-App Rules

- (FCAppRule *)ruleForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) {
        return [FCAppRule defaultFollowingRule];
    }
    __block FCAppRule *result = nil;
    dispatch_sync(self.lockQueue, ^{
        FCAppRule *existing = self.appRules[bundleID];
        if (existing) {
            result = [FCAppRule ruleWithRead:existing.readPolicy write:existing.writePolicy];
        } else {
            result = [FCAppRule defaultFollowingRule];
        }
    });
    return result;
}

- (FCPolicy)effectivePolicyForBundleID:(NSString *)bundleID operation:(FCOperationType)operation {
    __block FCPolicy resolved = FCPolicyAsk;
    dispatch_sync(self.lockQueue, ^{
        if (!self->_enabled) {
            resolved = FCPolicyAlwaysAllow;
            return;
        }
        FCAppRule *rule = (bundleID.length > 0) ? self.appRules[bundleID] : nil;
        FCPolicy specific = (operation == FCOperationWrite)
            ? (rule ? rule.writePolicy : FCPolicyFollowDefault)
            : (rule ? rule.readPolicy  : FCPolicyFollowDefault);

        if (specific == FCPolicyFollowDefault) {
            resolved = (operation == FCOperationWrite) ? self->_defaultWritePolicy : self->_defaultReadPolicy;
        } else {
            resolved = specific;
        }
    });
    return resolved;
}

- (void)setPolicy:(FCPolicy)policy forBundleID:(NSString *)bundleID operation:(FCOperationType)operation {
    if (bundleID.length == 0) return;
    dispatch_sync(self.lockQueue, ^{
        FCAppRule *rule = self.appRules[bundleID];
        if (!rule) {
            rule = [FCAppRule defaultFollowingRule];
        }
        if (operation == FCOperationWrite) {
            rule.writePolicy = policy;
        } else {
            rule.readPolicy = policy;
        }
        if (rule.isDefault) {
            [self.appRules removeObjectForKey:bundleID];
        } else {
            self.appRules[bundleID] = rule;
        }
    });
    [self saveAndNotify];
}

- (void)setRule:(FCAppRule *)rule forBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return;
    dispatch_sync(self.lockQueue, ^{
        if (!rule || rule.isDefault) {
            [self.appRules removeObjectForKey:bundleID];
        } else {
            self.appRules[bundleID] = [FCAppRule ruleWithRead:rule.readPolicy write:rule.writePolicy];
        }
    });
    [self saveAndNotify];
}

- (void)removeRuleForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return;
    dispatch_sync(self.lockQueue, ^{
        [self.appRules removeObjectForKey:bundleID];
    });
    [self saveAndNotify];
}

- (void)resetAllAppRules {
    dispatch_sync(self.lockQueue, ^{
        [self.appRules removeAllObjects];
    });
    [self saveAndNotify];
}

- (NSDictionary<NSString *, FCAppRule *> *)allConfiguredRules {
    __block NSMutableDictionary<NSString *, FCAppRule *> *copy = nil;
    dispatch_sync(self.lockQueue, ^{
        copy = [NSMutableDictionary dictionaryWithCapacity:self.appRules.count];
        [self.appRules enumerateKeysAndObjectsUsingBlock:^(NSString *key, FCAppRule *obj, BOOL *stop) {
            copy[key] = [FCAppRule ruleWithRead:obj.readPolicy write:obj.writePolicy];
        }];
    });
    return [copy copy];
}

#pragma mark - System Exemptions

- (BOOL)isCriticalSystemProcess:(NSString *)bundleID {
    if (bundleID.length == 0) return NO;
    return [self.criticalProcesses containsObject:bundleID];
}

- (BOOL)shouldIgnoreBundleID:(NSString *)bundleID isApplication:(BOOL)isApp {
    return [self shouldIgnoreBundleID:bundleID processName:nil isApplication:isApp];
}

- (BOOL)shouldIgnoreBundleID:(NSString *)bundleID processName:(nullable NSString *)processName isApplication:(BOOL)isApp {
    if (bundleID.length == 0) return YES;
    if ([self isCriticalSystemProcess:bundleID]) {
        return YES;
    }
    // 普通应用沿用显式规则优先级；开启服务过滤后，先放行已识别系统服务。
    __block BOOL hasExplicitRule = NO;
    __block BOOL ignoreDaemons = YES;
    __block BOOL filterServices = NO;
    dispatch_sync(self.lockQueue, ^{
        hasExplicitRule = (self.appRules[bundleID] != nil);
        ignoreDaemons = self->_ignoreSystemDaemons;
        filterServices = self->_filterSystemServices;
    });
    if (filterServices) {
        BOOL appleIdentity = [bundleID hasPrefix:@"com.apple."];
        if (appleIdentity && [self.systemServiceNames containsObject:bundleID.pathExtension.lowercaseString]) return YES;

        // 进程名只辅助非应用身份，不能因普通应用名称相似而绕过其规则。
        if (!isApp) {
            NSString *name = processName.lastPathComponent.lowercaseString;
            if ([name hasPrefix:@"com.apple."]) name = name.pathExtension;
            if (appleIdentity && name.length > 0 && [self.systemServiceNames containsObject:name]) return YES;
            if ([self.systemServiceNames containsObject:bundleID.lowercaseString]) return YES;

            NSArray<NSString *> *parts = [bundleID componentsSeparatedByString:@"."];
            if (parts.count >= 3 && [parts[0] isEqualToString:@"pid"]) {
                long long pid = parts[1].longLongValue;
                if (pid > 0 && [parts[1] isEqualToString:[NSString stringWithFormat:@"%lld", pid]]) {
                    NSString *fallbackName = [[parts subarrayWithRange:NSMakeRange(2, parts.count - 2)] componentsJoinedByString:@"."].lowercaseString;
                    if ([fallbackName hasPrefix:@"com.apple."]) fallbackName = fallbackName.pathExtension;
                    if ([self.systemServiceNames containsObject:fallbackName] ||
                        (name.length > 0 && [self.systemServiceNames containsObject:name])) return YES;
                }
            }
        }
    }
    if (hasExplicitRule) {
        return NO;
    }
    if (ignoreDaemons && !isApp) {
        // Non-GUI system daemons (e.g. sharingd for Universal Clipboard, useractivityd, etc.)
        return YES;
    }
    return NO;
}

#pragma mark - Activity Logs

- (NSArray<FCLogEntry *> *)recentLogs {
    id raw = FCReadPreferenceObject(FCLogsPrefKey);
    if (![raw isKindOfClass:[NSArray class]]) {
        return @[];
    }
    NSMutableArray<FCLogEntry *> *entries = [NSMutableArray array];
    for (id obj in (NSArray *)raw) {
        FCLogEntry *entry = [FCLogEntry fromDictionary:obj];
        if (entry) {
            [entries addObject:entry];
        }
    }
    return [entries copy];
}

- (void)appendLogEntry:(FCLogEntry *)entry {
    if (!entry || !self.enableLogs) return;
    dispatch_sync(self.lockQueue, ^{
        id raw = FCReadPreferenceObject(FCLogsPrefKey);
        NSMutableArray *list = [raw isKindOfClass:[NSArray class]]
            ? [NSMutableArray arrayWithArray:(NSArray *)raw]
            : [NSMutableArray array];
        [list insertObject:[entry toDictionary] atIndex:0];
        if (list.count > FCMaxLogEntries) {
            [list removeObjectsInRange:NSMakeRange(FCMaxLogEntries, list.count - FCMaxLogEntries)];
        }
        FCWritePreferenceObject(FCLogsPrefKey, list);
    });
    notify_post(FCNotifyLogsChanged);
}

- (void)clearLogs {
    dispatch_sync(self.lockQueue, ^{
        FCWritePreferenceObject(FCLogsPrefKey, @[]);
    });
    notify_post(FCNotifyLogsChanged);
}

@end
