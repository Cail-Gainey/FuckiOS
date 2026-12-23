// 通知上岛的配置与有界状态机；不持久化通知正文或验证码。
#pragma once
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/** 返回 Dynamic.md 约定的默认设置。 */
FOUNDATION_EXPORT NSDictionary *DNDefaultConfig(void);
/** 校验配置；损坏数据返回 nil，使运行时恢复系统横幅。 */
FOUNDATION_EXPORT NSDictionary * _Nullable DNNormalizedConfig(id _Nullable value);
/** 从短信中提取关键词附近的验证码，排除日期、金额和长号码片段。 */
FOUNDATION_EXPORT NSString * _Nullable DNVerificationCode(NSString *text);
/** 仅支持本项目 iOS 16 范围内出厂带灵动岛的设备。 */
FOUNDATION_EXPORT BOOL DNDeviceSupported(NSInteger major, NSString *machine);
/** 获取设备硬件标识，供设置和宿主使用相同判断。 */
FOUNDATION_EXPORT NSString *DNMachineIdentifier(void);

/** 单个来源的最新通知与合并计数；请求对象仅留在 SpringBoard 内存。 */
@interface DNNotice : NSObject <NSCopying>
@property (nonatomic, copy) NSString *bundle;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *body;
@property (nonatomic, copy, nullable) NSString *code;
@property (nonatomic, strong, nullable) id request;
@property (nonatomic, strong) NSMutableSet<NSString *> *identifiers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DNNotice *> *records;
@property (nonatomic) NSTimeInterval received;
@property (nonatomic) NSTimeInterval deadline;
@end

/** 主副岛与 FIFO 队列；仅主线程访问，容量不足时交回原横幅。 */
@interface DNState : NSObject <NSCopying>
@property (nonatomic, strong, readonly, nullable) DNNotice *main;
@property (nonatomic, strong, readonly, nullable) DNNotice *secondary;
@property (nonatomic, copy, readonly) NSArray<DNNotice *> *pending;
@property (nonatomic) BOOL dual;
/** 接收最新通知；同来源合并，重复请求不增加数量。 */
- (BOOL)accept:(DNNotice *)notice now:(NSTimeInterval)now config:(NSDictionary *)config;
/** 关闭来源并按顺序补位。 */
- (void)dismissBundle:(NSString *)bundle;
/** 系统撤回或已读时移除对应通知标识。 */
- (void)withdrawIdentifier:(NSString *)identifier;
/** 交换主副岛。 */
- (void)swap;
/** 过期通知退场；普通排队通知从首次可见时开始计时。 */
- (void)expireAt:(NSTimeInterval)now config:(NSDictionary *)config;
/** 清空所有通知内存。 */
- (void)clear;
@end
NS_ASSUME_NONNULL_END
