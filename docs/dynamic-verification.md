# 灵动岛通知实现与验证

状态：**待实机验证**。当前支持范围是 iOS 16、iPhone 14 Pro/Pro Max（`iPhone15,2`/`iPhone15,3`），rootless / roothide。iOS 15 没有本项目支持的原生灵动岛机型，因此不启用；iOS 17 及以后不在当前范围。设备判断不使用刘海或安全区高度猜测。

## 编码前的兼容性依据

| 功能 / 进程 | API | 最低可用版本 | 最高可用版本 | 来源 | 实机验证 |
| --- | --- | --- | --- | --- | --- |
| 场景窗口 / SpringBoard | `UIWindow initWithWindowScene:`、`UIScene`、`UIWindowScene.interfaceOrientation` | iOS 13（SDK availability） | 无已知上限 | [Apple UIWindow](https://developer.apple.com/documentation/uikit/uiwindow/init(windowscene:))、[Apple UIWindowScene](https://developer.apple.com/documentation/uikit/uiwindowscene) | 否 |
| 图标回退 / SpringBoard | `UIImage systemImageNamed:` | iOS 13（SDK availability） | 无已知上限 | [Apple UIImage](https://developer.apple.com/documentation/uikit/uiimage/init(systemname:)) | 否 |
| 验证码复制 / SpringBoard | `UIPasteboard setItems:options:`、LocalOnly / ExpirationDate | iOS 10（SDK availability） | 无已知上限 | [Apple UIPasteboard](https://developer.apple.com/documentation/uikit/uipasteboard)、SDK `UIPasteboard.h` | 否 |
| 通知数据 / SpringBoard | `NCNotificationRequest.sectionIdentifier/notificationIdentifier/content/defaultAction`、`NCNotificationContent.title/message` | 未验证；参考仓库提供 iOS 16 转储 | 无已知上限 | [iOS 16 Request](https://github.com/qingralf/iOS16-Runtime-Headers/blob/main/PrivateFrameworks/UserNotificationsKit.framework/NCNotificationRequest.h)、[iOS 16 Content](https://github.com/qingralf/iOS16-Runtime-Headers/blob/main/PrivateFrameworks/UserNotificationsKit.framework/NCNotificationContent.h) | 否 |
| 横幅接管 / SpringBoard | `SBNotificationBannerDestination postNotificationRequest:/modifyNotificationRequest:/withdrawNotificationRequest:/canReceiveNotificationRequest:/_isContentSuppressedForNotificationRequest:` | iOS 16 未验证；已查到的完整类转储为 iOS 17，不能作为 iOS 16 可用证明 | 无已知上限 | [iOS 17 类转储](https://github.com/MTACS/iOS-17-Runtime-Headers/blob/main/PrivateFrameworks/SpringBoard.framework/SBNotificationBannerDestination.h)；iOS 16 需宿主探测 | 否 |
| 原通知动作 / SpringBoard | `NCNotificationDestinationDelegate destination:executeAction:forNotificationRequest:requestAuthentication:withParameters:completion:` | 未验证；iOS 16 协议转储存在，转储器有类型解析警告 | 无已知上限 | [iOS 16 协议](https://github.com/qingralf/iOS16-Runtime-Headers/blob/main/protocols/NCNotificationDestinationDelegate.h)；运行时精确核对对象 / BOOL / block 类型 | 否 |
| 锁屏保护 / SpringBoard | `SBLockScreenManager sharedInstance/isUILocked/lockScreenViewControllerWillPresent` | iOS 16 未验证；参考类转储为 iOS 17 | 无已知上限 | [iOS 17 锁屏类转储](https://github.com/MTACS/iOS-17-Runtime-Headers/blob/main/PrivateFrameworks/SpringBoard.framework/SBLockScreenManager.h) | 否 |
| App 图标 / SpringBoard | `UIImage _applicationIconImageForBundleIdentifier:format:scale:` | 未验证 | 无已知上限 | [Theos UIImage 私有声明](https://github.com/theos/headers/blob/master/UIKit/UIImage%2BPrivate.h)；不可用时回退公开符号图标 | 否 |

公开 API 的最低版本由 Apple SDK 头核对。私有方法的系统可用范围不作推断；设置必须收到带当前序号的 SpringBoard 探测应答，并同时确认硬件、版本及核心方法签名，才能开启。未知或改签名不安装 Hook，默认保留原生通知。

## 架构与行为

- `Modules/Dynamic` 为独立 Theos 子工程，仅注入 SpringBoard。`FI_MODULES` 移除模块时同时移除 dylib、设置代码和入口。
- `Shared/DNState` 保存主副岛、每来源最多 128 个通知标识和最多 32 个来源；队列满时新通知返回原横幅。通知对象仅在内存中保留，不写通知日志。
- `Shared/DNConfigStore` 使用独立偏好域，通过 Darwin 通知刷新。功能元数据统一放在 `Common/FIFeatureCatalog.h`，仅包含配置和版本信息，公共层不引用模块。
- `SpringBoard/Tweak.xm` 在横幅目的地替换显示，不 Hook BulletinBoard 发布路径。通知过滤和权限判定继续由系统负责；通知中心原记录不删除。显示成功才省略原横幅调用，否则立即回退。
- 接管前再次检查 `canReceiveNotificationRequest:` 和内容隐藏判定。锁屏及锁状态未知时不展示自定义内容；锁屏开始前清理全部窗口、队列和验证码，并监听锁状态变更补充保护。
- `DNOverlay` 使用非 key 场景窗口，不改音乐、计时器等系统灵动岛活动。自定义覆盖层退场后底层活动自然恢复；覆盖与系统活动交互需要实机检查。
- 标准模式显示图标、标题、正文，点击和下拉执行系统原通知默认动作。极简点击先展开，再点击打开；上滑关闭，副岛点击换位。首版不实现内联回复或三方分屏接口。
- 新来源成为主岛，前主岛移到副岛，被替换的副岛进入 FIFO 队列。相同 App 合并数量；系统撤回最新请求时回到该 App 仍未读的旧请求，最后一条撤回后补位。
- 普通岛通知 5 秒退场或常驻到点击/上滑/系统撤回。普通排队通知从首次可见开始计时；短信验证码不受常驻影响，60 秒退场。
- 验证码仅识别系统短信 App、4–8 位且至少含一个数字的字母数字组合，要求靠近关键词；剔除长号码、号码连接片段、日期和金额。等距离时优先关键词之后的候选。复制使用本机剪贴板和 60 秒过期选项。启发式识别仍可能误判，需实机样本验证。
- 横屏弹幕最多三行、32 条（含排队），普通通知右进左出且触摸透传。验证码固定在可用顶部行并可点击，仍在收到后 60 秒过期；普通弹幕不受常驻影响。旋转或关闭时清理覆盖层并恢复尚未退场的原横幅。

## 验证方式

本机行为验证：`bash Modules/Dynamic/Tests/run.sh`。可通过 `DN_LOGOS_PATH` 指定已存在的 `logos.pl`，实际执行生产 Hook；没有 Logos 时明确跳过该项。

全量验证：`python3 scripts/check_project.py`、`bash Tests/run.sh`。CI 延续固定版本的 Theos、iOS 16.5 SDK、Actions 和 rootless/roothide 矩阵，在空包、完整合集、仅 AdFilter 之外增加仅 Dynamic 的独立包校验。安装包只能由 GitHub Actions 生成，本地语法/行为检查不等于 CI 打包或实机通过。

本次本地验证：全量 `Tests/run.sh`、项目结构检查和 `git diff --check` 通过；Dynamic 状态机、生产运行时（窗口替身）和生产 Logos Hook 测试通过。新增运行时、设置及 Logos 生成代码在 arm64 / arm64e 下通过 iOS 语法检查；本地检查使用安装的 iOS 26.2 SDK，不能代替 CI 固定 iOS 16.5 SDK 的构建。提交后以对应 GitHub Actions run 的结果为准。首次独立 code-reviewer 代理启动失败（服务 429 限流），独立评审待补。

## 实机步骤

1. 安装 CI artifact 顶层完整 deb，Dopamine RootHide 选择 `iphoneos-arm64e`；注销后进入设置 → FuckiOS。检查灵动岛开关和“显示设置”可用，无支持硬件/API 时均不可开启。
2. 分别在标准与极简模式发送测试通知，核对图标、标题和正文；极简点击展开，标准点击/下拉打开原通知内容，上滑收起；通知中心仍保留记录。
3. 连续从 A、B、C、D 应用发送通知，核对主副岛换位及 FIFO 补位；同应用发送三条计数为 3，在 App 或通知中心读/删除最新通知后，应显示剩余未读请求。
4. 普通通知等待 5 秒；开启常驻后等待超过 5 秒，再上滑或在原 App 中已读。关闭副岛，确认只显示最新主岛并能补位。
5. 短信测试“验证码 123456”、英文和混合代码，确认横向滚动、点击复制，60 秒退场；金额、日期、手机号样本不得误识别。点击前锁屏，检查岛、弹幕及 VoiceOver 值立即清除；锁屏收到的通知交由系统展示。
6. 横屏全屏视频或游戏中发送四条通知，检查三行上限、排队、右向左移动、画面触摸不中断。开启/关闭常驻不得改变普通弹幕退场；短信验证码在顶部行停留并可复制。
7. 专注模式下发送不允许来源的通知，关闭某 App 通知权限后重试，两者均不得上岛；隐藏通知预览时不得显示隐藏正文。
8. 音乐/计时器活动占岛时触发通知，关闭通知后系统活动应保持原状态；有电话或其他系统窗口时检查层级及手势不受影响。
9. 显示过程中旋转、关闭总开关、关闭弹幕选项，核对覆盖层清理和原横幅回退。关闭总开关并注销，确认该模块不安装任何 Hook。

实机验收后记录设备、系统、越狱版本、CI run、通过/失败步骤和 SpringBoard 崩溃日志。日志不得包含短信正文或验证码。
