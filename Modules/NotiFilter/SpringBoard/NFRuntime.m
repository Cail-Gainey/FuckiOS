// 类别查询异步执行，决策仅访问配置快照与有界内存缓冲。
#import "NFRuntime.h"
#import "NFBulletinParser.h"
#import "../Shared/NFConfigStore.h"
#import "../Shared/NFPreferencesIO.h"
#import <UserNotifications/UserNotifications.h>

/** 私有初始化只在方法签名通过后调用；跨 App 授权能力仍需实机验证。 */
@interface UNUserNotificationCenter (NFPrivateInitialization)
- (instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier;
@end

BOOL NFHasCoreCapabilities(void) {
    Class server = NSClassFromString(@"BBServer");
    BOOL publish = NFPublishMethodIsCompatible(class_getInstanceMethod(server, NSSelectorFromString(@"publishBulletin:destinations:")));
    BOOL request = NFPublishMethodIsCompatible(class_getInstanceMethod(server, NSSelectorFromString(@"publishBulletinRequest:destinations:")));
    return (publish || request) && NFBulletinClassIsCompatible(NSClassFromString(@"BBBulletin"));
}

/** 校验 UN 初始化与异步查询的对象和 block 参数，防止私有 API 改签名。 */
static BOOL NFCanQueryRegisteredCategories(void) {
    Class center = UNUserNotificationCenter.class;
    Method initializer = class_getInstanceMethod(center, @selector(initWithBundleIdentifier:));
    Method query = class_getInstanceMethod(center, @selector(getNotificationCategoriesWithCompletionHandler:));
    if (!initializer || !query || method_getNumberOfArguments(initializer) != 3 || method_getNumberOfArguments(query) != 3) return NO;
    char *initReturn = method_copyReturnType(initializer);
    char *initArgument = method_copyArgumentType(initializer, 2);
    char *queryReturn = method_copyReturnType(query);
    char *queryArgument = method_copyArgumentType(query, 2);
    BOOL valid = initReturn && initReturn[0] == '@' && initArgument && initArgument[0] == '@'
        && queryReturn && queryReturn[0] == 'v' && queryArgument && strcmp(queryArgument, "@?") == 0;
    free(initReturn); free(initArgument); free(queryReturn); free(queryArgument);
    return valid;
}

/** 只处理设置页指定的应用，不阻塞等待远端 UserNotifications 服务。 */
static void NFQueryRegisteredCategories(void) {
    id raw = NFReadPreference(NFCategoryRequestKey);
    if (![raw isKindOfClass:NSString.class] || ![raw length] || [raw length] > 512 || !NFCanQueryRegisteredCategories()) return;
    NSString *bundle = [raw copy];
    @try {
        UNUserNotificationCenter *center = [[UNUserNotificationCenter alloc] initWithBundleIdentifier:bundle];
        [center getNotificationCategoriesWithCompletionHandler:^(NSSet<UNNotificationCategory *> *categories) {
            @try {
                if (![categories isKindOfClass:NSSet.class]) return;
                NSMutableArray *identifiers = [NSMutableArray array];
                for (UNNotificationCategory *category in categories) {
                    if (![category isKindOfClass:UNNotificationCategory.class]) continue;
                    NSString *identifier = category.identifier;
                    if (identifier.length && identifier.length <= 512) [identifiers addObject:identifier];
                    if (identifiers.count >= 128) break;
                }
                [[NFConfigStore sharedStore] recordCategories:identifiers forBundleID:bundle];
                // 捕获 center 保持初始化对象活到回调完成。
                (void)center;
            } @catch (__unused NSException *exception) {}
        }];
    } @catch (__unused NSException *exception) {}
}

void NFStartRuntime(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NFConfigStore *store = NFConfigStore.sharedStore;
        dispatch_queue_t queue = dispatch_queue_create("com.gainey.fuckios.notifilter.runtime", DISPATCH_QUEUE_SERIAL);
        static int configToken, queryToken, clearToken, probeToken, responseToken;
        notify_register_dispatch([FINotiFilterFeature()[@"notification"] UTF8String], &configToken, queue, ^(int token) {
            [store reload];
        });
        notify_register_dispatch(NFCategoryRequest, &queryToken, queue, ^(int token) {
            NFQueryRegisteredCategories();
        });
        notify_register_dispatch(NFLogsClearRequest, &clearToken, queue, ^(int token) {
            [store flushPending];
        });
        dispatch_async(queue, ^{ [store flushPending]; });
        const char *response = "com.gainey.fuckios.notifilter.daemonProbeResponse";
        if (notify_register_check(response, &responseToken) == NOTIFY_STATUS_OK) {
            notify_register_dispatch("com.gainey.fuckios.notifilter.daemonProbeRequest", &probeToken, queue, ^(int token) {
                uint64_t sequence = 0;
                if (notify_get_state(token, &sequence) != NOTIFY_STATUS_OK || !sequence) return;
                uint64_t state = (sequence << 8) | (1ULL << 0);
                if (NFHasCoreCapabilities()) state |= (1ULL << 2);
                if (notify_set_state(responseToken, state) == NOTIFY_STATUS_OK) notify_post(response);
            });
        }
    });
}

BOOL NFShouldBlockBulletin(id bulletin) {
    @try {
        NFConfigStore *store = NFConfigStore.sharedStore;
        NSDictionary *config = store.config;
        if (![config[@"enabled"] boolValue]) return NO;
        NSDictionary *notification = NFParseBulletin(bulletin);
        if (!notification) return NO;
        NSDictionary *decision = NFEvaluateNotification(notification, config);
        [store recordNotification:notification decision:decision];
        return [decision[@"blocked"] boolValue];
    } @catch (__unused NSException *exception) { return NO; }
}
