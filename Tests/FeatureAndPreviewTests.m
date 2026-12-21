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
@interface FITestMethodShapes : NSObject
- (void)safe:(id)object count:(NSUInteger)count;
- (void)unsafe:(double)value;
- (id)wrongReturn:(id)object;
@end
@implementation FITestMethodShapes
- (void)safe:(id)object count:(NSUInteger)count {}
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
            && FIFeatureSupportsMajorVersion(feature, 16) && !FIFeatureSupportsMajorVersion(feature, 17), @"System boundaries");
        FICheck(FIBuiltFeatures().count == FI_HAS_CLIPBOARD, @"Excluded modules disappear from feature catalog");
        FICheck(FIMethodHasWordArguments(class_getInstanceMethod(FITestMethodShapes.class, @selector(safe:count:)), 9), @"Safe hook shape");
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
        puts("PASS: feature boundaries/exclusion, hook signatures, Unicode/large-text preview, request snapshot identity");
    }
    return 0;
}
