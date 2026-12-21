// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCAppListController.h"
#import "FCAppDetailController.h"
#import "FCAppInfo.h"
#import "../Shared/FCTypes.h"
#import "../Shared/FCConfigStore.h"

typedef NS_ENUM(NSInteger, FCAppFilterTab) {
    FCAppFilterUser = 0,
    FCAppFilterConfigured = 1,
    FCAppFilterSystem = 2,
    FCAppFilterAll = 3,
};

@interface FCAppListCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconImageView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *readBadgeLabel;
@property (nonatomic, strong) UILabel *writeBadgeLabel;
@end

@implementation FCAppListCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        _iconImageView = [[UIImageView alloc] init];
        _iconImageView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconImageView.contentMode = UIViewContentModeScaleAspectFit;
        _iconImageView.layer.cornerRadius = 8.5;
        _iconImageView.layer.cornerCurve = kCACornerCurveContinuous;
        _iconImageView.layer.masksToBounds = YES;
        _iconImageView.backgroundColor = [UIColor secondarySystemFillColor];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _titleLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightMedium];
        _titleLabel.textColor = [UIColor labelColor];

        _subtitleLabel = [[UILabel alloc] init];
        _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _subtitleLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
        _subtitleLabel.textColor = [UIColor secondaryLabelColor];
        _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;

        _readBadgeLabel = [self makeBadgeLabel];
        _writeBadgeLabel = [self makeBadgeLabel];

        UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[_titleLabel, _subtitleLabel]];
        textStack.translatesAutoresizingMaskIntoConstraints = NO;
        textStack.axis = UILayoutConstraintAxisVertical;
        textStack.spacing = 2.0;

        UIStackView *badgeStack = [[UIStackView alloc] initWithArrangedSubviews:@[_readBadgeLabel, _writeBadgeLabel]];
        badgeStack.translatesAutoresizingMaskIntoConstraints = NO;
        badgeStack.axis = UILayoutConstraintAxisVertical;
        badgeStack.alignment = UIStackViewAlignmentTrailing;
        badgeStack.spacing = 4.0;
        [badgeStack setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [badgeStack setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        [self.contentView addSubview:_iconImageView];
        [self.contentView addSubview:textStack];
        [self.contentView addSubview:badgeStack];

        [NSLayoutConstraint activateConstraints:@[
            [_iconImageView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [_iconImageView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconImageView.widthAnchor constraintEqualToConstant:38.0],
            [_iconImageView.heightAnchor constraintEqualToConstant:38.0],

            [textStack.leadingAnchor constraintEqualToAnchor:_iconImageView.trailingAnchor constant:12.0],
            [textStack.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [textStack.trailingAnchor constraintLessThanOrEqualToAnchor:badgeStack.leadingAnchor constant:-10.0],

            [badgeStack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-8.0],
            [badgeStack.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:60.0],
        ]];
    }
    return self;
}

- (UILabel *)makeBadgeLabel {
    UILabel *l = [[UILabel alloc] init];
    l.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    l.textAlignment = NSTextAlignmentCenter;
    l.layer.cornerRadius = 6.0;
    l.layer.cornerCurve = kCACornerCurveContinuous;
    l.layer.masksToBounds = YES;
    return l;
}

- (void)applyPolicy:(FCPolicy)policy prefix:(NSString *)prefix toBadge:(UILabel *)label {
    NSString *text = (policy == FCPolicyFollowDefault)
        ? [NSString stringWithFormat:@" %@: 默认 ", prefix]
        : [NSString stringWithFormat:@" %@: %@ ", prefix, FCPolicyDisplayName(policy)];
    label.text = text;

    switch (policy) {
        case FCPolicyAlwaysAllow:
            label.textColor = [UIColor systemGreenColor];
            label.backgroundColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.14];
            break;
        case FCPolicyAlwaysBlock:
            label.textColor = [UIColor systemRedColor];
            label.backgroundColor = [[UIColor systemRedColor] colorWithAlphaComponent:0.14];
            break;
        case FCPolicyAllowOnce:
            label.textColor = [UIColor systemBlueColor];
            label.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.14];
            break;
        case FCPolicyBlockOnce:
            label.textColor = [UIColor systemOrangeColor];
            label.backgroundColor = [[UIColor systemOrangeColor] colorWithAlphaComponent:0.14];
            break;
        case FCPolicyAsk:
            label.textColor = [UIColor systemIndigoColor];
            label.backgroundColor = [[UIColor systemIndigoColor] colorWithAlphaComponent:0.14];
            break;
        case FCPolicyFollowDefault:
        default:
            label.textColor = [UIColor secondaryLabelColor];
            label.backgroundColor = [UIColor tertiarySystemFillColor];
            break;
    }
}

@end

@interface FCAppListController () <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray<FCAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<FCAppInfo *> *filteredApps;
@property (nonatomic, strong) NSDictionary<NSString *, FCAppRule *> *rulesSnapshot;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UISegmentedControl *filterSegment;
@end

@implementation FCAppListController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"应用单独配置";
    self.definesPresentationContext = YES;

    [self.tableView registerClass:[FCAppListCell class] forCellReuseIdentifier:@"FCAppListCell"];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"搜索应用名称或 Bundle ID";
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    [self setupFilterHeader];
    [self loadAppsAsync];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[FCConfigStore sharedStore] reload];
    self.rulesSnapshot = [[FCConfigStore sharedStore] allConfiguredRules];
    [self applyFilterAndReload];
}

- (void)setupFilterHeader {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 48.0)];
    self.filterSegment = [[UISegmentedControl alloc] initWithItems:@[@"用户应用", @"已配置", @"系统应用", @"全部"]];
    self.filterSegment.translatesAutoresizingMaskIntoConstraints = NO;
    self.filterSegment.selectedSegmentIndex = FCAppFilterUser;
    [self.filterSegment addTarget:self action:@selector(filterSegmentChanged:) forControlEvents:UIControlEventValueChanged];
    [container addSubview:self.filterSegment];

    [NSLayoutConstraint activateConstraints:@[
        [self.filterSegment.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16.0],
        [self.filterSegment.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16.0],
        [self.filterSegment.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
    ]];
    self.tableView.tableHeaderView = container;
}

- (void)loadAppsAsync {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<FCAppInfo *> *apps = [FCAppInfo loadInstalledApplications];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.allApps = apps;
            self.rulesSnapshot = [[FCConfigStore sharedStore] allConfiguredRules];
            [self applyFilterAndReload];
        });
    });
}

- (void)filterSegmentChanged:(UISegmentedControl *)sender {
    [self applyFilterAndReload];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applyFilterAndReload];
}

- (void)applyFilterAndReload {
    NSString *query = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    FCAppFilterTab tab = (FCAppFilterTab)self.filterSegment.selectedSegmentIndex;

    NSMutableArray<FCAppInfo *> *out = [NSMutableArray array];
    for (FCAppInfo *app in self.allApps) {
        BOOL hasRule = (self.rulesSnapshot[app.bundleID] != nil);
        BOOL matchTab = YES;
        switch (tab) {
            case FCAppFilterUser:       matchTab = !app.isSystemApp; break;
            case FCAppFilterConfigured: matchTab = hasRule; break;
            case FCAppFilterSystem:     matchTab = app.isSystemApp; break;
            case FCAppFilterAll:        matchTab = YES; break;
        }
        if (!matchTab) continue;

        if (query.length > 0) {
            BOOL matchName = [app.displayName.lowercaseString containsString:query];
            BOOL matchBid  = [app.bundleID.lowercaseString containsString:query];
            if (!matchName && !matchBid) continue;
        }
        [out addObject:app];
    }

    self.filteredApps = [out copy];
    [self.tableView reloadData];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredApps.count;
}

- (nullable NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"共 %lu 个应用（点击进入独立读写配置）", (unsigned long)self.filteredApps.count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    FCAppListCell *cell = [tableView dequeueReusableCellWithIdentifier:@"FCAppListCell" forIndexPath:indexPath];
    FCAppInfo *app = self.filteredApps[(NSUInteger)indexPath.row];
    FCAppRule *rule = self.rulesSnapshot[app.bundleID] ?: [FCAppRule defaultFollowingRule];

    cell.titleLabel.text = app.displayName;
    cell.subtitleLabel.text = app.bundleID;

    UIImage *icon = [FCAppInfo iconForBundleID:app.bundleID];
    if (icon) {
        cell.iconImageView.image = icon;
    } else if (@available(iOS 13.0, *)) {
        cell.iconImageView.image = [UIImage systemImageNamed:@"app.fill"];
        cell.iconImageView.tintColor = [UIColor systemGrayColor];
    }

    [cell applyPolicy:rule.readPolicy prefix:@"读" toBadge:cell.readBadgeLabel];
    [cell applyPolicy:rule.writePolicy prefix:@"写" toBadge:cell.writeBadgeLabel];
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    FCAppInfo *app = self.filteredApps[(NSUInteger)indexPath.row];
    FCAppDetailController *detail = [[FCAppDetailController alloc] initWithBundleID:app.bundleID
                                                                        displayName:app.displayName];
    [self.navigationController pushViewController:detail animated:YES];
}

- (nullable UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
  trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    FCAppInfo *app = self.filteredApps[(NSUInteger)indexPath.row];
    if (!self.rulesSnapshot[app.bundleID]) {
        return nil;
    }
    UIContextualAction *resetAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                              title:@"重置默认"
                                                                            handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
        [[FCConfigStore sharedStore] removeRuleForBundleID:app.bundleID];
        self.rulesSnapshot = [[FCConfigStore sharedStore] allConfiguredRules];
        [self applyFilterAndReload];
        completionHandler(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[resetAction]];
}

@end
