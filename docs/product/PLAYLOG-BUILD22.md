# OneLog 0.4 Build 22 · 踪迹与个人页

2026-12-29。[Games 修复](https://github.com/Darkspace-As/Olog/commit/a66a39708bc66922dbb2624b782aabbe85114809) · [整合包源码](https://github.com/Darkspace-As/Olog/commit/5e47d9db322c445c72845a1695625062ec9246b6) · [模拟器和真机打包](https://github.com/Darkspace-As/Olog/actions/runs/52513967784)

## 修复范围

[Build 21 验收](PLAYLOG-BUILD21.md)中，从日历直接进入生涯成功。空库经过自选日期再切到生涯时，分段按钮已有按压反馈，内容仍停在时间轴，随后界面查询超时。以同轮的 footprint-date-range、footprint-career 和回归录屏约 05:00 至 06:40 为主参考。账号区域沿用用户此前的回顶截图及 Build 21 的 profile-after-scroll。没有更换主题、导航层级、统计口径或用户数据。

- 日历、时间轴、生涯使用同一个原生列表。只对分段控件应用选择动效和触觉反馈，避免新旧列表和日期控件同时过渡。
- 时间轴保留自选范围，按月查看时不会覆盖自选起止日。单套日期控件采用本地日界，跨月、夏令时和闰日按日历计算。较大字号下上下排列。
- 年度报告在固定的年份行加载。离开时取消当前和上年的后台工作，避免过期结果写回。时间轴只显示与当前请求匹配的活动。
- 综合回归保留原来的个人页后续步骤，另外用有记录的账号单独验证设备统计和降价提醒，不依赖日期切换步骤成功。测试账号和时间记录均为合成样本。
- 预览分支沿用上一版的 OneLog 宿主、BookLog、FilmLog。已逐项比对修改过的应用文件、年度测试及界面回归方法，没有改动 main 或发布 Release。

## 离线验证

- Swift 解析、9 组 iOS 验证计划的完整性检查、142 项 Python 测试、Node 脚本、Swift 契约、性能检查及 Chromium 离线流程通过。网页的多主题回归不能替代原生检查。
- 游戏库专项 24 组通过。额外对 6 个时区的 1,080 组日期核对月末、近 30 天和来回切换。包含闰年与夏令时边界。
- Steam 合成测试覆盖 197 款有时长和 405 款无时长、591 款保存后补 11 款、重复读取、商店账号不匹配、跳过 DLC、心愿单和购物车。没有使用私人登录态，无法确认个人账号会返回哪些条目。
- 游戏账号、日志、恢复、公开更新、报价更新、搜索和徽章的专项测试通过。

## 包与运行证据

[真机任务](https://github.com/Darkspace-As/Olog/actions/runs/52513967784/job/162466390306)通过。已核对 OneLog 0.4 Build 22 的构建提交、压缩包、脚本、内置资源及 arm64 可执行文件。使用 Xcode 26.3，最低 iOS 26.0，支持 iPhone 和 iPad。未签名，15,217,044 字节，SHA-256 为 `3747c5b6ec4d076218e9a36cdca9c7dbb930d2ac1814588c9ae49fd1d39cdc36`。

[首次模拟器运行](https://github.com/Darkspace-As/Olog/actions/runs/52513967784/job/162466390719)在 iPhone 17 Pro、iOS 26.1、默认字号、浅色外观进行。[运行截图及结果](https://github.com/Darkspace-As/Olog/actions/runs/52513967784/artifacts/18146040961)与[连续录屏](https://github.com/Darkspace-As/Olog/actions/runs/52513967784/artifacts/18146040973)在 Actions 保留 7 天。回归组 49 项全部通过，包含 48 个单元用例和上轮失败的整条界面路径。有数据组 4 项中 1 项通过。从 Epic 列表滚动后切到踪迹，底栏选中态改变但界面查询超时。其后的测试分别在结束进程和启动应用时失败。

| 操作路径 | 实测结果 | 对应运行证据 |
| --- | --- | --- |
| 踪迹 → 日历 | 上月、下月、选日期后取消、点当天活动后返回，底栏和原选项恢复。 | regression.mp4、footprint-calendar-day |
| 时间轴 → 自选日期 → 生涯 | 逐项点一次，无额外确认，显示年度组件和全年热力图。 | regression.mp4 约 02:35 至 03:01 |
| 上一年 → 下一年 → 时间轴 | 2026 切到 2025，再回 2026，未来年份禁用。切回时间轴后仍为 11 月 30 日至 12 月 29 日。 | footprint-previous-year、footprint-annual-heatmap、footprint-restored-range |
| 我的 → 统计 → 返回 → 提醒 → 返回 | 有数据与空数据均可打开统计和提醒，地区筛选存在，二级页隐藏底栏，各返回一次即可回到我的。 | profile-device-statistics、profile-wishlist-region、profile-seeded-devices、profile-seeded-wishes |

## 复测结论

[同一 Build 22 的独立复测](https://github.com/Darkspace-As/Olog/actions/runs/52524037682/job/162500437468)在 iPhone 17 Pro 模拟器上单独启动各条路径，每项均通过。操作断言、应用提交和测试数据保持一致。三个用例各导出 2、5、8 张截图，详见[复测截图和结果](https://github.com/Darkspace-As/Olog/actions/runs/52524037682/artifacts/18147974186)及[三段录屏](https://github.com/Darkspace-As/Olog/actions/runs/52524037682/artifacts/18147967521)。首次运行中 50 项通过，3 项分别复测通过，共有 53 个不同用例。单独复测没有重现首次的连跑异常，原因尚未确定。复测结果依据任务日志，工作区断线后没有逐帧核对第二批录屏。

- testPopulatedTimelineToCareer 在有记录的库中，从时间轴打开自选日期，再进入生涯，年份出现且原日期控件消失。
- testV47VisualRootEvidence 遍历四个根页，打开导入来源并返回，检查原生底栏层级。
- testLinkedHomeAndProfile 选择当天再取消，进入我的全部，上下滚动回顶，依次切换 Steam 与 Epic，滚动后进入踪迹和生涯。

| 核查项 | 结果 | 范围与限制 |
| --- | --- | --- |
| 参考图一致性 | 未验证 | 首次截图中日期、年份和热力图结构可对照。不同设备、字号及账号未逐一比对。 |
| 无额外元素 | 通过 | 首次时间轴与生涯保持原分段、图表和入口，没有新增操作按钮。 |
| 无多余说明 | 通过 | 时间轴和年度组件未增加教学或调试信息。 |
| 无多余步骤 | 通过 | 切换一次，返回自选日期无须重选。 |
| 原生玻璃 | 通过 | 首次浅色外观录屏中保留系统工具栏及悬浮底栏，二级页隐藏。 |
| 系统动态交互 | 未验证 | 原失败路径已恢复，首次有数据连跑出现跨栏超时，独立复测通过。未验证所有组合连续操作的稳定性。 |
| 相邻页面 | 通过 | 设备统计、降价提醒及返回实测通过，四个根页独立复测通过。 |
| 已有功能 | 未验证 | 离线与指定用例通过，未使用真实 Steam 账号，无法证明个人库、成就及商店数据完整度。 |
| 真实运行 | 未验证 | 已在模拟器运行并核对真机包。未在 iPhone 或 iPad 真机安装，未覆盖原生全部主题、辅助功能和弱网。 |
