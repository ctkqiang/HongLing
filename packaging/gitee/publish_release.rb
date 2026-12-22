#!/usr/bin/env ruby
# frozen_string_literal: true

# Gitee Release 同步脚本：把 GitHub Release 的构建产物压缩、生成校验和并发布到 Gitee 发行版。
#
# 设计约束：
# - Gitee 发行版单个附件上限为 100MB、单仓库附件总容量 1GB，因此五个平台的自包含二进制
#   统一用 gzip 压缩后再上传（压缩后最大约 83MB），gem、.deb 与生成的 SHA256SUMS 原样上传；
# - gzip 使用纯 Ruby 实现并把 mtime 固定为 0，相同输入在重复构建时产生完全一致的字节，
#   因此 SHA256SUMS 可复现，重复同步也只会跳过同名同大小的附件而不会堆积副本；
# - API 调用使用 Authorization: Bearer <GITEE_TOKEN> 请求头，token 不写入命令行参数或日志；
#   上传大文件时交给 curl 的 multipart，token 通过 stdin 的 curl 配置传入；
# - --dry-run 只准备附件与校验和，不访问网络也不需要 token，便于本地验证与离线测试。

require "digest"
require "fileutils"
require "json"
require "net/http"
require "open3"
require "optparse"
require "uri"
require "zlib"

module HongLingGitee
  TARGETS = %w[linux-x86_64 linux-arm64 macos-x86_64 macos-arm64 windows-x86_64.exe].freeze

  # Gitee 官方文档写的是 100M；按十进制 100,000,000 字节做保守上限检查。
  MAX_ATTACHMENT_BYTES = 100_000_000

  class PublishError < StandardError; end

  class Publisher
    attr_reader :repo, :tag, :source_dir, :work_dir, :github_repo, :api_base, :token,
                :release_name, :prerelease, :dry_run, :body_file, :output, :target_commitish

    def initialize(repo:, tag:, source_dir:, work_dir:, github_repo:, api_base:, token: nil,
                   release_name: nil, prerelease: nil, dry_run: false, body_file: nil, output: $stdout,
                   verify_version: true, target_commitish: "main")
      @repo = repo
      @tag = tag
      @source_dir = source_dir
      @work_dir = work_dir
      @github_repo = github_repo
      @api_base = api_base.sub(%r{/+\z}, "")
      @token = token
      @release_name = release_name || "HongLing #{tag}"
      @prerelease = prerelease.nil? ? tag.include?("-") : prerelease
      @dry_run = dry_run
      @body_file = body_file
      @output = output
      @verify_version = verify_version
      @target_commitish = target_commitish.to_s.empty? ? "main" : target_commitish
    end

    def run
      version = version_from_tag
      verify_repo_version!(version) if @verify_version
      assets = prepare_assets(version)
      if dry_run
        print_dry_run(assets)
        return assets
      end

      raise PublishError, "缺少 GITEE_TOKEN 环境变量；请先在 Gitee 生成私人令牌并配置为 GitHub Actions secret" if token.nil? || token.empty?

      release = ensure_release(release_notes(version))
      sync_attachments(release.fetch("id"), assets)
      log "发布完成：https://gitee.com/#{repo}/releases/tag/#{tag}"
      assets
    end

    # 解析 v0.1.0 形式的标签并给出不带 v 的版本号。
    def version_from_tag
      match = /\Av(\d+\.\d+\.\d+(?:[-.][0-9A-Za-z.-]+)?)\z/.match(tag)
      raise PublishError, "Gitee 标签必须为 v<version> 形式（例如 v0.1.0），实际为：#{tag}" unless match

      match[1]
    end

    # 仓库里存在 lib/hongling/version.rb 时校验标签与版本号一致，避免同步错版本产物。
    def verify_repo_version!(version)
      version_file = File.expand_path("../../lib/hongling/version.rb", __dir__)
      return unless File.file?(version_file)

      declared = File.read(version_file)[/VERSION\s*=\s*"([^"]+)"/, 1]
      return if declared.nil? || declared == version

      raise PublishError, "标签 #{tag} 与 lib/hongling/version.rb 中的版本 v#{declared} 不一致"
    end

    # 把 GitHub Release 资产整理为 Gitee 附件：五个平台二进制压缩为 .gz，gem/.deb 原样复制，
    # 最后生成覆盖全部 Gitee 附件的 SHA256SUMS。
    def prepare_assets(version)
      FileUtils.rm_rf(work_dir)
      FileUtils.mkdir_p(work_dir)

      assets = []
      TARGETS.each do |target|
        source = File.join(source_dir, "hongling-#{version}-#{target}")
        raise PublishError, "缺少 GitHub Release 资产：#{source}" unless File.file?(source)

        name = "hongling-#{target}.gz"
        destination = File.join(work_dir, name)
        gzip_file(source, destination)
        assets << asset_entry(name, destination)
      end

      gem_source = File.join(source_dir, "hongling-#{version}.gem")
      raise PublishError, "缺少 GitHub Release 资产：#{gem_source}" unless File.file?(gem_source)

      gem_name = "hongling.gem"
      gem_destination = File.join(work_dir, gem_name)
      FileUtils.cp(gem_source, gem_destination)
      assets << asset_entry(gem_name, gem_destination)

      deb_source = File.join(source_dir, "hongling_#{version}_all.deb")
      raise PublishError, "缺少 GitHub Release 资产：#{deb_source}" unless File.file?(deb_source)

      deb_name = "hongling.deb"
      deb_destination = File.join(work_dir, deb_name)
      FileUtils.cp(deb_source, deb_destination)
      assets << asset_entry(deb_name, deb_destination)

      assets.each do |asset|
        next if asset[:size] <= MAX_ATTACHMENT_BYTES

        raise PublishError,
              "Gitee 附件 #{asset[:name]} 大小为 #{asset[:size]} 字节，超过单附件上限 #{MAX_ATTACHMENT_BYTES} 字节"
      end

      checksums = assets.sort_by { |asset| asset[:name] }.map do |asset|
        "#{asset[:sha256]}  #{asset[:name]}"
      end.join("\n")
      checksum_path = File.join(work_dir, "SHA256SUMS")
      File.write(checksum_path, "#{checksums}\n")
      assets << asset_entry("SHA256SUMS", checksum_path)
      assets
    end

    # 固定 mtime=0 的 gzip：不写入原始文件名与时间戳，保证输出字节稳定。
    def gzip_file(source, destination)
      File.open(source, "rb") do |input|
        File.open(destination, "wb") do |output_file|
          gzip = Zlib::GzipWriter.new(output_file, Zlib::BEST_COMPRESSION)
          gzip.mtime = 0
          IO.copy_stream(input, gzip)
          gzip.finish
        end
      end
    end

    def asset_entry(name, path)
      {
        name: name,
        path: path,
        size: File.size(path),
        sha256: Digest::SHA256.file(path).hexdigest
      }
    end

    def print_dry_run(assets)
      log "dry-run：已准备 #{assets.size} 个 Gitee 附件（目录：#{work_dir}）"
      assets.each do |asset|
        log format("  %-46s %10d 字节  %s", asset[:name], asset[:size], asset[:sha256])
      end
    end

    # 组装发行版说明：优先读取 --body-file 指定的本地文件，否则通过 GitHub API 读取同标签 Release 说明，
    # 再追加 Gitee 附件压缩与校验说明。GitHub API 失败时退回仅包含链接与说明的文本，不阻塞发布。
    def release_notes(version)
      github_url = "https://github.com/#{github_repo}/releases/tag/#{tag}"
      base = if body_file && !body_file.empty?
               File.read(body_file)
             else
               fetch_github_release_body
             end
      parts = []
      parts << base.strip unless base.to_s.strip.empty?
      parts << "---"
      parts << "**此发行版由 CI 自动同步自 GitHub Release：** #{github_url}"
      parts << "**Gitee 附件说明：** 受 Gitee 单附件 100MB 限制，五个平台（Linux x86_64 / arm64、macOS x86_64 / arm64、Windows x86_64）的二进制均以 `.gz` 压缩上传，`hongling.gem` 与 `hongling.deb` 保持原样；`SHA256SUMS` 是本页 Gitee 附件的 SHA-256 校验和。下载二进制后执行 `gzip -d <文件名>.gz`，再对 Linux / macOS 可执行文件执行 `chmod +x <文件名>`。"
      parts.join("\n\n")
    end

    def fetch_github_release_body
      uri = URI.parse("https://api.github.com/repos/#{github_repo}/releases/tags/#{tag}")
      request = Net::HTTP::Get.new(uri)
      request["Accept"] = "application/vnd.github+json"
      request["User-Agent"] = "hongling-gitee-release"
      github_token = ENV["GITHUB_TOKEN"].to_s
      request["Authorization"] = "Bearer #{github_token}" unless github_token.empty?
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 20, read_timeout: 30) do |http|
        http.request(request)
      end
      return "" unless response.code.to_i == 200

      JSON.parse(response.body)["body"].to_s
    rescue StandardError => e
      log "提示：读取 GitHub Release 说明失败（#{e.class}: #{e.message}），将仅使用链接说明"
      ""
    end

    # 查找同标签发行版；存在则更新名称/说明/预发布标记，不存在则创建。
    def ensure_release(body)
      existing = find_release
      if existing
        release_id = existing.fetch("id")
        log "更新已存在的 Gitee 发行版 ##{release_id}（#{tag}）"
        api_request(:patch, "/repos/#{repo}/releases/#{release_id}", payload: update_payload(body)) || existing
      else
        log "创建 Gitee 发行版 #{tag}"
        api_request(:post, "/repos/#{repo}/releases", payload: create_payload(body))
      end
    end

    # Gitee 创建发行版要求必须携带 target_commitish；同标签已存在时服务端直接使用该标签，
    # 不存在时才以 target_commitish（默认 main）为起点创建标签。
    def create_payload(body)
      {
        tag_name: tag,
        name: release_name,
        body: body,
        prerelease: prerelease,
        target_commitish: target_commitish
      }
    end

    # 更新发行版不需要 target_commitish；保留 tag_name/name/body/prerelease 与 gitee-cli 一致。
    def update_payload(body)
      {
        tag_name: tag,
        name: release_name,
        body: body,
        prerelease: prerelease
      }
    end

    def find_release
      page = 1
      loop do
        list = api_request(:get, "/repos/#{repo}/releases?per_page=100&page=#{page}")
        break if list.nil? || list.empty?

        found = list.find { |release| release["tag_name"] == tag }
        return found if found
        break if list.size < 100

        page += 1
      end
      nil
    end

    # 幂等同步附件：同名且大小一致则跳过；同名但大小变化则先删除旧附件再上传。
    # 小文件优先、其余附件并发上传（默认 3 路），避免 Gitee 单连接限速导致串行等待过久。
    def sync_attachments(release_id, assets)
      existing = list_attachments(release_id).to_h { |attachment| [attachment["name"], attachment] }
      pending = []
      assets.sort_by { |asset| [asset[:size], asset[:name]] }.each do |asset|
        name = asset[:name]
        remote = existing[name]
        if remote && remote["size"].to_i == asset[:size]
          log "跳过已存在的附件 #{name}（#{asset[:size]} 字节）"
          next
        end
        if remote
          log "替换附件 #{name}（旧大小 #{remote['size']} 字节，新大小 #{asset[:size]} 字节）"
          api_request(:delete, "/repos/#{repo}/releases/#{release_id}/attach_files/#{remote.fetch('id')}")
          existing.delete(name)
        end
        pending << asset
      end
      return if pending.empty?

      errors = []
      errors_mutex = Mutex.new
      queue = Queue.new
      pending.each { |asset| queue << asset }
      workers = [3, pending.length].min
      threads = Array.new(workers) do
        Thread.new do
          loop do
            asset = begin
              queue.pop(true)
            rescue ThreadError
              break
            end
            begin
              upload_attachment(release_id, asset)
            rescue StandardError => e
              errors_mutex.synchronize { errors << e }
            end
          end
        end
      end
      threads.each(&:join)
      raise errors.first if errors.any?
    end

    def list_attachments(release_id)
      attachments = []
      page = 1
      loop do
        batch = api_request(:get, "/repos/#{repo}/releases/#{release_id}/attach_files?per_page=100&page=#{page}")
        break if batch.nil? || batch.empty?

        attachments.concat(batch)
        break if batch.size < 100

        page += 1
      end
      attachments
    end

    # 通过 curl 的 multipart 上传附件；curl 配置通过 stdin 传入，避免 token 出现在进程参数中。
    def upload_config(token_value)
      escaped = token_value.to_s.gsub("\\", "\\\\\\\\").gsub('"', "\\\\\"")
      "header = \"Authorization: Bearer #{escaped}\"\nform-string = \"access_token=#{escaped}\"\n"
    end

    def upload_attachment(release_id, asset)
      log format("上传附件 %s（%.1f MiB）", asset[:name], asset[:size] / 1024.0 / 1024.0)
      url = "#{api_base}/repos/#{repo}/releases/#{release_id}/attach_files"
      curl_config = upload_config(token)
      command = [
        "curl", "--fail", "--silent", "--show-error",
        "--connect-timeout", "30", "--max-time", "900",
        "--retry", "2", "--retry-delay", "5", "--retry-all-errors",
        "--config", "-",
        "-F", "file=@#{asset[:path]}",
        url
      ]
      stdout, stderr, status = Open3.capture3(*command, stdin_data: curl_config)
      unless status.success?
        raise PublishError, "上传附件 #{asset[:name]} 失败（curl 退出码 #{status.exitstatus}）：#{stderr.strip}"
      end

      parsed = JSON.parse(stdout)
      uploaded_name = parsed["name"]
      return if uploaded_name.nil? || uploaded_name == asset[:name]

      raise PublishError, "上传附件 #{asset[:name]} 后服务端返回了不同的文件名：#{uploaded_name}"
    rescue JSON::ParserError
      raise PublishError, "上传附件 #{asset[:name]} 后服务端返回了无法解析的响应：#{stdout.to_s[0, 200]}"
    end

    def api_request(method, path, payload: nil)
      uri = URI.parse("#{api_base}#{path}")
      attempts = 0
      loop do
        attempts += 1
        begin
          request_class = {
            get: Net::HTTP::Get,
            post: Net::HTTP::Post,
            patch: Net::HTTP::Patch,
            delete: Net::HTTP::Delete
          }.fetch(method)
          request = request_class.new(uri)
          request["Authorization"] = "Bearer #{token}"
          request["Accept"] = "application/json"
          request["User-Agent"] = "hongling-gitee-release"
          if payload
            request["Content-Type"] = "application/json"
            request.body = JSON.generate(payload)
          end
          response = Net::HTTP.start(
            uri.host, uri.port,
            use_ssl: uri.scheme == "https",
            open_timeout: 30,
            read_timeout: 300
          ) { |http| http.request(request) }
          code = response.code.to_i
          # GET 是幂等操作，遇到限流或瞬时 5xx 时退避重试；POST/PATCH/DELETE 不自动重试，避免重复创建记录。
          if method == :get && [429, 500, 502, 503, 504].include?(code) && attempts < 3
            sleep(2**attempts)
            next
          end
          unless (200..299).cover?(code)
            raise PublishError, "Gitee API #{method.to_s.upcase} #{path} 返回 HTTP #{code}：#{api_error_message(response.body)}"
          end
          return nil if response.body.nil? || response.body.strip.empty?

          return JSON.parse(response.body)
        rescue Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNRESET, EOFError => e
          if method == :get && attempts < 3
            sleep(2**attempts)
            next
          end

          raise PublishError, "Gitee API #{method.to_s.upcase} #{path} 网络请求失败：#{e.class}: #{e.message}"
        end
      end
    end

    def api_error_message(body)
      text = body.to_s.strip
      begin
        parsed = JSON.parse(text)
        text = parsed["message"] || parsed["error"] || text if parsed.is_a?(Hash)
      rescue JSON::ParserError
        nil
      end
      text[0, 500]
    end

    def log(message)
      output.puts("[gitee] #{message}")
    end
  end

  def self.parse_options(argv)
    options = {
      repo: ENV["GITEE_REPO"].to_s.empty? ? "ctkqiang/hongling" : ENV["GITEE_REPO"].to_s,
      tag: ENV["GITHUB_REF_NAME"].to_s,
      source_dir: "dist/github-release",
      work_dir: "dist/gitee",
      github_repo: ENV["GITHUB_REPOSITORY"].to_s.empty? ? "ctkqiang/HongLing" : ENV["GITHUB_REPOSITORY"].to_s,
      api_base: ENV["GITEE_API_BASE"].to_s.empty? ? "https://gitee.com/api/v5" : ENV["GITEE_API_BASE"].to_s,
      token: ENV["GITEE_TOKEN"].to_s,
      release_name: nil,
      prerelease: nil,
      dry_run: false,
      body_file: nil,
      verify_version: true,
      target_commitish: ENV["GITEE_TARGET_COMMITISH"].to_s.empty? ? "main" : ENV["GITEE_TARGET_COMMITISH"].to_s
    }
    OptionParser.new do |parser|
      parser.banner = "用法：ruby packaging/gitee/publish_release.rb --tag v0.1.0 --source-dir DIR [选项]"
      parser.on("--repo OWNER/REPO", "Gitee 仓库（默认 $GITEE_REPO 或 ctkqiang/hongling）") { |value| options[:repo] = value }
      parser.on("--tag TAG", "发行版标签（默认 $GITHUB_REF_NAME）") { |value| options[:tag] = value }
      parser.on("--source-dir DIR", "包含 GitHub Release 资产的目录（默认 dist/github-release）") { |value| options[:source_dir] = value }
      parser.on("--work-dir DIR", "整理后的 Gitee 附件目录（默认 dist/gitee）") { |value| options[:work_dir] = value }
      parser.on("--github-repo OWNER/REPO", "用于读取说明的 GitHub 仓库") { |value| options[:github_repo] = value }
      parser.on("--api-base URL", "Gitee API 基地址（默认 https://gitee.com/api/v5）") { |value| options[:api_base] = value }
      parser.on("--release-name NAME", "Gitee 发行版名称（默认 HongLing <tag>）") { |value| options[:release_name] = value }
      parser.on("--target-commitish REF", "Gitee 创建发行版时的目标分支/提交（默认 main）") { |value| options[:target_commitish] = value }
      parser.on("--body-file FILE", "发行版说明文件（默认从 GitHub Release API 获取）") { |value| options[:body_file] = value }
      parser.on("--[no-]prerelease", "是否标记为预发布版本（默认标签包含 - 时为 true）") { |value| options[:prerelease] = value }
      parser.on("--dry-run", "只准备附件与校验和，不调用 Gitee API") { options[:dry_run] = true }
      parser.on("--skip-version-check", "跳过标签与当前检出 lib/hongling/version.rb 的版本校验（回填旧标签时使用）") do
        options[:verify_version] = false
      end
      parser.on("-h", "--help", "显示帮助") do
        puts parser
        exit 0
      end
    end.parse!(argv)
    options
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    options = HongLingGitee.parse_options(ARGV)
    raise HongLingGitee::PublishError, "缺少 --tag 参数" if options[:tag].to_s.empty?

    publisher = HongLingGitee::Publisher.new(**options)
    publisher.run
  rescue HongLingGitee::PublishError => e
    warn "[gitee] 失败：#{e.message}"
    exit 1
  end
end
