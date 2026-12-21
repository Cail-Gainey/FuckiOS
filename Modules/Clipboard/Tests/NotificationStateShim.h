// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import <notify.h>

/** 用独立的通知状态存储验证元数据传输，不访问系统通知服务。 */
uint32_t FCTestStateRegister(const char *name, int *token);
uint32_t FCTestStateGet(int token, uint64_t *state);
uint32_t FCTestStateSet(int token, uint64_t state);
/** @param name 通知名。 @param state 用于模拟中断、损坏或过期的状态。 */
void FCTestSetNamedNotificationState(NSString *name, uint64_t state);
/** @returns 发布的状态，供验证通道不包含剪贴板内容。 */
NSDictionary<NSString *, NSNumber *> *FCTestNotificationStates(void);
/** 模拟通知状态写入失败，检查不会重放旧请求。 */
void FCTestAllowNotificationWrites(BOOL allowed);

#define notify_register_check FCTestStateRegister
#define notify_get_state FCTestStateGet
#define notify_set_state FCTestStateSet
