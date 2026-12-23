// 复用合集 Preferences 头声明，避免依赖其他功能模块。
#import "NFAppListController.h"
#import "NFAppDetailController.h"
#import "../../../Prefs/FIPreferencesHeaders.h"
#import "../Shared/NFConfigStore.h"

@interface NFAppListController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredApps;
@property (nonatomic, strong) UISearchController *searchController;
@end
@implementation NFAppListController
- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) { _apps = @[]; _filteredApps = @[]; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"按应用配置";
    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"应用名称或 Bundle ID";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addApplication)];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary *names = [NSMutableDictionary dictionary];
        @try {
            Class cls = NSClassFromString(@"LSApplicationWorkspace");
            FCPrefsLSApplicationWorkspace *workspace = [cls respondsToSelector:@selector(defaultWorkspace)] ? [cls defaultWorkspace] : nil;
            NSArray *proxies = [workspace respondsToSelector:@selector(allInstalledApplications)] ? [workspace allInstalledApplications] : nil;
            if ([proxies isKindOfClass:NSArray.class]) {
                for (FCPrefsLSApplicationProxy *proxy in proxies) {
                    NSString *bundle = [proxy respondsToSelector:@selector(bundleIdentifier)] ? proxy.bundleIdentifier : nil;
                    if (![bundle isKindOfClass:NSString.class] || !bundle.length) continue;
                    NSString *name = [proxy respondsToSelector:@selector(localizedName)] ? [proxy localizedName] : nil;
                    names[bundle] = [name isKindOfClass:NSString.class] && name.length ? name : bundle;
                }
            }
        } @catch (__unused NSException *exception) {}
        NFConfigStore *store = NFConfigStore.sharedStore;
        [store reload];
        NSMutableSet *bundles = [NSMutableSet setWithArray:[store readCategories].allKeys];
        [bundles addObjectsFromArray:store.config[@"enabledApps"] ?: @[]];
        [bundles addObjectsFromArray:[store.config[@"blockCategories"] allKeys] ?: @[]];
        for (NSString *bundle in bundles) if (!names[bundle]) names[bundle] = bundle;
        NSMutableArray *apps = [NSMutableArray array];
        for (NSString *bundle in names) [apps addObject:@{@"bundleID": bundle, @"name": names[bundle]}];
        [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"name"] localizedStandardCompare:b[@"name"]];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{ self.apps = apps; [self updateSearchResultsForSearchController:self.searchController]; });
    });
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated]; [NFConfigStore.sharedStore reload]; [self.tableView reloadData];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = searchController.searchBar.text ?: @"";
    self.filteredApps = [self.apps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *app, NSDictionary *bindings) {
        return !query.length || [app[@"name"] localizedCaseInsensitiveContainsString:query] || [app[@"bundleID"] localizedCaseInsensitiveContainsString:query];
    }]];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.filteredApps.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"NFApp"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"NFApp"];
    NSDictionary *app = self.filteredApps[indexPath.row];
    cell.textLabel.text = app[@"name"];
    BOOL enabled = [NFConfigStore.sharedStore.config[@"enabledApps"] containsObject:app[@"bundleID"]];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@", enabled ? @"已启用 · " : @"", app[@"bundleID"]];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *app = self.filteredApps[indexPath.row];
    self.searchController.active = NO;
    [self.navigationController pushViewController:[[NFAppDetailController alloc] initWithBundleID:app[@"bundleID"] name:app[@"name"]] animated:YES];
}
- (void)addApplication {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"应用 Bundle ID" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"com.example.app"; field.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"打开" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *bundle = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!bundle.length || bundle.length > 512) return;
        [self.navigationController pushViewController:[[NFAppDetailController alloc] initWithBundleID:bundle name:bundle] animated:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
