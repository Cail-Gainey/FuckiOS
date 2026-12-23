// 广告域名解析与匹配；纯 Foundation 逻辑供运行时和设置共用。
#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/** 不可变域名索引，按标签逐级查询，避免每次遍历十万条规则。 */
@interface AFRuleEngine : NSObject
/** 从域名或 HTTP(S) 网址提取合法小写域名，拒绝 IP、通配符与无效输入。 */
+ (nullable NSString *)normalizedDomain:(nullable id)input;
/** 提取纯域名、hosts 和简单 ||domain^；跳过例外、路径及带条件的规则。 */
+ (NSSet<NSString *> *)domainsFromText:(NSString *)text;
/** 建立独立黑白名单快照，白名单对整条域名后缀链优先。 */
- (instancetype)initWithBlacklist:(NSSet<NSString *> *)blacklist whitelist:(NSSet<NSString *> *)whitelist;
/** 判断 HTTP(S) 请求是否命中黑名单且未命中白名单。 */
- (BOOL)shouldBlockURL:(nullable NSURL *)url;
/** 判断域名及其父域，标签边界之外的相似域名不会命中。 */
- (BOOL)shouldBlockDomain:(nullable NSString *)domain;
@end

NS_ASSUME_NONNULL_END
