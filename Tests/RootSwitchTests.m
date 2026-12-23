// 验证生产 FIRootListController 的合集总开关可用性、三态能力探测、多模块隔离与配置读写。
#import "../Prefs/FIRootListController.h"
#import "../Common/FIFeatureCatalog.h"

static NSMutableDictionary<NSString *, id> *gPrefs;
static NSMutableArray<NSString *> *gEvents;

static NSString *FIPrefSlot(CFStringRef domain, CFStringRef user, CFStringRef key) {
    return [NSString stringWithFormat:@"%@|%@|%@", (__bridge NSString *)domain, (__bridge NSString *)user, (__bridge NSString *)key];
}

static void FIResetMockPrefs(void) {
    gPrefs = [NSMutableDictionary dictionary];
    gEvents = [NSMutableArray array];
}

CFPropertyListRef FITestPreferencesCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) {
    if (!CFEqual(host, kCFPreferencesAnyHost)) { fprintf(stderr, "FAIL: unexpected host\n"); exit(1); }
    [gEvents addObject:@"copy"];
    return CFBridgingRetain(gPrefs[FIPrefSlot(domain, user, key)]);
}

void FITestPreferencesSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host) {
    if (!CFEqual(host, kCFPreferencesAnyHost)) { fprintf(stderr, "FAIL: unexpected host\n"); exit(1); }
    [gEvents addObject:@"set"];
    NSString *slot = FIPrefSlot(domain, user, key);
    if (value) gPrefs[slot] = (__bridge id)value;
    else [gPrefs removeObjectForKey:slot];
}

Boolean FITestPreferencesSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host) {
    if (!CFEqual(host, kCFPreferencesAnyHost)) { fprintf(stderr, "FAIL: unexpected host\n"); exit(1); }
    [gEvents addObject:@"sync"];
    return true;
}

uint32_t FITestNotifyPost(const char *name) {
    [gEvents addObject:[@"notify:" stringByAppendingString:[NSString stringWithUTF8String:name]]];
    return NOTIFY_STATUS_OK;
}

@interface PSSpecifier ()
@property (nonatomic, strong) NSMutableDictionary *testProperties;
@property (nonatomic, strong) id testTarget;
@end

@implementation PSSpecifier
+ (instancetype)preferenceSpecifierNamed:(NSString *)title target:(id)target set:(SEL)set get:(SEL)get
                                  detail:(Class)detail cell:(PSCellType)cell edit:(Class)edit {
    PSSpecifier *specifier = [[self alloc] init];
    specifier.name = title;
    specifier.identifier = title;
    specifier.testTarget = target;
    specifier.detailControllerClass = detail;
    specifier.cellType = cell;
    specifier.testProperties = [NSMutableDictionary dictionary];
    return specifier;
}
+ (instancetype)groupSpecifierWithName:(NSString *)name {
    return [self preferenceSpecifierNamed:name target:nil set:NULL get:NULL detail:Nil cell:PSGroupCell edit:Nil];
}
+ (instancetype)emptyGroupSpecifier { return [self groupSpecifierWithName:nil]; }
- (void)setProperty:(id)value forKey:(NSString *)key { self.testProperties[key] = value; }
- (id)propertyForKey:(NSString *)key { return self.testProperties[key]; }
- (void)setValues:(NSArray *)values titles:(NSArray<NSString *> *)titles {
    self.testProperties[@"values"] = values;
    self.testProperties[@"titles"] = titles;
}
@end

@implementation UIViewController
- (void)viewDidLoad {}
- (void)viewWillAppear:(BOOL)animated {}
@end

@implementation UIPasteboard
+ (instancetype)generalPasteboard {
    static UIPasteboard *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}
- (BOOL)hasStrings { return NO; }
@end

@implementation PSListController
- (NSArray<PSSpecifier *> *)specifiers { return _specifiers; }
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath { return nil; }
- (void)reloadSpecifiers {
    _specifiers = nil;
    (void)[self specifiers];
}
- (void)reloadSpecifierID:(NSString *)specifierID animated:(BOOL)animated {}
- (id)readPreferenceValue:(PSSpecifier *)specifier { return nil; }
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {}
@end

@interface FIRootListController (FITestPrivate)
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *probeSequences;
- (NSInteger)operatingSystemMajorVersion;
- (void)handleProbeState:(uint64_t)state forFeature:(NSDictionary *)feature;
- (BOOL)isAvailable:(NSDictionary *)feature;
@end

@interface FITestRootListController : FIRootListController
@property (nonatomic, assign) NSInteger mockedMajorVersion;
@end

@implementation FITestRootListController
- (NSInteger)operatingSystemMajorVersion { return self.mockedMajorVersion; }
@end

static void FICheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

static PSSpecifier *FIFindSpecifier(NSArray<PSSpecifier *> *specs, NSString *identifier) {
    for (PSSpecifier *spec in specs) {
        if ([spec.identifier isEqualToString:identifier]) return spec;
    }
    return nil;
}

static id FIStoredFeatureConfig(NSDictionary *feature) {
    return gPrefs[FIPrefSlot((__bridge CFStringRef)feature[@"domain"],
                             (__bridge CFStringRef)feature[@"user"],
                             (__bridge CFStringRef)feature[@"configKey"])];
}

int main(void) {
    @autoreleasepool {
        FIResetMockPrefs();

        // 1. 支持的系统版本（iOS 16）在未收到探测前，已构建模块总开关均可用且能正常启停。
        FITestRootListController *root = [[FITestRootListController alloc] init];
        root.mockedMajorVersion = 16;
        NSArray<PSSpecifier *> *specs = [root specifiers];
        for (NSDictionary *feature in FIBuiltFeatures()) {
            NSString *identifier = feature[@"identifier"];
            NSString *groupID = [NSString stringWithFormat:@"%@_group", identifier];
            PSSpecifier *group = FIFindSpecifier(specs, groupID);
            PSSpecifier *toggle = FIFindSpecifier(specs, identifier);
            if ([feature[@"requiresCapabilityProbe"] boolValue]) {
                FICheck(![[toggle propertyForKey:@"enabled"] boolValue], @"Private notification API requires an explicit capability response");
                [root setPreferenceValue:@NO specifier:toggle];
                [root setPreferenceValue:@YES specifier:toggle];
                FICheck(![FIStoredFeatureConfig(feature)[@"enabled"] boolValue], @"Unconfirmed NotiFilter cannot be enabled");
                root.probeSequences[identifier] = @42;
                [root handleProbeState:(42ULL << 8) | [feature[@"probeRequiredMask"] unsignedLongLongValue] forFeature:feature];
                specs = [root specifiers];
                toggle = FIFindSpecifier(specs, identifier);
                [root setPreferenceValue:@YES specifier:toggle];
            }
            FICheck(group != nil && toggle != nil && ![group.identifier isEqualToString:toggle.identifier],
                    @"Group and toggle specifiers have distinct identifiers");
            FICheck(toggle.cellType == PSSwitchCell && [[toggle propertyForKey:@"enabled"] boolValue],
                    @"Supported OS switch is enabled before probe arrives");
            FICheck([[root readPreferenceValue:toggle] boolValue],
                    @"Switch reflects default enabled state before probe arrives");

            [root setPreferenceValue:@NO specifier:toggle];
            NSString *expectedEvent = [NSString stringWithFormat:@"notify:%@", feature[@"notification"]];
            FICheck([gEvents.lastObject isEqualToString:expectedEvent],
                    @"Disabling posts feature config changed notification");
            FICheck(![FIStoredFeatureConfig(feature)[@"enabled"] boolValue],
                    @"Disabled state is persisted to feature config");
            FICheck(![[root readPreferenceValue:toggle] boolValue], @"Switch reads back disabled");

            [root setPreferenceValue:@YES specifier:toggle];
            FICheck([gEvents.lastObject isEqualToString:expectedEvent],
                    @"Enabling posts feature config changed notification");
            FICheck([FIStoredFeatureConfig(feature)[@"enabled"] boolValue],
                    @"Re-enabled state is persisted to feature config");
            FICheck([[root readPreferenceValue:toggle] boolValue], @"Switch can be re-enabled without blocking on probe");
        }

        // 2. 过期序号或无存活标记的探测响应不会禁用开关。
        NSDictionary *clipboard = FIClipboardFeature();
        uint64_t seq = 0x12345ULL;
        root.probeSequences[@"clipboard"] = @(seq);
        [root handleProbeState:((seq - 1) << 8) | (1ULL << 0) forFeature:clipboard];
        FICheck([root isAvailable:clipboard], @"Stale probe sequence is ignored");
        [root handleProbeState:(seq << 8) | 0 forFeature:clipboard];
        FICheck([root isAvailable:clipboard], @"Probe response without Alive bit is ignored");

        // 3. 明确在线但缺少核心能力时，按各自 probeRequiredMask 置灰并拒绝开启。
        [root handleProbeState:(seq << 8) | (1ULL << 0) | (1ULL << 3) forFeature:clipboard];
        PSSpecifier *toggle = FIFindSpecifier([root specifiers], @"clipboard");
        FICheck(![root isAvailable:clipboard] && ![[toggle propertyForKey:@"enabled"] boolValue],
                @"Missing write capability disables clipboard toggle");
        FICheck(![[root readPreferenceValue:toggle] boolValue], @"Unavailable toggle reads as off");
        [root setPreferenceValue:@NO specifier:toggle];
        [root setPreferenceValue:@YES specifier:toggle];
        FICheck(![FIStoredFeatureConfig(clipboard)[@"enabled"] boolValue],
                @"Unavailable clipboard toggle refuses enabling");

#ifdef FI_HAS_APPJUMP
        NSDictionary *appJump = FIAppJumpFeature();
        root.probeSequences[@"appjump"] = @(seq);
        [root handleProbeState:(seq << 8) | (1ULL << 0) forFeature:appJump];
        PSSpecifier *ajToggle = FIFindSpecifier([root specifiers], @"appjump");
        FICheck(![root isAvailable:appJump] && ![[ajToggle propertyForKey:@"enabled"] boolValue],
                @"Missing core API disables appjump toggle");
#endif

        // 4. 明确确认能力齐备后，开关恢复可用并可重新启用。
        uint64_t seq2 = 0x12346ULL;
        root.probeSequences[@"clipboard"] = @(seq2);
        [root handleProbeState:(seq2 << 8) | (1ULL << 0) | (1ULL << 3) | (1ULL << 4) forFeature:clipboard];
        toggle = FIFindSpecifier([root specifiers], @"clipboard");
        FICheck([root isAvailable:clipboard] && [[toggle propertyForKey:@"enabled"] boolValue],
                @"Confirmed clipboard capability enables toggle");
        [root setPreferenceValue:@YES specifier:toggle];
        FICheck([[root readPreferenceValue:toggle] boolValue], @"Confirmed clipboard toggle can be enabled");

#ifdef FI_HAS_APPJUMP
        root.probeSequences[@"appjump"] = @(seq2);
        [root handleProbeState:(seq2 << 8) | (1ULL << 0) | (1ULL << 2) forFeature:appJump];
        ajToggle = FIFindSpecifier([root specifiers], @"appjump");
        FICheck([root isAvailable:appJump] && [[ajToggle propertyForKey:@"enabled"] boolValue],
                @"Confirmed appjump capability enables toggle");
#endif

        // 5. 不支持的系统版本（iOS 14 / iOS 17）置灰且无法开启。
        for (NSNumber *major in @[@14, @17]) {
            FITestRootListController *unsupported = [[FITestRootListController alloc] init];
            unsupported.mockedMajorVersion = major.integerValue;
            PSSpecifier *unsupportedToggle = FIFindSpecifier([unsupported specifiers], @"clipboard");
            FICheck(![[unsupportedToggle propertyForKey:@"enabled"] boolValue], @"Unsupported iOS disables toggle");
            FICheck(![[unsupported readPreferenceValue:unsupportedToggle] boolValue], @"Unsupported iOS reads off");
            [unsupported setPreferenceValue:@NO specifier:unsupportedToggle];
            [unsupported setPreferenceValue:@YES specifier:unsupportedToggle];
            FICheck(![FIStoredFeatureConfig(clipboard)[@"enabled"] boolValue],
                    @"Unsupported iOS refuses enabling");
        }

        puts("PASS: root switch works before probe, disables on missing capabilities or unsupported iOS, ignores stale probes");
    }
    return 0;
}
