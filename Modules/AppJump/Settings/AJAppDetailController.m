// 应用跳转模块设置页：单个应用规则详情控制器实现。
#import "AJAppDetailController.h"
#import "AJAppListController.h"
#import "../Shared/AJConfigStore.h"

@interface AJAppDetailController ()
@property (nonatomic, strong) AJAppInfo *appInfo;
@property (nonatomic, strong) NSArray<NSString *> *relatedPairKeys;
@property (nonatomic, strong, nullable) AJAppInfo *pendingTargetApp;
@end

@implementation AJAppDetailController

- (instancetype)initWithAppInfo:(AJAppInfo *)appInfo {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _appInfo         = appInfo;
        _relatedPairKeys = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.appInfo.displayName;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(addPairFromThisApp)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadDataFromStore];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.pendingTargetApp) {
        AJAppInfo *target = self.pendingTargetApp;
        self.pendingTargetApp = nil;
        if ([target.bundleID isEqualToString:self.appInfo.bundleID]) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无效配对"
                                                                           message:@"来源应用与目标应用相同，同应用自跳默认放行。"
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
        [self presentPolicySheetWithTitle:[NSString stringWithFormat:@"%@ → %@", self.appInfo.displayName, target.displayName]
                             allowDefault:NO
                               sourceCell:nil
                                selection:^(AJPolicy policy) {
            [[AJConfigStore sharedStore] setPairPolicy:policy forSource:self.appInfo.bundleID target:target.bundleID];
            [self reloadDataFromStore];
        }];
    }
}

- (void)reloadDataFromStore {
    AJConfigStore *store = [AJConfigStore sharedStore];
    [store reload];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *key in store.pairRules.allKeys) {
        NSString *src = nil, *dst = nil;
        if (AJSplitPairRuleKey(key, &src, &dst) &&
            ([src isEqualToString:self.appInfo.bundleID] || [dst isEqualToString:self.appInfo.bundleID])) {
            [keys addObject:key];
        }
    }
    [keys sortUsingSelector:@selector(localizedStandardCompare:)];
    self.relatedPairKeys = [keys copy];
    [self.tableView reloadData];
}

- (void)addPairFromThisApp {
    __weak typeof(self) weakSelf = self;
    AJAppListController *picker = [[AJAppListController alloc] initWithTitle:@"选择目标应用"
                                                            selectionHandler:^(AJAppInfo *target) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        // 暂存选择结果，待 pop 动画完成后于 viewDidAppear 中呈现弹窗。
        self.pendingTargetApp = target;
        [self.navigationController popToViewController:self animated:YES];
    }];
    [self.navigationController pushViewController:picker animated:YES];
}

- (void)presentPolicySheetWithTitle:(NSString *)title
                       allowDefault:(BOOL)allowDefault
                         sourceCell:(nullable UIView *)sourceCell
                          selection:(void (^)(AJPolicy))handler {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    if (allowDefault) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"跟随默认" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            handler(AJPolicyFollowDefault);
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"询问" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        handler(AJPolicyAsk);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"始终允许" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        handler(AJPolicyAlwaysAllow);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"始终拦截" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        handler(AJPolicyAlwaysBlock);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) {
        if (sourceCell) {
            popover.sourceView = sourceCell;
            popover.sourceRect = sourceCell.bounds;
        } else if (self.navigationItem.rightBarButtonItem) {
            popover.barButtonItem = self.navigationItem.rightBarButtonItem;
        } else {
            popover.sourceView = self.view;
            popover.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1.0, 1.0);
        }
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"按应用默认策略" : @"关联配对规则";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : MAX(1, (NSInteger)self.relatedPairKeys.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AJPolicyCell"]
            ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"AJPolicyCell"];
        AJConfigStore *store = [AJConfigStore sharedStore];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"作为来源发起跳转";
            cell.detailTextLabel.text = AJPolicyDisplayName([store sourcePolicyForBundleID:self.appInfo.bundleID]);
        } else {
            cell.textLabel.text = @"作为目标被拉起";
            cell.detailTextLabel.text = AJPolicyDisplayName([store targetPolicyForBundleID:self.appInfo.bundleID]);
        }
        return cell;
    }

    if (self.relatedPairKeys.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        empty.textLabel.text = @"暂无关联配对规则";
        empty.textLabel.textColor = [UIColor secondaryLabelColor];
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AJPairCell"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"AJPairCell"];
    NSString *key = self.relatedPairKeys[indexPath.row];
    NSString *src = nil, *dst = nil;
    AJSplitPairRuleKey(key, &src, &dst);
    AJPolicy policy = [[AJConfigStore sharedStore] pairPolicyForSource:src target:dst];
    cell.textLabel.text = [NSString stringWithFormat:@"%@ → %@", [AJAppInfo displayNameForBundleID:src], [AJAppInfo displayNameForBundleID:dst]];
    cell.detailTextLabel.text = AJPolicyDisplayName(policy);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    if (indexPath.section == 0) {
        BOOL isSource = (indexPath.row == 0);
        [self presentPolicySheetWithTitle:(isSource ? @"作为来源发起跳转" : @"作为目标被拉起")
                             allowDefault:YES
                               sourceCell:cell
                                selection:^(AJPolicy policy) {
            if (isSource) {
                [[AJConfigStore sharedStore] setSourcePolicy:policy forBundleID:self.appInfo.bundleID];
            } else {
                [[AJConfigStore sharedStore] setTargetPolicy:policy forBundleID:self.appInfo.bundleID];
            }
            [self reloadDataFromStore];
        }];
        return;
    }
    if (self.relatedPairKeys.count == 0) return;
    NSString *key = self.relatedPairKeys[indexPath.row];
    NSString *src = nil, *dst = nil;
    if (!AJSplitPairRuleKey(key, &src, &dst)) return;
    [self presentPolicySheetWithTitle:[NSString stringWithFormat:@"%@ → %@", [AJAppInfo displayNameForBundleID:src], [AJAppInfo displayNameForBundleID:dst]]
                         allowDefault:YES
                           sourceCell:cell
                            selection:^(AJPolicy policy) {
        [[AJConfigStore sharedStore] setPairPolicy:policy forSource:src target:dst];
        [self reloadDataFromStore];
    }];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 1 && self.relatedPairKeys.count > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete || indexPath.section != 1) return;
    NSString *src = nil, *dst = nil;
    if (AJSplitPairRuleKey(self.relatedPairKeys[indexPath.row], &src, &dst)) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyFollowDefault forSource:src target:dst];
        [self reloadDataFromStore];
    }
}

@end
