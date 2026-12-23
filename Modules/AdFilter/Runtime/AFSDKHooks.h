// 广告 SDK 适配只替换已核对的开屏/插屏加载方法，激励广告不安装 Hook。
#pragma once
#import <Foundation/Foundation.h>

/** 扫描并安装当前已加载 SDK 类，重复调用不会重复安装。 */
void AFInstallSDKHooks(void);
