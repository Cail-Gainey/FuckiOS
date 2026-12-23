# GitHub 越狱源

唯一源地址：https://cail-gainey.github.io/FuckiOS/

| 环境 | 源中包名 | deb 架构 |
| --- | --- | --- |
| Dopamine RootHide | FuckiOS-RootHide | iphoneos-arm64e |
| 标准 rootless | FuckiOS-Rootless | iphoneos-arm64 |

一个平面 APT 源（`deb https://cail-gainey.github.io/FuckiOS/ ./`）同时提供两种架构，根目录包含 `Release`、`Packages`、`Packages.gz`、`Packages.bz2` 和 `pool/`。显示名称与下载路径用后缀区分；包管理器仍按实际 Architecture 判断兼容性。历史 Release 的原始 deb 保持原样，统一索引补充显示后缀，不改变包标识、版本或校验和。之前添加 `/rootless/` 或 `/roothide/` 的用户应移除旧地址，改为唯一源地址。

每个包附长度、MD5、SHA-256、SHA-512；Release 校验索引。当前源通过 HTTPS 提供，不配置 GPG 签名密钥；包管理器需要允许未签名的越狱源。iOS 包管理器添加与安装仍需实机验证。

## tag 自动发布

1. 任意 tag push 触发现有构建工作流；只在 GitHub Actions 中构建 rootless 与 roothide 完整 deb。
2. 包版本通过 `PACKAGE_VERSION` 传入 Theos；CI 核对生成包版本确实匹配 tag。
3. 两个架构都通过验证后发布 GitHub Release，只上传完整合集，不上传 `empty/` 或 `isolated-adfilter/` 验证包。
4. Release job 成功后通过显式 `workflow_dispatch` 触发 main 上的 `publish-source.yml`。不能仅依赖 `release.published`，因为 `GITHUB_TOKEN` 创建 Release 不会触发另一个普通工作流；`workflow_dispatch` 是官方允许的例外。
5. 从所有非草稿 Release 重新下载完整架构对，保留历史版本、按 Debian 版本降序生成索引，原子部署 GitHub Pages。下载、校验或版本检查失败时不部署，线上旧源保持可用。

推荐使用 `v1.2.3`；包版本是 `1.2.3`。`v1.2.3-rc.1` 映射为 `1.2.3~rc.1`，确保正式版能够升级预发布版。非数字或不符合 Debian 规则的 tag 使用 `0~tag.<SHA256>` 快照版本，低于正常数字版本，不替代已安装的稳定版本。

发布例子（版本由维护者确定）：

```sh
git tag v0.1.1
git push origin v0.1.1
```

手动从 GitHub 发布、编辑或删除 Release 也会重建源。需要重新部署时可运行 Actions → Publish jailbreak source → Run workflow。没有已发布 tag 时，工作流生成一个有效的空源；不会冒充发布未打 tag 的 CI 包。

## GitHub 设置与权限

Pages 使用 Actions 构建模式。`github-pages` 环境仅允许 `main` 部署；tag 发布显式触发 main 上的源工作流，因此任意 tag 路径也能发布。触发 job 使用 `actions: write`；源工作流需要 `contents: read`、部署 job 的 `pages: write` 与 `id-token: write`。不需要个人访问令牌或额外 secrets。Actions、Theos 和 SDK 都固定版本。

源发布使用独立并发组；每次都从当前全部 Release 重建，因此较晚完成的 tag 也不会使源丢失其他版本。GitHub Pages 仅在成功部署后替换现有站点。

## 验证

```sh
python3 Tests/RepositoryTests.py
bash Tests/run.sh
python3 scripts/check_project.py
```

单元测试验证 Debian 排序、预发布升级、任意 tag 映射、多行控制字段、统一源的两种后缀和实际架构、历史版本、包与 Release 校验和、重复版本冲突、缺少架构和下载校验失败；不构建或安装插件。实机添加源后，应能按包名后缀确认环境，包管理器按对应架构处理安装，刷新后能升级到更高数字 tag 版本。

官方依据：

- [Theos 固定版本 package.mk](https://github.com/roothide/theos/blob/1d4b7190cead5f9ae7130724b8d435f449af506f/makefiles/package.mk)
- [GitHub Token 触发限制](https://docs.github.com/en/actions/how-tos/writing-workflows/choosing-when-your-workflow-runs/triggering-a-workflow)
- [GitHub Pages REST API](https://docs.github.com/en/rest/pages/pages#create-a-github-pages-site)
- [GitHub Pages 部署工作流](https://docs.github.com/en/pages/getting-started-with-github-pages/using-custom-workflows-with-github-pages)
