// 仅替代 UIKit 元数据查询与 Darwin 通知，测试主体执行生产设置页的探测动作。
#import <Foundation/Foundation.h>
#import <notify.h>
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCIPCProtocol.h"

typedef NS_ENUM(NSInteger, UIApplicationState) {
    UIApplicationStateActive = 0,
    UIApplicationStateBackground = 2,
};

/** 提供设置页前后台状态，不创建实际界面。 */
@interface UIApplication : NSObject
@property (nonatomic, assign) UIApplicationState applicationState;
+ (instancetype)sharedApplication;
@end

/** 元数据查询模拟唤起 daemon，不读取剪贴板文本。 */
@interface UIPasteboard : NSObject
+ (instancetype)generalPasteboard;
- (BOOL)hasStrings;
@end

/** 探测方法从生产控制器提取，状态属性对应真实页面生命周期。 */
@interface FCRootListController : NSObject
@property (nonatomic, assign) BOOL testContextActive;
- (void)triggerTestPopup;
@end

uint32_t FCProbeRegisterCheck(const char *name, int *token);
uint32_t FCProbeRegisterDispatch(const char *name, int *token, dispatch_queue_t queue, void (^callback)(int));
uint32_t FCProbeCancel(int token);
uint32_t FCProbeGetState(int token, uint64_t *state);
uint32_t FCProbeSetState(int token, uint64_t state);
uint32_t FCProbePost(const char *name);

#define notify_register_check FCProbeRegisterCheck
#define notify_register_dispatch FCProbeRegisterDispatch
#define notify_cancel FCProbeCancel
#define notify_get_state FCProbeGetState
#define notify_set_state FCProbeSetState
#undef notify_post
#define notify_post FCProbePost
