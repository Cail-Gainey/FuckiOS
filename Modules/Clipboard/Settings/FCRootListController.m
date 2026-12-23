// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCRootListController.h"
#import "FCAppListController.h"
#import "FCLogListController.h"
#import "../Shared/FCPaths.h"
#import "../Shared/FCTypes.h"
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCIPCProtocol.h"
#import "../../../Common/FIFeatureCatalog.h"
#import <notify.h>

@interface FCRootListController ()
@property (nonatomic, assign) int configNotifyToken;
@property (nonatomic, assign) BOOL testContextActive;
@end

@implementation FCRootListController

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
    self.title = FIClipboardFeature()[@"name"];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dismissTestPrompts:)
                                                name:UIApplicationDidEnterBackgroundNotification object:nil];

    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(FCNotifyConfigChanged, &_configNotifyToken, dispatch_get_main_queue(), ^(int token) {
        [[FCConfigStore sharedStore] reload];
        [weakSelf reloadSpecifiers];
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.testContextActive = YES;
    [[FCConfigStore sharedStore] reload];
    [self reloadSpecifiers];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.testContextActive = NO;
    [self dismissTestPrompts:nil];
}

- (void)dismissTestPrompts:(nullable NSNotification *)notification {
    notify_post(FCNotifyDismissTestPrompt);
}

#pragma mark - Specifiers

- (PSSpecifier *)switchSpecifierWithName:(NSString *)name key:(NSString *)key {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:Nil
                                                         cell:PSSwitchCell
                                                         edit:Nil];
    [spec setProperty:key forKey:@"key"];
    spec.identifier = key;
    return spec;
}

- (PSSpecifier *)listSpecifierWithName:(NSString *)name
                                   key:(NSString *)key
                                values:(NSArray *)values
                                titles:(NSArray<NSString *> *)titles {
    Class listItemsCls = NSClassFromString(@"PSListItemsController");
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                       target:self
                                                          set:@selector(setPreferenceValue:specifier:)
                                                          get:@selector(readPreferenceValue:)
                                                       detail:listItemsCls
                                                         cell:PSLinkListCell
                                                         edit:Nil];
    [spec setProperty:key forKey:@"key"];
    spec.identifier = key;
    [spec setValues:values titles:titles];
    return spec;
}

- (PSSpecifier *)buttonSpecifierWithName:(NSString *)name action:(SEL)action destructive:(BOOL)destructive {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name
                                                       target:self
                                                          set:NULL
                                                          get:NULL
                                                       detail:Nil
                                                         cell:PSButtonCell
                                                         edit:Nil];
    spec.buttonAction = action;
    if (destructive) {
        [spec setProperty:@(1) forKey:@"alignment"];
    }
    return spec;
}

/** 为导航入口设置实际目标，避免无目标的 PSLinkCell 被禁用。
 * @param name 入口名称。
 * @param controllerClass 目标控制器类。
 * @param identifier 用于现有点击路由的标识。
 * @returns 可点击的导航说明项。
 */
- (PSSpecifier *)linkSpecifierWithName:(NSString *)name controllerClass:(Class)controllerClass identifier:(NSString *)identifier {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:name target:self set:NULL get:NULL
                                                    detail:controllerClass cell:PSLinkCell edit:Nil];
    spec.identifier = identifier;
    [spec setProperty:@YES forKey:@"enabled"];
    return spec;
}

/** 将同类设置放在同一组，模块页不重复合集总开关。 */
- (NSArray<PSSpecifier *> *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specs = [NSMutableArray array];
        [specs addObject:[PSSpecifier groupSpecifierWithName:@"读写规则"]];
        NSArray *values = @[@(FCPolicyAsk), @(FCPolicyAlwaysAllow), @(FCPolicyAlwaysBlock)];
        NSArray *titles = @[@"询问", @"始终允许", @"始终拦截"];
        [specs addObject:[self listSpecifierWithName:@"默认读取" key:@"defaultReadPolicy" values:values titles:titles]];
        [specs addObject:[self listSpecifierWithName:@"默认写入" key:@"defaultWritePolicy" values:values titles:titles]];
        [specs addObject:[self linkSpecifierWithName:@"应用规则" controllerClass:FCAppListController.class identifier:@"fc_open_apps"]];
        [specs addObject:[self switchSpecifierWithName:@"隐藏被拦截的剪贴板存在性" key:@"strictBlockMetadata"]];
        [specs addObject:[self switchSpecifierWithName:@"忽略系统守护进程" key:@"ignoreSystemDaemons"]];
        [specs addObject:[self switchSpecifierWithName:@"过滤系统服务" key:@"filterSystemServices"]];
        [specs addObject:[PSSpecifier groupSpecifierWithName:@"弹窗"]];
        [specs addObject:[self listSpecifierWithName:@"超时拦截" key:@"promptTimeoutSeconds" values:@[@10,@15,@20,@30] titles:@[@"10 秒",@"15 秒",@"20 秒",@"30 秒"]]];
        [specs addObject:[self listSpecifierWithName:@"临时决策窗口" key:@"onceGraceWindowSeconds" values:@[@0,@1,@3,@5,@10] titles:@[@"关闭",@"1 秒",@"3 秒",@"5 秒",@"10 秒"]]];
        [specs addObject:[self switchSpecifierWithName:@"锁屏时拦截" key:@"autoBlockWhenLocked"]];
        [specs addObject:[self switchSpecifierWithName:@"允许后跳过原生粘贴询问" key:@"bypassIOS16NativeAlert"]];
        [specs addObject:[self switchSpecifierWithName:@"放行主动粘贴" key:@"allowAuthenticatedPaste"]];
        [specs addObject:[PSSpecifier groupSpecifierWithName:@"记录与管理"]];
        [specs addObject:[self switchSpecifierWithName:@"记录访问日志" key:@"enableLogs"]];
        [specs addObject:[self linkSpecifierWithName:@"拦截记录" controllerClass:FCLogListController.class identifier:@"fc_open_logs"]];
        [specs addObject:[self buttonSpecifierWithName:@"测试弹窗" action:@selector(triggerTestPopup) destructive:NO]];
        [specs addObject:[self buttonSpecifierWithName:@"重置应用规则" action:@selector(confirmResetAllRules) destructive:YES]];
        _specifiers = [specs copy];
    }
    return _specifiers;
}

#pragma mark - Read / Write Backed by FCConfigStore

- (nullable id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    FCConfigStore *store = [FCConfigStore sharedStore];
    if ([key isEqualToString:@"enabled"])                 return @(store.enabled);
    if ([key isEqualToString:@"defaultReadPolicy"])       return @(store.defaultReadPolicy);
    if ([key isEqualToString:@"defaultWritePolicy"])      return @(store.defaultWritePolicy);
    if ([key isEqualToString:@"showContentPreview"])      return @(store.showContentPreview);
    if ([key isEqualToString:@"promptTimeoutSeconds"])    return @(store.promptTimeoutSeconds);
    if ([key isEqualToString:@"onceGraceWindowSeconds"])  return @(store.onceGraceWindowSeconds);
    if ([key isEqualToString:@"autoBlockWhenLocked"])     return @(store.autoBlockWhenLocked);
    if ([key isEqualToString:@"bypassIOS16NativeAlert"])  return @(store.bypassIOS16NativeAlert);
    if ([key isEqualToString:@"allowAuthenticatedPaste"]) return @(store.allowAuthenticatedPaste);
    if ([key isEqualToString:@"strictBlockMetadata"])     return @(store.strictBlockMetadata);
    if ([key isEqualToString:@"ignoreSystemDaemons"])     return @(store.ignoreSystemDaemons);
    if ([key isEqualToString:@"filterSystemServices"])    return @(store.filterSystemServices);
    if ([key isEqualToString:@"enableLogs"])              return @(store.enableLogs);
    return nil;
}

- (void)setPreferenceValue:(nullable id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    FCConfigStore *store = [FCConfigStore sharedStore];
    if ([key isEqualToString:@"enabled"])                 store.enabled = [value boolValue];
    else if ([key isEqualToString:@"defaultReadPolicy"])       store.defaultReadPolicy = (FCPolicy)[value integerValue];
    else if ([key isEqualToString:@"defaultWritePolicy"])      store.defaultWritePolicy = (FCPolicy)[value integerValue];
    else if ([key isEqualToString:@"showContentPreview"])      store.showContentPreview = [value boolValue];
    else if ([key isEqualToString:@"promptTimeoutSeconds"])    store.promptTimeoutSeconds = [value integerValue];
    else if ([key isEqualToString:@"onceGraceWindowSeconds"])  store.onceGraceWindowSeconds = [value integerValue];
    else if ([key isEqualToString:@"autoBlockWhenLocked"])     store.autoBlockWhenLocked = [value boolValue];
    else if ([key isEqualToString:@"bypassIOS16NativeAlert"])  store.bypassIOS16NativeAlert = [value boolValue];
    else if ([key isEqualToString:@"allowAuthenticatedPaste"]) store.allowAuthenticatedPaste = [value boolValue];
    else if ([key isEqualToString:@"strictBlockMetadata"])     store.strictBlockMetadata = [value boolValue];
    else if ([key isEqualToString:@"ignoreSystemDaemons"])     store.ignoreSystemDaemons = [value boolValue];
    else if ([key isEqualToString:@"filterSystemServices"])    store.filterSystemServices = [value boolValue];
    else if ([key isEqualToString:@"enableLogs"])              store.enableLogs = [value boolValue];

    [store saveAndNotify];
}

#pragma mark - Navigation & Actions

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    if ([spec.identifier isEqualToString:@"fc_open_apps"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self openAppList];
        return;
    }
    if ([spec.identifier isEqualToString:@"fc_open_logs"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self openLogList];
        return;
    }
    [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}

- (void)openAppList {
    FCAppListController *vc = [[FCAppListController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)openLogList {
    FCLogListController *vc = [[FCLogListController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)triggerTestPopup {
    FCPromptRequest *req = [[FCPromptRequest alloc] init];
    req.requestSeq      = (uint64_t)arc4random_uniform(UINT32_MAX - 1) + 1;
    req.requestID       = [[NSUUID UUID] UUIDString];
    req.bundleID        = @"com.apple.mobilesafari";
    req.fallbackAppName = @"Safari 浏览器";
    req.operation       = FCOperationRead;
    req.dataType        = @"纯文本";
    req.preview         = @"这是一条用于验证 剪贴板弹窗样式与 4 按钮交互的测试剪贴板内容";
    req.timeoutSeconds  = [FCConfigStore sharedStore].promptTimeoutSeconds;
    req.isTestPrompt    = YES;
    req.timestamp       = [[NSDate date] timeIntervalSince1970];

    [FCIPCProtocol writePendingTestRequest:req];

    // 新鲜探测先验证 pasted 和请求可读性，结果只改变测试内容，不改变读写规则。
    __block BOOL finished = NO;
    __block int responseToken = NOTIFY_TOKEN_INVALID;
    __block int requestToken = NOTIFY_TOKEN_INVALID;
    __weak typeof(self) weakSelf = self;
    void (^finishProbe)(FCDaemonProbeStatus) = ^(FCDaemonProbeStatus status) {
        if (finished) return;
        finished = YES;
        if (responseToken != NOTIFY_TOKEN_INVALID) notify_cancel(responseToken);
        if (requestToken != NOTIFY_TOKEN_INVALID) notify_cancel(requestToken);
        // 离开设置后不再投递延迟测试，避免它出现在真实应用中。
        if (!weakSelf || !weakSelf.testContextActive || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;

        NSString *serviceStatus = @"实际拦截服务未回应；此弹窗仅证明界面可用";
        if (status & FCDaemonProbeAlive) {
            if (!(status & FCDaemonProbeHooksInstalled)) {
                serviceStatus = @"拦截服务已加载，但尚未建立剪贴板拦截";
            } else if (!(status & FCDaemonProbePayloadReadable)) {
                serviceStatus = @"拦截服务已加载，但无法读取弹窗请求";
            } else {
                serviceStatus = @"实际拦截服务和请求通信均已连接";
            }
        }
        req.preview = [NSString stringWithFormat:@"%@\n%@", serviceStatus, req.preview];
        req.timestamp = NSDate.date.timeIntervalSince1970;
        [FCIPCProtocol writePendingTestRequest:req];
        int testToken = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(FCNotifyTestPromptRequest, &testToken) == NOTIFY_STATUS_OK) {
            notify_set_state(testToken, req.requestSeq);
        }
        notify_post(FCNotifyTestPromptRequest);
        if (testToken != NOTIFY_TOKEN_INVALID) notify_cancel(testToken);
    };

    uint32_t responseStatus = notify_register_dispatch(FCNotifyDaemonProbeResponse, &responseToken, dispatch_get_main_queue(), ^(int token) {
        uint64_t packed = 0;
        if (notify_get_state(token, &packed) == NOTIFY_STATUS_OK && (packed >> 8) == req.requestSeq) {
            finishProbe((FCDaemonProbeStatus)(packed & 0xFF));
        }
    });
    uint32_t requestStatus = notify_register_check(FCNotifyDaemonProbeRequest, &requestToken);
    if (responseStatus != NOTIFY_STATUS_OK || requestStatus != NOTIFY_STATUS_OK) {
        finishProbe(0);
        return;
    }
    uint32_t stateStatus = notify_set_state(requestToken, req.requestSeq);
    uint32_t postStatus = notify_post(FCNotifyDaemonProbeRequest);
    if (stateStatus != NOTIFY_STATUS_OK || postStatus != NOTIFY_STATUS_OK) {
        finishProbe(0);
        return;
    }
    // 保持请求令牌到探测完成；服务冷启动时通过公开元数据查询唤起，不读取剪贴板文本。
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        (void)UIPasteboard.generalPasteboard.hasStrings;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (finished) return;
            if (!weakSelf.testContextActive || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
                finishProbe(0);
                return;
            }
            notify_post(FCNotifyDaemonProbeRequest);
            // 首次请求可能早于 daemon 的监听注册，最多再补发一次。
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                if (!finished) notify_post(FCNotifyDaemonProbeRequest);
            });
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ finishProbe(0); });
}

- (void)confirmResetAllRules {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重置所有应用配置"
                                                                   message:@"将清除所有已单独配置的应用读写规则，恢复为跟随全局默认。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定重置" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [[FCConfigStore sharedStore] resetAllAppRules];
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
