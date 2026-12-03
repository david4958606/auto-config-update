# Makefile —— 出包脚本(部署约束见 CLAUDE.md)。产出 CentOS6/内核2.6.32 可跑的【单个静态二进制】。
# Agents: 构建与校验只运行 make help 列出的目标；AGENTS.md「默认授权」清单中的命令除外。
#
#   make            交叉编译 + 本机构建全部目标 (等价旧 build.sh all)
#   make amd64      amd64 二进制(自测用)
#   make i386       交叉编译 linux/386 静态
#   make win64      交叉编译 windows/amd64 exe
#   make tar        打包 tar.gz
#   make clean      清理构建产物
#
# 约束：工具链必须是 Go 1.23.x(1.24+ 的 runtime 要内核 3.2)。CGO_ENABLED=0 → 纯静态、
# 无需 gcc/glibc。依赖已 vendor 进仓库，可离线构建(GOPROXY=off)。

OUT     	:= auto-config-update
OUT32   	:= auto-config-update-32
OUTWIN  	:= auto-config-update.exe
TAR_TARGETS := $(OUT) $(OUT32) $(OUTWIN) features
TAR_TARGETS += doc
TAR_TARGETS += README.md
TAR_TARGETS += run.sh
TAR_TARGETS += prepare-onsite.sh
# 工程师用 prepare-onsite.sh 生成的一键脚本（updateConfig-*.sh，如存在）一并打包。
TAR_TARGETS += $(wildcard updateConfig-*.sh)
VERSION := $(shell cat VERSION)
TAR_NAME := auto-config-update-$(VERSION)-$(shell date +%Y%m%d-%H%M%S).tar.gz
LDFLAGS := -s -w

# 离线 + 静态 构建环境。
BUILD_ENV := CGO_ENABLED=0 GOFLAGS=-mod=vendor GOPROXY=off
GO_BUILD  := go build -trimpath -ldflags="$(LDFLAGS)"

DATE := $(shell date +%Y%m%d-%H%M%S)

.PHONY: all amd64 i386 win64 tar clean check-go test test-go test-shell test-python fmt lint check help

all: amd64 i386 win64

# 校验工具链主版本为 1.23.x。
check-go:
	@ver=$$(go env GOVERSION 2>/dev/null || echo unknown); \
	case "$$ver" in \
	  go1.23.*) : ;; \
	  *) echo "警告: 当前工具链 $$ver 非 go1.23.x —— 目标机 CentOS6/内核2.6.32 要求 go1.23.x" >&2 ;; \
	esac

amd64: check-go
	@echo "构建 amd64 -> $(OUT)"
	$(BUILD_ENV) GOOS=linux GOARCH=amd64 $(GO_BUILD) -o "$(OUT)" .
	@echo "----"
	@file "$(OUT)" || true

i386: check-go
	@echo "交叉编译 linux/386 静态 -> $(OUT32)"
	$(BUILD_ENV) GOOS=linux GOARCH=386 $(GO_BUILD) -o "$(OUT32)" .
	@echo "----"
	@file "$(OUT32)" || true

win64: check-go
	@echo "交叉编译 windows/amd64 -> $(OUTWIN)"
	$(BUILD_ENV) GOOS=windows GOARCH=amd64 $(GO_BUILD) -o "$(OUTWIN)" .
	@echo "----"
	@file "$(OUTWIN)" || true

tar: all
	@echo "打包 tar.gz -> $(TAR_NAME)"
	tar -czf "$(TAR_NAME)" $(TAR_TARGETS)
	@echo "----"
	@ls -lh "$(TAR_NAME)" || true

clean:
	@echo "清理构建产物"
	rm -f "$(OUT)" "$(OUT32)" "$(OUTWIN)" auto-config-update-*.tar.gz

# ── 校验(agents 入口：make check) ──────────────────────────────
test-go:
	$(BUILD_ENV) go test ./...

test-shell:
	bash shell/test.sh

test-python:
	python3 test_run_features.py
	python3 test_prepare_onsite.py
	python3 tools/test_export_interlocks.py
	python3 tools/test_export_io_aliases.py

test: test-go test-shell test-python

fmt:
	$(BUILD_ENV) go fmt ./...

lint:
	@unformatted=$$(find . -name '*.go' -not -path './vendor/*' -print0 \
	  | xargs -0 -r gofmt -l); \
	if [ -n "$$unformatted" ]; then \
	  echo "需要 gofmt 的文件:"; echo "$$unformatted"; exit 1; \
	fi
	$(BUILD_ENV) go vet ./...

check: lint test

help:
	@echo '可用目标:'
	@echo '  make            交叉编译 + 本机构建全部目标'
	@echo '  make amd64      amd64 二进制(自测用)'
	@echo '  make i386       Linux/386 现场二进制'
	@echo '  make win64      Windows/amd64 二进制'
	@echo '  make tar        打包 tar.gz(交付动作,须人工确认)'
	@echo '  make clean      清理构建产物'
	@echo '  make test       全部测试(Go + shell + Python)'
	@echo '  make test-go    Go 单元测试'
	@echo '  make test-shell shell/ 自测'
	@echo '  make test-python Python 测试(端到端 + tools 单测)'
	@echo '  make fmt        gofmt 格式化'
	@echo '  make lint       gofmt 检查 + go vet'
	@echo '  make check      lint + test 聚合校验'
	@echo '  make check-go   工具链版本检查(非 1.23.x 仅警告)'
	@echo ''
	@echo 'Agents: 构建与校验只运行此处列出的目标（AGENTS.md 默认授权清单中的命令除外）。'
