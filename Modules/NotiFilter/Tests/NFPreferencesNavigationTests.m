// 执行生产设置首页，验证四个导航入口可用且跳转到正确的页面。
#import "../Settings/NFRootListController.h"
#import "../Settings/NFAppListController.h"
#import "../Settings/NFWordListController.h"
#import "../Settings/NFLogListController.h"
#import "../Shared/NFPreferencesIO.h"

static NSMutableDictionary *gPreferences;
CFPropertyListRef NFTestCopyValue(CFStringRef key, CFStringRef domain, CFStringRef user, CFStringRef host) {
    id value = gPreferences[(__bridge NSString *)key];
    return value ? CFBridgingRetain(value) : NULL;
}
void NFTestSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef domain, CFStringRef user, CFStringRef host) {
    if (value) gPreferences[(__bridge NSString *)key] = (__bridge id)value;
}
Boolean NFTestSynchronize(CFStringRef domain, CFStringRef user, CFStringRef host) { return YES; }
uint32_t NFTestNotifyPost(const char *name) { return NOTIFY_STATUS_OK; }

@interface PSSpecifier ()
@property (nonatomic, strong) NSMutableDictionary *testProperties;
@end
@implementation PSSpecifier
+ (instancetype)preferenceSpecifierNamed:(NSString *)title target:(id)target set:(SEL)set get:(SEL)get
                                  detail:(Class)detail cell:(PSCellType)cell edit:(Class)edit {
    PSSpecifier *specifier = [self new];
    specifier.name = title;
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
- (void)setValues:(NSArray *)values titles:(NSArray *)titles {}
@end
@implementation UINavigationController
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    self.lastController = controller; self.pushCount++;
}
@end
@implementation UIViewController
- (instancetype)init {
    if ((self = [super init])) _navigationController = [UINavigationController new];
    return self;
}
- (void)viewDidLoad {}
- (void)viewWillAppear:(BOOL)animated {}
@end
@implementation UITableViewController
@end
@implementation UITableView
- (void)deselectRowAtIndexPath:(NSIndexPath *)indexPath animated:(BOOL)animated { self.deselectionCount++; }
@end
@implementation PSListController
- (UITableView *)table { return nil; }
- (NSArray *)specifiers { return _specifiers; }
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath { return [self specifiers][[indexPath indexAtPosition:0]]; }
- (void)reloadSpecifiers { _specifiers = nil; }
- (void)reloadSpecifierID:(NSString *)specifierID animated:(BOOL)animated {}
- (id)readPreferenceValue:(PSSpecifier *)specifier { return nil; }
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath { self.defaultSelectionCount++; }
@end
@implementation NFAppListController
@end
@implementation NFLogListController
@end
@interface NFWordListController ()
@property (nonatomic, copy) NSString *testConfigKey;
@end
@implementation NFWordListController
- (instancetype)initWithConfigKey:(NSString *)key {
    if ((self = [super init])) _testConfigKey = [key copy];
    return self;
}
@end
/** 断言失败立即退出，捕获无目标导航项被 Preferences 禁用的问题。 */
static void Check(BOOL valid, NSString *message) {
    if (!valid) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
int main(void) {
    @autoreleasepool {
        gPreferences = [NSMutableDictionary dictionary];
        NFRootListController *root = [NFRootListController new];
        UITableView *table = [UITableView new];
        NSArray *keys = @[@"apps", @"allowWords", @"blockWords", @"logs"];
        NSArray *classes = @[NFAppListController.class, NFWordListController.class, NFWordListController.class, NFLogListController.class];
        NSArray<PSSpecifier *> *specifiers = [root specifiers];
        for (NSUInteger i = 0; i < keys.count; i++) {
            NSUInteger index = [specifiers indexOfObjectPassingTest:^BOOL(PSSpecifier *specifier, NSUInteger position, BOOL *stop) {
                return [specifier.identifier isEqualToString:keys[i]];
            }];
            Check(index != NSNotFound, @"Navigation entry exists");
            PSSpecifier *link = specifiers[index];
            Check(link.cellType == PSLinkCell && link.detailControllerClass == classes[i] && [[link propertyForKey:@"enabled"] boolValue],
                @"Navigation entry has a target controller and is enabled");
            [root tableView:table didSelectRowAtIndexPath:[NSIndexPath indexPathWithIndex:index]];
            Check([root.navigationController.lastController isKindOfClass:classes[i]], @"Tap pushes the intended page");
            if (classes[i] == NFWordListController.class) {
                NFWordListController *words = (NFWordListController *)root.navigationController.lastController;
                Check([words.testConfigKey isEqualToString:keys[i]], @"Whitelist and marketing editors receive their own config key");
            }
        }
        Check(root.navigationController.pushCount == 4 && table.deselectionCount == 4 && root.defaultSelectionCount == 0,
            @"Each tap is handled exactly once by the production route");
        PSSpecifier *toggle = specifiers[1];
        Check(toggle.cellType == PSSwitchCell && [[root readPreferenceValue:toggle] boolValue], @"Log-only mode stays enabled by default");
        [root setPreferenceValue:@NO specifier:toggle];
        Check(![[root readPreferenceValue:toggle] boolValue], @"Log-only mode still persists changes");
        puts("PASS: NotiFilter production settings links are enabled, all four taps navigate correctly and log-only mode persists");
    }
    return 0;
}
