# frozen_string_literal: true

# HongLing（红绫）Homebrew 公式模板。
# 发布新版本时由 .github/workflows/release.yml 自动把 sha256 替换为 v<version> 源码包的校验和；
# 在仓库发布首个 tag 之前，可以运行 `make build && make install-gem` 或参考 README 从源码安装。
class Hongling < Formula
  desc "Passive OSINT investigation pipeline with bilingual CLI and TUI"
  homepage "https://github.com/ctkqiang/HongLing"
  url "https://github.com/ctkqiang/HongLing/archive/refs/tags/v0.2.0.tar.gz"
  sha256 "5dd5c5904c9e2561f0fe25c4a11914c0ba18e129f8d7d112877d5b70526a035a"
  license "MIT"

  depends_on "ruby"

  def install
    ENV["GEM_HOME"] = libexec
    system "gem", "build", "hongling.gemspec"
    system "gem", "install", "hongling-#{version}.gem", "--no-document", "--install-dir", libexec
    bin.install Dir[libexec/"bin/hongling"]
    bin.env_script_all_files(libexec/"bin", GEM_HOME: ENV["GEM_HOME"])
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/hongling --version")
    assert_match "HongLing", shell_output("#{bin}/hongling --lang en catalog list --json")
  end
end
