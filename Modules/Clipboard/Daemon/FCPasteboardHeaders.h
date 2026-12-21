// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#ifndef FC_PASTEBOARD_HEADERS_H
#define FC_PASTEBOARD_HEADERS_H

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <mach/mach.h>

NS_ASSUME_NONNULL_BEGIN

// Private NSXPCConnection properties available on iOS 13-18+
@interface NSXPCConnection (FCPrivate)
- (audit_token_t)auditToken;
- (nullable dispatch_queue_t)_queue;
@end

// iOS 15/16 的 pasted 服务对象保存客户端连接，可用于恢复缺失的线程上下文。
@interface FCPBPasteboardServerServicer : NSObject
@property (nonatomic, readonly, nullable) NSXPCConnection *clientToServerConnection;
@end

/** 优先使用服务对象绑定的客户端，避免缺失或无关的线程上下文导致静默绕过。
 * @param target 接收剪贴板请求的服务对象。
 * @returns 该请求的客户端连接；无法确认时返回 nil。
 */
static inline NSXPCConnection * _Nullable FCConnectionForPasteboardTarget(id target) {
    if ([target respondsToSelector:@selector(clientToServerConnection)]) {
        id connection = [(FCPBPasteboardServerServicer *)target clientToServerConnection];
        if ([connection isKindOfClass:NSXPCConnection.class]) return connection;
        if (connection) return nil;
    }
    return [NSXPCConnection currentConnection];
}

// Private Pasteboard.framework classes (loaded dynamically inside pasted)
@interface FCPBItemRepresentation : NSObject
@property (nonatomic, copy, readonly) NSString *typeIdentifier;
@property (nonatomic, strong, readonly) NSData *data;
@end

@interface FCPBItem : NSObject
@property (nonatomic, copy, readonly) NSArray<NSString *> *availableTypes;
- (id)representationConformingToType:(NSString *)type;
@end

@interface FCPBItemCollection : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSArray *items;
@property (nonatomic, assign) NSInteger changeCount;
@property (nonatomic, readonly) BOOL isGeneralPasteboard;
- (instancetype)initWithItems:(NSArray *)items;
@end

// Private RunningBoardServices classes (resolved via NSClassFromString)
@interface FCRBSProcessIdentifier : NSObject
+ (instancetype)identifierWithPid:(pid_t)pid;
@end

@interface FCRBSProcessBundle : NSObject
@property (nonatomic, readonly, copy) NSString *identifier;
@end

@interface FCRBSProcessIdentity : NSObject
@property (nonatomic, readonly, copy) NSString *embeddedApplicationIdentifier;
@property (nonatomic, readonly) BOOL isApplication;
@end

@interface FCRBSProcessHandle : NSObject
+ (instancetype)handleForIdentifier:(id)identifier error:(NSError **)error;
@property (nonatomic, readonly) FCRBSProcessBundle *bundle;
@property (nonatomic, readonly) FCRBSProcessIdentity *identity;
@property (nonatomic, readonly, copy) NSString *name;
@end

// Private Security.framework SecTask C APIs (loaded via dlsym to avoid SDK .tbd linkage issues)
typedef struct __SecTask *FCSecTaskRef;
typedef FCSecTaskRef _Nullable (*FCSecTaskCreateWithAuditTokenFunc)(CFAllocatorRef _Nullable allocator, audit_token_t token);
typedef CFStringRef _Nullable (*FCSecTaskCopySigningIdentifierFunc)(FCSecTaskRef task, CFErrorRef _Nullable * _Nullable error);
typedef CFTypeRef _Nullable (*FCSecTaskCopyValueForEntitlementFunc)(FCSecTaskRef task, CFStringRef entitlement, CFErrorRef _Nullable * _Nullable error);

// Private libproc API (loaded via dlsym)
typedef int (*FCProcPidPathFunc)(int pid, void *buffer, uint32_t buffersize);

// Private CFUserNotification C APIs for Safe-Mode fallback (loaded via dlsym)
typedef struct __CFUserNotification *FCCFUserNotificationRef;
typedef FCCFUserNotificationRef _Nullable (*FCCFUserNotificationCreateFunc)(
    CFAllocatorRef _Nullable allocator,
    CFTimeInterval timeout,
    CFOptionFlags flags,
    SInt32 *error,
    CFDictionaryRef dictionary
);
typedef SInt32 (*FCCFUserNotificationReceiveResponseFunc)(
    FCCFUserNotificationRef userNotification,
    CFTimeInterval timeout,
    CFOptionFlags *responseFlags
);

NS_ASSUME_NONNULL_END

#endif /* FC_PASTEBOARD_HEADERS_H */
