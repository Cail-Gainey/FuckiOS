// 应用跳转模块设置页：应用列表与选择器控制器实现。
#import "AJAppListController.h"
#import "AJAppDetailController.h"
#import "../Shared/AJConfigStore.h"

@interface AJAppListController () <UISearchResultsUpdating>
@property (nonatomic, copy, nullable) NSString *customTitle;
@property (nonatomic, copy, nullable) AJAppSelectionHandler selectionHandler;
@property (nonatomic, strong) NSArray<AJAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<AJAppInfo *> *filteredApps;
@property (nonatomic, strong) UISearchController *searchController;
@end

@implementation AJAppListController

- (instancetype)init {
    return [self initWithTitle:@"应用默认规则" selectionHandler:nil];
}

- (instancetype)initWithTitle:(nullable NSString *)title selectionHandler:(nullable AJAppSelectionHandler)handler {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _customTitle      = [title copy];
        _selectionHandler = [handler copy];
        _allApps          = @[];
        _filteredApps     = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.customTitle ?: @"应用默认规则";

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"搜索应用名称或 Bundle ID";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<AJAppInfo *> *apps = [AJAppInfo loadInstalledApplications];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.allApps = apps;
            [self applyFilter];
        });
    });
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[AJConfigStore sharedStore] reload];
    [self.tableView reloadData];
}

- (void)applyFilter {
    NSString *query = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (query.length == 0) {
        self.filteredApps = self.allApps;
    } else {
        NSMutableArray<AJAppInfo *> *matched = [NSMutableArray array];
        for (AJAppInfo *app in self.allApps) {
            if ([app.displayName localizedCaseInsensitiveContainsString:query] ||
                [app.bundleID localizedCaseInsensitiveContainsString:query]) {
                [matched addObject:app];
            }
        }
        self.filteredApps = [matched copy];
    }
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applyFilter];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AJAppCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"AJAppCell"];
        cell.accessoryType = self.selectionHandler ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
    }

    AJAppInfo *app = self.filteredApps[indexPath.row];
    cell.textLabel.text = app.displayName;
    cell.imageView.image = [AJAppInfo iconForBundleID:app.bundleID];

    if (self.selectionHandler) {
        cell.detailTextLabel.text = app.bundleID;
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    } else {
        AJConfigStore *store = [AJConfigStore sharedStore];
        AJPolicy src = [store sourcePolicyForBundleID:app.bundleID];
        AJPolicy dst = [store targetPolicyForBundleID:app.bundleID];
        if (src != AJPolicyFollowDefault || dst != AJPolicyFollowDefault) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"发起：%@ · 目标：%@",
                                         AJPolicyDisplayName(src), AJPolicyDisplayName(dst)];
            cell.detailTextLabel.textColor = [UIColor systemBlueColor];
        } else {
            cell.detailTextLabel.text = app.bundleID;
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AJAppInfo *app = self.filteredApps[indexPath.row];
    if (self.selectionHandler) {
        if (self.searchController.active) {
            self.searchController.active = NO;
        }
        AJAppSelectionHandler handler = self.selectionHandler;
        handler(app);
        return;
    }
    AJAppDetailController *detail = [[AJAppDetailController alloc] initWithAppInfo:app];
    [self.navigationController pushViewController:detail animated:YES];
}

@end
