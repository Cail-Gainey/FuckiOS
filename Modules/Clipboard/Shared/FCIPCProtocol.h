// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import "FCTypes.h"

NS_ASSUME_NONNULL_BEGIN

/// IPC prompt request payload exchanged between `pasted` (or Settings test button) and `SpringBoard`.
@interface FCPromptRequest : NSObject
@property (nonatomic, assign) uint64_t requestSeq;
@property (nonatomic, copy) NSString *requestID;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy, nullable) NSString *fallbackAppName;
@property (nonatomic, assign) FCOperationType operation;
@property (nonatomic, copy) NSString *dataType;
@property (nonatomic, copy, nullable) NSString *preview;
@property (nonatomic, assign) NSInteger timeoutSeconds;
@property (nonatomic, assign) BOOL isTestPrompt;
@property (nonatomic, assign) NSTimeInterval timestamp;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(nullable NSDictionary *)dict;
@end

/// IPC prompt response payload returned from `SpringBoard` to `pasted`.
@interface FCPromptResponse : NSObject
@property (nonatomic, assign) uint64_t requestSeq;
@property (nonatomic, copy) NSString *requestID;
@property (nonatomic, assign) FCPromptDecision decision;

- (NSDictionary *)toDictionary;
+ (nullable instancetype)fromDictionary:(nullable NSDictionary *)dict;
@end

/// Low-level sandbox-safe IPC helpers over CFPreferences (`com.apple.Pasteboard`) + Darwin notifications.
@interface FCIPCProtocol : NSObject

+ (void)writePendingRequest:(FCPromptRequest *)request;
/** 通过通知状态发布请求元数据，供偏好写入受限时读取；不发布剪贴板预览。
 * @param request 本次真实请求。
 * @returns 元数据是否完整发布。
 */
+ (BOOL)publishRequestMetadata:(FCPromptRequest *)request;
+ (nullable FCPromptRequest *)readPendingRequest;
/** 仅返回与本次通知序号一致的真实请求，拒绝过期或测试载荷。 */
+ (nullable FCPromptRequest *)readPendingRequestForSequence:(uint64_t)sequence;

/** 测试请求使用独立槽位，避免覆盖正在等待用户决策的真实请求。 */
+ (void)writePendingTestRequest:(FCPromptRequest *)request;
+ (nullable FCPromptRequest *)readPendingTestRequest;
/** 仅返回与本次通知序号一致的测试请求。 */
+ (nullable FCPromptRequest *)readPendingTestRequestForSequence:(uint64_t)sequence;

+ (void)writePendingResponse:(FCPromptResponse *)response;
+ (nullable FCPromptResponse *)readPendingResponse;

/// Packs (requestSeq, decision) into a single uint64 for ultra-fast notify_set_state / notify_get_state.
+ (uint64_t)packResponseStateWithSeq:(uint64_t)seq decision:(FCPromptDecision)decision;
+ (void)unpackResponseState:(uint64_t)state outSeq:(uint64_t *)outSeq outDecision:(FCPromptDecision *)outDecision;

@end

NS_ASSUME_NONNULL_END
