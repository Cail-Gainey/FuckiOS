// 通知规则的纯函数接口，不执行偏好读写或私有 API 调用。
#pragma once
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/** 返回首版默认配置，默认只记录且没有启用过滤的应用。 */
FOUNDATION_EXPORT NSDictionary *NFDefaultConfig(void);
/** 严格解析规则；任意已配置字段类型错误时返回 nil，让整条通知放行。 */
FOUNDATION_EXPORT NSDictionary * _Nullable NFNormalizedConfig(id _Nullable raw);
/** 判定敏感验证码文本，避免正文、标题进入记录或类别示例。 */
FOUNDATION_EXPORT BOOL NFContainsVerificationCode(NSDictionary *notification);
/** 按应用、白名单、类别、营销词依次判断；nil 表示放行，命中结果包含 reason 与 blocked。 */
FOUNDATION_EXPORT NSDictionary * _Nullable NFEvaluateNotification(NSDictionary * _Nullable notification, NSDictionary * _Nullable config);
/** 校验字符串列表，去除空白及重复项；类型错误返回 nil。 */
FOUNDATION_EXPORT NSArray<NSString *> * _Nullable NFStringList(id raw);
NS_ASSUME_NONNULL_END
