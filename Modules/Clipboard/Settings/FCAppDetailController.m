// 应用读写策略合并为一组，通过同一个选项菜单修改各自权限。
#import "FCAppDetailController.h"
#import "../Shared/FCTypes.h"
#import "../Shared/FCConfigStore.h"

@interface FCAppDetailController ()
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) FCAppRule *rule;
@property (nonatomic, strong) NSArray<NSNumber *> *policyOptions;
@end

@implementation FCAppDetailController
/** 保存应用身份与原有六种策略，不创建另一份权限配置。 */
- (instancetype)initWithBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _bundleID = [bundleID copy];
        _displayName = displayName.length ? [displayName copy] : [bundleID copy];
        _policyOptions = @[@(FCPolicyFollowDefault), @(FCPolicyAsk), @(FCPolicyAllowOnce),
                          @(FCPolicyBlockOnce), @(FCPolicyAlwaysAllow), @(FCPolicyAlwaysBlock)];
        _rule = [[FCConfigStore sharedStore] ruleForBundleID:_bundleID];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.displayName;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[FCConfigStore sharedStore] reload];
    self.rule = [[FCConfigStore sharedStore] ruleForBundleID:self.bundleID];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 3; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return @"读写权限"; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *identifier = @"FCAppPolicy";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (indexPath.row == 2) {
        cell.textLabel.text = @"重置应用规则";
        cell.detailTextLabel.text = nil;
        cell.textLabel.textColor = self.rule.isDefault ? UIColor.tertiaryLabelColor : UIColor.systemRedColor;
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        cell.textLabel.text = indexPath.row == 0 ? @"读取" : @"写入";
        cell.detailTextLabel.text = FCPolicyDisplayName(indexPath.row == 0 ? self.rule.readPolicy : self.rule.writePolicy);
    }
    return cell;
}

/** 复用同一策略菜单；只更新本次选择的权限，保留后台修改的另一项。 */
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 2) {
        [[FCConfigStore sharedStore] removeRuleForBundleID:self.bundleID];
        self.rule = [[FCConfigStore sharedStore] ruleForBundleID:self.bundleID];
        [tableView reloadData];
        return;
    }
    FCOperationType operation = indexPath.row == 0 ? FCOperationRead : FCOperationWrite;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:FCOperationDisplayName(operation)
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *option in self.policyOptions) {
        FCPolicy policy = (FCPolicy)option.integerValue;
        [menu addAction:[UIAlertAction actionWithTitle:FCPolicyDisplayName(policy) style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                [[FCConfigStore sharedStore] setPolicy:policy forBundleID:self.bundleID operation:operation];
                self.rule = [[FCConfigStore sharedStore] ruleForBundleID:self.bundleID];
                [self.tableView reloadData];
            }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = tableView;
    menu.popoverPresentationController.sourceRect = [tableView rectForRowAtIndexPath:indexPath];
    [self presentViewController:menu animated:YES completion:nil];
}
@end
