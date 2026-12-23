// 验证生产协议与 SDK Hook：一次错误、参数回退、类型拒绝及激励广告保留。
#import "../Runtime/AFBlockingProtocol.h"
#import "../Runtime/AFSDKHooks.h"
#import "../Runtime/AFRuntime.h"
#import "../Shared/AFConfigStore.h"
#import "AFPreferencesShim.h"
#import <objc/runtime.h>

static NSUInteger AFHookCount;
void MSHookMessageEx(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, selector);
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) method_setImplementation(method, replacement);
    AFHookCount++;
}

/** URL loading client 夹具保存错误次数，拒绝伪造成功响应。 */
@interface AFTestClient : NSObject <NSURLProtocolClient>
@property (nonatomic, assign) NSUInteger failures;
@property (nonatomic, strong) NSError *error;
@end
@implementation AFTestClient
- (void)URLProtocol:(NSURLProtocol *)protocol didFailWithError:(NSError *)error { self.failures++; self.error = error; }
- (void)URLProtocol:(NSURLProtocol *)protocol wasRedirectedToRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response { AFCheck(NO, @"No redirect on blocked request"); }
- (void)URLProtocol:(NSURLProtocol *)protocol cachedResponseIsValid:(NSCachedURLResponse *)response { AFCheck(NO, @"No cache response on blocked request"); }
- (void)URLProtocol:(NSURLProtocol *)protocol didReceiveResponse:(NSURLResponse *)response cacheStoragePolicy:(NSURLCacheStoragePolicy)policy { AFCheck(NO, @"No fake successful response"); }
- (void)URLProtocol:(NSURLProtocol *)protocol didLoadData:(NSData *)data { AFCheck(NO, @"No fake successful data"); }
- (void)URLProtocolDidFinishLoading:(NSURLProtocol *)protocol { AFCheck(NO, @"No success after cancelled request"); }
- (void)URLProtocol:(NSURLProtocol *)protocol didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {}
- (void)URLProtocol:(NSURLProtocol *)protocol didCancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {}
@end

/** 正常请求的原协议夹具，使真实 NSURLSession 测试不需要联网。 */
@interface AFSuccessProtocol : NSURLProtocol
@end
@implementation AFSuccessProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return [request.URL.host isEqual:@"content.example.test"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    NSURLResponse *response = [[NSURLResponse alloc] initWithURL:self.request.URL MIMEType:@"text/plain" expectedContentLength:2 textEncodingName:@"utf-8"];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[@"OK" dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

/** SDK 父类夹具验证 inherited load 的原实现不会影响其他类。 */
@interface AFBaseAd : NSObject
@property (nonatomic, strong) id delegate;
@property (nonatomic, assign) NSUInteger loads;
@property (nonatomic, copy) NSArray *arguments;
/** 真实加载的可观察计数。 */
- (void)loadAdData;
@end
@implementation AFBaseAd
- (void)loadAdData { self.loads++; }
@end
/** 已核对零参数 SDK 的继承方法夹具。 */
@interface KSSplashAdView : AFBaseAd
@end
@implementation KSSplashAdView
@end
/** 类型不符的 SDK 夹具，不允许按 void ABI 替换。 */
@interface KSInterstitialAd : NSObject
@property (nonatomic, strong) id delegate;
@property (nonatomic, assign) NSUInteger loads;
/** 模拟不匹配的浮点返回签名。 */
- (double)loadAdData;
@end
@implementation KSInterstitialAd
- (double)loadAdData { self.loads++; return 2.5; }
@end
/** 腾讯三参数夹具验证回退保留全部参数。 */
@interface GDTSplashAd : AFBaseAd
/** 模拟已核对的加载与展示方法。 */
- (void)loadAdAndShowInWindow:(id)window withBottomView:(id)bottom skipView:(id)skip;
@end
@implementation GDTSplashAd
- (void)loadAdAndShowInWindow:(id)window withBottomView:(id)bottom skipView:(id)skip { self.loads++; self.arguments = @[window, bottom, skip]; }
@end
/** 百度加载夹具支持特殊的三个对象失败回调。 */
@interface BaiduMobAdSplash : AFBaseAd
/** 模拟公开 load 方法。 */
- (void)load;
@end
@implementation BaiduMobAdSplash
- (void)load { self.loads++; }
@end
/** 穿山甲 NSError 子类夹具验证真实错误类型。 */
@interface BUAdError : NSError
@property (nonatomic, assign) NSInteger errorCode;
@end
@implementation BUAdError
@end
/** 穿山甲新式开屏夹具。 */
@interface BUSplashAd : AFBaseAd
@end
@implementation BUSplashAd
@end
/** MAX 原生错误类型夹具，不允许用 NSError 冒充。 */
@interface MAError : NSObject
@property (nonatomic, strong) NSError *underlying;
@end
@implementation MAError
@end
/** MAX 公开错误工厂夹具。 */
@interface MAAdapterError : MAError
/** 从标准错误创建 MAError 的公开子类。 */
+ (instancetype)errorWithNSError:(NSError *)error;
@end
@implementation MAAdapterError
+ (instancetype)errorWithNSError:(NSError *)error { MAAdapterError *result = [self new]; result.underlying = error; return result; }
@end
/** MAX 插屏夹具。 */
@interface MAInterstitialAd : AFBaseAd
@property (nonatomic, copy) NSString *adUnitIdentifier;
/** 模拟 MAX 加载方法。 */
- (void)loadAd;
@end
@implementation MAInterstitialAd
- (void)loadAd { self.loads++; }
@end
static NSUInteger AFGoogleOriginalLoads;
/** Google 静态加载夹具验证 nil 回调回退。 */
@interface GADAppOpenAd : NSObject
/** 模拟新式开屏加载。 */
+ (void)loadWithAdUnitID:(id)unit request:(id)request completionHandler:(void (^)(id, NSError *))completion;
/** 模拟旧式带方向的开屏加载。 */
+ (void)loadWithAdUnitID:(id)unit request:(id)request orientation:(NSInteger)orientation completionHandler:(void (^)(id, NSError *))completion;
@end
@implementation GADAppOpenAd
+ (void)loadWithAdUnitID:(id)unit request:(id)request completionHandler:(void (^)(id, NSError *))completion { AFGoogleOriginalLoads++; }
+ (void)loadWithAdUnitID:(id)unit request:(id)request orientation:(NSInteger)orientation completionHandler:(void (^)(id, NSError *))completion { AFGoogleOriginalLoads++; }
@end
/** 激励广告夹具必须保留原加载。 */
@interface MARewardedAd : AFBaseAd
/** 模拟激励加载。 */
- (void)loadAd;
@end
@implementation MARewardedAd
- (void)loadAd { self.loads++; }
@end
/** Unity placement 类型不明，必须保留原实现。 */
@interface UnityAds : NSObject
/** 模拟 placement 加载。 */
+ (void)load:(NSString *)placement loadDelegate:(id)delegate;
@end
static NSUInteger AFUnityLoads;
@implementation UnityAds
+ (void)load:(NSString *)placement loadDelegate:(id)delegate { AFUnityLoads++; }
@end

/** SDK 回调夹具覆盖各厂商参数类型与错误对象。 */
@interface AFSDKDelegate : NSObject
@property (nonatomic, assign) NSUInteger failures;
/** 快手失败回调。 */
- (void)ksad_splashAd:(id)ad didFailWithError:(NSError *)error;
/** 腾讯失败回调。 */
- (void)splashAdFailToPresent:(id)ad withError:(NSError *)error;
/** 百度失败回调。 */
- (void)splashAdLoadFailCode:(NSString *)code message:(NSString *)message splashAd:(id)ad;
/** 穿山甲失败回调。 */
- (void)splashAdLoadFail:(id)ad error:(BUAdError *)error;
/** MAX 失败回调。 */
- (void)didFailToLoadAdForAdUnitIdentifier:(NSString *)unit withError:(MAError *)error;
@end
@implementation AFSDKDelegate
- (void)ksad_splashAd:(id)ad didFailWithError:(NSError *)error { AFCheck(NSThread.isMainThread && error.code == NSURLErrorCancelled, @"KS failure on main with cancellation"); self.failures++; }
- (void)splashAdFailToPresent:(id)ad withError:(NSError *)error { AFCheck(error.code == NSURLErrorCancelled, @"GDT error preserved"); self.failures++; }
- (void)splashAdLoadFailCode:(NSString *)code message:(NSString *)message splashAd:(id)ad { AFCheck([code isEqual:@"-999"] && message.length && [ad isKindOfClass:BaiduMobAdSplash.class], @"Baidu three-argument callback"); self.failures++; }
- (void)splashAdLoadFail:(id)ad error:(BUAdError *)error { AFCheck([error isKindOfClass:BUAdError.class] && error.errorCode == 1, @"BU native error class"); self.failures++; }
- (void)didFailToLoadAdForAdUnitIdentifier:(NSString *)unit withError:(MAError *)error { AFCheck([unit isEqual:@"unit"] && [error isKindOfClass:MAError.class] && error.underlying.code == NSURLErrorCancelled, @"MAX native MAError with correct unit"); self.failures++; }
@end

/** 启动边界夹具只提供运行时所需 bundle 属性。 */
@interface AFMockBundle : NSObject
@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, strong) NSURL *bundleURL;
@end
@implementation AFMockBundle
@end

int main(void) {
    @autoreleasepool {
        AFTestReset(); [AFConfigStore.sharedStore updateConfiguration:@{@"enableLogs": @NO}];
        AFMockBundle *bundle = [AFMockBundle new]; bundle.bundleIdentifier = @"test.thirdparty";
        bundle.bundleURL = [NSURL fileURLWithPath:@"/Applications/ThirdParty.app"];
        [AFConfigStore.sharedStore updateConfiguration:@{@"enabled": @NO}];
        AFInitializeForApplication(16, (id)bundle, AFConfigStore.sharedStore);
        AFCheck(AFHookCount == 0, @"Disabled module installs zero hooks");
        [AFConfigStore.sharedStore updateConfiguration:@{@"enabled": @YES}];
        AFInitializeForApplication(14, (id)bundle, AFConfigStore.sharedStore);
        AFInitializeForApplication(17, (id)bundle, AFConfigStore.sharedStore);
        bundle.bundleIdentifier = @"com.apple.springboard";
        AFInitializeForApplication(16, (id)bundle, AFConfigStore.sharedStore);
        bundle.bundleIdentifier = @"test.thirdparty"; bundle.bundleURL = [NSURL fileURLWithPath:@"/Applications/App.app/PlugIns/Extension.appex"];
        AFInitializeForApplication(16, (id)bundle, AFConfigStore.sharedStore);
        AFCheck(AFHookCount == 0, @"Unsupported systems, system processes and extensions install zero hooks");
        AFRuleEngine *rules = [[AFRuleEngine alloc] initWithBlacklist:[NSSet setWithObject:@"ads.example.test"] whitelist:[NSSet set]];
        AFConfigureBlockingProtocol(rules, NO);
        NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:@"https://ads.example.test/path"]];
        AFCheck([AFBlockingProtocol canInitWithRequest:request], @"Protocol handles blocked domain");
        AFCheck(![AFBlockingProtocol canInitWithRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://content.example.test/"]]], @"Normal request bypasses ad protocol");
        AFTestClient *client = [AFTestClient new];
        AFBlockingProtocol *protocol = [[AFBlockingProtocol alloc] initWithRequest:request cachedResponse:nil client:client];
        [protocol startLoading]; [protocol startLoading]; [protocol stopLoading];
        AFCheck(client.failures == 1 && client.error.code == NSURLErrorCancelled, @"Blocked request reports cancellation exactly once");
        AFTestClient *cancelledClient = [AFTestClient new];
        protocol = [[AFBlockingProtocol alloc] initWithRequest:request cachedResponse:nil client:cancelledClient];
        [protocol stopLoading]; [protocol startLoading]; AFCheck(cancelledClient.failures == 0, @"Cancelled protocol does not callback later");

        AFCheck(AFNetworkAPIsAvailable() && AFInstallNetworkHooks(), @"Production network hook installation succeeds");
        NSUInteger networkCount = AFHookCount;
        AFCheck(AFInstallNetworkHooks() && AFHookCount == networkCount, @"Network installation idempotent");
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.protocolClasses = @[AFSuccessProtocol.class];
        AFCheck([config.protocolClasses containsObject:AFBlockingProtocol.class] && [config.protocolClasses containsObject:AFSuccessProtocol.class], @"Original custom protocol preserved");
        NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
        __block NSUInteger requestsFinished = 0;
        [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            AFCheck(error.code == NSURLErrorCancelled && !data, @"Real NSURLSession returns cancelled error for ads");
            @synchronized(session) { requestsFinished++; }
        }] resume];
        [[session dataTaskWithURL:[NSURL URLWithString:@"https://content.example.test/"] completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            AFCheck(!error && [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] isEqual:@"OK"], @"Real NSURLSession preserves normal protocol loading");
            @synchronized(session) { requestsFinished++; }
        }] resume];

        AFInstallSDKHooks(); NSUInteger count = AFHookCount; AFInstallSDKHooks();
        AFCheck(AFHookCount == count, @"Repeated SDK scan does not double hook");
        KSSplashAdView *ks = [KSSplashAdView new]; [ks loadAdData];
        AFCheck(ks.loads == 1, @"Missing delegate calls inherited original");
        ks.delegate = [NSObject new]; [ks loadAdData]; AFCheck(ks.loads == 2, @"Missing failure selector falls back");
        AFSDKDelegate *delegate = [AFSDKDelegate new]; ks.delegate = delegate; [ks loadAdData];
        AFCheck(ks.loads == 2 && delegate.failures == 0, @"KS failure queued asynchronously without original load");
        AFBaseAd *base = [AFBaseAd new]; [base loadAdData]; AFCheck(base.loads == 1, @"Hook leaves SDK parent unchanged");
        KSInterstitialAd *unsafe = [KSInterstitialAd new]; unsafe.delegate = delegate;
        AFCheck([unsafe loadAdData] == 2.5 && unsafe.loads == 1, @"Unsafe return ABI rejected");
        GDTSplashAd *gdt = [GDTSplashAd new];
        [gdt loadAdAndShowInWindow:@"a" withBottomView:@"b" skipView:@"c"];
        AFCheck([gdt.arguments isEqual:@[@"a", @"b", @"c"]], @"Fallback preserves all original arguments");
        gdt.delegate = delegate; [gdt loadAdAndShowInWindow:@"a" withBottomView:@"b" skipView:@"c"];
        AFCheck(gdt.loads == 1, @"GDT blocks original load");
        BaiduMobAdSplash *baidu = [BaiduMobAdSplash new]; baidu.delegate = delegate; [baidu load];
        BUSplashAd *bu = [BUSplashAd new]; bu.delegate = delegate; [bu loadAdData];
        MAInterstitialAd *max = [MAInterstitialAd new]; max.delegate = delegate; max.adUnitIdentifier = @"unit"; [max loadAd];
        AFCheck(baidu.loads == 0 && bu.loads == 0 && max.loads == 0, @"Native callbacks prevent load across vendors");
        __block NSUInteger googleFailures = 0;
        void (^googleCompletion)(id, NSError *) = ^(id ad, NSError *error) { AFCheck(!ad && error.code == NSURLErrorCancelled, @"Google cancellation callback"); googleFailures++; };
        [GADAppOpenAd loadWithAdUnitID:@"unit" request:nil completionHandler:googleCompletion];
        [GADAppOpenAd loadWithAdUnitID:@"unit" request:nil orientation:1 completionHandler:googleCompletion];
        [GADAppOpenAd loadWithAdUnitID:@"unit" request:nil completionHandler:nil];
        AFCheck(AFGoogleOriginalLoads == 1, @"Google nil completion falls back to original");
        MARewardedAd *reward = [MARewardedAd new]; [reward loadAd]; [UnityAds load:@"rewarded" loadDelegate:nil];
        AFCheck(reward.loads == 1 && AFUnityLoads == 1, @"Rewarded and ambiguous Unity loads untouched");
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
        BOOL finished = NO;
        while (!finished && deadline.timeIntervalSinceNow > 0) {
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
            @synchronized(session) { finished = requestsFinished == 2 && delegate.failures == 5 && googleFailures == 2; }
        }
        AFCheck(finished, @"All actual session and SDK callbacks finish once");
        [session invalidateAndCancel];
        puts("PASS: actual NSURLSession blocked/normal requests, one-shot cancellation, SDK callback types, inherited/argument fallback, reward preservation");
    }
    return 0;
}
