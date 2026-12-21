// 剪贴板模块：迁移原实现，保留读写策略、异步回调与异常回退。
#import "NotificationStateShim.h"

static NSMutableDictionary<NSNumber *, NSString *> *tokenNames;
static NSMutableDictionary<NSString *, NSNumber *> *states;
static int nextToken;
static BOOL writesAllowed = YES;

/** 保留令牌直到测试进程退出，匹配生产缓存的生命周期。 */
static void FCInitializeNotificationStates(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tokenNames = [NSMutableDictionary dictionary];
        states = [NSMutableDictionary dictionary];
    });
}

uint32_t FCTestStateRegister(const char *name, int *token) {
    FCInitializeNotificationStates();
    @synchronized (tokenNames) {
        *token = ++nextToken;
        tokenNames[@(*token)] = [NSString stringWithUTF8String:name];
    }
    return NOTIFY_STATUS_OK;
}

uint32_t FCTestStateGet(int token, uint64_t *state) {
    FCInitializeNotificationStates();
    @synchronized (tokenNames) {
        NSString *name = tokenNames[@(token)];
        if (!name) return NOTIFY_STATUS_INVALID_TOKEN;
        *state = [states[name] unsignedLongLongValue];
    }
    return NOTIFY_STATUS_OK;
}

uint32_t FCTestStateSet(int token, uint64_t state) {
    FCInitializeNotificationStates();
    @synchronized (tokenNames) {
        NSString *name = tokenNames[@(token)];
        if (!name || !writesAllowed) return NOTIFY_STATUS_INVALID_TOKEN;
        states[name] = @(state);
    }
    return NOTIFY_STATUS_OK;
}

void FCTestSetNamedNotificationState(NSString *name, uint64_t state) {
    FCInitializeNotificationStates();
    @synchronized (tokenNames) { states[name] = @(state); }
}

NSDictionary<NSString *, NSNumber *> *FCTestNotificationStates(void) {
    FCInitializeNotificationStates();
    @synchronized (tokenNames) { return [states copy]; }
}

void FCTestAllowNotificationWrites(BOOL allowed) {
    writesAllowed = allowed;
}
