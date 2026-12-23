// 关键词以完整数组保存；允许删除默认词，验证码保护由引擎独立保证。
#import "NFWordListController.h"
#import "../Shared/NFConfigStore.h"
@interface NFWordListController ()
@property (nonatomic, copy) NSString *configKey;
@property (nonatomic, copy) NSArray<NSString *> *words;
@end
@implementation NFWordListController
- (instancetype)initWithConfigKey:(NSString *)key {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _configKey = [key copy]; _words = @[];
        self.title = [key isEqualToString:@"allowWords"] ? @"白名单关键词" : @"营销关键词";
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addWord)];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reloadWords]; }
- (void)reloadWords {
    [NFConfigStore.sharedStore reload]; self.words = NFConfigStore.sharedStore.config[self.configKey] ?: @[]; [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.words.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"NFWord"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"NFWord"];
    cell.textLabel.text = self.words[indexPath.row]; return cell;
}
- (void)addWord {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"添加关键词" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:nil];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSMutableArray *words = [self.words mutableCopy]; [words addObject:alert.textFields.firstObject.text ?: @""];
        [NFConfigStore.sharedStore setValue:words forConfigKey:self.configKey]; [self reloadWords];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSMutableArray *words = [self.words mutableCopy]; [words removeObjectAtIndex:indexPath.row];
    [NFConfigStore.sharedStore setValue:words forConfigKey:self.configKey]; [self reloadWords];
}
@end
