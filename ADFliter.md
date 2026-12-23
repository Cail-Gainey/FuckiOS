# iOS 越狱广告拦截插件开发设计文档

插件在 App 内部阻止广告请求和广告加载，不依赖模拟点击。

## 1. 主要功能

| 功能 | 说明 |
| --- | --- |
| 广告请求拦截 | 阻止发往广告域名的请求 |
| 广告 SDK 拦截 | 阻止开屏和插屏广告加载 |
| 规则管理 | 内置规则、URL 订阅、手动添加 |
| 白名单 | 放行被误拦的域名 |
| 拦截日志 | 记录被拦截的域名 |

## 2. 实现逻辑

### 2.1 请求拦截

1. App 发起网络请求时，取出域名。
2. 域名在白名单中，直接放行。
3. 域名在黑名单中，取消请求，让 App 走加载失败分支，并记录日志。
4. 其他请求正常放行。

匹配时不区分大小写，规则同时作用于该域名及其子域名。走自研网络库的请求、以及与正常内容同域名的广告无法拦截。

### 2.2 SDK 拦截

1. 检查目标 App 中是否存在已知广告 SDK。
2. 存在时阻止其广告加载，同时回调加载失败，避免启动页卡住。
3. 不存在时跳过。
4. 激励视频默认放行，避免用户拿不到奖励。

| SDK | 开屏或插屏广告类 |
| --- | --- |
| 腾讯优量汇 | GDTSplashAd |
| 快手 | KSSplashAdView |
| 穿山甲 / GroMore | BUSplashAd |
| 百度 | BaiduMobAdSplash |
| Sigmob | WindSplashAdView |
| Google AdMob | GADAppOpenAd、GADInterstitialAd |
| AppLovin MAX | MAAppOpenAd、MAInterstitialAd |
| Unity Ads | UnityAds |

类名需在目标 App 上核实。

### 2.3 规则管理

- **内置规则**：合并 [AdAway](https://github.com/AdAway/adaway.github.io)、[AdGuard Filters](https://github.com/AdguardTeam/AdguardFilters) 移动广告段和 [anti-AD](https://github.com/privacy-protection-tools/anti-AD)，去重后 106,516 条（2026-12-23）。对外分发须遵守各来源许可证，其中 AdGuard 为 GPL-3.0。
- **URL 订阅**：下载规则文件，提取有效域名，去重后合并。下载或解析失败时保留原规则。
- **手动添加**：输入域名或网址，提取域名，加入黑名单或白名单。

优先级：白名单高于黑名单。规则修改后重启目标 App 生效。
