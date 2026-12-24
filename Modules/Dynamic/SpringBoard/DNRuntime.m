// 通知/UI 仅在主线程处理，异常与能力缺失均返回系统横幅。
#import "DNRuntime.h"
#import "DNPrivate.h"
#import "DNOverlay.h"
#import "../Shared/DNConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"
#import <objc/message.h>
#import <notify.h>

static DNState *gState;
static DNOverlay *gOverlay;
static NSMutableDictionary<NSString *, id> *gDestinations;
static NSMutableDictionary<NSString *, DNNotice *> *gCodes;
static NSString *gLastMainID;
static NSString *gLastSecondaryID;
static void (*gNativePost)(id, SEL, id);
static BOOL gExpanded;

/** 系统动作由原分发器执行，认证和深链接语义仍归系统管理。 */
static SEL DNActionSelector(void) { return NSSelectorFromString(@"destination:executeAction:forNotificationRequest:requestAuthentication:withParameters:completion:"); }
/** 屏幕/配置发生变化时恢复原横幅，先清理状态避免重复接管。 */
static void DNRestoreAll(void) {
    NSMutableArray<DNNotice *> *notices = [gState.pending mutableCopy] ?: [NSMutableArray array];
    if (gState.main) [notices addObject:gState.main]; if (gState.secondary) [notices addObject:gState.secondary];
    [notices addObjectsFromArray:gOverlay.danmakuNotices];
    NSDictionary *destinations = gDestinations.copy;
    [gState clear]; [gDestinations removeAllObjects]; [gCodes removeAllObjects]; [gOverlay hide]; gExpanded = NO;
    gLastMainID = nil; gLastSecondaryID = nil;
    if (DNIsLocked()) return; // 锁屏保留通知中心记录，不重新展示敏感预览。
    for (DNNotice *notice in notices) {
        id destination = destinations[notice.bundle];
        if (!destination || !notice.request || !gNativePost) continue;
        @try { gNativePost(destination, NSSelectorFromString(@"postNotificationRequest:"), notice.request); }
        @catch (__unused NSException *exception) {}
    }
}
/** 刷新岛并清理已退场来源，不持久化通知内容。 */
static BOOL DNRender(void) {
    NSMutableSet *live = [NSMutableSet set];
    for (DNNotice *notice in gState.pending) [live addObject:notice.bundle];
    if (gState.main) [live addObject:gState.main.bundle]; if (gState.secondary) [live addObject:gState.secondary.bundle];
    for (DNNotice *notice in gOverlay.danmakuNotices) [live addObject:notice.bundle];
    for (NSString *bundle in gDestinations.allKeys) if (![live containsObject:bundle]) [gDestinations removeObjectForKey:bundle];
    if (gOverlay.landscape) return YES;
    BOOL ok = [gOverlay showState:gState config:DNConfigStore.sharedStore.config expanded:gExpanded];
    if (ok) { gLastMainID = gState.main.identifier; gLastSecondaryID = gState.secondary.identifier; }
    return ok;
}
/** 卡片点击、下拉和极简展开共用同一条业务路径。 */
static void DNActivate(NSString *bundle, BOOL pull) {
    if (DNIsLocked() || ![gState.main.bundle isEqual:bundle]) return;
    NSDictionary *config = DNConfigStore.sharedStore.config;
    if (!pull && [config[@"mode"] isEqual:@"minimal"] && !gExpanded) { gExpanded = YES; (void)DNRender(); return; }
    DNNotice *notice = gState.main;
    id destination = gDestinations[bundle], delegate = DNObject(destination, @"delegate"), action = DNObject(notice.request, @"defaultAction");
    if (!action || !DNMethodMatches(object_getClass(delegate), DNActionSelector(), "v", "@@@b@%")) {
        DNRestoreAll(); return;
    }
    @try {
        ((void (*)(id, SEL, id, id, id, BOOL, id, id))objc_msgSend)(delegate, DNActionSelector(), destination, action,
            notice.request, YES, @{}, ^(BOOL executed) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!executed && !DNIsLocked() && gNativePost) gNativePost(destination, NSSelectorFromString(@"postNotificationRequest:"), notice.request);
                });
            });
        [gState dismissBundle:bundle]; gExpanded = NO; (void)DNRender();
    } @catch (__unused NSException *exception) { DNRestoreAll(); }
}

void DNHideForLock(void) {
    void (^hide)(void) = ^{ [gState clear]; [gCodes removeAllObjects]; [gDestinations removeAllObjects]; [gOverlay hide]; gExpanded = NO; gLastMainID = nil; gLastSecondaryID = nil; };
    if (NSThread.isMainThread) hide(); else dispatch_async(dispatch_get_main_queue(), hide);
}
void DNStartRuntime(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        DNConfigStore *store = DNConfigStore.sharedStore;
        Class banner = NSClassFromString(@"SBNotificationBannerDestination");
        if (DNMethodMatches(banner, NSSelectorFromString(@"postNotificationRequest:"), "v", "@"))
            gNativePost = (void (*)(id, SEL, id))method_getImplementation(class_getInstanceMethod(banner, NSSelectorFromString(@"postNotificationRequest:")));
        gState = [DNState new]; gOverlay = [DNOverlay new];
        gDestinations = [NSMutableDictionary dictionary]; gCodes = [NSMutableDictionary dictionary];
        gOverlay.activate = ^(NSString *bundle, BOOL expand) { DNActivate(bundle, expand); };
        gOverlay.dismiss = ^(NSString *bundle, NSString *identifier) {
            DNNotice *code = gCodes[identifier];
            if (code) { [gOverlay withdrawIdentifier:identifier]; [gCodes removeObjectForKey:identifier]; }
            [gState dismissBundle:bundle]; gExpanded = NO; (void)DNRender();
        };
        gOverlay.swap = ^{ [gState swap]; gExpanded = NO; (void)DNRender(); };
        gOverlay.copyCode = ^(NSString *bundle, NSString *identifier) {
            DNNotice *notice = [gState.main.bundle isEqual:bundle] && [gState.main.identifier isEqual:identifier] ? gState.main : gCodes[identifier];
            if (DNIsLocked() || !notice.code.length || notice.received + 60 <= NSDate.date.timeIntervalSince1970) return;
            // 验证码复制使用本机、短期剪贴板，避免同步到其他设备。
            [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text": notice.code}]
                options:@{UIPasteboardOptionLocalOnly: @YES, UIPasteboardOptionExpirationDate: [NSDate dateWithTimeIntervalSinceNow:60]}];
            [gState dismissBundle:bundle]; [gOverlay withdrawIdentifier:identifier]; [gCodes removeObjectForKey:identifier];
            (void)DNRender();
        };
        static int configToken, lockToken, probeToken, responseToken;
        notify_register_dispatch([FIDynamicFeature()[@"notification"] UTF8String], &configToken, dispatch_get_main_queue(), ^(int token) {
            [store reload]; gState.dual = [store.config[@"dual"] boolValue]; gExpanded = NO;
            if (![store.config[@"enabled"] boolValue] || gOverlay.landscape) DNRestoreAll(); else (void)DNRender();
        });
        notify_register_dispatch("com.apple.springboard.lockstate", &lockToken, dispatch_get_main_queue(), ^(int token) { if (DNIsLocked()) DNHideForLock(); });
        const char *response = "com.gainey.fuckios.dynamic.daemonProbeResponse";
        if (notify_register_check(response, &responseToken) == NOTIFY_STATUS_OK) {
            notify_register_dispatch("com.gainey.fuckios.dynamic.daemonProbeRequest", &probeToken, dispatch_get_main_queue(), ^(int token) {
                uint64_t sequence = 0; if (notify_get_state(token, &sequence) != NOTIFY_STATUS_OK || !sequence) return;
                uint64_t state = (sequence << 8) | 1ULL | (DNHasCapabilities() ? 1ULL << 2 : 0);
                if (notify_set_state(responseToken, state) == NOTIFY_STATUS_OK) notify_post(response);
            });
        }
    });
}

/** 活跃显示期间才轮询过期和方向，关闭模块后不保留常驻轮询。 */
static void DNTick(void) {
    static BOOL scheduled;
    if (scheduled) return;
    scheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
        scheduled = NO;
        if (DNIsLocked()) { DNHideForLock(); return; }
        if ([gOverlay updateOrientation]) { DNRestoreAll(); return; }
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        [gState expireAt:now config:DNConfigStore.sharedStore.config];
        for (NSString *identifier in gCodes.allKeys) if (gCodes[identifier].received + 60 <= now) [gCodes removeObjectForKey:identifier];
        // 没有过期/布局变化时不重建卡片，保持验证码动画和手势连续。
        NSString *main = gState.main.identifier, *secondary = gState.secondary.identifier;
        if (![main ?: @"" isEqual:gLastMainID ?: @""] || ![secondary ?: @"" isEqual:gLastSecondaryID ?: @""]) {
            if (!DNRender()) { DNRestoreAll(); return; }
        }
        if (gState.main || gCodes.count || gOverlay.danmakuNotices.count) DNTick();
    });
}
BOOL DNPresent(id destination, id request) {
    if (!NSThread.isMainThread) return NO; // 不同步阻塞私有分发线程。
    @try {
        NSDictionary *config = DNConfigStore.sharedStore.config;
        if (![config[@"enabled"] boolValue] || DNIsLocked()) return NO;
        SEL canReceive = NSSelectorFromString(@"canReceiveNotificationRequest:"), suppressed = NSSelectorFromString(@"_isContentSuppressedForNotificationRequest:");
        if (!DNMethodMatches(object_getClass(destination), canReceive, "b", "@")
            || !DNMethodMatches(object_getClass(destination), suppressed, "b", "@")
            || !((BOOL (*)(id, SEL, id))objc_msgSend)(destination, canReceive, request)
            || ((BOOL (*)(id, SEL, id))objc_msgSend)(destination, suppressed, request)) return NO;
        DNNotice *notice = DNParseRequest(request, config);
        id delegate = DNObject(destination, @"delegate");
        if (!notice || !DNObject(request, @"defaultAction") || !DNMethodMatches(object_getClass(delegate), DNActionSelector(), "v", "@@@b@%")) return NO;
        notice.received = NSDate.date.timeIntervalSince1970; [notice.identifiers addObject:notice.identifier];
        // 先让窗口确定实际场景方向，横屏关闭弹幕时继续用原生横幅。
        BOOL previousLandscape = gOverlay.landscape;
        if (![gOverlay prepare]) return NO;
        if (previousLandscape != gOverlay.landscape && (gState.main || gOverlay.danmakuNotices.count)) DNRestoreAll();
        if (gOverlay.landscape) {
            if (![config[@"landscape"] boolValue] || ![gOverlay enqueueDanmaku:notice]) return NO;
            gDestinations[notice.bundle] = destination;
            if (notice.code.length) gCodes[notice.identifier] = notice;
            DNTick(); return YES;
        }
        DNState *candidate = [gState copy]; candidate.dual = [config[@"dual"] boolValue];
        if (![candidate accept:notice now:notice.received config:config]) return NO;
        BOOL displayed = [gOverlay showState:candidate config:config expanded:NO];
        if (!displayed) { (void)DNRender(); return NO; }
        gState = candidate; gDestinations[notice.bundle] = destination; gExpanded = NO;
        gLastMainID = gState.main.identifier; gLastSecondaryID = gState.secondary.identifier;
        DNTick(); return YES;
    } @catch (__unused NSException *exception) {
        // 清理可能半创建的窗口；本次请求由 Hook 的原方法展示。
        DNRestoreAll(); return NO;
    }
}
BOOL DNModify(id destination, id request) {
    if (!NSThread.isMainThread) return NO;
    NSString *identifier = DNObject(request, @"notificationIdentifier");
    if (![identifier isKindOfClass:NSString.class]) return NO;
    NSMutableArray *all = [gState.pending mutableCopy];
    if (gState.main) [all addObject:gState.main]; if (gState.secondary) [all addObject:gState.secondary];
    for (DNNotice *notice in all) if ([notice.identifiers containsObject:identifier]) return DNPresent(destination, request);
    return NO;
}
void DNWithdraw(id request) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DNWithdraw(request); }); return; }
    NSString *identifier = DNObject(request, @"notificationIdentifier");
    if (![identifier isKindOfClass:NSString.class]) return;
    [gState withdrawIdentifier:identifier]; [gOverlay withdrawIdentifier:identifier];
    [gCodes removeObjectForKey:identifier];
    (void)DNRender();
}
