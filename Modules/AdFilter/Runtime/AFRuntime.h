// 运行时启动的完整能力与进程边界，用显式输入验证关闭时零 Hook。
#pragma once
#import <Foundation/Foundation.h>
@class AFConfigStore;
/** 在受支持的第三方主 App 中按启动配置初始化；不支持或关闭时不安装 Hook。 */
void AFInitializeForApplication(NSInteger majorVersion, NSBundle *bundle, AFConfigStore *store);
