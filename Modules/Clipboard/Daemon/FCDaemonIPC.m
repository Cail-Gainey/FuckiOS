// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCDaemonIPC.h"
#import "FCPasteboardHeaders.h"
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCIPCProtocol.h"
#import <notify.h>
#import "FCPasteboardSnapshot.h"
#import <dlfcn.h>

static const NSTimeInterval FCRecentReadApprovalSeconds = 2.0;
static const NSTimeInterval FCLogDeduplicationSeconds = 1.5;
static const NSTimeInterval FCPromptAckWaitSeconds = 1.5;
static const NSInteger FCPromptResponseBufferSeconds = 2;

@interface FCGraceCacheEntry : NSObject
@property (nonatomic, assign) BOOL allowed;
@property (nonatomic, assign) FCLogOutcome outcome;
@property (nonatomic, copy, nullable) NSString *pasteboardUUID;
@property (nonatomic, assign) NSTimeInterval expireTime;
@end

@implementation FCGraceCacheEntry
@end

@interface FCDaemonIPC ()
@property (nonatomic, strong) dispatch_queue_t stateQueue;
@property (nonatomic, strong) dispatch_queue_t promptSerialQueue;
@property (nonatomic, strong) dispatch_queue_t notifyQueue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, FCGraceCacheEntry *> *graceCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<FCDecisionCallback> *> *inflightWaiters;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *recentApprovedPIDs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *lastLogTimeByKey;

@property (nonatomic, copy, nullable) NSString *cachedPreviewText;

@property (nonatomic, assign) uint64_t nextRequestSeq;
@property (nonatomic, assign) uint64_t activeRequestSeq;
@property (nonatomic, copy, nullable) NSString *activeRequestID;
@property (nonatomic, assign) BOOL activeRequestAcked;
@property (nonatomic, assign) BOOL activeRequestResolved;
@property (nonatomic, assign) FCPromptDecision activeRequestDecision;
@property (nonatomic, strong, nullable) dispatch_semaphore_t ackSemaphore;
@property (nonatomic, strong, nullable) dispatch_semaphore_t responseSemaphore;

@property (nonatomic, assign) int configNotifyToken;
@property (nonatomic, assign) int ackNotifyToken;
@property (nonatomic, assign) int responseNotifyToken;
@property (nonatomic, assign) int requestPostToken;
@property (nonatomic, assign) int probeNotifyToken;
@property (nonatomic, assign) int probePostToken;
@property (nonatomic, assign) NSUInteger installedHooksCount;
@property (nonatomic, copy) FCDaemonProbeStatus (^capabilityProvider)(void);
@end

@implementation FCDaemonIPC

+ (instancetype)sharedIPC {
    static FCDaemonIPC *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[FCDaemonIPC alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _stateQueue         = dispatch_queue_create("com.gainey.fuckios.clipboard.daemon.state", DISPATCH_QUEUE_SERIAL);
        _promptSerialQueue  = dispatch_queue_create("com.gainey.fuckios.clipboard.daemon.prompt", DISPATCH_QUEUE_SERIAL);
        _notifyQueue        = dispatch_queue_create("com.gainey.fuckios.clipboard.daemon.notify", DISPATCH_QUEUE_SERIAL);
        _graceCache         = [NSMutableDictionary dictionary];
        _inflightWaiters    = [NSMutableDictionary dictionary];
        _recentApprovedPIDs = [NSMutableDictionary dictionary];
        _lastLogTimeByKey   = [NSMutableDictionary dictionary];
        uint64_t seed = 0;
        arc4random_buf(&seed, sizeof(seed));
        // 随机起点避免服务快速重启后重用旧序号；保留 56 位响应编码的空间。
        _nextRequestSeq     = (seed & 0x007FFFFFFFFFFFFFULL) | (1ULL << 32);
        _configNotifyToken  = NOTIFY_TOKEN_INVALID;
        _ackNotifyToken     = NOTIFY_TOKEN_INVALID;
        _responseNotifyToken = NOTIFY_TOKEN_INVALID;
        _requestPostToken = NOTIFY_TOKEN_INVALID;
        _probeNotifyToken = NOTIFY_TOKEN_INVALID;
        _probePostToken = NOTIFY_TOKEN_INVALID;

        [self registerDarwinObservers];
    }
    return self;
}

- (void)registerDarwinObservers {
    __weak typeof(self) weakSelf = self;

    notify_register_check(FCNotifyPromptRequest, &_requestPostToken);

    notify_register_check(FCNotifyDaemonProbeResponse, &_probePostToken);
    notify_register_dispatch(FCNotifyDaemonProbeRequest, &_probeNotifyToken, _notifyQueue, ^(int token) {
        [weakSelf handleProbeNotification:token];
    });

    notify_register_dispatch(FCNotifyConfigChanged, &_configNotifyToken, _notifyQueue, ^(int token) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [[FCConfigStore sharedStore] reload];
        dispatch_sync(self.stateQueue, ^{
            [self.graceCache removeAllObjects];
        });
    });

    notify_register_dispatch(FCNotifyPromptAck, &_ackNotifyToken, _notifyQueue, ^(int token) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        uint64_t ackedSeq = 0;
        notify_get_state(token, &ackedSeq);
        dispatch_sync(self.stateQueue, ^{
            if (self.activeRequestSeq != 0 && (ackedSeq == 0 || ackedSeq == self.activeRequestSeq)) {
                if (!self.activeRequestAcked) {
                    self.activeRequestAcked = YES;
                    if (self.ackSemaphore) {
                        dispatch_semaphore_signal(self.ackSemaphore);
                    }
                }
            }
        });
    });

    notify_register_dispatch(FCNotifyPromptResponse, &_responseNotifyToken, _notifyQueue, ^(int token) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self handlePromptResponseNotification:token];
    });
}

- (void)setInstalledHookCount:(NSUInteger)count {
    dispatch_sync(self.stateQueue, ^{
        self.installedHooksCount = MAX(self.installedHooksCount, count);
    });
}

- (void)handleProbeNotification:(int)token {
    uint64_t sequence = 0;
    if (notify_get_state(token, &sequence) != NOTIFY_STATUS_OK || sequence == 0) return;

    FCDaemonProbeStatus status = FCDaemonProbeAlive;
    if (self.capabilityProvider) status |= self.capabilityProvider();
    __block BOOL hooksInstalled = NO;
    dispatch_sync(self.stateQueue, ^{ hooksInstalled = self.installedHooksCount > 0; });
    if (hooksInstalled) status |= FCDaemonProbeHooksInstalled;
    FCPromptRequest *request = [FCIPCProtocol readPendingTestRequest];
    if (request.isTestPrompt && request.requestSeq == sequence) status |= FCDaemonProbePayloadReadable;

    if (self.probePostToken != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = ((sequence & 0x00FFFFFFFFFFFFFFULL) << 8) | status;
        notify_set_state(self.probePostToken, packed);
        notify_post(FCNotifyDaemonProbeResponse);
    }
}

- (void)handlePromptResponseNotification:(int)token {
    uint64_t packedState = 0;
    uint64_t stateSeq = 0;
    FCPromptDecision stateDecision = FCPromptDecisionTimeout;
    if (notify_get_state(token, &packedState) == NOTIFY_STATUS_OK && packedState != 0) {
        [FCIPCProtocol unpackResponseState:packedState outSeq:&stateSeq outDecision:&stateDecision];
    }

    FCPromptResponse *prefResp = [FCIPCProtocol readPendingResponse];

    dispatch_sync(self.stateQueue, ^{
        if (self.activeRequestResolved || self.activeRequestSeq == 0) {
            return;
        }
        BOOL matched = NO;
        FCPromptDecision resolvedDecision = FCPromptDecisionTimeout;

        if (stateSeq == self.activeRequestSeq && stateDecision != 0) {
            matched = YES;
            resolvedDecision = stateDecision;
        } else if (prefResp && ([prefResp.requestID isEqualToString:self.activeRequestID] || prefResp.requestSeq == self.activeRequestSeq)) {
            matched = YES;
            resolvedDecision = prefResp.decision;
        }

        if (matched) {
            self.activeRequestDecision = resolvedDecision;
            self.activeRequestResolved = YES;
            if (!self.activeRequestAcked) {
                self.activeRequestAcked = YES;
                if (self.ackSemaphore) {
                    dispatch_semaphore_signal(self.ackSemaphore);
                }
            }
            if (self.responseSemaphore) {
                dispatch_semaphore_signal(self.responseSemaphore);
            }
        }
    });
}

#pragma mark - Clipboard Preview & iOS 16 Approval Tracking

- (void)updateLastClipboardPreview:(nullable NSString *)preview dataType:(nullable NSString *)dataType {
    dispatch_async(self.stateQueue, ^{
        self.cachedPreviewText = preview;
    });
}

- (nullable NSString *)cachedClipboardPreview {
    __block NSString *val = nil;
    dispatch_sync(self.stateQueue, ^{
        val = self.cachedPreviewText;
    });
    return val;
}

- (void)markRecentReadApprovalForPID:(pid_t)pid {
    if (pid <= 0) return;
    NSTimeInterval expiry = CFAbsoluteTimeGetCurrent() + FCRecentReadApprovalSeconds;
    dispatch_sync(self.stateQueue, ^{
        self.recentApprovedPIDs[@(pid)] = @(expiry);
    });
}

- (BOOL)hasRecentReadApprovalForPID:(pid_t)pid {
    if (pid <= 0) return NO;
    NSTimeInterval now = CFAbsoluteTimeGetCurrent();
    __block BOOL valid = NO;
    dispatch_sync(self.stateQueue, ^{
        NSNumber *exp = self.recentApprovedPIDs[@(pid)];
        if (exp) {
            if (exp.doubleValue >= now) {
                valid = YES;
            } else {
                [self.recentApprovedPIDs removeObjectForKey:@(pid)];
            }
        }
    });
    return valid;
}

#pragma mark - Policy Evaluation & Coalescing

- (NSString *)coalesceKeyForBundleID:(NSString *)bundleID operation:(FCOperationType)op {
    return [NSString stringWithFormat:@"%@|%ld", bundleID ?: @"", (long)op];
}

- (void)logEventBundleID:(NSString *)bundleID
                 appName:(nullable NSString *)appName
               operation:(FCOperationType)operation
                 outcome:(FCLogOutcome)outcome
                dataType:(nullable NSString *)dataType
                 preview:(nullable NSString *)preview {
    FCConfigStore *store = [FCConfigStore sharedStore];
    if (!store.enableLogs) return;

    // Deduplicate burst logs for the same (bundleID, operation, outcome) within 1.5s
    NSString *dedupKey = [NSString stringWithFormat:@"%@|%ld|%ld", bundleID, (long)operation, (long)outcome];
    NSTimeInterval now = CFAbsoluteTimeGetCurrent();
    __block BOOL shouldSkip = NO;
    dispatch_sync(self.stateQueue, ^{
        NSNumber *last = self.lastLogTimeByKey[dedupKey];
        if (last && (now - last.doubleValue) < FCLogDeduplicationSeconds) {
            shouldSkip = YES;
        } else {
            self.lastLogTimeByKey[dedupKey] = @(now);
        }
    });
    if (shouldSkip) return;

    FCLogEntry *entry = [[FCLogEntry alloc] init];
    entry.bundleID  = bundleID;
    entry.appName   = appName.length > 0 ? appName : bundleID;
    entry.operation = operation;
    entry.outcome   = outcome;
    entry.dataType  = FCFriendlyTypeDescription(dataType);
    entry.preview   = store.showContentPreview ? preview : nil;
    entry.timestamp = [[NSDate date] timeIntervalSince1970];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [[FCConfigStore sharedStore] appendLogEntry:entry];
    });
}

- (void)evaluateOperation:(FCOperationType)operation
                 bundleID:(NSString *)bundleID
          fallbackAppName:(nullable NSString *)fallbackAppName
            isApplication:(BOOL)isApplication
           pasteboardUUID:(nullable NSString *)pasteboardUUID
                itemIndex:(NSUInteger)itemIndex
                 dataType:(nullable NSString *)dataType
                  preview:(nullable NSString *)preview
          isAuthenticated:(BOOL)isAuthenticated
               completion:(FCDecisionCallback)callback {
    if (!callback) return;

    FCConfigStore *store = [FCConfigStore sharedStore];

    // Fast path 1: Global toggle off or exempted system process/daemon
    if (!store.enabled || [store shouldIgnoreBundleID:bundleID processName:fallbackAppName isApplication:isApplication]) {
        callback(YES, FCLogOutcomeAllowed);
        return;
    }

    // Fast path 2: Optional iOS 16+ authenticated user-initiated Paste tap bypass
    if (operation == FCOperationRead && isAuthenticated && store.allowAuthenticatedPaste) {
        [self logEventBundleID:bundleID
                       appName:fallbackAppName
                     operation:operation
                       outcome:FCLogOutcomeAllowed
                      dataType:dataType
                       preview:preview];
        callback(YES, FCLogOutcomeAllowed);
        return;
    }

    // Fast path 3: Check active grace/cooldown cache for rapid sub-requests
    NSString *key = [self coalesceKeyForBundleID:bundleID operation:operation];
    NSTimeInterval now = CFAbsoluteTimeGetCurrent();
    __block FCGraceCacheEntry *cached = nil;
    dispatch_sync(self.stateQueue, ^{
        FCGraceCacheEntry *entry = self.graceCache[key];
        if (entry) {
            BOOL uuidMatches = (operation == FCOperationWrite)
                || (entry.pasteboardUUID.length == 0)
                || (pasteboardUUID.length == 0)
                || [entry.pasteboardUUID isEqualToString:pasteboardUUID];
            if (entry.expireTime >= now && uuidMatches) {
                cached = entry;
            } else if (entry.expireTime < now) {
                [self.graceCache removeObjectForKey:key];
            }
        }
    });
    if (cached) {
        callback(cached.allowed, cached.outcome);
        return;
    }

    // Evaluate configured policy (per-app override or global default)
    FCPolicy policy = [store effectivePolicyForBundleID:bundleID operation:operation];
    NSInteger graceSec = store.onceGraceWindowSeconds;

    switch (policy) {
        case FCPolicyAlwaysAllow:
        case FCPolicyAlwaysBlock: {
            BOOL allowed = (policy == FCPolicyAlwaysAllow);
            FCLogOutcome outcome = allowed ? FCLogOutcomeAllowedAlways : FCLogOutcomeBlockedAlways;
            [self logEventBundleID:bundleID appName:fallbackAppName operation:operation outcome:outcome dataType:dataType preview:preview];
            callback(allowed, outcome);
            return;
        }
        case FCPolicyAllowOnce:
        case FCPolicyBlockOnce: {
            // 两种一次性规则共享缓存和恢复流程，保持异步恢复及回调顺序。
            BOOL allowed = (policy == FCPolicyAllowOnce);
            FCLogOutcome outcome = allowed ? FCLogOutcomeAllowedOnce : FCLogOutcomeBlockedOnce;
            if (graceSec > 0) {
                dispatch_sync(self.stateQueue, ^{
                    FCGraceCacheEntry *g = [[FCGraceCacheEntry alloc] init];
                    g.allowed = allowed;
                    g.outcome = outcome;
                    g.pasteboardUUID = pasteboardUUID;
                    g.expireTime = CFAbsoluteTimeGetCurrent() + (NSTimeInterval)graceSec;
                    self.graceCache[key] = g;
                });
            }
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [[FCConfigStore sharedStore] setPolicy:FCPolicyAsk forBundleID:bundleID operation:operation];
            });
            [self logEventBundleID:bundleID appName:fallbackAppName operation:operation outcome:outcome dataType:dataType preview:preview];
            callback(allowed, outcome);
            return;
        }
        case FCPolicyAsk:
        case FCPolicyFollowDefault:
        default:
            break;
    }

    // Policy == Ask: coalesce concurrent requests for the same (bundleID, operation)
    __block BOOL shouldDispatchNewPrompt = NO;
    dispatch_sync(self.stateQueue, ^{
        NSMutableArray<FCDecisionCallback> *waiters = self.inflightWaiters[key];
        if (waiters) {
            [waiters addObject:[callback copy]];
        } else {
            self.inflightWaiters[key] = [NSMutableArray arrayWithObject:[callback copy]];
            shouldDispatchNewPrompt = YES;
        }
    });

    if (!shouldDispatchNewPrompt) {
        return;
    }

    // 快照查询只在独立弹窗队列执行，原 XPC 调用线程立即返回。
    dispatch_async(self.promptSerialQueue, ^{
        NSString *effectivePreview = preview;
        if (operation == FCOperationRead && effectivePreview.length == 0) {
            effectivePreview = FCPasteboardInlineSnapshot(pasteboardUUID, itemIndex);
        }
        BOOL handledBySpringBoard = NO;
        FCPromptDecision decision = [self sendPromptAndWaitForBundleID:bundleID
                                                       fallbackAppName:fallbackAppName
                                                             operation:operation
                                                              dataType:dataType
                                                               preview:effectivePreview
                                                  handledBySpringBoard:&handledBySpringBoard];

        FCLogOutcome outcome = FCLogOutcomeForPromptDecision(decision, FCLogOutcomeBlockedTimeout);
        BOOL allowed = FCLogOutcomeIsAllowed(outcome);
        if (decision == FCPromptDecisionAlwaysAllow || decision == FCPromptDecisionAlwaysBlock) {
            FCPolicy persistentPolicy = allowed ? FCPolicyAlwaysAllow : FCPolicyAlwaysBlock;
            [[FCConfigStore sharedStore] setPolicy:persistentPolicy forBundleID:bundleID operation:operation];
        }

        // Populate grace/cooldown cache for transient decisions so rapid UIKit sub-calls don't spam popups
        NSInteger window = [FCConfigStore sharedStore].onceGraceWindowSeconds;
        if (window > 0 && (decision == FCPromptDecisionAllowOnce ||
                           decision == FCPromptDecisionBlockOnce ||
                           decision == FCPromptDecisionTimeout ||
                           decision == FCPromptDecisionLockedBlock)) {
            dispatch_sync(self.stateQueue, ^{
                FCGraceCacheEntry *g = [[FCGraceCacheEntry alloc] init];
                g.allowed = allowed;
                g.outcome = outcome;
                g.pasteboardUUID = pasteboardUUID;
                g.expireTime = CFAbsoluteTimeGetCurrent() + (NSTimeInterval)window;
                self.graceCache[key] = g;
            });
        }

        // SpringBoard logs interactive prompts (with localized app display names);
        // if Safe-Mode fallback or an unacked timeout occurred, log from daemon here.
        if (!handledBySpringBoard) {
            [self logEventBundleID:bundleID
                           appName:fallbackAppName
                         operation:operation
                           outcome:outcome
                          dataType:dataType
                           preview:effectivePreview];
        }

        // Drain all coalesced waiters for this (bundleID, operation)
        __block NSArray<FCDecisionCallback> *waitersToNotify = nil;
        dispatch_sync(self.stateQueue, ^{
            waitersToNotify = [self.inflightWaiters[key] copy];
            [self.inflightWaiters removeObjectForKey:key];
        });

        for (FCDecisionCallback cb in waitersToNotify) {
            cb(allowed, outcome);
        }
    });
}

#pragma mark - SpringBoard IPC & Safe-Mode CFUserNotification Fallback

- (FCPromptDecision)sendPromptAndWaitForBundleID:(NSString *)bundleID
                                 fallbackAppName:(nullable NSString *)fallbackAppName
                                       operation:(FCOperationType)operation
                                        dataType:(nullable NSString *)dataType
                                         preview:(nullable NSString *)preview
                            handledBySpringBoard:(BOOL *)outHandledBySpringBoard {
    if (outHandledBySpringBoard) *outHandledBySpringBoard = NO;
    FCConfigStore *store = [FCConfigStore sharedStore];
    NSInteger timeoutSec = store.promptTimeoutSeconds;

    FCPromptRequest *req = [[FCPromptRequest alloc] init];
    dispatch_semaphore_t ackSem = dispatch_semaphore_create(0);
    dispatch_semaphore_t respSem = dispatch_semaphore_create(0);

    __block uint64_t seq = 0;
    dispatch_sync(self.stateQueue, ^{
        self.nextRequestSeq = (self.nextRequestSeq + 1) & 0x00FFFFFFFFFFFFFFULL;
        if (self.nextRequestSeq == 0) self.nextRequestSeq = 1ULL << 32;
        seq = self.nextRequestSeq;
        self.activeRequestSeq      = seq;
        self.activeRequestID       = [[NSUUID UUID] UUIDString];
        self.activeRequestAcked    = NO;
        self.activeRequestResolved = NO;
        self.activeRequestDecision = FCPromptDecisionTimeout;
        self.ackSemaphore          = ackSem;
        self.responseSemaphore     = respSem;
        req.requestID              = self.activeRequestID;
    });

    req.requestSeq      = seq;
    req.bundleID        = bundleID;
    req.fallbackAppName = fallbackAppName;
    req.operation       = operation;
    req.dataType        = FCFriendlyTypeDescription(dataType);
    req.preview         = store.showContentPreview ? preview : nil;
    req.timeoutSeconds  = timeoutSec;
    req.isTestPrompt    = NO;
    req.timestamp       = [[NSDate date] timeIntervalSince1970];

    if (![FCIPCProtocol publishRequestMetadata:req]) {
        static dispatch_once_t logOnce;
        dispatch_once(&logOnce, ^{ NSLog(@"[FuckClip] 真实请求元数据发布失败，将使用偏好兼容通道"); });
    }
    [FCIPCProtocol writePendingRequest:req];
    if (self.requestPostToken != NOTIFY_TOKEN_INVALID) notify_set_state(self.requestPostToken, seq);
    notify_post(FCNotifyPromptRequest);

    // Wait briefly (1.5s) for SpringBoard tweak to ACK receipt.
    // If SpringBoard is in Safe Mode or respringing, fall back to CFUserNotification.
    long ackResult = dispatch_semaphore_wait(ackSem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(FCPromptAckWaitSeconds * NSEC_PER_SEC)));
    if (ackResult != 0) {
        __block BOOL alreadyResolved = NO;
        __block FCPromptDecision fastDecision = FCPromptDecisionTimeout;
        dispatch_sync(self.stateQueue, ^{
            alreadyResolved = self.activeRequestResolved;
            fastDecision = self.activeRequestDecision;
            if (!alreadyResolved) {
                self.activeRequestResolved = YES;
                self.activeRequestSeq = 0;
            }
        });
        if (alreadyResolved) {
            if (outHandledBySpringBoard) *outHandledBySpringBoard = YES;
            return fastDecision;
        }
        // Fallback: native 3-button CFUserNotification (Safe Mode resilience)
        return [self showFallbackCFUserNotificationForRequest:req];
    }

    if (outHandledBySpringBoard) *outHandledBySpringBoard = YES;

    // SpringBoard acknowledged! Wait up to (timeoutSec + 2s) for user selection.
    int64_t waitNs = (int64_t)((timeoutSec + FCPromptResponseBufferSeconds) * NSEC_PER_SEC);
    dispatch_semaphore_wait(respSem, dispatch_time(DISPATCH_TIME_NOW, waitNs));

    __block FCPromptDecision finalDecision = FCPromptDecisionTimeout;
    dispatch_sync(self.stateQueue, ^{
        if (self.activeRequestResolved) {
            finalDecision = self.activeRequestDecision;
        } else {
            self.activeRequestResolved = YES;
            finalDecision = FCPromptDecisionTimeout;
        }
        self.activeRequestSeq = 0;
        self.ackSemaphore = nil;
        self.responseSemaphore = nil;
    });

    return finalDecision;
}

- (FCPromptDecision)showFallbackCFUserNotificationForRequest:(FCPromptRequest *)req {
    static FCCFUserNotificationCreateFunc fnCreate = NULL;
    static FCCFUserNotificationReceiveResponseFunc fnReceive = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fnCreate  = (FCCFUserNotificationCreateFunc)dlsym(RTLD_DEFAULT, "CFUserNotificationCreate");
        fnReceive = (FCCFUserNotificationReceiveResponseFunc)dlsym(RTLD_DEFAULT, "CFUserNotificationReceiveResponse");
    });

    if (!fnCreate || !fnReceive) {
        return FCPromptDecisionTimeout;
    }

    NSString *name = req.fallbackAppName.length > 0 ? req.fallbackAppName : req.bundleID;
    NSString *opStr = FCOperationDisplayName(req.operation);
    NSString *header = [NSString stringWithFormat:@"FuckClip · 剪贴板%@请求", opStr];
    NSString *message = [NSString stringWithFormat:@"「%@」正在请求%@系统剪贴板\n类型：%@", name, opStr, req.dataType ?: @"剪贴板数据"];
    if (req.preview.length > 0) {
        message = [message stringByAppendingFormat:@"\n预览：%@", req.preview];
    }

    NSDictionary *dict = @{
        @"AlertHeader": header,
        @"AlertMessage": message,
        @"DefaultButtonTitle": @"允许一次",
        @"AlternateButtonTitle": @"拦截",
        @"OtherButtonTitle": @"始终拦截",
    };

    SInt32 err = 0;
    FCCFUserNotificationRef notif = fnCreate(kCFAllocatorDefault,
                                             (CFTimeInterval)req.timeoutSeconds,
                                             0,
                                             &err,
                                             (__bridge CFDictionaryRef)dict);
    if (!notif || err != 0) {
        return FCPromptDecisionTimeout;
    }

    CFOptionFlags flags = 0;
    SInt32 recvErr = fnReceive(notif, (CFTimeInterval)req.timeoutSeconds, &flags);
    CFRelease(notif);
    if (recvErr != 0) {
        return FCPromptDecisionTimeout;
    }

    switch (flags & 0x3) {
        case 0: return FCPromptDecisionAllowOnce;
        case 1: return FCPromptDecisionBlockOnce;
        case 2: return FCPromptDecisionAlwaysBlock;
        default: return FCPromptDecisionTimeout;
    }
}

@end
