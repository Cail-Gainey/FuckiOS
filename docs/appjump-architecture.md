# App 跳转拦截模块：第 2 阶段架构设计

## 设计范围

依据第 1 阶段已确认需求与可行性分析（[appjump-feasibility.md](appjump-feasibility.md)），在现有 `FuckiOS` 合集架构下新增独立模块 `AppJump`（显示名“应用跳转拦截”）：

- 目标系统与环境：iOS 15–16（`15 <= major < 17`），支持 rootless 与 roothide，优先实机环境为 iPhone 14 Pro Max、iOS 16.5.1、Dopamine Roothide。
- 仅注入单个系统进程 `SpringBoard`，不注入 `lsd` 或任何第三方 App。
- 沿用 Objective-C、Logos 与 Theos，不引入 Swift 或额外第三方运行时依赖；模块与 `Clipboard` 零互相依赖，仅单向依赖 `Common/`。

## 目录与构建边界

```text
FuckiOS/
├── Common/
│   ├── FIFeatureCatalog.h             # 唯一功能元数据来源（新增 FIAppJumpFeature）
│   ├── FIPreferencesIO.h              # 参数化 CFPreferences 读写
│   ├── FICompatibility.h              # 系统范围、方法签名检查与限频诊断
│   └── FIPaths.h                      # rootless / roothide 路径处理
├── Modules/
│   ├── Clipboard/                     # 原有剪贴板模块（保持独立）
│   └── AppJump/
│       ├── Makefile                   # 独立 Theos aggregate subproject (SUBPROJECTS = SpringBoard)
│       ├── Shared/                    # 模块私有共享层（仅依赖 Common/）
│       │   ├── AJTypes.h              # 枚举、通知名、偏好键、规则与日志数据结构
│       │   ├── AJPreferencesIO.h      # 绑定模块偏好域与 mobile 用户到 Common/FIPreferencesIO.h
│       │   ├── AJConfigStore.h/.m     # 配置、配对/来源/目标规则与日志持久化
│       │   └── AJRuleEngine.h/.m      # 规则优先级判定、系统入口放行、临时窗口与 URL 截断
│       ├── SpringBoard/               # 仅注入 com.apple.springboard
│       │   ├── Makefile               # TWEAK_NAME = FuckiOSAppJump
│       │   ├── FuckiOSAppJump.plist   # Filter: Bundles = ("com.apple.springboard")
│       │   ├── AJSpringBoardHeaders.h # FrontBoard / UIKitServices / UserActivity / SpringBoard 私有声明
│       │   ├── AJRequestParser.h/.m   # 提取来源/目标 BundleID、LaunchOrigin、URL 与跳转类型
│       │   ├── AJPromptViewController.h/.m # SpringBoard 询问卡片（来源 → 目标、类型标签、链接、4 按钮、倒计时）
│       │   ├── AJPromptManager.h/.m   # 弹窗排队、同请求合并、锁屏处理、测试弹窗与能力探测响应
│       │   └── Tweak.xm               # %ctor 开关/版本/签名门控 + %hook FBSystemService
│       ├── Settings/                  # 链接进唯一 FuckiOSPrefs.bundle（受 FI_HAS_APPJUMP 控制）
│       │   ├── AJPreferencesHeaders.h
│       │   ├── AJAppInfo.h/.m         # 已安装应用枚举与图标缓存（模块内独立）
│       │   ├── AJRootListController.h/.m
│       │   ├── AJRuleListController.h/.m
│       │   ├── AJAppListController.h/.m
│       │   ├── AJAppDetailController.h/.m
│       │   └── AJLogListController.h/.m
│       └── Tests/                     # 本机可运行 Objective-C 回归测试（不依赖 Theos）
│           ├── run.sh
│           ├── AJRuleEngineTests.m
│           └── AJRequestParserTests.m
├── Prefs/
│   ├── Makefile                       # 根据 FI_HAS_CLIPBOARD / FI_HAS_APPJUMP 条件链接设置控制器
│   └── FIRootListController.m         # 合集首页：按模块元数据统一探测能力与控制总开关
└── Makefile                           # FI_MODULES ?= Clipboard AppJump
```

顶层通过 `FI_MODULES` 控制参与构建的模块：
- `FI_MODULES=''`：空合集包，仅包含 `FuckiOSPrefs.bundle`，零 tweak dylib。
- `FI_MODULES='Clipboard'` 或 `FI_MODULES='AppJump'`：仅构建所选模块及其设置页与首页入口。
- 默认 `FI_MODULES='Clipboard AppJump'`：输出单个 deb，包含 `FuckiOSClipboardDaemon.dylib`、`FuckiOSClipboardUI.dylib`、`FuckiOSAppJump.dylib` 与唯一 `FuckiOSPrefs.bundle`。

## 依赖方向与公共层扩展

```mermaid
flowchart LR
    SB[AppJump / SpringBoard] --> S[AppJump / Shared]
    SET[FuckiOSPrefs 中的 AppJump 设置] --> S
    S --> C[Common]
    SB --> C
    ROOT[合集首页 FIRootListController] --> C
```

公共层仅做最小必要扩展，不反向依赖任何模块类：
1. `Common/FIFeatureCatalog.h`：
   - 新增 `FI_HAS_APPJUMP` 宏与 `FIAppJumpFeature()` 元数据（标识 `appjump`、名称 `应用跳转拦截`、版本 `[15, 17)`、偏好域 `com.gainey.fuckios.appjump`、用户 `mobile`、配置键 `FuckiOS.AppJump.Config.v1`、默认启用 `@YES`、控制器类名 `AJRootListController`、通知名 `com.gainey.fuckios.appjump.configChanged`、探测掩码 `probeRequiredMask`）。
   - `FIBuiltFeatures()` 按 `FI_HAS_CLIPBOARD` 与 `FI_HAS_APPJUMP` 动态组合数组。
2. `Prefs/FIRootListController.m`：
   - 依据每个功能元数据中的 `probeRequiredMask` 判定探测响应是否满足核心能力；仅当元数据标记 `wakePasteboard` 为 `@YES` 时触发剪贴板元数据唤醒，避免在不含剪贴板模块时触发无关访问。

## 运行时数据流与 Hook 机制

```mermaid
sequenceDiagram
    participant Src as 来源 App / lsd
    participant FB as SpringBoard (FBSystemService)
    participant P as AJRequestParser + AJRuleEngine
    participant UI as AJPromptManager / ViewController
    Src->>FB: _activateBundleID:requestID:isTrusted:options:source:originalSource:withResult:
    FB->>P: 提取来源/目标/URL/类型/LaunchOrigin
    alt 未启用 / 系统入口 / 同 App 自跳 / 规则放行 / 临时放行命中
        P-->>FB: 放行
        FB->>FB: 立即调用 %orig
    else 规则拦截 / 锁屏自动拦截 / 临时拦截命中
        P-->>FB: 拦截（记日志）
        FB-->>Src: result(cancelledError)（有意跳过 %orig）
    else 需要询问
        FB->>UI: 挂起并派发主线程询问（合并同来源→目标请求）
        UI->>UI: 展示卡片（超时自动拦截）
        alt 允许一次 / 始终允许
            UI->>FB: [self.queue performAsync:^{ %orig; }]
        else 拦截 / 始终拦截 / 超时
            UI->>FB: [self.queue performAsync:^{ result(cancelledError); }]
        end
    end
```

### 规则匹配优先级

按以下固定顺序判定，命中即返回：
1. **模块开关**：关闭时放行（启动时关闭则根本不安装 Hook；运行中关闭则直接 `%orig`）。
2. **基础放行检查**：目标 `bundleID` 为空、同 App 自跳（`sourceBundleID == targetBundleID`）、或无法识别真实来源且属于系统入口时放行。
3. **系统入口放行**：默认放行桌面（`SpringBoard`）、通知、Spotlight、小组件、控制中心、Siri 与快捷指令等系统入口进程及系统 `LaunchOrigin`；对第三方 App 及 Safari（`com.apple.mobilesafari` / `com.apple.SafariViewService`）、信息、邮件等系统内置 App 发起的跨 App 跳转执行拦截判定。
4. **跳转类型开关**：分别支持开关 URL Scheme（含 `itms-apps://`）、Universal Links（含 `apps.apple.com`）与无链接直接拉起（默认均开启）。
5. **精确配对规则**（`pairRules["<sourceBundleID>-><targetBundleID>"]`）：支持「询问 / 始终允许 / 始终拦截」。弹窗点击「始终允许 / 始终拦截」写入此配对规则。
6. **来源 App 默认规则**（`sourceRules[sourceBundleID]`）：未命中配对规则时生效。
7. **目标 App 默认规则**（`targetRules[targetBundleID]`）：未命中来源规则时生效。
8. **全局默认策略**（`defaultPolicy`）：默认「询问」。
9. **临时决策窗口**（默认 3 秒）：用户选择「允许一次」或「拦截」后，短时间内同一「来源 App → 目标 App」重复触发复用该结果，避免广告 SDK 连续高频触发多个弹窗。

### 线程与崩溃防护

- `FBSystemService._activateBundleID:…` 内部断言运行在 `self.queue`（`FBSSerialQueue`）；异步决策返回后统一通过 `[self.queue performAsync:^{ ... }]` 切回原串行队列再调用 `%orig` 或 `result(error)`。
- 保留强引用持有 `bundleID`、`requestID`、`options`、`source`、`originalSource` 与 `result` block 的副本（`[result copy]`），防止异步期间对象释放或悬空。
- 当锁屏且开启「锁屏时拦截」时，不展示弹窗直接回调拦截并记录日志。
- 若 `SpringBoard` UI 异常无法呈现窗口，安全降级回调拦截错误，绝不丢弃 `result` 回调或导致调用方死等。

### 启用与能力探测

- `%ctor` 执行顺序：
  1. 检查 `FIFeatureSupportsMajorVersion(FIAppJumpFeature(), major)`，不支持直接返回。
  2. 注册轻量 Darwin 能力探测监听（`com.gainey.fuckios.appjump.daemonProbeRequest` → `com.gainey.fuckios.appjump.daemonProbeResponse`），回报位掩码：`Alive (1<<0)`、`HooksInstalled (1<<1)`、`CoreAPIAvailable (1<<2)`。
  3. 检查总开关 `[AJConfigStore sharedStore].enabled`，关闭则直接返回，**不安装任何 Hook**。
  4. 校验 `FBSystemService` 存在、`_activateBundleID:requestID:isTrusted:options:source:originalSource:withResult:` 满足 `FIMethodHasWordArguments(method, 7)`、`queue` 与 `FBSSerialQueue.performAsync:` 存在；校验通过后才调用 `%init`。

## 设置界面设计

严格遵守 `AGENT.md` 极简规范（仅保留功能名称、开关及必要操作提示，不加功能介绍、装饰或说明脚注）：
- **合集首页（`FIRootListController`）**：“应用跳转拦截”分组，包含总开关（注销提示“修改开关后注销生效”，不支持或探测未就绪时置灰）与「规则与记录」入口。
- **模块首页（`AJRootListController`）**，合并为三组：
  1. **跳转规则**：全局默认策略（询问 / 始终允许 / 始终拦截）、拦截 URL Scheme、拦截 Universal Links、拦截无链接拉起、配对规则（查看/编辑/删除/新增「来源 → 目标」）、应用默认规则（按 App 设置作为来源/目标的默认策略）。
  2. **弹窗**：超时拦截（10/15/20/30 秒）、临时决策窗口（关闭/1/3/5/10 秒）、锁屏时拦截。
  3. **记录与管理**：记录跳转日志开关、跳转记录列表、测试弹窗、重置跳转规则（带确认弹窗）。

## 配置域与通知隔离

- 偏好域：`com.gainey.fuckios.appjump`（用户 `mobile`）。
- 偏好键：`FuckiOS.AppJump.Config.v1`、`FuckiOS.AppJump.Logs.v1`。
- Darwin 通知：
  - `com.gainey.fuckios.appjump.configChanged`
  - `com.gainey.fuckios.appjump.testPromptRequest`
  - `com.gainey.fuckios.appjump.dismissTestPrompt`
  - `com.gainey.fuckios.appjump.daemonProbeRequest`
  - `com.gainey.fuckios.appjump.daemonProbeResponse`
- 与 `Clipboard` 的域、键、通知名完全隔离，无任何共享可变状态。

## 打包与校验更新

- `Makefile`：`FI_MODULES ?= Clipboard AppJump`，新增 `FI_HAS_APPJUMP`，在 `after-stage` 对 `FuckiOSAppJump.dylib` 执行 ad-hoc 签名。
- `Prefs/Makefile`：按 `FI_HAS_APPJUMP` 条件编译 `Modules/AppJump/Settings/*.m` 与 `Modules/AppJump/Shared/*.m`。
- `scripts/check_project.py`：同步校验 `Modules/AppJump/**/*.plist`、无旧配置残留及公共层无反向依赖。
- `scripts/verify_package.py`：校验完整包包含 `FuckiOSClipboardDaemon.dylib`、`FuckiOSClipboardUI.dylib`、`FuckiOSAppJump.dylib`，且 `FuckiOSAppJump.plist` 仅过滤 `com.apple.springboard`、为通用 `arm64/arm64e` 且通过 `codesign` 校验。
