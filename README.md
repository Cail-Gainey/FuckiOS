# FuckiOS

iOS 15–16 越狱插件合集，支持 rootless 与 roothide。只在系统设置中提供一个 FuckiOS 入口，不创建 App。

目前包含剪贴板拦截、应用跳转拦截、通知过滤、广告拦截和灵动岛通知五个独立模块。广告模块提供域名请求取消、已核对 SDK 的开屏/插屏加载失败回调、内置规则、URL 订阅、黑白名单和域名日志；规则与开关修改后重启目标 App 生效。

灵动岛通知仅面向 iOS 16 的 iPhone 14 Pro/Pro Max，支持标准/极简模式、主副岛、通知常驻、短信验证码复制和横屏三行弹幕。只替换系统已允许展示的横幅，通知中心记录保留；锁屏交回系统通知。兼容性及实机步骤见 [灵动岛验证记录](docs/dynamic-verification.md)，状态为**待实机验证**。

剪贴板支持系统级读写规则、按应用配置、四按钮询问弹窗与访问记录。弹窗文本最多两行、100 个完整组合字符，长文本以 `…` 截断，原剪贴板数据不变。

剪贴板模块仅注入 `pasted` 和 SpringBoard。关闭后重新注销，不安装该模块 Hook；规则变更实时重载。不支持的系统或未确认核心读写能力时，总开关不可开启。

## 安装与验证

GitHub 越狱源统一使用 `https://cail-gainey.github.io/FuckiOS/`，源中包名以 `-Rootless`、`-RootHide` 后缀区分环境。每次 tag 构建及 Release 发布成功后自动更新；版本规则和手动重建见 [越狱源说明](docs/jailbreak-source.md)。

GitHub Actions 分别生成 rootless、roothide artifact；选择 artifact 顶层的完整插件 deb，`empty/` 中的包仅用于工程骨架验证。Dopamine RootHide 使用 `iphoneos-arm64e.deb`，rootless 使用 `iphoneos-arm64.deb`。

安装后注销，在系统设置 → FuckiOS 中管理模块。安装包与独立 FuckClip 冲突，避免双重注入。实机验收步骤见 [剪贴板验证记录](docs/clipboard-verification.md)。

广告拦截实机步骤、SDK 兼容边界见 [广告验证记录](docs/adfilter-verification.md)，状态为**待实机验证**。当前内置快照为 117,998 个唯一域名，固定版本及许可见 [规则来源](docs/adfilter-sources.md)；激励 SDK 加载保留，Unity placement 类型不明时放行。

## 工程

- `Modules/Clipboard` 是可独立移除的 Theos 子工程；设置代码链接进唯一 `FuckiOSPrefs.bundle`。
- `Common` 只提供偏好、功能元数据、兼容检查和路径处理。
- `FI_MODULES` 控制参与构建的模块；CI 先以空列表验证无模块包，再构建完整合集和仅 AdFilter、仅 Dynamic 的独立模块包。artifact 的 `isolated-adfilter/`、`isolated-dynamic/` 为独立模块验证包，顶层为完整合集。
- 仅通过 GitHub Actions 打包；工具链、SDK 和 Actions 固定版本并启用缓存。push/PR 执行检查，tag 生成 Release。

本地可执行 `bash Tests/run.sh` 与 `python3 scripts/check_project.py`，无需 Theos。参考目录 `FuckClip_副本` 不参与构建或提交。
