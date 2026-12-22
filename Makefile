# HongLing（红绫）开发入口。每个目标都会先打印要执行的完整命令，方便直接复制到终端运行。

.DEFAULT_GOAL := help
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

RUBY   ?= ruby
BUNDLE ?= bundle
GEM    ?= gem
GEMSPEC := hongling.gemspec
ARGS   ?= --help
TEST_ARGS ?= -v
RUN    := $(BUNDLE) exec $(RUBY) -Ilib exe/hongling

COLOR := $(shell [ -t 2 ] && [ -z "$${NO_COLOR:-}" ] && printf 'yes')
ifneq ($(COLOR),)
C_BOLD := \033[1m
C_DIM := \033[2m
C_GREEN := \033[32m
C_CYAN := \033[36m
C_RED := \033[31m
C_YELLOW := \033[33m
C_MAGENTA := \033[35m
C_OFF := \033[0m
else
C_BOLD :=
C_DIM :=
C_GREEN :=
C_CYAN :=
C_RED :=
C_YELLOW :=
C_MAGENTA :=
C_OFF :=
endif

define banner
printf '%b\n' '$(C_MAGENTA)==>$(C_OFF) $(C_BOLD)$(1)$(C_OFF)'
endef

define exec
printf '%b\n' '    $(C_DIM)$$ $(C_CYAN)$(1)$(C_OFF)'; $(1)
endef

help: ## 显示本帮助（默认目标）。
	@printf '%b\n' '$(C_BOLD)$(C_CYAN)make — HongLing 红绫$(C_OFF) $(C_DIM)· 被动式 OSINT 调查与关联终端 (Ruby)$(C_OFF)'
	@printf '%b\n' '$(C_DIM)────────────────────────────────────────────────────────────$(C_OFF)'
	@grep -E '^[A-Za-z0-9_-]+:.*## ' $(MAKEFILE_LIST) | while IFS= read -r line; do \
	  printf '  $(C_CYAN)%-16s$(C_OFF) %s\n' "$${line%%:*}" "$${line#*## }"; \
	done
	@printf '\n%b\n' '$(C_YELLOW)常用变量$(C_OFF)  $(C_GREEN)ARGS$(C_OFF)="scan --username blue"  $(C_GREEN)FILE$(C_OFF)=test/cli_test.rb  $(C_GREEN)TEST_ARGS$(C_OFF)="-v"  $(C_GREEN)COLOR$(C_OFF)=1'

.PHONY: help setup hooks test test-file run scan tui build install install-gem lint preview smoke check clean

setup: hooks ## 安装 Ruby 依赖并启用仓库内置 Git hooks。
	@$(call banner,安装 Ruby 依赖)
	@$(call exec,$(BUNDLE) install)

hooks: ## 启用仓库内置 Git hooks（pre-commit / pre-push）。
	@$(call banner,启用 Git hooks)
	@$(call exec,bash tools/install_git_hooks.sh)

test: ## 运行完整 Minitest 详细单元测试（逐条输出用例名与耗时；QUIET=1 可切换紧凑点号）。
	@$(call banner,运行完整单元测试（离线 · 详细输出）)
	@$(call exec,$(if $(QUIET),QUIET="$(QUIET)" ,)$(BUNDLE) exec rake test)

test-file: ## 运行单个测试文件（默认详细输出）：make test-file FILE=test/cli_test.rb
	@test -n "$(FILE)" || { printf '%b\n' '$(C_RED)用法：make test-file FILE=test/<name>_test.rb$(C_OFF)' >&2; exit 2; }
	@$(call banner,运行单个测试文件 $(FILE))
	@$(call exec,$(BUNDLE) exec $(RUBY) -Ilib -Itest $(FILE) $(TEST_ARGS))

run: ## 从源码运行 CLI：make run ARGS="scan --username blue --help"
	@$(call banner,从源码运行 hongling $(ARGS))
	@$(call exec,$(RUN) $(ARGS))

scan: ## 运行一次离线示例扫描：make scan ARGS="--username blue ..."
	@$(call banner,运行 hongling scan $(ARGS))
	@$(call exec,$(RUN) $(ARGS))

tui: ## 启动全屏 TUI 控制台（需要真实终端）。
	@$(call banner,启动全屏 TUI)
	@$(call exec,$(RUN) tui)

build: ## 构建 gem：hongling-<version>.gem。
	@$(call banner,构建 gem)
	@$(call exec,$(GEM) build $(GEMSPEC))

install: ## 构建并安装 gem 到当前 Ruby 环境（之后可直接运行 hongling）。
	@$(call banner,构建并安装 gem)
	@$(call exec,$(BUNDLE) exec rake install)

install-gem: install ## 兼容旧入口：等价于 make install。

lint: ## 对所有 Ruby 文件执行语法检查（ruby -c）。
	@$(call banner,检查 Ruby 语法)
	@status=0; count=0; \
	for f in $$(find lib exe tools test -name '*.rb' -print | sort); do \
	  count=$$((count + 1)); \
	  $(RUBY) -c "$$f" >/dev/null || status=1; \
	done; \
	if [ $$status -eq 0 ]; then printf '%b\n' '$(C_GREEN)✔ '$$count' 个 Ruby 文件语法正确$(C_OFF)'; else exit 1; fi

preview: ## 重新生成 README 与文档站使用的 Carbon 风格 TUI / CLI 截图（需要 Chrome/Chromium）。
	@$(call banner,渲染 TUI 与 CLI 截图到 docs/assets)
	@$(call exec,$(BUNDLE) exec $(RUBY) -Ilib tools/tui_preview.rb tmp/tui-frames)
	@$(call exec,$(BUNDLE) exec $(RUBY) -Ilib tools/cli_preview.rb tmp/cli-frames)
	@$(call exec,python3 tools/carbon_render.py tmp/tui-frames docs/assets)
	@$(call exec,python3 tools/carbon_render.py tmp/cli-frames docs/assets)

smoke: ## 运行离线 CLI 冒烟检查（帮助、版本、站点清单、环境自检）。
	@$(call banner,离线 CLI 冒烟检查)
	@$(call exec,$(RUN) --lang en --version)
	@$(call exec,$(RUN) --lang en --no-color sites --limit 3)
	@$(call exec,$(RUN) --lang en --no-color doctor)

check: lint test build ## 提交前检查：语法 + 测试 + gem 构建。

clean: ## 清理构建产物与临时截图帧。
	@$(call banner,清理构建产物)
	@$(call exec,rm -rf *.gem tmp pkg coverage .yardoc)
