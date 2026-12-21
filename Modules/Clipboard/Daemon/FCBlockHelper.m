// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCBlockHelper.h"
#import "../Shared/FCCompatibility.h"

// Standard Apple clang Block ABI layout (stable across arm64 / arm64e iOS 12-18+)
enum {
    FC_BLOCK_HAS_COPY_DISPOSE = (1 << 25),
    FC_BLOCK_HAS_SIGNATURE    = (1 << 30),
};

struct FCBlockDescriptor1 {
    unsigned long int reserved;
    unsigned long int size;
};

struct FCBlockDescriptor2 {
    void (*copy)(void *dst, const void *src);
    void (*dispose)(const void *);
};

struct FCBlockDescriptor3 {
    const char *signature;
    const char *layout;
};

struct FCBlockLayout {
    void *isa;
    volatile int32_t flags;
    int32_t reserved;
    void (*invoke)(void *, ...);
    struct FCBlockDescriptor1 *descriptor;
};

static const char *FCBlockGetSignatureString(id block) {
    if (!block) return NULL;
    struct FCBlockLayout *layout = (__bridge struct FCBlockLayout *)block;
    if (!(layout->flags & FC_BLOCK_HAS_SIGNATURE)) {
        return NULL;
    }
    uint8_t *desc = (uint8_t *)layout->descriptor;
    if (!desc) return NULL;
    desc += sizeof(struct FCBlockDescriptor1);
    if (layout->flags & FC_BLOCK_HAS_COPY_DISPOSE) {
        desc += sizeof(struct FCBlockDescriptor2);
    }
    struct FCBlockDescriptor3 *desc3 = (struct FCBlockDescriptor3 *)desc;
    return desc3->signature;
}

@implementation FCBlockHelper

+ (nullable NSMethodSignature *)signatureForBlock:(id)block {
    const char *sigStr = FCBlockGetSignatureString(block);
    if (!sigStr || sigStr[0] == '\0') {
        return nil;
    }
    @try {
        return [NSMethodSignature signatureWithObjCTypes:sigStr];
    } @catch (NSException *ex) {
        static dispatch_once_t logOnce;
        FCLogCompatibilityException(ex, @"解析 Block 签名", &logOnce);
        return nil;
    }
}

+ (NSError *)deniedErrorWithDescription:(NSString *)description {
    // PBErrorDomain code 11 matches iOS Pasteboard "not authorized" semantics cleanly.
    return [NSError errorWithDomain:@"PBErrorDomain"
                               code:11
                           userInfo:@{
                               NSLocalizedDescriptionKey: description ?: @"Clipboard access blocked by FuckClip",
                           }];
}

+ (void)invokeDeniedCompletionBlock:(nullable id)completionBlock
                       fallbackKind:(FCBlockFallbackKind)kind
                        description:(NSString *)description {
    if (!completionBlock) return;
    NSError *err = [self deniedErrorWithDescription:description];

    NSMethodSignature *sig = [self signatureForBlock:completionBlock];
    if (sig && sig.numberOfArguments >= 2) {
        @try {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            inv.target = completionBlock;

            // Find the last object parameter (index >= 1, since index 0 is the block itself).
            // In Apple's Pasteboard XPC protocol, NSError * is always the trailing object parameter.
            NSUInteger argCount = sig.numberOfArguments;
            NSInteger errorArgIndex = -1;
            for (NSUInteger i = argCount - 1; i >= 1; i--) {
                const char *type = [sig getArgumentTypeAtIndex:i];
                if (type && type[0] == '@') {
                    errorArgIndex = (NSInteger)i;
                    break;
                }
            }

            for (NSUInteger i = 1; i < argCount; i++) {
                const char *type = [sig getArgumentTypeAtIndex:i];
                if (!type) continue;
                if ((NSInteger)i == errorArgIndex) {
                    id errObj = err;
                    [inv setArgument:&errObj atIndex:i];
                } else if (type[0] == '@') {
                    id nilObj = nil;
                    [inv setArgument:&nilObj atIndex:i];
                } else {
                    // Zero-initialize any scalar (BOOL, NSInteger, NSUInteger, etc.)
                    uint64_t zero = 0;
                    [inv setArgument:&zero atIndex:i];
                }
            }

            [inv invoke];
            return;
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"调用拒绝回调，继续使用类型回退", &logOnce);
            // Fall through to typed fallback below
        }
    }

    // Typed fallback if block has no runtime signature
    switch (kind) {
        case FCBlockFallbackReadItem: {
            void (^blk)(id, id, NSError *) = completionBlock;
            blk(nil, nil, err);
            break;
        }
        case FCBlockFallbackDetectPatterns: {
            void (^blk)(id, NSError *) = completionBlock;
            blk(nil, err);
            break;
        }
        case FCBlockFallbackSavePasteboard: {
            void (^blk)(NSUInteger, NSInteger, NSError *) = completionBlock;
            blk(0, 0, err);
            break;
        }
        case FCBlockFallbackDeletePasteboard: {
            void (^blk)(NSInteger, NSError *) = completionBlock;
            blk(0, err);
            break;
        }
        case FCBlockFallbackGetPasteboard: {
            void (^blk)(id, NSError *) = completionBlock;
            blk(nil, err);
            break;
        }
    }
}

+ (void)invokeEmptyCollectionCompletionBlock:(nullable id)completionBlock
                             emptyCollection:(nullable id)emptyCollection {
    if (!completionBlock) return;
    if (!emptyCollection) {
        [self invokeDeniedCompletionBlock:completionBlock
                             fallbackKind:FCBlockFallbackGetPasteboard
                              description:@"Clipboard read blocked by FuckClip"];
        return;
    }

    NSMethodSignature *sig = [self signatureForBlock:completionBlock];
    if (sig && sig.numberOfArguments >= 2) {
        @try {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            inv.target = completionBlock;
            NSUInteger argCount = sig.numberOfArguments;
            BOOL placedCollection = NO;
            for (NSUInteger i = 1; i < argCount; i++) {
                const char *type = [sig getArgumentTypeAtIndex:i];
                if (!type) continue;
                if (type[0] == '@' && !placedCollection) {
                    id col = emptyCollection;
                    [inv setArgument:&col atIndex:i];
                    placedCollection = YES;
                } else if (type[0] == '@') {
                    id nilObj = nil;
                    [inv setArgument:&nilObj atIndex:i];
                } else {
                    uint64_t zero = 0;
                    [inv setArgument:&zero atIndex:i];
                }
            }
            [inv invoke];
            return;
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"调用空集合回调，继续使用类型回退", &logOnce);
            // Fall through
        }
    }

    void (^blk)(id, NSError *) = completionBlock;
    blk(emptyCollection, nil);
}

@end
