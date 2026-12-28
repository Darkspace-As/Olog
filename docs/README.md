# OneLog 文档中心

**OneLog 0.4 · Build 18**　[方案 F 游戏模块与待验证项](product/PLAYLOG-PLAN-F.md) · 预览构建，游戏来源 Games fa87588。

**游戏模块 · Build 17 反馈修正**　[Steam 短读、成就墙、个人页与设置](product/PLAYLOG-BUILD18.md) · 源码及本地验证

**游戏库与个人页调整**　[五处修改及本地检查](product/PLAYLOG-PROFILE-REFINEMENT.md) · 本轮未运行模拟器

**四栏导航**　[上轮模拟器实测与录屏](product/PLAYLOG-FOUR-TABS.md) · [固定运行截图](product/BASELINES.md) · [设计变更](architecture/UI_SPEC.md)

> **游戏库和账号**　[游戏库](../ios/Library/Library.swift) · [账号读取](../ios/AccountRead.js) · [数据边界](development/AI_HANDOFF.md) · [界面规范](architecture/UI_SPEC.md)

> **2026-12-28 · 游戏详情**　[游戏资料与统计](../ios/Library/Discover.swift) · [个人时间轴](../ios/Library/GameStatistics.swift) · [接手说明](development/AI_HANDOFF.md)。本轮只更新源码。

**发现页**　[界面约定](architecture/UI_SPEC.md) · [入口及数据边界](development/AI_HANDOFF.md) · [待验证项](development/TASK_BOARD.md)

[项目首页](../README.md) · [Build 9 安装与校验](releases/ios-build9.md) · [已完成与待验证](DEVELOPMENT_STATUS.md) · [后续计划](ROADMAP.md)

**OneLog 0.4（11）** 使用[叠光图标](branding/README.md)和 iOS 26 原生玻璃导航。见[构建与验证记录](development/DEVELOPMENT_LOG.md)。历史版本以 [`10f6d8266d`](https://github.com/Darkspace-As/Olog/commit/10f6d8266dc03a55c851e128ad501b310aff68b2) 为 Build 9 候选基线。Windows Agent 独立维护。下方按使用场景和代码位置组织，旧版验收、交接和研究记录归在页末。

## 使用与排查

| 我想做什么 | 从这里开始 |
| --- | --- |
| 对比六款图标，查看默认图标 | [图标画廊](branding/README.md) · [iOS 资源](../ios/PlatformMarks.xcassets/AppIcon.appiconset) |
| 找到三应用整合版，核对手上的 IPA | [Build 9 下载、校验与实机准备](releases/ios-build9.md) |
| 了解某项功能是否已验证 | [开发状态与证据](DEVELOPMENT_STATUS.md) · [已报告的问题](https://github.com/Darkspace-As/Olog/issues) |
| 连接游戏账号，检查导入的数据范围 | [账号说明](mobile/IOS_ACCOUNTS.md) · [平台限制](architecture/PLATFORM_LIMITS.md) |
| 备份或更换设备 | [组合备份](../README.md#数据与备份) · [游戏端互传与恢复](mobile/MOBILE_SYNC.md) · [Build 9 配对指南](https://github.com/Darkspace-As/Olog/blob/10f6d8266dc03a55c851e128ad501b310aff68b2/README.md#配对后的自动云同步) |
| 运行配套工具 | [Android](mobile/MOBILE.md) · [Web、桌面与自托管](QUICK_START.md) · [小程序](../miniapps/README.md) |
| 使用 Windows 采集器 | [0.7.1 独立候选说明](https://github.com/Darkspace-As/Olog/blob/261a3a4e703f1734eb71b50fb0913dfbd7a7301e/agent/README.md) · [草稿 PR #17](https://github.com/Darkspace-As/Olog/pull/17) · [主线 Agent 手册](../agent/docs/USAGE.md) |

## 从界面找到源码

| 界面或任务 | 代码入口 | 文档与测试 |
| --- | --- | --- |
| 启动、应用切换与管理 | [应用入口](../ios/App/PlayLog.swift) · [模块注册](../ios/AppShell/ModuleRegistry.swift) · [切换与排序](../ios/AppShell/MultiAppShell.swift) | [模块约定](integration/MODULE_CONTRACT.md) · [导航回归](../ios-ui-tests/NavigationUITests.swift) |
| 组合备份与同步 | [备份中心](../ios/AppShell/BackupCenter.swift) · [同步设置](../ios/AppShell/CloudSettings.swift) | [恢复测试](../ios-tests/CandidateRestoreTests.swift) · [整合测试矩阵](integration/TEST_MATRIX.md) |
| PlayLog · 首页、游戏库、足迹 | [首页组件](../ios/Journal/TodayModules.swift) · [游戏库](../ios/Library) · [游玩记录](../ios/Journal) · [外观](../ios/Design) | [界面规范](architecture/UI_SPEC.md) · [看板](development/TASK_BOARD.md) · [回归记录](development/GAMES_TEST_REPORT.md) |
| BookLog · 阅读、书架、档案 | [阅读入口](../ios/Modules/BookLog/Sources/BookLogUI/BookLogRoot.swift) · [书库核心](../ios/Modules/BookLog/Sources/BookLogCore) | [交接](book/HANDOFF.md) · [看板](book/TASK_BOARD.md) · [测试](book/TEST_REPORT.md) |
| FilmLog · 片库、追踪、片单 | [片库入口](../ios/Modules/FilmLog/Sources/FilmLogUI/LibraryRoot.swift) · [影视核心](../ios/Modules/FilmLog/Sources/FilmLogCore) | [界面规范](film/UI_SPEC.md) · [交接](film/HANDOFF.md) · [看板](film/TASK_BOARD.md) · [测试](film/TEST_REPORT.md) |
| Windows 与 iPhone 交换 | [Windows 采集器](../agent) · [手机端导入](../ios/Agent) | [交换协议](../agent/CONTRACT.md) · [独立开发计划](../agent/PLAN.md) |

## 维护与验证

后续主应用调整以实际安装版本和逐项反馈为准。先核对[协作约定](../AGENTS.md)、[文件归属](integration/OWNERSHIP.md)和[分支与目录](development/REPOSITORY_LAYOUT.md)。上面的界面入口均指向本分支。主线的 `agent/` 与独立 Windows 候选有差异。

- **计划与交接**　[总路线图](ROADMAP.md) · [整合交接](integration/HANDOFF.md) · [任务看板](integration/TASK_BOARD.md) · [合并记录](integration/MERGE_LOG.md)
- **工程与测试**　[XcodeGen 工程](../ios/project.yml) · [源码回归](../tests/README.md) · [原生验证脚本](../tests/integration/check_native.sh) · [构建工作流](../.github/workflows)
- **模块设计**　[整合规划](integration/MASTER_PLAN.md) · [组件](development/COMPONENT_PLAN.md) · [阅读](book/PLAN.md) · [影视](film/PLAN.md)

<details>
<summary>历史版本、调研和早期交接</summary>

历史文档中的“当前候选”、开发授权和待办只适用于文档记录的日期。下列旧首页及提示词链接固定在整理前的提交，原配图随原文查看。

- **旧版交付**　[Build 7 构建](builds/3f7898f/README.md) · [预发布说明](../RELEASE_NOTES.md) · [发行清单](../RELEASE_CHECKLIST.md) · [早期设备验收](mobile/IOS_ACCEPTANCE.md) · [M7 验收](acceptance/M7_ACCEPTANCE.md)
- **游戏端规划**　[架构](architecture/ARCHITECTURE.md) · [早期路线](development/ROADMAP.md) · [总计划](development/PLAN.md) · [近期安排](development/NEXT_WORK_PLAN.md) · [长期规划](development/FUTURE_PLAN.md) · [iOS 整改](mobile/IOS_REDESIGN_PLAN.md)
- **交接历史**　[开发日志](development/DEVELOPMENT_LOG.md) · [早期 AI 交接](development/AI_HANDOFF.md) · [阶段交接](development/FINAL_HANDOFF.md) · [12 月 24 日封存](development/FROZEN_STATUS.md) · [协作历史](archive/AGENTS_HISTORY.md)
- **调研**　[开源研究](research/OPEN_SOURCE_RESEARCH.md) · [审阅记录](research/OPEN_SOURCE_REVIEW.md) · [游戏](research/GAMES_RESEARCH.md) · [阅读](book/RESEARCH.md) · [影视](film/RESEARCH.md)
- **历史快照**　[早期首页](https://github.com/Darkspace-As/Olog/blob/297c498bfb3805c7972cbd7b7d1bb1a84b35b82e/docs/archive/README_HISTORY.md) · [封存前首页](https://github.com/Darkspace-As/Olog/blob/297c498bfb3805c7972cbd7b7d1bb1a84b35b82e/docs/archive/README_BEFORE_FREEZE.md) · [首次整合提示词](https://github.com/Darkspace-As/Olog/blob/297c498bfb3805c7972cbd7b7d1bb1a84b35b82e/docs/integration/AI_PROMPTS.md)

</details>
