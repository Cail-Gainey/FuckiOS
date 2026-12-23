# App 跳转拦截模块：第 1 阶段需求与可行性分析

## 已确认范围

- 所属工程：当前 `FuckiOS` 多模块合集（单个 deb、系统设置单个 `FuckiOSPrefs.bundle`，不创建独立 App）。
- 模块边界：新增独立功能模块，仅依赖 `Common/` 公共层，不与现有 `Clipboard` 模块互相依赖；支持通过构建参数单独启停或排除。
- 目标系统：iOS 15–16。
- 越狱环境：rootless / roothide。
- 优先实机验证环境：iPhone 14 Pro Max、iOS 16.5.1、Dopamine Roothide。
- 拦截范围：跨 App 跳转（自定义 URL Scheme、Universal Links、跳转至 App Store 如 `itms-apps://` 与 `apps.apple.com`），**仅注入系统进程**，不注入第三方 App（不包含应用内弹出的 `SKStoreProductViewController` 商店页）。
- 交互与策略：默认弹窗询问，展示来源 App、目标 App 及跳转链接；提供「允许一次 / 拦截 / 始终允许 / 始终拦截」，支持全局默认策略、持久化规则与拦截记录；设置界面仅保留必要开关与规则管理控件。
- 规则粒度：弹窗选择「始终允许 / 始终拦截」按「来源 App → 目标 App」配对记忆；设置页同时支持按来源 App 或目标 App 配置默认规则，并保留全局默认策略兜底。
- 系统入口与原生 App：自动放行桌面图标、通知、Spotlight、小组件、控制中心、Siri/快捷指令等系统入口发起的启动；第三方 App 以及 Safari、信息、邮件等 Apple 系统内置 App 发起的跨 App 跳转均纳入拦截（可单独配置规则放行）。

## 技术路线与可行性分析

### 1. 进程与 Hook 点选型对比

在 iOS 15–16 上，跨 App 跳转（URL Scheme、Universal Links、App Store 链接）均由应用或 WebKit 经 LaunchServices（`lsd`）解析路由后，再由 `FBSOpenApplicationService` 请求 `SpringBoard` 内的 FrontBoard 服务（`FBSystemService`）完成目标 App 激活。候选方案对比如下：

| 方案 | 注入进程 | 优点 | 缺点与风险 | 结论 |
| --- | --- | --- | --- | --- |
| Hook `SpringBoard` 的 `FBSystemService`（`_activateBundleID:…`） | 仅 `SpringBoard` | 1. 单进程注入，不注入第三方 App 或 `lsd`；<br>2. 弹窗与拦截同在 `SpringBoard`，无需跨进程弹窗 IPC 与复杂沙盒槽位；<br>3. 方法天然异步（`withResult:`），且已解析出 `source`、`originalSource`、`bundleID` 与 `options`，不依赖挂起后失效的 XPC 线程上下文；<br>4. iOS 15.5 与 iOS 16 头文件签名一致 | 1. 需在恢复调用原实现时切回 `FBSystemService.queue`（满足 `assertOnQueue` 断言）；<br>2. Universal Links 拦截失败后 `lsd` 是否回退 Safari、各系统入口的 `source`/`originalSource`/`__LaunchOrigin` 取值需实机核实 | **主方案（推荐）** |
| Hook `SpringBoard` 的 `FBSystemService`（外层 `openApplication:withOptions:originator:requestID:completion:`） | 仅 `SpringBoard` | 位于最外层 XPC 入口 | 原实现同步依赖 `[BSServiceConnection currentContext]` 获取调用方并校验信任；若挂起等待异步用户确认后再调用 `%orig`，线程上下文已丢失，易导致合法请求校验失败；且与 RootHide 自身在 `SpringBoard` 的 Hook 重叠 | 不推荐作为挂起点 |
| Hook `lsd` 的 `_LSDOpenClient` | `lsd` + `SpringBoard` | 位于 URL 路由解析最前端 | 1. 核查发现 iOS 15.5 与 iOS 16.4 的 `_LSDOpenClient` 签名发生变化（iOS 16.4 在 `openURL:` 与 `performOpenOperationWithURL:` 中新增了 `fileHandle:` 参数）；<br>2. 需要 `lsd` ↔ `SpringBoard` 跨进程弹窗通信与 `lsd` 沙盒通道验证，复杂度与维护成本显著增加 | 不采用 |

### 2. 主方案可行性说明

1. **三类跳转覆盖**：
   - **自定义 URL Scheme**（含 `itms-apps://` / `itms-appss://`）：经 `lsd` 解析后到达 `FBSystemService`，目标为对应 App 或 `com.apple.AppStore`，链接通常位于 `options.url`、`options.dictionary[@"__PayloadURL"]` 或 `__Actions` 中的 `UISOpenURLAction.url`。
   - **Universal Links**（含 `https://apps.apple.com/...`）：经 `lsd` 匹配目标 App 后拉起目标 App，链接通常位于 `options.dictionary[@"__AppLink4LS"]`（`LSAppLink.URL`）、`__Actions` 中的 `UISActivityContinuationAction`（`activityType` 为 `NSUserActivityTypeBrowsingWeb`，`userActivityData` 归档 `UAUserActivityInfo.webpageURL`）或 `UISOpenURLAction.url`。
   - **纯应用拉起（无 URL）**：少数跨 App 激活不附带 URL，此时 `bundleID` 与 `originalSource` 仍可识别，弹窗可展示“无链接（直接拉起应用）”并按规则决策。
2. **来源识别与系统入口放行**：
   - `_activateBundleID:requestID:isTrusted:options:source:originalSource:withResult:` 同时传入直接调用方 `source`（常见为 `lsd`）与原始发起方 `originalSource`（实际触发跳转的源 App `FBProcess`）。
   - 若 `originalSource` 为空或为系统 UI 入口进程（如 `SpringBoard`、桌面图标启动不经此外部请求、锁屏/通知/小组件/Spotlight/Siri/快捷指令等），以及同 App 自跳（来源与目标 `bundleIdentifier` 相同），默认直接放行。
   - 若 `originalSource` 为第三方 App 或 Safari（`com.apple.mobilesafari`）、`SafariViewService`（`com.apple.SafariViewService`）、信息、邮件等系统内置 App，则进入规则判定。
3. **异步拦截与安全回调**：
   - 规则命中「放行」时同步直接调用 `%orig`。
   - 规则命中「拦截」时，不调用 `%orig`（有意阻断跳转，将在代码中注明原因），直接向 `withResult:` 回调取消错误（`NSError`），使调用方正常收到打开失败结果而不挂死。
   - 规则命中「询问」时，挂起本次调用并在主线程展示 SpringBoard 确认卡片（带超时保护与锁屏处理）；用户选择允许后，通过 `[self.queue performAsync:^{ ... }]` 切回 `FBSystemService` 串行队列执行 `%orig`；选择拦截或超时则回调取消错误。

### 3. 已知边界与待实机验证项

1. **Universal Links 拦截后的回退行为**：拦截 `https://` Universal Link 时，向 `lsd` 返回错误是否会触发系统在部分场景下回退打开 Safari（非 `universalLinksOnly` 路径），需在 iOS 16.5.1 实机验证。
2. **系统入口标识核对**：通知、小组件、Spotlight、控制中心、快捷指令、Siri、SFSafariViewController 等入口在 `FBSystemService` 中对应的 `source`、`originalSource` 与 `options.dictionary[@"__LaunchOrigin"]` 具体取值无官方文档，需实机日志核实，避免误拦截系统入口或漏拦。
3. **载荷字段完整覆盖**：不同系统版本和 App 触发跳转时，链接可能出现在 `__PayloadURL`、`__AppLink4LS`、`UISOpenURLAction`、`UISActivityContinuationAction` 等不同字段，需结合实机样本校验优先级与容错提取。
4. **锁屏与超时保护**：锁屏状态下不可弹出未解锁界面阻塞前台启动流程，需提供明确策略（如锁屏默认拦截或放行）及询问超时默认拦截机制，避免调用方永久等待回调。
5. **与 RootHide 共存**：核查开源 `roothide/Bootstrap-basebin` 可知其在 `SpringBoard` 中 Hook 了 `FBSystemService` 的外层 `openApplication:…`，本模块采用内层 `_activateBundleID:…` 预期无直接覆盖冲突，但仍需在 Dopamine Roothide 实机验证。

## 版本兼容性表

私有 API 无 Apple 官方版本声明，“最低版本”与“最高版本”均如实标注证据范围，未核查到明确引入版本时标记为“未验证”；所有条目均未经实机确认，统一标记为“待验证”。

| 功能 | 目标进程 | 所用 API | 最低版本 | 最高版本 | 依据来源 | 实机验证 |
| --- | --- | --- | --- | --- | --- | --- |
| 核心跨 App 跳转拦截与队列恢复 | SpringBoard | `FBSystemService` 的 `_activateBundleID:requestID:isTrusted:options:source:originalSource:withResult:`、`queue`；`FBSSerialQueue` 的 `performAsync:` | 引入版本未验证；15.5 dump 中存在 | 未知；16.x dump 中存在 | [iOS 15.5 FBSystemService.h][fb15]、[iOS 16 FBSystemService.h][fb16]、[iOS 15.5 FBSSerialQueue.h][q15]、[iOS 16 FBSSerialQueue.h][q16] | 待验证 |
| 识别发起进程与激活选项 | SpringBoard | `FBProcess` 的 `bundleIdentifier`、`pid`、`isApplicationProcess`、`isExtensionProcess`；`FBSOpenApplicationOptions` 的 `dictionary`、`url` | 引入版本未验证；15.5 dump 中存在 | 未知；16.x dump 中存在 | [iOS 15.5 FBProcess.h][proc15]、[iOS 16 FBProcess.h][proc16]、[iOS 15.5 FBSOpenApplicationOptions.h][opt15]、[iOS 16 FBSOpenApplicationOptions.h][opt16] | 待验证 |
| 提取 URL Scheme 与 Universal Links 载荷（私有） | SpringBoard | `UISOpenURLAction`（`url`、`workspaceOriginatingProcess`）、`UISActivityContinuationAction`（`activityType`、`userActivityData`）、`UAUserActivityInfo`（`webpageURL`）、`LSAppLink`（`URL`） | 引入版本未验证；15.5 dump 中存在 | 未知；16.x dump 中存在 | [iOS 15.5 UISOpenURLAction.h][act15]、[iOS 16 UISOpenURLAction.h][act16]、[iOS 15.5 UISActivityContinuationAction.h][uac15]、[iOS 16 UISActivityContinuationAction.h][uac16]、[iOS 15.5 UAUserActivityInfo.h][uai15]、[iOS 16 UAUserActivityInfo.h][uai16]、[iOS 15.5 LSAppLink.h][al15]、[iOS 16 LSAppLink.h][al16] | 待验证 |
| 提取与反序列化链接（公开） | SpringBoard | `NSURL`、`NSUserActivityTypeBrowsingWeb`、`NSKeyedUnarchiver` 的 `unarchivedObjectOfClass:fromData:error:` | `NSURL` iOS 2.0、`NSUserActivity` iOS 8.0、`unarchivedObjectOfClass:` iOS 11.0 | 无已知上限 | Apple iOS SDK `NSURL.h`、`NSUserActivity.h`、`NSKeyedArchiver.h` | 待验证 |
| 弹窗场景呈现 | SpringBoard | `UIWindowScene` | iOS 13.0 | 无已知上限 | Apple iOS SDK `UIWindowScene.h` | 待验证 |
| SpringBoard 启动、锁屏检测、应用名与图标 | SpringBoard | `SpringBoard.applicationDidFinishLaunching:`、`SBLockScreenManager`（`sharedInstanceIfExists`、`isUILocked`、`isLockScreenVisible`）、`LSApplicationProxy`（`applicationProxyForIdentifier:`）、`UIImage._applicationIconImageForBundleIdentifier:format:scale:` | 未验证（`SBLockScreenManager` / `SpringBoard` 15.5 dump 存在，`LSApplicationProxy` 15.5 与 16.x dump 存在；图标私有方法缺少完整 dump 证据） | 未知 | [iOS 15.5 SBLockScreenManager.h][ls15]、[iOS 15.5 SpringBoard.h][sb15]、[iOS 15.5 LSApplicationProxy.h][lap15]、[iOS 16 LSApplicationProxy.h][lap16]；运行时检查方法存在性并提供文本/默认图标回退 | 待验证 |
| 偏好持久化与跨进程通知 / 能力探测 | SpringBoard / Preferences | `CFPreferencesCopyValue`、`CFPreferencesSetValue`、`CFPreferencesSynchronize`、`notify_post`、`notify_register_dispatch`、`notify_get_state`、`notify_set_state` | `notify_set_state` / `notify_get_state` iOS 2.0、`notify_register_dispatch` iOS 3.2、`CFPreferences*` iOS 2.0+ | 无已知上限 | Apple iOS SDK `CFPreferences.h`、`usr/include/notify.h` | 待验证 |
| 设置页与已安装应用列表 | Preferences | `PSListController`、`PSSpecifier`、`LSApplicationWorkspace`（`defaultWorkspace`、`allInstalledApplications`）、`LSApplicationProxy` | 未验证（`LSApplicationWorkspace` / `LSApplicationProxy` 15.5 与 16.x dump 存在；`Preferences.framework` 缺少完整版本 dump 证据） | 未知 | [iOS 15.5 LSApplicationWorkspace.h][law15]、[iOS 16 LSApplicationWorkspace.h][law16]；沿用合集现有设置页机制 | 待验证 |
| （备选已放弃）`lsd` 拦截入口参考 | lsd | `_LSDOpenClient` 的 `openURL:options:completionHandler:`（15.5）与 `openURL:fileHandle:options:completionHandler:`（16.4） | 引入版本未验证；15.5 → 16.4 签名已变化 | 未知 | [iOS 15.5 _LSDOpenClient.h][lsd15]、[iOS 16.4 _LSDOpenClient.h][lsd164]（仅作放弃依据，不启用） | 不适用 |

[fb15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/FrontBoard/FBSystemService.h
[fb16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/PrivateFrameworks/FrontBoard.framework/FBSystemService.h
[q15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/FrontBoardServices/FBSSerialQueue.h
[q16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/PrivateFrameworks/FrontBoardServices.framework/FBSSerialQueue.h
[proc15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/FrontBoard/FBProcess.h
[proc16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/PrivateFrameworks/FrontBoard.framework/FBProcess.h
[opt15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/FrontBoardServices/FBSOpenApplicationOptions.h
[opt16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/PrivateFrameworks/FrontBoardServices.framework/FBSOpenApplicationOptions.h
[act15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/UIKitServices/UISOpenURLAction.h
[act16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/PrivateFrameworks/UIKitServices.framework/UISOpenURLAction.h
[uac15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/UIKitServices/UISActivityContinuationAction.h
[uac16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/PrivateFrameworks/UIKitServices.framework/UISActivityContinuationAction.h
[uai15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/UserActivity/UAUserActivityInfo.h
[uai16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/PrivateFrameworks/UserActivity.framework/UAUserActivityInfo.h
[al15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/Frameworks/CoreServices/LSAppLink.h
[al16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/Frameworks/CoreServices.framework/LSAppLink.h
[ls15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/SpringBoard/SBLockScreenManager.h
[sb15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/PrivateFrameworks/SpringBoard/SpringBoard.h
[lap15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/Frameworks/CoreServices/LSApplicationProxy.h
[lap16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/Frameworks/CoreServices.framework/LSApplicationProxy.h
[law15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/Frameworks/CoreServices/LSApplicationWorkspace.h
[law16]: https://github.com/qingralf/iOS16-Runtime-Headers/blob/419e481cabff3393288aaa436f2d98e27bc2ed57/Frameworks/CoreServices.framework/LSApplicationWorkspace.h
[lsd15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/System/Library/Frameworks/CoreServices/_LSDOpenClient.h
[lsd164]: https://github.com/lechium/iPhone_OS_16.4_20E247/blob/6e936b9f702d6d5746430d3d918709479dffafb5/System/Library/Frameworks/CoreServices/_LSDOpenClient.h

## 运行时兼容与安全约束

1. **版本与能力双校验**：模块加载前先校验系统主版本处于 `15 <= major < 17` 且总开关已启用；关闭或版本不支持时不安装任何 Hook。
2. **方法签名校验**：安装核心 Hook 前同时验证 `FBSystemService` 类、`_activateBundleID:requestID:isTrusted:options:source:originalSource:withResult:` 方法签名（7 个字长参数 + `void` 返回）以及 `queue` / `performAsync:` 存在性；签名不符时跳过安装并限频记录诊断日志。
3. **设置页置灰联动**：`SpringBoard` 侧即使功能关闭也仅注册轻量的能力探测通知监听（不安装跳转拦截 Hook），向合集首页回报核心类/方法是否齐备；系统不支持或探测失败时，设置总开关置灰且禁止写入开启状态。
4. **原实现与崩溃防护**：所有可选能力（应用名称、图标、锁屏状态、URL 反序列化）均做空值、类型和异常保护，缺失时安全回退；允许路径必须回到 `FBSystemService.queue` 调用 `%orig`，拦截路径有意跳过 `%orig` 并以取消错误回调 `withResult:`。

## 阶段结论

方案可行：仅注入 `SpringBoard` 单进程即可统一拦截 URL Scheme、Universal Links 与 App Store 跨 App 跳转，架构简洁且满足合集模块隔离规范。全部功能与边界项当前均为“待验证”，将在后续实机（iPhone 14 Pro Max、iOS 16.5.1、Dopamine Roothide）重点验证。

本阶段仅产出分析文档，未编写功能代码。待用户确认后进入第 2 阶段（架构设计）。
