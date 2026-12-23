// 私有通知对象安全提取与签名验证，拒绝未知形状。
#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
NS_ASSUME_NONNULL_BEGIN
/** 检查发布方法是否为 void(id, unsigned long long)，避免 ABI 不匹配。 */
FOUNDATION_EXPORT BOOL NFPublishMethodIsCompatible(Method _Nullable method);
/** 检查读取通知字段所需的对象 getter。 */
FOUNDATION_EXPORT BOOL NFBulletinClassIsCompatible(Class _Nullable bulletinClass);
/** 提取字段；缺失标识、错误类型、异常或超大文本返回 nil。 */
FOUNDATION_EXPORT NSDictionary * _Nullable NFParseBulletin(id _Nullable bulletin);
NS_ASSUME_NONNULL_END
