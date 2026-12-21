# 剪贴板拦截迁移：第 1 阶段需求与可行性

## 已确认范围

- 目标工程：当前 `FuckiOS` 目录；目前只有项目说明与参考工程，尚无合集工程骨架。
- 参考来源：`FuckClip_副本`，保留该目录及其 Git 工作区作为迁移依据。
- 目标系统：iOS 15–16。
- 打包环境：rootless、roothide；不纳入 rootful。
- 目标仓库：用户提供 `https://github.com/Cail-Gainey/FuckiOS.git`，只读核查为公开空仓库。
- 实机测试环境：用户提供 iOS 16.5.1、Dopamine RootHide；设备型号尚未提供，架构由后续实机信息核对。
- 交付形态：独立剪贴板功能模块、合集单个 deb、系统设置中的单个 PreferenceBundle，不创建独立 App。
- 构建与发布：依照 `AGENT.md`，仅通过 GitHub Actions 打包；本阶段未执行插件打包、提交或发布。

## 拟迁移行为

保留系统级读写拦截：向 `pasted` 注入拦截代码，向 SpringBoard 注入决策界面，不向普通应用注入。

读取与写入各自支持全局默认策略及按应用覆盖。弹窗提供允许一次、拦截、始终允许、始终拦截；保留请求合并、临时决策窗口、超时拦截、锁屏处理和必要的操作日志。设置页只保留功能开关及规则管理所需控件，遵守合集界面要求。

用户随后明确：设置页面合并同类控件；询问弹窗显示本次请求涉及的剪贴板文本，过长时显示省略号。此要求是当前请求的内容预览，不是连续操作日志列表。源读取预览使用上次写入缓存，尚不能证明满足当前文本的准确性要求，需在迁移时补齐。

源实现匹配五类方法：读取项目、检测模式、获取剪贴板对象、保存剪贴板、删除持久剪贴板。能否覆盖目标系统上所有应用的读取路径仍需实机测试，不能据此宣称完全覆盖。

## 兼容性表

私有 API 的“最低版本”未发现可靠引入时间时明确标为未验证。公开 dump 只证明特定系统版本中的方法存在，不证明整个 iOS 15–16 范围或 iOS 16.5.1 已通过测试。所有功能目前均未实机验证。

| 功能 | 目标进程 | 所用 API | 最低版本 | 最高版本 | 依据来源 | 实机验证 |
| --- | --- | --- | --- | --- | --- | --- |
| 核心读写拦截 | pasted | `PBPasteboardServerServicer` 的 `requestItemFromPasteboardWithName:…`、`requestPatternDetectionsFromPasteboardWithName:…`、`pasteboardWithName:…`、`savePasteboard:…`、`deletePersistentPasteboardWithName:…` | 引入版本未验证；15.5 dump 中存在 | 未知；16.0 dump 中存在 | [iOS 15.5 dump][dump15]、[iOS 16.0 dump][dump16] | 待验证 |
| 定位请求客户端 | pasted | `clientToServerConnection` | 引入版本未验证；15.5 dump 中存在 | 未知；16.0 dump 中存在 | [iOS 15.5 dump][dump15]、[iOS 16.0 dump][dump16] | 待验证 |
| 获取与恢复 XPC 上下文 | pasted | `NSXPCConnection.currentConnection`、`exportedObject`、`processIdentifier` | iOS 6.0 | 无已知上限 | [Apple NSXPCConnection 文档][xpc]及 Apple SDK `NSXPCConnection.h` | 待验证 |
| 身份解析与恢复队列 | pasted | 私有 `auditToken`、`_queue`，`SecTask*`、`RBSProcess*`、`proc_pidpath` | 未验证 | 未知 | 参考源码有符号/方法检查；缺少完整版本证据 | 待验证 |
| 拦截弹窗场景 | SpringBoard | `UIWindowScene` | iOS 13.0 | 无已知上限 | [Apple UIWindowScene 文档][scene] | 待验证 |
| SpringBoard 生命周期、锁屏、应用名称与图标 | SpringBoard | `applicationDidFinishLaunching:`、`SBLockScreenManager`、`LSApplicationProxy`、私有图标方法 | 未验证 | 未知 | 参考源码有部分运行时检查；缺少完整版本证据 | 待验证 |
| 按应用配置的设置界面 | Preferences | `PSListController`、`PSSpecifier`、`LSApplicationWorkspace` | 未验证 | 未知 | 参考工程声明与调用；缺少完整版本证据 | 待验证 |
| iOS 原生粘贴授权处理 | pasted | 授权相关私有方法与 `authenticationMessage:` 参数 | 引入版本未验证；15.5 已有此参数 | 未知；16.0 中另有授权请求方法 | [iOS 15.5 dump][dump15]、[iOS 16.0 dump][dump16]；不能将此参数表述为 iOS 16 才新增 | 待验证 |
| SpringBoard 不可用时的通知回退 | pasted | 私有 `CFUserNotificationCreate`、`CFUserNotificationReceiveResponse` | iOS 可用范围未验证 | 未知 | 参考源码通过 `dlsym` 检测；实际进程权限尚未确认 | 待验证 |

[dump15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/usr/libexec/pasted/PBPasteboardServerServicer.h
[dump16]: https://github.com/lechium/iPhoneOS_16.0_20A5303f/blob/f1432fbb84dd339f365fe44c7c4536ba7ca27f1c/usr/libexec/pasted/PBPasteboardServerServicer.h
[xpc]: https://developer.apple.com/documentation/foundation/nsxpcconnection
[scene]: https://developer.apple.com/documentation/uikit/uiwindowscene

## 迁移前必须处理的差异

1. 源工程 daemon 与 SpringBoard 构造器不按功能开关和完整系统范围限制 Hook 安装。关闭后请求直接放行，不等同于关闭时不安装 Hook。合集需在安装前检查开关、系统版本及类/方法签名，并为开关变更提供必要的生效提示。
2. 源工程的 `Shared` 包含剪贴板规则、请求协议和日志类型，不能整体当作合集公共层。真正可复用的偏好、能力检测、路径和日志设施才进入公共层，剪贴板业务归模块所有。
3. 保留源工程已修复的客户端连接来源、异步参数持有、mobile 用户偏好范围、真实/测试请求槽位隔离；旧 README 的兼容与覆盖声明不作为验证结论。
4. 设置需要根据可证实的系统支持范围置灰不支持的功能。`pasted` 中动态方法发现与跨进程能力反馈的具体方案属于下一阶段设计。
5. 源 CI 使用浮动 runner、Action 主版本与未固定的 Theos/SDK 下载，且无 tag Release 流程；合集 CI 需按项目要求重新固定版本、启用缓存并设计构建及发布入口。

## 当前验证证据

2026-12-21 执行参考工程 `bash Tests/run.sh`，退出码为 0，六组测试通过：

- 共享配置、应用规则、IPC 类型/序号、元数据回退和日志容量。
- daemon 决策、一次性/持久规则、100 请求合并、临时窗口及拒绝回调。
- 兼容性诊断限频。
- 客户端连接、缺失或无关上下文、旧服务回退及非法连接。
- 生产设置项工厂和应用/日志导航。
- 生产弹窗请求校验、真实请求身份保留及真实/测试请求调度。

这些测试验证参考实现的部分行为，未编译或执行真实 iOS Hook，也不代表新合集已实现。网络读取了两份固定版本的私有 API dump 和 Apple 官方公开 API 文档，并检查 Apple SDK 的 XPC 声明。

两个只读子代理均因服务返回 429 未完成任务；相关核查已在主线程完成，不声称完成独立评审。

## 阶段结论

可以迁移，但需补齐合集工程、功能启停与能力检查，不能直接复制后视为完成。iOS 16.5.1 + Dopamine RootHide 为优先实机验证环境；rootless 及其他 iOS 15–16 版本仍待验证。

第 1 阶段已获用户确认，进入第 2 阶段设计。本阶段只新增分析文档，未修改功能代码；后续界面要求同步纳入架构设计。
