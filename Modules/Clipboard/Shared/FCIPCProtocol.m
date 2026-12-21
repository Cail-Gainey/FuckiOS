// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCIPCProtocol.h"
#import "FCPreferencesIO.h"
#import <notify.h>
#import <string.h>

static const NSUInteger FCMaximumRequestMetadataBytes = 4096;
static NSString *const FCMetadataSequenceName = @"com.gainey.fuckios.clipboard.requestMetadata.sequence";
static NSString *const FCMetadataLengthName = @"com.gainey.fuckios.clipboard.requestMetadata.length";

/** 缓存已注册的状态令牌，避免每次弹窗重新注册所有元数据片段。 */
static int FCMetadataToken(NSString *name) {
    static NSMutableDictionary<NSString *, NSNumber *> *tokens;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ tokens = [NSMutableDictionary dictionary]; });
    @synchronized (tokens) {
        NSNumber *cached = tokens[name];
        if (cached) return cached.intValue;
        int token = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return NOTIFY_TOKEN_INVALID;
        tokens[name] = @(token);
        return token;
    }
}

/** 读写均使用同一片段命名规则；片段内容只包含应用请求元数据。 */
static NSString *FCMetadataChunkName(NSUInteger index) {
    return [NSString stringWithFormat:@"com.gainey.fuckios.clipboard.requestMetadata.chunk.%lu", (unsigned long)index];
}

/** 一次读写失败就终止本次传输，不将残留状态当作新请求。 */
static BOOL FCSetMetadataState(NSString *name, uint64_t state) {
    int token = FCMetadataToken(name);
    return token != NOTIFY_TOKEN_INVALID && notify_set_state(token, state) == NOTIFY_STATUS_OK;
}

static BOOL FCGetMetadataState(NSString *name, uint64_t *state) {
    int token = FCMetadataToken(name);
    return token != NOTIFY_TOKEN_INVALID && notify_get_state(token, state) == NOTIFY_STATUS_OK;
}

@implementation FCPromptRequest

- (NSDictionary *)toDictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:10];
    d[@"seq"]            = @(self.requestSeq);
    d[@"requestID"]      = self.requestID ?: [[NSUUID UUID] UUIDString];
    d[@"bundleID"]       = self.bundleID ?: @"";
    d[@"operation"]      = @(self.operation);
    d[@"dataType"]       = self.dataType ?: @"";
    d[@"timeoutSeconds"] = @(self.timeoutSeconds > 0 ? self.timeoutSeconds : FCDefaultPromptTimeoutSeconds);
    d[@"isTestPrompt"]   = @(self.isTestPrompt);
    d[@"timestamp"]      = @(self.timestamp);
    if (self.fallbackAppName.length > 0) {
        d[@"fallbackAppName"] = self.fallbackAppName;
    }
    if (self.preview.length > 0) {
        d[@"preview"] = self.preview;
    }
    return [d copy];
}

+ (nullable instancetype)fromDictionary:(nullable NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *reqID = dict[@"requestID"];
    NSString *bid   = dict[@"bundleID"];
    if (![reqID isKindOfClass:[NSString class]] || ![bid isKindOfClass:[NSString class]]) {
        return nil;
    }
    FCPromptRequest *req = [[FCPromptRequest alloc] init];
    req.requestSeq      = [dict[@"seq"] isKindOfClass:[NSNumber class]] ? [dict[@"seq"] unsignedLongLongValue] : 0;
    req.requestID       = reqID;
    req.bundleID        = bid;
    req.fallbackAppName = [dict[@"fallbackAppName"] isKindOfClass:[NSString class]] ? dict[@"fallbackAppName"] : nil;
    req.operation       = [dict[@"operation"] isKindOfClass:[NSNumber class]] ? (FCOperationType)[dict[@"operation"] integerValue] : FCOperationRead;
    req.dataType        = [dict[@"dataType"] isKindOfClass:[NSString class]] ? dict[@"dataType"] : @"";
    req.preview         = [dict[@"preview"] isKindOfClass:[NSString class]] ? dict[@"preview"] : nil;
    req.timeoutSeconds  = [dict[@"timeoutSeconds"] isKindOfClass:[NSNumber class]]
        ? [dict[@"timeoutSeconds"] integerValue] : FCDefaultPromptTimeoutSeconds;
    req.isTestPrompt    = [dict[@"isTestPrompt"] isKindOfClass:[NSNumber class]] ? [dict[@"isTestPrompt"] boolValue] : NO;
    req.timestamp       = [dict[@"timestamp"] isKindOfClass:[NSNumber class]] ? [dict[@"timestamp"] doubleValue] : 0;
    return req;
}

@end

@implementation FCPromptResponse

- (NSDictionary *)toDictionary {
    return @{
        @"seq": @(self.requestSeq),
        @"requestID": self.requestID ?: @"",
        @"decision": @(self.decision),
    };
}

+ (nullable instancetype)fromDictionary:(nullable NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *reqID = dict[@"requestID"];
    if (![reqID isKindOfClass:[NSString class]]) return nil;
    FCPromptResponse *resp = [[FCPromptResponse alloc] init];
    resp.requestSeq = [dict[@"seq"] isKindOfClass:[NSNumber class]] ? [dict[@"seq"] unsignedLongLongValue] : 0;
    resp.requestID  = reqID;
    resp.decision   = [dict[@"decision"] isKindOfClass:[NSNumber class]] ? (FCPromptDecision)[dict[@"decision"] integerValue] : FCPromptDecisionTimeout;
    return resp;
}

@end

@implementation FCIPCProtocol

+ (void)writePrefKey:(NSString *)key dict:(NSDictionary *)dict {
    FCWritePreferenceObject(key, dict);
}

+ (nullable NSDictionary *)readPrefKey:(NSString *)key {
    id obj = FCReadPreferenceObject(key);
    return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : nil;
}

+ (void)writePendingRequest:(FCPromptRequest *)request {
    if (!request) return;
    [self writePrefKey:FCPendingRequestPrefKey dict:[request toDictionary]];
}

+ (BOOL)publishRequestMetadata:(FCPromptRequest *)request {
    if (!request || request.isTestPrompt || request.requestSeq == 0 ||
        request.requestID.length == 0 || request.bundleID.length == 0) return NO;

    NSMutableDictionary *metadata = request.toDictionary.mutableCopy;
    // 通知状态可被其他进程读取，因此禁止在此通道发布剪贴板内容。
    [metadata removeObjectForKey:@"preview"];
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:metadata format:NSPropertyListBinaryFormat_v1_0
                                                            options:0 error:&error];
    if (!data) {
        static dispatch_once_t logOnce;
        dispatch_once(&logOnce, ^{ NSLog(@"[FuckClip] 请求元数据编码失败：%@ (%ld)", error.domain, (long)error.code); });
        return NO;
    }
    if (data.length == 0 || data.length > FCMaximumRequestMetadataBytes) return NO;

    // 写入期间标记无效，最后才发布序号；接收端还会在读完后复核序号。
    if (!FCSetMetadataState(FCMetadataSequenceName, 0) || !FCSetMetadataState(FCMetadataLengthName, data.length)) return NO;
    for (NSUInteger offset = 0; offset < data.length; offset += sizeof(uint64_t)) {
        uint64_t chunk = 0;
        memcpy(&chunk, (const uint8_t *)data.bytes + offset, MIN(sizeof(chunk), data.length - offset));
        if (!FCSetMetadataState(FCMetadataChunkName(offset / sizeof(chunk)), chunk)) return NO;
    }
    return FCSetMetadataState(FCMetadataSequenceName, request.requestSeq);
}

+ (nullable FCPromptRequest *)readPendingRequest {
    FCPromptRequest *request = [FCPromptRequest fromDictionary:[self readPrefKey:FCPendingRequestPrefKey]];
    return request.requestID.length > 0 && !request.isTestPrompt ? request : nil;
}

+ (nullable FCPromptRequest *)readPendingRequestForSequence:(uint64_t)sequence {
    if (sequence == 0) return nil;
    FCPromptRequest *preferenceRequest = [self readPendingRequest];
    if (preferenceRequest.requestSeq != sequence) preferenceRequest = nil;

    uint64_t publishedSequence = 0;
    uint64_t length = 0;
    if (!FCGetMetadataState(FCMetadataSequenceName, &publishedSequence) || publishedSequence != sequence) return preferenceRequest;
    if (!FCGetMetadataState(FCMetadataLengthName, &length) || length == 0 || length > FCMaximumRequestMetadataBytes) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)length];
    for (NSUInteger offset = 0; offset < data.length; offset += sizeof(uint64_t)) {
        uint64_t chunk = 0;
        if (!FCGetMetadataState(FCMetadataChunkName(offset / sizeof(chunk)), &chunk)) return nil;
        memcpy((uint8_t *)data.mutableBytes + offset, &chunk, MIN(sizeof(chunk), data.length - offset));
    }
    if (!FCGetMetadataState(FCMetadataSequenceName, &publishedSequence) || publishedSequence != sequence) return nil;
    NSError *error = nil;
    id metadata = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:&error];
    if (!metadata) {
        static dispatch_once_t logOnce;
        dispatch_once(&logOnce, ^{ NSLog(@"[FuckClip] 请求元数据解码失败：%@ (%ld)", error.domain, (long)error.code); });
        return nil;
    }
    FCPromptRequest *request = [FCPromptRequest fromDictionary:metadata];
    if (!request || request.isTestPrompt || request.requestSeq != sequence || request.requestID.length == 0) return nil;
    if (preferenceRequest && [preferenceRequest.requestID isEqualToString:request.requestID] &&
        [preferenceRequest.bundleID isEqualToString:request.bundleID] && preferenceRequest.operation == request.operation) return preferenceRequest;
    request.preview = nil;
    return request;
}

+ (void)writePendingTestRequest:(FCPromptRequest *)request {
    if (!request) return;
    [self writePrefKey:FCPendingTestRequestPrefKey dict:request.toDictionary];
}

+ (nullable FCPromptRequest *)readPendingTestRequest {
    FCPromptRequest *request = [FCPromptRequest fromDictionary:[self readPrefKey:FCPendingTestRequestPrefKey]];
    return request.requestID.length > 0 && request.isTestPrompt ? request : nil;
}

+ (nullable FCPromptRequest *)readPendingTestRequestForSequence:(uint64_t)sequence {
    FCPromptRequest *request = [self readPendingTestRequest];
    return sequence != 0 && request.requestSeq == sequence ? request : nil;
}

+ (void)writePendingResponse:(FCPromptResponse *)response {
    if (!response) return;
    [self writePrefKey:FCPendingResponsePrefKey dict:[response toDictionary]];
}

+ (nullable FCPromptResponse *)readPendingResponse {
    return [FCPromptResponse fromDictionary:[self readPrefKey:FCPendingResponsePrefKey]];
}

+ (uint64_t)packResponseStateWithSeq:(uint64_t)seq decision:(FCPromptDecision)decision {
    return ((seq & 0x00FFFFFFFFFFFFFFULL) << 8) | ((uint64_t)decision & 0xFFULL);
}

+ (void)unpackResponseState:(uint64_t)state outSeq:(uint64_t *)outSeq outDecision:(FCPromptDecision *)outDecision {
    if (outSeq) *outSeq = (state >> 8) & 0x00FFFFFFFFFFFFFFULL;
    if (outDecision) *outDecision = (FCPromptDecision)(state & 0xFFULL);
}

@end
