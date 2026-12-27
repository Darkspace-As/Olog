<p align="center">
  <a href="docs/branding/README.md"><img src="ios/PlatformMarks.xcassets/AppIcon.appiconset/OneLog.png" width="108" height="108" alt="OneLog · 薄荷书环"></a>
</p>
<h1 align="center">OneLog</h1>
<p align="center">
  <strong>记下玩过的游戏、读过的书和看过的电影。</strong><br>
  上次玩到哪一关，读到哪一页，追到哪一集，打开就能回顾。
</p>
<p align="center">
  iPhone &amp; iPad　·　iOS 17+　·　SwiftUI　·　本地优先
</p>
<p align="center">
  <a href="#三种记录方式">功能</a>　·　<a href="#应用图标">图标</a>　·　<a href="#安装与版本">版本</a>　·　<a href="#数据与备份">备份</a>　·　<a href="#技术栈与源码">源码</a>　·　<a href="docs/README.md">文档</a>
</p>

<p align="center">
  <a href="docs/images/olog/delivery-launch.png"><img src="docs/images/olog/delivery-launch.png" width="31%" alt="PlayLog 今天页，今日游玩、周活动和第一次游玩入口"></a>
  <a href="docs/images/olog/shell-books.png"><img src="docs/images/olog/shell-books.png" width="31%" alt="BookLog 阅读页，新建书籍与版本、导入 Reeden 备份入口"></a>
  <a href="docs/images/olog/shell-film.png"><img src="docs/images/olog/shell-film.png" width="31%" alt="FilmLog 片库页，已看、在看、想看和搜索影视入口"></a>
</p>
<p align="center">
  <strong>PlayLog · 游戏</strong>　　<strong>BookLog · 阅读</strong>　　<strong>FilmLog · 影视</strong><br>
  <sub>三张截图来自 Build 9 的 iPhone 模拟器，展示首次打开时的界面。点按可查看原图。</sub>
</p>

## 三种记录方式

OneLog 把三套独立的记录工具装进一个 App。每套工具都有自己的导航、搜索、主题和本地档案。无需登录第三方账号，就能从一条手动记录开始。

| 想记什么 | 第一条记录 | 下次打开时 |
| --- | --- | --- |
| **PlayLog** · 游戏 | 在「今天」点「记录第一次游玩」，填游戏名和时间 | 按平台、版本或周目回看游玩时长、成就和日记 |
| **BookLog** · 阅读 | 在「书架」点「新建书籍」，选版本，记下页码或章节 | 找回这一轮的阅读位置、摘录和笔记 |
| **FilmLog** · 影视 | 在「片库」点 ＋，选「离线手动添加」，再点「记录一次观影」 | 在片单中找电影，或查看追到哪一季、哪一集 |

点四格图标即可切换。游戏和阅读的入口在首页左上角，影视的入口在「我的片库」右侧。进入「管理应用」可以调整顺序、隐藏不常用的工具，或指定新窗口优先打开哪一项。隐藏后，档案仍保留在本机。

<details>
<summary><strong>游戏</strong>　平台累计 120 小时，今晚只玩了 45 分钟</summary>

平台累计时长和手动记录的每一次游玩分开保存。打开个人足迹，可以找到今晚的 45 分钟，补写一篇通关日记。

- 按平台和版本管理游戏库、收藏和待玩清单，查看可获取的成就和价格信息。
- 用六种布局、八种配色和[小程序](miniapps/README.md)调整首页。
- 按需[连接游戏平台](docs/mobile/IOS_ACCOUNTS.md)，或从 Windows [导入 PC 游戏档案](ios/Agent)。[各平台可读取的资料](docs/architecture/PLATFORM_LIMITS.md)

</details>

<details>
<summary><strong>阅读</strong>　换了译本，旧版的页码和摘录还能查到</summary>

同一作品可以收录多个版本。重读同一版时，开启新一轮阅读即可保留上次的进度。阅读器提供的汇总和自己记录的时间分开统计。

- 按书名或 ISBN 查询书目，从 EPUB 提取图书资料。正文仍在常用阅读器里阅读。
- 用智能书架、阅读日历与年度海报回顾书单。导入 Reeden 备份前可以预览，也可以授权只读访问指定 WebDAV 目录。[书库与导入说明](docs/book/HANDOFF.md)

</details>

<details>
<summary><strong>影视</strong>　重看一部电影，或接着追上周的剧</summary>

每次重看都能单独记录。电视剧和动漫可以在「季集管理与追剧进度」中逐集核对，播放器留下的进度不会自动算作看完。

- 手动录入、查询 TMDB 资料或导入 CSV / JSON 历史，用海报墙、片单与播出日历整理片库。
- Jellyfin、Plex、Emby、Trakt、Simkl 和 Bangumi 各自支持的授权、预览与导入方式见[来源接入进度](docs/film/TASK_BOARD.md)。

</details>

## 应用图标

薄荷色的书签绕成字母 **O**，右下角留出一截深色书签尾。当前源码暂用 **01 薄荷书环**。

<p align="center">
  <a href="docs/branding/icons/01-mint-loop.png"><img src="docs/branding/icons/01-mint-loop.png" width="14%" alt="01 薄荷书环"></a>
  <a href="docs/branding/icons/02-sky-pages.png"><img src="docs/branding/icons/02-sky-pages.png" width="14%" alt="02 晴空书页"></a>
  <a href="docs/branding/icons/03-star-orbit.png"><img src="docs/branding/icons/03-star-orbit.png" width="14%" alt="03 星轨"></a>
  <a href="docs/branding/icons/04-glass-cards.png"><img src="docs/branding/icons/04-glass-cards.png" width="14%" alt="04 叠光"></a>
  <a href="docs/branding/icons/05-apricot-journal.png"><img src="docs/branding/icons/05-apricot-journal.png" width="14%" alt="05 杏色手帐"></a>
  <a href="docs/branding/icons/06-landscape.png"><img src="docs/branding/icons/06-landscape.png" width="14%" alt="06 山海留影"></a>
</p>

从左至右依次为薄荷书环、晴空书页、星轨、叠光、杏色手帐和山海留影。[查看带编号的图标画廊与原图](docs/branding/README.md)。其余五款保留为主题素材，暂未开放应用内切换。

## 安装与版本

| 版本 | 桌面显示 | 获取方式 |
| --- | --- | --- |
| **当前源码** | OneLog · 新图标 | [默认分支](https://github.com/Darkspace-As/Olog/tree/main)，尚无对应 IPA |
| **0.4 · Build 9** | PlayLog · 旧图标 | 三应用测试版，[未签名 IPA](https://github.com/Darkspace-As/Olog/actions/runs/51807586036/artifacts/17874215454) · [校验与安装](docs/releases/ios-build9.md) |
| **Build 7** | PlayLog | [历史预发行版](https://github.com/Darkspace-As/Olog/releases/tag/v0.4.0-rc.2)，仅含游戏端 |

Build 9 的 [Actions 附件](https://github.com/Darkspace-As/Olog/actions/runs/51807586036) 有保留期限，下载可能需要登录。安装需要有效签名。升级前请先导出并核对备份，保留原有安装。

<details>
<summary>在 Mac 上打开 iOS 工程</summary>

准备 Xcode、XcodeGen 和 iPhone 模拟器。[Build 9](docs/releases/ios-build9.md) 使用 Xcode 26.3、XcodeGen 2.46.0 和 iOS 26 系列模拟器。以下命令打开当前源码。

~~~bash
git clone https://github.com/Darkspace-As/Olog.git
cd Olog
(cd ios && xcodegen generate && open PlayLog.xcodeproj)
~~~

整合版沿用 `PlayLog` 工程与方案、`app.darkspace.playlog` 安装标识及原有数据路径。仓库地址仍是 `Darkspace-As/Olog`。只开发阅读或影视时，也可以从仓库根目录打开对应的独立工程。

~~~bash
(cd ios/Modules/BookLog/DevHost && xcodegen generate && open BookLogDev.xcodeproj)
(cd ios/Modules/FilmLog/DevHost && xcodegen generate && open FilmLogDev.xcodeproj)
~~~

</details>

<details>
<summary>Windows 采集器、Android 与其他平台</summary>

| 平台 | 用途 | 入口 |
| --- | --- | --- |
| Windows · PlayLog Agent | 独立采集游玩、截图和存档，手机端可预览导入 | [主线说明](agent/README.md) · [独立 0.7.1 候选](https://github.com/Darkspace-As/Olog/pull/17) |
| Android | 记录游戏、管理游戏库和互传文件 | [Android 指南](docs/mobile/MOBILE.md) |
| Web / PWA、桌面、自托管 | 浏览游戏档案、在电脑上记录游玩或通过容器部署 | [快速开始](docs/QUICK_START.md) |

</details>

## 数据与备份

**换手机前**，先在各应用中导出档案，再从四格菜单打开「备份与恢复」。添加导出的文件，选择「加密保存组合备份」。保存后用「检查并拆分组合备份」核对副本，恢复时逐项确认。请另行保管密码。

**在两台设备间接续记录**，从「加密云同步」按应用配对，使用专用 HTTPS WebDAV 目录交换增量。遇到冲突时先核对双方版本。后台执行时间由系统安排，仍需另存完整备份。

旧版覆盖升级、真实账号续期、双机并发与 iPad 多窗口的验证进度见[开发状态](docs/DEVELOPMENT_STATUS.md)。

## 技术栈与源码

OneLog 使用 Swift 和 SwiftUI，支持 iOS 17 及以上系统，在 iOS 26 上使用系统 Liquid Glass。宿主协调应用切换、后台任务和组合备份。三套工具各自维护页面、业务规则与数据格式。

| 模块 | 语言与技术 | 代码入口 |
| --- | --- | --- |
| OneLog | SwiftUI、UIKit、XcodeGen | [启动](ios/App/PlayLog.swift) · [接入](ios/AppShell/PlayLogHost.swift) · [切换器](ios/AppShell/MultiAppShell.swift) · [备份](ios/AppShell/BackupCenter.swift) |
| PlayLog | Swift、Codable、WebKit、JavaScript | [游戏库](ios/Library) · [游玩记录](ios/Journal) · [账号](ios/Accounts) · [同步](ios/Sync) |
| BookLog | Swift Package Manager、SQLite、zlib | [书库核心](ios/Modules/BookLog/Sources/BookLogCore) · [阅读界面](ios/Modules/BookLog/Sources/BookLogUI) |
| FilmLog | Swift Package Manager、SQLite、Keychain | [片库核心](ios/Modules/FilmLog/Sources/FilmLogCore) · [影视界面](ios/Modules/FilmLog/Sources/FilmLogUI) |
| 其他客户端与服务 | Rust、Java、JavaScript、Python | [Agent](agent) · [Android](android) · [Web](web) · [服务端](playlog_core) |
| 验证 | XCTest、XCUITest、Python、Node.js | [单元测试](ios-tests) · [界面测试](ios-ui-tests) · [跨端回归](tests/README.md) |

[文档中心](docs/README.md) · [开发状态](docs/DEVELOPMENT_STATUS.md) · [后续计划](docs/ROADMAP.md) · [协作约定](AGENTS.md) · [反馈问题](https://github.com/Darkspace-As/Olog/issues)

## 许可与致谢

仓库尚未声明统一的项目许可证。复用代码、素材或数据前请确认对应授权。感谢 [SQLite](https://www.sqlite.org/copyright.html)、[zlib](https://zlib.net/zlib_license.html)、[XcodeGen](https://github.com/yonaskolb/XcodeGen/blob/master/LICENSE) 和 [psutil](https://github.com/giampaolo/psutil)。另见 [Agent 依赖](agent/Cargo.toml)、[Open Library](https://openlibrary.org/developers/api) 和 [TMDB](https://developer.themoviedb.org/docs/faq) 的使用说明。

This product uses the TMDB API but is not endorsed or certified by TMDB.
