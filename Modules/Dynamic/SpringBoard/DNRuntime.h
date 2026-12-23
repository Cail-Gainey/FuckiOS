// 仅 SpringBoard 宿主持有通知对象和窗口。
#pragma once
#import <Foundation/Foundation.h>
/** 注册实时配置与宿主能力探测；关闭功能时也可回应设置页。 */
FOUNDATION_EXPORT void DNStartRuntime(void);
/** 返回 UI 已成功接管通知，失败时 Hook 必须调用原横幅方法。 */
FOUNDATION_EXPORT BOOL DNPresent(id destination, id request);
/** 系统修改已显示的通知时更新相同来源。 */
FOUNDATION_EXPORT BOOL DNModify(id destination, id request);
/** 系统撤回或已读通知时同步内存和界面。 */
FOUNDATION_EXPORT void DNWithdraw(id request);
/** 锁屏开始前立即清空敏感 UI。 */
FOUNDATION_EXPORT void DNHideForLock(void);
