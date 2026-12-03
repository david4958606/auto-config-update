# INVARIANTS.md — 硬约束

非协商约束。违反任何一条需要明确的人工批准。
强制手段随条目标注；`AGENTS.md` 链接本文件而不重述。

## 构建与发布

- [verified-against-code] 发布二进制必须用 **Go 1.23.x 工具链本身**构建：Go 1.24+ 的 runtime
  要求内核 3.2，目标机 CentOS 6 / 内核 2.6.32 不可用；仅在 go.mod 声明 `go 1.23` 不够
  （Makefile:11-12,39-44）
  —— *Enforced by: make check-go 仅警告，不拦截 → not yet enforced*
- [verified-against-code] `CGO_ENABLED=0` 纯静态，不引入 C 库 / cgo 依赖
  （Makefile:29）—— *Enforced by: Makefile BUILD_ENV*
- [verified-against-code] 离线可构建：第三方依赖只允许 `gopkg.in/yaml.v3`（已 vendor），构建带
  `GOFLAGS=-mod=vendor GOPROXY=off`（go.mod:5, Makefile:29）
  —— *Enforced by: Makefile BUILD_ENV*
- [verified-against-code] 现场发布目标 `GOOS=linux GOARCH=386`（Makefile:54）
  —— *Enforced by: make i386*
- [proposed] 目标 CPU 不支持 SSE2 时用 `GO386=softfloat` 构建；未核实硬件能力不改默认值
  （[verify with maintainers] 目标 CPU 的 SSE2 支持情况无法从仓库内核实，代码与 Makefile 均未引用 GO386）
  —— *Enforced by: 人工确认*

## 引擎行为（补丁语义）

- [verified-against-code] 原语必须幂等：重复执行不得重复插入或产生额外改动
  —— *Enforced by: go test ./... 既有幂等用例；新增原语无自动闸门 → 须人工评审并补幂等测试*
- [verified-against-code] `plan` 不写盘、`apply` 落盘，二者共用同一实现路径与动作判定
  （main.go:114, engine.ApplyFeature 的 write 参数）
  —— *Enforced by: 共用代码路径 + go test ./...*
- [verified-against-code] 实体引用声明但不展开，回写逐字保留原文；真名由 `Control_config.xml` DTD 解析
  —— *Enforced by: go test ./... 既有实体保留用例*
- [verified-against-code] 回写只修改目标字节区间，其余内容的缩进、换行、属性顺序、实体书写逐字保留；
  仅对新增内容做必要渲染（internal/splice/splice.go）
  —— *Enforced by: go test ./... 字节偏移与写盘用例；改动 splice/xmldoc 须人工评审*
- [verified-against-code] Setup `<Param name>` 与 `<Option>/<Value paramName>` 按下标并行读取：
  数量一致、逐项同名同序（internal/setupcheck/setupcheck.go）
  —— *Enforced by: setupcheck（apply 后自检 + check 命令，main.go:118-126,183-207）*

## 测试

- [verified-against-code] `make test` 全绿是改动合入的前提（Go 单测 + shell 自测 + Python 单测/端到端）
  —— *Enforced by: make test*
- [verified-against-code] 测试不得依赖仓库根目录的 `config/` 与 `features/`（现场夹具，不入库；
  .gitignore:33,53），夹具一律在临时目录构造（internal/engine/engine_test.go:24-26）
  —— *Enforced by: 无自动闸门 → 人工评审*

## 数据安全

- [verified-against-code] 对真实现场 `config/` 执行 `apply` / `switch` 属高危写盘，仅可由人工发起或逐次确认
  —— *Enforced by: AGENTS.md 授权边界 + 人工确认*
- [verified-against-code] 交付脚本默认不自动备份 config（现场人员手工备份）；自动备份必须显式 `--backup`
  （prepare-onsite.sh:379,598）—— *Enforced by: 人工评审*
