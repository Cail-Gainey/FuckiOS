// 仅接管命中黑名单的 HTTP(S) 请求，以标准取消错误结束加载。
#pragma once
#import <Foundation/Foundation.h>
#import "../Shared/AFRuleEngine.h"

/** 广告请求协议；正常请求不进入此协议，也不创建转发任务。 */
@interface AFBlockingProtocol : NSURLProtocol
@end

/** 在 App 启动时设置不可变规则与日志开关，不随设置变更安装新 Hook。 */
void AFConfigureBlockingProtocol(AFRuleEngine *engine, BOOL enableLogs);
/** 给已核对的配置类安装 protocolClasses getter Hook，保留已有协议。 */
BOOL AFInstallNetworkHooks(void);
/** 检查 Foundation 公开类和方法，设置与运行时使用相同能力判断。 */
BOOL AFNetworkAPIsAvailable(void);
