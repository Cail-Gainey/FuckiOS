// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>

/** 捕获兼容诊断以验证限频，无需读取系统日志。 */
void FCTestLog(NSString *format, ...);
/** @returns 捕获的诊断内容。 */
NSArray<NSString *> *FCTestLogMessages(void);

#define NSLog FCTestLog
