// 应用跳转模块：SpringBoard 弹窗调度、合并、能力探测与日志记录管理器接口。
#ifndef AJ_PROMPT_MANAGER_H
#define AJ_PROMPT_MANAGER_H

#import <UIKit/UIKit.h>
#import "../Shared/AJTypes.h"
#import "../Shared/AJRuleEngine.h"

NS_ASSUME_NONNULL_BEGIN

typedef AJProbeStatus (^AJCapabilityProvider)(void);
typedef void (^AJJumpDecisionHandler)(BOOL allowed);

/** 在 SpringBoard 中统一管理规则判定、弹窗队列合并、锁屏处理、能力探测与测试弹窗。 */
@interface AJPromptManager : NSObject

+ (instancetype)sharedManager;

/** 注册能力探测监听（不安装任何业务 Hook，关闭状态也可向设置页回报能力）。 */
- (void)registerCapabilityProbeWithProvider:(AJCapabilityProvider)provider;

/** 启动配置变更与测试弹窗监听（可重复安全调用）。 */
- (void)startListening;

/** 同步评估一次跳转请求；放行或直接拦截时可按需记录日志。 */
- (AJDecisionResult)evaluateRequest:(AJJumpRequest *)request;

/** 记录一次同步放行或拦截事件到跳转日志。 */
- (void)recordImmediateOutcome:(AJLogOutcome)outcome forRequest:(AJJumpRequest *)request;

/** 将需要询问用户的跳转请求交给主线程弹窗队列（同“来源→目标”自动合并）。 */
- (void)requestUserDecisionForJump:(AJJumpRequest *)request completion:(AJJumpDecisionHandler)completion;

@end

NS_ASSUME_NONNULL_END

#endif /* AJ_PROMPT_MANAGER_H */
