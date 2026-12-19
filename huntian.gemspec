# frozen_string_literal: true

require_relative "lib/huntian/version"

Gem::Specification.new do |spec|
  spec.name = "huntian"
  spec.version = HunTian::VERSION
  spec.authors = ["哪吒网络安全的钟智强"]
  spec.email = ["johnmelodymel@qq.com"]

  spec.summary = "Passive OSINT investigation pipeline with bilingual CLI and TUI"
  spec.description = "HunTian (混天绫) is a strictly passive OSINT investigation pipeline. " \
                     "It combines an OSINT Framework catalog, a Sherlock-compatible username checker, " \
                     "dedicated Chinese social platform handlers, SQLite provenance, correlation graphs, " \
                     "run-to-run diffing, and a bilingual English/Chinese terminal interface."
  spec.homepage = "https://github.com/ctkqiang/HongLing"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  gemspec = File.basename(__FILE__)
  tracked = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL, &:read).split("\x0")
  spec.files = tracked.reject do |file|
    file == gemspec ||
      file.start_with?(*%w[bin/ test/ spec/ features/ .github/ packaging/ tools/])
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
