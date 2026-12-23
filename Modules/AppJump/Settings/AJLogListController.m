// 应用跳转模块设置页：跳转记录列表控制器实现。
#import "AJLogListController.h"
#import "../Shared/AJConfigStore.h"

@interface AJLogListController ()
@property (nonatomic, strong) NSArray<AJLogEntry *> *logs;
@property (nonatomic, strong) NSDateFormatter *timeFormatter;
@end

@implementation AJLogListController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _logs = @[];
        _timeFormatter = [[NSDateFormatter alloc] init];
        _timeFormatter.dateFormat = @"MM-dd HH:mm:ss";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"跳转记录";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(confirmClearLogs)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadLogs];
}

- (void)reloadLogs {
    self.logs = [[AJConfigStore sharedStore] readLogs];
    [self.tableView reloadData];
}

- (void)confirmClearLogs {
    if (self.logs.count == 0) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空跳转记录"
                                                                   message:@"确定删除全部跳转历史记录？"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[AJConfigStore sharedStore] clearLogs];
        [self reloadLogs];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(1, (NSInteger)self.logs.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.logs.count == 0) {
        UITableViewCell *empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        empty.textLabel.text = @"暂无跳转记录";
        empty.textLabel.textColor = [UIColor secondaryLabelColor];
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AJLogCell"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"AJLogCell"];
    AJLogEntry *entry = self.logs[indexPath.row];
    NSString *src = entry.sourceAppName.length > 0 ? entry.sourceAppName : entry.sourceBundleID;
    NSString *dst = entry.targetAppName.length > 0 ? entry.targetAppName : entry.targetBundleID;
    cell.textLabel.text = [NSString stringWithFormat:@"%@ → %@", src, dst];

    NSString *time = [self.timeFormatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:entry.timestamp]];
    NSString *summary = [NSString stringWithFormat:@"%@ · %@ · %@",
                         AJLogOutcomeDisplayName(entry.outcome), AJJumpKindDisplayName(entry.jumpKind), time];
    if (entry.urlString.length > 0) {
        summary = [NSString stringWithFormat:@"%@\n%@", summary, AJTruncatedURLPreview(entry.urlString, 80)];
    }
    cell.detailTextLabel.text = summary;
    cell.detailTextLabel.numberOfLines = 2;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.logs.count == 0) return;
    AJLogEntry *entry = self.logs[indexPath.row];
    if (entry.sourceBundleID.length == 0 || entry.targetBundleID.length == 0) return;

    NSString *title = [NSString stringWithFormat:@"%@ → %@", entry.sourceAppName, entry.targetAppName];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:entry.urlString
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"始终允许此跳转" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyAlwaysAllow forSource:entry.sourceBundleID target:entry.targetBundleID];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"始终拦截此跳转" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyAlwaysBlock forSource:entry.sourceBundleID target:entry.targetBundleID];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"每次询问" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[AJConfigStore sharedStore] setPairPolicy:AJPolicyAsk forSource:entry.sourceBundleID target:entry.targetBundleID];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) {
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        popover.sourceView = cell ?: self.view;
        popover.sourceRect = cell ? cell.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1.0, 1.0);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

@end
