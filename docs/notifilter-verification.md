# 通知过滤：兼容依据与验收

## 交付状态

按现有合集结构接入 `Modules/NotiFilter/{Shared,SpringBoard,Settings,Tests}`，默认参与单个 deb 构建，可通过 `FI_MODULES='Clipboard AppJump'` 排除。仅注入 SpringBoard，共用 FuckiOS 设置入口。默认总开关开启、仅记录模式开启、应用过滤列表为空。总开关修改后注销；应用、关键词、类别、备注和仅记录模式修改实时重载。

兼容范围限定为 iOS 15–16，属于项目目标范围，不代表私有 API 已在所有小版本验证。运行时校验类、方法、返回值和参数类型；未收到明确的核心能力响应时，设置首页的通知过滤开关置灰。仅记录模式也需要能读取发布入口字段。

## 兼容性表

| 功能 | 目标进程 | API / 字段 | 最低版本依据 | 已知上限 / 覆盖 | 依据 | 实机状态 |
| --- | --- | --- | --- | --- | --- | --- |
| 发布拦截 | SpringBoard | `BBServer publishBulletin:destinations:`、`publishBulletinRequest:destinations:`，`void(id, unsigned long long)` | 已见 iOS 15.5；15.0–15.4 未验证 | 无已知上限；16.x 签名及真实路径待验证 | [15.5 BBServer 提取头文件](https://github.com/lechium/iPhone_OS_15.5/blob/master/System/Library/PrivateFrameworks/BulletinBoard/BBServer.h) | 待验证 |
| 字段与观察类别 | SpringBoard | `BBBulletin sectionID/categoryID/title/subtitle/message` 对象 getter | 已见 iOS 15.5；更早目标版本未验证 | 无已知上限；16.x 待验证 | [15.5 BBBulletin](https://github.com/lechium/iPhone_OS_15.5/blob/master/System/Library/PrivateFrameworks/BulletinBoard/BBBulletin.h) | 待验证 |
| 创建其他应用的通知中心 | SpringBoard | `UNUserNotificationCenter initWithBundleIdentifier:` | 已见 iOS 15.5；私有 API 无官方可用版本声明 | 无已知上限；16.x、跨应用权限待验证 | [15.5 UNUserNotificationCenter](https://github.com/lechium/iPhone_OS_15.5/blob/master/System/Library/Frameworks/UserNotifications/UNUserNotificationCenter.h) | 待验证 |
| 读取注册类别 | SpringBoard | `getNotificationCategoriesWithCompletionHandler:`、`UNNotificationCategory.identifier` | 公开 UserNotifications API：iOS 10.0 | 无已知上限；跨应用查询依赖上一行私有初始化及系统服务授权 | [Apple 类别查询](https://developer.apple.com/documentation/usernotifications/unusernotificationcenter/getnotificationcategories(completionhandler:))；Apple SDK 的 UserNotifications 头文件 | 待验证 |
| 安装应用枚举 | Preferences | `LSApplicationWorkspace defaultWorkspace/allInstalledApplications` | 私有 API 最低版本未验证 | 无已知上限；目标设备待验证 | 沿用合集已有设置页模式，运行时检查并捕获异常；可手动输入 Bundle ID | 待验证 |

取得方法或字段签名不证明所有锁屏、横幅、通知中心、本地通知及远程推送都经过相同入口。若目标设备走其他发布路径，本实现会漏拦，需要依据该设备头文件与观测结果补充入口。

## 数据与规则

配置域 `com.gainey.fuckios.notifilter`，配置键来自公共功能目录。总开关或应用开关关闭时放行；验证码保护与白名单关键词先放行，再判断类别黑名单、营销关键词。无命中、配置损坏、同步失败、未知对象或字段读取异常均放行。

类别列表合并注册类别、实际观察类别及已有类别规则。空类别显示“未分类”，只按关键词过滤。类别没有系统中文名称，点击非空类别可编辑备注；开关关闭表示加入黑名单，白名单仍有优先权。

正文只在内存中用于匹配。持久化数据不含正文；验证码通知不写命中记录，也不写示例标题。命中记录区分“仅记录”和“已拦截”，最多 500 条。观察目录最多 256 个应用、每应用 128 个类别，示例标题最多 200 个 UTF-16 单元。写入在后台批量执行。清空使用时间界限和 SpringBoard 清理请求，避免已缓冲的旧记录重新出现；已有类别与规则保留。

## 自动检查

- `bash Tests/run.sh`：运行全项目回归，通知模块包含规则优先级、错误配置、异常字段、签名拒绝、运行时开关及重载、隐私、类别合并、并发容量和清空竞态。
- `NF_LOGOS_PATH=<logos.pl路径> bash Modules/NotiFilter/Tests/run.sh`：额外执行 Logos 生成的生产 Hook，检查原调用、拦截、双入口嵌套去重和异常后恢复。CI 安装 Theos 后自动执行；本机无工具时明确跳过这一项。
- `python3 scripts/check_project.py`：校验 plist、脚本和模块依赖方向。
- 已在本机使用 Apple iOS SDK 对通知模块 `.m` 及 Logos 生成 `.mm` 做语法检查，并对 `.m` 做 Clang 静态分析。本机 SDK 为 iOS 26.2；这不能替代 CI 固定 iOS 16.5 SDK 的完整 Theos 构建。

尚未触发远端 CI，也未取得新增模块的 deb 构建证据；不将已有包当作新模块产物。独立评审代理因服务限流未完成，已执行生产代码测试与本机检查。

## iPhone 14 Pro Max / iOS 16.5.1 / Dopamine RootHide 验收

1. GitHub Actions 构建后选择完整的 roothide `iphoneos-arm64e.deb`，安装并注销。打开设置 → FuckiOS；等待探测后确认“通知过滤”开关可用。若置灰，先核对目标系统发布方法与字段签名。
2. 保持“仅记录模式”开启，选择一个测试应用并启用过滤。在发送通知前查看类别页，点击刷新，确认是否出现其已注册但尚未发送的类别。此步单独验证跨应用注册类别来源；查询为空不代表应用没有类别。
3. 发送带类别的测试通知，确认类别 ID 与示例标题出现，并可写入备注。关闭一个类别开关；确认通知仍显示，同时产生“仅记录”结果。
4. 关闭“仅记录模式”，再发送相同类别和营销词通知，检查锁屏、横幅与通知中心均被拦截，记录显示“已拦截”。无类别通知继续按营销词判断。
5. 分别发送“验证码 + 营销词”“订单 + 营销词”“支付 + 营销词”等通知，确认全部放行；验证码通知不得出现在命中记录，类别示例也不得含验证码标题。分别验证本地通知与远程推送。
6. 修改应用、词表、类别和备注，确认无须注销即可生效。关闭模块总开关并注销，确认所有通知恢复系统行为；重新开启后注销验证恢复。
7. 高频发送测试通知，确认 SpringBoard 无卡顿或崩溃、最多保留 500 条记录。发送过程中清空，确认旧记录不回流，新通知仍可产生新记录。
8. 重启与注销后确认配置、类别备注和记录保持；删除该模块参与构建后，确认 deb 不含其 dylib，设置入口也随之消失。

上述设备测试均待用户实机确认。不要据本机测试或 CI 构建宣称通知功能已实机可用。
