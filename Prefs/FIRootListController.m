// 功能元数据来自公共目录；模块控制器按类名解析，支持移除模块构建。
#import "FIRootListController.h"
#import "../Common/FIFeatureCatalog.h"
#import <notify.h>

@interface FIRootListController ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *capabilities;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *probeSequences;
@property (nonatomic, strong) NSMutableSet<NSString *> *probeAnswered;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *notificationTokens;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *requestTokens;
@end

@implementation FIRootListController
- (instancetype)init {
    if ((self = [super init])) {
        _capabilities = [NSMutableDictionary dictionary];
        _probeSequences = [NSMutableDictionary dictionary];
        _probeAnswered = [NSMutableSet set];
        _notificationTokens = [NSMutableArray array];
        _requestTokens = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)dealloc {
    for (NSNumber *token in self.notificationTokens) notify_cancel(token.intValue);
    for (NSNumber *token in self.requestTokens.allValues) notify_cancel(token.intValue);
}
- (NSInteger)operatingSystemMajorVersion {
    return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"FuckiOS";
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *feature in FIBuiltFeatures()) {
        if ([feature[@"localCapabilities"] boolValue]) continue;
        NSString *identifier = feature[@"identifier"];
        int token = NOTIFY_TOKEN_INVALID;
        NSString *response = [NSString stringWithFormat:@"com.gainey.fuckios.%@.daemonProbeResponse", identifier];
        if (notify_register_dispatch(response.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
            uint64_t state = 0;
            if (notify_get_state(receivedToken, &state) != NOTIFY_STATUS_OK) return;
            [weakSelf handleProbeState:state forFeature:feature];
        }) == NOTIFY_STATUS_OK) [self.notificationTokens addObject:@(token)];
    }
}

/** 保持探测请求令牌有效并发布当前序号，避免刚取消令牌导致状态丢失。 */
- (void)postProbeRequestForIdentifier:(NSString *)identifier sequence:(uint64_t)sequence {
    NSString *request = [NSString stringWithFormat:@"com.gainey.fuckios.%@.daemonProbeRequest", identifier];
    NSNumber *cached = self.requestTokens[identifier];
    int token = cached ? cached.intValue : NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) {
        if (notify_register_check(request.UTF8String, &token) != NOTIFY_STATUS_OK) return;
        self.requestTokens[identifier] = @(token);
    }
    if (notify_set_state(token, sequence) == NOTIFY_STATUS_OK) {
        notify_post(request.UTF8String);
    }
}

/** 发送一次探测，并在服务刚启动漏收时进行一次有界重试。 */
- (void)dispatchProbeForIdentifier:(NSString *)identifier sequence:(uint64_t)sequence {
    if (self.probeSequences[identifier].unsignedLongLongValue != sequence) return;
    [self postProbeRequestForIdentifier:identifier sequence:sequence];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        typeof(self) retrySelf = weakSelf;
        if (!retrySelf || retrySelf.probeSequences[identifier].unsignedLongLongValue != sequence
            || [retrySelf.probeAnswered containsObject:identifier]) return;
        [retrySelf postProbeRequestForIdentifier:identifier sequence:sequence];
    });
}

/** 按当前探测序号与功能声明掩码更新模块能力；仅在宿主进程明确回应且状态变化时刷新开关。 */
- (void)handleProbeState:(uint64_t)state forFeature:(NSDictionary *)feature {
    NSString *identifier = feature[@"identifier"];
    if (!identifier.length) return;
    uint64_t expectedSequence = self.probeSequences[identifier].unsignedLongLongValue;
    if (expectedSequence == 0 || (state >> 8) != expectedSequence) return;
    if ((state & (1ULL << 0)) == 0) return;
    [self.probeAnswered addObject:identifier];
    uint64_t requiredMask = [feature[@"probeRequiredMask"] unsignedLongLongValue];
    if (requiredMask == 0) requiredMask = (1ULL << 3) | (1ULL << 4);
    BOOL supported = (state & requiredMask) == requiredMask;
    NSNumber *previous = self.capabilities[identifier];
    self.capabilities[identifier] = @(supported);
    if (!previous || previous.boolValue != supported) {
        [self reloadSpecifiers];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSInteger major = [self operatingSystemMajorVersion];
    for (NSDictionary *feature in FIBuiltFeatures()) {
        if (!FIFeatureSupportsMajorVersion(feature, major)) continue;
        if ([feature[@"localCapabilities"] boolValue]) continue;
        NSString *identifier = feature[@"identifier"];
        uint64_t sequence = 0;
        arc4random_buf(&sequence, sizeof(sequence));
        sequence = (sequence & 0x00FFFFFFFFFFFFFFULL) | 1;
        self.probeSequences[identifier] = @(sequence);
        [self.probeAnswered removeObject:identifier];
        BOOL shouldWakePasteboard = feature[@"wakePasteboard"]
            ? [feature[@"wakePasteboard"] boolValue]
            : [identifier isEqualToString:@"clipboard"];
        if (shouldWakePasteboard) {
            __weak typeof(self) weakSelf = self;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                // 通过公开元数据查询建立 XPC 连接以唤起 pasted，不在设置首页提取剪贴板文本。
                (void)UIPasteboard.generalPasteboard.hasStrings;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf dispatchProbeForIdentifier:identifier sequence:sequence];
                });
            });
        } else {
            [self dispatchProbeForIdentifier:identifier sequence:sequence];
        }
    }
    [self reloadSpecifiers];
}

/** 根据系统范围和模块声明决定探测策略；需要明确能力响应的模块在确认前保持置灰。 */
- (BOOL)isAvailable:(NSDictionary *)feature {
    if (!feature || !FIFeatureSupportsMajorVersion(feature, [self operatingSystemMajorVersion])) return NO;
    if ([feature[@"localCapabilities"] boolValue]) {
        return FIAdFilterAPIsAvailable();
    }
    NSNumber *capability = self.capabilities[feature[@"identifier"]];
    return capability ? capability.boolValue : ![feature[@"requiresCapabilityProbe"] boolValue];
}
- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *feature in FIBuiltFeatures()) {
            NSString *identifier = feature[@"identifier"];
            PSSpecifier *group = [PSSpecifier groupSpecifierWithName:feature[@"name"]];
            group.identifier = [NSString stringWithFormat:@"%@_group", identifier];
            [group setProperty:feature[@"restartHint"] ?: @"修改开关后注销生效" forKey:@"footerText"];
            [items addObject:group];
            PSSpecifier *toggle = [PSSpecifier preferenceSpecifierNamed:feature[@"name"] target:self
                set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:)
                detail:Nil cell:PSSwitchCell edit:Nil];
            toggle.identifier = identifier;
            [toggle setProperty:identifier forKey:@"key"];
            [toggle setProperty:feature forKey:@"feature"];
            [toggle setProperty:@([self isAvailable:feature]) forKey:@"enabled"];
            [items addObject:toggle];
            Class controller = NSClassFromString(feature[@"controller"]);
            if (controller) {
                PSSpecifier *link = [PSSpecifier preferenceSpecifierNamed:feature[@"settingsName"] ?: @"规则与记录" target:self set:NULL get:NULL
                    detail:controller cell:PSLinkCell edit:Nil];
                link.identifier = [NSString stringWithFormat:@"%@_settings", identifier];
                [link setProperty:[identifier isEqualToString:@"dynamic"] ? @([self isAvailable:feature]) : @YES forKey:@"enabled"];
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
