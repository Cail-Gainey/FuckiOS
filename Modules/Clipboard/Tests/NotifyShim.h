// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <notify.h>

/** 用固定状态验证 IPC 匹配，避免依赖系统通知服务。
 * @param token 测试通知标识。
 * @param state 接收预设的响应状态。
 * @returns NOTIFY_STATUS_OK。
 */
uint32_t FCTestNotifyGetState(int token, uint64_t *state);
/** 捕获探测响应，避免测试调用真实通知状态服务。 */
uint32_t FCTestNotifySetState(int token, uint64_t state);
#define notify_get_state FCTestNotifyGetState
#define notify_set_state FCTestNotifySetState
