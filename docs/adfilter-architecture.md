# 广告拦截模块实现

按根目录 `ADFliter.md` 实现；模块独立，不引用 Clipboard 或 AppJump。

## 接口与注入

- `Modules/AdFilter/Shared`：域名规范化、逐级后缀匹配、配置、订阅和日志。白名单优先；不将带路径、条件或例外的规则扩大为整域封锁。
- `Modules/AdFilter/Runtime`：只在第三方 `.app` 主进程运行。使用 `NSURLProtocol` 返回取消错误；给普通 `NSURLSession` 的配置保留并补充协议类。不接管正常请求，不创建转发连接。
- `Modules/AdFilter/Settings`：链接到现有唯一 PreferenceBundle，提供内置规则、SDK 开关、黑白名单、订阅、记录。只在需要重启应用或注销时显示简短提示。
- `Resources`：固定来源版本的域名数据、来源清单、原始快照与许可证；由模块子工程安装，排除模块后不残留资源。

功能元数据集中在 `Common/FIFeatureCatalog.h`。配置域为 `com.gainey.fuckios.adfilter`，键为 `FuckiOS.AdFilter.Config.v1`；设置读取同一配置。规则与总开关修改后重启目标应用；运行时启动时冻结规则，关闭或系统不支持时不安装 Hook。日志使用各应用独立的偏好键，并在进程内串行追加，避免多个应用写入同一日志数组。清除时间屏障防止并发旧记录重新显示。

## 兼容边界

| 功能 | 目标进程 | API | 最低版本 | 已核对上限 | 依据 | 实机 |
| --- | --- | --- | --- | --- | --- | --- |
| 域名拦截 | 第三方 App | NSURLProtocol / registerClass: / client didFailWithError: | iOS 2.0 | 无已知上限；项目限定 iOS 15–16 | iOS 16.5 Foundation 公开头文件 | 待验证 |
| 会话协议配置 | 第三方 App | NSURLSessionConfiguration.protocolClasses | iOS 7.0 | 无已知上限；已核对 iOS 16.5 | iOS 16.5 NSURLSession.h；注释明确不支持 background session | 待验证 |
| 规则订阅 | Preferences | NSURLSessionDownloadTask / download delegate | iOS 7.0 | 无已知上限；已核对 iOS 16.5 | 同上 | 待验证 |
| 设置 | Preferences | PSListController / PSSpecifier | 私有 API，未验证最低版本 | 项目已有兼容声明；iOS 15–16 待实机验证 | Prefs/FIPreferencesHeaders.h | 待验证 |
| SDK 加载拦截 | 存在相应类的第三方 App | 各厂商公开头文件中已核对的加载方法与失败回调 | 按 SDK 版本，不能由类名推断 iOS 范围 | 见验证文档的签名清单 | 固定 SDK 头文件；运行时严格检查类型 | 待验证 |

公开头文件依据：

- https://github.com/xybp888/iOS-SDKs/blob/master/iPhoneOS16.5.sdk/System/Library/Frameworks/Foundation.framework/Headers/NSURLProtocol.h
- https://github.com/xybp888/iOS-SDKs/blob/master/iPhoneOS16.5.sdk/System/Library/Frameworks/Foundation.framework/Headers/NSURLSession.h
- https://developer.apple.com/documentation/foundation/nsurlprotocol
- https://developer.apple.com/documentation/foundation/urlsessionconfiguration/protocolclasses

安装 Hook 前检查 iOS 范围及类、方法、类型编码。SDK 只有能发送已核对类型的失败回调时才替换加载；缺少 delegate、回调或签名不符时调用原实现。激励广告类不安装 Hook；Unity 的 placement 无可靠广告类型信息时放行。Substrate 的 UIKit bundle 过滤器匹配链接 UIKit 的宿主；构造器进一步排除 Apple 系统应用及扩展，不在这些进程安装 Hook。

## 验证计划

先验证解析、白名单优先、相似域名不误匹配、订阅失败保留、并发日志和模块排除；再验证真实 NSURLProtocol 取消错误及 SDK 原实现回退/一次失败回调。运行项目回归与静态检查。deb 仅由 GitHub Actions 构建；不以本地测试或 CI 编译代替 iPhone 14 Pro Max / iOS 16.5.1 / Dopamine RootHide 实机验收。

自研 socket、后台 NSURLSession、WKWebView 独立网络进程和与正常内容同域的广告不在网络拦截覆盖范围。激励广告仍可能受到域名规则影响，需将误拦域名加入白名单。
