// SpringBoard 中的通知决策、轻量能力探测和注册类别查询。
#pragma once
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/** 检查发布入口和字段 getter 的实际签名。 */
FOUNDATION_EXPORT BOOL NFHasCoreCapabilities(void);
/** 只注册通知监听；功能关闭时仍可探测能力，不安装 Hook。 */
FOUNDATION_EXPORT void NFStartRuntime(void);
/** 返回是否丢弃本次通知；异常、关闭、无规则时全部返回 NO。 */
FOUNDATION_EXPORT BOOL NFShouldBlockBulletin(id _Nullable bulletin);
NS_ASSUME_NONNULL_END
