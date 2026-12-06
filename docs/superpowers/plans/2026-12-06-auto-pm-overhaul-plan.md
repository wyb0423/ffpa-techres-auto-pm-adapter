# FFPA — Tech & Res Auto PM Adapter 全面大翻修计划

- 日期：2026-12-06
- 适用仓库：`ffpa-techres-auto-pm-adapter`（`com.wyb.ffpa-techres-auto-pm-adapter`）
- 对标范式：`2050-firefall-myflavor` 统一风格总纲（`docs/agent-style-guide.md`）、自制美术规范（`2026-12-03` + `12-04` 返工增补）与 12-05 工具类分层处理原则
- 配套美术规格书：[docs/superpowers/specs/2026-12-06-auto-pm-art-spec.md](../specs/2026-12-06-auto-pm-art-spec.md)
- 工程红线：**不修改任何自动生产试算、价格迟滞、2% 档位验收、向上自动化/运输策略或任何 `ffpa_auto_pm_*` / `zw_var_auto_pm_*` 存档变量键名**。

---

## 1. 现状诊断与核心偏差

本仓库属于**功能型 QoL 适配工具 Mod**，共 27 个双语本地化键（`ffpa_auto_pm_l_*.yml`），含 1 条管理日志（`je_ffpa_auto_pm_compat`）、1 个旧档补发决议（`ffpa_auto_pm_add_compat_journal`）与 11 组分类主开关 + 逐建筑选择按钮：

1. **文风与排版偏差（按分层处理原则）**：
   - `je_ffpa_auto_pm_compat_reason` 目前是一整段 170 字无换行的纯功能堆叠段落，缺少视觉层次与高光锚点，难以快速扫读；
   - 11 个分类主开关按钮 `_desc` 和逐建筑按钮 `_desc` 句式机械重复（连续 10 次出现“……普通生产管理的主开关；可用其下的建筑按钮逐一纳入或排除建筑类型”），且未利用原版深色语义高亮标签（`#header`、`#V`、`#O`、`#lore`）区分范围说明与特殊规则（例如聚变电厂和研究中心的例外规则）；
   - 按“分层处理”原则：**不为纯 QoL 工具编造冗长剧情故事**，而是把说明整理为克制、干练、排版清晰的专业工具文案，并与 Firefall/V3 双语术语保持 100% 统一。
2. **表现层与可见条件核查**：
   - 经代码审计：`ffpa_auto_pm_buttons.txt` 中的 `has_variable` 仅用于 `selected = { ... }`（控制按钮高亮态，不渲染为玩家可见条件提示），`je_ffpa_auto_pm_compat` 的 `has_variable` 仅用于 `on_monthly_pulse` 内部逻辑，决议 `ffpa_auto_pm_add_compat_journal` 的 `is_shown` 使用 `is_player = yes` 与 `NOT = { has_journal_entry = ... }`，无玩家可见裸变量。仍将在执行阶段全文件复核所有 trigger，确保零裸变量。
3. **美术资产缺口**：
   - `je_ffpa_auto_pm_compat` 当前借用原版地图模式图标 `gfx/interface/icons/map_mode_icons/production.dds`，与 `ffpa-building-pruning` 撞图。配置 1 个专属 B 类日志图标（前缀 `ffap_`）。

---

## 2. 分层改造方案

### 2.1 双语语言与排版重写（Gemini 执行）

| 文本槽位 | 改造要点 |
|---|---|
| `je_ffpa_auto_pm_compat` / `je_ffpa_auto_pm_compat_reason` | 将单段文字拆为清晰的三层结构（简要定位 + `#header 调控规则` 分点说明普通生产双向试用、约 `#V 2%#!` 收益容差与失败回滚、自动化/运输/数据优化只升不降 + `#lore` 尾注说明频率与预算沿用原管理日志），双语对仗工整。 |
| `ffpa_auto_pm_add_compat_journal_desc` | 简明交代手动补发用途与常规自动挂载机制，用 `#lore` 区分补充说明。 |
| 11 组分类主开关 `_desc` & `ffpa_auto_pm_building_selector_desc` | 收紧句式冗余，以 `#V` 标出覆盖产业范围，对 `#O 聚变电厂#!` 与 `#O 研究中心#!` 的特殊机制以独立 `#lore` 尾注清晰点明，让玩家悬浮扫一眼就懂。 |

### 2.2 美术资产接入映射（共 1 件，详见配套 Art Spec）

- 源文件落盘目录：`Victoria 3/mod/ffpa-art-src/ffpa-techres-auto-pm-adapter/icons/`
- 成品 `.dds` 路径（本仓库 `gfx/` 下独立命名空间 `ffap_`）：

| 资产 ID | 类别 | 游戏内 `.dds` 路径 | 接入目标 |
|---|---|---|---|
| `ffap_icon_auto_pm` | B 图标 | `gfx/interface/icons/ffap_icons/ffap_icon_auto_pm.dds`（150×150 BGRA32） | `common/journal_entries/ffpa_auto_pm_compat_je.txt` 的 `icon = ...` |

---

## 3. 执行步骤与验证清单

1. **阶段 A（与 GPT Image 生图并行）**：
   - 重写 `localization/simp_chinese/ffpa_auto_pm_l_simp_chinese.yml` 与 `localization/english/ffpa_auto_pm_l_english.yml`（UTF-8 BOM、键集与 `$...$` 引用 100% 对齐、格式标签闭合）；
   - 静态复核所有 `visible`/`possible`/`is_shown` 零裸变量 + `git diff --check`。
2. **阶段 B（GPT Image 交付 PNG 后）**：
   - 质检 `ffpa-art-src/ffpa-techres-auto-pm-adapter/icons/ffap_icon_auto_pm.png`（600×600 RGBA、实心覆盖率 25%–40%、主体 alpha 255、暖黄铜一致、24 px 清晰可辨、无文字）；
   - 转换为 `150×150` BGRA32 `.dds` 写入 `gfx/interface/icons/ffap_icons/` 并更新 `ffpa_auto_pm_compat_je.txt`；
   - 静态核验路径存在性与 `git diff --check`，记录待实机视觉验收项。
