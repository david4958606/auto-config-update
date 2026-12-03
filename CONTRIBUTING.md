# CONTRIBUTING.md — 提交与贡献约定

## 提交约定（Conventional Commits，中文主题）

格式：`type: 中文主题`（主题小写开头、不加句号；必要时 `type(scope): 中文主题`）。

- type：`feat` / `fix` / `docs` / `chore` / `refactor` / `test` / `build`
- 提交正文解释**为什么**——diff 已经展示了**改了什么**。

示例（取自仓库真实历史）：

```
feat: 支持 require 按 class 查询逻辑路径

fix: 预定义实体解码进文本，修复 add-method 含转义值时不幂等
```

## 分支命名

前缀与 commit type 对应：`feat/`、`fix/`、`docs/`、`chore/` 等。示例：`feat/go-port`（当前开发分支）。

## 提交前闸门

- `make check` 全绿（gofmt + go vet + Go/shell/Python 全部测试）——约束细节见 [INVARIANTS.md](INVARIANTS.md)。
- 修改实现时同步记录对应更新日志并递增版本号；Go 与 Shell 独立维护，具体规则见 [版本号与更新日志](docs/SETUP.md#版本号与更新日志)。
- 行为变化时同步更新对应文档：命令用法 → [README](README.md)；原语语义 → [doc/feature-primitives.md](doc/feature-primitives.md)；shell 行为 → [shell/README.md](shell/README.md)。
- 工具链约束（Go 1.23.x、离线 vendor）见 [INVARIANTS.md](INVARIANTS.md)，违反需要人工批准。

## 常见任务入口

| 任务 | 入口 |
|---|---|
| 写/改 feature YAML | [doc/feature-primitives.md](doc/feature-primitives.md)（原语语义权威参考） |
| 改 shell/ 补丁库 | [shell/AGENTS.md](shell/AGENTS.md) + [shell/README.md](shell/README.md) |
| 改引擎/原语 | [AGENTS.md](AGENTS.md) Known Footguns + [INVARIANTS.md](INVARIANTS.md) 引擎行为节 |
| 出包交付 | `make tar`（人工确认执行）；流程见 [docs/SETUP.md](docs/SETUP.md) |
| 背景：设计决策 | [docs/DECISIONS.md](docs/DECISIONS.md)；历史设计见 [PLAN.md](PLAN.md) |

仓库未配置 CI / pre-commit；本地 `make check` 即等同闸门。
