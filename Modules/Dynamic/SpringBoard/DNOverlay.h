// 覆盖窗口只拦截卡片手势或验证码复制，其他触摸透传。
#pragma once
#import <UIKit/UIKit.h>
#import "../Shared/DNState.h"
/** 自定义岛与弹幕窗口，不修改系统音乐或计时器活动。 */
@interface DNOverlay : NSObject
@property (nonatomic, copy) void (^activate)(NSString *bundle, BOOL expand);
@property (nonatomic, copy) void (^dismiss)(NSString *bundle, NSString *identifier);
@property (nonatomic, copy) void (^swap)(void);
@property (nonatomic, copy) void (^copyCode)(NSString *bundle, NSString *identifier);
@property (nonatomic, readonly) BOOL landscape;
@property (nonatomic, copy, readonly) NSArray<DNNotice *> *danmakuNotices;
/** 准备所属场景窗口并读取当前方向，失败时返回原生通知。 */
- (BOOL)prepare;
/** 显示主副岛；创建失败返回 NO，让调用方恢复原横幅。 */
- (BOOL)showState:(DNState *)state config:(NSDictionary *)config expanded:(BOOL)expanded;
/** 为横屏通知预留一条弹幕，超过三行排队；容量不足返回 NO。 */
- (BOOL)enqueueDanmaku:(DNNotice *)notice;
/** 根据系统撤回标识移除弹幕。 */
- (void)withdrawIdentifier:(NSString *)identifier;
/** 按设备方向重排窗口；返回方向是否变化。 */
- (BOOL)updateOrientation;
/** 隐藏并释放全部 UI 和弹幕队列。 */
- (void)hide;
@end
