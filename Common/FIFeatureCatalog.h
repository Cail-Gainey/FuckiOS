// 功能名称、版本范围与配置位置的唯一声明，不引用模块业务类。
#pragma once
#import "FIPreferencesIO.h"

#ifndef FI_HAS_CLIPBOARD
#define FI_HAS_CLIPBOARD 1
#endif

#ifndef FI_HAS_APPJUMP
#define FI_HAS_APPJUMP 1
#endif

#ifndef FI_HAS_NOTIFILTER
#define FI_HAS_NOTIFILTER 1
#endif

/** 返回通知过滤模块元数据，私有发布接口需宿主进程明确探测成功后才能开启。 */
static inline NSDictionary *FINotiFilterFeature(void) {
    return @{@"identifier": @"notifilter", @"name": @"通知过滤", @"minimumMajor": @15,
             @"maximumMajorExclusive": @17, @"domain": @"com.gainey.fuckios.notifilter", @"user": @"mobile",
             @"configKey": @"FuckiOS.NotiFilter.Config.v1", @"defaultEnabled": @YES,
             @"controller": @"NFRootListController", @"notification": @"com.gainey.fuckios.notifilter.configChanged",
             @"probeRequiredMask": @((1ULL << 0) | (1ULL << 2)), @"wakePasteboard": @NO,
             @"requiresCapabilityProbe": @YES};
}

/** 返回剪贴板功能描述，运行时与设置使用同一份元数据。 */
static inline NSDictionary *FIClipboardFeature(void) {
    return @{@"identifier": @"clipboard", @"name": @"剪贴板拦截", @"minimumMajor": @15,
             @"maximumMajorExclusive": @17, @"domain": @"com.apple.Pasteboard", @"user": @"mobile",
             @"configKey": @"FuckiOS.Clipboard.Config.v1", @"defaultEnabled": @YES,
             @"controller": @"FCRootListController", @"notification": @"com.gainey.fuckios.clipboard.configChanged",
             @"probeRequiredMask": @((1ULL << 3) | (1ULL << 4)), @"wakePasteboard": @YES};
}

/** 返回应用跳转拦截功能描述，运行时与设置使用同一份元数据。 */
static inline NSDictionary *FIAppJumpFeature(void) {
    return @{@"identifier": @"appjump", @"name": @"应用跳转拦截", @"minimumMajor": @15,
             @"maximumMajorExclusive": @17, @"domain": @"com.gainey.fuckios.appjump", @"user": @"mobile",
             @"configKey": @"FuckiOS.AppJump.Config.v1", @"defaultEnabled": @YES,
             @"controller": @"AJRootListController", @"notification": @"com.gainey.fuckios.appjump.configChanged",
             @"probeRequiredMask": @((1ULL << 0) | (1ULL << 2)), @"wakePasteboard": @NO};
}

/** 只返回参与本次构建的功能，移除模块后不保留设置入口。 */
static inline NSArray<NSDictionary *> *FIBuiltFeatures(void) {
    NSMutableArray<NSDictionary *> *features = [NSMutableArray array];
#if FI_HAS_CLIPBOARD
    [features addObject:FIClipboardFeature()];
#endif
#if FI_HAS_APPJUMP
    [features addObject:FIAppJumpFeature()];
#endif
#if FI_HAS_NOTIFILTER
    [features addObject:FINotiFilterFeature()];
#endif
    return [features copy];
}

/** 判断系统主版本是否落在功能声明的闭开区间。 */
static inline BOOL FIFeatureSupportsMajorVersion(NSDictionary *feature, NSInteger major) {
    return major >= [feature[@"minimumMajor"] integerValue] && major < [feature[@"maximumMajorExclusive"] integerValue];
}

/** 从模块配置读取总开关，缺失值使用统一默认值。 */
static inline BOOL FIFeatureIsEnabled(NSDictionary *feature) {
    id config = FIReadPreferenceObject(feature[@"domain"], feature[@"user"], feature[@"configKey"]);
    id enabled = [config isKindOfClass:NSDictionary.class] ? config[@"enabled"] : nil;
    return [enabled respondsToSelector:@selector(boolValue)] ? [enabled boolValue] : [feature[@"defaultEnabled"] boolValue];
}
