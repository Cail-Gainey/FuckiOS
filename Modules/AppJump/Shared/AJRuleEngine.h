// 应用跳转规则判定引擎：封装系统入口放行、三层规则优先级与临时决策窗口。
#ifndef AJ_RULE_ENGINE_H
#define AJ_RULE_ENGINE_H

#import <Foundation/Foundation.h>
#import "AJTypes.h"
#import "AJConfigStore.h"

NS_ASSUME_NONNULL_BEGIN

/** 规则引擎给出的同步初步判定。 */
typedef NS_ENUM(NSInteger, AJDecisionResult) {
    AJDecisionAllow = 0,
    AJDecisionBlock = 1,
    AJDecisionAsk   = 2,
};

/** 判定跳转是否放行、直接拦截或弹窗询问，并维护短期临时决策缓存。 */
@interface AJRuleEngine : NSObject

/** 判断来源进程或启动来源是否属于桌面/通知/Spotlight/小组件/快捷指令等系统入口。 */
+ (BOOL)isSystemEntrySourceBundleID:(nullable NSString *)sourceBundleID
                       launchOrigin:(nullable NSString *)launchOrigin;

/** 按过滤开关统一判定 Apple 系统来源与目标，供权限判定和跳转日志共用。
 * @param request 本次跳转请求。
 * @param config 当前模块配置。
 * @returns 是否直接放行且省略日志。
 */
+ (BOOL)shouldFilterSystemProcessForRequest:(AJJumpRequest *)request config:(AJConfigStore *)config;

/** 判断当前配置是否开启了对该跳转类型的拦截（用于决定是否记日志与进入判定）。 */
+ (BOOL)shouldInterceptJumpKind:(AJJumpKind)kind config:(AJConfigStore *)config;

/** 计算在未考虑临时窗口前，对本次跳转生效的最终策略（配对 > 来源 > 目标 > 全局）。 */
- (AJPolicy)effectivePolicyForSource:(NSString *)sourceBundleID
                              target:(NSString *)targetBundleID
                              config:(AJConfigStore *)config;

/** 综合开关、系统入口、跳转类型开关、规则优先级与临时决策窗口得出判定。 */
- (AJDecisionResult)evaluateRequest:(AJJumpRequest *)request
                             config:(AJConfigStore *)config
                                now:(NSTimeInterval)now;

/** 记录一次“允许一次 / 拦截”的临时决策，避免同一跳转链短时间重复弹窗。 */
- (void)recordTemporaryDecision:(AJPromptDecision)decision
                      forSource:(NSString *)sourceBundleID
                         target:(NSString *)targetBundleID
                            now:(NSTimeInterval)now
                    graceWindow:(NSInteger)graceSeconds;

/** 清空内存中的临时决策缓存。 */
- (void)clearTemporaryDecisions;

@end

NS_ASSUME_NONNULL_END

#endif /* AJ_RULE_ENGINE_H */
