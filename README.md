<p align="center">
  <a href="docs/branding/README.md"><img src="ios/PlatformMarks.xcassets/AppIcon.appiconset/OneLog.png" alt="OneLog 叠光图标，薄荷绿、天蓝和淡紫三层玻璃卡片" width="124" height="124"></a>
</p>

<h1 align="center">OneLog</h1>

<p align="center">
  <strong>你的游戏日记、私人书架和观影片库</strong><br>
  记下今天玩了多久、读到哪一页、追到哪一集。
</p>

<p align="center">
  iPhone &amp; iPad　·　iOS 26+　·　SwiftUI　·　本地优先
</p>

<p align="center">
  <a href="#三种记录方式">功能</a>　·　<a href="#安装与版本">安装</a>　·　<a href="#数据与备份">备份</a>　·　<a href="#技术栈与源码">源码</a>　·　<a href="docs/README.md">文档</a>
</p>

<p align="center">
  <a href="docs/images/olog/delivery-launch.png"><img src="docs/images/olog/delivery-launch.png" width="31%" alt="PlayLog 今天页，今日游玩时长和一周活动"></a>
  <a href="docs/images/olog/shell-books.png"><img src="docs/images/olog/shell-books.png" width="31%" alt="BookLog 阅读页，新建书籍与版本和导入备份入口"></a>
  <a href="docs/images/olog/shell-film.png"><img src="docs/images/olog/shell-film.png" width="31%" alt="FilmLog 片库页，已看、在看和想看分组"></a>
</p>
<p align="center">
  <strong>PlayLog · 游戏</strong>　　 <strong>BookLog · 阅读</strong>　　 <strong>FilmLog · 影视</strong><br>
  <sub>Build 9 的 iPhone 模拟器截图，点按可查看原图。</sub>
</p>

OneLog 把三套独立的记录工具放在同一个 App 里。[「叠光」图标](docs/branding/README.md)的三层玻璃卡片分别代表游戏、阅读和影视。它们共用一个入口，各自保留自己的导航、搜索、主题和本地档案。

## 三种记录方式

无需连接第三方账号就能开始。点左上角的四格按钮，菜单会从按钮旁展开。选择 **首页** 可进入 OneLog 统一管理，也可以直接切换到 PlayLog、BookLog 或 FilmLog。切回来时，已打开的页面会保留在当前窗口。

| 页面 | 左上角 | 右上角 |
| --- | --- | --- |
| 首页 · PlayLog | 切换、调整首页组件 | 手动记录、游戏库搜索、Steam 搜索导入、文件导入 |
| 阅读 · BookLog | 切换 | 导入备份 |
| 片库 · FilmLog | 切换、筛选与排序 | 搜索影视、添加与显示方式 |

### OneLog 首页

从这里可以打开已启用的应用，也可以统一管理它们。

- **全局设置**　默认在切到后台时用 OneLog 遮盖当前窗口。关闭后，多任务预览可能显示当前内容。
- **管理应用**　调整顺序、设置新窗口的启动应用，或隐藏暂时不用的应用。隐藏后仍保留本机档案。
- **备份与恢复**　组合或拆分各应用导出的文件，按应用核对恢复目标。
- **加密云同步**　分别管理各应用的配对和授权。
- **自动检查**　统一暂停或恢复自动检查，也可以按应用单独调整。

### PlayLog · 这次玩了多久？

Steam 上的 120 小时是累计时长。今晚新记的 45 分钟单独出现在个人足迹里，方便你回到这一场游玩，补上通关心得。

- 用首页右上角的 **＋** 选择记录来源。文件导入支持本机游戏与场次 JSON，以及 PlayLog Agent 的 ZIP 或 JSON 档案。点游戏封面打开 Steam 资料，遇到重名或未收录的游戏可手动搜索或查看原档案。
- 在左上角的 **首页组件** 中按数据、回顾、工具和成就筛选 24 个组件。打开「只看已开启」可以直接拖动排序，原有布局升级时会保留。
- 在 **游玩概况** 里切换今日和本周，选择数字、柱形、条形、饼图或环形图。点目标卡调整每日时长。系列和即将通关在个人档案中标记。
- **年度游戏报告** 同页展示全年日历、游戏排行、时段、成就和游戏拼图。右上角可预览分享卡。已知解锁只统计有日期的近期 Steam 记录，当前累计进度单列。
- 用六种布局、八种配色和[小程序](miniapps/README.md)调整首页。还可以[连接游戏平台](docs/mobile/IOS_ACCOUNTS.md)，或从 Windows [导入 PC 游戏档案](ios/Agent)。[各平台可读取的资料](docs/architecture/PLATFORM_LIMITS.md)

### BookLog · 换了译本，上次的摘录还在吗？

一本书可以有多个版本，同一版本也可以读很多遍。新开一轮阅读，之前的页码、摘录与笔记仍然可以查到。

- 在「书架」新建书籍，选好版本，按页码或章节记录进度。用智能书架、阅读日历和年度海报回顾读过的书。
- 按书名或 ISBN 查书，也可以从 EPUB 提取书目资料。正文仍在常用阅读器中阅读。导入 Reeden 备份前可先预览，支持只读访问指定的 WebDAV 目录。[书库与导入说明](docs/book/HANDOFF.md)

### FilmLog · 上周追到哪一集？

电影每重看一次，都能留下一条独立的观影记录。电视剧和动漫按季、集追踪。播放器留下的进度不会直接算作看完。

- 在「片库」点 ＋，选择「离线手动添加」或查询 TMDB。把电影加入「想看」，看完后点「记录一次观影」。用片单、海报墙和播出日历整理片库。
- 可从 CSV 或 JSON 导入历史。Jellyfin、Plex、Emby、Trakt、Simkl 和 Bangumi 的授权与导入范围见[接入进度](docs/film/TASK_BOARD.md)。

## 安装与版本

**OneLog 使用「叠光」图标。** 自 Build 11 起，整合包最低要求 iOS 26。下表中的测试包需自行签名，历史版本沿用原系统要求。

| 版本 | 包含内容 | 入口 |
| --- | --- | --- |
| OneLog · 当前源码 | 游戏、阅读、影视 | [整合分支](https://github.com/Darkspace-As/Olog/tree/integration/multi-app) · [图标画廊](docs/branding/README.md) |
| 0.4 · Build 11 | iOS 26+ 悬浮导航，首页回顾卡片与主机商品详情 | [未签名 IPA 压缩包](https://github.com/Darkspace-As/Olog/actions/runs/52237759093/artifacts/18027667580) · [校验记录](docs/development/DEVELOPMENT_LOG.md) |
| 0.4 · Build 9 | 三应用测试版，需自行签名 | [未签名 IPA](https://github.com/Darkspace-As/Olog/actions/runs/51807586036/artifacts/17874215454) · [校验与安装](docs/releases/ios-build9.md) |
| Build 7 | 早期游戏版 | [历史预发行版](https://github.com/Darkspace-As/Olog/releases/tag/v0.4.0-rc.2) |

[Actions 附件](https://github.com/Darkspace-As/Olog/actions/runs/52237759093)有保留期限，下载可能需要登录 GitHub。升级前请先导出并核对备份，保留原有安装。

## 数据与备份

**换机或重装前**

1. 分别导出需要保留的游戏、阅读和影视档案。
2. 点四格按钮，进入「首页」→「备份与恢复」，添加导出的文件，选择「加密保存组合备份」。
3. 用「检查并拆分组合备份」核对副本。恢复时按应用逐项确认。请另外保管密码，OneLog 无法找回遗忘的密码。

**在 iPhone 和 iPad 之间同步**

在 OneLog 首页打开「加密云同步」，按应用配对，通过专用 HTTPS WebDAV 目录交换增量。遇到冲突时先核对两端的版本。系统会安排后台执行时间，请另外保留完整备份。[查看实机验证范围](docs/DEVELOPMENT_STATUS.md)

## 技术栈与源码

OneLog 使用 Swift 和 SwiftUI 开发，在 iOS 26 上使用系统 Liquid Glass。宿主负责应用切换、后台任务与组合备份。各应用独立管理页面、业务规则和数据格式。

| 模块 | 语言与技术 | 代码入口 |
| --- | --- | --- |
| OneLog | SwiftUI、UIKit、XcodeGen | [启动](ios/App/PlayLog.swift) · [接入](ios/AppShell/PlayLogHost.swift) · [切换器](ios/AppShell/MultiAppShell.swift) · [备份](ios/AppShell/BackupCenter.swift) |
| PlayLog | SwiftUI、Swift Charts、Codable、WebKit、JavaScript | [游戏库](ios/Library) · [游玩记录](ios/Journal) · [账号](ios/Accounts) · [同步](ios/Sync) |
| BookLog | Swift Package Manager、SQLite、zlib | [书库核心](ios/Modules/BookLog/Sources/BookLogCore) · [阅读界面](ios/Modules/BookLog/Sources/BookLogUI) |
| FilmLog | Swift Package Manager、SQLite、Keychain | [片库核心](ios/Modules/FilmLog/Sources/FilmLogCore) · [影视界面](ios/Modules/FilmLog/Sources/FilmLogUI) |
| 其他客户端与服务 | Rust、Java、JavaScript、Python | [Agent](agent) · [Android](android) · [Web](web) · [服务端](playlog_core) |
| 验证 | XCTest、XCUITest、Python、Node.js | [单元测试](ios-tests) · [界面测试](ios-ui-tests) · [跨端回归](tests/README.md) |

<details>
<summary>在 Mac 上打开 iOS 工程</summary>

当前源码从 Build 11 起要求 Xcode 26 和 iOS 26 SDK。使用 XcodeGen 生成工程，并选择 iOS 26 或更高版本的 iPhone 模拟器。[Build 9](docs/releases/ios-build9.md) 使用 Xcode 26.3、XcodeGen 2.46.0 和 iOS 26 系列模拟器。以下命令打开当前源码。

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

## 项目文档

[文档中心](docs/README.md)　·　[已完成与待验证](docs/DEVELOPMENT_STATUS.md)　·　[后续计划](docs/ROADMAP.md)　·　[协作约定](AGENTS.md)　·　[反馈问题](https://github.com/Darkspace-As/Olog/issues)

## 许可与致谢

仓库尚未声明统一的项目许可证。复用代码、素材或数据前请确认对应授权。感谢 [SQLite](https://www.sqlite.org/copyright.html)、[zlib](https://zlib.net/zlib_license.html)、[XcodeGen](https://github.com/yonaskolb/XcodeGen/blob/master/LICENSE) 和 [psutil](https://github.com/giampaolo/psutil)。另见 [Agent 依赖](agent/Cargo.toml)、[Open Library](https://openlibrary.org/developers/api) 和 [TMDB](https://developer.themoviedb.org/docs/faq) 的使用说明。

This product uses the TMDB API but is not endorsed or certified by TMDB.
