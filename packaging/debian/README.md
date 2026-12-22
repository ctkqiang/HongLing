# Debian / Ubuntu 软件包说明

`build.sh` 在 Debian 或 Ubuntu 主机（或同发行版容器）中构建一个架构无关（`all`）的 `.deb`：

```bash
bash packaging/debian/build.sh
sudo apt install ./dist/hongling_0.2.0_all.deb
hongling init
hongling tui
```

- 运行时依赖：`ruby (>= 3.2)` 与 `ruby-bundler`。
- 运行时 gem（sqlite3、csv、socksify、tty-reader、tty-screen、tty-cursor 及其传递依赖）会安装到 `/usr/lib/hongling/vendor/bundle`，不污染系统 gem 目录。
- 因为 `sqlite3` 含原生扩展，请在目标发行版与目标 Ruby 版本上构建，而不是跨发行版复用 `.deb`。
- GitHub Release 工作流会在 `ubuntu-latest` 上自动执行该脚本并把 `.deb` 附带到 Release。
