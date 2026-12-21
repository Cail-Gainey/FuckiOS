// 在 pasted 的模型工作队列读取已缓存快照，匹配请求 UUID 后才返回文本。
#pragma once
#import "../Shared/FCTextPreview.h"
#import "../Shared/FCCompatibility.h"

@interface FCPreviewModel : NSObject
+ (instancetype)sharedModel;
@property (nonatomic, readonly) dispatch_queue_t workQueue;
@property (nonatomic, readonly) NSDictionary *workQueue_pasteboardCache;
@end
@protocol FCPreviewCollectionIdentity <NSObject>
- (id)UUID;
- (id)uuid;
@end

/** 从缓存挑选 UUID 一致的项目，不把当前或历史其他剪贴板当作本次请求。 */
static inline NSString *FCPreviewForSnapshotCache(NSDictionary *cache, NSString *uuid, NSUInteger itemIndex) {
    if (![cache isKindOfClass:NSDictionary.class] || uuid.length == 0) return nil;
    for (id collection in cache.allValues) {
        id identity = nil;
        if ([collection respondsToSelector:@selector(UUID)]) identity = [(id<FCPreviewCollectionIdentity>)collection UUID];
        else if ([collection respondsToSelector:@selector(uuid)]) identity = [(id<FCPreviewCollectionIdentity>)collection uuid];
        NSString *identifier = [identity isKindOfClass:NSUUID.class] ? [identity UUIDString] : identity;
        if ([identifier isKindOfClass:NSString.class] && [identifier caseInsensitiveCompare:uuid] == NSOrderedSame) {
            return FCInlinePreviewFromCollection(collection, itemIndex);
        }
    }
    return nil;
}

/** 仅在独立弹窗队列调用；等待最多半秒，模型或内存文本缺失时安全省略预览。 */
static inline NSString *FCPasteboardInlineSnapshot(NSString *uuid, NSUInteger itemIndex) {
    if (uuid.length == 0) return nil;
    Class modelClass = NSClassFromString(@"PBPasteboardModel");
    if (![modelClass respondsToSelector:@selector(sharedModel)]) return nil;
    FCPreviewModel *model = [(id)modelClass sharedModel];
    if (![model respondsToSelector:@selector(workQueue)] || ![model respondsToSelector:@selector(workQueue_pasteboardCache)]) return nil;
    dispatch_queue_t queue = model.workQueue;
    if (!queue) return nil;
    NSObject *gate = [NSObject new];
    __block BOOL finished = NO;
    __block NSString *preview = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    dispatch_async(queue, ^{
        NSString *candidate = nil;
        @try { candidate = FCPreviewForSnapshotCache(model.workQueue_pasteboardCache, uuid, itemIndex); }
        @catch (NSException *exception) {
            static dispatch_once_t once;
            FCLogCompatibilityException(exception, @"读取请求对应的内存快照", &once);
        }
        @synchronized (gate) { if (!finished) preview = candidate; }
        dispatch_semaphore_signal(semaphore);
    });
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2));
    @synchronized (gate) { finished = YES; return preview; }
}
