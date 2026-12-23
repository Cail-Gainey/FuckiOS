// Foundation 上的 UIKit 声明替身，仅用于执行生产设置导航与开关测试。
#pragma once
#import <Foundation/Foundation.h>
typedef NSInteger UITableViewStyle;
typedef NSInteger UITableViewCellStyle;
typedef NSInteger UITableViewCellEditingStyle;
typedef NSInteger UIBarButtonItemStyle;
typedef NSInteger UIBarButtonSystemItem;
typedef NSInteger UIAlertControllerStyle;
typedef NSInteger UIAlertActionStyle;
enum { UITableViewStyleInsetGrouped, UITableViewCellStyleSubtitle, UITableViewCellEditingStyleDelete,
    UIBarButtonItemStylePlain, UIBarButtonSystemItemAdd, UIAlertControllerStyleAlert,
    UIAlertActionStyleDefault, UIAlertActionStyleCancel, UIKeyboardTypeURL,
    UITextAutocapitalizationTypeNone, UITextAutocorrectionTypeNo };
@class UITableView, UITableViewCell, UINavigationController, UINavigationItem, UIView, UIBarButtonItem, UIAlertAction, UITextField;
@protocol UITableViewDelegate <NSObject>
@optional
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
@end
@protocol UITableViewDataSource <NSObject>
@end
/** 可构造列表路径的 Foundation 类别声明。 */
@interface NSIndexPath (AFUIKit)
@property (nonatomic, readonly) NSInteger row;
+ (instancetype)indexPathForRow:(NSInteger)row inSection:(NSInteger)section;
@end
/** 设置 UI 所需的最小视图声明。 */
@interface UIView : NSObject
@property (nonatomic, strong) id window;
@end
/** 设置 UI 所需的最小控制器声明。 */
@interface UIViewController : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) UIView *view;
@property (nonatomic, strong) UINavigationController *navigationController;
@property (nonatomic, strong) UINavigationItem *navigationItem;
- (void)viewDidLoad;
- (void)viewWillAppear:(BOOL)animated;
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion;
@end
/** 导航目标可观察的替身。 */
@interface UINavigationController : NSObject
@property (nonatomic, strong) UIViewController *lastPushed;
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated;
@end
/** 系统列表声明。 */
@interface UITableView : UIView
- (void)reloadData;
- (void)deselectRowAtIndexPath:(NSIndexPath *)indexPath animated:(BOOL)animated;
- (UITableViewCell *)dequeueReusableCellWithIdentifier:(NSString *)identifier;
@end
/** 系统列表控制器声明。 */
@interface UITableViewController : UIViewController
@property (nonatomic, strong) UITableView *tableView;
- (instancetype)initWithStyle:(UITableViewStyle)style;
@end
/** 系统标签声明。 */
@interface UILabel : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, assign) NSInteger numberOfLines;
@end
/** 系统单元格声明。 */
@interface UITableViewCell : UIView
@property (nonatomic, strong) UILabel *textLabel;
@property (nonatomic, strong) UILabel *detailTextLabel;
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier;
@end
/** 导航栏声明。 */
@interface UINavigationItem : NSObject
@property (nonatomic, strong) UIBarButtonItem *rightBarButtonItem;
@end
/** 导航按钮声明。 */
@interface UIBarButtonItem : NSObject
- (instancetype)initWithTitle:(NSString *)title style:(UIBarButtonItemStyle)style target:(id)target action:(SEL)action;
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)item target:(id)target action:(SEL)action;
@end
/** 文本输入声明。 */
@interface UITextField : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *placeholder;
@property (nonatomic, assign) NSInteger keyboardType;
@property (nonatomic, assign) NSInteger autocapitalizationType;
@property (nonatomic, assign) NSInteger autocorrectionType;
@end
/** 系统操作声明。 */
@interface UIAlertAction : NSObject
+ (instancetype)actionWithTitle:(NSString *)title style:(UIAlertActionStyle)style handler:(void (^)(UIAlertAction *))handler;
@end
/** 系统弹窗声明。 */
@interface UIAlertController : UIViewController
@property (nonatomic, strong) NSArray<UITextField *> *textFields;
+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(UIAlertControllerStyle)style;
- (void)addAction:(UIAlertAction *)action;
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *))handler;
@end
