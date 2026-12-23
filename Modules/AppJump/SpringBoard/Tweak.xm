// 应用跳转模块：仅注入 SpringBoard，在系统版本/开关/签名校验通过后拦截跨 App 激活请求。
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import "AJSpringBoardHeaders.h"
#import "AJRequestParser.h"
#import "AJPromptManager.h"
#import "../Shared/AJConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"
#import "../../../Common/FICompatibility.h"

static _Atomic BOOL gAJHooksInstalled = NO;

/** 生成被模块拦截后返回给调用方的取消错误，使调用方正常收到打开失败而非挂死。 */
static NSError *AJBlockedJumpError(NSString * _Nullable targetBundleID) {
    NSString *desc = [NSString stringWithFormat:@"已拦截跳转到 %@", targetBundleID.length > 0 ? targetBundleID : @"目标应用"];
    return [NSError errorWithDomain:@"com.gainey.fuckios.appjump"
                               code:NSUserCancelledError
                           userInfo:@{NSLocalizedDescriptionKey: desc}];
}

/** 剥离 Objective-C 类型修饰符后返回实际编码首字符。 */
static char AJStrippedTypeCode(const char *type) {
    if (!type) return '\0';
    while (*type && strchr("rnNoORV", *type)) type++;
    return *type;
}

/** 精确校验方法指定索引参数的类型编码是否匹配允许集合，避免 ARC 对象/标量混淆崩溃。 */
static BOOL AJMethodArgMatches(Method method, unsigned int argIndex, const char *allowedCodes) {
    char *type = method_copyArgumentType(method, argIndex);
    char code = AJStrippedTypeCode(type);
    free(type);
    return code != '\0' && strchr(allowedCodes, code) != NULL;
}

/** 校验 FrontBoard 核心类、7 参数精确签名与串行队列恢复方法是否齐备。 */
static BOOL AJHasCoreHookCapabilities(void) {
    Class serviceCls = NSClassFromString(@"FBSystemService");
    if (!serviceCls) return NO;

    SEL activateSel = @selector(_activateBundleID:requestID:isTrusted:options:source:originalSource:withResult:);
    Method activateMethod = class_getInstanceMethod(serviceCls, activateSel);
    if (!FIMethodHasWordArguments(activateMethod, 7) || method_getNumberOfArguments(activateMethod) != 9) {
        return NO;
    }
    // 精确核对 ARC 对象参数（2,3,5,6,7,8）与布尔参数（4），防止系统签名变更触发误 retain 崩溃。
    if (!AJMethodArgMatches(activateMethod, 2, "@") ||
        !AJMethodArgMatches(activateMethod, 3, "@") ||
        !AJMethodArgMatches(activateMethod, 4, "Bc") ||
        !AJMethodArgMatches(activateMethod, 5, "@") ||
        !AJMethodArgMatches(activateMethod, 6, "@") ||
        !AJMethodArgMatches(activateMethod, 7, "@") ||
        !AJMethodArgMatches(activateMethod, 8, "@")) {
        return NO;
    }

    Method queueMethod = class_getInstanceMethod(serviceCls, @selector(queue));
    if (!queueMethod) return NO;
    char *queueRet = method_copyReturnType(queueMethod);
    BOOL queueValid = (AJStrippedTypeCode(queueRet) == '@');
    free(queueRet);
    if (!queueValid) return NO;

    Class queueCls = NSClassFromString(@"FBSSerialQueue");
    Method asyncMethod = queueCls ? class_getInstanceMethod(queueCls, @selector(performAsync:)) : NULL;
    return FIMethodHasWordArguments(asyncMethod, 1) && AJMethodArgMatches(asyncMethod, 2, "@");
}

%group AJSpringBoardLaunch

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[AJPromptManager sharedManager] startListening];
    });
}

%end

%end

%group AJCoreJumpHook

%hook FBSystemService

- (void)_activateBundleID:(NSString *)bundleID
                requestID:(id)requestID
                isTrusted:(BOOL)isTrusted
                  options:(id)options
                   source:(id)source
           originalSource:(id)originalSource
               withResult:(void (^)(NSError *error))result {
    AJConfigStore *config = [AJConfigStore sharedStore];
    if (!config.enabled) {
        %orig;
        return;
    }

    AJJumpRequest *request = [AJRequestParser parseTargetBundleID:bundleID
                                                          options:options
                                                           source:source
                                                   originalSource:originalSource];
    AJPromptManager *manager = [AJPromptManager sharedManager];
    AJDecisionResult decision = [manager evaluateRequest:request];

    if (decision == AJDecisionAllow) {
        if ([AJRuleEngine shouldInterceptJumpKind:request.jumpKind config:config] &&
            ![AJRuleEngine isSystemEntrySourceBundleID:request.sourceBundleID launchOrigin:request.launchOrigin] &&
            request.sourceBundleID.length > 0 &&
            ![request.sourceBundleID isEqualToString:request.targetBundleID]) {
            [manager recordImmediateOutcome:AJLogOutcomeAllowed forRequest:request];
        }
        %orig;
        return;
    }

    if (decision == AJDecisionBlock) {
        [manager recordImmediateOutcome:AJLogOutcomeBlocked forRequest:request];
        // 有意不调用 %orig：规则明确要求阻断本次跨 App 跳转，向调用方回调取消错误。
        if (result) result(AJBlockedJumpError(bundleID));
        return;
    }

    // 挂起询问前先确认可安全切回 FBSystemService.queue，不可用时绝不在主队列调用 %orig 以防触发 assertOnQueue 崩溃。
    AJFBSSerialQueue *serviceQueue = [self respondsToSelector:@selector(queue)] ? [self queue] : nil;
    if (!serviceQueue || ![serviceQueue respondsToSelector:@selector(performAsync:)]) {
        %orig;
        return;
    }

    NSString *capturedBundleID = [bundleID copy];
    id capturedRequestID = requestID;
    id capturedOptions = options;
    id capturedSource = source;
    id capturedOriginalSource = originalSource;
    void (^resultCopy)(NSError *) = [result copy];

    [manager requestUserDecisionForJump:request completion:^(BOOL allowed) {
        [serviceQueue performAsync:^{
            if (allowed) {
                %orig(capturedBundleID, capturedRequestID, isTrusted, capturedOptions, capturedSource, capturedOriginalSource, resultCopy);
            } else {
                // 有意不调用 %orig：用户拒绝或超时自动拦截本次跨 App 跳转。
                if (resultCopy) resultCopy(AJBlockedJumpError(capturedBundleID));
            }
        }];
    }];
}

%end

%end

%ctor {
    @autoreleasepool {
        NSDictionary *feature = FIAppJumpFeature();
        if (!FIFeatureSupportsMajorVersion(feature, NSProcessInfo.processInfo.operatingSystemVersion.majorVersion)) {
            return;
        }

        // 即使功能关闭也仅注册轻量能力探测响应，不安装任何跳转 Hook。
        [[AJPromptManager sharedManager] registerCapabilityProbeWithProvider:^AJProbeStatus {
            AJProbeStatus status = AJProbeAlive;
            if (AJHasCoreHookCapabilities()) status |= AJProbeCoreAPIAvailable;
            if (atomic_load(&gAJHooksInstalled)) status |= AJProbeHooksInstalled;
            return status;
        }];

        if (![AJConfigStore sharedStore].enabled) return;
        if (!AJHasCoreHookCapabilities()) {
            NSLog(@"[FuckiOS.AppJump] 未检测到兼容的 FBSystemService 核心接口，跳过安装 Hook");
            return;
        }

        %init(AJCoreJumpHook);
        atomic_store(&gAJHooksInstalled, YES);

        Class sbCls = NSClassFromString(@"SpringBoard");
        Method launchMethod = sbCls ? class_getInstanceMethod(sbCls, @selector(applicationDidFinishLaunching:)) : NULL;
        if (FIMethodHasWordArguments(launchMethod, 1)) {
            %init(AJSpringBoardLaunch);
        }

        // 兜底启动监听，防止模块晚于 applicationDidFinishLaunching 加载或启动方法签名差异。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[AJPromptManager sharedManager] startListening];
        });
    }
}
