// 广告子页不重复总开关；总开关由合集首页读写同一配置。
#import "AFRootListController.h"
#import "AFRulesListController.h"
#import "../Shared/AFConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"

@implementation AFRootListController
- (void)viewDidLoad { [super viewDidLoad]; self.title = FIAdFilterFeature()[@"name"]; }
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [AFConfigStore.sharedStore reload];
    [self reloadSpecifiers];
}
- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSArray *pair in @[@[@"内置规则", @"builtinEnabled"], @[@"拦截开屏与插屏 SDK", @"interceptSDK"], @[@"记录拦截日志", @"enableLogs"]]) {
            PSSpecifier *toggle = [PSSpecifier preferenceSpecifierNamed:pair[0] target:self
                set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:)
                detail:Nil cell:AFPSSwitchCell edit:Nil];
            toggle.identifier = pair[1];
            [toggle setProperty:pair[1] forKey:@"key"];
            BOOL available = FIFeatureSupportsMajorVersion(FIAdFilterFeature(), NSProcessInfo.processInfo.operatingSystemVersion.majorVersion) && FIAdFilterAPIsAvailable();
            [toggle setProperty:@(available) forKey:@"enabled"];
            [items addObject:toggle];
        }
        for (NSArray *pair in @[@[@"黑名单", @"blacklist"], @[@"白名单", @"whitelist"], @[@"URL 订阅", @"subscriptions"], @[@"拦截记录", @"logs"]]) {
            PSSpecifier *link = [PSSpecifier preferenceSpecifierNamed:pair[0] target:self set:NULL get:NULL
                detail:AFRulesListController.class cell:AFPSLinkCell edit:Nil];
            link.identifier = pair[1];
            [link setProperty:pair[1] forKey:@"kind"];
            [link setProperty:@YES forKey:@"enabled"];
            [items addObject:link];
        }
        _specifiers = [items copy];
    }
    return _specifiers;
}
/** 读取与运行时共用的开关，不创建独立默认状态。 */
- (id)readPreferenceValue:(PSSpecifier *)specifier { return AFConfigStore.sharedStore.configuration[[specifier propertyForKey:@"key"]]; }
/** 持久化一个开关，失败时恢复界面读取值。 */
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (![@[@"builtinEnabled", @"interceptSDK", @"enableLogs"] containsObject:key]) return;
    if ([value boolValue] && (!FIFeatureSupportsMajorVersion(FIAdFilterFeature(), NSProcessInfo.processInfo.operatingSystemVersion.majorVersion) || !FIAdFilterAPIsAvailable())) return;
    if (![AFConfigStore.sharedStore updateConfiguration:@{key: @([value boolValue])}]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"保存失败" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
    [self reloadSpecifiers];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *specifier = [self specifierAtIndexPath:indexPath];
    NSString *kind = [specifier propertyForKey:@"kind"];
    if (kind) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self.navigationController pushViewController:[[AFRulesListController alloc] initWithKind:kind] animated:YES];
    } else [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}
@end
