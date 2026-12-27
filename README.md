<p align="center">
  <img src="ios/PlatformMarks.xcassets/AppIcon.appiconset/OneLog.png" width="84" height="84" alt="OneLog 薄荷书环图标">
</p>
<h1 align="center">OneLog</h1>
<p align="center">
  <strong>上次玩到哪一关，读到哪一页，看到哪一集？</strong><br>
  在 iPhone 和 iPad 上，把游戏、阅读和观影的进度与回忆留在自己手里。
</p>
<p align="center">
  <strong>iOS 17+</strong>　·　SwiftUI　·　本地优先　·　<a href="docs/releases/ios-build9.md">Build 9 · 旧版安装包</a>
</p>
<p align="center">
  <a href="docs/branding/README.md">六款图标</a>　·　<a href="#三种记录方式">功能</a>　·　<a href="#安装与运行">安装</a>　·　<a href="#数据与备份">备份</a>　·　<a href="#技术栈与源码">源码</a>　·　<a href="docs/README.md">文档</a>
</p>

<p align="center">
  <a href="docs/images/olog/delivery-launch.png"><img src="docs/images/olog/delivery-launch.png" width="31%" alt="PlayLog 今天页，显示今日游玩、周活动和第一次游玩入口"></a>
  <a href="docs/images/olog/shell-books.png"><img src="docs/images/olog/shell-books.png" width="31%" alt="BookLog 阅读页，显示自建书籍与版本、导入 Reeden 备份入口"></a>
  <a href="docs/images/olog/shell-film.png"><img src="docs/images/olog/shell-film.png" width="31%" alt="FilmLog 片库页，显示已看、在看、想看和搜索影视入口"></a>
</p>
<p align="center">
  <strong>PlayLog · 游戏</strong>　　<strong>BookLog · 阅读</strong>　　<strong>FilmLog · 影视</strong><br>
  <sub>Build 9 的 iPhone 模拟器截图，展示首次打开时的空档案。点击可查看原图。</sub>
</p>

## 三种记录方式

OneLog 把三个应用装在同一个安装包里。游戏有自己的时间线，书籍按版本管理，剧集按季追踪。每个应用都有独立的导航、搜索、主题和本地档案。不登录第三方账号也可以开始记录。

| 应用 | 先试一条记录 | 以后可以回看什么 |
| --- | --- | --- |
| **PlayLog** | 在「今天」点「记录第一次游玩」，填入游戏名和时间 | 各平台版本、每次游玩、不同周目、成就和日记 |
| **BookLog** | 在「书架」点「新建书籍」，为正在读的版本记录页码或章节 | 每轮阅读的进度、摘录、笔记、阅读日历和年度海报 |
| **FilmLog** | 在「片库」点右上角 ＋，选「离线手动添加」。打开电影后点「记录一次观影」 | 电影重看记录、电视剧和动漫的季集进度、片单、评分与影评 |

**切换应用**　点四格图标。游戏和阅读的入口在首页左上角，影视的入口在「我的片库」右边。进入「管理应用」可以调整顺序、隐藏不用的应用，或为新窗口指定启动应用。隐藏后，原有记录仍保存在本机。

<details>
<summary><strong>PlayLog</strong>　分清平台累计时长和自己记录的每一场游戏</summary>

Steam 里显示的 120 小时是平台累计值。今晚单独记录的 45 分钟会出现在个人足迹中，方便补写通关心得。两种数字分开保存，避免把历史累计量算成今天的游玩时间。

- 浏览游戏库、版本、收藏与待玩清单，查看可获取的成就和价格信息。
- 用六种布局、八种配色和[小程序](miniapps/README.md)调整首页。
- 按需连接[游戏平台](docs/mobile/IOS_ACCOUNTS.md)，或从 Windows 导入 [PC 游戏档案](ios/Agent)。各平台可读字段见[来源说明](docs/architecture/PLATFORM_LIMITS.md)。

</details>

<details>
<summary><strong>BookLog</strong>　同一本书，换译本或重读都能保留上次的记录</summary>

一本小说读完后，换一个译本可以在同一作品下增加版本。再次读同一版时可以开启新一轮阅读，保留上次读到的位置和摘录。

- 按书名或 ISBN 查询书目，从 EPUB 提取书名等资料。正文仍在常用阅读器中阅读。
- 整理智能书架、阅读时间与书评。导入 Reeden 备份时先看预览，也可以授权只读访问指定 WebDAV 目录。
- 阅读器提供的汇总和手工记录分开统计。[书库与导入说明](docs/book/HANDOFF.md)

</details>

<details>
<summary><strong>FilmLog</strong>　电影可以重看，剧集可以接着追</summary>

把电影加入「想看」，看完后单独记下一次观影。追剧时打开「季集管理与追剧进度」，按季核对看过的集数。播放器留下的进度不会直接算作看完。

- 支持手动录入、TMDB 资料查询和 CSV / JSON 历史导入。用片单、海报墙与播出日历整理片库。
- Jellyfin、Plex、Emby、Trakt、Simkl 和 Bangumi 的授权、预览和导入能力各有差异。[逐项查看接入进度](docs/film/TASK_BOARD.md)

</details>

## 安装与运行

**iPhone / iPad**　[获取 Build 9 未签名 IPA](https://github.com/Darkspace-As/Olog/actions/runs/51807586036/artifacts/17874215454) · [文件校验与安装说明](docs/releases/ios-build9.md) · [构建记录](https://github.com/Darkspace-As/Olog/actions/runs/51807586036)

Build 9 包含三个应用，仍显示 PlayLog 和旧图标。OneLog 名称和新图标仅在当前源码中。GitHub Actions 附件有保留期限，下载可能需要登录。IPA 需要有效签名才能安装。历史预发行版 [Build 7](https://github.com/Darkspace-As/Olog/releases/tag/v0.4.0-rc.2) 仅包含游戏端。已有档案请先备份，保留旧安装。

**在 Mac 上运行**　准备 Xcode、XcodeGen 和 iPhone 模拟器。Build 9 使用 Xcode 26.3、XcodeGen 2.46.0 和 iOS 26 系列模拟器。以下命令打开默认分支的工程。

~~~bash
git clone https://github.com/Darkspace-As/Olog.git
cd Olog
(cd ios && xcodegen generate && open PlayLog.xcodeproj)
~~~

在 Xcode 中选中 `PlayLog` 方案和 iPhone 模拟器，按 ⌘R。宿主沿用原来的工程名和 `app.darkspace.playlog` 标识，便于延续旧安装和本地档案。[复现 Build 9 的源码版本](docs/releases/ios-build9.md)

<details>
<summary>配套工具与其他平台</summary>

| 平台 | 用途 | 入口 |
| --- | --- | --- |
| Windows · PlayLog Agent | 单独运行的游戏采集器，整理游玩、截图和存档。手机端可预览导入 | [主线说明](agent/README.md) · [独立 0.7.1 候选](https://github.com/Darkspace-As/Olog/pull/17) |
| Android | 游戏记录、游戏库和文件互传 | [Android 指南](docs/mobile/MOBILE.md) |
| Web / PWA、桌面、自托管 | 浏览器查看游戏档案、电脑记录游玩或通过容器部署 | [快速开始](docs/QUICK_START.md) |

</details>

## 数据与备份

- **本地记录**　三个应用分别管理档案、账号和偏好。需要外部资料时，再授权对应来源。导入前先核对作品、账号和已有记录。
- **换机备份**　在四格菜单中打开「备份与恢复」，将各应用导出的文件添加到组合备份，选择「加密保存组合备份」。保存后可重新选择文件核对副本。恢复时按应用分别确认。
- **两台设备接续**　在「加密云同步」中按应用配对，通过专用 HTTPS WebDAV 目录交换增量。遇到冲突先核对双方版本。后台执行时间由系统安排。

请另外保留完整备份和密码。增量同步无法替代完整备份。旧版升级、真实账号续期、双机并发与 iPad 多窗口仍需实机验证。[验证范围](docs/DEVELOPMENT_STATUS.md)

## 技术栈与源码

应用使用 SwiftUI 构建，在 iOS 26 上使用系统 Liquid Glass。宿主负责切换应用、协调后台任务和组合备份。每个应用自行决定页面结构、业务规则和数据格式。

| 部分 | 主要技术 | 代码入口 |
| --- | --- | --- |
| iOS 宿主 | Swift、SwiftUI、UIKit、XcodeGen | [启动](ios/App/PlayLog.swift) · [三应用接入](ios/AppShell/PlayLogHost.swift) · [切换器](ios/AppShell/MultiAppShell.swift) |
| PlayLog | Swift、Codable、WebKit、JavaScript | [游戏库](ios/Library) · [游玩记录](ios/Journal) · [平台账号](ios/Accounts) · [同步](ios/Sync) |
| BookLog | Swift Package Manager、SQLite、zlib | [书库核心](ios/Modules/BookLog/Sources/BookLogCore) · [阅读界面](ios/Modules/BookLog/Sources/BookLogUI) |
| FilmLog | Swift Package Manager、SQLite、Keychain | [片库核心](ios/Modules/FilmLog/Sources/FilmLogCore) · [影视界面](ios/Modules/FilmLog/Sources/FilmLogUI) |
| 其他客户端与服务 | Rust、Java、JavaScript、Python | [Agent](agent) · [Android](android) · [Web](web) · [服务端](playlog_core) |
| 验证 | XCTest、XCUITest、Python、Node.js | [单元测试](ios-tests) · [界面测试](ios-ui-tests) · [跨端回归](tests/README.md) |

<details>
<summary>单独开发书籍或影视模块</summary>

在仓库根目录选择一条命令，打开后使用同名方案。两个开发工程各自独立，整合版仍从上面的 `PlayLog` 方案启动。

~~~bash
(cd ios/Modules/BookLog/DevHost && xcodegen generate && open BookLogDev.xcodeproj)
(cd ios/Modules/FilmLog/DevHost && xcodegen generate && open FilmLogDev.xcodeproj)
~~~

</details>

[文档中心](docs/README.md) · [开发状态](docs/DEVELOPMENT_STATUS.md) · [路线图](docs/ROADMAP.md) · [协作约定](AGENTS.md) · [反馈问题](https://github.com/Darkspace-As/Olog/issues)

## 许可与致谢

仓库尚未声明统一的项目许可证。复用代码、素材或数据前请确认对应授权。感谢 [SQLite](https://www.sqlite.org/copyright.html)、[zlib](https://zlib.net/zlib_license.html)、[XcodeGen](https://github.com/yonaskolb/XcodeGen/blob/master/LICENSE) 和 [psutil](https://github.com/giampaolo/psutil)。另见 [Agent 依赖](agent/Cargo.toml)、[Open Library](https://openlibrary.org/developers/api) 和 [TMDB](https://developer.themoviedb.org/docs/faq) 的使用说明。

This product uses the TMDB API but is not endorsed or certified by TMDB.
