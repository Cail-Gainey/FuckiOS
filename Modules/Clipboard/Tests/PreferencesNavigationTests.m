// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "PreferencesFixture.h"
#import "PreferencesShim.h"

@interface PSSpecifier ()
@property (nonatomic, strong) NSMutableDictionary *testProperties;
@property (nonatomic, strong) id testTarget;
@end

@implementation PSSpecifier
+ (instancetype)preferenceSpecifierNamed:(NSString *)title target:(id)target set:(SEL)set get:(SEL)get
                                  detail:(Class)detail cell:(PSCellType)cell edit:(Class)edit {
    PSSpecifier *specifier = [[self alloc] init];
    specifier.name = title;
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

@implementation FCTestNavigationController
- (void)pushViewController:(id)controller animated:(BOOL)animated {
    self.lastController = controller;
    self.pushCount += 1;
}
@end
@implementation UITableView
- (void)deselectRowAtIndexPath:(NSIndexPath *)indexPath animated:(BOOL)animated { self.deselectionCount += 1; }
@end
@implementation PSListController
- (instancetype)init {
    if ((self = [super init])) self.navigationController = [[FCTestNavigationController alloc] init];
    return self;
}
- (NSArray<PSSpecifier *> *)specifiers { return _specifiers; }
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath {
    return [self specifiers][[indexPath indexAtPosition:0]];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    self.defaultSelectionCount += 1;
}
@end
@implementation FCAppListController
@end
@implementation FCLogListController
@end

/** 验证生产代码生成的入口参数和真实点击路由。 */
static void FCCheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

int main(void) {
    @autoreleasepool {
        FCTestResetPreferences();
        FCRootListController *root = [[FCRootListController alloc] init];
        NSArray<PSSpecifier *> *specifiers = root.specifiers;
        NSArray<NSString *> *identifiers = @[@"fc_open_apps", @"fc_open_logs"];
        NSArray *classes = @[FCAppListController.class, FCLogListController.class];
        UITableView *table = [[UITableView alloc] init];
        for (NSUInteger i = 0; i < identifiers.count; i++) {
            NSUInteger index = [specifiers indexOfObjectPassingTest:^BOOL(PSSpecifier *specifier, NSUInteger position, BOOL *stop) {
                return [specifier.identifier isEqualToString:identifiers[i]];
            }];
            FCCheck(index != NSNotFound, @"Navigation entry exists");
            PSSpecifier *link = specifiers[index];
            FCCheck(link.cellType == PSLinkCell && link.detailControllerClass == classes[i] &&
                    [[link propertyForKey:@"enabled"] boolValue] && link.testTarget == root,
                    @"Navigation link has its target controller and is enabled");
            [root tableView:table didSelectRowAtIndexPath:[NSIndexPath indexPathWithIndex:index]];
            FCCheck([root.navigationController.lastController isKindOfClass:classes[i]], @"Tap pushes the intended page");
        }
        FCCheck(root.navigationController.pushCount == 2 && table.deselectionCount == 2 && root.defaultSelectionCount == 0,
                @"Both navigation taps are handled once by the production route");
        PSSpecifier *filter = nil;
        for (PSSpecifier *specifier in specifiers) {
            if ([specifier.identifier isEqualToString:@"filterSystemServices"]) { filter = specifier; break; }
        }
        FCCheck(filter && filter.cellType == PSSwitchCell && ![[root readPreferenceValue:filter] boolValue],
                @"System service switch exists and defaults off");
        [root setPreferenceValue:@YES specifier:filter];
        FCCheck([[root readPreferenceValue:filter] boolValue] && [FCTestStoredPreference(@"FuckiOS.Clipboard.Config.v1")[@"filterSystemServices"] boolValue],
                @"Production switch setter persists the selected filter");
        [root dismissTestPrompts:nil];
        FCCheck([FCTestPreferenceEvents().lastObject isEqualToString:@"notify:com.gainey.fuckios.clipboard.dismissTestPrompt"],
                @"Leaving settings emits only the dedicated test dismissal");
        puts("PASS: production settings factories create enabled links; app/log taps push the correct pages");
    }
    return 0;
}
