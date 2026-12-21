# 剪贴板模块验证记录

## 实现状态

已迁移为独立模块，保留读取/写入分离、应用规则、一次性与持久决策、请求合并、超时/锁屏处理、类型正确的拒绝回调、异步参数保活及 mobile 用户偏好通道。

已合并设置入口及同类控件。启用前检查 iOS 15–16 范围；关闭时跳过 Hook 安装。合集总开关等待当前 daemon 探测序号匹配且核心读写方法签名可用，未回应与过期响应不会被当作支持。

文本预览从写入请求或读取 UUID/项目编号一致的缓存快照提取。预览最多 100 个完整组合字符、两行，超出时显示省略号。内存对象、主文本数据和内联文本表示均有安全回退；不主动调用远端数据提供者，不将上次写入缓存当作本次读取内容。快照未加载、UUID 不匹配或非文本时显示“无可用文本预览”，这一限制需要实机验证。

## 已完成本地验证

- 原六组回归测试通过：共享配置/IPC、daemon 决策与合并、兼容诊断、客户端上下文、生产设置导航、生产弹窗调度。
- 新增功能边界与预览测试通过，在包含/排除 Clipboard 两种构建定义下执行。
- 验证中文、emoji、UTF-16、多行、超大文本前缀、原数据不变、UUID 匹配、缺失项目及不同快照的安全处理。
- 生产快照查询在模型队列替身上通过；队列被占用时半秒后省略预览，晚到的结果不会写回已经结束的查询。
- Objective-C iOS 语法检查与静态分析通过；plist、shell 配置检查通过。
- 独立 code-reviewer 因服务 429 未完成评审；不能将主线程检查称作独立批准。

GitHub Actions [运行 50855857136](https://github.com/Cail-Gainey/FuckiOS/actions/runs/50855857136) 已成功完成：rootless、roothide 两种方案均先生成并校验空合集，再生成并校验完整剪贴板插件包。构建代码提交为 `2cf943a`，验证包含包路径、唯一设置入口、两个必要注入目标、daemon 无 UIKit 链接、arm64/arm64e ABI 和 ad-hoc SHA-256 签名。两个 artifact 均已上传。

此后只更新验证文档，不改变已通过构建的功能代码。独立评审及实机确认的缺口仍如上所述。

## 兼容证据补充

| 用途 | API | 版本依据 | 上限 | 实机 |
| --- | --- | --- | --- | --- |
| UUID 对应快照 | `PBPasteboardModel.sharedModel`、`workQueue`、`workQueue_pasteboardCache` | [iOS 15.5 头文件][model15]、[iOS 16.0 头文件][model16] 均存在；引入版本未验证 | 未知 | 待验证 |
| 快照身份与内存文本 | `PBItemCollection.UUID`、`PBItem.localObject`、`itemQueue_primaryData`、`copyWithDoNothingRepresentations` | [公开 runtime 头文件][item]；目标版本范围未验证，逐方法检查及安全省略 | 未知 | 待验证 |
| 唤起剪贴板服务 | `UIPasteboard.generalPasteboard.changeCount` | Apple UIKit SDK；iOS 3.0 起 | 无已知上限 | 待验证 |
| 组合字符截断 | `NSString` 组合字符枚举 | Apple Foundation SDK；iOS 4.0 起 | 无已知上限 | 行为测试通过，界面待验证 |

[model15]: https://github.com/lechium/iPhone_OS_15.5/blob/0f4def7da3cad33a6ea5a4224f4ec3526f3e73f8/usr/libexec/pasted/PBPasteboardModel.h
[model16]: https://github.com/lechium/iPhoneOS_16.0_20A5303f/blob/f1432fbb84dd339f365fe44c7c4536ba7ca27f1c/usr/libexec/pasted/PBPasteboardModel.h
[item]: https://github.com/nst/iOS-Runtime-Headers/blob/master/PrivateFrameworks/Pasteboard.framework/PBItem.h

## iOS 16.5.1 + Dopamine RootHide 实机验收

1. 安装完整 roothide deb 并注销；检查设置中只有 FuckiOS 一个入口，没有独立 App。
2. 打开“规则与记录”，将默认读取/写入设为询问。复制短文本，再在另一个应用读取，分别验证写入和读取询问显示对应文本。
3. 对同一文本分别选择允许一次、拦截、始终允许、始终拦截，验证应用实际得到/未得到数据，并核对日志与应用规则。
4. 使用超过 100 字的中文、emoji 和多行文本，确认两行尾部省略、emoji 完整、放行后应用收到完整原文。
5. 在询问期间改变剪贴板，确认不会显示其他 UUID 的旧文本；重启 pasted 后重复读取，记录快照是否可用。
6. 在 RootHide 中关闭测试应用的插件注入，验证 daemon 拦截仍有效；同时核对 iOS 自带粘贴授权提示是否叠加。
7. 修改模块总开关并注销，确认关闭后无拦截或弹窗；再次开启并注销，确认恢复。检查锁屏和超时拦截，避免前台应用卡死。

这些步骤尚未在用户设备完成，全部功能仍标记“实机待验证”。
