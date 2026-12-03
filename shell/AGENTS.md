# shell/ — bash+awk 补丁库的操作约束

Go 主线（仓库根）与这里是两套独立实现，约束不同。整体说明见 [README.md](README.md)，
原语细节以 [acu.sh](acu.sh) 文件头注释为准。

## 兼容性硬约束

- 只用 bash + awk（+ grep/sed/find/sort 等基础工具），不依赖 Go/Python/联网；必须兼容
  CentOS 6 自带的 bash 4.1 与 gawk 3.1，不得使用更高版本才有的特性
  （现有代码已规避，新代码同样规避）。

## 运行模型

- `source shell/acu.sh` 后使用 `acu` 命令；配置根目录 `ACU_CONFIG`（默认 `config`），
  `ACU_MODE=plan|apply`（默认 plan 只打印不改盘），`ACU_DIFF=1` 额外打印 unified diff
  （acu.sh:6-8）。查询命令只读、结果写 stdout；编辑命令把修改后的内容写 stdout，
  落盘与否由 ACU_MODE 与调用方决定。
- 编辑命令退出码契约：0=有改动，1=无改动（幂等 no-op），2=出错；stderr 输出
  `+`/`-`/`!` 日志（acu.sh:22-31）。幂等语义与 Go 主线一致：已达目标即 no-op。
- 腔室清单来自 `Control/Control_config.xml` 正文实际引用的 `&Ctrl_...;`（被注释的引用
  不算），与 Go 端 `config.FragmentFiles` 口径一致（shell/README.md:57-59）。

## 测试

- `bash shell/test.sh`：夹具全部在 mktemp 临时目录构造，不依赖仓库 config/（test.sh:2-3）。
  改 acu.sh / acu.awk 必须先跑通自测；新能力先加用例。
