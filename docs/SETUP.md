# docs/SETUP.md — 本地开发环境搭建

## 前置条件

| 依赖            | 要求                                                                                                                | 用途                                    |
| --------------- | ------------------------------------------------------------------------------------------------------------------- | --------------------------------------- |
| Go 工具链       | **1.23.x 本身**（`go env GOVERSION` 确认；1.24+ 不能用于现场目标，见 [INVARIANTS.md](../INVARIANTS.md) 构建与发布） | 构建、Go 测试                           |
| Python 3        | 仅标准库                                                                                                            | 根目录端到端测试、tools/ 导出器及其单测 |
| Bash + GNU 工具 | bash 4.1+（shell 代码本身须兼容 CentOS 6 的 bash 4.1/gawk 3.1）                                                     | shell/ 自测                             |

无需外网：依赖已 vendor，构建带 `CGO_ENABLED=0 GOFLAGS=-mod=vendor GOPROXY=off`（Makefile:29）。

## 仓库不含的内容

- `features/`（现场功能定义）与 `config/`（现场设备配置）均不入库（.gitignore:33,53），由交付方单独提供。开发/测试不需要它们——测试夹具在临时目录构造（见 [TESTING.md](TESTING.md)）。
- 构建产物（`auto-config-update*`、`*.tar.gz`）同样不入库。

## 首次构建

```bash
make amd64   # 本机自测二进制 -> auto-config-update
make i386    # 交叉编译现场目标(CentOS6/内核2.6.32/i686) -> auto-config-update-32
make win64   # Windows/amd64 -> auto-config-update.exe（按需）
```

工具链版本不对时 `make check-go` 只打印警告不拦截（Makefile:39-44），出包前自行确认 `go env GOVERSION`。

## 运行验证

```bash
./auto-config-update version          # 打印程序版本（编译期嵌入自 VERSION）和默认配置目录
```

日常用法（plan/apply/check/switch、现场脚本、Feature 编写）见 [README](../README.md)——本文件不重复运行手册。

## 版本号与更新日志

Go 与 Shell 是两套独立实现，**版本号分别维护，不必保持一致**。

- **Shell**：以后每次修改 [acu.sh](../shell/acu.sh)，都必须在 `shell/CHANGELOG.md`
  记录本次变更，并同步递增 [acu.sh](../shell/acu.sh#L3) 注释头中的 `VERSION` 版本号
  （格式为 `# VERSION = x.y.z`，不是 Shell 变量）。
- **Go**：以后每次修改 Go 实现，都必须在根目录 `CHANGELOG.md` 记录本次变更，
  并同步递增根目录 [VERSION](../VERSION) 中的版本号；不要等到出包时才补记或更新。
- 更新日志按各自版本记录日期、变更摘要；日志中的版本号须与对应实现的版本号一致。
  对应日志文件尚不存在时，在首次记录变更时创建，不编造历史记录。
- 只修改其中一套实现时，无需为了对齐而调整另一套的版本号；两套都修改时，分别记录日志、
  更新各自版本号。程序版本与功能 YAML 内的 `version` 仍分开管理。

## 发布 Go 新版本

1. 准备交付内容：`features/` 不在仓库内（.gitignore 忽略），出包前须把现场功能定义放入
   仓库根目录的 `features/`（`make tar` 会直接打包它，缺失会报错）。
2. 核对根目录 `CHANGELOG.md` 已记录本次 Go 变更，且版本号与 [VERSION](../VERSION) 一致（如 `1.1.1`）。
3. 重新构建（版本经 `go:embed` 进入二进制，[version.go](../version.go)；tar 包名自动带版本）。
4. `make tar` 出包属于交付动作，须人工确认执行（[AGENTS.md](../AGENTS.md) 授权边界）。

## 常用校验

环境就绪后用 `make test` / `make lint` / `make check` 校验——命令明细与测试策略见 [TESTING.md](TESTING.md)；硬约束清单见 [INVARIANTS.md](../INVARIANTS.md)。
