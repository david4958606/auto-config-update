# docs/TESTING.md — 测试策略

## 套件与命令

`make test` 一次跑全部（Makefile 新增目标）；各项也可单独跑：

| 套件 | 命令 | 内容 |
|---|---|---|
| Go 单测 | `make test-go`（= `go test ./...`） | main + internal/ 全部包（33 个 *_test.go） |
| shell 自测 | `make test-shell`（= `bash shell/test.sh`） | acu.sh/acu.awk 通用能力断言（当前 106 项），不绑定具体 features 文件 |
| Python 端到端 | `make test-python` 的一部分 | `test_run_features.py`（run.sh 选单）、`test_prepare_onsite.py`（一键脚本），用替身二进制，不碰真实配置 |
| Python 单测 | `make test-python` 的一部分 | `tools/test_export_interlocks.py`、`tools/test_export_io_aliases.py` |

`make check` = `make lint`（gofmt 检查 + go vet）+ `make test`，是提交前的聚合闸门。

## 夹具规范（硬规则）

测试**不得**依赖仓库根目录的 `config/` 与 `features/`——现场夹具不入库、且内容随时在变
（[INVARIANTS.md](../INVARIANTS.md) 测试节；决策记录见 [DECISIONS.md §7](DECISIONS.md)）。
夹具一律在临时目录构造：

- Go：`t.TempDir()` 下构造最小 config/
  - `writeChamberConfig` / `chamberSpec`：按腔室声明生成 Control_config.xml + 片段（internal/engine/engine_test.go:26）
  - `degasConfig`：占位符/include-entity 类用例的单腔室夹具（internal/engine/engine_test.go:58）
  - `writeFixture`：任意内容小文件（internal/xmldoc/xmldoc_test.go:50）
- shell：mktemp 临时目录（shell/test.sh:25 起 `build_config`）
- Python：替身 `auto-config-update-32` 脚本（test_prepare_onsite.py:20）+ 临时目录功能包

不要通过跳过或删除测试掩盖夹具缺失；新用例从上述夹具函数起步。

## 覆盖重点

功能改动时优先保证这些维度有用例（源自项目指引与既有测试分布）：

- **幂等**：重复执行 no-op，不重复插入
- **跨步骤可见性**：同组后一步能用前一步的改动（虚拟字节状态）
- **实体保留**：`&Simulated_*;` 声明不展开、回写逐字保留
- **字节偏移与写盘正确性**：只动目标区间，缩进/换行/属性顺序不变
- **筛选与多实例匹配**：where/tag-glob/attr、leaf fan-out
- **Setup 参数序列校验**：Param/Value 下标一一对应（setupcheck）

## 覆盖率

未设定数字门槛（[INVARIANTS.md](../INVARIANTS.md) 无此约束）；以 `make check` 全绿 + 上述维度有用例为准。
