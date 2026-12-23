// 应用跳转模块：安全提取 FrontBoard 激活参数中的来源进程、URL Scheme 与通用链接。
#import "AJRequestParser.h"
#import "../../../Common/FICompatibility.h"

@protocol AJDuckProcess <NSObject>
@optional
- (nullable NSString *)bundleIdentifier;
@end

@protocol AJDuckOptions <NSObject>
@optional
- (nullable NSDictionary *)dictionary;
- (nullable NSURL *)url;
@end

@protocol AJDuckAppLink <NSObject>
@optional
- (nullable NSURL *)URL;
@end

@protocol AJDuckAction <NSObject>
@optional
- (nullable NSURL *)url;
- (nullable id<AJDuckProcess>)workspaceOriginatingProcess;
- (nullable NSString *)activityType;
- (nullable NSData *)userActivityData;
@end

@protocol AJDuckUserActivityInfo <NSObject>
@optional
- (nullable NSURL *)webpageURL;
@end

static NSString * _Nullable AJBundleIDFromProcess(id _Nullable process) {
    if (!process || ![process respondsToSelector:@selector(bundleIdentifier)]) return nil;
    id value = [(id<AJDuckProcess>)process bundleIdentifier];
    return ([value isKindOfClass:NSString.class] && [(NSString *)value length] > 0) ? (NSString *)value : nil;
}

static NSString * _Nullable AJURLStringFromValue(id _Nullable value) {
    if ([value isKindOfClass:NSURL.class]) {
        NSString *abs = [(NSURL *)value absoluteString];
        return abs.length > 0 ? abs : nil;
    }
    if ([value isKindOfClass:NSString.class] && [(NSString *)value length] > 0) {
        return (NSString *)value;
    }
    return nil;
}

static NSString * _Nullable AJWebpageURLFromUserActivityData(NSData *data) {
    if (![data isKindOfClass:NSData.class] || data.length == 0) return nil;
    Class infoCls = NSClassFromString(@"UAUserActivityInfo");
    if (!infoCls) return nil;
    @try {
        NSError *error = nil;
        id info = [NSKeyedUnarchiver unarchivedObjectOfClass:infoCls fromData:data error:&error];
        if (info && [info respondsToSelector:@selector(webpageURL)]) {
            return AJURLStringFromValue([(id<AJDuckUserActivityInfo>)info webpageURL]);
        }
    } @catch (NSException *exception) {
        static dispatch_once_t onceToken;
        FCLogCompatibilityException(exception, @"通用链接 UAUserActivityInfo 反序列化", &onceToken);
    }
    return nil;
}

/** 扫描 __Actions 中的 UISOpenURLAction 与 UISActivityContinuationAction。 */
static void AJInspectActions(id _Nullable actionsObj,
                             NSString * _Nullable *outURL,
                             NSString * _Nullable *outOriginBundleID,
                             BOOL *outUniversalLink) {
    if (!actionsObj || ![actionsObj conformsToProtocol:@protocol(NSFastEnumeration)]) return;
    for (id action in actionsObj) {
        if (!action) continue;
        if (!*outOriginBundleID && [action respondsToSelector:@selector(workspaceOriginatingProcess)]) {
            id originProc = [(id<AJDuckAction>)action workspaceOriginatingProcess];
            *outOriginBundleID = AJBundleIDFromProcess(originProc);
        }
        if ([action respondsToSelector:@selector(activityType)]) {
            id typeObj = [(id<AJDuckAction>)action activityType];
            if ([typeObj isKindOfClass:NSString.class] &&
                ([(NSString *)typeObj isEqualToString:NSUserActivityTypeBrowsingWeb] ||
                 [(NSString *)typeObj containsString:@"BrowsingWeb"])) {
                *outUniversalLink = YES;
                if (!*outURL && [action respondsToSelector:@selector(userActivityData)]) {
                    id dataObj = [(id<AJDuckAction>)action userActivityData];
                    *outURL = AJWebpageURLFromUserActivityData(dataObj);
                }
            }
        }
        if (!*outURL && [action respondsToSelector:@selector(url)]) {
            *outURL = AJURLStringFromValue([(id<AJDuckAction>)action url]);
        }
    }
}

@implementation AJRequestParser

+ (AJJumpKind)classifyJumpKindForTargetBundleID:(nullable NSString *)targetBundleID
                                      urlString:(nullable NSString *)urlString
                              fromUniversalLink:(BOOL)fromUniversalLink {
    if ([targetBundleID isEqualToString:@"com.apple.AppStore"]) {
        return AJJumpKindAppStore;
    }
    NSURL *parsed = nil;
    if (urlString.length > 0) {
        parsed = [NSURL URLWithString:urlString];
        if (!parsed) {
            NSString *encoded = [urlString stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLFragmentAllowedCharacterSet];
            if (encoded.length > 0) parsed = [NSURL URLWithString:encoded];
        }
    }
    NSString *scheme = parsed.scheme.lowercaseString;
    NSString *host = parsed.host.lowercaseString;
    NSString *lowerRaw = urlString.lowercaseString;

    if ([scheme isEqualToString:@"itms-apps"] ||
        [scheme isEqualToString:@"itms-appss"] ||
        [scheme isEqualToString:@"itms"] ||
        [scheme isEqualToString:@"macappstore"] ||
        [lowerRaw hasPrefix:@"itms-apps://"] ||
        [lowerRaw hasPrefix:@"itms-appss://"] ||
        (([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) &&
         ([host isEqualToString:@"apps.apple.com"] || [host isEqualToString:@"itunes.apple.com"])) ||
        [lowerRaw hasPrefix:@"https://apps.apple.com/"] ||
        [lowerRaw hasPrefix:@"http://apps.apple.com/"]) {
        return AJJumpKindAppStore;
    }
    if (fromUniversalLink ||
        [scheme isEqualToString:@"http"] ||
        [scheme isEqualToString:@"https"] ||
        [lowerRaw hasPrefix:@"https://"] ||
        [lowerRaw hasPrefix:@"http://"]) {
        return AJJumpKindUniversalLink;
    }
    if (urlString.length > 0) {
        return AJJumpKindURLScheme;
    }
    return AJJumpKindDirectLaunch;
}

+ (AJJumpRequest *)parseTargetBundleID:(nullable NSString *)targetBundleID
                               options:(nullable id)options
                                source:(nullable id)source
                        originalSource:(nullable id)originalSource {
    AJJumpRequest *request = [[AJJumpRequest alloc] init];
    request.requestID      = [NSUUID UUID].UUIDString;
    request.targetBundleID = [targetBundleID isKindOfClass:NSString.class] ? targetBundleID : @"";
    request.timestamp      = [NSDate date].timeIntervalSince1970;

    NSDictionary *dict = nil;
    if (options && [options respondsToSelector:@selector(dictionary)]) {
        id rawDict = [(id<AJDuckOptions>)options dictionary];
        if ([rawDict isKindOfClass:NSDictionary.class]) dict = (NSDictionary *)rawDict;
    }

    NSString *launchOrigin = [dict[@"__LaunchOrigin"] isKindOfClass:NSString.class] ? dict[@"__LaunchOrigin"] : nil;
    request.launchOrigin = launchOrigin;

    NSString *urlString = nil;
    NSString *actionOriginBundleID = nil;
    BOOL fromUniversalLink = NO;

    id appLink = dict[@"__AppLink4LS"];
    if (appLink && [appLink respondsToSelector:@selector(URL)]) {
        NSString *linkURL = AJURLStringFromValue([(id<AJDuckAppLink>)appLink URL]);
        if (linkURL.length > 0) {
            urlString = linkURL;
            fromUniversalLink = YES;
        }
    }

    AJInspectActions(dict[@"__Actions"], &urlString, &actionOriginBundleID, &fromUniversalLink);

    if (!urlString) {
        urlString = AJURLStringFromValue(dict[@"__PayloadURL"]);
    }
    if (!urlString && options && [options respondsToSelector:@selector(url)]) {
        urlString = AJURLStringFromValue([(id<AJDuckOptions>)options url]);
    }

    // 来源优先级：originalSource（非 lsd） > UISOpenURLAction.workspaceOriginatingProcess > source
    NSString *origID   = AJBundleIDFromProcess(originalSource);
    NSString *sourceID = AJBundleIDFromProcess(source);
    NSString *resolvedSource = @"";
    if (origID.length > 0 && ![origID isEqualToString:@"com.apple.lsd"]) {
        resolvedSource = origID;
    } else if (actionOriginBundleID.length > 0 && ![actionOriginBundleID isEqualToString:@"com.apple.lsd"]) {
        resolvedSource = actionOriginBundleID;
    } else if (sourceID.length > 0) {
        resolvedSource = sourceID;
    }

    request.sourceBundleID = resolvedSource;
    request.urlString      = urlString;
    request.jumpKind       = [self classifyJumpKindForTargetBundleID:request.targetBundleID
                                                           urlString:urlString
                                                   fromUniversalLink:fromUniversalLink];
    return request;
}

@end
