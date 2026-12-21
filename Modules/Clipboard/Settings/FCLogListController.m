// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCLogListController.h"
#import "FCAppDetailController.h"
#import "FCAppInfo.h"
#import "../Shared/FCTypes.h"
#import "../Shared/FCConfigStore.h"
#import <notify.h>

@interface FCLogCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconImageView;
@property (nonatomic, strong) UILabel *appLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UILabel *previewLabel;
@property (nonatomic, strong) UILabel *outcomeBadge;
@end

@implementation FCLogCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        _iconImageView = [[UIImageView alloc] init];
        _iconImageView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconImageView.contentMode = UIViewContentModeScaleAspectFit;
        _iconImageView.layer.cornerRadius = 8.0;
        _iconImageView.layer.cornerCurve = kCACornerCurveContinuous;
        _iconImageView.layer.masksToBounds = YES;
        _iconImageView.backgroundColor = [UIColor secondarySystemFillColor];

        _appLabel = [[UILabel alloc] init];
        _appLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        _appLabel.textColor = [UIColor labelColor];

        _outcomeBadge = [[UILabel alloc] init];
        _outcomeBadge.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        _outcomeBadge.layer.cornerRadius = 6.0;
        _outcomeBadge.layer.cornerCurve = kCACornerCurveContinuous;
        _outcomeBadge.layer.masksToBounds = YES;
        [_outcomeBadge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_outcomeBadge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        _timeLabel = [[UILabel alloc] init];
        _timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightRegular];
        _timeLabel.textColor = [UIColor secondaryLabelColor];

        _metaLabel = [[UILabel alloc] init];
        _metaLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
        _metaLabel.textColor = [UIColor secondaryLabelColor];

        _previewLabel = [[UILabel alloc] init];
        _previewLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
        _previewLabel.textColor = [UIColor tertiaryLabelColor];
        _previewLabel.numberOfLines = 1;
        _previewLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        UIStackView *topRow = [[UIStackView alloc] initWithArrangedSubviews:@[_appLabel, _outcomeBadge]];
        topRow.axis = UILayoutConstraintAxisHorizontal;
        topRow.alignment = UIStackViewAlignmentCenter;
        topRow.spacing = 8.0;

        UIStackView *midRow = [[UIStackView alloc] initWithArrangedSubviews:@[_metaLabel, _timeLabel]];
        midRow.axis = UILayoutConstraintAxisHorizontal;
        midRow.distribution = UIStackViewDistributionEqualSpacing;
        midRow.spacing = 8.0;

        UIStackView *vStack = [[UIStackView alloc] initWithArrangedSubviews:@[topRow, midRow, _previewLabel]];
        vStack.translatesAutoresizingMaskIntoConstraints = NO;
        vStack.axis = UILayoutConstraintAxisVertical;
        vStack.spacing = 3.0;

        [self.contentView addSubview:_iconImageView];
        [self.contentView addSubview:vStack];

        [NSLayoutConstraint activateConstraints:@[
            [_iconImageView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14.0],
            [_iconImageView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconImageView.widthAnchor constraintEqualToConstant:34.0],
            [_iconImageView.heightAnchor constraintEqualToConstant:34.0],

            [vStack.leadingAnchor constraintEqualToAnchor:_iconImageView.trailingAnchor constant:12.0],
            [vStack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-8.0],
            [vStack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10.0],
            [vStack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10.0],
        ]];
    }
    return self;
}

@end

@interface FCLogListController ()
@property (nonatomic, strong) NSArray<FCLogEntry *> *logs;
@property (nonatomic, strong) NSDateFormatter *timeFormatter;
@property (nonatomic, assign) int logsNotifyToken;
@end

@implementation FCLogListController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _logsNotifyToken = NOTIFY_TOKEN_INVALID;
    }
    return self;
}

- (void)dealloc {
    if (_logsNotifyToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_logsNotifyToken);
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"剪贴板拦截记录";
    [self.tableView registerClass:[FCLogCell class] forCellReuseIdentifier:@"FCLogCell"];

    self.timeFormatter = [[NSDateFormatter alloc] init];
    self.timeFormatter.dateFormat = @"MM-dd HH:mm:ss";

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(confirmClearLogs)];

    UIRefreshControl *rc = [[UIRefreshControl alloc] init];
    [rc addTarget:self action:@selector(reloadLogs) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = rc;

    __weak typeof(self) weakSelf = self;
    notify_register_dispatch(FCNotifyLogsChanged, &_logsNotifyToken, dispatch_get_main_queue(), ^(int token) {
        [weakSelf reloadLogs];
    });

    [self reloadLogs];
}

- (void)reloadLogs {
    self.logs = [[FCConfigStore sharedStore] recentLogs];
    [self.tableView reloadData];
    [self.refreshControl endRefreshing];
}

- (void)confirmClearLogs {
    if (self.logs.count == 0) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空拦截记录"
                                                                   message:@"确定要删除所有剪贴板访问记录吗？"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [[FCConfigStore sharedStore] clearLogs];
        [self reloadLogs];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.logs.count;
}

- (nullable NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.logs.count == 0) {
        return @"暂无拦截或放行记录";
    }
    return [NSString stringWithFormat:@"最近 %lu 条记录（点击可快速调整该应用权限）", (unsigned long)self.logs.count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    FCLogCell *cell = [tableView dequeueReusableCellWithIdentifier:@"FCLogCell" forIndexPath:indexPath];
    FCLogEntry *entry = self.logs[(NSUInteger)indexPath.row];

    cell.appLabel.text = entry.appName.length > 0 ? entry.appName : entry.bundleID;
    cell.metaLabel.text = [NSString stringWithFormat:@"%@ · %@",
                           FCOperationDisplayName(entry.operation),
                           entry.dataType.length > 0 ? entry.dataType : @"剪贴板数据"];
    cell.timeLabel.text = [self.timeFormatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:entry.timestamp]];

    if (entry.preview.length > 0) {
        cell.previewLabel.hidden = NO;
        cell.previewLabel.text = [NSString stringWithFormat:@"内容：%@", entry.preview];
    } else {
        cell.previewLabel.hidden = YES;
        cell.previewLabel.text = nil;
    }

    BOOL allowed = FCLogOutcomeIsAllowed(entry.outcome);
    UIColor *tint = allowed ? [UIColor systemGreenColor] : [UIColor systemRedColor];
    cell.outcomeBadge.text = [NSString stringWithFormat:@" %@ ", FCLogOutcomeDisplayName(entry.outcome)];
    cell.outcomeBadge.textColor = tint;
    cell.outcomeBadge.backgroundColor = [tint colorWithAlphaComponent:0.15];

    UIImage *icon = [FCAppInfo iconForBundleID:entry.bundleID];
    if (icon) {
        cell.iconImageView.image = icon;
    } else if (@available(iOS 13.0, *)) {
        cell.iconImageView.image = [UIImage systemImageNamed:@"app.fill"];
        cell.iconImageView.tintColor = [UIColor systemGrayColor];
    }

    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    FCLogEntry *entry = self.logs[(NSUInteger)indexPath.row];
    if (entry.bundleID.length == 0) return;
    FCAppDetailController *detail = [[FCAppDetailController alloc] initWithBundleID:entry.bundleID
                                                                        displayName:entry.appName];
    [self.navigationController pushViewController:detail animated:YES];
}

@end
