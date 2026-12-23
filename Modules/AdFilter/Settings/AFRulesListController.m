// 简单系统列表管理手工域名和订阅；日志仅展示域名、应用与时间。
#import "AFRulesListController.h"
#import "../Shared/AFConfigStore.h"

@interface AFRulesListController ()
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, copy) NSArray *rows;
@property (nonatomic, strong) NSMutableSet<NSString *> *updatingURLs;
@end

@implementation AFRulesListController
- (instancetype)init { return [self initWithKind:@"blacklist"]; }
- (instancetype)initWithKind:(NSString *)kind {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _kind = [kind copy];
        _rows = @[];
        _updatingURLs = [NSMutableSet set];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @{@"blacklist": @"黑名单", @"whitelist": @"白名单", @"subscriptions": @"URL 订阅", @"logs": @"拦截记录"}[self.kind];
    if ([self.kind isEqualToString:@"logs"]) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空" style:UIBarButtonItemStylePlain target:self action:@selector(clearLogs)];
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addRule)];
    }
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reloadRows]; }
- (void)reloadRows {
    AFConfigStore *store = AFConfigStore.sharedStore;
    [store reload];
    if ([self.kind isEqualToString:@"logs"]) self.rows = [store readLogs];
    else if ([self.kind isEqualToString:@"subscriptions"]) self.rows = [[store.configuration[@"subscriptions"] allKeys] sortedArrayUsingSelector:@selector(compare:)];
    else self.rows = store.configuration[self.kind] ?: @[];
    [self.tableView reloadData];
}
- (void)showError:(NSError *)error {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"操作失败" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)updateSubscription:(NSString *)url {
    if ([self.updatingURLs containsObject:url]) return;
    [self.updatingURLs addObject:url];
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    [AFConfigStore.sharedStore updateSubscription:url completion:^(NSError *error) {
        typeof(self) strongSelf = weakSelf;
        [strongSelf.updatingURLs removeObject:url];
        [strongSelf reloadRows];
        if (error && strongSelf.view.window) [strongSelf showError:error];
    }];
}
- (void)addRule {
    BOOL subscription = [self.kind isEqualToString:@"subscriptions"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:subscription ? @"添加 URL 订阅" : @"添加域名"
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = subscription ? @"https://example.com/hosts.txt" : @"example.com";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *input = alert.textFields.firstObject.text ?: @"";
        if (subscription) [self updateSubscription:input];
        else {
            NSError *error = nil;
            if (![AFConfigStore.sharedStore addDomain:input whitelist:[self.kind isEqualToString:@"whitelist"] error:&error]) [self showError:error];
            [self reloadRows];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.rows.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AFRule"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"AFRule"];
    cell.textLabel.numberOfLines = 2;
    cell.detailTextLabel.text = nil;
    if ([self.kind isEqualToString:@"logs"]) {
        NSDictionary *log = self.rows[indexPath.row];
        cell.textLabel.text = log[@"domain"];
        NSString *time = [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:[log[@"timestamp"] doubleValue]] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@", log[@"bundleID"], time];
    } else {
        NSString *rule = self.rows[indexPath.row];
        cell.textLabel.text = rule;
        if ([self.kind isEqualToString:@"subscriptions"]) {
            NSUInteger count = [AFConfigStore.sharedStore.configuration[@"subscriptions"][rule] count];
            cell.detailTextLabel.text = [self.updatingURLs containsObject:rule] ? @"更新中" : [NSString stringWithFormat:@"%lu 个域名", (unsigned long)count];
        }
    }
    return cell;
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return ![self.kind isEqualToString:@"logs"]; }
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSString *value = self.rows[indexPath.row];
    BOOL ok = [self.kind isEqualToString:@"subscriptions"] ? [AFConfigStore.sharedStore removeSubscription:value]
        : [AFConfigStore.sharedStore removeDomain:value whitelist:[self.kind isEqualToString:@"whitelist"]];
    if (!ok) [self showError:[NSError errorWithDomain:@"com.gainey.fuckios.adfilter" code:1 userInfo:@{NSLocalizedDescriptionKey: @"删除失败"}]];
    [self reloadRows];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self.kind isEqualToString:@"subscriptions"]) {
        [self updateSubscription:self.rows[indexPath.row]];
    } else if ([self.kind isEqualToString:@"logs"]) {
        NSDictionary *log = self.rows[indexPath.row];
        if (![log[@"kind"] isEqualToString:@"request"]) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:log[@"domain"] message:nil preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"加入白名单" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSError *error = nil;
            if (![AFConfigStore.sharedStore addDomain:log[@"domain"] whitelist:YES error:&error]) [self showError:error];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}
- (void)clearLogs {
    if (![AFConfigStore.sharedStore clearLogs]) [self showError:[NSError errorWithDomain:@"com.gainey.fuckios.adfilter" code:1 userInfo:@{NSLocalizedDescriptionKey: @"清空失败"}]];
    [self reloadRows];
}
@end
