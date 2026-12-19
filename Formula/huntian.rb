# frozen_string_literal: true

# HunTian（混天绫）Homebrew 公式模板。
# 发布新版本时由 .github/workflows/release.yml 自动把 sha256 替换为 v<version> 源码包的校验和；
# 在仓库发布首个 tag 之前，可以运行 `make build && make install-gem` 或参考 README 从源码安装。
class Huntian < Formula
  desc "Passive OSINT investigation pipeline with bilingual CLI and TUI"
  homepage "https://github.com/ctkqiang/HongLing"
  url "https://github.com/ctkqiang/HongLing/archive/refs/tags/v0.1.0.tar.gz"
  sha256 "REPLACE_WITH_RELEASE_TARBALL_SHA256"
  license "MIT"

  depends_on "ruby"

  def install
    ENV["GEM_HOME"] = libexec
    system "gem", "build", "huntian.gemspec"
    system "gem", "install", "huntian-#{version}.gem", "--no-document", "--install-dir", libexec
    bin.install Dir[libexec/"bin/huntian"]
    bin.env_script_all_files(libexec/"bin", GEM_HOME: ENV["GEM_HOME"])
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/huntian --version")
    assert_match "HunTian", shell_output("#{bin}/huntian --lang en catalog list --json")
  end
end
