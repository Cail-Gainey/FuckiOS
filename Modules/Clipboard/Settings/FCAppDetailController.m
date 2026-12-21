// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCAppDetailController.h"
#import "FCAppInfo.h"
#import "../Shared/FCTypes.h"
#import "../Shared/FCConfigStore.h"

@interface FCAppDetailController ()
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) FCAppRule *rule;
@property (nonatomic, strong) NSArray<NSNumber *> *policyOptions;
@end

@implementation FCAppDetailController

- (instancetype)initWithBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _bundleID = [bundleID copy];
        _displayName = displayName.length > 0 ? [displayName copy] : [bundleID copy];
        _policyOptions = @[
            @(FCPolicyFollowDefault),
            @(FCPolicyAsk),
            @(FCPolicyAllowOnce),
            @(FCPolicyBlockOnce),
            @(FCPolicyAlwaysAllow),
            @(FCPolicyAlwaysBlock),
        ];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.displayName;
    [[FCConfigStore sharedStore] reload];
    self.rule = [[FCConfigStore sharedStore] ruleForBundleID:self.bundleID];

    [self setupAppHeader];
}

- (void)setupAppHeader {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 84.0)];

    UIImageView *iconView = [[UIImageView alloc] init];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.layer.cornerRadius = 12.0;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.layer.masksToBounds = YES;
    iconView.backgroundColor = [UIColor secondarySystemFillColor];
    UIImage *icon = [FCAppInfo iconForBundleID:self.bundleID];
    if (icon) {
        iconView.image = icon;
    } else if (@available(iOS 13.0, *)) {
        iconView.image = [UIImage systemImageNamed:@"app.fill"];
        iconView.tintColor = [UIColor systemBlueColor];
    }

    UILabel *nameLabel = [[UILabel alloc] init];
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    nameLabel.text = self.displayName;
    nameLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];
    nameLabel.textColor = [UIColor labelColor];

    UILabel *bidLabel = [[UILabel alloc] init];
    bidLabel.translatesAutoresizingMaskIntoConstraints = NO;
    bidLabel.text = self.bundleID;
    bidLabel.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    bidLabel.textColor = [UIColor secondaryLabelColor];
    bidLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;

    [header addSubview:iconView];
    [header addSubview:nameLabel];
    [header addSubview:bidLabel];

    [NSLayoutConstraint activateConstraints:@[
        [iconView.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20.0],
        [iconView.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [iconView.widthAnchor constraintEqualToConstant:52.0],
        [iconView.heightAnchor constraintEqualToConstant:52.0],

        [nameLabel.leadingAnchor constraintEqualToAnchor:iconView.trailingAnchor constant:14.0],
        [nameLabel.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20.0],
        [nameLabel.bottomAnchor constraintEqualToAnchor:iconView.centerYAnchor constant:-1.0],

        [bidLabel.leadingAnchor constraintEqualToAnchor:nameLabel.leadingAnchor],
        [bidLabel.trailingAnchor constraintEqualToAnchor:nameLabel.trailingAnchor],
        [bidLabel.topAnchor constraintEqualToAnchor:iconView.centerYAnchor constant:3.0],
    ]];

    self.tableView.tableHeaderView = header;
}

- (NSString *)subtitleForPolicy:(FCPolicy)policy operation:(FCOperationType)op {
    FCConfigStore *store = [FCConfigStore sharedStore];
    switch (policy) {
        case FCPolicyFollowDefault: {
            FCPolicy globalDef = (op == FCOperationWrite) ? store.defaultWritePolicy : store.defaultReadPolicy;
            return [NSString stringWithFormat:@"使用全局默认策略（当前：%@）", FCPolicyDisplayName(globalDef)];
        }
        case FCPolicyAsk:
            return @"每次访问剪贴板时弹出 4 按钮确认框";
        case FCPolicyAllowOnce:
            return @"下次访问自动放行一次，之后自动恢复为「询问」";
        case FCPolicyBlockOnce:
            return @"下次访问自动拦截一次，之后自动恢复为「询问」";
        case FCPolicyAlwaysAllow:
            return @"始终静默放行，不弹窗";
        case FCPolicyAlwaysBlock:
            return @"始终静默拦截，不弹窗";
    }
    return @"";
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0 || section == 1) {
        return (NSInteger)self.policyOptions.count;
    }
    return 1;
}

- (nullable NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"读取剪贴板权限 (Read)";
    if (section == 1) return @"写入剪贴板权限 (Write)";
    return nil;
}

- (nullable NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        return @"所有规则实时同步到 pasted 与 SpringBoard，无需注销即可生效。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 2) {
        static NSString *resetID = @"FCResetCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:resetID];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:resetID];
        }
        cell.textLabel.text = @"重置为跟随全局默认";
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = self.rule.isDefault ? [UIColor tertiaryLabelColor] : [UIColor systemRedColor];
        cell.accessoryType = UITableViewCellAccessoryNone;
        return cell;
    }

    static NSString *optID = @"FCPolicyOptionCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:optID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:optID];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.detailTextLabel.numberOfLines = 0;
    }

    FCOperationType op = (indexPath.section == 1) ? FCOperationWrite : FCOperationRead;
    FCPolicy optionPolicy = (FCPolicy)self.policyOptions[(NSUInteger)indexPath.row].integerValue;
    FCPolicy currentPolicy = (op == FCOperationWrite) ? self.rule.writePolicy : self.rule.readPolicy;

    cell.textLabel.text = FCPolicyDisplayName(optionPolicy);
    cell.detailTextLabel.text = [self subtitleForPolicy:optionPolicy operation:op];
    cell.accessoryType = (optionPolicy == currentPolicy) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;

    switch (optionPolicy) {
        case FCPolicyAlwaysAllow:
            cell.textLabel.textColor = [UIColor systemGreenColor];
            break;
        case FCPolicyAlwaysBlock:
            cell.textLabel.textColor = [UIColor systemRedColor];
            break;
        case FCPolicyAllowOnce:
            cell.textLabel.textColor = [UIColor systemBlueColor];
            break;
        case FCPolicyBlockOnce:
            cell.textLabel.textColor = [UIColor systemOrangeColor];
            break;
        default:
            cell.textLabel.textColor = [UIColor labelColor];
            break;
    }

    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == 2) {
        self.rule = [FCAppRule defaultFollowingRule];
        [[FCConfigStore sharedStore] removeRuleForBundleID:self.bundleID];
        [tableView reloadData];
        return;
    }

    FCPolicy chosen = (FCPolicy)self.policyOptions[(NSUInteger)indexPath.row].integerValue;
    if (indexPath.section == 0) {
        self.rule.readPolicy = chosen;
    } else {
        self.rule.writePolicy = chosen;
    }
    [[FCConfigStore sharedStore] setRule:self.rule forBundleID:self.bundleID];
    [tableView reloadData];
}

@end
