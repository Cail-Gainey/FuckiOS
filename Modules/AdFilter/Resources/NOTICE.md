# 内置规则来源与许可

Copyright 各来源作者。`Sources.json` 列出每个来源的固定 commit、源文件 URL、SHA-256、提取条数及合并数据校验和。

- AdAway default blocklist：AdAway 项目贡献者，CC BY 3.0。来源 https://github.com/AdAway/adaway.github.io 。原始 hosts 的署名与许可声明保存在 `RuleSources.zip`。
- AdGuard Mobile Filter / adservers：AdGuard Software Ltd. 与贡献者，GPL-3.0。来源 https://github.com/AdguardTeam/AdguardFilters 。完整许可证见 `Licenses/AdGuard-GPL-3.0.txt`。
- anti-AD：项目作者与贡献者，MIT。来源 https://github.com/privacy-protection-tools/anti-AD 。完整原始许可见 `Licenses/anti-AD-MIT.txt`。

本项目将纯整域规则提取、小写化、去重和排序；不包含路径、条件与例外规则，也不声称原项目认可本插件。各来源的署名和许可证必须随分发保留；AdGuard 派生规则仍适用 GPL-3.0，AdAway 部分仍适用 CC BY 3.0。

`BuiltinDomains.txt` 是可直接编辑的源数据。`RuleSources.zip` 提供完整输入快照；同目录的 `update_adfilter_rules.py` 提供变换源代码。无需联网即可重建：

```sh
python3 update_adfilter_rules.py --offline --resources .
```

这些许可说明仅适用于三方规则数据，不重新指定其他模块的许可。
