// 应用跳转模块设置页：配对规则（来源 → 目标）列表控制器实现。
#import "AJRuleListController.h"
#import "AJAppListController.h"
#import "../Shared/AJConfigStore.h"

@interface AJRuleListController ()
@property (nonatomic, strong) NSArray<NSString *> *pairKeys;
@property (nonatomic, copy, nullable) NSString *pendingSourceBundleID;
@property (nonatomic, copy, nullable) NSString *pendingTargetBundleID;
@end

@implementation AJRuleListController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _pairKeys = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"配对规则";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(addPairRule)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRules];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.pendingSourceBundleID.length > 0 && self.pendingTargetBundleID.length > 0) {
        NSString *src = self.pendingSourceBundleID;
        NSString *dst = self.pendingTargetBundleID;
        self.pendingSourceBundleID = nil;
        self.pendingTargetBundleID = nil;
        [self promptPolicyForSource:src target:dst allowRemove:NO sourceCell:nil];
    }
}

- (void)reloadRules {
    [[AJConfigStore sharedStore] reload];
    NSArray<NSString *> *keys = [[AJConfigStore sharedStore].pairRules.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    self.pairKeys = keys;
    [self.tableView reloadData];
}

- (void)addPairRule {
    __weak typeof(self) weakSelf = self;
    AJAppListController *sourcePicker = [[AJAppListController alloc] initWithTitle:@"选择来源应用"
                                                                  selectionHandler:^(AJAppInfo *source) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        AJAppListController *targetPicker = [[AJAppListController alloc] initWithTitle:@"选择目标应用"
                                                                      selectionHandler:^(AJAppInfo *target) {
            __strong typeof(weakSelf) innerSelf = weakSelf;
            if (!innerSelf) return;
            // 暂存待配置配对，待导航 pop 动画完成进入 viewDidAppear 后再呈现 ActionSheet，避免视图尚未入窗被 UIKit 丢弃。
            innerSelf.pendingSourceBundleID = source.bundleID;
            innerSelf.pendingTargetBundleID = target.bundleID;
            [innerSelf.navigationController popToViewController:innerSelf animated:YES];
        }];
        [self.navigationController pushViewController:targetPicker animated:YES];
    }];
    [self.navigationController pushViewController:sourcePicker animated:YES];
}

- (void)promptPolicyForSource:(NSString *)source target:(NSString *)target allowRemove:(BOOL)allowRemove sourceCell:(nullable UIView *)sourceCell {
    if ([source isEqualToString:target]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无效配对"
                                                                       message:@"来源应用与目标应用相同，同应用自跳默认放行。"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    NSString *title = [NSString stringWithFormat:@"%@ → %@",
                       [AJAppInfo displayNameForBundleID:source],
                       [AJAppInfo displayNameForBundleID:target]];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"询问" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyAsk forSource:source target:target];
        [self reloadRules];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"始终允许" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyAlwaysAllow forSource:source target:target];
        [self reloadRules];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"始终拦截" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyAlwaysBlock forSource:source target:target];
        [self reloadRules];
    }]];
    if (allowRemove) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"删除此规则" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [[AJConfigStore sharedStore] setPairPolicy:AJPolicyFollowDefault forSource:source target:target];
            [self reloadRules];
        }]];
    }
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

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, (NSInteger)self.pairKeys.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.pairKeys.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        empty.textLabel.text = @"暂无配对规则";
        empty.textLabel.textColor = [UIColor secondaryLabelColor];
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AJPairRuleCell"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"AJPairRuleCell"];
    NSString *key = self.pairKeys[indexPath.row];
    NSString *src = nil, *dst = nil;
    AJSplitPairRuleKey(key, &src, &dst);
    AJPolicy policy = [[AJConfigStore sharedStore] pairPolicyForSource:src target:dst];
    cell.textLabel.text = [NSString stringWithFormat:@"%@ → %@",
                           [AJAppInfo displayNameForBundleID:src],
                           [AJAppInfo displayNameForBundleID:dst]];
    cell.detailTextLabel.text = AJPolicyDisplayName(policy);
    cell.detailTextLabel.textColor = (policy == AJPolicyAlwaysBlock) ? [UIColor systemRedColor]
        : (policy == AJPolicyAlwaysAllow ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor]);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.pairKeys.count == 0) return;
    NSString *src = nil, *dst = nil;
    if (AJSplitPairRuleKey(self.pairKeys[indexPath.row], &src, &dst)) {
        [self promptPolicyForSource:src target:dst allowRemove:YES sourceCell:[tableView cellForRowAtIndexPath:indexPath]];
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.pairKeys.count > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete || self.pairKeys.count == 0) return;
    NSString *src = nil, *dst = nil;
    if (AJSplitPairRuleKey(self.pairKeys[indexPath.row], &src, &dst)) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyFollowDefault forSource:src target:dst];
        [self reloadRules];
    }
}

@end
