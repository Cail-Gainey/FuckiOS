# FuckiOS

iOS 15–16 越狱插件合集，支持 rootless 与 roothide。只在系统设置中提供一个 FuckiOS 入口，不创建 App。

目前包含剪贴板拦截模块：系统级读写规则、按应用配置、四按钮询问弹窗与访问记录。设置按同类功能分组；弹窗文本最多两行、100 个完整组合字符，长文本以 `…` 截断，原剪贴板数据不变。

剪贴板模块仅注入 `pasted` 和 SpringBoard。关闭后重新注销，不安装该模块 Hook；规则变更实时重载。不支持的系统或未确认核心读写能力时，总开关不可开启。

## 安装与验证

GitHub Actions 分别生成 rootless、roothide artifact；选择 artifact 顶层的完整插件 deb，`empty/` 中的包仅用于工程骨架验证。Dopamine RootHide 使用 `iphoneos-arm64e.deb`，rootless 使用 `iphoneos-arm64.deb`。

安装后注销，在系统设置 → FuckiOS 中管理模块。安装包与独立 FuckClip 冲突，避免双重注入。实机验收步骤见 [剪贴板验证记录](docs/clipboard-verification.md)。

## 工程

- `Modules/Clipboard` 是可独立移除的 Theos 子工程；设置代码链接进唯一 `FuckiOSPrefs.bundle`。
- `Common` 只提供偏好、功能元数据、兼容检查和路径处理。
- `FI_MODULES` 控制参与构建的模块；CI 先以空列表验证无模块包，再构建 Clipboard。
- 仅通过 GitHub Actions 打包；工具链、SDK 和 Actions 固定版本并启用缓存。push/PR 执行检查，tag 生成 Release。

本地可执行 `bash Tests/run.sh` 与 `python3 scripts/check_project.py`，无需 Theos。参考目录 `FuckClip_副本` 不参与构建或提交。
