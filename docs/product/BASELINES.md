# 固定运行截图与操作次数基准

[根规范](../../AGENTS.md) · [设计规范](DESIGN.md) · [回归验收](REGRESSION.md)

**先区分三种依据。** 用户原图和明确修正决定目标。用户已确认的界面决定必须保留的部分。下列运行截图记录历史实现，用于发现版本变化。收录截图不等于用户确认其中所有元素，也不能覆盖用户后续的明确修正。

## 固定样本 · PlayLog 四栏导航

[四栏实测后的修改](PLAYLOG-PROFILE-REFINEMENT.md)已覆盖下方旧图中的日历分组、个人页卡片尺寸和主题展开方式。下列样本用于比较改动前状态，本轮没有新运行图。

[2026-12-28 实测与录屏索引](PLAYLOG-FOUR-TABS.md) · 整合源码 56602942 · iPhone 17 Pro 模拟器 · iOS 26.4.1 · 1206 × 2622 · 浅色。本组均为测试附件原图。空档案、测试榜单、本机 Switch 样本分别比较。

| 游戏库数据 | 踪迹 | 账号直接返回 | 我的成就 |
| --- | --- | --- | --- |
| [![游戏库](baselines/four-tabs/library-data.png)](baselines/four-tabs/library-data.png) | [![踪迹](baselines/four-tabs/library-history.png)](baselines/four-tabs/library-history.png) | [![我的](baselines/four-tabs/direct-return.png)](baselines/four-tabs/direct-return.png) | [![游戏成就进度](baselines/four-tabs/achievement-title.png)](baselines/four-tabs/achievement-title.png) |

榜单对照 [上滑前](baselines/four-tabs/board-before.png) · [收起平台行](baselines/four-tabs/board-collapsed.png) · [恢复平台行](baselines/four-tabs/board-restored.png)

个人页对照 [右滑移除](baselines/four-tabs/swipe-remove.png) · [里程碑顺序](baselines/four-tabs/milestones.png) · [旧版展开外观](baselines/four-tabs/settings-expanded.png)

## 历史样本 · OneLog 0.4 Build 11

[源码 6b8cc01](https://github.com/Darkspace-As/Olog/commit/6b8cc018488e1312b6b018c7ae77f7705c147fc9) · [模拟器任务](https://github.com/Darkspace-As/Olog/actions/runs/52237759168/job/161546526805) · [原始测试附件](https://github.com/Darkspace-As/Olog/actions/runs/52237759168/artifacts/18030082942)

iPhone 17 Pro 模拟器，iOS 26.4，竖屏，1206 × 2622 像素，浅色，空档案。首页保留了测试录屏第 8 秒的完整画面，另外三张是原始 PNG 附件。未补绘、未裁切。未记录的字号和辅助功能状态列为未知。下方文件随仓库存档，原始 Actions 附件有保留期限。

| PlayLog · 首页 | PlayLog · 我的 | BookLog · 阅读 | FilmLog · 片库 |
| --- | --- | --- | --- |
| [![游戏首页](baselines/build-11/playlog-home.png)](baselines/build-11/playlog-home.png) | [![个人页](baselines/build-11/playlog-profile.png)](baselines/build-11/playlog-profile.png) | [![阅读首页](baselines/build-11/booklog-reading.png)](baselines/build-11/booklog-reading.png) | [![影视片库](baselines/build-11/filmlog-library.png)](baselines/build-11/filmlog-library.png) |
| 左上切换和组件、右上添加、首页首屏与底栏 | 右上设置、档案卡及下方分组 | 左上切换、右上导入、阅读底栏 | 两侧工具分组、居中标题、搜索与片库底栏 |

**适用范围。** 上述 Build 11 样本记录上述状态的排布，不能证明有数据时的效果、连续动效或真机行为。发现、游戏详情、足迹、游戏库、有数据的竖版封面、统一管理页、深色及其他主题、iPad 和辅助功能场景在 Build 11 缺少固定样本。后续涉及这些场景时先采集改动前的真实画面，按[验收清单](REGRESSION.md)补齐。禁止以示意图或其他版本截图填空。

## 核心操作基准

本轮四栏导航、榜单、账号与设置的结果单独收录在[四栏验收记录](PLAYLOG-FOUR-TABS.md)。

从指定起点、目标已可见时计数。一次点按记 1，返回单独计。滚动、滑动返回、文本输入、系统首次授权单列，不可藏在计数之外。切换选项、额外确认、预览和二次提交都算操作。下表中的目标值来自用户要求或既有操作路径，不能直接填入本轮实测列。

| 起点与动作 | 目标点击次数 | 必须满足的结果 | 现有证据范围 |
| --- | --- | --- | --- |
| 旧五栏偏好 → 启动 | 额外 0 | 仅移除足迹，保留其他四项的相对顺序 | 见本轮记录 |
| 游戏库 → 踪迹 → 当天活动 | 切换 1，进入 1，返回 1 | 日历与摘要分组，返回同一日期的踪迹，切回数据保留筛选 | 分组待运行验证 |
| 发现 → 榜单 → 上滑、下滑 | 切换 1，滑动各 1 | 只收起并恢复平台行，分类和筛选保留，列表不跳顶 | 见本轮记录 |
| 我的 → 当前账号卡 | 进入 1，返回 1 | 无图片维护区，返回我的，四个放大的入口可点 | 新布局待运行验证 |
| 我的 → 更多 → 添加平台 | 进入 1，选择 1 | 本机六个独立按钮，无外围大卡或添加账号中间页 | 新布局待运行验证 |
| 导入来源 → 切换布局 | 1 | 每行一账号与单行横排切换，不重复展示同一账号 | 见本轮记录 |
| 导入来源 → 移除登录 | 右滑 1，移除 1，确认或取消 1 | 取消不变，确认后保留已入库游戏和历史记录 | 见本轮记录 |
| 我的 → 设置 → 外观与主题或同步与备份 | 进入 1，选择 1 | 各自进入独立页面，返回一次回到设置 | 新路径待运行验证 |
| 我的 → 成就与里程碑 → 账号 | 各进入 1 | 我的成就完整显示，进度筛选独立，里程碑在账号进度之后 | 见本轮记录 |
| 首页 → 年度游戏报告 | 进入 1，返回 1 | 一次回首页，不能多次入栈 | Build 11 专项通过 |
| 首页 → 今天玩什么 | 进入 1，返回 1 | 独立入口，只打开该页面 | Build 11 专项通过 |
| 首页 → 那年今日 | 进入 1，返回 1 | 显示对应往年记录，返回首页 | 进退专项通过，真实记录未验证 |
| 首页 → 月度回顾 | 进入 1，返回 1 | 进入月度页面，无中间列表 | Build 11 专项通过 |
| 游戏库 → 收藏夹或版本管理 | 各进入 1，返回 1 | 一次返回游戏库，恢复底栏 | Build 11 专项通过 |
| 游戏库 → 筛选 | 打开 1 | 右上角直接打开筛选 | 模拟器专项通过 |
| 首页左上切换器 → 另一应用 | 打开 1，选择 1 | 从按钮处展开，换整套导航，切回保留原页面 | 需逐模块复测 |
| 发现 → 特惠、新品等分区的更多 | 各进入 1，返回 1 | 直达对应下级页，保留推荐页位置 | 未验证 |
| 主机榜单 → 游戏 | 进入 1，返回 1 | 应用内查看，不能自动跳出 | 未验证 |
| 输入明确且常规后续可自动执行 | 提交后额外点击 0 | 后台完成或排队重试，不要求重复提交 | 每条业务流程单独验证 |
| 普通可撤销操作 | 执行 1，无额外确认 | 直接生效，撤销后恢复原状态 | 每条业务流程单独验证 |

**证据边界。** [专项测试](https://github.com/Darkspace-As/Olog/actions/runs/52237759168/artifacts/18028976062)覆盖首页四个入口的单次返回和游戏库工具栏，另有紧凑屏详情布局、主机缓存和旧布局迁移检查。后续完整模拟器任务未全量通过。Build 11 的 `testAppearanceThirdLevelAndLibraryFilters` 还在断言旧标题“液态模糊”，实际为“液态玻璃”。本轮已更新断言，后续筛选行为依真实运行记录判定。历史图片不作为四栏导航的验收证据。

## 保存与更新

- 任何后续版本都要保留旧文件。用独立版本目录存放原始截图、必要的连续录屏或稳定的受控链接，记录提交、设备、系统、主题、字号、辅助设置、数据状态和对应路径。
- 只用合成档案或符合隐私要求的测试环境。不要上传私人参考图、真实账号、凭据、存档或含个人信息的截图。
- 变更已确认设计前记录用户明确要求和影响范围。新增候选对照图和操作实测，逐项说明差异。未经确认不得用新截图覆盖旧标准，不得把增加的点击次数自动写成新目标。
