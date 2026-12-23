// 设置只展示规则控件，规则保存通过 Darwin 通知实时生效。
#import "NFRootListController.h"
#import "NFAppListController.h"
#import "NFWordListController.h"
#import "NFLogListController.h"
#import "../Shared/NFConfigStore.h"

@implementation NFRootListController
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"通知过滤"; }
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [NFConfigStore.sharedStore reload];
    [self reloadSpecifiers];
}
- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [NSMutableArray array];
        PSSpecifier *group = [PSSpecifier emptyGroupSpecifier];
        [group setProperty:@"关闭仅记录模式后，命中规则的通知将被丢弃" forKey:@"footerText"];
        [items addObject:group];
        PSSpecifier *toggle = [PSSpecifier preferenceSpecifierNamed:@"仅记录模式" target:self
            set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:) detail:Nil cell:PSSwitchCell edit:Nil];
        [toggle setProperty:@"logOnly" forKey:@"key"];
        [items addObject:toggle];
        // Preferences 需要实际目标控制器，只有点击路由仍会把 PSLinkCell 判为不可用。
        for (NSArray *link in @[@[@"apps", @"按应用配置", NFAppListController.class],
                                @[@"allowWords", @"白名单关键词", NFWordListController.class],
                                @[@"blockWords", @"营销关键词", NFWordListController.class],
                                @[@"logs", @"命中记录", NFLogListController.class]]) {
            PSSpecifier *specifier = [PSSpecifier preferenceSpecifierNamed:link[1] target:self set:NULL get:NULL
                detail:link[2] cell:PSLinkCell edit:Nil];
            specifier.identifier = link[0];
            [specifier setProperty:@YES forKey:@"enabled"];
            [items addObject:specifier];
        }
        _specifiers = items;
    }
    return _specifiers;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    return NFConfigStore.sharedStore.config[@"logOnly"] ?: @YES;
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    if (![NFConfigStore.sharedStore setValue:@([value boolValue]) forConfigKey:@"logOnly"]) {
        [self reloadSpecifiers];
    }
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *key = [self specifierAtIndexPath:indexPath].identifier;
    UIViewController *controller;
    if ([key isEqualToString:@"apps"]) controller = [NFAppListController new];
    else if ([key isEqualToString:@"logs"]) controller = [NFLogListController new];
    else if ([key isEqualToString:@"allowWords"] || [key isEqualToString:@"blockWords"]) {
        controller = [[NFWordListController alloc] initWithConfigKey:key];
    } else { [super tableView:tableView didSelectRowAtIndexPath:indexPath]; return; }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.navigationController pushViewController:controller animated:YES];
}
@end
