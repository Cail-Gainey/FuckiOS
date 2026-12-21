// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <UIKit/UIKit.h>
#import "../Shared/FCTypes.h"
#import "../Shared/FCIPCProtocol.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^FCPromptCompletion)(FCPromptDecision decision);

@interface FCPromptViewController : UIViewController

- (instancetype)initWithRequest:(FCPromptRequest *)request
                        appName:(NSString *)appName
                        appIcon:(nullable UIImage *)appIcon
                     completion:(FCPromptCompletion)completion;

- (void)presentAnimated;

/** 真实请求到达时结束当前测试弹窗，释放倒计时和窗口完成回调。 */
- (void)cancelTestPrompt;

@end

NS_ASSUME_NONNULL_END
