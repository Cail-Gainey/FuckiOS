// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import "../Shared/FCIPCProtocol.h"

/** 窗口替身只保留当前控制器，用于验证测试弹窗取消动作。 */
@interface FCPromptWindow : NSObject
@property (nonatomic, strong) id rootViewController;
@end

/** 记录取消调用，绘制与动画仍由 iOS SDK 编译及真机验证。 */
@interface FCPromptViewController : NSObject
@property (nonatomic, assign) NSUInteger cancelCount;
- (void)cancelTestPrompt;
@end

/** 接收与 ACK 方法由生产源码生成，状态和展示依赖由替身提供。 */
@interface FCPromptManager : NSObject
@property (nonatomic, strong) NSMutableArray<FCPromptRequest *> *pendingQueue;
@property (nonatomic, copy) NSString *lastHandledRequestID;
@property (nonatomic, strong) FCPromptWindow *activeWindow;
@property (nonatomic, strong) FCPromptRequest *activeRequest;
@property (nonatomic, assign) BOOL isPresenting;
@property (nonatomic, assign) int ackPostToken;
@property (nonatomic, assign) BOOL locked;
@property (nonatomic, assign) NSUInteger presentationCount;
@property (nonatomic, assign) NSUInteger responseCount;
@property (nonatomic, assign) FCPromptDecision lastDecision;
- (void)sendAckForRequest:(FCPromptRequest *)request;
- (void)discardTestPrompts;
- (void)handleIncomingPromptRequest:(FCPromptRequest *)request expectedTestPrompt:(BOOL)isTestPrompt;
@end

/** 展示依赖单独由完整的测试类别实现，避免屏蔽实现完整性检查。 */
@interface FCPromptManager (FCTestPresentation)
- (BOOL)isDeviceLocked;
- (NSString *)resolvedAppNameForRequest:(FCPromptRequest *)request;
- (void)sendResponse:(FCPromptDecision)decision forRequest:(FCPromptRequest *)request appName:(NSString *)appName;
- (void)presentNextIfNeeded;
@end
