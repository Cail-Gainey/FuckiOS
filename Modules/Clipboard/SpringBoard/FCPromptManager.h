// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Coordinates incoming clipboard prompt IPC requests inside SpringBoard,
/// presents the native 4-button alert window cleanly on the active UIWindowScene,
/// handles lockscreen auto-block, logs results, and replies back to `pasted`.
@interface FCPromptManager : NSObject

+ (instancetype)sharedManager;
- (void)startListening;

@end

NS_ASSUME_NONNULL_END
