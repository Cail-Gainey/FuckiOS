// 应用跳转模块设置首页控制器实现。
#import "AJRootListController.h"
#import "AJRuleListController.h"
#import "AJAppListController.h"
#import "AJLogListController.h"
#import "../Shared/AJConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"
#import <notify.h>

@interface AJRootListController ()
@property (nonatomic, assign) int configNotifyToken;
@end

@implementation AJRootListController

- (instancetype)init {
    self = [super init];
    if (self) {
        _configNotifyToken = NOTIFY_TOKEN_INVALID;
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationDidEnterBackgroundNotification object:nil];
    if (_configNotifyToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_configNotifyToken);
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = FIAppJumpFeature()[@"name"];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dismissTestPrompts:)
                                                 name:UIApplicationDidEnterBackgroundNotification object:nil];

    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(AJNotifyConfigChanged, &_configNotifyToken, dispatch_get_main_queue(), ^(int token) {
        [[AJConfigStore sharedStore] reload];
        [weakSelf reloadSpecifiers];
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[AJConfigStore sharedStore] reload];
    [self reloadSpecifiers];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self dismissTestPrompts:nil];
}

- (void)dismissTestPrompts:(nullable NSNotification *)notification {
    notify_post(AJNotifyDismissTestPrompt);
}

#pragma mark - Specifier Helpers

- (PSSpecifier *)switchSpecifierWithName:(NSString *)name key:(NSString *)key {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:Nil cell:AJPSSwitchCell edit:Nil];
    [spec setProperty:key forKey:@"key"];
    spec.identifier = key;
    return spec;
}

- (PSSpecifier *)listSpecifierWithName:(NSString *)name key:(NSString *)key values:(NSArray *)values titles:(NSArray<NSString *> *)titles {
    Class listItemsCls = NSClassFromString(@"PSListItemsController");
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:listItemsCls cell:AJPSLinkListCell edit:Nil];
    [spec setProperty:key forKey:@"key"];
    spec.identifier = key;
    [spec setValues:values titles:titles];
    return spec;
}

- (PSSpecifier *)linkSpecifierWithName:(NSString *)name controllerClass:(Class)cls identifier:(NSString *)identifier {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name target:self set:NULL get:NULL
                                                       detail:cls cell:AJPSLinkCell edit:Nil];
    spec.identifier = identifier;
    [spec setProperty:@YES forKey:@"enabled"];
    return spec;
}

- (PSSpecifier *)buttonSpecifierWithName:(NSString *)name action:(SEL)action destructive:(BOOL)destructive {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name target:self set:NULL get:NULL
                                                       detail:Nil cell:AJPSButtonCell edit:Nil];
    spec.buttonAction = action;
    if (destructive) [spec setProperty:@(1) forKey:@"alignment"];
    return spec;
}

- (NSArray<PSSpecifier *> *)specifiers {
    if (!_specifiers) {
        NSMutableArray<PSSpecifier *> *specs = [NSMutableArray array];
        NSArray *policyValues = @[@(AJPolicyAsk), @(AJPolicyAlwaysAllow), @(AJPolicyAlwaysBlock)];
        NSArray *policyTitles = @[@"询问", @"始终允许", @"始终拦截"];

        [specs addObject:[PSSpecifier groupSpecifierWithName:@"跳转规则"]];
        [specs addObject:[self listSpecifierWithName:@"默认策略" key:@"defaultPolicy" values:policyValues titles:policyTitles]];
        [specs addObject:[self switchSpecifierWithName:@"拦截 URL Scheme" key:@"interceptURLScheme"]];
        [specs addObject:[self switchSpecifierWithName:@"拦截通用链接" key:@"interceptUniversalLink"]];
        [specs addObject:[self switchSpecifierWithName:@"拦截 App Store 跳转" key:@"interceptAppStore"]];
        [specs addObject:[self switchSpecifierWithName:@"拦截无链接应用拉起" key:@"interceptDirectLaunch"]];
        [specs addObject:[self switchSpecifierWithName:@"过滤系统进程" key:@"filterSystemProcesses"]];
        [specs addObject:[self linkSpecifierWithName:@"配对规则（来源 → 目标）" controllerClass:AJRuleListController.class identifier:@"aj_open_pairs"]];
        [specs addObject:[self linkSpecifierWithName:@"应用默认规则" controllerClass:AJAppListController.class identifier:@"aj_open_apps"]];

        [specs addObject:[PSSpecifier groupSpecifierWithName:@"弹窗"]];
        [specs addObject:[self listSpecifierWithName:@"超时拦截" key:@"promptTimeoutSeconds"
                                              values:@[@10, @15, @20, @30] titles:@[@"10 秒", @"15 秒", @"20 秒", @"30 秒"]]];
        [specs addObject:[self listSpecifierWithName:@"临时决策窗口" key:@"onceGraceWindowSeconds"
                                              values:@[@0, @1, @3, @5, @10] titles:@[@"关闭", @"1 秒", @"3 秒", @"5 秒", @"10 秒"]]];
        [specs addObject:[self switchSpecifierWithName:@"锁屏时拦截" key:@"autoBlockWhenLocked"]];

        [specs addObject:[PSSpecifier groupSpecifierWithName:@"记录与管理"]];
        [specs addObject:[self switchSpecifierWithName:@"记录跳转日志" key:@"enableLogs"]];
        [specs addObject:[self linkSpecifierWithName:@"跳转记录" controllerClass:AJLogListController.class identifier:@"aj_open_logs"]];
        [specs addObject:[self buttonSpecifierWithName:@"测试弹窗" action:@selector(triggerTestPopup) destructive:NO]];
        [specs addObject:[self buttonSpecifierWithName:@"重置跳转规则" action:@selector(confirmResetAllRules) destructive:YES]];

        _specifiers = [specs copy];
    }
    return _specifiers;
}

#pragma mark - Read / Write

- (nullable id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    AJConfigStore *store = [AJConfigStore sharedStore];
    if ([key isEqualToString:@"defaultPolicy"])          return @(store.defaultPolicy);
    if ([key isEqualToString:@"interceptURLScheme"])     return @(store.interceptURLScheme);
    if ([key isEqualToString:@"interceptUniversalLink"]) return @(store.interceptUniversalLink);
    if ([key isEqualToString:@"interceptAppStore"])      return @(store.interceptAppStore);
    if ([key isEqualToString:@"interceptDirectLaunch"])  return @(store.interceptDirectLaunch);
    if ([key isEqualToString:@"filterSystemProcesses"])  return @(store.filterSystemProcesses);
    if ([key isEqualToString:@"promptTimeoutSeconds"])   return @(store.promptTimeoutSeconds);
    if ([key isEqualToString:@"onceGraceWindowSeconds"]) return @(store.onceGraceWindowSeconds);
    if ([key isEqualToString:@"autoBlockWhenLocked"])    return @(store.autoBlockWhenLocked);
    if ([key isEqualToString:@"enableLogs"])             return @(store.enableLogs);
    return nil;
}

- (void)setPreferenceValue:(nullable id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    AJConfigStore *store = [AJConfigStore sharedStore];
    if ([key isEqualToString:@"defaultPolicy"])               store.defaultPolicy = (AJPolicy)[value integerValue];
    else if ([key isEqualToString:@"interceptURLScheme"])     store.interceptURLScheme = [value boolValue];
    else if ([key isEqualToString:@"interceptUniversalLink"]) store.interceptUniversalLink = [value boolValue];
    else if ([key isEqualToString:@"interceptAppStore"])      store.interceptAppStore = [value boolValue];
    else if ([key isEqualToString:@"interceptDirectLaunch"])  store.interceptDirectLaunch = [value boolValue];
    else if ([key isEqualToString:@"filterSystemProcesses"])  store.filterSystemProcesses = [value boolValue];
    else if ([key isEqualToString:@"promptTimeoutSeconds"])   store.promptTimeoutSeconds = [value integerValue];
    else if ([key isEqualToString:@"onceGraceWindowSeconds"]) store.onceGraceWindowSeconds = [value integerValue];
    else if ([key isEqualToString:@"autoBlockWhenLocked"])    store.autoBlockWhenLocked = [value boolValue];
    else if ([key isEqualToString:@"enableLogs"])             store.enableLogs = [value boolValue];
    [store saveAndNotify];
}

#pragma mark - Navigation & Actions

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    if ([spec.identifier isEqualToString:@"aj_open_pairs"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self.navigationController pushViewController:[[AJRuleListController alloc] init] animated:YES];
        return;
    }
    if ([spec.identifier isEqualToString:@"aj_open_apps"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self.navigationController pushViewController:[[AJAppListController alloc] init] animated:YES];
        return;
    }
    if ([spec.identifier isEqualToString:@"aj_open_logs"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self.navigationController pushViewController:[[AJLogListController alloc] init] animated:YES];
        return;
    }
    [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}

- (void)triggerTestPopup {
    if (![AJConfigStore sharedStore].enabled) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"功能未开启"
                                                                       message:@"请在合集首页开启“应用跳转拦截”并注销后再测试。"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    notify_post(AJNotifyTestPromptRequest);
}

- (void)confirmResetAllRules {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重置跳转规则"
                                                                   message:@"将清除所有配对规则与应用默认规则，恢复为跟随全局默认。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定重置" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [[AJConfigStore sharedStore] resetAllRules];
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
