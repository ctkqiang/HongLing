# 预编译二进制打包说明

HongLing（红绫）使用 [Tebako](https://tebako.org/) 打包为**单文件自包含可执行程序**：每个二进制内嵌 Ruby 3.3.14 运行时、SQLite 驱动、TTY 依赖、电话号码离线数据与 OSINT Framework 快照，用户无需安装 Ruby 或 Bundler 即可运行 CLI / TUI / MCP。

## 发布目标

| 目标标签 | 资产文件名 | Runner / 平台 |
| --- | --- | --- |
| `linux-x86_64` | `hongling-<version>-linux-x86_64` | Ubuntu 24.04 x64（GitLab 共享 Runner 也会原生构建） |
| `linux-arm64` | `hongling-<version>-linux-arm64` | Ubuntu 24.04 ARM64 |
| `macos-x86_64` | `hongling-<version>-macos-x86_64` | macOS 15 Intel |
| `macos-arm64` | `hongling-<version>-macos-arm64` | macOS 15 Apple Silicon |
| `windows-x86_64` | `hongling-<version>-windows-x86_64.exe` | Windows Server 2022/2025 x64 |

Linux 资产链接 glibc 运行时；如果目标机器使用 musl（例如 Alpine），请使用 RubyGems/源码安装，或在本地用 Tebako 的 musl 目标重新打包。

## 本地打包

前置条件：

- 安装 Tebako v2 CLI：`brew install tamatebako/tap/tebako` 或 `curl -fsSL https://tebako.org/install.sh | sh`
- 在目标操作系统/架构的机器上执行（`tebako press` 为宿主平台生成二进制）

```bash
# 例如在 macOS Apple Silicon 上
bash packaging/binary/build.sh --target macos-arm64 --output-dir dist/binaries

# 运行冒烟测试（版本、帮助、离线 phone_metadata 扫描与 JSON 导出）
bash packaging/binary/smoke.sh dist/binaries/hongling-0.2.0-macos-arm64
```

`build.sh` 会创建一个临时镜像目录，只复制 `packaging/binary/Gemfile`（显式运行时依赖）、`packaging/binary/entry.rb`、`lib/`、`data/`、`configs/` 与说明/许可文件，然后执行：

```bash
tebako press -r <stage> -e entry.rb -o dist/binaries/hongling-<version>-<target> \
  -R 3.3.14 -m self-contained --quiet-notices
```

- `-m self-contained`：把 Ruby 运行时与 gem 一起嵌入单文件，首次运行无需联网下载运行时。
- `--quiet-notices`：关闭运行时的 “runtime cached / unsigned package” 提示，避免污染 CLI 的 JSON/管道输出。
- 二进制目前未做 Tebako OpenPGP 签名，但发布时会附带 `SHA256SUMS` 校验和；如需签名发布可配置 `tebako press --sign` 并把公钥放入仓库/发布页。
- **Linux 与 SQLite**：Tebako v2 的 `libtfs-preload` 在 Linux 上会把 `fcntl` 的指针参数截断为 32 位，导致 SQLite 的 POSIX 文件锁与 WAL 初始化报 `disk I/O error`。HongLing 的数据库层会自动回退到 SQLite 的 `unix-dotfile` VFS（使用 `.lock` 文件互斥、关闭 WAL，改回 rollback journal），建表、读写、完整性与多进程互斥仍正常工作，冒烟测试也会在 Linux 二进制里实际执行一次离线扫描验证这条回退路径。若把原先由源码安装创建的 WAL 模式数据库迁给 Linux 二进制使用，请先用源码版或 `sqlite3` 执行 `PRAGMA journal_mode=DELETE;`（关闭 WAL）再运行二进制。macOS 与 Windows 不受该问题影响，继续使用默认 VFS 与 WAL。

## 发布流程

- **GitHub Actions**（`.github/workflows/release.yml`）：推送 `v*` 标签后，`binaries` 矩阵在五个平台的 Runner 上分别构建自包含二进制并执行冒烟测试，`release` 作业汇总 gem、`.deb`、五个平台的二进制与 `SHA256SUMS`，上传到 GitHub Release。
- **Gitee Release**（`.github/workflows/release.yml`、`.github/workflows/gitee-sync.yml`、`.workflow/release.yml` 与 `packaging/gitee/`）：GitHub Release 完成后由 `gitee` 作业（配置 `GITEE_TOKEN` 时）把资产同步到 Gitee 发行版，`gitlab` 作业（配置 `GITLAB_TOKEN` 时）推送标签并触发 GitLab Release 流水线；也可用 `Sync Releases (GitLab & Gitee)` 手动回填或通过 Gitee Go 原生流水线发布；受 Gitee 单附件 100MB 限制，五个平台二进制统一 gzip 压缩为 `hongling-<target>.gz`，gem/deb 为 `hongling.gem`/`hongling.deb` 并生成对应 `SHA256SUMS`。详见 [`packaging/gitee/README.md`](../gitee/README.md)。
- **GitLab CI/CD**（`.gitlab-ci.yml`）：推送 `v*` 标签后，`build:binary:linux-x86_64` 在共享 Linux Runner 上用 Tebako 原生构建 Linux x86_64 二进制；`release:gitlab` 作业汇总本地构建的 gem、`.deb`、Linux 二进制，并从**同一标签的 GitHub Release** 下载其余四个平台二进制（GitLab.com 共享 Runner 不提供 macOS/Windows/ARM64 原生环境），生成 `SHA256SUMS`，上传到 GitLab Generic Package Registry 并创建附带全部资产的 GitLab Release。上传前会用 `HEAD` 检查 Generic Package 中是否已存在同名文件，存在则跳过，因此失败重试不会产生重复文件；GitLab Release 通过 Releases REST API（`JOB-TOKEN: $CI_JOB_TOKEN`）直接创建，不依赖 Runner 镜像中的 `release-cli` 或 `glab`。
- GitLab 发布前需要把同一个 `v*` 标签也推送到 GitHub，并等待 GitHub Release 上传完 macOS/ARM64/Windows 资产（GitLab 作业最多等待 15 分钟）；如需改变 GitHub 仓库位置，在 GitLab CI 变量中覆盖 `GITHUB_RELEASE_REPO`（默认 `ctkqiang/HongLing`）。
- 标签必须与 `lib/hongling/version.rb` 中的版本号一致（`v0.2.0` ↔ `0.2.0`）；两个平台的 release 作业都会先校验，不一致时直接失败，避免生成错版本资产。
- GitLab Release 资产链接指向 GitLab Generic Package Registry（`packages/generic/hongling/<tag>/...`）；如需在私有 GitLab 项目中下载，需要具备项目读取权限。

## 校验发布文件

```bash
# GitHub Release 下载后
sha256sum -c SHA256SUMS

# macOS
shasum -a 256 -c SHA256SUMS
```
