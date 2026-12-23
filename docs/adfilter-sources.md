# 内置广告规则快照

2026-12-23 获取并固定三个来源的版本；合并后 **117,998** 个唯一域名。`ADFliter.md` 的 106,516 条是文档记录值，不能由当前源快照复现，本实现不伪造该数量。

| 来源 | 提取域名数 | 许可 |
| --- | ---: | --- |
| AdAway hosts | 6,538 | CC BY 3.0 |
| AdGuard Mobile / adservers | 891 | GPL-3.0 |
| anti-AD domains | 112,191 | MIT |

固定 commit、下载 URL 和 SHA-256 见 [Sources.json](../Modules/AdFilter/Resources/Sources.json)。原始输入、署名与完整许可证随模块安装，见 [NOTICE.md](../Modules/AdFilter/Resources/NOTICE.md)。设置页不添加许可说明或装饰控件。

更新或重建使用标准库脚本；联网模式仍下载固定 commit，升级来源须显式修改脚本版本：

```sh
python3 scripts/update_adfilter_rules.py
python3 scripts/update_adfilter_rules.py --offline
```

离线模式必须得到相同 `BuiltinDomains.txt` 与 `Sources.json`。CI 校验来源校验和、排序与去重，并对比离线重建结果。资源由 `Modules/AdFilter/Makefile` 安装；`FI_MODULES` 排除模块时不保留资源。
