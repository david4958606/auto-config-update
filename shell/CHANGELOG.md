# shell/ 更新日志（acu.sh / acu.awk）

版本号以 acu.sh 文件头的 `# VERSION = x.y.z` 为准；本文件自 0.2.0 起记录，不补记更早的历史。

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
