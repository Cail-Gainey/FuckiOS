// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import <UIKit/UIKit.h>
#import "FCSpringBoardHeaders.h"
#import "FCPromptManager.h"
#import "../Shared/FCConfigStore.h"
#import "../Shared/FCCompatibility.h"
#import "../../../Common/FIFeatureCatalog.h"

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[FCPromptManager sharedManager] startListening];
    });
}

%end

%ctor {
    @autoreleasepool {
        if (!FIFeatureSupportsMajorVersion(FIClipboardFeature(), NSProcessInfo.processInfo.operatingSystemVersion.majorVersion)
            || ![FCConfigStore sharedStore].enabled) return;
        Class springBoard = NSClassFromString(@"SpringBoard");
        Method launch = class_getInstanceMethod(springBoard, @selector(applicationDidFinishLaunching:));
        if (!FIMethodHasWordArguments(launch, 1)) return;
        %init;
        // Fallback start in case tweak loads after applicationDidFinishLaunching
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[FCPromptManager sharedManager] startListening];
        });
    }
}
