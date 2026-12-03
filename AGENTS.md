# AGENTS.md — 仓库导航与操作上下文

> **先读 [INVARIANTS.md](INVARIANTS.md)** —— 非协商约束清单，适用于本仓库的一切工作。

## 仓库概述

对设备 XML 配置做幂等语义补丁的离线升级工具（Go）：把 XML 解析成带字节偏移的树，按
`features/*.yaml` 做声明式补丁，再外科式回写（只动改动点，其余字节逐字保留）。
现场目标机 CentOS 6 / 内核 2.6.32 / i686。组件与数据流见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 模块上下文

- [shell/AGENTS.md](shell/AGENTS.md) —— bash+awk 平行实现的工具链约束（与 Go 主线不同，先读再动 shell/）
- [docs/TESTING.md](docs/TESTING.md) —— 三套测试的运行方式与夹具规范

## Agent Authorization

### 默认授权（无需确认）
- 编辑工作区文件（代码、测试、文档）。
- 运行构建与校验：`make amd64` / `i386` / `win64`、`make test`（含 `test-go` / `test-shell` / `test-python`）、
  `make lint`、`make fmt`、`make check`、`make check-go`、`make clean`（仅清理构建产物）、
  `go test ./...`、`bash shell/test.sh`、`python3 -m unittest`（tools/ 与根目录的测试）。
- 对临时目录中的测试夹具执行 plan/apply（`t.TempDir()`、mktemp）。
- 对真实现场 `config/` 的**只读**操作：`plan`（不写盘）、`check`、`version`、tools/ 导出、ACU plan 模式。

### 必须人工确认
- `git commit` / `push` / 合并 / 打 tag。
- `make tar` 出包交付。
- 对真实现场 `config/`（仓库根目录的 `config*/` 目录）执行 `apply` 或 `switch`。
- 删除非本次任务创建的文件；引入新的第三方依赖（会破坏离线 vendor 构建与 Go 1.23 约束）。

## Conventions

- **提交与分支**：见 [CONTRIBUTING.md](CONTRIBUTING.md) —— 单一事实源。
- **版本与更新日志**：修改实现时必须同步记日志、递增对应版本；Go 与 Shell 独立维护，详见 [docs/SETUP.md](docs/SETUP.md#版本号与更新日志)。
- **语言**：回复、文档、提交信息默认简体中文（完整政策见 [CLAUDE.md](CLAUDE.md)）。

## Known Footguns

### steps 按分组保留声明顺序，没有全局顺序
每个腔室先执行腔室步骤，再执行路径含占位符的文件步骤；全部腔室结束后执行字面量路径的全局
文件步骤。同组后一步能定位并使用前一步的改动（文件级 plan/apply 基于本次执行的虚拟字节状态）——
不要把整套步骤改成仅基于初始树求值。

### 幂等是原语的硬性要求
重复执行不得重复插入或产生额外改动；`plan` 不写盘、`apply` 落盘，二者使用一致的动作判定与
日志口径（行前缀 `+` 有改动 / `-` 已达目标 / `!` 告警）。新增原语必须同时满足两者。

### 实体引用必须原样保留
`&Simulated_Ch1;` 等实体引用加载时声明但不展开，回写逐字保留；实体真名由 `Control_config.xml`
的 DTD 声明解析。不得通过展开实体或重新序列化整个原始文档来实现局部修改。

### Setup 的 Param/Value 是按下标读取的并行序列
`<Param name>` 与 `<Option>/<Value paramName>` 必须数量一致、逐项同名同序；只比较名字集合
不足以保证正确。`apply` 后 setupcheck 自检会以非零退出码拦截（`--no-verify` 可显式跳过）；
`check` 命令可单独作为上线闸门。

### config 目录以可执行文件所在目录为基准
`features/` 和相对 `--feature` 路径以当前工作目录为基准；`config/` 缺省取 exe 同目录下的
`config/`，`--config` 的相对路径同样以 exe 目录为基准，绝对路径原样使用。**不要**恢复旧移植
方案中按当前工作目录寻找配置的约定。

### 测试不得依赖仓库根目录的 config/ 与 features/
两者是现场夹具、不入库，新检出的工作区没有它们。需要配置的用例一律在 `t.TempDir()` /
mktemp 中构造最小 config/（Go 复用 `writeChamberConfig`/`degasConfig`/`writeFixture`，
Python 端到端测试用替身二进制），保证任何环境可复现；不要通过跳过或删除测试掩盖缺失夹具。

### 工具链版本
面向旧内核的发布必须用 Go 1.23.x 工具链本身（仅在 go.mod 声明 `go 1.23` 不够，详见
INVARIANTS.md）。`make check-go` 目前只打印警告不拦截，出包前自行确认 `go env GOVERSION`。

### apply 失败 ≠ 零改动
引擎逐文件即时落盘（`os.WriteFile`，无临时文件+重命名的原子写，engine.go 按域回写与文件级步骤同此），
中途失败时此前腔室/文件的改动已经生效；`setupcheck` 闸门也发生在写盘**之后**。失败后不要假设配置
未被修改——按一键脚本日志与备份（`logs/`）核对实际变更再决定恢复动作。
