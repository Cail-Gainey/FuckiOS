// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "FCAppInfo.h"
#import "FCPreferencesHeaders.h"
#import "../Shared/FCCompatibility.h"

@implementation FCAppInfo

+ (NSCache<NSString *, UIImage *> *)iconCache {
    static NSCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 250;
    });
    return cache;
}

+ (nullable UIImage *)iconForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return nil;
    UIImage *cached = [[self iconCache] objectForKey:bundleID];
    if (cached) return cached;

    if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        @try {
            UIImage *img = [UIImage _applicationIconImageForBundleIdentifier:bundleID
                                                                      format:0
                                                                       scale:[UIScreen mainScreen].scale];
            if (img) {
                [[self iconCache] setObject:img forKey:bundleID];
                return img;
            }
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"设置页应用图标查询", &logOnce);
            return nil;
        }
    }
    return nil;
}

+ (NSArray<FCAppInfo *> *)loadInstalledApplications {
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsCls || ![wsCls respondsToSelector:@selector(defaultWorkspace)]) {
        return @[];
    }

    FCPrefsLSApplicationWorkspace *ws = [wsCls defaultWorkspace];
    if (!ws || ![ws respondsToSelector:@selector(allInstalledApplications)]) {
        return @[];
    }

    NSArray<FCPrefsLSApplicationProxy *> *proxies = nil;
    @try {
        proxies = [ws allInstalledApplications];
    } @catch (NSException *ex) {
        static dispatch_once_t logOnce;
        FCLogCompatibilityException(ex, @"已安装应用列表查询", &logOnce);
        return @[];
    }

    NSMutableArray<FCAppInfo *> *result = [NSMutableArray arrayWithCapacity:proxies.count];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    for (FCPrefsLSApplicationProxy *proxy in proxies) {
        NSString *bid = [proxy respondsToSelector:@selector(bundleIdentifier)] ? proxy.bundleIdentifier : nil;
        if (bid.length == 0 || [seen containsObject:bid]) continue;

        NSString *appType = [proxy respondsToSelector:@selector(applicationType)] ? proxy.applicationType : @"";
        if ([appType isEqualToString:@"Hidden"] || [appType isEqualToString:@"Internal"]) {
            continue;
        }

        // Skip hidden system stubs tagged with "hidden"
        NSArray<NSString *> *tags = [proxy respondsToSelector:@selector(appTags)] ? proxy.appTags : nil;
        if ([tags isKindOfClass:[NSArray class]] && [tags containsObject:@"hidden"]) {
            continue;
        }

        NSString *name = [proxy respondsToSelector:@selector(localizedName)] ? proxy.localizedName : nil;
        if (name.length == 0 && [proxy respondsToSelector:@selector(itemName)]) {
            name = proxy.itemName;
        }
        if (name.length == 0) {
            name = bid;
        }

        FCAppInfo *info = [[FCAppInfo alloc] init];
        info.bundleID = bid;
        info.displayName = name;
        info.isSystemApp = ![appType isEqualToString:@"User"];
        [seen addObject:bid];
        [result addObject:info];
    }

    [result sortUsingComparator:^NSComparisonResult(FCAppInfo *a, FCAppInfo *b) {
        if (a.isSystemApp != b.isSystemApp) {
            return a.isSystemApp ? NSOrderedDescending : NSOrderedAscending;
        }
        return [a.displayName localizedStandardCompare:b.displayName];
    }];

    return [result copy];
}

@end
