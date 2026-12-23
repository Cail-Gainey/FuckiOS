// 执行完整生产设置控制器，核对入口导航与独立配置读写。
#import "../Settings/AFRootListController.h"
#import "../Settings/AFRulesListController.h"
#import "../Shared/AFConfigStore.h"
#import "AFPreferencesShim.h"
#import <objc/runtime.h>

static NSOperatingSystemVersion AFUnsupportedVersion(id receiver, SEL selector) { return (NSOperatingSystemVersion){17, 0, 0}; }

@implementation NSIndexPath (AFUIKit)
- (NSInteger)row { return [self indexAtPosition:1]; }
+ (instancetype)indexPathForRow:(NSInteger)row inSection:(NSInteger)section { NSUInteger indexes[] = {(NSUInteger)section, (NSUInteger)row}; return [self indexPathWithIndexes:indexes length:2]; }
@end
@implementation UIView
@end
@implementation UIViewController
- (void)viewDidLoad {}
- (void)viewWillAppear:(BOOL)animated {}
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {}
@end
@implementation UINavigationController
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated { self.lastPushed = controller; }
@end
@implementation UITableView
- (void)reloadData {}
- (void)deselectRowAtIndexPath:(NSIndexPath *)indexPath animated:(BOOL)animated {}
- (UITableViewCell *)dequeueReusableCellWithIdentifier:(NSString *)identifier { return nil; }
@end
@implementation UITableViewController
- (instancetype)initWithStyle:(UITableViewStyle)style { if ((self = [super init])) self.tableView = [UITableView new]; return self; }
@end
@implementation UILabel
@end
@implementation UITableViewCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier { if ((self = [super init])) { self.textLabel = [UILabel new]; self.detailTextLabel = [UILabel new]; } return self; }
@end
@implementation UINavigationItem
@end
@implementation UIBarButtonItem
- (instancetype)initWithTitle:(NSString *)title style:(UIBarButtonItemStyle)style target:(id)target action:(SEL)action { return [super init]; }
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)item target:(id)target action:(SEL)action { return [super init]; }
@end
@implementation UITextField
@end
@implementation UIAlertAction
+ (instancetype)actionWithTitle:(NSString *)title style:(UIAlertActionStyle)style handler:(void (^)(UIAlertAction *))handler { return [self new]; }
@end
@implementation UIAlertController
+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(UIAlertControllerStyle)style { return [self new]; }
- (void)addAction:(UIAlertAction *)action {}
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *))handler { UITextField *field = [UITextField new]; if (handler) handler(field); self.textFields = @[field]; }
@end
@interface PSSpecifier ()
@property (nonatomic, strong) NSMutableDictionary *testProperties;
@end
@implementation PSSpecifier
+ (instancetype)groupSpecifierWithName:(NSString *)name { return [self new]; }
+ (instancetype)preferenceSpecifierNamed:(NSString *)name target:(id)target set:(SEL)setter get:(SEL)getter detail:(Class)detail cell:(NSInteger)cell edit:(Class)edit { PSSpecifier *spec = [self new]; spec.testProperties = [NSMutableDictionary dictionary]; return spec; }
- (void)setProperty:(id)value forKey:(NSString *)key { self.testProperties[key] = value; }
- (id)propertyForKey:(NSString *)key { return self.testProperties[key]; }
@end
@implementation PSListController
- (NSArray *)specifiers { return _specifiers; }
- (UITableView *)table { return [UITableView new]; }
- (void)reloadSpecifiers { _specifiers = nil; (void)self.specifiers; }
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)indexPath { return self.specifiers[indexPath.row]; }
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {}
@end
@interface AFRootListController (AFTestMethods)
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
@end
@interface AFRulesListController (AFTestMethods)
- (void)reloadRows;
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section;
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath;
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath;
@end

int main(void) {
    @autoreleasepool {
        AFTestReset();
        Class processInfoClass = object_getClass(NSProcessInfo.processInfo);
        Method version = class_getInstanceMethod(processInfoClass, @selector(operatingSystemVersion));
        class_replaceMethod(processInfoClass, @selector(operatingSystemVersion), (IMP)AFUnsupportedVersion, method_getTypeEncoding(version));
        AFCheck(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 17, @"Fixture explicitly simulates iOS 17");
        AFRootListController *root = [AFRootListController new]; root.navigationController = [UINavigationController new];
        NSArray *specs = [root specifiers];
        AFCheck(specs.count == 7, @"Only necessary switches and four rule/log entries");
        NSMutableSet *destinations = [NSMutableSet set];
        [specs enumerateObjectsUsingBlock:^(PSSpecifier *spec, NSUInteger index, BOOL *stop) {
            NSString *kind = [spec propertyForKey:@"kind"];
            if (!kind) return;
            AFCheck([[spec propertyForKey:@"enabled"] boolValue], @"Rule links explicitly enabled");
            [root tableView:root.table didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:index inSection:0]];
            AFRulesListController *target = (id)root.navigationController.lastPushed;
            AFCheck([target isKindOfClass:AFRulesListController.class] && [[target valueForKey:@"kind"] isEqual:kind], @"Production navigation carries correct list kind");
            [destinations addObject:kind];
        }];
        AFCheck(destinations.count == 4, @"Black/white/subscription/log destinations all present");
        // 明确模拟 iOS 17，设置拒绝开启；关闭仍可写入同一配置。
        PSSpecifier *toggle = specs.firstObject;
        [root setPreferenceValue:@NO specifier:toggle];
        AFCheck(![[root readPreferenceValue:toggle] boolValue], @"Settings toggle persists in shared configuration");
        [root setPreferenceValue:@YES specifier:toggle];
        AFCheck(![[root readPreferenceValue:toggle] boolValue], @"Unsupported system refuses enabling");
        AFCheck([AFConfigStore.sharedStore addDomain:@"https://ads.example.com/path" whitelist:NO error:nil], @"Add manual rule for production list");
        AFRulesListController *list = [[AFRulesListController alloc] initWithKind:@"blacklist"]; [list reloadRows];
        NSIndexPath *index = [NSIndexPath indexPathForRow:0 inSection:0];
        AFCheck([list tableView:list.tableView numberOfRowsInSection:0] == 1
            && [[[list tableView:list.tableView cellForRowAtIndexPath:index] textLabel].text isEqual:@"ads.example.com"], @"Production list displays normalized domain");
        [list tableView:list.tableView commitEditingStyle:UITableViewCellEditingStyleDelete forRowAtIndexPath:index];
        AFCheck([list tableView:list.tableView numberOfRowsInSection:0] == 0, @"Production deletion updates store and list");
        puts("PASS: production settings navigation, shared toggles, unsupported-system guard, normalized manual domain and deletion");
    }
    return 0;
}
