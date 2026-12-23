// 验证系统边界、模块排除、完整字符截断与请求 UUID 快照匹配。
#import <Foundation/Foundation.h>
#import "../Common/FIFeatureCatalog.h"
#import "../Common/FICompatibility.h"
#import "../Modules/Clipboard/Daemon/FCPasteboardSnapshot.h"

@interface FITestRepresentation : NSObject
@property (nonatomic, strong) NSData *data;
@end
@implementation FITestRepresentation
@end
@interface FITestItem : NSObject
@property (nonatomic, strong) FITestRepresentation *representation;
@property (nonatomic, strong) id localObject;
@property (nonatomic, strong) NSData *itemQueue_primaryData;
@property (nonatomic, strong) NSArray *availableTypes;
- (id)representationConformingToType:(NSString *)type;
@end
@implementation FITestItem
- (id)representationConformingToType:(NSString *)type { return self.representation; }
@end
@interface FITestCollection : NSObject
@property (nonatomic, strong) NSUUID *UUID;
@property (nonatomic, strong) NSArray *items;
@end
@implementation FITestCollection
@end
/** 模型替身保持真实串行队列接口，用于执行生产快照查询与超时分支。 */
@interface PBPasteboardModel : NSObject
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, copy) NSDictionary *workQueue_pasteboardCache;
+ (instancetype)sharedModel;
@end
@implementation PBPasteboardModel
+ (instancetype)sharedModel {
    static PBPasteboardModel *model;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        model = [self new];
        model.workQueue = dispatch_queue_create("fuckios.tests.model", DISPATCH_QUEUE_SERIAL);
        model.workQueue_pasteboardCache = @{};
    });
    return model;
}
@end
@interface FITestMethodShapes : NSObject
- (void)safe:(id)object count:(NSUInteger)count;
- (oneway void)onewaySafe:(id)object;
- (void)unsafe:(double)value;
- (id)wrongReturn:(id)object;
@end
@implementation FITestMethodShapes
- (void)safe:(id)object count:(NSUInteger)count {}
- (oneway void)onewaySafe:(id)object {}
- (void)unsafe:(double)value {}
- (id)wrongReturn:(id)object { return object; }
@end

/** 断言失败立即终止，防止 CI 将错误的预览行为视为通过。 */
static void FICheck(BOOL valid, NSString *message) {
    if (!valid) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}

int main(void) {
    @autoreleasepool {
        NSDictionary *feature = FIClipboardFeature();
        FICheck(!FIFeatureSupportsMajorVersion(feature, 14) && FIFeatureSupportsMajorVersion(feature, 15)
            && FIFeatureSupportsMajorVersion(feature, 16) && !FIFeatureSupportsMajorVersion(feature, 17), @"Clipboard system boundaries");
        NSDictionary *appJump = FIAppJumpFeature();
        FICheck(!FIFeatureSupportsMajorVersion(appJump, 14) && FIFeatureSupportsMajorVersion(appJump, 15)
            && FIFeatureSupportsMajorVersion(appJump, 16) && !FIFeatureSupportsMajorVersion(appJump, 17), @"AppJump system boundaries");
        NSDictionary *notiFilter = FINotiFilterFeature();
        FICheck(!FIFeatureSupportsMajorVersion(notiFilter, 14) && FIFeatureSupportsMajorVersion(notiFilter, 15)
            && FIFeatureSupportsMajorVersion(notiFilter, 16) && !FIFeatureSupportsMajorVersion(notiFilter, 17), @"NotiFilter system boundaries");
        FICheck(FIBuiltFeatures().count == (NSUInteger)(FI_HAS_CLIPBOARD + FI_HAS_APPJUMP + FI_HAS_NOTIFILTER + FI_HAS_ADFILTER + FI_HAS_DYNAMIC), @"Excluded modules disappear from feature catalog");
        FICheck(!FIFeatureSupportsMajorVersion(FIDynamicFeature(), 15) && FIFeatureSupportsMajorVersion(FIDynamicFeature(), 16)
            && !FIFeatureSupportsMajorVersion(FIDynamicFeature(), 17), @"Dynamic Island declared system boundaries");
        FICheck(FIFeatureSupportsMajorVersion(FIAdFilterFeature(), 15) && FIFeatureSupportsMajorVersion(FIAdFilterFeature(), 16)
            && !FIFeatureSupportsMajorVersion(FIAdFilterFeature(), 17), @"AdFilter declared system boundaries");
        FICheck(FIMethodHasWordArguments(class_getInstanceMethod(FITestMethodShapes.class, @selector(safe:count:)), 9), @"Safe hook shape");
        FICheck(FIMethodHasWordArguments(class_getInstanceMethod(FITestMethodShapes.class, @selector(onewaySafe:)), 9), @"Oneway void hook shape");
        FICheck(!FIMethodHasWordArguments(class_getInstanceMethod(FITestMethodShapes.class, @selector(unsafe:)), 9)
            && !FIMethodHasWordArguments(class_getInstanceMethod(FITestMethodShapes.class, @selector(wrongReturn:)), 9)
            && !FIMethodHasWordArguments(NULL, 9), @"Unknown and incompatible hook shapes rejected");
        NSString *family = @"👨‍👩‍👧‍👦";
        NSMutableString *text = [NSMutableString string];
        for (NSUInteger index = 0; index < 101; index++) [text appendString:family];
        NSString *preview = FCTruncatedTextPreview(text);
        NSMutableString *expected = [NSMutableString string];
        for (NSUInteger index = 0; index < 100; index++) [expected appendString:family];
        [expected appendString:@"…"];
        FICheck([preview isEqualToString:expected], @"Composed emoji remain intact");
        NSMutableString *largeCluster = [NSMutableString stringWithString:@"a"];
        for (NSUInteger index = 0; index < 10000; index++) [largeCluster appendString:@"\u0301"];
        FICheck([FCTruncatedTextPreview(largeCluster) isEqualToString:@"…"], @"Oversized single character cannot expand the prompt payload");
        FICheck([FCTruncatedTextPreview(@"读取\n中文") isEqualToString:@"读取\n中文"], @"Short multiline text retained");
        NSMutableString *longText = [NSMutableString string];
        for (NSUInteger index = 0; index < 10000; index++) [longText appendString:@"文"];
        NSData *data = [longText dataUsingEncoding:NSUTF8StringEncoding];
        FICheck([FCTextPreviewFromData(data, @"public.utf8-plain-text") hasSuffix:@"…"], @"Oversized text yields a prefix");
        FICheck([FCTextPreviewFromData([family dataUsingEncoding:NSUTF16StringEncoding], @"public.utf16-plain-text") isEqualToString:family], @"UTF16 preview");
        FICheck([data isEqualToData:[longText dataUsingEncoding:NSUTF8StringEncoding]], @"Display clipping preserves original data");
        FITestRepresentation *representation = [FITestRepresentation new];
        representation.data = [@"本次剪贴板文本" dataUsingEncoding:NSUTF8StringEncoding];
        FITestItem *item = [FITestItem new]; item.representation = representation;
        FITestCollection *collection = [FITestCollection new]; collection.UUID = NSUUID.UUID; collection.items = @[item];
        NSDictionary *cache = @{@"general": collection};
        FICheck([FCPreviewForSnapshotCache(cache, collection.UUID.UUIDString, 0) isEqualToString:@"本次剪贴板文本"], @"Current request snapshot is selected");
        FICheck(!FCPreviewForSnapshotCache(cache, NSUUID.UUID.UUIDString, 0), @"Unrelated clipboard version cannot supply preview");
        FICheck(!FCPreviewForSnapshotCache(cache, collection.UUID.UUIDString, 1) && !FCPreviewForSnapshotCache(@{}, collection.UUID.UUIDString, 0), @"Missing items and snapshots are safe");
        item.representation = nil;
        item.localObject = @"请求内存对象";
        FICheck([FCPreviewForSnapshotCache(cache, collection.UUID.UUIDString, 0) isEqualToString:item.localObject], @"Inline object preview without representation data getter");
        item.localObject = nil;
        item.itemQueue_primaryData = representation.data;
        item.availableTypes = @[@"public.utf8-plain-text"];
        FICheck([FCPreviewForSnapshotCache(cache, collection.UUID.UUIDString, 0) isEqualToString:@"本次剪贴板文本"], @"Stored primary text data supplies current preview");
        PBPasteboardModel *model = PBPasteboardModel.sharedModel;
        model.workQueue_pasteboardCache = cache;
        FICheck([FCPasteboardInlineSnapshot(collection.UUID.UUIDString, 0) isEqualToString:@"本次剪贴板文本"], @"Production snapshot query runs on the model queue");
        dispatch_semaphore_t started = dispatch_semaphore_create(0);
        dispatch_semaphore_t release = dispatch_semaphore_create(0);
        dispatch_async(model.workQueue, ^{
            dispatch_semaphore_signal(started);
            dispatch_semaphore_wait(release, DISPATCH_TIME_FOREVER);
        });
        dispatch_semaphore_wait(started, DISPATCH_TIME_FOREVER);
        CFAbsoluteTime before = CFAbsoluteTimeGetCurrent();
        FICheck(!FCPasteboardInlineSnapshot(collection.UUID.UUIDString, 0), @"Busy model times out without stale preview");
        FICheck(CFAbsoluteTimeGetCurrent() - before < 2.0, @"Preview query has a bounded wait");
        dispatch_semaphore_signal(release);
        dispatch_sync(model.workQueue, ^{});
        puts("PASS: feature boundaries/exclusion, hook signatures, Unicode/large-text preview, request snapshot identity");
    }
    return 0;
}
