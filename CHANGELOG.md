# 更新日志（Go 实现）

版本号以根目录 `VERSION` 为准；本文件自 1.1.1 起记录，不补记更早的历史。

## 1.1.1 — 2026-12-09

### 修复

- `require.exist` / `require.non-exist` 的**纯标签**逻辑路径不再只看首个同名子节点：
  `ResolveLogical` 的逐层查找改为在同名兄弟实例间回溯，取首条**完整命中**（`internal/config/config.go`）。
  - 修复 `<Platform><ChC><Data1/></ChC><ChC><Data2/></ChC></Platform>` 这类“同名兄弟各带不同子节点”
    的结构里 `/IO/Platform/ChC/Data2` 找不到的问题（原先被第一个 `ChC` 挡住整条路径）。
  - master 正文兜底（片段之外的节点）同样按此口径。
  - 标签段仍只匹配结构的一层（不深入子孙），也不会跨实例拼接剩余路径；已标记删除的节点与实体引用
    仍不算命中。含 `{Class}` 段的路径本就收集全部候选，行为不变。
  - 口径变化：`exist` 与 `non-exist` 共用同一套解析，此前因漏判而“通过”的 `non-exist` 守卫，
    现在会正确判为“已存在”并跳过该实例。

### 测试

- `internal/config/require_path_test.go` 新增 `TestResolveRequirePathSameTagSiblings`。
- `internal/feature/require_test.go` 新增 `TestRequireSameTagSiblings`。
