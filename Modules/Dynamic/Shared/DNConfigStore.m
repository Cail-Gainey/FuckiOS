// 沿用合集公共偏好通道，模块之间没有依赖。
#import "DNConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"
#import <notify.h>
@interface DNConfigStore ()
@property (atomic, copy, readwrite) NSDictionary *config;
@end
@implementation DNConfigStore
+ (instancetype)sharedStore {
    static DNConfigStore *store; static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [self new]; }); return store;
}
- (instancetype)init { if ((self = [super init])) [self reload]; return self; }
- (void)reload {
    NSDictionary *feature = FIDynamicFeature();
    @try { self.config = DNNormalizedConfig(FIReadPreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"])); }
    @catch (__unused NSException *exception) { self.config = nil; }
}
- (BOOL)setValue:(id)value forConfigKey:(NSString *)key {
    if (!DNDefaultConfig()[key] || !value) return NO;
    @synchronized(self) {
        [self reload];
        if (!self.config) return NO;
        NSMutableDictionary *updated = [self.config mutableCopy]; updated[key] = value;
        NSDictionary *validated = DNNormalizedConfig(updated), *feature = FIDynamicFeature();
        if (!validated || !FIWritePreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"], validated)) return NO;
        self.config = validated; notify_post([feature[@"notification"] UTF8String]); return YES;
    }
}
@end
