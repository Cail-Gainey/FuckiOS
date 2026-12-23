// 私有 API 必须先核对参数编码，未知签名交回系统。
#pragma once
#import "../Shared/DNState.h"
#import <objc/runtime.h>
/** 验证指定方法的精确参数和返回类型首编码。 */
FOUNDATION_EXPORT BOOL DNMethodMatches(Class cls, SEL selector, const char *result, const char *arguments);
/** 安全调用无参对象 getter，异常或改签名返回 nil。 */
FOUNDATION_EXPORT id DNObject(id object, NSString *selector);
/** 锁屏状态不明确时按锁屏处理，避免泄露验证码。 */
FOUNDATION_EXPORT BOOL DNIsLocked(void);
/** 核对核心通知数据与横幅、锁屏 API。 */
FOUNDATION_EXPORT BOOL DNHasCapabilities(void);
/** 从系统请求提取用于显示的有界内容。 */
FOUNDATION_EXPORT DNNotice *DNParseRequest(id request, NSDictionary *config);
