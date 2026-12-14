# FFPA Tech & Res Auto PM Adapter — Agent 开发指南

## 1. 范围与身份

本文件适用于本 Mod 根目录及全部子目录。

- Mod ID：`com.wyb.ffpa-techres-auto-pm-adapter`
- Victoria 3：`1.15.*`
- metadata 硬依赖：`tech.res`
- 必要运行前置：Auto-Apply PMs `3353797125`、Auto-Apply Automation PMs `3344726320`
- 生成器输入：原版、Tech & Res `3472248460` 和上述两个 Workshop Mod

两个 Auto-Apply Mod 的当前 metadata ID 为空，因此不能写入可靠的 Launcher dependency。README 和交付说明必须明确它们仍是必要前置。

本 Mod 不依赖 Personal Adapter、Firefall、Core Balance 或 Building Pruning，也不得调用这些 Mod 的私有接口。

## 2. 开工前检查

1. 运行 `git status --short --branch`，保留用户已有修改。
2. 用 `rg --files -uu -g '!/.git/**'` 盘点运行时、生成器、报告和本地化。
3. 确认游戏根目录、Workshop 根目录、三个上游 Mod 的安装版本和真实加载顺序。
4. 对要改的 building、PMG、PM、goods、effect 和 trigger，检查原版、Tech & Res 与两个 Auto-Apply Mod 的最终定义。
5. 路径是环境输入，不得把机器绝对路径写入生成器或报告。

## 3. 文件所有权

手写控制面：

- `common/decisions/ffpa_auto_pm_decisions.txt`
- `common/journal_entries/ffpa_auto_pm_compat_je.txt`
- `common/scripted_buttons/ffpa_auto_pm_buttons.txt`
- `common/script_values/ffpa_auto_pm_values.txt`
- `common/scripted_effects/ffpa_auto_pm_settings_effects.txt`
- `common/scripted_effects/ffpa_auto_pm_journal_effects.txt`
- `common/on_actions/ffpa_on_actions.txt`
- 两份本地化文件

生成接口：

- 入口为 `tools/generate_ffpa_auto_pm_compat.ps1`。`auto_pm_sources.ps1` 合并数据库，`auto_pm_ids.ps1` 管理编号。`auto_pm_selectors.ps1` 让候选和资格触发器共用条件，`auto_pm_prices.ps1` 处理商品和门槛，`auto_pm_trials.ps1` 处理月度试用，`auto_pm_recovery.ps1` 负责州内恢复。
- 生成：`common/scripted_effects/ffpa_generated_auto_pm_effects.txt`
- 生成：`common/scripted_effects/ffpa_generated_auto_pm_trials.txt`
- 生成：`common/scripted_triggers/ffpa_generated_auto_pm_triggers.txt`
- 报告：`TECHRES_AUTO_PM_COVERAGE.md`

禁止直接编辑三个生成脚本和覆盖报告。分类、阈值模板、guard 或状态机发生变化时必须运行生成器。

## 4. 上游接口与管理权

- 读取 `zw_var_auto_pm_*` 类别、频率和数量变量；这些键属于上游，不得改名或写入不同含义。
- 生成文件当前替换 38 个 Auto-Apply PMs 建筑管理器，以及自动化和运输两个州级管理器。
- 已完整覆盖的实例委托给本适配器；未覆盖实例必须继续由上游管理。
- 普通生产、自动化和运输分类以“上游实际引用 + 最终建筑挂载”为准，不能按名称猜测。
- Tech & Res 与上游版本更新后，逐一核对 40 个 `REPLACE:` 目标及其原始逻辑。
- 1.15 的完整覆盖以 Firefall 后加载的生产方式数据库为准。单独启用新版 Tech & Res 时，部分建筑的 PMG 挂载和 PM 成员已有变化。

## 5. 存档接口

以下均为持久或跨包 API，不得因重构重新编号或改变含义：

- JE、决议、11 个按钮和类别变量；
- 阈值 script values；
- `ffpa_ap_b*` building/PMG 隔离变量；
- pending、trial、收益基线、连续验收计数器、cooldown、manual lock 和 oscillation lock；
- 生成 transition ID、debug 标记和上游 replacement key。

新游戏初始化、同版读回与补发和月度状态推进必须分别验证。ensure effect 必须幂等，不得重置玩家设置或运行中的 trial。

## 6. 生成器约束

按 [README 的生成器步骤](README.md#生成器)先生成两份临时产物。必须指定 `-OutputRoot`。`-LoadOrderFile` 与 `-Standalone` 二选一。当前仓库发布播放集产物。

- 生成器、三个运行时文件和覆盖报告必须同次提交。
- 连续运行两次必须得到相同 SHA-256。
- 不得静默纳入报告中记录的两个孤立 PMG。
- 排序重构不得改变生成 ID。
- 不把游戏、Workshop、日志或存档绝对路径提交到 Mod。

### 维护已发布编号与经济条件

- `tools/auto_pm_ids.csv` 是两个组合共用的编号表。最初 2,006 行来自历史版 `fd3b7ee`，其中 554 条自动化或运输降级已于 `e25043c` 退役。前 2,231 行有固定摘要。后续只允许追加。每次发布前复核历史前缀，再将新增行纳入保护。禁止按排序重编号，禁止让新含义占用旧号。
- 转换身份由方向、建筑、组、起点和目标共同确定。独立检查分类、是否允许回滚以及候选优先级。新增建筑和组使用未用过的编号。移除项保留原行，只允许清理，不能指向新方式。
- `auto_pm_prices.ps1` 核对两套组合的转换规则摘要。`tests/check_auto_pm.py` 独立核对生成的候选保持条件与紧急回滚商品顺序。变更摘要前审阅具体差异。仅维护当前版本的新局与同版读回，禁止将旧价格标记写入新任务。
- 恢复按州和建筑执行。先剥离退役标记，再检查总标记与唯一现役转换是否一致。不能把合法零基线当作缺失，不能清理其他建筑的计数、玩家开关或组历史。首次读入、切换组合和每年一月检查无总标记的残留，常规月只对有总标记的建筑深入核查。
- 按 README 运行 `tests/check_auto_pm.py` 和 `tests/check_auto_pm_stack.py`。前者核对实际生成的恢复分支和历史样本，后者独立验证合并后的挂载、方式顺序、商品及上游管理器。新增回归样本只保留最小字段。

### 防止生成结果与实际挂载脱节

- 更新 Tech & Res、Firefall 或任一 Auto-Apply 后，逐级复核最终建筑、实际挂载的 PMG、成员 PM、分类与上游入口。对照覆盖报告中的孤立组 `pmg_data_optimization_heavy_industry_software` 和 `pmg_train_automation_building_hydroponic`。只有重新确认有效挂载及管理权后才调整排除项。
- 用同一建筑类型下已覆盖和未覆盖的两个实例检查委托。每个实例只能有一个管理器实际切换方式。检查同名 `REPLACE` 是否被后置包覆盖，也检查上游参数和作用域是否改变。
- 从新旧 `ffpa_generated_auto_pm_effects.txt` 的 `FFPA_PM|UP_CANDIDATE` 和 `FFPA_PM|DOWN_CANDIDATE` 提取 `tNNNN → (方向, 建筑, PMG, 原 PM, 目标 PM)`。按编号查含义变化，再按转换查重新编号。另查退役槽位和相应的清理分支，候选日志不包含已退役的转换。若编号被复用或旧转换被重新编号，暂停覆盖产物，先确定保号或迁移方案。
- 复测同版读档缺变量、已有试运行、玩家外部切换与月度重复调度。缺失基线和合法零值分开处理。保留自动化及运输的退役降级槽位，不能给旧槽位分配新语义。日志按同一实例和转换 ID 串联到最终方式。

## 7. 本地化与格式

- 英文与简体中文键集合必须一致。
- 保留 UTF-8 BOM、语言头、换行符和原技术 ID。
- 玩家可见阈值必须与脚本一致，不得手工猜测覆盖数量。

## 8. 验证

最低静态验证：

- metadata 可解析且只声明 `tech.res`；
- 脚本花括号、字符串、注释和顶层结构正常；
- 没有意外重复顶层键；
- 所有新增引用在最终加载栈中存在；
- 40 个 replacement 目标仍存在；
- 两种语言键集合一致并保留 BOM；
- `git diff --check` 无新增空白错误。

自动 PM 变更还必须：

1. 比较两次隔离生成的四个文件哈希，按第 6 节核对仓库旧产物中的转换编号和退役槽位。
2. 确认报告继续覆盖全部 automation building/PM 对和炸药厂完整双向链；
3. 检查普通生产的降级边都有对应升级边，自动化与运输只有升级边，设置 gate 正确，未覆盖实例仍归上游；
4. 游戏内从 `FFPA_PM|` 区分调度、候选、试运行、验收、保留、回滚和外部取消。

无法运行 PowerShell 或游戏时，必须分别列出静态确认、生成器断言、日志证据和仍待验证项目，不得把定义存在描述成运行时生效。

## 9. Git 与交付

完成经批准的代码修改后，连同必要的生成物一起提交。仅在用户明确要求时推送，禁止强推。交付时报告修改文件、上游覆盖、存档接口、静态检查、生成与运行验证及工作树状态。
