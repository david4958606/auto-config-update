# docs/DECISIONS.md — 架构决策记录

<!-- 记录"为什么"。Context/Decision 采用开发者原话（轻编辑）；未提供的字段留 TODO。
     日期与提交号来自 git log，可复核。 -->

## 1. 实现语言从 Python 重写为 Go

**Date**: 2026-07-01（Python 基线 `cf8c8a8` 与 Go 移植 `d11acf4`/`3053cbb`/`90ddae2` 同日；旧实现 `c864063` 移入 legacy/ 作对拍基准，`191c2cb` 2026-10-09 清理）
**Status**: Accepted
**Source**: `cf8c8a8`, `d11acf4`, `c864063`, `191c2cb`；历史背景见 [PLAN.md](../PLAN.md)（PLAN.md:21 曾推荐 Python + lxml）

**Context**

要在目标机上运行，只有 Go 能原生运行、不依赖其他运行时（目标机 CentOS 6 无法保证 Python 解释器与第三方库）。

**Decision**

全部重写为 Go，交付单个静态二进制（`GOOS=linux GOARCH=386`、CGO_ENABLED=0）。

**Consequences**

不再依赖目标机解释器；移植期靠 Python 金标准对拍保证等价（`968eed6`），完成后旧实现与金标准数据已删除。

**Agents Should Know**

- 仓库根是 Go module `addex`；不要再引入 Python 运行时依赖（tools/ 的独立导出脚本除外）。
- [PLAN.md](../PLAN.md) 是历史设计文档，其中"实现语言推荐 Python"已过时，其余设计思想（幂等、语义补丁、语义 diff）仍然有效。

## 2. 字节级外科回写（而非重新序列化整个文档）

**Date**: 2026-07-01（`fdee99b` "Surgical text-splice write path"；移植计划 `d11acf4` 即锁定 byte-splice）
**Status**: Accepted（项目既定方向，见 PLAN.md「已定方向」）
**Source**: `fdee99b`, `d11acf4`, PLAN.md:18

**Context**

既定如此：存量配置是唯一真相源，任何重新序列化都会破坏缩进、属性顺序、注释与实体书写。

**Decision**

解析树带字节偏移，回写只动目标区间（internal/splice），其余字节逐字保留。

**Consequences**

换来逐字节保真与干净的语义 diff；代价是 xmldoc/splice 必须维护字节偏移的一致性。

**Agents Should Know**

- 不得通过展开实体或重新序列化整个文档实现局部修改（[INVARIANTS.md](../INVARIANTS.md) 引擎行为节）。
- 改 xmldoc/splice 时必须有字节偏移与写盘正确性的测试。

## 3. 离线 vendor 构建（GOPROXY=off）

**Date**: 2026-07-04（`1986f1b` Makefile 取代 build.sh 起；现行 Makefile:29）
**Status**: Accepted
**Source**: Makefile:29、vendor/modules.txt、`d11acf4`（"static binary for CentOS6"）

**Context**

环境如此：办公网与现场均无外网，构建必须完全离线可复现。

**Decision**

依赖 vendor 进仓库，构建统一带 `CGO_ENABLED=0 GOFLAGS=-mod=vendor GOPROXY=off`。

**Consequences**

任何环境开箱即建；新增第三方依赖必须一并 vendor，且受 [INVARIANTS.md](../INVARIANTS.md) 约束（目前仅允许 gopkg.in/yaml.v3）。

**Agents Should Know**

- 不要在代码里新增 import 而不更新 vendor/；`make amd64` 等目标已自动带离线环境变量。

## 4. Go 版本号独立 VERSION 文件 + 编译期嵌入

**Date**: 2026-11-13（`2a1ec4e` 版本查询与编译时嵌入；`b2c6f8a` 2026-11-14 tar 包名带版本；`f065dfb` 版本更新至 1.1.0）
**Status**: Accepted
**Source**: `2a1ec4e`, `b2c6f8a`, version.go:7（`//go:embed VERSION`）、Makefile:24-25

**Context**

需要记录版本：出包与排查时必须能明确对应到哪一版程序。

**Decision**

Go 版本号只维护在 [VERSION](../VERSION) 文件：tar 包名取自它（Makefile:24-25），编译期 `go:embed` 嵌入二进制，`version` 命令运行时打印；程序版本与功能 YAML 内的 `version` 分开管理。Shell 的版本号独立维护，不受此单一版本文件约定约束。

**Consequences**

Go 版本号只有一个来源，更新后须重新构建；运行时不依赖外部 [VERSION](../VERSION) 文件。变更还须记录到根目录 `CHANGELOG.txt`。

**Agents Should Know**

- Go 版本号只改 [VERSION](../VERSION)，同时更新根目录 `CHANGELOG.txt`；不要把版本号写死进 Go 源码或构建参数。具体规则见 [版本号与更新日志](SETUP.md#版本号与更新日志)。

## 5. shell 版 ACU 与 Go 主线并存

**Date**: 2026-12-02（`e10f7af`）
**Status**: Accepted
**Source**: `e10f7af`、shell/README.md、shell/acu.sh

**Context**

需要一套只有 shell 的脚本：在没有 Go 工具链（也不能现场编译）的环境里做同类配置补丁。

**Decision**

用 bash + awk（兼容 CentOS 6 bash 4.1 / gawk 3.1）实现平行的函数库 acu.sh/acu.awk，与 Go 二进制各自独立，共享同一 config/ 布局口径。

**Consequences**

同一类改动可能要在两套实现里各做一次；两边的幂等判重口径必须保持一致。

**Agents Should Know**

- 动 shell/ 前先读 [shell/AGENTS.md](../shell/AGENTS.md)；兼容性硬约束（bash 4.1）适用于一切新代码。
- 两套实现的行为语义（幂等、腔室清单口径）有意保持一致，改动时检查另一侧是否受影响。

## 6. config 目录以可执行文件所在目录为基准

**Date**: 2026-10-09（过渡期提交 `a154e34` run.sh 显式配置参数；现行实现 main.go:246-272）
**Status**: Accepted（取代 go-port 初版锁定的「CWD config」约定 `817292a` 2026-07-01）
**Source**: `a154e34`、`817292a`（旧决策）、AGENTS.md Known Footguns「config 目录以可执行文件所在目录为基准」（原 CLAUDE.md 内容，迁移后以 AGENTS.md 为准）

**Context**

原定就是这样，后续强调了：现场交付目录里二进制、features/、config/ 同目录放置，config 跟随二进制所在目录；[reconcile: go-port 初版决策记录（817292a）曾写 "CWD config"，与现行实现不一致，以现行实现与 CLAUDE.md 为准]

**Decision**

`config/` 缺省取 exe 同目录，`--config` 相对路径以 exe 目录为基准，绝对路径原样使用（main.go:260-272）；`features/` 与相对 `--feature` 路径仍按当前工作目录解析（main.go:3-4）。

**Consequences**

软链二进制到别处时，config 以软链解析后的真实目录为准（prepare-onsite.sh:637-645 同口径）；从旧约定迁移的脚本需要显式传 `--config`。

**Agents Should Know**

- 不要"修复"成按 CWD 找 config；两条路径基准不同是有意设计（见 AGENTS.md Known Footguns）。

## 7. 测试不依赖仓库根目录的现场夹具

**Date**: 2026-11-04（`7d4baba` "test: 移除测试对现场配置夹具的依赖"；Python 端到端测试同口径）
**Status**: Accepted
**Source**: `7d4baba`、internal/engine/engine_test.go:24-26、shell/test.sh:2-3

**Context**

config 随时在变（现场夹具每台机不同且不入库），入库的测试若依赖它会随机坏、换环境必坏。

**Decision**

测试夹具一律在临时目录构造：Go 用 `t.TempDir()` + `writeChamberConfig`/`degasConfig`/`writeFixture`，shell 用 mktemp，Python 端到端用替身二进制；仓库根 `config/`、`features/` 不作为任何测试的输入。

**Consequences**

任何新检出环境 `make test` 即可复现；代价是新用例要先动手构造最小夹具。

**Agents Should Know**

- 写新测试时从现有夹具函数起步，不要引用仓库根 `config/`；也不要用 skip 掩盖夹具缺失。
