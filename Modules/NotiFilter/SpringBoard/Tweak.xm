// 仅注入 SpringBoard；明确命中拦截规则才跳过原发布，其余情况保持原调用线程。
#import "NFRuntime.h"
#import "NFBulletinParser.h"
#import "../Shared/NFConfigStore.h"
#import "../../../Common/FIFeatureCatalog.h"

// 两个发布入口可能相互调用，用线程内深度避免同一调用链重复记录。
static __thread NSUInteger gNFPublishDepth;

%group NFBulletinPublish
%hook BBServer
- (void)publishBulletin:(id)bulletin destinations:(unsigned long long)destinations {
    if (!gNFPublishDepth && NFShouldBlockBulletin(bulletin)) {
        // 有意不调用原实现：本次发布已被用户启用的规则拦截。
        return;
    }
    gNFPublishDepth++;
    @try { %orig; } @finally { gNFPublishDepth--; }
}
%end
%end

%group NFBulletinRequestPublish
%hook BBServer
- (void)publishBulletinRequest:(id)bulletin destinations:(unsigned long long)destinations {
    if (!gNFPublishDepth && NFShouldBlockBulletin(bulletin)) {
        // 有意不调用原实现：覆盖通过 request 入口发布的同类通知。
        return;
    }
    gNFPublishDepth++;
    @try { %orig; } @finally { gNFPublishDepth--; }
}
%end
%end

%ctor {
    @autoreleasepool {
        if (!FIFeatureSupportsMajorVersion(FINotiFilterFeature(), NSProcessInfo.processInfo.operatingSystemVersion.majorVersion)) return;
        NFStartRuntime();
        if (![NFConfigStore.sharedStore.config[@"enabled"] boolValue] || !NFHasCoreCapabilities()) return;
        Class server = NSClassFromString(@"BBServer");
        if (NFPublishMethodIsCompatible(class_getInstanceMethod(server, @selector(publishBulletin:destinations:)))) {
            %init(NFBulletinPublish);
        }
        if (NFPublishMethodIsCompatible(class_getInstanceMethod(server, @selector(publishBulletinRequest:destinations:)))) {
            %init(NFBulletinRequestPublish);
        }
    }
}
