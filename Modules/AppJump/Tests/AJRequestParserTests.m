// 应用跳转模块回归测试：FrontBoard 载荷解析（URL Scheme、Universal Links、App Store、异常容错）。
#import <Foundation/Foundation.h>
#import "../SpringBoard/AJRequestParser.h"

@interface AJMockProcess : NSObject
@property (nonatomic, copy) NSString *bundleIdentifier;
@end
@implementation AJMockProcess
@end

@interface AJMockOptions : NSObject
@property (nonatomic, copy) NSDictionary *dictionary;
@property (nonatomic, strong) NSURL *url;
@end
@implementation AJMockOptions
@end

@interface AJMockAppLink : NSObject
@property (nonatomic, copy) NSURL *URL;
@end
@implementation AJMockAppLink
@end

@interface AJMockOpenURLAction : NSObject
@property (nonatomic, copy) NSURL *url;
@property (nonatomic, strong) AJMockProcess *workspaceOriginatingProcess;
@end
@implementation AJMockOpenURLAction
@end

/** 模拟 UserActivity.framework 的 UAUserActivityInfo 用于归档反序列化测试。 */
@interface UAUserActivityInfo : NSObject <NSSecureCoding>
@property (nonatomic, copy) NSURL *webpageURL;
@end
@implementation UAUserActivityInfo
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.webpageURL forKey:@"webpageURL"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) {
        _webpageURL = [coder decodeObjectOfClass:NSURL.class forKey:@"webpageURL"];
    }
    return self;
}
@end

@interface AJMockActivityAction : NSObject
@property (nonatomic, copy) NSString *activityType;
@property (nonatomic, copy) NSData *userActivityData;
@end
@implementation AJMockActivityAction
@end

static void AJCheck(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

int main(void) {
    @autoreleasepool {
        AJMockProcess *lsd = [AJMockProcess new]; lsd.bundleIdentifier = @"com.apple.lsd";
        AJMockProcess *xhs = [AJMockProcess new]; xhs.bundleIdentifier = @"com.xingin.discover";

        // 1. 自定义 URL Scheme（__PayloadURL + originalSource 优先于 lsd）
        AJMockOptions *opt1 = [AJMockOptions new];
        opt1.dictionary = @{@"__PayloadURL": [NSURL URLWithString:@"tbopen://m.taobao.com/tbopen/index.html"]};
        AJJumpRequest *r1 = [AJRequestParser parseTargetBundleID:@"com.taobao.taobao4iphone" options:opt1 source:lsd originalSource:xhs];
        AJCheck([r1.sourceBundleID isEqualToString:@"com.xingin.discover"], @"originalSource takes precedence over lsd");
        AJCheck([r1.urlString isEqualToString:@"tbopen://m.taobao.com/tbopen/index.html"], @"Payload URL extracted");
        AJCheck(r1.jumpKind == AJJumpKindURLScheme, @"Classified as URL Scheme");

        // 2. UISOpenURLAction 提供链接与 workspaceOriginatingProcess 回退
        AJMockOpenURLAction *openAct = [AJMockOpenURLAction new];
        openAct.url = [NSURL URLWithString:@"openapp.jdmobile://virtual"];
        openAct.workspaceOriginatingProcess = xhs;
        AJMockOptions *opt2 = [AJMockOptions new];
        opt2.dictionary = @{@"__Actions": [NSSet setWithObject:openAct]};
        AJJumpRequest *r2 = [AJRequestParser parseTargetBundleID:@"com.360buy.jdmobile" options:opt2 source:lsd originalSource:nil];
        AJCheck([r2.sourceBundleID isEqualToString:@"com.xingin.discover"], @"workspaceOriginatingProcess fallback resolves source");
        AJCheck([r2.urlString isEqualToString:@"openapp.jdmobile://virtual"] && r2.jumpKind == AJJumpKindURLScheme, @"UISOpenURLAction parsed");

        // 3. Universal Link via __AppLink4LS
        AJMockAppLink *link = [AJMockAppLink new];
        link.URL = [NSURL URLWithString:@"https://m.taobao.com/item/123"];
        AJMockOptions *opt3 = [AJMockOptions new];
        opt3.dictionary = @{@"__AppLink4LS": link};
        AJJumpRequest *r3 = [AJRequestParser parseTargetBundleID:@"com.taobao.taobao4iphone" options:opt3 source:lsd originalSource:xhs];
        AJCheck([r3.urlString isEqualToString:@"https://m.taobao.com/item/123"] && r3.jumpKind == AJJumpKindUniversalLink, @"LSAppLink Universal Link parsed");

        // 4. Universal Link via UISActivityContinuationAction + UAUserActivityInfo
        UAUserActivityInfo *uaInfo = [UAUserActivityInfo new];
        uaInfo.webpageURL = [NSURL URLWithString:@"https://b23.tv/abc123"];
        NSData *uaData = [NSKeyedArchiver archivedDataWithRootObject:uaInfo requiringSecureCoding:YES error:nil];
        AJMockActivityAction *act4 = [AJMockActivityAction new];
        act4.activityType = NSUserActivityTypeBrowsingWeb;
        act4.userActivityData = uaData;
        AJMockOptions *opt4 = [AJMockOptions new];
        opt4.dictionary = @{@"__Actions": @[act4]};
        AJJumpRequest *r4 = [AJRequestParser parseTargetBundleID:@"tv.danmaku.bilianime" options:opt4 source:lsd originalSource:xhs];
        AJCheck([r4.urlString isEqualToString:@"https://b23.tv/abc123"] && r4.jumpKind == AJJumpKindUniversalLink, @"UISActivityContinuationAction webpageURL parsed");

        // 5. App Store 分类（itms-apps / apps.apple.com / com.apple.AppStore）
        AJMockOptions *opt5 = [AJMockOptions new];
        opt5.dictionary = @{@"__PayloadURL": @"itms-apps://itunes.apple.com/app/id123456"};
        AJJumpRequest *r5 = [AJRequestParser parseTargetBundleID:@"com.apple.AppStore" options:opt5 source:lsd originalSource:xhs];
        AJCheck(r5.jumpKind == AJJumpKindAppStore, @"itms-apps classified as App Store");
        AJCheck([AJRequestParser classifyJumpKindForTargetBundleID:@"com.other" urlString:@"https://apps.apple.com/cn/app/id123" fromUniversalLink:YES] == AJJumpKindAppStore,
                @"apps.apple.com Universal Link classified as App Store");
        AJCheck([AJRequestParser classifyJumpKindForTargetBundleID:@"com.other" urlString:@"https://example.com/商品 详情" fromUniversalLink:NO] == AJJumpKindUniversalLink,
                @"Unencoded Chinese HTTPS link still classified as Universal Link");
        AJCheck([AJRequestParser classifyJumpKindForTargetBundleID:@"com.other" urlString:@"https://apps.apple.com/cn/app/测试应用" fromUniversalLink:NO] == AJJumpKindAppStore,
                @"Unencoded Chinese App Store link still classified as App Store");

        // 6. 无链接直接拉起与畸形输入容错
        AJMockOptions *opt6 = [AJMockOptions new];
        opt6.dictionary = @{@"__LaunchOrigin": @"com.apple.springboard.homescreen", @"__Actions": @12345};
        AJJumpRequest *r6 = [AJRequestParser parseTargetBundleID:@"com.taobao.taobao4iphone" options:opt6 source:lsd originalSource:xhs];
        AJCheck(r6.jumpKind == AJJumpKindDirectLaunch && r6.urlString == nil && [r6.launchOrigin isEqualToString:@"com.apple.springboard.homescreen"],
                @"Direct launch and malformed __Actions handled safely");

        AJJumpRequest *r7 = [AJRequestParser parseTargetBundleID:nil options:@42 source:@99 originalSource:@77];
        AJCheck(r7.targetBundleID.length == 0 && r7.sourceBundleID.length == 0 && r7.jumpKind == AJJumpKindDirectLaunch,
                @"Unexpected object types never crash parser");

        puts("PASS: AppJump FrontBoard payload parser tests");
    }
    return 0;
}
