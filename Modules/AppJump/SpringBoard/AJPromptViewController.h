// 应用跳转模块：SpringBoard 询问弹窗视图控制器接口。
#ifndef AJ_PROMPT_VIEW_CONTROLLER_H
#define AJ_PROMPT_VIEW_CONTROLLER_H

#import <UIKit/UIKit.h>
#import "../Shared/AJTypes.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^AJPromptCompletion)(AJPromptDecision decision);

/** 展示来源 App → 目标 App、跳转链接及四项决策按钮的毛玻璃确认卡片。 */
@interface AJPromptViewController : UIViewController

- (instancetype)initWithRequest:(AJJumpRequest *)request
                  sourceAppName:(NSString *)sourceAppName
                  sourceAppIcon:(nullable UIImage *)sourceAppIcon
                  targetAppName:(NSString *)targetAppName
                  targetAppIcon:(nullable UIImage *)targetAppIcon
                     completion:(AJPromptCompletion)completion;

/** 执行入场缩放与渐变动画。 */
- (void)presentAnimated;
/** 若当前为测试弹窗则立即关闭，让位于真实跳转请求。 */
- (void)cancelTestPrompt;

@end

NS_ASSUME_NONNULL_END

#endif /* AJ_PROMPT_VIEW_CONTROLLER_H */
