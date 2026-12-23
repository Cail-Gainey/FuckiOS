// 每个类别一个放行开关；白名单规则始终先于类别黑名单判定。
#import "NFAppDetailController.h"
#import "../Shared/NFConfigStore.h"
#import "../Shared/NFPreferencesIO.h"

@interface NFAppDetailController ()
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSArray<NSString *> *categories;
@property (nonatomic, copy) NSDictionary *samples;
@property (nonatomic, assign) int dataToken;
@end
@implementation NFAppDetailController
- (instancetype)initWithBundleID:(NSString *)bundle name:(NSString *)name {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _bundleID = [bundle copy]; self.title = name; _categories = @[]; _samples = @{}; _dataToken = NOTIFY_TOKEN_INVALID;
    }
    return self;
}
- (void)dealloc { if (_dataToken != NOTIFY_TOKEN_INVALID) notify_cancel(_dataToken); }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(requestCategories)];
    __weak typeof(self) weakSelf = self;
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_dispatch(NFDataChanged, &token, dispatch_get_main_queue(), ^(int received) { [weakSelf reloadCategories]; }) == NOTIFY_STATUS_OK) self.dataToken = token;
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reloadCategories]; [self requestCategories]; }
- (void)reloadCategories {
    NFConfigStore *store = NFConfigStore.sharedStore;
    [store reload];
    self.samples = [store readCategories][self.bundleID] ?: @{};
    NSMutableSet *categories = [NSMutableSet setWithArray:self.samples.allKeys];
    [categories addObjectsFromArray:store.config[@"blockCategories"][self.bundleID] ?: @[]];
    [categories addObjectsFromArray:[store.config[@"categoryNotes"][self.bundleID] allKeys] ?: @[]];
    [categories addObject:@""];
    self.categories = [categories.allObjects sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    [self.tableView reloadData];
}
- (void)requestCategories {
    if (NFWritePreference(NFCategoryRequestKey, self.bundleID)) notify_post(NFCategoryRequest);
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section == 0 ? self.bundleID : @"通知类别"; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 1 : self.categories.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    UISwitch *toggle = [UISwitch new];
    if (indexPath.section == 0) {
        cell.textLabel.text = @"启用过滤";
        toggle.on = [NFConfigStore.sharedStore.config[@"enabledApps"] containsObject:self.bundleID];
        [toggle addTarget:self action:@selector(appSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else {
        NSString *category = self.categories[indexPath.row];
        NSString *note = NFConfigStore.sharedStore.config[@"categoryNotes"][self.bundleID][category];
        cell.textLabel.text = category.length ? (note.length ? [NSString stringWithFormat:@"%@ · %@", category, note] : category) : @"未分类";
        cell.detailTextLabel.text = self.samples[category];
        cell.detailTextLabel.numberOfLines = 2;
        if (category.length) {
            toggle.tag = indexPath.row;
            toggle.on = ![NFConfigStore.sharedStore.config[@"blockCategories"][self.bundleID] containsObject:category];
            [toggle addTarget:self action:@selector(categorySwitchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
        } else { cell.detailTextLabel.text = @"按关键词过滤"; cell.selectionStyle = UITableViewCellSelectionStyleNone; }
    }
    return cell;
}
- (void)appSwitchChanged:(UISwitch *)toggle {
    [NFConfigStore.sharedStore setFiltering:toggle.on forBundleID:self.bundleID]; [self reloadCategories];
}
- (void)categorySwitchChanged:(UISwitch *)toggle {
    if (toggle.tag < 0 || (NSUInteger)toggle.tag >= self.categories.count) return;
    [NFConfigStore.sharedStore setCategory:self.categories[toggle.tag] allowed:toggle.on forBundleID:self.bundleID]; [self reloadCategories];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;
    NSString *category = self.categories[indexPath.row];
    if (!category.length) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"类别备注" message:category preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = NFConfigStore.sharedStore.config[@"categoryNotes"][self.bundleID][category]; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [NFConfigStore.sharedStore setNote:alert.textFields.firstObject.text ?: @"" forCategory:category bundleID:self.bundleID];
        [self reloadCategories];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
