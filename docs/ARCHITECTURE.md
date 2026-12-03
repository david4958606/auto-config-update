# docs/ARCHITECTURE.md — 系统架构

<!-- 按 C4 模型组织（https://c4model.com/）。所有具名标识符均有 file:line 引用；
     [verify with maintainers] 表示未找到代码证据。
     本文档基于静态分析 — 运行时行为未验证（本工具为离线一次性执行，无追踪设施）。
     历史背景（早期 Python 设计）见 [PLAN.md](../PLAN.md)；实现语言已由 Python 改为 Go。 -->

## 系统概览

单机离线 CLI 工具：工程师在办公机准备功能定义与现场脚本；现场把交付包（二进制 + features/ + config/ + 脚本）放同一目录执行，直接改写设备 XML 配置。无服务、无网络依赖。

```mermaid
graph TD
    ENG["Go CLI 二进制 (main.go:39 run, 五模式 plan/apply/check/switch/version)"]
    FEAT["features/*.yaml 功能定义 (交付方提供)"]
    CONF["config/ 设备 XML 配置 (现场夹具)"]
    RUN["run.sh 现场交互入口 (run.sh:1-8)"]
    PREP["prepare-onsite.sh 一键脚本生成器 (prepare-onsite.sh:1-15)"]
    SHL["shell/ ACU 函数库 (acu.sh+acu.awk, bash+awk)"]
    TOOLS["tools/ 导出器 (export_interlocks.py, export_io_aliases.py)"]

    FEAT -->|"--feature 参数 (main.go:41)"| ENG
    CONF -->|"--config / exe 同目录 (main.go:44,260-272)"| ENG
    ENG -->|"幂等补丁+字节回写 (main.go:114)"| CONF
    RUN -->|"逐功能调用 apply (run.sh:186-204)"| ENG
    PREP -->|"生成调用 apply/check 的脚本 (prepare-onsite.sh:370-1015)"| RUN
    CONF -->|"只读导出 (tools/export_interlocks.py:1-13)"| TOOLS
    CONF -->|"source acu.sh + ACU_CONFIG (shell/acu.sh:6-8)"| SHL
```

- **Go CLI**：唯一写 config/ 的主线（幂等语义补丁）。
- **shell/ ACU**：不依赖 Go/Python 的平行实现，同一 config/ 布局，兼容 CentOS 6 bash 4.1（shell/AGENTS.md）。
- **tools/ 导出器**：只读工具，把互锁/IO 别名导出成表（Python 3 标准库，tools/export_interlocks.py:12）。
- **现场脚本**：交互选单与一键脚本的薄封装，实际改配置的都是 Go CLI。

## 数据流

1. `features/<id>.yaml` 由 `feature.Load` 加载并校验 `require` 守卫（main.go:95；internal/feature/feature.go）。
2. `engine.New(configDir)` 装配配置：读 master 的 DTD 实体声明与片段引用，建立逻辑 IO/Control 视图，解析实体真名（main.go:108；internal/config/config.go）。
3. 逐腔室执行 `steps`：腔室步骤 → 占位符路径的文件步骤 → 全部腔室结束后执行字面量路径的全局文件步骤（internal/engine/engine.go；AGENTS.md Known Footguns）。
4. 每步用 `anchor` 的 class 路径定位实例，leaf 多实例 fan-out，`where` 筛选（internal/anchor/anchor.go）。
5. `ops` 原语对解析树产出幂等编辑（已达目标即 no-op）（internal/ops/ops.go）。
6. `splice` 按字节偏移拼接回写：只动目标区间，缩进/换行/属性顺序/实体书写逐字保留（internal/splice/splice.go）。
7. `apply` 结束后 `setupcheck` 校验 `Setup/*.xml` 的 Param/Value 下标一一对应，错误以非零退出码拦截（main.go:118-126；internal/setupcheck/setupcheck.go）。
8. 独立路径：`check` 只跑自检（main.go:82-85）；`switch` 走 `simswitch` 改 `config/*Simulated*` 开关（main.go:86-88,132-179）；`xmlcmp` 为独立语义比对工具，不被引擎引用，用于升级验收（grep 证实无非测试调用方；README「模块」节）。

## 关键组件

### Go CLI（仓库根，module `addex`）

- **角色**：对 config/ 做幂等语义补丁的引擎与 CLI。
- **接口**：五个子命令 plan/apply/check/switch/version（main.go:62）；flag `--feature/-f`、`--chamber/-c`、`--config`、`--no-verify`（main.go:41-48）；输出行前缀 `+`/`-`/`!`/`!!`（main.go:163-171,194-201）。
- **约束**：[INVARIANTS.md §引擎行为](../INVARIANTS.md)、[INVARIANTS.md §构建与发布](../INVARIANTS.md)。
- **陷阱**：config 目录以可执行文件所在目录为基准，不是 CWD（main.go:246-272；AGENTS.md Known Footguns）。

#### engine → 内部组件（Level 3）

- **feature**：功能 YAML 加载 + require/bind 绑定（internal/feature/feature.go）。
- **config**：master+实体装配、逻辑 IO/Control 视图、实体真名解析（internal/config/config.go）。
- **xmldoc**：带字节偏移的轻量 XML 树，容忍并保留实体引用（internal/xmldoc/xmldoc.go,tree.go）。
- **anchor**：class 路径定位 + 多实例 fan-out + `where` 筛选（internal/anchor/anchor.go）。
- **ops**：幂等动作原语（add-node/add-method/add-io/add-setup/… 共 19 种，清单见 internal/ops/ops.go 与 README「模块」节）。
- **splice**：外科式字节拼接写盘（internal/splice/splice.go；生产代码仅 engine 引用，ops 的测试亦引用）。

#### 独立组件

- **setupcheck**：Setup Param/Value 下标一致性校验，apply 硬闸门（internal/setupcheck/setupcheck.go；main.go:181-207）。
- **simswitch**：`switch` 命令后端，批量切 `config/*Simulated*` 的 setSimulated（internal/simswitch/simswitch.go；main.go:129-179）。
- **xmlcmp**：语义比对（忽略空白/注释/属性序），独立验收工具，未接入 CLI（internal/xmlcmp/xmlcmp.go）。

### shell/ ACU（平行实现）

- **角色**：无 Go/Python 环境下的同类补丁函数库（bash+awk）。
- **接口**：`source shell/acu.sh` 后用 `acu` 命令；`ACU_CONFIG`/`ACU_MODE`/`ACU_DIFF`（shell/acu.sh:6-8）；编辑命令退出码 0=有改动 1=无改动 2=出错（shell/acu.sh:22-31）。
- **约束**：[shell/AGENTS.md](../shell/AGENTS.md)（CentOS 6 bash 4.1 / gawk 3.1 兼容）。
- **陷阱**：腔室清单取 `Control_config.xml` 正文实际引用的实体（注释掉的引用不算），与 Go 端口径一致（shell/README.md:57-59）。

### tools/ 导出器

- **角色**：只读导出互锁总表与 IO 别名对照表（xlsx/csv）。
- **接口**：`python3 tools/export_interlocks.py [-o out.csv] [--config dir]`、`python3 tools/export_io_aliases.py …`（两文件 docstring）。
- **约束**：仅 Python 3 标准库（tools/export_interlocks.py:12）；输出文件含现场配置内容，已 gitignore（.gitignore:40-44）。

### 现场脚本

- **角色**：run.sh 交互选功能/腔室；prepare-onsite.sh 由工程师生成只含「应用/退出」的一键脚本（含 sha256 校验、升级锁、日志）。
- **接口**：`bash run.sh [--config dir]`；生成的 `updateConfig-*.sh [--yes|--force|--backup|--log-dir]`（prepare-onsite.sh:370-440）。
- **约束**：[INVARIANTS.md §数据安全](../INVARIANTS.md)（默认不自动备份）。
- **陷阱**：交付目录须二进制、features/、config/ 同目录放置；二进制被软链时 config 以真实路径解析（prepare-onsite.sh:637-645）。

## 性能特征

- **SLA 目标**：无。离线一次性 CLI，无响应时间/吞吐目标。
- **已知瓶颈**：未测量（大 config/ 的解析与回写均为本地单进程）。

## 安全架构

- **凭据管理**：无凭据、无认证、无网络访问（工具离线运行）。
- **数据保护**：config/ 是唯一状态；写盘行为受 [INVARIANTS.md §数据安全](../INVARIANTS.md) 约束（真实配置的 apply/switch 仅人工发起、默认不自动备份）。
- **敏感操作**：对真实 config/ 的任何写盘（apply/switch）与 make tar 出包；升级锁防止并行写盘（prepare-onsite.sh:789-822）。

## 部署

- **拓扑**：单机离线。`make tar` 产出单包（静态二进制 ×3 + features/ + doc/ + README + run.sh + prepare-onsite.sh + 已生成的 updateConfig-*.sh，Makefile:17-23）。
- **负载均衡**：不适用。
- **状态存储**：config/ 目录本身（原地补丁，无数据库）。
- **伸缩模型**：不适用（每台设备现场各执行一份）。

## 配置层次

| 层 | 文件/目录 | 作用 | 控制 | 读取方 |
|---|---|---|---|---|
| 功能定义 | `features/*.yaml` | 声明式补丁步骤 | id/version/steps/原语 | Go CLI（feature.Load） |
| 现场配置 | `config/`（Control/、IOBridge/、Setup/、`*Simulated*` 如 SimulatedFlag_* 等） | 设备 XML 状态 | 片段与 master DTD | Go CLI、shell ACU、tools 导出器 |
| CLI 参数 | `--config`/`--chamber`/`--no-verify`/`-f` | 单次执行覆盖 | main.go:41-48 | Go CLI |
| shell 环境变量 | `ACU_CONFIG`/`ACU_MODE`/`ACU_DIFF` | ACU 运行参数 | shell/acu.sh:6-8 | shell/ ACU |

覆盖优先级：CLI 参数 > 环境变量（仅 shell/）> 各自默认值；`features/` 相对 CWD 解析、`config/` 相对 exe 目录解析（main.go:3-4,260-272）。
