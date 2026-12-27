# PlayLog 0.4 · iOS Build 9 · 三应用整合版

> 本页记录改名前的安装包，桌面显示 PlayLog。当前源码中的 OneLog 名称和[新图标](../branding/README.md)未包含在该 IPA 中。

[项目首页](../../README.md) · [下载未签名包](https://github.com/Darkspace-As/Olog/actions/runs/51807586036/artifacts/17874215454) · [构建记录](https://github.com/Darkspace-As/Olog/actions/runs/51807586036) · [测试范围](../DEVELOPMENT_STATUS.md)

这是包含 PlayLog、BookLog 和 FilmLog 的 iPhone / iPad 测试候选。GitHub Releases 中的 [v0.4.0-rc.2](https://github.com/Darkspace-As/Olog/releases/tag/v0.4.0-rc.2) 是较早的游戏版 Build 7。历史上游戏端也曾使用 Build 9 编号，请用源码提交和构建记录区分。

## 核对文件

| 项目 | 三应用整合版 |
| --- | --- |
| 源码 | [`10f6d8266dc03a55c851e128ad501b310aff68b2`](https://github.com/Darkspace-As/Olog/commit/10f6d8266dc03a55c851e128ad501b310aff68b2) |
| 构建 | [运行 51807586036 · 设备包](https://github.com/Darkspace-As/Olog/actions/runs/51807586036/job/160297088102) |
| 设备 | iOS / iPadOS 17.0 及以上，arm64 |
| 应用标识 | `app.darkspace.playlog` |
| 原始文件 | `PlayLog-iOS-unsigned.ipa`，10,002,475 字节 |
| SHA-256 | `d8362cbfa0c1cfbf8c3ba48f4f238bfbeaa8a89b4b4878499afe329c3d64bbb4` |

登录 GitHub 后下载 Actions 附件，解压外层 ZIP，在原始 IPA 所在目录执行以下命令。请在签名前比对上述摘要，重新签名会改变文件内容。历史附件有保留期限，过期后仍可使用上方源码提交。

~~~bash
# macOS
shasum -a 256 PlayLog-iOS-unsigned.ipa
~~~

~~~powershell
# Windows PowerShell
Get-FileHash -Algorithm SHA256 .\PlayLog-iOS-unsigned.ipa
~~~

## 模拟器与真机

在 Mac 上安装 Xcode 26.3、XcodeGen 2.46.0 和 iOS 26 系列 iPhone 模拟器。在已有仓库的根目录创建独立工作树，可保留当前分支和未提交修改。

~~~bash
git worktree add --detach ../Olog-Build9 10f6d8266dc03a55c851e128ad501b310aff68b2
(cd ../Olog-Build9/ios && xcodegen generate && open PlayLog.xcodeproj)
~~~

1. 在 Xcode 中选择 `PlayLog` 方案，先选模拟器运行。首次打开可分别新增一场游玩、一本书和一部电影，完全退出并重开，检查选择的应用和三条记录。
2. 真机安装需要有效签名。使用已授权的开发团队、证书、已注册的测试设备和匹配的[描述文件](https://developer.apple.com/help/account/provisioning-profiles/create-a-development-provisioning-profile/)，按需启用[开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)。
3. 覆盖旧安装前，先分别导出并核对备份，确认原来的团队、应用标识和签名条件。条件不明时，保留旧安装，使用隔离测试设备。

## 验证范围

该提交的历史记录显示，重跑部分作业后共通过 195 项模拟器测试，包括 137 项宿主单元测试、25 项宿主界面测试、20 项 BookLogDev 和 13 项 FilmLogDev 界面测试。详见[原生测试记录](../DEVELOPMENT_STATUS.md)与[本地验证脚本](../../tests/integration/check_native.sh)。

真实账号授权与续期、旧版本升级、iPad 多窗口、后台唤醒和双设备同步仍需实机核对。提交反馈时请附设备、系统、版本、所在应用和复现步骤，并遮盖账号、密钥和私人档案。
