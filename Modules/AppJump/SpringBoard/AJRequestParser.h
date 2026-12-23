// 应用跳转模块：从 FrontBoard 激活参数提取来源/目标应用、URL 与跳转类型。
#ifndef AJ_REQUEST_PARSER_H
#define AJ_REQUEST_PARSER_H

#import <Foundation/Foundation.h>
#import "../Shared/AJTypes.h"

NS_ASSUME_NONNULL_BEGIN

/** 纯 Foundation 载荷解析器，对所有私有对象执行动态方法与类型检查。 */
@interface AJRequestParser : NSObject

/** 将 FBSystemService 激活请求解析为统一的 AJJumpRequest 模型。 */
+ (AJJumpRequest *)parseTargetBundleID:(nullable NSString *)targetBundleID
                               options:(nullable id)options
                                source:(nullable id)source
                        originalSource:(nullable id)originalSource;

/** 根据目标 BundleID、链接和是否来自 Universal Link 载荷归类跳转类型。 */
+ (AJJumpKind)classifyJumpKindForTargetBundleID:(nullable NSString *)targetBundleID
                                      urlString:(nullable NSString *)urlString
                              fromUniversalLink:(BOOL)fromUniversalLink;

@end

NS_ASSUME_NONNULL_END

#endif /* AJ_REQUEST_PARSER_H */
