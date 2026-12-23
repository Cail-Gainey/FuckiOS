// 文本预览只改变显示内容，不修改剪贴板数据；使用完整字符簇避免切断 emoji。
#pragma once
#import <Foundation/Foundation.h>

/** 保留最多 100 个组合字符，超出时追加省略号。 */
static inline NSString *FCTruncatedTextPreview(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length == 0) return nil;
    NSMutableString *output = [NSMutableString string];
    __block NSUInteger count = 0;
    __block BOOL truncated = NO;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
        options:NSStringEnumerationByComposedCharacterSequences | NSStringEnumerationSubstringNotRequired
        usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
            // 单个异常长的组合字符也不能无限扩大弹窗载荷。
            if (count == 100 || output.length + range.length > 4096) { truncated = YES; *stop = YES; return; }
            [output appendString:[text substringWithRange:range]];
            count++;
        }];
    if (truncated) [output appendString:@"…"];
    return output;
}

/** 有界解码文本前缀，超大文本仍可预览；忽略末尾不完整的编码序列。 */
static inline NSString *FCTextPreviewFromData(NSData *data, NSString *type) {
    if (![data isKindOfClass:NSData.class] || data.length == 0) return nil;
    NSUInteger length = MIN(data.length, (NSUInteger)16384);
    BOOL utf16 = [type.lowercaseString containsString:@"utf16"];
    NSStringEncoding encoding = utf16 ? NSUTF16StringEncoding : NSUTF8StringEncoding;
    if (utf16) length -= length % 2;
    NSString *text = nil;
    for (NSUInteger dropped = 0; dropped <= 4 && dropped < length; dropped += utf16 ? 2 : 1) {
        text = [[NSString alloc] initWithBytes:data.bytes length:length - dropped encoding:encoding];
        if (text) break;
    }
    // 字节上限可能落在组合字符中间，丢弃末尾整个字符簇以保持字符完整。
    if (data.length > length && text.length) {
        NSRange finalCharacter = [text rangeOfComposedCharacterSequenceAtIndex:text.length - 1];
        text = [text substringToIndex:finalCharacter.location];
    }
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *preview = FCTruncatedTextPreview(text);
    if (data.length > length && preview.length && ![preview hasSuffix:@"…"]) preview = [preview stringByAppendingString:@"…"];
    return preview;
}

@protocol FCInlineTextRepresentation <NSObject>
@property (nonatomic, readonly) NSData *data;
@property (nonatomic, readonly) NSString *typeIdentifier;
@end
@protocol FCInlineTextItem <NSObject>
- (id)representationConformingToType:(NSString *)type;
- (id)copyWithDoNothingRepresentations;
@property (nonatomic, readonly) id localObject;
@property (nonatomic, readonly) NSData *itemQueue_primaryData;
@property (nonatomic, readonly) NSArray *availableTypes;
@property (nonatomic, readonly) NSArray *representations;
@end
@protocol FCInlineTextCollection <NSObject>
@property (nonatomic, readonly) NSArray *items;
@end

/** 只读取指定项目已经持有的文本表示，不主动请求远端数据提供者。 */
static inline NSString *FCInlinePreviewFromCollection(id collection, NSUInteger itemIndex) {
    if (![collection respondsToSelector:@selector(items)]) return nil;
    id items = [(id<FCInlineTextCollection>)collection items];
    if (![items isKindOfClass:NSArray.class] || itemIndex >= [items count]) return nil;
    id item = items[itemIndex];
    // 先读取原项目已持有的文本；无加载器副本可能不包含原项目的内存数据。
    if ([item respondsToSelector:@selector(localObject)]) {
        id object = [(id<FCInlineTextItem>)item localObject];
        NSString *text = nil;
        if ([object isKindOfClass:NSString.class]) text = object;
        else if ([object isKindOfClass:NSAttributedString.class]) text = [object string];
        else if ([object isKindOfClass:NSURL.class]) text = [object absoluteString];
        NSString *preview = FCTruncatedTextPreview(text);
        if (preview.length) return preview;
    }
    if ([item respondsToSelector:@selector(itemQueue_primaryData)] && [item respondsToSelector:@selector(availableTypes)]) {
        id types = [(id<FCInlineTextItem>)item availableTypes];
        if ([types isKindOfClass:NSArray.class]) {
            for (id type in types) {
                if (![type isKindOfClass:NSString.class]) continue;
                NSString *lowerType = [type lowercaseString];
                if ([lowerType containsString:@"plain-text"] || [lowerType isEqualToString:@"public.text"] || [lowerType isEqualToString:@"public.url"]) {
                    NSString *preview = FCTextPreviewFromData([(id<FCInlineTextItem>)item itemQueue_primaryData], type);
                    if (preview.length) return preview;
                }
            }
        }
    }
    // 只检查已存在的表示和数据，不调用 loadRepresentation/loadData 等加载器。
    if ([item respondsToSelector:@selector(representations)]) {
        id representations = [(id<FCInlineTextItem>)item representations];
        if ([representations isKindOfClass:NSArray.class]) {
            for (id representation in representations) {
                if (![representation respondsToSelector:@selector(typeIdentifier)] || ![representation respondsToSelector:@selector(data)]) continue;
                id type = [(id<FCInlineTextRepresentation>)representation typeIdentifier];
                if (![type isKindOfClass:NSString.class]) continue;
                NSString *lowerType = [type lowercaseString];
                if (![lowerType containsString:@"plain-text"] && ![lowerType isEqualToString:@"public.text"] && ![lowerType isEqualToString:@"public.url"]) continue;
                NSString *preview = FCTextPreviewFromData([(id<FCInlineTextRepresentation>)representation data], type);
                if (preview.length) return preview;
            }
        }
    }
    // 原项目没有可用文本时，才使用无加载器副本做兼容回退。
    if ([item respondsToSelector:@selector(copyWithDoNothingRepresentations)]) {
        id copy = [(id<FCInlineTextItem>)item copyWithDoNothingRepresentations];
        if (copy) item = copy;
    }
    if (![item respondsToSelector:@selector(representationConformingToType:)]) return nil;
    for (NSString *type in @[@"public.utf8-plain-text", @"public.utf16-plain-text", @"public.plain-text", @"public.url"]) {
        id representation = [(id<FCInlineTextItem>)item representationConformingToType:type];
        if (![representation respondsToSelector:@selector(data)]) continue;
        NSString *preview = FCTextPreviewFromData([(id<FCInlineTextRepresentation>)representation data], type);
        if (preview.length) return preview;
    }
    return nil;
}
