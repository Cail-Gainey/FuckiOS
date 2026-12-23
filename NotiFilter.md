# NotiFilter 越狱通知过滤插件开发文档

版本 0.1（草案）· 2026-12-22

## 1. 目标与范围

按 App 管理通知，过滤营销推送，保留验证码、订单、支付、安全等核心通知。原则是**宁可漏拦，不可误杀**。

首版包含：按 App 开关、类别黑名单、关键词黑白名单、拦截记录、仅记录模式。首版不包含：云端规则、机器学习分类、角标修正。

待确认：目标 iOS 版本、设备型号、越狱类型。本文暂按 rootless 环境编写。

## 2. 总体架构

| 模块 | 职责 |
| --- | --- |
| Tweak（注入 SpringBoard） | 在通知发布前拦截 |
| RuleEngine | 根据规则给出放行或拦截结果 |
| Preferences（PreferenceLoader） | 设置界面与规则编辑 |
| Store | 保存规则和拦截记录 |

处理流程：通知到达 → 读取 Bundle ID、类别、标题和正文 → 规则判断 → 放行，或丢弃并记录。

## 3. 过滤规则

按以下顺序判断，命中即停止：

1. 总开关关闭，或该 App 未启用过滤：放行
2. 命中白名单关键词：放行
3. 命中类别黑名单：拦截
4. 命中营销关键词：拦截
5. 其他情况：放行

默认白名单：验证码、订单、支付、安全、登录。默认营销词：优惠券、限时、秒杀、大促。

插件读取配置或解析通知出错时，一律放行。

## 4. 配置与数据

规则用偏好设置域 `com.example.notifilter` 保存：

| 键 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| enabled | Bool | true | 总开关 |
| logOnly | Bool | true | 只记录，不拦截 |
| enabledApps | Array | 空 | 启用过滤的 Bundle ID |
| allowWords | Array | 见第 3 节 | 白名单关键词 |
| blockWords | Array | 见第 3 节 | 营销关键词 |
| blockCategories | Dictionary | 空 | Bundle ID 对应的类别列表 |

拦截记录包含时间、Bundle ID、类别、标题和命中规则，仅存本机，最多 500 条，支持一键清空。验证码类通知不写入记录。

## 5. 工程结构

```
NotiFilter/
  Makefile
  control
  NotiFilter.plist      注入目标：com.apple.springboard
  Tweak.x               Hook 入口
  RuleEngine.h/.m       规则判断
  Prefs/                设置界面
```

编译安装：`make package install THEOS_PACKAGE_SCHEME=rootless`

## 6. Hook 点

候选方法为 `BBServer` 的 `publishBulletin:destinations:`。这是私有 API，名称和签名随系统版本变化，编码前必须用目标系统的头文件核对，并确认本地通知和远程推送都会经过它。

## 7. 开发计划

| 阶段 | 内容 | 完成标准 |
| --- | --- | --- |
| M1 | 验证 Hook 点，仅记录 | 能稳定取到各 App 通知字段 |
| M2 | 规则引擎 | 样本判断结果符合预期 |
| M3 | 设置界面 | 修改规则后无需注销即生效 |
| M4 | 拦截记录与打包 | 通过第 8 节测试 |

## 8. 测试要点

- 验证码、支付、订单通知必须全部放行
- 同时含白名单词和营销词时应放行
- 锁屏、横幅、通知中心的表现一致
- 重启和注销后配置仍有效
- 高频通知下 SpringBoard 无卡顿、无崩溃

## 9. 风险与应对

| 风险 | 应对 |
| --- | --- |
| SpringBoard 崩溃进入安全模式 | 检查空值和类型，保留总开关 |
| 系统升级导致 Hook 失效 | 限定支持的版本范围 |
| 误拦重要通知 | 默认仅记录，拦截记录可回查 |
| 通知内容泄露 | 不联网，正式版不输出正文日志 |

## 10. 类别读取与开关（新增需求）

设置页列出各 App 的通知类别，每个类别一个开关。类别来自两个来源，合并去重：

1. 已注册类别：在 SpringBoard 中用私有初始化方法 `initWithBundleIdentifier:` 创建目标 App 的 `UNUserNotificationCenter`，再调用 `getNotificationCategoriesWithCompletionHandler:`。可行性需在目标系统上验证。
2. 实际出现的类别：拦截点记录每条通知的类别 ID 和一条示例标题。

类别只有 ID，没有中文名称，因此界面显示 ID、示例标题，并允许自定义备注。没有类别的通知归为“未分类”，继续按关键词过滤。

关闭的类别写入 `blockCategories`，白名单关键词仍然优先放行。M1 阶段需先验证来源 1。
