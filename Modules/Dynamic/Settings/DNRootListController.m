// 开关即时重载；总开关仍由合集首页控制并提示注销。
#import "DNRootListController.h"
#import "../Shared/DNConfigStore.h"
@implementation DNRootListController
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"灵动岛通知"; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [DNConfigStore.sharedStore reload]; [self reloadSpecifiers]; }
- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [NSMutableArray array];
        BOOL supported = DNDeviceSupported(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion, DNMachineIdentifier());
        for (NSArray *entry in @[@[@"mode", @"显示模式"], @[@"persistent", @"通知常驻显示"],
                                 @[@"dual", @"双通知开启副岛"], @[@"verification", @"验证码滚动显示"], @[@"landscape", @"横屏弹幕通知"]]) {
            BOOL mode = [entry[0] isEqual:@"mode"];
            PSSpecifier *item = [PSSpecifier preferenceSpecifierNamed:entry[1] target:self
                set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:) detail:Nil
                cell:mode ? PSSegmentCell : PSSwitchCell edit:Nil];
            item.identifier = entry[0]; [item setProperty:entry[0] forKey:@"key"]; [item setProperty:@(supported) forKey:@"enabled"];
            if (mode) [item setValues:@[@"standard", @"minimal"] titles:@[@"标准", @"极简"]];
            [items addObject:item];
        }
        _specifiers = [items copy];
    }
    return _specifiers;
}
- (id)readPreferenceValue:(PSSpecifier *)specifier { return DNConfigStore.sharedStore.config[[specifier propertyForKey:@"key"]] ?: DNDefaultConfig()[[specifier propertyForKey:@"key"]]; }
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    if (!DNDeviceSupported(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion, DNMachineIdentifier())
        || ![DNConfigStore.sharedStore setValue:value forConfigKey:[specifier propertyForKey:@"key"]]) [self reloadSpecifiers];
}
@end
