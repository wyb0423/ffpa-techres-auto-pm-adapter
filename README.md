# FFPA — Tech & Res Auto PM Adapter

为 Tech & Res 与两个通用 Auto-Apply Mod 适配普通生产方式的双向切换，以及自动化和运输的升级。该 Mod 已从旧版 `2050 Firefall — Personal Preferences Adapter`（现 `FFPA — Firefall Flavor Pack`）独立迁出，不依赖风味合集、Firefall、Core Balance 或 Building Pruning。

## 必要前置与加载顺序

- `[1.15] Tech & Res`，Workshop ID `3472248460`；
- `Auto-Apply PMs`，Workshop ID `3353797125`；
- `Auto-Apply Automation PMs`，Workshop ID `3344726320`。

两个 Auto-Apply Mod 是彼此及 Tech & Res 均独立的通用 Mod；只有本适配器同时消费三者。由于它们当前的 metadata ID 为空，Launcher 无法建立可靠的硬依赖，因此必须由玩家手动启用。

推荐加载顺序：

```text
Tech & Res
→ Auto-Apply PMs
→ Auto-Apply Automation PMs
→ FFPA Tech & Res Auto PM Adapter
```

使用 Firefall 组合时，将 `2050: The Fire Falls` 及其 1.15 兼容包放在两个 Auto-Apply Mod 之后、本适配器之前。

1.15 的完整生产方式覆盖依赖上述 Firefall 加载顺序。仅使用 Tech & Res 时，矿业数据优化、部分工业建筑及民航航天等生产方式的挂载已调整，相关自动切换覆盖会不同。

## 功能

- 补齐 Tech & Res 新建筑、普通生产方式、自动化、运输和数据优化。
- 普通生产可以在相邻生产方式之间双向试用；自动化、运输和数据优化只会向上升级，绝不主动降低现有方式。
- 完整管理炸药厂“勒布朗法 → 氨碱法 → 真空蒸发 → 盐水电解”生产链。
- 候选条件连续满足 2 个月后才试切换；普通生产观察 3 个月，自动化观察 6 个月。
- 普通生产切换前记录约 2% 粒度的收益档位，并在试运行后检查收益、周利润和补贴状态。
- 普通生产连续两次验收通过后保留；连续两次失败后回滚并冷却 9 个月；成功冷却 6 个月。
- 普通生产的新投入品价格达到 +60% 时紧急回滚；自动化和运输的向上候选在观察结束后无条件保留并进入成功冷却。
- 普通生产在 24 个月内第二次方向反转会触发 18 个月震荡锁；外部或玩家手动切换提供 12 个月保护。
- 状态保存在州作用域，按建筑与 PMG 隔离；同一建筑的普通生产与自动化共享互斥锁。

## 玩家控制

玩家会自动获得“Tech & Res 自动生产适配”日志。原有 11 个类别按钮继续作为矿产、农业与水资源、化工、新机械、电子、数字产业、物流、能源、交通、文化和研究设施的普通生产管理主开关；每个主开关下另有对应的逐建筑按钮，共精确控制 34 种存在普通生产升级链的 Tech & Res 新建筑。逐建筑选择默认全部开启，因此旧存档不需要迁移；关闭某个建筑按钮只排除该建筑，不影响同类其他建筑。聚变电厂当前没有受管的普通生产升级链，仍只受上游自动化设置控制，因而不会显示一个无效的逐建筑按钮。

逐建筑按钮只控制普通生产方式。两个上游 Auto-Apply 日志仍需启用；它们继续拥有通用建筑开关、自动化与运输开关、频率、单次调整数量和未覆盖建筑。本适配器只接管已经完整覆盖的实例，并读取上游 `zw_var_auto_pm_*` 设置。

低频普通生产继续使用上游的半年频率和错开月份；自动化、运输可按上游设置每月或每年两次扫描，但扫描只会寻找向上候选。候选与试运行始终每月推进；收益验收、紧急回滚、失败回滚和主动降级仅适用于普通生产。旧存档中尚未结束的自动化/运输降级候选会被清理，已切换的当前方式保持不变。

## 升级与存档兼容

从 1.3.0 已发布的脚本升级时，完整退出并重启游戏即可。用原档副本继续观察，不需要重置开关、清空变量或等待所有试用结束。

- 建筑、生产方式组和转换使用固定编号。同一州内的铁路、工厂和其他建筑各自保留月份、收益档位及保护期限。两个生成组合共用同一份编号表。
- 切换后仍存在的任务继续执行。价格条件变化的旧任务按接单时的条件完成，修复后新建的候选使用当前组合的条件。当前播放集有 22 条转换需要这项处理，独立 Tech & Res 有 107 条。
- 已退出当前组合的转换只清理旧标记。原来的 `t1079` 至 `t1082` 不再产生新候选，未完结时保留实际生产方式。当前组合新增的 11 条使用 `t2007` 至 `t2017`。
- 建筑消失、多个转换争用同一任务、总标记失去对应转换或经济试用缺少收益基线时，放弃异常任务并保留实际方式。缺少月份时从零恢复。正常调度仍可选择下一项合格任务。
- 这套映射以已发布的原始编号为准。若存档曾由自行重排过编号的实验脚本写入，应先核对当时的脚本或恢复重排前副本。

## 诊断

在 Victoria 3 用户日志目录中搜索 `FFPA_PM|`。主要阶段包括：

- `ADAPTER_MONTHLY`：适配 JE 月度脉冲；
- `UPSTREAM_*_SCAN`：上游管理器进入适配层；
- `PRODUCTION_GUARD`、`AUTOMATION_GUARD`、`TRANSPORT_GUARD`：旧管理器委托实例；
- `UP_CANDIDATE`、`TRIAL_START`：自动化/运输向上候选，以及普通生产候选和试运行；`DOWN_CANDIDATE` 只可能来自普通生产；
- `EVAL_PASS`、`EVAL_FAIL`、`KEEP`、`ROLLBACK`：普通生产的验收与结果；
- `KEEP_NO_ROLLBACK`：自动化或运输观察结束后无条件保留；
- `RETIRED_AUTOMATION_DOWN_CANCEL`：旧存档中的自动化/运输降级工作流已清理，当前方式不变；
- `EXTERNAL_CANCEL`、`COUNTER_REPAIR`、`OSCILLATION_LOCK`：异常修复和保护。

`RETIRED_SLOT_CANCEL` 记录当前组合不再提供的转换。`INVALID_WORKFLOW_CANCEL` 记录无法安全继续的任务。两类记录包含建筑编号和建筑类型。检查时请同时记录州和当月实际方式。

在 1.15.3 中，铁路 `t0388` 的升级候选和水电站 `t0456` 的收益验收失败曾显示无关的本地化文本。生成器只给这两条消息加上 `trace ` 前缀。解析日志时从 `FFPA_PM|` 开始读取。遇到缺项，先核对本次启动实际载入的脚本版本、日志路径与对应行，再与存档中正在执行的生产方式核对。

启动检查可能把只用于旧档清理的 `ffpa_pending_t*` 和 `ffpa_trial_t*` 标为从未写入。按组合核对编号表、现役候选和退役清理分支。只有退役编号且清理分支完备时才可归为预期提示。保留清理逻辑，避免为消除提示在新游戏创建旧标记。

完整覆盖结果见 [生成报告](TECHRES_AUTO_PM_COVERAGE.md)。报告中的两个孤立自动化组是有意排除项。

### 如何追踪一次生产方式切换

选定一个国家、州、建筑、生产方式组和转换 ID，在同一战局的轮转日志中按顺序核对。保留切换前的实际生产方式和玩家设置。

| 看到的阶段 | 接着检查 |
|---|---|
| 只有月度调度或上游扫描 | 查看分类开关、该建筑实际挂载的生产方式组、输入品和锁定期。扫描记录不能证明已切换。 |
| 已有候选，但没有试运行 | 对照连续两个月的资格和同一转换 ID。条件中断应重新累计。 |
| 进入试运行后玩家手动切换 | 核实实际方式、`EXTERNAL_CANCEL` 和手动保护，后续月份不能把旧试运行结果覆盖到新方式。 |
| 自动化或运输观察结束 | 查找 `KEEP_NO_ROLLBACK`。普通生产的回滚规则不能套用到这两类升级。 |

若升级后只有部分建筑停更，先对照[生成覆盖报告](TECHRES_AUTO_PM_COVERAGE.md)核实该实例应由谁管理。用旧档复核一次正在试运行的项目，再查新局的首次初始化。

## 生成器

运行入口在仓库根目录。请显式指定临时输出目录，生成器会创建所需子目录。当前仓库产物对应 Firefall 播放集。若只安装 Tech & Res 和两个 Auto-Apply，使用下面的独立组合命令。

```powershell
$GameRoot = '<Victoria 3>/game'
$WorkshopRoot = '<Steam>/steamapps/workshop/content/529340'
$LoadOrder = '<Victoria 3 用户目录>/content_load.json'
$Preview = Join-Path ([IO.Path]::GetTempPath()) ('ffpa-auto-pm-' + [guid]::NewGuid().ToString('N'))
$Params = @{ GameRoot = $GameRoot; WorkshopRoot = $WorkshopRoot }
$Playset = Join-Path $Preview 'playset'
$Standalone = Join-Path $Preview 'standalone'

# 当前播放集
./tools/generate_ffpa_auto_pm_compat.ps1 @Params -LoadOrderFile $LoadOrder -OutputRoot $Playset
py -3.11 tests/check_auto_pm.py --root $Playset
py -3.11 tests/check_auto_pm_stack.py --root $Playset --game-root $GameRoot --load-order $LoadOrder

# 独立组合
./tools/generate_ffpa_auto_pm_compat.ps1 @Params -Standalone -OutputRoot $Standalone
py -3.11 tests/check_auto_pm.py --root $Standalone
py -3.11 tests/check_auto_pm_stack.py --root $Standalone --game-root $GameRoot --standalone-workshop $WorkshopRoot
```

发布前，以相同输入在两个独立目录生成，按相对路径比较三个脚本和覆盖报告的 SHA-256。运行对应的两项检查，核对报告列出的实际文件来源和挂载关系。只同步选中组合通过验证的四份文件。禁止直接编辑生成物。

### 回归与实机验收

`tests/auto_pm_cases.jsonl` 由 11 份旧档提取，保留同州并行关系、任务编号、计数、建筑是否存在、实际方式是否匹配及组标记，省去国家、州名、存档路径和个人信息。`check_auto_pm.py` 解释执行生成脚本中负责恢复的条件与效果，覆盖 397 条任务、3,269 条组标志以及人工构造的异常分支。价格、收益和游戏引擎的进度结算需要实机复核。

用副本完整重启后，至少观察六次月度结算并另存重读。重点检查以下场景。

| 场景 | 预期 |
|---|---|
| 安卡拉铁路 `t1571` | 原试用继续计月，沿用 `b059_g0208`。收益与利润连续达标后保留，连续不达标时只回滚该州的铁路方式。 |
| 同州食品厂 `t0802` 与家具厂 `t0852` | 各自复查候选条件，不能互相推进或取消。 |
| 玩家在试用中手动切换 | 记录 `EXTERNAL_CANCEL`，当前方式保留并进入手动保护。 |
| 旧退役标记与正常任务并存 | 只清理退役标记，保留有效任务以及已有冷却、反转和震荡锁。 |
| 先后两次读档或连续月度刷新 | 已恢复的有效任务保持进度。异常任务清理后没有重复日志。 |
