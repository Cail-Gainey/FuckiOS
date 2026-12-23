// 只展示标题、类别、时间和命中规则，不读取或保存通知正文。
#import "NFLogListController.h"
#import "../Shared/NFConfigStore.h"
#import "../Shared/NFPreferencesIO.h"
@interface NFLogListController ()
@property (nonatomic, copy) NSArray<NSDictionary *> *logs;
@property (nonatomic, strong) NSDateFormatter *formatter;
@property (nonatomic, assign) int dataToken;
@end
@implementation NFLogListController
- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) { _logs = @[]; _dataToken = NOTIFY_TOKEN_INVALID; }
    return self;
}
- (void)dealloc { if (_dataToken != NOTIFY_TOKEN_INVALID) notify_cancel(_dataToken); }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"命中记录";
    self.formatter = [NSDateFormatter new]; self.formatter.dateStyle = NSDateFormatterShortStyle; self.formatter.timeStyle = NSDateFormatterMediumStyle;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空" style:UIBarButtonItemStylePlain target:self action:@selector(clearLogs)];
    __weak typeof(self) weakSelf = self;
    int token = NOTIFY_TOKEN_INVALID;
    if (notify_register_dispatch(NFDataChanged, &token, dispatch_get_main_queue(), ^(int received) { [weakSelf reloadLogs]; }) == NOTIFY_STATUS_OK) self.dataToken = token;
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reloadLogs]; }
- (void)reloadLogs { self.logs = [NFConfigStore.sharedStore readLogs]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MAX(1, self.logs.count); }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!self.logs.count) { cell.textLabel.text = @"暂无记录"; return cell; }
    NSDictionary *log = self.logs[indexPath.row];
    NSString *title = log[@"title"];
    cell.textLabel.text = title.length ? title : log[@"bundleID"];
    cell.textLabel.numberOfLines = 2; cell.detailTextLabel.numberOfLines = 0;
    NSString *date = [self.formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:[log[@"timestamp"] doubleValue]]];
    NSString *category = [log[@"categoryID"] length] ? log[@"categoryID"] : @"未分类";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@\n%@ · %@\n%@", [log[@"blocked"] boolValue] ? @"已拦截" : @"仅记录", date, log[@"bundleID"], category, log[@"reason"]];
    return cell;
}
- (void)clearLogs {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空命中记录" message:@"此操作无法恢复" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [NFConfigStore.sharedStore clearLogs]; [self reloadLogs];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
