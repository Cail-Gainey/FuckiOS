// 应用跳转模块设置页：已安装应用枚举与图标缓存实现。
#import "AJAppInfo.h"
#import "AJPreferencesHeaders.h"
#import "../../../Common/FICompatibility.h"

@implementation AJAppInfo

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
            UIImage *img = [UIImage _applicationIconImageForBundleIdentifier:bundleID format:0 scale:[UIScreen mainScreen].scale];
            if (img) {
                [[self iconCache] setObject:img forKey:bundleID];
                return img;
            }
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"跳转设置页图标查询", &logOnce);
        }
    }
    return nil;
}

+ (NSString *)displayNameForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return @"未知应用";
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    if (proxyCls && [proxyCls respondsToSelector:@selector(applicationProxyForIdentifier:)]) {
        @try {
            AJPrefsLSApplicationProxy *proxy = [proxyCls applicationProxyForIdentifier:bundleID];
            NSString *loc = [proxy respondsToSelector:@selector(localizedName)] ? proxy.localizedName : nil;
            if (loc.length > 0) return loc;
            NSString *item = [proxy respondsToSelector:@selector(itemName)] ? proxy.itemName : nil;
            if (item.length > 0) return item;
        } @catch (NSException *ex) {
            static dispatch_once_t logOnce;
            FCLogCompatibilityException(ex, @"跳转设置页应用名查询", &logOnce);
        }
    }
    return bundleID;
}

+ (NSArray<AJAppInfo *> *)loadInstalledApplications {
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsCls || ![wsCls respondsToSelector:@selector(defaultWorkspace)]) return @[];
    AJPrefsLSApplicationWorkspace *ws = [wsCls defaultWorkspace];
    if (!ws || ![ws respondsToSelector:@selector(allInstalledApplications)]) return @[];

    NSArray<AJPrefsLSApplicationProxy *> *proxies = nil;
    @try {
        proxies = [ws allInstalledApplications];
    } @catch (NSException *ex) {
        static dispatch_once_t logOnce;
        FCLogCompatibilityException(ex, @"跳转设置页应用列表查询", &logOnce);
        return @[];
    }

    NSMutableArray<AJAppInfo *> *result = [NSMutableArray arrayWithCapacity:proxies.count];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    for (AJPrefsLSApplicationProxy *proxy in proxies) {
        NSString *bid = [proxy respondsToSelector:@selector(bundleIdentifier)] ? proxy.bundleIdentifier : nil;
        if (bid.length == 0 || [seen containsObject:bid]) continue;
        NSString *appType = [proxy respondsToSelector:@selector(applicationType)] ? proxy.applicationType : @"";
        if ([appType isEqualToString:@"Hidden"] || [appType isEqualToString:@"Internal"]) continue;
        NSArray<NSString *> *tags = [proxy respondsToSelector:@selector(appTags)] ? proxy.appTags : nil;
        if ([tags isKindOfClass:NSArray.class] && [tags containsObject:@"hidden"]) continue;

        NSString *name = [proxy respondsToSelector:@selector(localizedName)] ? proxy.localizedName : nil;
        if (name.length == 0 && [proxy respondsToSelector:@selector(itemName)]) name = proxy.itemName;
        if (name.length == 0) name = bid;

        AJAppInfo *info = [[AJAppInfo alloc] init];
        info.bundleID    = bid;
        info.displayName = name;
        info.isSystemApp = ![appType isEqualToString:@"User"];
        [seen addObject:bid];
        [result addObject:info];
    }

    [result sortUsingComparator:^NSComparisonResult(AJAppInfo *a, AJAppInfo *b) {
        if (a.isSystemApp != b.isSystemApp) return a.isSystemApp ? NSOrderedDescending : NSOrderedAscending;
        return [a.displayName localizedStandardCompare:b.displayName];
    }];
    return [result copy];
}

@end
