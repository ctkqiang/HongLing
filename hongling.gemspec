# frozen_string_literal: true

require_relative "lib/hongling/version"

Gem::Specification.new do |spec|
  spec.name = "hongling"
  spec.version = HongLing::VERSION
  spec.authors = ["哪吒网络安全的钟智强"]
  spec.email = ["johnmelodymel@qq.com"]

  spec.summary = "Passive OSINT investigation pipeline with bilingual CLI and TUI"
  spec.description = "HongLing (红绫) is a strictly passive OSINT investigation pipeline. " \
                     "It combines an OSINT Framework catalog, a Sherlock-compatible username checker, " \
                     "dedicated Chinese social platform handlers, SQLite provenance, correlation graphs, " \
                     "run-to-run diffing, and a bilingual English/Chinese terminal interface."
  spec.homepage = "https://github.com/ctkqiang/HongLing"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2.0"

  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  gemspec = File.basename(__FILE__)
  tracked = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL, &:read).split("\x0")
  # 发布压缩包或直接从源码目录构建时没有 .git 索引，此时退回文件系统扫描，
  # 保证 `gem build` 在 GitHub Release 源码包与 Homebrew 公式中同样可用。
  if tracked.empty?
    tracked = Dir.glob("{exe,lib,data,configs,bin}/**/*", File::FNM_DOTMATCH, base: __dir__)
                 .select { |file| File.file?(File.join(__dir__, file)) }
    tracked += %w[LICENSE.txt README.md README_EN.md CHANGELOG.md CODE_OF_CONDUCT.md]
  end
  spec.files = tracked.reject do |file|
    file == gemspec ||
      file.start_with?(*%w[bin/ test/ spec/ features/ .github/ packaging/ tools/ docs/ Formula/ tmp/ mcp/])
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |file| File.basename(file) }
  spec.require_paths = ["lib"]

  spec.add_dependency "csv", "~> 3.0"
  spec.add_dependency "socksify", "~> 1.8"
  spec.add_dependency "sqlite3", ">= 1.7", "< 3"
  spec.add_dependency "tty-cursor", "~> 0.7"
  spec.add_dependency "tty-reader", "~> 0.9"
  spec.add_dependency "tty-screen", "~> 0.8"

  spec.add_development_dependency "irb"
  spec.add_development_dependency "minitest", "~> 5.16"
  spec.add_development_dependency "rake", ">= 13.0"
  spec.add_development_dependency "webrick", "~> 1.8"
end
