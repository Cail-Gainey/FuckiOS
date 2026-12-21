// 功能元数据来自公共目录；模块控制器按类名解析，支持移除模块构建。
#import "FIRootListController.h"
#import "../Common/FIFeatureCatalog.h"
#import <notify.h>

@interface FIRootListController ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *capabilities;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *probeSequences;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *notificationTokens;
@end

@implementation FIRootListController
- (instancetype)init {
    if ((self = [super init])) {
        _capabilities = [NSMutableDictionary dictionary];
        _probeSequences = [NSMutableDictionary dictionary];
        _notificationTokens = [NSMutableArray array];
    }
    return self;
}
- (void)dealloc {
    for (NSNumber *token in self.notificationTokens) notify_cancel(token.intValue);
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"FuckiOS";
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *feature in FIBuiltFeatures()) {
        NSString *identifier = feature[@"identifier"];
        int token = NOTIFY_TOKEN_INVALID;
        NSString *response = [NSString stringWithFormat:@"com.gainey.fuckios.%@.daemonProbeResponse", identifier];
        if (notify_register_dispatch(response.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
            uint64_t state = 0;
            if (notify_get_state(receivedToken, &state) != NOTIFY_STATUS_OK) return;
            typeof(self) self = weakSelf;
            if (!self || (state >> 8) != self.probeSequences[identifier].unsignedLongLongValue) return;
            // 核心读写能力由实际 daemon 判断，单纯已加载不代表可拦截。
            self.capabilities[identifier] = @((state & ((1 << 3) | (1 << 4))) == ((1 << 3) | (1 << 4)));
            self->_specifiers = nil;
            [self reloadSpecifiers];
        }) == NOTIFY_STATUS_OK) [self.notificationTokens addObject:@(token)];
    }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    for (NSDictionary *feature in FIBuiltFeatures()) {
        if (!FIFeatureSupportsMajorVersion(feature, NSProcessInfo.processInfo.operatingSystemVersion.majorVersion)) continue;
        // 只查元数据以唤起系统服务，不在设置首页提取剪贴板文本。
        (void)UIPasteboard.generalPasteboard.changeCount;
        NSString *identifier = feature[@"identifier"];
        uint64_t sequence = 0;
        arc4random_buf(&sequence, sizeof(sequence));
        sequence = (sequence & 0x00FFFFFFFFFFFFFFULL) | 1;
        self.probeSequences[identifier] = @(sequence);
        self.capabilities[identifier] = @NO;
        NSString *request = [NSString stringWithFormat:@"com.gainey.fuckios.%@.daemonProbeRequest", identifier];
        int token = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(request.UTF8String, &token) == NOTIFY_STATUS_OK) {
            if (notify_set_state(token, sequence) == NOTIFY_STATUS_OK) notify_post(request.UTF8String);
            notify_cancel(token);
        }
    }
    _specifiers = nil;
    [self reloadSpecifiers];
}

/** 根据系统范围与本次 daemon 探测结果决定是否允许开启。 */
- (BOOL)isAvailable:(NSDictionary *)feature {
    return FIFeatureSupportsMajorVersion(feature, NSProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        && [self.capabilities[feature[@"identifier"]] boolValue];
}
- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *feature in FIBuiltFeatures()) {
            PSSpecifier *group = [PSSpecifier groupSpecifierWithName:feature[@"name"]];
            [group setProperty:@"修改开关后注销生效" forKey:@"footerText"];
            [items addObject:group];
            PSSpecifier *toggle = [PSSpecifier preferenceSpecifierNamed:feature[@"name"] target:self
                set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:)
                detail:Nil cell:PSSwitchCell edit:Nil];
            [toggle setProperty:feature forKey:@"feature"];
            [toggle setProperty:@([self isAvailable:feature]) forKey:@"enabled"];
            [items addObject:toggle];
            Class controller = NSClassFromString(feature[@"controller"]);
            if (controller) {
                PSSpecifier *link = [PSSpecifier preferenceSpecifierNamed:@"规则与记录" target:self set:NULL get:NULL
                    detail:controller cell:PSLinkCell edit:Nil];
                [link setProperty:@YES forKey:@"enabled"];
                [items addObject:link];
            }
        }
        _specifiers = [items copy];
    }
    return _specifiers;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSDictionary *feature = [specifier propertyForKey:@"feature"];
    return @([self isAvailable:feature] && FIFeatureIsEnabled(feature));
}

/** 总开关修改模块的同一配置对象，不创建第二份启用状态。 */
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSDictionary *feature = [specifier propertyForKey:@"feature"];
    if (!feature || ([value boolValue] && ![self isAvailable:feature])) return;
    id raw = FIReadPreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"]);
    NSMutableDictionary *config = [raw isKindOfClass:NSDictionary.class] ? [raw mutableCopy] : [NSMutableDictionary dictionary];
    config[@"enabled"] = @([value boolValue]);
    if (FIWritePreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"], config)) {
        notify_post([feature[@"notification"] UTF8String]);
    }
}
@end
