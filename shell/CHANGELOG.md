# shell/ 更新日志（acu.sh / acu.awk）

版本号以 acu.sh 文件头的 `# VERSION = x.y.z` 为准；本文件自 0.2.0 起记录，不补记更早的历史。

## 0.3.0 — 2026-12-09

### 新增

- `acu add-setup FILE [SELECTOR] PARAM [VALUE] [key=value...] [before=NAME|after=NAME]`：向 Setup 成对追加
  `<Param name=.../>` 与其首个 `<Option>` 里的 `<Value paramName=...>VALUE</Value>`。
  - 两侧各自按 `name` / `paramName` 判重，**只补缺失的一侧**；二次执行零字节改动（rc=1）。
  - 默认各自落到序列末尾（Param 在首个 `<Option>` 之前、Value 在 `</Option>` 之前）；`before`/`after`
    按基准参数名同步定位两侧（before 优先），基准在某侧找不到时退化为末尾并 `!` 告警。
  - `<Param>` 属性按设备 Setup 的规范顺序输出（`dataObject → type → min → max → maxLength →
    `descriptorList → units → accuracy → default`），规范外的属性按书写顺序追加；值做 XML 转义；
    `VALUE` 省略或空串渲染成成对空标签 `<Value paramName="X"></Value>`。
  - 找不到 `<Option>` 时只追加 `<Param>` 并 `!` 告警；anchor 下有多个 `<Option>`、或选择器命中多个 anchor
    时整体拒绝（rc=2、不写盘）——Go 只改首个 `<Option>`，会让 Param/Value 按下标错位。
- `acu remove-setup FILE [SELECTOR] PARAM`：成对删除 anchor 下所有 `<Param name=X>` 与其首个 `<Option>` 下
  所有 `<Value paramName=X>`；两侧各自独立匹配（有几处删几处），都不存在 → no-op（rc=1）；多 `<Option>` 拒绝。
- `acu check-setup FILE` / `acu check-setup-config`：Setup 的 `<Param name>` 与 `<Option>/<Value paramName>`
  按下标一一同名校验，口径与 Go `internal/setupcheck` 一致（`count` / `orphan-param` / `orphan-value` /
  `duplicate-param` / `duplicate-value` / `index` / `attr-name` / `attr-missing`，全部按 error 计）；
  退出码 `0`=通过 `1`=发现问题 `2`=出错。

### 变更

- **编辑期错误闸门**：`finish()` 现在在任何 `parseerror` 之后拒绝输出并以 `rc=2` 结束，不再把“部分结果”
  当成成功写盘（此前只有 `add-io` 单独做了这件事）。
- **`element_only()` 收紧**：按行内 `<` 的个数判定元素是否独占一行。此前同一行写多个自闭合标签
  （如 `<A/><B/>`）时 `<A/>` 会被判为“独占”，`del-node` / `add-*` 可能误伤同行邻居；现在一律判为不独占并拒绝。
- **`scan()` 跳过处理指令与 DOCTYPE**：`<?xml ... ?>` 与 `<!DOCTYPE ... [ ... ]>`（可跨行，按引号与方括号
  深度定位结束）整段跳过、不建树，未闭合会明确报错。此前带 XML 声明 / DOCTYPE 的文件（现场 Setup 文件常见）
  会被判成“开标签跨行”而拒绝一切编辑。
- 元素表新增原始属性串 `at[]`，供 Setup 原语按 `name` / `paramName` 判重，以及校验器识别大小写写错
  （`paramname` / `Name`）与属性缺失。
- `shell/test.sh` 新增 110 项用例（编辑期闸门、check-setup 八类问题与批量校验、add-setup 全部定位与拒绝
  路径、remove-setup、XML 声明 / DOCTYPE），自测共 269 项。

### 验证

- 与 Go 二进制（`make amd64`）在 13 个临时夹具场景上做 `apply` 逐字节差分：基础追加、`before`、`after`、
  只缺 Param、只缺 Value、无 `<Option>`、空 value、attrs 覆盖与规范外属性顺序、文本/属性转义、基准缺失退化、
  带 XML 声明与 DOCTYPE、CRLF —— 全部逐字节一致。
- 校验器输出与 Go `check`（`setupcheck`）在 7 个夹具上逐条一致（含 35 条问题的“已列出前 10 处”截断）。
- 未在 bash 4.1 / gawk 3.1 上实跑；新增代码未使用 gawk 扩展（无 `asort`、三参 `match`、`length(array)`）。
- shell 无 apply 期自检闸门（Go 的 `apply` 写盘后会跑 `setupcheck` 并以非零退出码拦截），需调用方在 apply
  之后显式执行 `acu check-setup-config`。
## 0.2.0 — 2026-12-04

### 新增

- `acu add-io FILE SELECTOR NAME [ATTRS] [TAG=VALUE...] [&ENTITY;...]`：在 anchor 下幂等新增 IO 点位
  （按点位名判重，只看 anchor 的直接子节点），开标签不注入 `type="data"`。
  - 子元素按传入顺序逐行渲染，空值写成对空标签 `<TAG></TAG>`，文本做 XML 转义。
  - `Bd=auto`：沿用 anchor 下已有 IO 点位的 `<Bd>`（直接子节点里首个非空），否则按腔室号推断
    （文件根标签末尾数字 `ChN` → `N*100`），都推不出时渲染 `<Bd></Bd>`；多个 anchor 各自推断。
  - 尾随 `&NAME;` / `&NAME` 渲染成点位内最后一个子节点（对应 Go 的 `include-entity`，不做 glob 解析）。
  - 拒绝的输入一律 rc=2 且不写盘：点位名 / 子元素标签 / 实体名含非 XML Name 字符；`ATTRS` 不是
    `name="value"` 赋值或值内含裸 `<`、`>`、换行；anchor 无匹配；多个命中里任一 anchor 形态
    不支持（如与其它内容同行）时整体拒绝，不输出部分结果，也不先打印 `+` 行。
  - 未实现：Go 的 `before`/`after` 相对定位（总是追加到 anchor 末尾）。

### 变更

- `acu.awk` 把 `add-data` 的块渲染与插入抽成共用的 `inject_point_block` / `insert_point_block`，
  `add-data` 行为保持不变（`Bd=auto` 仍按字面量、不识别 `&ENTITY;` 条目），自测已加回归用例。
- `shell/test.sh` 新增 add-io 用例（幂等、plan 不写盘、自闭合 anchor、多 anchor 各自推断、CRLF、
  末行无换行、各类非法输入、部分出错整体拒绝）与 add-data 回归用例。
