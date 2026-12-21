# 剪贴板拦截迁移：第 2 阶段架构设计

## 设计范围

第 1 阶段已获用户确认：iOS 15–16、rootless + roothide，优先实机环境为 iOS 16.5.1 + Dopamine RootHide。本文件设计合集与剪贴板模块的接入；功能实现、工程骨架和 CI 配置留到各自获确认的后续阶段。

新增界面要求已确认：设置页面合并同类控件；询问弹窗显示本次请求涉及的剪贴板文本，过长时显示省略号。

沿用 Objective-C、Logos 和 Theos，不引入 Swift 桥接或新增运行时依赖。保留参考工程连续的业务流程与既有修复，不将流程改造成大量单次调用的辅助类。

## 目录与构建边界

```text
FuckiOS/
├── AGENT.md
├── Makefile                         # 聚合模块与唯一 PreferenceBundle
├── control                          # com.gainey.fuckios，单个 deb
├── Common/
│   ├── FIFeatureCatalog.h            # 唯一功能元数据来源
│   ├── FIPreferencesIO.h             # 参数化 CFPreferences 读写
│   ├── FICompatibility.h             # 系统范围、方法签名与限频诊断
│   └── FIPaths.h                     # rootless / roothide 路径处理
├── Modules/
│   └── Clipboard/
│       ├── Makefile                  # 独立 Theos aggregate subproject
│       ├── Shared/                   # 剪贴板业务私有共享代码
│       │   ├── FCTypes.h
│       │   ├── FCConfigStore.h/.m
│       │   ├── FCIPCProtocol.h/.m
│       │   └── FCPreferencesIO.h      # 模块域与键绑定到公共读写工具
│       ├── Daemon/                   # 仅注入 pasted
│       │   ├── Makefile
│       │   ├── FuckiOSClipboardDaemon.plist
│       │   ├── Tweak.xm
│       │   └── FCBlockHelper / FCDaemonIPC / FCPasteboardHeaders
│       ├── SpringBoard/              # 仅注入 SpringBoard
│       │   ├── Makefile
│       │   ├── FuckiOSClipboardUI.plist
│       │   ├── Tweak.xm
│       │   └── FCPromptManager / FCPromptViewController / FCSpringBoardHeaders
│       ├── Settings/                 # 源设置控制器，链接进合集唯一 bundle
│       │   └── FCRootListController / FCAppListController / FCAppDetailController
│       │       / FCLogListController / FCAppInfo / FCPreferencesHeaders
│       └── Tests/                    # 模块行为回归与 Hook 启用条件检查
├── Prefs/
│   ├── Makefile                      # 唯一 FuckiOSPrefs.bundle
│   ├── FIRootListController.h/.m      # 合集首页
│   ├── entry.plist                   # 系统设置只注册 FuckiOS 入口
│   └── Resources/Info.plist
├── Tests/                            # 公共元数据、能力与配置边界检查
├── scripts/                          # CI 构建/包校验及必要签名工具
├── layout/DEBIAN/postinst
├── .github/workflows/build.yml
└── docs/
```

顶层通过 `FI_MODULES` 选择模块，默认包含 Clipboard。每个功能目录是独立 Theos 子工程；剪贴板内部两个 tweak 共同实现一个功能，最终由顶层打成单个 deb。设置 bundle 只编译被选择模块的设置控制器。移除 Clipboard 时，两个 dylib、相关设置源文件和功能入口一起排除，公共层及合集首页仍可构建。

参考目录 `FuckClip_副本` 保持原样，不纳入新工程构建或缓存键。

## 依赖方向与公共层接口

```mermaid
flowchart LR
    D[Clipboard / Daemon] --> M[Clipboard / Shared]
    S[Clipboard / SpringBoard] --> M
    P[FuckiOSPrefs 中的 Clipboard 设置] --> M
    M --> C[Common]
    R[合集首页] --> C
    D --> C
    S --> C
```

`Common` 不导入模块头文件，不创建剪贴板规则或处理弹窗。公共工具以小型头文件为主，直接编译进使用方，不额外创建公共 dylib。

| 公共接口 | 输入与输出 | 使用方 |
| --- | --- | --- |
| 功能目录 | 不可变描述：标识、中文名称、iOS 最低/最高支持范围、配置域/键、默认启用值、设置控制器类名 | 合集首页、模块运行时 |
| 偏好读写 | 显式域、用户、键和值；读取对象、写入成功状态 | 模块配置/IPC、合集开关 |
| 系统支持检查 | 功能描述与当前系统版本，返回是否在支持范围内 | 设置与两个 tweak 的构造器 |
| 方法能力检查 | 类、selector 与期望签名，返回是否可安全使用 | 各进程的模块启动逻辑 |
| 路径与诊断 | 越狱路径映射；按调用位置限频记录异常 | 模块及设置 |

功能标识为 `clipboard`，显示名为“剪贴板拦截”；支持范围统一为 iOS 15.0 起、iOS 17.0 之前。元数据包含构建选择条件，禁用构建的功能不会出现在设置首页。控制器类名使用字符串，公共层无需依赖模块类。

沿用参考实现默认启用及读取/写入“询问”的行为，所有默认值由模块配置与公共功能描述保持一致，不在两个设置页面分别定义开关。

## 配置、通知和进程权限

保留 `com.apple.Pasteboard` 域和显式 `mobile` 用户范围，适应参考实现的 pasted 沙盒通道；不假定新自定义域在 daemon 中可读写。公共偏好工具接受这些参数，模块负责绑定域与键。

新工程使用 `FuckiOS.Clipboard.*` 偏好键及 `com.gainey.fuckios.clipboard.*` Darwin 通知。规则、日志、真实请求、真实响应、测试请求各用独立键；不与参考插件混用通信槽位。不自动导入原插件保存的用户规则。

```mermaid
sequenceDiagram
    participant A as 应用
    participant D as pasted
    participant U as SpringBoard
    participant P as FuckiOS 设置
    P->>D: 配置变更通知（mobile 偏好）
    P->>U: 配置变更通知
    A->>D: 原剪贴板 XPC 请求
    D->>D: 客户端身份、剪贴板范围、读写策略
    D->>U: 请求序号 + 私有槽位载荷
    U->>D: ACK + 用户决策
    D->>D: 原实现或类型正确的拒绝回调
    D-->>A: 完成本次请求
```

保留源实现的序号匹配、请求合并、真实请求优先、测试槽位隔离、15 秒默认超时、3 秒默认临时决策窗口、异步参数与对象保活，以及原实现执行时的连接上下文恢复。通知载荷回退仍只发布元数据，不携带剪贴板内容。

规则修改实时重载；模块启停涉及 Hook 安装，界面给出“修改后注销生效”的简短提示。启动时关闭的模块不安装 Hook。运行中关闭时立即按原实现放行，完整移除已安装 Hook 由进程重启完成，不在存活进程中反复拆装 Hook。

## 启用与能力检查

两个注入目标分别执行系统范围与开关检查，再安装自身所需 Hook；SpringBoard 启动方法也必须验证类与方法存在。未知签名跳过并记录一次诊断，不调用不匹配的原实现。阻断剪贴板访问是有意替换行为，拒绝路径以注释说明不调用原实现的原因。

`pasted` 中的服务类、方法签名、客户端连接能力只能在 daemon 内判断。沿用并扩展源工程的一次性诊断探测：返回当前可用读写能力、是否已安装 Hook 和通信状态；禁用时只做检查与必要的诊断监听，不安装发现服务用的 XPC Hook。

设置页按当前探测序号匹配响应，忽略过期结果；无回应不当作已支持。必要时通过设置进程的一次公开剪贴板元数据查询启动 pasted，再发起探测，不添加后台轮询。该新增公开 API 在实现阶段补入兼容性核查。

支持范围外的总开关置灰且无法写入开启状态。范围内缺少必要读写能力或能力尚未确认时，也不能开启；可在重新进入设置页后重试探测。可选的图标、名称和 iOS 授权优化能力缺失时使用现有安全回退，不将其误判为核心读写能力。

## 设置界面

合集首页在同一个“剪贴板”分组中显示“剪贴板拦截”开关及规则管理入口。入口打开模块设置页；模块页复用应用列表、规则详情和日志导航，不重复总开关。

移除源设置页的 banner、版本/环境徽章、功能介绍与说明脚注。同类控件统一为“读写规则”“弹窗”“记录与管理”三个分组：读取/写入默认策略和应用规则放在一起，弹窗超时/临时窗口/锁屏行为放在一起，日志开关/记录入口/测试/重置操作放在一起。标题使用中文，不重复附加 Read/Write 标签。开关注销提示和规则重置确认属于必要操作提示。

源“测试 SpringBoard 拦截弹窗”改为简短“测试弹窗”，继续标识 UI 测试与 daemon 探测结果，避免把测试卡片显示成功当作真实拦截成功。

## 当前请求文本预览

读取或写入的询问卡片默认包含“文本内容”区域，展示该请求涉及的文本。写入请求从请求自带的内存表示取预览；读取请求必须取得与当前请求匹配的内容快照。源工程仅使用最后一次成功写入的缓存，可能在 daemon 重启、未截获写入或剪贴板变化后缺失或过期，不能直接作为本次文本使用。

读取快照的获取方式在第 4 阶段对照目标系统 API 核查后落实；必须保持 pasted 无 UIKit 依赖、原请求不会在决策前向应用泄露内容、权限流程不因预览获取而死锁。优先使用请求绑定的内存快照；若需由 SpringBoard 读取当前内容，必须校验与请求对应的剪贴板版本，变化后不得显示旧内容。

预览最多保留 100 个完整 Unicode 字符簇，超出时追加 `…`；界面最多两行并在尾部截断。中文、emoji 和组合字符不能被切断。提取数据设置有界长度，超长文本也应得到有效前缀，而不是因总长度超过源代码 4096 字节限制就整段隐藏。原剪贴板内容和交给应用的数据不受显示截断影响。

非文本、无内容或当前快照无法确认时显示对应的简短状态；不以无关联的历史文本替代。内容仍仅通过模块私有载荷传递，Darwin 通知回退不承载文本。

验收覆盖实际读取、待决策写入、最终拦截的请求、长中文、emoji、多行文本、超大文本、非文本及剪贴板在询问期间变化。文本截断函数与请求快照匹配分别做行为测试，不能只检查 UILabel 的行数属性。

## 打包与验证边界

使用 macOS runner 的固定版本、固定提交的 Theos/SDK、按提交锁定的 Actions 和显式版本的签名工具。缓存键包含工具提交、SDK、方案与构建配置。push/PR 执行配置校验、回归测试、两种方案构建和包检查，上传 deb artifact；tag 的 Release 流程按项目授权要求执行。

两个方案均包含 arm64 与 arm64e；rootless 包路径由 Theos 处理，roothide 使用兼容工具链与路径映射。包校验包含唯一设置入口、仅两个必要注入过滤器、daemon 不链接 UIKit、包路径、架构、arm64e ABI 和代码签名。

新包名为 `com.gainey.fuckios`，dylib 为 `FuckiOSClipboardDaemon` / `FuckiOSClipboardUI`，PreferenceBundle 为 `FuckiOSPrefs`。模块 Objective-C 类保留源名称以控制迁移差异；包声明与独立 `com.gainey.fuckclip` 冲突，避免同进程双重 Hook 和类重复加载。

验证先沿用六组参考行为测试，再增加有意义的模块启停、系统边界、缺失能力、能力响应序号、独立模块排除和合集设置接入检查。代码注释使用中文；只为新增文件、类与公共接口补充说明，不重写无关业务。

第 3 阶段先交付可安装的空合集骨架与 CI，不安装剪贴板 Hook；第 4 阶段再迁移功能并执行 CI。未取得 GitHub 构建结果或实机测试结果时，分别明确为“CI 未验证”“实机待验证”。

## 阶段状态

目标仓库为用户提供的 `https://github.com/Cail-Gainey/FuckiOS.git`。只读核查结果：公开、空仓库、无远端分支；当前目录尚未初始化为 Git 仓库。第 3 阶段可以建立本地 Git 工作区并配置 origin，参考目录及 `.omx` 不纳入提交。执行 commit 前依次确认类型、作用域、中文描述和目标分支；push/tag 按 `AGENT.md` 单独取得授权，收到 GitHub Actions 结果后才能声明云端构建通过。

用户已授权实施，工程骨架、CI 和剪贴板模块均已实现，参考目录保持原样。rootless 与 roothide 构建、空包及完整包校验通过；实际文件与本设计相对应。当前验证证据和实机步骤见 [验证记录](clipboard-verification.md)。独立评审因服务 429 未完成，全部功能仍标记“实机待验证”。
