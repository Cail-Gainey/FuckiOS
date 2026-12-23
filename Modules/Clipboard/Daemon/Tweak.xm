// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <unistd.h>
#import <substrate.h>

#import "../Shared/FCTypes.h"
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCCompatibility.h"
#import "FCPasteboardHeaders.h"
#import "FCBlockHelper.h"
#import "FCDaemonIPC.h"
#import "../Shared/FCTextPreview.h"
#import "../../../Common/FIFeatureCatalog.h"

static NSString *const FCOverrideXPCConnectionKey = @"FC_OverrideXPCConnection";

typedef NS_ENUM(NSInteger, FCHookKind) {
    FCHookKindReadItem = 0,
    FCHookKindDetectPatterns,
    FCHookKindGetPasteboard,
    FCHookKindSavePasteboard,
    FCHookKindDeletePasteboard,
};

#pragma mark - Caller Identity Resolution (Sandbox-Safe)

@interface FCCallerInfo : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy, nullable) NSString *displayName;
@property (nonatomic, assign) pid_t pid;
@property (nonatomic, assign) BOOL isApplication;
@property (nonatomic, assign) BOOL isSelf;
@end

@implementation FCCallerInfo
@end

static NSString *FCStripTeamIDPrefix(NSString *appIdentifier) {
    if (appIdentifier.length <= 11) return appIdentifier;
    // Standard Apple application-identifier format: "TEAMID1234.com.example.app"
    if ([appIdentifier characterAtIndex:10] == '.') {
        return [appIdentifier substringFromIndex:11];
    }
    return appIdentifier;
}

static FCCallerInfo *FCResolveCallerFromConnection(NSXPCConnection *conn) {
    FCCallerInfo *info = [[FCCallerInfo alloc] init];
    if (!conn) {
        info.bundleID = @"";
        return info;
    }

    pid_t pid = conn.processIdentifier;
    info.pid = pid;
    if (pid <= 0 || pid == getpid()) {
        info.isSelf = YES;
        info.bundleID = @"com.apple.pasteboard.pasted";
        return info;
    }

    // 1. Primary: Security.framework SecTask APIs (loaded via dlsym for SDK portability)
    static FCSecTaskCreateWithAuditTokenFunc fnCreateTask = NULL;
    static FCSecTaskCopySigningIdentifierFunc fnCopySignID = NULL;
    static FCSecTaskCopyValueForEntitlementFunc fnCopyEnt = NULL;
    static FCProcPidPathFunc fnProcPidPath = NULL;
    static dispatch_once_t symOnce;
    dispatch_once(&symOnce, ^{
        fnCreateTask  = (FCSecTaskCreateWithAuditTokenFunc)dlsym(RTLD_DEFAULT, "SecTaskCreateWithAuditToken");
        fnCopySignID  = (FCSecTaskCopySigningIdentifierFunc)dlsym(RTLD_DEFAULT, "SecTaskCopySigningIdentifier");
        fnCopyEnt     = (FCSecTaskCopyValueForEntitlementFunc)dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
        fnProcPidPath = (FCProcPidPathFunc)dlsym(RTLD_DEFAULT, "proc_pidpath");
    });

    if (fnCreateTask && [conn respondsToSelector:@selector(auditToken)]) {
        audit_token_t token = [conn auditToken];
        FCSecTaskRef task = fnCreateTask(kCFAllocatorDefault, token);
        if (task) {
            if (fnCopySignID) {
                CFStringRef signID = fnCopySignID(task, NULL);
                if (signID) {
                    info.bundleID = CFBridgingRelease(signID);
                }
            }
            if (fnCopyEnt) {
                CFTypeRef appIDVal = fnCopyEnt(task, CFSTR("application-identifier"), NULL);
                if (appIDVal) {
                    if (CFGetTypeID(appIDVal) == CFStringGetTypeID()) {
                        info.isApplication = YES;
                        if (info.bundleID.length == 0) {
                            info.bundleID = FCStripTeamIDPrefix((__bridge NSString *)appIDVal);
                        }
                    }
                    CFRelease(appIDVal);
                }
            }
            CFRelease(task);
        }
    }

    // 2. Secondary: RunningBoardServices (RBSProcessHandle)
    Class rbsIdCls = NSClassFromString(@"RBSProcessIdentifier");
    Class rbsHandleCls = NSClassFromString(@"RBSProcessHandle");
    if (rbsIdCls && rbsHandleCls) {
        @try {
            id procID = [rbsIdCls identifierWithPid:pid];
            NSError *err = nil;
            FCRBSProcessHandle *handle = [rbsHandleCls handleForIdentifier:procID error:&err];
            if (handle) {
                if (handle.bundle.identifier.length > 0 && info.bundleID.length == 0) {
                    info.bundleID = handle.bundle.identifier;
                }
                if (handle.identity) {
                    if (handle.identity.isApplication) {
                        info.isApplication = YES;
                    }
                    if (handle.identity.embeddedApplicationIdentifier.length > 0) {
                        info.isApplication = YES;
                        if (info.bundleID.length == 0) {
                            info.bundleID = handle.identity.embeddedApplicationIdentifier;
                        }
                    }
                }
                if (handle.name.length > 0) {
                    info.displayName = handle.name;
                }
            }
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"RunningBoard 调用者查询", &logOnce);
            // Ignore RunningBoard lookup errors in restricted states
        }
    }

    // 3. Fallback: proc_pidpath -> detect .app bundle
    if (fnProcPidPath && (!info.isApplication || info.bundleID.length == 0 || info.displayName.length == 0)) {
        char pathBuf[4096] = {0};
        int ret = fnProcPidPath(pid, pathBuf, sizeof(pathBuf));
        if (ret > 0) {
            NSString *execPath = [NSString stringWithUTF8String:pathBuf];
            if ([execPath containsString:@".app/"]) {
                info.isApplication = YES;
                NSRange appRange = [execPath rangeOfString:@".app/"];
                NSString *appDir = [execPath substringToIndex:appRange.location + 4];
                if (info.displayName.length == 0) {
                    info.displayName = [[appDir lastPathComponent] stringByDeletingPathExtension];
                }
                if (info.bundleID.length == 0) {
                    NSString *plistPath = [appDir stringByAppendingPathComponent:@"Info.plist"];
                    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:plistPath];
                    NSString *bid = plist[@"CFBundleIdentifier"];
                    if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
                        info.bundleID = bid;
                    }
                }
            } else if (info.displayName.length == 0) {
                info.displayName = [execPath lastPathComponent];
            }
        }
    }

    if (info.bundleID.length == 0) {
        info.bundleID = info.displayName.length > 0
            ? [NSString stringWithFormat:@"pid.%d.%@", pid, info.displayName]
            : [NSString stringWithFormat:@"pid.%d", pid];
    }

    return info;
}

#pragma mark - Safe In-Memory Preview Extraction


static void FCExtractCollectionInfo(id collectionObj, BOOL *outIsGeneral, NSString **outPrimaryType, NSString **outPreview) {
    BOOL isGeneral = NO;
    NSString *primaryType = nil;
    NSString *preview = nil;

    @try {
        FCPBItemCollection *col = (FCPBItemCollection *)collectionObj;
        if (col) {
            NSString *name = [col respondsToSelector:@selector(name)] ? col.name : nil;
            if ([col respondsToSelector:@selector(isGeneralPasteboard)] && col.isGeneralPasteboard) {
                isGeneral = YES;
            } else if (name.length == 0 || [name isEqualToString:FCGeneralPasteboardName]) {
                isGeneral = YES;
            }

            NSArray *items = [col respondsToSelector:@selector(items)] ? col.items : nil;
            if ([items isKindOfClass:[NSArray class]] && items.count > 0) {
                FCPBItem *firstItem = items.firstObject;
                NSArray<NSString *> *types = [firstItem respondsToSelector:@selector(availableTypes)]
                    ? firstItem.availableTypes
                    : nil;
                if ([types isKindOfClass:[NSArray class]] && types.count > 0) {
                    // Prefer human-meaningful UTI first
                    for (NSString *t in types) {
                        if ([t containsString:@"plain-text"] || [t containsString:@"url"] || [t containsString:@"image"]) {
                            primaryType = t;
                            break;
                        }
                    }
                    if (!primaryType) {
                        primaryType = types.firstObject;
                    }
                }

                // Read ONLY already-inline in-memory data (never trigger remote dataProvider XPC!)
                preview = FCInlinePreviewFromCollection(col, 0);
            }
        }
    } @catch (NSException *ex) {
        static dispatch_once_t logOnce;
        FCLogCompatibilityException(ex, @"提取内存剪贴板预览", &logOnce);
        // Best-effort metadata inspection
    }

    if (outIsGeneral) *outIsGeneral = isGeneral;
    if (outPrimaryType) *outPrimaryType = primaryType;
    if (outPreview) *outPreview = preview;
}

#pragma mark - Dynamic Version-Adaptive Method Trampolines (iOS 14 / 15 / 16 / 17+)

static const NSUInteger FCMaxHookArgs = 9;

@interface FCHookMetadata : NSObject
@property (nonatomic, assign) FCHookKind kind;
@property (nonatomic, assign) SEL selector;
@property (nonatomic, assign) IMP origIMP;
@property (nonatomic, assign) NSUInteger argCount; // excludes self and _cmd (1..9)
@property (nonatomic, assign) uint32_t objectArgMask;
@property (nonatomic, assign) NSInteger nameArgIdx;
@property (nonatomic, assign) NSInteger uuidArgIdx;
@property (nonatomic, assign) NSInteger itemIndexArgIdx;
@property (nonatomic, assign) NSInteger authMsgArgIdx;
@property (nonatomic, assign) NSInteger typeIdArgIdx;
@property (nonatomic, assign) NSInteger needValuesArgIdx;
@property (nonatomic, assign) NSInteger collectionArgIdx;
@property (nonatomic, assign) NSInteger completionArgIdx;
@end

@implementation FCHookMetadata
@end

static BOOL FCIsSafeArm64WordType(const char *enc) {
    if (!enc || enc[0] == '\0') return NO;
    // Skip qualifiers like 'r' (const), 'n', 'N', 'o', 'O', 'R', 'V'
    while (*enc == 'r' || *enc == 'n' || *enc == 'N' || *enc == 'o' || *enc == 'O' || *enc == 'R' || *enc == 'V') {
        enc++;
    }
    switch (*enc) {
        case '@':
        case '#':
        case ':':
        case 'B':
        case 'c': case 'C':
        case 's': case 'S':
        case 'i': case 'I':
        case 'l': case 'L':
        case 'q': case 'Q':
        case '*':
        case '^':
            return YES;
        default:
            // Reject floats ('f', 'd') and pass-by-value structs ('{')
            return NO;
    }
}

static BOOL FCIsObjectArgType(const char *enc) {
    if (!enc) return NO;
    while (*enc == 'r' || *enc == 'n' || *enc == 'N' || *enc == 'o' || *enc == 'O' || *enc == 'R' || *enc == 'V') {
        enc++;
    }
    return (*enc == '@');
}

static BOOL FCIsBlockObject(id obj) {
    if (!obj) return NO;
    static Class blockClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blockClass = NSClassFromString(@"NSBlock");
    });
    return (blockClass != Nil && [obj isKindOfClass:blockClass]);
}

static void FCInvokeOrigIMP(IMP origIMP, NSUInteger argCount, id target, SEL sel, const uintptr_t *a) {
    if (!origIMP) return;
    switch (argCount) {
        case 1: ((void (*)(id, SEL, uintptr_t))origIMP)(target, sel, a[0]); break;
        case 2: ((void (*)(id, SEL, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1]); break;
        case 3: ((void (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1], a[2]); break;
        case 4: ((void (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1], a[2], a[3]); break;
        case 5: ((void (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1], a[2], a[3], a[4]); break;
        case 6: ((void (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1], a[2], a[3], a[4], a[5]); break;
        case 7: ((void (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1], a[2], a[3], a[4], a[5], a[6]); break;
        case 8: ((void (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]); break;
        case 9: ((void (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t))origIMP)(target, sel, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8]); break;
        default: break;
    }
}

static id FCObjectArgAt(const uintptr_t *args, NSInteger idx, FCHookMetadata *meta) {
    if (idx < 0 || (NSUInteger)idx >= meta.argCount) return nil;
    if (!(meta.objectArgMask & (1U << idx))) return nil;
    return (__bridge id)(void *)args[idx];
}

static void FCHandleInterceptedCall(FCHookMetadata *meta, id target, const uintptr_t *rawArgs) {
    NSXPCConnection *conn = FCConnectionForPasteboardTarget(target);
    FCCallerInfo *caller = FCResolveCallerFromConnection(conn);

    // Self / invalid connection -> immediate passthrough
    if (caller.isSelf || !conn) {
        FCInvokeOrigIMP(meta.origIMP, meta.argCount, target, meta.selector, rawArgs);
        return;
    }

    FCConfigStore *store = [FCConfigStore sharedStore];
    if (!store.enabled || [store shouldIgnoreBundleID:caller.bundleID processName:caller.displayName isApplication:caller.isApplication]) {
        FCInvokeOrigIMP(meta.origIMP, meta.argCount, target, meta.selector, rawArgs);
        return;
    }

    id completionBlock = FCObjectArgAt(rawArgs, meta.completionArgIdx, meta);

    // Determine if this call targets the system general pasteboard
    BOOL isGeneral = NO;
    FCOperationType operation = FCOperationRead;
    NSString *pasteboardUUID = nil;
    NSString *dataType = nil;
    NSString *preview = nil;
    BOOL isAuthenticated = NO;
    FCBlockFallbackKind fallbackKind = FCBlockFallbackReadItem;

    if (meta.authMsgArgIdx >= 0) {
        id authMsg = FCObjectArgAt(rawArgs, meta.authMsgArgIdx, meta);
        isAuthenticated = (authMsg != nil);
    }

    switch (meta.kind) {
        case FCHookKindGetPasteboard: {
            // Metadata fetch (`pasteboardWithName:...`):
            // NEVER show a popup here (prevents UITextField focus spam).
            // In strict mode, if Read policy is already AlwaysBlock, return an empty PBItemCollection.
            NSString *pbName = FCObjectArgAt(rawArgs, meta.nameArgIdx, meta);
            isGeneral = ([pbName isKindOfClass:[NSString class]] && [pbName isEqualToString:FCGeneralPasteboardName]);
            if (isGeneral && store.strictBlockMetadata) {
                FCPolicy readPolicy = [store effectivePolicyForBundleID:caller.bundleID operation:FCOperationRead];
                if (readPolicy == FCPolicyAlwaysBlock) {
                    Class colCls = NSClassFromString(@"PBItemCollection");
                    FCPBItemCollection *emptyCol = nil;
                    if (colCls && [colCls instancesRespondToSelector:@selector(initWithItems:)]) {
                        emptyCol = [(FCPBItemCollection *)[colCls alloc] initWithItems:@[]];
                        if ([emptyCol respondsToSelector:@selector(setName:)]) {
                            emptyCol.name = FCGeneralPasteboardName;
                        }
                    }
                    [FCBlockHelper invokeEmptyCollectionCompletionBlock:completionBlock emptyCollection:emptyCol];
                    return;
                }
            }
            FCInvokeOrigIMP(meta.origIMP, meta.argCount, target, meta.selector, rawArgs);
            return;
        }

        case FCHookKindReadItem: {
            operation = FCOperationRead;
            fallbackKind = FCBlockFallbackReadItem;
            NSString *pbName = FCObjectArgAt(rawArgs, meta.nameArgIdx, meta);
            isGeneral = ([pbName isKindOfClass:[NSString class]] && [pbName isEqualToString:FCGeneralPasteboardName]);
            id uuidObj = FCObjectArgAt(rawArgs, meta.uuidArgIdx, meta);
            if ([uuidObj isKindOfClass:[NSUUID class]]) {
                pasteboardUUID = [(NSUUID *)uuidObj UUIDString];
            }
            id typeObj = FCObjectArgAt(rawArgs, meta.typeIdArgIdx, meta);
            if ([typeObj isKindOfClass:[NSString class]]) {
                dataType = (NSString *)typeObj;
            }
            break;
        }

        case FCHookKindDetectPatterns: {
            operation = FCOperationRead;
            fallbackKind = FCBlockFallbackDetectPatterns;
            NSString *pbName = FCObjectArgAt(rawArgs, meta.nameArgIdx, meta);
            isGeneral = ([pbName isKindOfClass:[NSString class]] && [pbName isEqualToString:FCGeneralPasteboardName]);
            id uuidObj = FCObjectArgAt(rawArgs, meta.uuidArgIdx, meta);
            if ([uuidObj isKindOfClass:[NSUUID class]]) {
                pasteboardUUID = [(NSUUID *)uuidObj UUIDString];
            }
            dataType = @"剪贴板内容检测";
            // If only checking non-value patterns and not strict, still allow?
            // If needValues == NO and policy != AlwaysBlock, avoid prompting on passive UIKit pattern hints.
            if (meta.needValuesArgIdx >= 0 && (NSUInteger)meta.needValuesArgIdx < meta.argCount) {
                BOOL needValues = (rawArgs[meta.needValuesArgIdx] != 0);
                FCPolicy readPolicy = [store effectivePolicyForBundleID:caller.bundleID operation:FCOperationRead];
                if (!needValues && readPolicy != FCPolicyAlwaysBlock && !store.strictBlockMetadata) {
                    FCInvokeOrigIMP(meta.origIMP, meta.argCount, target, meta.selector, rawArgs);
                    return;
                }
            }
            break;
        }

        case FCHookKindSavePasteboard: {
            operation = FCOperationWrite;
            fallbackKind = FCBlockFallbackSavePasteboard;
            id colObj = FCObjectArgAt(rawArgs, meta.collectionArgIdx, meta);
            FCExtractCollectionInfo(colObj, &isGeneral, &dataType, &preview);
            break;
        }

        case FCHookKindDeletePasteboard: {
            operation = FCOperationWrite;
            fallbackKind = FCBlockFallbackDeletePasteboard;
            NSString *pbName = FCObjectArgAt(rawArgs, meta.nameArgIdx, meta);
            isGeneral = ([pbName isKindOfClass:[NSString class]] && [pbName isEqualToString:FCGeneralPasteboardName]);
            dataType = @"清空剪贴板";
            break;
        }
    }

    if (!isGeneral) {
        FCInvokeOrigIMP(meta.origIMP, meta.argCount, target, meta.selector, rawArgs);
        return;
    }

    // Snapshot rawArgs and retain all object/block parameters in case evaluation becomes async (Ask popup).
    uintptr_t copiedArgs[FCMaxHookArgs] = {0};
    NSMutableArray *retainedObjects = [NSMutableArray arrayWithCapacity:meta.argCount];
    id copiedCompletion = nil;

    for (NSUInteger i = 0; i < meta.argCount; i++) {
        copiedArgs[i] = rawArgs[i];
        if (meta.objectArgMask & (1U << i)) {
            id obj = (__bridge id)(void *)rawArgs[i];
            if (obj) {
                if (FCIsBlockObject(obj)) {
                    id heapBlock = [obj copy];
                    [retainedObjects addObject:heapBlock];
                    copiedArgs[i] = (uintptr_t)(__bridge void *)heapBlock;
                    if ((NSInteger)i == meta.completionArgIdx) {
                        copiedCompletion = heapBlock;
                    }
                } else {
                    [retainedObjects addObject:obj];
                }
            }
        }
    }

    // Capture connection's dispatch queue (if available) for safe async resumption
    dispatch_queue_t resumeQueue = nil;
    if ([conn respondsToSelector:@selector(_queue)]) {
        resumeQueue = [conn _queue];
    }
    if (!resumeQueue) {
        resumeQueue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    }

    NSData *argsBuffer = [NSData dataWithBytes:copiedArgs length:sizeof(copiedArgs)];

    [[FCDaemonIPC sharedIPC] evaluateOperation:operation
                                      bundleID:caller.bundleID
                               fallbackAppName:caller.displayName
                                 isApplication:caller.isApplication
                                pasteboardUUID:pasteboardUUID
                                     itemIndex:(meta.itemIndexArgIdx >= 0 ? (NSUInteger)rawArgs[meta.itemIndexArgIdx] : 0)
                                      dataType:dataType
                                       preview:preview
                               isAuthenticated:isAuthenticated
                                    completion:^(BOOL allowed, FCLogOutcome outcome) {
        const uintptr_t *savedArgs = (const uintptr_t *)argsBuffer.bytes;

        if (!allowed) {
            NSString *desc = [NSString stringWithFormat:@"FuckClip blocked clipboard %@ for %@",
                              FCOperationDisplayName(operation), caller.bundleID];
            [FCBlockHelper invokeDeniedCompletionBlock:copiedCompletion
                                          fallbackKind:fallbackKind
                                           description:desc];
            // Keep retainedObjects alive until after block finishes
            (void)retainedObjects;
            return;
        }

        // Allowed! Update cached preview if this was a write operation
        if (operation == FCOperationWrite) {
            if (meta.kind == FCHookKindDeletePasteboard) {
                [[FCDaemonIPC sharedIPC] updateLastClipboardPreview:nil dataType:nil];
            } else if (preview.length > 0) {
                [[FCDaemonIPC sharedIPC] updateLastClipboardPreview:preview dataType:dataType];
            }
        } else if (operation == FCOperationRead && [FCConfigStore sharedStore].bypassIOS16NativeAlert) {
            [[FCDaemonIPC sharedIPC] markRecentReadApprovalForPID:caller.pid];
        }

        if ([NSXPCConnection currentConnection] == conn) {
            // Fast path: still synchronously inside pasted's XPC dispatch thread
            FCInvokeOrigIMP(meta.origIMP, meta.argCount, target, meta.selector, savedArgs);
            (void)retainedObjects;
        } else {
            // Async path (after popup): resume origIMP with restored NSXPCConnection.currentConnection
            dispatch_async(resumeQueue, ^{
                NSMutableDictionary *tls = [NSThread currentThread].threadDictionary;
                id previousConn = tls[FCOverrideXPCConnectionKey];
                tls[FCOverrideXPCConnectionKey] = conn;
                @try {
                    FCInvokeOrigIMP(meta.origIMP, meta.argCount, target, meta.selector, (const uintptr_t *)argsBuffer.bytes);
                } @finally {
                    if (previousConn) {
                        tls[FCOverrideXPCConnectionKey] = previousConn;
                    } else {
                        [tls removeObjectForKey:FCOverrideXPCConnectionKey];
                    }
                    (void)retainedObjects;
                }
            });
        }
    }];

}

static IMP FCCreateTrampolineIMP(FCHookMetadata *meta) {
    switch (meta.argCount) {
        case 1:
            return imp_implementationWithBlock(^(id self, uintptr_t a0) {
                uintptr_t args[FCMaxHookArgs] = { a0 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 2:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 3:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1, a2 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 4:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2, uintptr_t a3) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1, a2, a3 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 5:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2, uintptr_t a3, uintptr_t a4) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1, a2, a3, a4 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 6:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2, uintptr_t a3, uintptr_t a4, uintptr_t a5) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1, a2, a3, a4, a5 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 7:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2, uintptr_t a3, uintptr_t a4, uintptr_t a5, uintptr_t a6) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1, a2, a3, a4, a5, a6 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 8:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2, uintptr_t a3, uintptr_t a4, uintptr_t a5, uintptr_t a6, uintptr_t a7) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1, a2, a3, a4, a5, a6, a7 };
                FCHandleInterceptedCall(meta, self, args);
            });
        case 9:
            return imp_implementationWithBlock(^(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2, uintptr_t a3, uintptr_t a4, uintptr_t a5, uintptr_t a6, uintptr_t a7, uintptr_t a8) {
                uintptr_t args[FCMaxHookArgs] = { a0, a1, a2, a3, a4, a5, a6, a7, a8 };
                FCHandleInterceptedCall(meta, self, args);
            });
        default:
            return NULL;
    }
}

static BOOL FCMatchPasteboardSelector(NSString *selName, FCHookKind *outKind) {
    if ([selName hasPrefix:@"requestItemFromPasteboardWithName:"]) {
        *outKind = FCHookKindReadItem;
        return YES;
    }
    if ([selName hasPrefix:@"requestPatternDetectionsFromPasteboardWithName:"]) {
        *outKind = FCHookKindDetectPatterns;
        return YES;
    }
    if ([selName hasPrefix:@"pasteboardWithName:"]) {
        *outKind = FCHookKindGetPasteboard;
        return YES;
    }
    if ([selName hasPrefix:@"savePasteboard:"]) {
        *outKind = FCHookKindSavePasteboard;
        return YES;
    }
    if ([selName hasPrefix:@"deletePersistentPasteboardWithName:"]) {
        *outKind = FCHookKindDeletePasteboard;
        return YES;
    }
    return NO;
}

static dispatch_queue_t FCHookRegistryQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.gainey.fuckios.clipboard.hookRegistry", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static NSMutableSet<NSString *> *FCHookedClasses(void) {
    static NSMutableSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSMutableSet set];
    });
    return set;
}

static NSMutableArray *FCRetainedHookMetadata(void) {
    static NSMutableArray *arr;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        arr = [NSMutableArray array];
    });
    return arr;
}

static void FCHookIOS16NativeAuthMethodIfPresent(Class cls, Method method, NSString *selName) {
    // Only consider explicit positive-polarity BOOL checks on iOS 16+ to avoid ever inverting logic.
    if ([NSProcessInfo processInfo].operatingSystemVersion.majorVersion < 16) return;
    BOOL isPositiveAuthCheck = ([selName hasPrefix:@"canBypassPasteAuthorization"] ||
                                [selName hasPrefix:@"_canBypassPasteAuthorization"] ||
                                [selName hasPrefix:@"isPasteAllowed"]);
    if (!isPositiveAuthCheck) return;

    char *retType = method_copyReturnType(method);
    BOOL returnsBool = (retType && (retType[0] == 'B' || retType[0] == 'c'));
    if (retType) free(retType);
    if (!returnsBool) return;

    unsigned int totalArgs = method_getNumberOfArguments(method);
    if (totalArgs < 2 || totalArgs > 5) return;

    for (unsigned int i = 2; i < totalArgs; i++) {
        char *argType = method_copyArgumentType(method, i);
        BOOL safe = FCIsSafeArm64WordType(argType);
        if (argType) free(argType);
        if (!safe) return;
    }

    SEL sel = method_getName(method);
    __block IMP origIMP = NULL;
    IMP newIMP = NULL;
    unsigned int paramCount = totalArgs - 2;

    if (paramCount == 0) {
        newIMP = imp_implementationWithBlock(^BOOL(id self) {
            NSXPCConnection *conn = [NSXPCConnection currentConnection];
            if (conn && [FCConfigStore sharedStore].bypassIOS16NativeAlert &&
                [[FCDaemonIPC sharedIPC] hasRecentReadApprovalForPID:conn.processIdentifier]) {
                return YES;
            }
            return ((BOOL (*)(id, SEL))origIMP)(self, sel);
        });
    } else if (paramCount == 1) {
        newIMP = imp_implementationWithBlock(^BOOL(id self, uintptr_t a0) {
            NSXPCConnection *conn = [NSXPCConnection currentConnection];
            if (conn && [FCConfigStore sharedStore].bypassIOS16NativeAlert &&
                [[FCDaemonIPC sharedIPC] hasRecentReadApprovalForPID:conn.processIdentifier]) {
                return YES;
            }
            return ((BOOL (*)(id, SEL, uintptr_t))origIMP)(self, sel, a0);
        });
    } else if (paramCount == 2) {
        newIMP = imp_implementationWithBlock(^BOOL(id self, uintptr_t a0, uintptr_t a1) {
            NSXPCConnection *conn = [NSXPCConnection currentConnection];
            if (conn && [FCConfigStore sharedStore].bypassIOS16NativeAlert &&
                [[FCDaemonIPC sharedIPC] hasRecentReadApprovalForPID:conn.processIdentifier]) {
                return YES;
            }
            return ((BOOL (*)(id, SEL, uintptr_t, uintptr_t))origIMP)(self, sel, a0, a1);
        });
    } else if (paramCount == 3) {
        newIMP = imp_implementationWithBlock(^BOOL(id self, uintptr_t a0, uintptr_t a1, uintptr_t a2) {
            NSXPCConnection *conn = [NSXPCConnection currentConnection];
            if (conn && [FCConfigStore sharedStore].bypassIOS16NativeAlert &&
                [[FCDaemonIPC sharedIPC] hasRecentReadApprovalForPID:conn.processIdentifier]) {
                return YES;
            }
            return ((BOOL (*)(id, SEL, uintptr_t, uintptr_t, uintptr_t))origIMP)(self, sel, a0, a1, a2);
        });
    }

    if (newIMP) {
        MSHookMessageEx(cls, sel, newIMP, &origIMP);
    }
}

static void FCHookPasteboardServerClass(Class rootCls) {
    if (!rootCls || ![FCConfigStore sharedStore].enabled) return;
    dispatch_sync(FCHookRegistryQueue(), ^{
        NSUInteger previousHookCount = FCRetainedHookMetadata().count;
        Class cls = rootCls;
        while (cls && cls != [NSObject class]) {
            NSString *className = NSStringFromClass(cls);
            if ([FCHookedClasses() containsObject:className]) {
                cls = class_getSuperclass(cls);
                continue;
            }
            [FCHookedClasses() addObject:className];

            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(cls, &methodCount);
            for (unsigned int i = 0; i < methodCount; i++) {
                Method m = methods[i];
                SEL sel = method_getName(m);
                NSString *selName = NSStringFromSelector(sel);

                // Check iOS 16 optional native auth dedup hooks
                FCHookIOS16NativeAuthMethodIfPresent(cls, m, selName);

                FCHookKind kind = FCHookKindReadItem;
                if (!FCMatchPasteboardSelector(selName, &kind)) {
                    continue;
                }

                // Verify return type is void and argument count is supported (1..9)
                char *retType = method_copyReturnType(m);
                BOOL isVoid = (retType && retType[0] == 'v');
                if (retType) free(retType);
                if (!isVoid) continue;

                unsigned int totalArgs = method_getNumberOfArguments(m);
                if (totalArgs < 3 || (totalArgs - 2) > FCMaxHookArgs) continue;

                NSUInteger paramCount = totalArgs - 2;
                BOOL allSafe = YES;
                uint32_t objMask = 0;
                for (NSUInteger p = 0; p < paramCount; p++) {
                    char *argType = method_copyArgumentType(m, (unsigned int)(p + 2));
                    if (!FCIsSafeArm64WordType(argType)) {
                        allSafe = NO;
                    }
                    if (FCIsObjectArgType(argType)) {
                        objMask |= (1U << p);
                    }
                    if (argType) free(argType);
                    if (!allSafe) break;
                }
                if (!allSafe) continue;

                // Map selector components to parameter slots dynamically
                NSArray<NSString *> *parts = [selName componentsSeparatedByString:@":"];
                FCHookMetadata *meta = [[FCHookMetadata alloc] init];
                meta.kind = kind;
                meta.selector = sel;
                meta.argCount = paramCount;
                meta.objectArgMask = objMask;
                meta.nameArgIdx       = -1;
                meta.uuidArgIdx       = -1;
                meta.itemIndexArgIdx  = -1;
                meta.authMsgArgIdx    = -1;
                meta.typeIdArgIdx     = -1;
                meta.needValuesArgIdx = -1;
                meta.collectionArgIdx = -1;
                meta.completionArgIdx = -1;

                if (kind == FCHookKindSavePasteboard) {
                    meta.collectionArgIdx = 0;
                } else {
                    meta.nameArgIdx = 0;
                }

                for (NSUInteger idx = 0; idx < paramCount && idx < parts.count; idx++) {
                    NSString *part = parts[idx];
                    if ([part isEqualToString:@"UUID"]) {
                        meta.uuidArgIdx = (NSInteger)idx;
                    } else if ([part isEqualToString:@"itemIndex"]) {
                        meta.itemIndexArgIdx = (NSInteger)idx;
                    } else if ([part isEqualToString:@"authenticationMessage"]) {
                        meta.authMsgArgIdx = (NSInteger)idx;
                    } else if ([part isEqualToString:@"typeIdentifier"]) {
                        meta.typeIdArgIdx = (NSInteger)idx;
                    } else if ([part isEqualToString:@"needValues"]) {
                        meta.needValuesArgIdx = (NSInteger)idx;
                    } else if ([part.lowercaseString containsString:@"completionblock"]) {
                        meta.completionArgIdx = (NSInteger)idx;
                    }
                }
                // Fallback: trailing object param is completionBlock
                if (meta.completionArgIdx < 0 && (objMask & (1U << (paramCount - 1)))) {
                    meta.completionArgIdx = (NSInteger)(paramCount - 1);
                }

                IMP newIMP = FCCreateTrampolineIMP(meta);
                if (newIMP) {
                    IMP orig = NULL;
                    MSHookMessageEx(cls, sel, newIMP, &orig);
                    meta.origIMP = orig;
                    [FCRetainedHookMetadata() addObject:meta];
                    NSLog(@"[FuckClip] Hooked -[%@ %@] (kind=%ld, args=%lu)", className, selName, (long)kind, (unsigned long)paramCount);
                }
            }
            if (methods) free(methods);
            cls = class_getSuperclass(cls);
        }
        NSUInteger hookCount = FCRetainedHookMetadata().count;
        if (hookCount != previousHookCount) [[FCDaemonIPC sharedIPC] setInstalledHookCount:hookCount];
    });
}

static BOOL FCClassImplementsPasteboardServer(Class cls) {
    if (!cls) return NO;
    Protocol *proto = objc_getProtocol("PBClientToServerProtocol");
    if (proto && class_conformsToProtocol(cls, proto)) {
        return YES;
    }
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL matched = NO;
    for (unsigned int i = 0; i < count; i++) {
        NSString *name = NSStringFromSelector(method_getName(methods[i]));
        if ([name hasPrefix:@"savePasteboard:"] || [name hasPrefix:@"requestItemFromPasteboardWithName:"]) {
            matched = YES;
            break;
        }
    }
    if (methods) free(methods);
    return matched;
}

/** 纯扫描实际加载的服务类及其父类链上的安全方法，关闭功能时不安装 Hook。 */
static FCDaemonProbeStatus FCScanPasteboardCapabilities(void) {
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    BOOL read = NO, write = NO;
    for (unsigned int index = 0; index < count; index++) {
        Class cls = classes[index];
        const char *name = class_getName(cls);
        if (!name || strncmp(name, "PB", 2) || strcmp(name, "PBServerConnection") == 0
            || !FCClassImplementsPasteboardServer(cls)) continue;
        for (Class scanCls = cls; scanCls && scanCls != [NSObject class]; scanCls = class_getSuperclass(scanCls)) {
            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(scanCls, &methodCount);
            for (unsigned int methodIndex = 0; methodIndex < methodCount; methodIndex++) {
                Method method = methods[methodIndex];
                FCHookKind kind;
                if (!FCMatchPasteboardSelector(NSStringFromSelector(method_getName(method)), &kind)
                    || !FIMethodHasWordArguments(method, FCMaxHookArgs)) continue;
                read |= kind == FCHookKindReadItem;
                write |= kind == FCHookKindSavePasteboard;
            }
            free(methods);
        }
    }
    free(classes);
    return (read ? FCDaemonProbeReadsSupported : 0) | (write ? FCDaemonProbeWritesSupported : 0);
}

static void FCScanAndHookLoadedPasteboardServers(void) {
    unsigned int classCount = 0;
    Class *classes = objc_copyClassList(&classCount);
    if (!classes) return;

    for (unsigned int i = 0; i < classCount; i++) {
        Class cls = classes[i];
        const char *name = class_getName(cls);
        if (!name || strncmp(name, "PB", 2) != 0) {
            continue;
        }
        // Skip client-side proxy classes in Pasteboard.framework
        if (strcmp(name, "PBServerConnection") == 0) {
            continue;
        }
        if (FCClassImplementsPasteboardServer(cls)) {
            FCHookPasteboardServerClass(cls);
        }
    }
    free(classes);
}

#pragma mark - NSXPCConnection Hooks (Current Connection Restoration + Lazy Server Discovery)

%hook NSXPCConnection

+ (NSXPCConnection *)currentConnection {
    NSXPCConnection *restored = [NSThread currentThread].threadDictionary[FCOverrideXPCConnectionKey];
    if (restored) return restored;
    return %orig;
}

- (void)setExportedObject:(id)exportedObject {
    %orig;
    if (exportedObject && [FCConfigStore sharedStore].enabled) {
        Class cls = [exportedObject class];
        if (FCClassImplementsPasteboardServer(cls)) {
            FCHookPasteboardServerClass(cls);
        }
    }
}

%end

#pragma mark - Constructor

%ctor {
    @autoreleasepool {
        NSDictionary *feature = FIClipboardFeature();
        if (!FIFeatureSupportsMajorVersion(feature, NSProcessInfo.processInfo.operatingSystemVersion.majorVersion)) return;
        FCConfigStore *store = [FCConfigStore sharedStore];
        [[FCDaemonIPC sharedIPC] setCapabilityProvider:^{ return FCScanPasteboardCapabilities(); }];
        if (!store.enabled) return;
        Method current = class_getClassMethod(NSXPCConnection.class, @selector(currentConnection));
        Method exported = class_getInstanceMethod(NSXPCConnection.class, @selector(setExportedObject:));
        char *type = current ? method_copyReturnType(current) : NULL;
        BOOL valid = type && type[0] == '@' && method_getNumberOfArguments(current) == 2;
        free(type);
        if (!valid || !FIMethodHasWordArguments(exported, 1)) return;
        %init;
        FCScanAndHookLoadedPasteboardServers();
    }
}
