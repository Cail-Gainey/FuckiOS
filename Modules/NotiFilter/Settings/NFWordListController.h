// 白名单与营销关键词的可编辑列表。
#pragma once
#import <UIKit/UIKit.h>
/** 同一控制器编辑两种关键词，避免重复设置逻辑。 */
@interface NFWordListController : UITableViewController
/** 指定 allowWords 或 blockWords 创建编辑页。 */
- (instancetype)initWithConfigKey:(NSString *)key;
@end
