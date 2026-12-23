# 广告拦截验证

实现状态：**待实机验证**。本地 Foundation 测试不等于 iOS SDK 编译或目标 App 兼容性；GitHub Actions 配置已增加独立 AdFilter 的打包验证，构建结果以对应提交的 Actions run 为准。

独立 code-reviewer 代理本次因服务限流（429）未能执行；已执行本地回归和 Clang 静态分析，该独立评审仍待补充。

## 已核对的 SDK 签名

表中版本仅表示头文件证据，不表示所有 SDK 或所有 iOS 版本均已验证。最低/最高 iOS 可用范围无法由这些类名确定；运行时同时限定 iOS 15–16、类存在及方法类型编码。SDK 失败回调必须存在且具有相同参数类型，否则调用原加载。

| SDK / 证据版本 | 类 / 加载 | 失败回调 | 状态 |
| --- | --- | --- | --- |
| GDTMobSDK 4.16.12；旧式 4.7.9 | GDTSplashAd / loadAd、loadFullScreenAd、loadAdAndShow… | splashAdFailToPresent:withError: | 头文件已核对；待实机 |
| GDTMobSDK 4.16.12 | GDTUnifiedInterstitialAd / loadAd | unifiedInterstitialFailToLoadAd:error: | delegate 有奖励回调时放行；待实机 |
| KSAdSDK 5.10.20.1 | KSSplashAdView / loadAdData、loadAdDataWithResponse:、loadAdDataWithResponseV2: | ksad_splashAd:didFailWithError: | 头文件已核对；待实机 |
| KSAdSDK 5.10.20.1 | KSInterstitialAd / loadAdData | ksad_interstitialAdRenderFail:error: | 头文件已核对；待实机 |
| Ads-CN 7.9.0.5 | BUSplashAd / loadAdData | splashAdLoadFail:error:，BUAdError | 构造真实 NSError 子类并检查 errorCode setter；待实机 |
| Bytedance-UnionAD 3.3.6.2 | BUSplashAdView、BUInterstitialAd / loadAdData | splashAd:didFailWithError:、interstitialAd:didFailWithError: | 旧式签名；待实机 |
| BaiduMobAdSDK 5.401 | BaiduMobAdSplash / load、loadAndDisplay… | splashAdLoadFailCode:message:splashAd: | 三个对象参数；待实机 |
| BaiduMobAdSDK 5.401 | BaiduMobAdInterstitial / load、loadAndDisplayUsingKeyWindow: | interstitialFailToLoadAd: | 一个对象参数；待实机 |
| SigmobAd-iOS 5.2.0 | WindSplashAdView / loadAdData、loadAdDataWithBidToken: | onSplashAdLoadFail:error: | 头文件已核对；待实机 |
| Google Mobile Ads 9.9.0、10.14.0 | GADAppOpenAd、GADInterstitialAd / loadWithAdUnitID:request:…completionHandler: | completion(nil, NSError) | 开屏兼容带方向及不带方向签名；待实机 |
| AppLovinSDK 13.7.1 | MAAppOpenAd、MAInterstitialAd / loadAd | didFailToLoadAdForAdUnitIdentifier:withError: | 使用公开 MAAdapterError.errorWithNSError: 构造 MAError 子类；缺少新式回调时尝试旧数值回调，错误工厂不可用时放行；待实机 |
| Unity Ads | UnityAds 的 placement 不足以判断激励类型 | 保留原实现 | SDK 拦截未启用，域名规则仍可生效 |

固定发行包与公开源码依据：

- [GDT 4.16.12](https://qzs.gdtimg.com/union/res/ios/sdk/GDT_iOS_SDK_4.16.12_bd6a493230ce1f1420c7edcc77a34dbd.zip)
- [KS 5.10.20.1](https://p1-ad.adukwai.com/udata/pkg/KSAdSDKTarGz/KSAdSDK-framework-ad-5.10.20.1-357.tar.gz)
- [Ads-CN 7.9.0.5](https://sf3-fe-tos.pglstatp-toutiao.com/obj/csj-sdk-static/Public/SDK/7.9.0.5/SDK.zip)
- [Bytedance 3.3.6.2](https://github.com/bytedance/Bytedance-UnionAD/tree/3.3.6.2/Bytedance-UnionAd/Frameworks/BUAdSDK.framework/Headers)
- [Baidu 5.401](https://github.com/baidumobsdk/iosmobsdk/tree/5.401/BaiduMobAdSDK.framework/Headers)
- [Sigmob 5.2.0](https://sdkres.sigmob.cn/wind/ios/5.2.0_8d7d39447994e8a479da0f765e442e3f/wind_release_ios_5.2.0_20261008.zip)
- [Google 9.9.0](https://dl.google.com/dl/cpdc/407598a9a2738b97/Google-Mobile-Ads-SDK-9.9.0.tar.gz)、[10.14.0](https://dl.google.com/dl/cpdc/165573cc0d673428/Google-Mobile-Ads-SDK-10.14.0.tar.gz)
- [MAX 13.7.1](https://artifacts.applovin.com/ios/com/applovin/applovin-sdk/applovin-ios-sdk-13.7.1.zip)

## 本地与 CI 检查

```sh
bash Tests/run.sh
python3 scripts/check_project.py
```

测试覆盖：域名大小写、尾点、子域与相似域名边界；白名单覆盖深层黑名单；纯域名/hosts/简单 ABP 解析；条件、路径、例外与 HTML 不扩大封锁；配置合并与保存失败；订阅刷新失败保留、成功替换与删除期间迟到结果；并发日志容量、分区和清除；真实 NSURLSession 的取消与原正常协议；SDK 参数及真实错误对象、原方法回退、激励放行；完整生产设置导航和规则删除；关闭、系统版本及进程边界零 Hook；十六种模块编译开关组合。

静态检查验证 plist、shell、模块依赖方向、固定源 SHA-256、许可证与离线重建一致性。CI 先构建空合集，再构建完整合集与仅 AdFilter 的包，核对资源、注入过滤器、签名、架构和唯一设置入口。

## 实机验收步骤

1. 从 GitHub Actions 获取对应 RootHide / rootless 的完整 deb，安装并注销。目标设备：iPhone 14 Pro Max，iOS 16.5.1，Dopamine RootHide。
2. 设置 → FuckiOS → 广告拦截，确认总开关和黑名单、白名单、订阅、记录入口均可操作。不支持的系统总开关置灰。
3. 关闭内置规则，在黑名单添加一个可复现请求的域名，重启目标 App：该请求走加载失败分支，正常内容可加载；记录只包含域名和应用。
4. 在白名单添加同域或其父域，重启 App：原被拦请求恢复；确认相似域名不会被误拦。
5. 添加有效 hosts / 纯域名 / 简单 ABP URL 订阅，确认规则数；刷新为 404、超时、空文件或 HTML 时原规则保持。删除订阅后重启 App，其专属规则失效。
6. 在使用上表 SDK 的 App 核实类名、实际 SDK 版本与加载/失败方法。开启 SDK 开关、重启 App，确认开屏或插屏不加载且 App 能继续启动；缺少回调的版本应保持原加载。
7. 验证激励广告仍可加载和领取奖励。若命中域名规则，将对应域名加入白名单后重启；SDK 层不会 Hook 激励类。Unity 因类型不明保留加载。
8. 两个不同 App 连续拦截，确认日志均存在；日志保留最近 200 条，清空后不再显示旧记录。
9. 关闭模块并重启目标 App：广告恢复，广告模块不安装 Hook；其他两个模块仍独立工作。仅构建 AdFilter 时也只有一个 FuckiOS 设置入口。

边界：自研 socket、后台 URLSession、WKWebView 独立网络进程、同域广告以及 SDK 签名不匹配均不能保证拦截。证据记录需注明 App/SDK 版本、类名、失败回调、启动耗时和奖励结果；未经设备确认一律保持“待验证”。
