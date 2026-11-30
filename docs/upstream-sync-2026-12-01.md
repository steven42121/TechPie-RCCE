# RCCE 上游同步记录（2026-12-01）

## 来源与边界

- RCCE 起点：`50cd2b4482b7d24259650b6d924821e4ef66a925`（此前版本 `26h2-112704`）。
- 已重新 fetch 的上游：`origin/master = b0121711317048b1802cde376b6b648bec6a52bf`，上次完整上游基点 `2f40fea4` 之后共 52 个 first-parent 节点。全部通过三方合并纳入，保留源提交祖先关系。
- 上游 #298 已合入 `10abe921`；整合其后续通知权限/退出清理与重建行为，同时保留 RCCE KeepAlive 和周期后台刷新。
- 上游待合入 #195：`680cfdc2`（包含 `30338943` 的按需穿戴连接及原生测试夹具修正）；#196：`43f33ce1`（包含 `ee6c4696` 的最新冲突修复与外屏用户体验计划门禁）。这两个分支已提交/推送，RCCE 记录它们的实际合并来源；上游 PR 仍由上游维护者决定是否合并。
- RCCE 发行身份保持独立：`pubspec.yaml = 26.2.120107+26120107`，Auto CI 对应标签 `26h2-120107`；Android 仍使用原固定测试密钥，更新继续读取 RCCE Release。上游 App Store 应用身份及 semver 版本不覆盖 RCCE 的发行身份。

## 功能与兼容

- 接入上游端侧教务、成绩/GPA、课程目录、培养计划、证明/P/NP/辅修、Blackboard/录播 DDL、校园活动/请假/离返校/岗位、图书馆/心理咨询预约与首页组件。
- 接入账单统计、筛选、CSV 导出、充值指引、作业成绩与截止时间编辑、课前/考前本地提醒、脱敏诊断、可选用户体验计划、移动/桌面首页编辑、原生桌面导航/Spotlight、Android/Apple 小组件及同步/退出/启动性能修复。
- 继续保留四种玻璃效果、RCCE 标记、个人信息遮蔽、外屏/背屏付款和预览、MIUI 能力识别、保活/后台刷新、小爱课表分享、统一穿戴入口、Vela 源码及离线凭证接口。小米通信仍按设备页生命周期按需启停；现存 Vela 工程不宣称为已交付的完整腕端付款应用。
- 保留旧 `band_reminder_enabled` / `band_reminder_lead_minutes` 到独立手机提醒的迁移，普通手机提醒不依赖小米设备连接。
- 外屏隐藏完整导航树时保留各标签页状态；付款入口仅交给可见界面；先完成隐私与体验计划选择再展示校园信息，选择不参与可正常进入。
- 研究生课表继续在窄屏联动滚动表头与网格，保留最小列宽和期末节次裁剪；新增连续日程视图、直接 EAMS 接口和设计系统控件。
- 本地开发继续使用 RCCE 主目录与纯上游开发目录；详见 `development-worktrees.md`。既有 `docs/qoder-conversations/` 原始记录独立保留，不纳入代码提交。

## 本轮上游来源索引

| Commit | PR | 标题 |
| --- | --- | --- |
| `eba1595a` | #248 | Merge pull request #248 from reisa531/campus-request-clients |
| `82fe16a9` | #215 | Merge pull request #215 from lonelyapple233/codex/binding-setup-wizards |
| `f1f18143` | #247 | Merge pull request #247 from jdz-green/codex/alice-0x1 |
| `6ffe4ada` | #276 | fix(campus): harden campus clients and add shared file/cache/visit helpers (#276) |
| `d0da5f7e` | #275 | feat(schedule): continuous cross-week agenda view (#275) |
| `82ea464e` | #266 | feat(telemetry): add opt-in usage and lecture-recording reliability reports (#266) |
| `b7599048` | #261 | feat(schedule): load undergraduate timetables and exams directly from EAMS (#261) |
| `6b281a6c` | #265 | feat(blackboard): browse courses and sync deadlines on device (#265) |
| `3beec623` | #267 | feat(leave): implement native student leave application and management (#234) (#267) |
| `eeeacb1f` | #268 | feat(holiday): add native holiday travel registration and destination reuse (#239) (#268) |
| `c320c49b` | #269 | feat(jobs): add campus work-study and TA job center with native applications (#242) (#269) |
| `b02c65cf` | #258 | feat(academics): add EAMS grades and local GPA simulation (#258) |
| `ceb4abd9` | #259 | feat(academics): add searchable undergraduate course catalog (#259) |
| `959980a1` | #260 | feat(academics): add P/NP and minor application history (#260) |
| `12a20b18` | #263 | feat(academics): add academic certificate applications and PDF sharing (#263) |
| `a508c11b` | #264 | feat(academics): add EAMS study plan progress and PDF export (#264) |
| `d965183f` | #277 | fix(auth): prefer authoritative real display name across platforms (#277) |
| `897f4ea9` | #278 | fix(exams): remove overdue state and hide ended exams (#278) |
| `3b8a6b67` | #279 | feat(ui): add density tokens, skeletons, state cards, native mobile polish, and ratcheted guards (#279) |
| `5834cc79` | #280 | feat(desktop): integrated macOS chrome, >=600dp rail, PlatformMenuBar, shortcuts & Cmd/Ctrl+K palette (PR 2) (#280) |
| `851672ee` | #281 | feat(home): customizable desktop Bento & mobile dashboard widgets (#281) |
| `12ad7bc3` | #228 | Restore OHOS pub cache before Flutter bootstrap (#228) |
| `121457b9` | 直接提交 | chore(release): bump version to 1.1.1+33 |
| `2319485c` | #282 | feat(widgets): redesign Apple widgets and add unified Flutter snapshot layer (#282) |
| `352b034e` | #284 | feat(widgets): add Android RemoteViews 4-widget suite and Kotlin tests (#284) |
| `bf43a593` | #285 | feat(campus): polish Campus Services UI/UX, migrate to Tp* design system, and fix functional bugs (#285) |
| `6cf27bd0` | #286 | feat(apple,home): native Apple controls, campus service Home widgets, Blackboard sorting, and doc cleanup (#286) |
| `8d9f58d4` | #289 | feat(ui): unify segmented controls across platforms (#289) |
| `8086550b` | #290 | feat(brand): polish TechPie identity and add Apple icon design tokens (#290) |
| `9fffc662` | #295 | feat(home): show course and deadline previews at adjustable sizes (#295) |
| `d0c931bc` | #296 | feat(elrc): enable desktop lecture recordings (#296) |
| `89e31f24` | #297 | feat(brand): ship the optically aligned faceted P launcher icon (#297) |
| `0456c4c3` | #299 | 改进首页小组件预览与刷新 (#299) |
| `c0ab884c` | #283 | ddl接入E云课堂 (#283) |
| `8c88476f` | #292 | fix(blackboard): sync assignment submission status in Deadline (#292) |
| `a9c53d6f` | #291 | feat(deadlines): 支持手动修改自动导入的作业截止时间 (#291) |
| `ca31a4c5` | #288 | perf(boot): cut pre-frame secure storage reads to four (#288) |
| `10abe921` | #298 | fix(android): harden island timeline and backend selection (#298) |
| `9bf819ff` | #293 | feat(macos): mirror desktop command palette to Spotlight with ranking & Chinese IME support (#293) |
| `afab15a1` | #270 | feat(counseling): add memory-only counseling schedule and native booking (#243) (#270) |
| `5c01794d` | #262 | feat(campus): browse campus activities and submit attendance directly via EGATE (#241) (#262) |
| `db9a0e2c` | #300 | fix(home): add counseling Home widget and keep deadline sheet actions visible (#300) |
| `2d0a076f` | #301 | fix(platform,sync,auth): fix widget init, multi-device sync, logout cleanup & platform packaging (#301) |
| `0b070644` | #303 | fix(ecard): optimize payment code latency, fix scanner/VPN/navigation bugs, and add verified merchant aliases & local notes (#303) |
| `ef55f9a6` | #304 | fix(academics,deadlines,ui): fix narrow overflows, TpIcons migration, deadlines lateDue & schedule/campus edge cases (#304) |
| `1ce639aa` | #305 | feat(campus): add native library space reservation page, timeline & Home widget (#305) |
| `3f1b4526` | #306 | feat(diagnostics,reminders): add sanitized release diagnostics export & pre-class/exam local notifications (#306) |
| `cd61dd53` | #307 | feat(ecard): add transaction summary, keyword search/filter, CSV export, recharge guide & update changelog (#307) |
| `ed069342` | #310 | Ask users to choose whether to join the User Experience Program (#310) |
| `c06f3810` | #313 | Merge pull request #313 from Maotechh/codex/techpie-independent-fixes |
| `a46f8c56` | #315 | fix(telemetry): soften Experience Program copy and refine open-source disclaimer (#315) |
| `b0121711` | #314 | feat(deadline): 显示 Blackboard 和 Gradescope 的作业成绩 (#314) |

## 验证

- RCCE Flutter analyze：无问题。
- RCCE Flutter 全量回归：1,577 项通过（新增外屏隐私/用户体验计划回归）。
- 发布/穿戴/反馈 Node：70 项通过；GNOME：5 项通过；遥测 Python：8 项通过。
- 上游 #196 follow-up：静态分析及 45 项外屏/导航/隐私测试通过。
- 上游 #195 follow-up：WidgetSnapshotStoreTest 的 3 项原生测试通过；验证器匹配完整 JSON 键，避免 broken 中的 ok 子串使无效写入误通过。
- Android Release/R8：构建通过；APK v2/v3 签名校验通过，包名 `club.geekpie.techpie`、versionName `26h2-120107`、versionCode `26120107`、minSdk `24`，沿用 RCCE 固定测试签名。
- Android Debug APK 与全量原生单元测试：构建通过，32 项通过、0 失败。此前 `mobile_scanner_ohos` Debug 编译错误本轮未复现；主目录与集成目录均解析到同一固定提交 `76f6f441`，Flutter 3.41.9、Android SDK 目录也一致，不据此断言历史错误原因。
- Linux x86-64 Release：主程序与 bundle 构建通过。
- Release workflow YAML 解析与 `git diff --check` 通过，`release-plan.mjs --rcce-auto` 接受新版本。Auto CI 增加遥测 Python 测试门禁；远端资产状态以本次发布流水线结果为准。
- 本机未运行 Apple/Windows/OHOS 工具链构建或真实穿戴设备验收；保留并整合上游对应实现，不把源码同步等同于硬件验收。
