// SDK 签名依据见 docs/adfilter-verification.md；不匹配时保留原加载与回调。
#import "AFSDKHooks.h"
#import "../Shared/AFConfigStore.h"
#import <objc/runtime.h>
#import <objc/message.h>

extern void MSHookMessageEx(Class, SEL, IMP, IMP *);

typedef NS_ENUM(NSUInteger, AFFailureMode) {
    AFFailureWithError, AFFailureBaiduSplash, AFFailureBaiduInterstitial, AFFailureMAX, AFFailureBUError,
};
typedef struct {
    const char *className;
    const char *load;
    NSUInteger arguments;
    const char *failure;
    AFFailureMode mode;
} AFSDKAdapter;

static const AFSDKAdapter AFAdapters[] = {
    {"GDTSplashAd", "loadAd", 0, "splashAdFailToPresent:withError:", AFFailureWithError},
    {"GDTSplashAd", "loadFullScreenAd", 0, "splashAdFailToPresent:withError:", AFFailureWithError},
    {"GDTSplashAd", "loadAdAndShowInWindow:", 1, "splashAdFailToPresent:withError:", AFFailureWithError},
    {"GDTSplashAd", "loadAdAndShowInWindow:withBottomView:", 2, "splashAdFailToPresent:withError:", AFFailureWithError},
    {"GDTSplashAd", "loadAdAndShowInWindow:withBottomView:skipView:", 3, "splashAdFailToPresent:withError:", AFFailureWithError},
    {"GDTSplashAd", "loadAdAndShowFullScreenInWindow:withLogoImage:skipView:", 3, "splashAdFailToPresent:withError:", AFFailureWithError},
    {"GDTUnifiedInterstitialAd", "loadAd", 0, "unifiedInterstitialFailToLoadAd:error:", AFFailureWithError},
    {"KSSplashAdView", "loadAdData", 0, "ksad_splashAd:didFailWithError:", AFFailureWithError},
    {"KSSplashAdView", "loadAdDataWithResponse:", 1, "ksad_splashAd:didFailWithError:", AFFailureWithError},
    {"KSSplashAdView", "loadAdDataWithResponseV2:", 1, "ksad_splashAd:didFailWithError:", AFFailureWithError},
    {"KSInterstitialAd", "loadAdData", 0, "ksad_interstitialAdRenderFail:error:", AFFailureWithError},
    {"BUSplashAd", "loadAdData", 0, "splashAdLoadFail:error:", AFFailureBUError},
    {"BUSplashAdView", "loadAdData", 0, "splashAd:didFailWithError:", AFFailureWithError},
    {"BUInterstitialAd", "loadAdData", 0, "interstitialAd:didFailWithError:", AFFailureWithError},
    {"BaiduMobAdSplash", "load", 0, "splashAdLoadFailCode:message:splashAd:", AFFailureBaiduSplash},
    {"BaiduMobAdSplash", "loadAndDisplayUsingContainerView:", 1, "splashAdLoadFailCode:message:splashAd:", AFFailureBaiduSplash},
    {"BaiduMobAdSplash", "loadAndDisplayUsingKeyWindow:", 1, "splashAdLoadFailCode:message:splashAd:", AFFailureBaiduSplash},
    {"BaiduMobAdInterstitial", "load", 0, "interstitialFailToLoadAd:", AFFailureBaiduInterstitial},
    {"BaiduMobAdInterstitial", "loadAndDisplayUsingKeyWindow:", 1, "interstitialFailToLoadAd:", AFFailureBaiduInterstitial},
    {"WindSplashAdView", "loadAdData", 0, "onSplashAdLoadFail:error:", AFFailureWithError},
    {"WindSplashAdView", "loadAdDataWithBidToken:", 1, "onSplashAdLoadFail:error:", AFFailureWithError},
    {"MAAppOpenAd", "loadAd", 0, "didFailToLoadAdForAdUnitIdentifier:withError:", AFFailureMAX},
    {"MAInterstitialAd", "loadAd", 0, "didFailToLoadAdForAdUnitIdentifier:withError:", AFFailureMAX},
};

static const char *AFUnqualifiedType(const char *type) {
    while (type && *type && strchr("rnNoORV", *type)) type++;
    return type;
}

static BOOL AFMethodMatches(Method method, char returnCode, NSArray<NSString *> *arguments) {
    if (!method || method_getNumberOfArguments(method) != arguments.count + 2) return NO;
    char *returnType = method_copyReturnType(method);
    BOOL valid = AFUnqualifiedType(returnType)[0] == returnCode;
    free(returnType);
    for (NSUInteger index = 0; valid && index < arguments.count; index++) {
        char *argumentType = method_copyArgumentType(method, (unsigned int)index + 2);
        const char *type = AFUnqualifiedType(argumentType);
        NSString *expected = arguments[index];
        valid = type && type[0] == [expected characterAtIndex:0];
        if ([expected isEqualToString:@"@?"]) valid &= type && type[1] == '?';
        else if ([expected isEqualToString:@"@"]) valid &= type && type[1] != '?';
        free(argumentType);
    }
    return valid;
}

static BOOL AFSendDelegateFailure(id ad, AFSDKAdapter adapter) {
    Method getter = class_getInstanceMethod(object_getClass(ad), @selector(delegate));
    if (!AFMethodMatches(getter, '@', @[])) return NO;
    id delegate = ((id (*)(id, SEL))objc_msgSend)(ad, @selector(delegate));
    if (!delegate) return NO;
    // 此插屏 SDK 也可承载奖励，应用声明奖励回调时保守放行。
    if (strcmp(adapter.className, "GDTUnifiedInterstitialAd") == 0
        && ([delegate respondsToSelector:NSSelectorFromString(@"unifiedInterstitialAdDidRewardEffective:info:")]
            || [delegate respondsToSelector:NSSelectorFromString(@"gdt_adDidRewardEffective:info:")])) return NO;
    SEL callback = sel_registerName(adapter.failure);
    BOOL legacyMAX = NO;
    if (adapter.mode == AFFailureMAX && !AFMethodMatches(class_getInstanceMethod(object_getClass(delegate), callback), 'v', @[@"@", @"@"])) {
        callback = NSSelectorFromString(@"didFailToLoadAdForAdUnitIdentifier:withErrorCode:");
        legacyMAX = YES;
    }
    NSArray *types = adapter.mode == AFFailureBaiduSplash ? @[@"@", @"@", @"@"]
        : adapter.mode == AFFailureBaiduInterstitial ? @[@"@"]
        : legacyMAX ? @[@"@", @"q"] : @[@"@", @"@"];
    if (!AFMethodMatches(class_getInstanceMethod(object_getClass(delegate), callback), 'v', types)) return NO;
    NSError *error = AFBlockedError();
    id sdkError = error;
    NSString *unit = nil;
    if (adapter.mode == AFFailureBUError) {
        Class errorClass = NSClassFromString(@"BUAdError");
        if (![errorClass isSubclassOfClass:NSError.class]
            || !AFMethodMatches(class_getInstanceMethod(errorClass, @selector(setErrorCode:)), 'v', @[@"q"])) return NO;
        error = [[errorClass alloc] initWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:AFBlockedError().userInfo];
        if (![error isKindOfClass:errorClass]) return NO;
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(error, @selector(setErrorCode:), 1);
        sdkError = error;
    } else if (adapter.mode == AFFailureMAX) {
        SEL unitSelector = NSSelectorFromString(@"adUnitIdentifier");
        if (!AFMethodMatches(class_getInstanceMethod(object_getClass(ad), unitSelector), '@', @[])) return NO;
        unit = ((id (*)(id, SEL))objc_msgSend)(ad, unitSelector);
        if (![unit isKindOfClass:NSString.class] || !unit.length) return NO;
        if (!legacyMAX) {
            // MAAdapterError 是 MAError 的公开子类，使用公开工厂创建真实 SDK 错误对象。
            Class errorClass = NSClassFromString(@"MAAdapterError");
            Class baseClass = NSClassFromString(@"MAError");
            SEL factory = NSSelectorFromString(@"errorWithNSError:");
            if (!baseClass || ![errorClass isSubclassOfClass:baseClass]
                || !AFMethodMatches(class_getClassMethod(errorClass, factory), '@', @[@"@"])) return NO;
            sdkError = ((id (*)(id, SEL, id))objc_msgSend)(errorClass, factory, error);
            if (![sdkError isKindOfClass:baseClass]) return NO;
        }
    }
    // 捕获当前 delegate 并异步走主线程失败分支，防止同步回调导致加载栈重入。
    dispatch_async(dispatch_get_main_queue(), ^{
        if (adapter.mode == AFFailureBaiduSplash) ((void (*)(id, SEL, id, id, id))objc_msgSend)(delegate, callback, @"-999", error.localizedDescription, ad);
        else if (adapter.mode == AFFailureBaiduInterstitial) ((void (*)(id, SEL, id))objc_msgSend)(delegate, callback, ad);
        else if (legacyMAX) ((void (*)(id, SEL, id, NSInteger))objc_msgSend)(delegate, callback, unit, 204);
        else ((void (*)(id, SEL, id, id))objc_msgSend)(delegate, callback, adapter.mode == AFFailureMAX ? unit : ad, sdkError);
    });
    NSString *name = @(adapter.className);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [AFConfigStore.sharedStore appendBlockedDomain:name kind:@"sdk"]; });
    return YES;
}

static void AFInstallDelegateAdapter(AFSDKAdapter adapter, NSMutableSet *installed) {
    Class cls = objc_getClass(adapter.className);
    SEL selector = sel_registerName(adapter.load);
    NSString *key = [NSString stringWithFormat:@"%s:%s", adapter.className, adapter.load];
    if (!cls || [installed containsObject:key]) return;
    NSMutableArray *types = [NSMutableArray array];
    for (NSUInteger index = 0; index < adapter.arguments; index++) [types addObject:@"@"];
    if (!AFMethodMatches(class_getInstanceMethod(cls, selector), 'v', types)
        || !AFMethodMatches(class_getInstanceMethod(cls, @selector(delegate)), '@', @[])) return;
    __block IMP original = NULL;
    IMP replacement;
    // 参数数量经过严格核对；只有成功安排失败回调时才替换原加载。
    if (adapter.arguments == 0) replacement = imp_implementationWithBlock(^(id ad) {
        if (!AFSendDelegateFailure(ad, adapter)) ((void (*)(id, SEL))original)(ad, selector);
    });
    else if (adapter.arguments == 1) replacement = imp_implementationWithBlock(^(id ad, id a) {
        if (!AFSendDelegateFailure(ad, adapter)) ((void (*)(id, SEL, id))original)(ad, selector, a);
    });
    else if (adapter.arguments == 2) replacement = imp_implementationWithBlock(^(id ad, id a, id b) {
        if (!AFSendDelegateFailure(ad, adapter)) ((void (*)(id, SEL, id, id))original)(ad, selector, a, b);
    });
    else replacement = imp_implementationWithBlock(^(id ad, id a, id b, id c) {
        if (!AFSendDelegateFailure(ad, adapter)) ((void (*)(id, SEL, id, id, id))original)(ad, selector, a, b, c);
    });
    MSHookMessageEx(cls, selector, replacement, &original);
    [installed addObject:key];
}

static void AFInstallGoogleAdapter(NSString *name, BOOL orientation, NSMutableSet *installed) {
    Class cls = NSClassFromString(name);
    NSString *load = orientation ? @"loadWithAdUnitID:request:orientation:completionHandler:" : @"loadWithAdUnitID:request:completionHandler:";
    NSString *key = [name stringByAppendingString:load];
    SEL selector = NSSelectorFromString(load);
    NSArray *types = orientation ? @[@"@", @"@", @"q", @"@?"] : @[@"@", @"@", @"@?"];
    if (!cls || [installed containsObject:key] || !AFMethodMatches(class_getClassMethod(cls, selector), 'v', types)) return;
    __block IMP original = NULL;
    void (^failed)(void (^)(id, NSError *)) = ^(void (^completion)(id, NSError *)) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, AFBlockedError()); });
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [AFConfigStore.sharedStore appendBlockedDomain:name kind:@"sdk"]; });
    };
    IMP replacement;
    if (orientation) replacement = imp_implementationWithBlock(^(id receiver, id unit, id request, NSInteger direction, void (^completion)(id, NSError *)) {
        if (!completion) ((void (*)(id, SEL, id, id, NSInteger, id))original)(receiver, selector, unit, request, direction, nil);
        else failed(completion);
    });
    else replacement = imp_implementationWithBlock(^(id receiver, id unit, id request, void (^completion)(id, NSError *)) {
        if (!completion) ((void (*)(id, SEL, id, id, id))original)(receiver, selector, unit, request, nil);
        else failed(completion);
    });
    MSHookMessageEx(object_getClass(cls), selector, replacement, &original);
    [installed addObject:key];
}

void AFInstallSDKHooks(void) {
    static NSMutableSet *installed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ installed = [NSMutableSet set]; });
    @synchronized(installed) {
        for (NSUInteger index = 0; index < sizeof(AFAdapters) / sizeof(AFAdapters[0]); index++) AFInstallDelegateAdapter(AFAdapters[index], installed);
        AFInstallGoogleAdapter(@"GADAppOpenAd", YES, installed);
        AFInstallGoogleAdapter(@"GADAppOpenAd", NO, installed);
        AFInstallGoogleAdapter(@"GADInterstitialAd", NO, installed);
        // UnityAds.load: 的 placement 不携带可靠广告类型，保留激励视频。
    }
}
