# frozen_string_literal: true

require "date"
require "fileutils"
require "yaml"

module HongLing
  # 运行配置的加载、合并、持久化与路径解析。
  # 配置优先级从低到高为：内置默认值、YAML 配置文件、显式覆盖项（命令行或 TUI 设置）。
  class Config
    # TUI 可切换的配色主题（只影响显示，不影响任何调查数据）。
    THEMES = %w[crimson matrix amber ice mono].freeze

    # 共享托管与 SaaS 根域默认不进入企业域名调查，避免把第三方平台误当成调查对象的自有资产。
    # 运维人员可以在 config.yaml 的 scope.excluded_saas_domains 中覆盖这份列表。
    DEFAULT_EXCLUDED_SAAS_DOMAINS = %w[
      amazonaws.com cloudfront.net azurewebsites.net cloudapp.azure.com
      googleusercontent.com github.io gitlab.io gitee.io vercel.app netlify.app
      herokuapp.com pages.dev workers.dev sharepoint.com notion.site wixsite.com
      blogspot.com wordpress.com tumblr.com medium.com substack.com fandom.com
      readthedocs.io fly.dev onrender.com railway.app glitch.me repl.co
    ].freeze

    DEFAULTS = {
      "language" => nil,
      "data_dir" => nil,
      "collectors_dir" => nil,
      "sites_file" => nil,
      "platforms_file" => nil,
      "ui" => {
        "theme" => "crimson"
      },
      "network" => {
        "timeout" => 10,
        "open_timeout" => 5,
        "retries" => 2,
        "backoff_base" => 0.4,
        "backoff_max" => 8.0,
        "proxy" => nil,
        "user_agent" => "HongLing/#{HongLing::VERSION} (passive OSINT; +https://github.com/ctkqiang/HongLing)",
        "concurrency" => 12,
        "per_host_rps" => 1.0,
        "max_body_bytes" => 2_097_152,
        "cache_ttl" => 43_200,
        "offline" => false,
        "refresh" => false,
        "dns_servers" => []
      },
      "scan" => {
        "categories" => ["all"],
        "cn_social" => true,
        "global_social" => true,
        "include_nsfw" => false,
        "max_ct_subdomains" => 80,
        "max_subdomain_resolves" => 25,
        "max_passive_dns" => 20,
        "max_ips" => 8,
        "max_archive_urls" => 20,
        "max_repos" => 8,
        "max_employee_followups" => 5,
        "sites_filter" => [],
        "social_sites" => []
      },
      "scope" => {
        "allow_domains" => [],
        "deny_domains" => [],
        "allow_usernames" => [],
        "deny_usernames" => [],
        "allow_asns" => [],
        "deny_asns" => [],
        "excluded_saas_domains" => DEFAULT_EXCLUDED_SAAS_DOMAINS.dup
      },
      "enrichment" => {
        "github_token_env" => "GITHUB_TOKEN",
        "hibp_api_key_env" => "HIBP_API_KEY",
        "otx_api_key_env" => "OTX_API_KEY",
        "otx_enabled" => false
      },
      "output" => {
        "formats" => %w[md json],
        "dir" => "reports"
      }
    }.freeze

    # 可通过 `hongling config set` 与 TUI 设置页修改的键及其类型。
    SETTABLE_KEYS = {
      "language" => :language,
      "ui.theme" => :theme,
      "data_dir" => :string_or_nil,
      "platforms_file" => :string_or_nil,
      "sites_file" => :string_or_nil,
      "network.proxy" => :string_or_nil,
      "network.concurrency" => :integer,
      "network.per_host_rps" => :float,
      "network.timeout" => :integer,
      "network.open_timeout" => :integer,
      "network.retries" => :integer,
      "network.cache_ttl" => :integer,
      "network.offline" => :boolean,
      "network.dns_servers" => :list,
      "scan.categories" => :list,
      "scan.cn_social" => :boolean,
      "scan.global_social" => :boolean,
      "scan.include_nsfw" => :boolean,
      "scan.max_ips" => :integer,
      "scan.max_ct_subdomains" => :integer,
      "scan.max_subdomain_resolves" => :integer,
      "scan.max_passive_dns" => :integer,
      "scan.max_archive_urls" => :integer,
      "scan.max_repos" => :integer,
      "scan.max_employee_followups" => :integer,
      "scope.allow_domains" => :list,
      "scope.deny_domains" => :list,
      "scope.allow_usernames" => :list,
      "scope.deny_usernames" => :list,
      "scope.allow_asns" => :list,
      "scope.deny_asns" => :list,
      "scope.excluded_saas_domains" => :list,
      "enrichment.github_token_env" => :string,
      "enrichment.hibp_api_key_env" => :string,
      "enrichment.otx_api_key_env" => :string,
      "enrichment.otx_enabled" => :boolean,
      "output.formats" => :list,
      "output.dir" => :string
    }.freeze

    attr_reader :path, :config_dir

    class << self
      # 未指定 HONGLING_CONFIG 时，配置放在用户配置目录的 hongling/config.yaml。
      # Windows 使用 APPDATA，macOS 与 Linux 使用 XDG 约定，Termux 下同样是 HOME/.config。
      def default_config_path(env = ENV)
        return File.expand_path(env["HONGLING_CONFIG"]) if env["HONGLING_CONFIG"] && !env["HONGLING_CONFIG"].empty?

        base = if env["XDG_CONFIG_HOME"] && !env["XDG_CONFIG_HOME"].empty?
                 env["XDG_CONFIG_HOME"]
               elsif env["APPDATA"] && !env["APPDATA"].empty?
                 env["APPDATA"]
               else
                 File.join(env["HOME"] || Dir.home, ".config")
               end
        File.join(File.expand_path(base), "hongling", "config.yaml")
      end

      # 把中文、英文、地区变体统一成内部语言代码。
      def normalize_language(value)
        # 去掉 POSIX locale 的编码与修饰部分，例如 zh_CN.UTF-8、en_US@euro。
        code = value.to_s.strip.downcase.sub(/[.@].*\z/, "")
        return "zh" if %w[zh zh-cn zh_cn zh-tw zh_tw zh-hans zh-hant cn chinese 中文 简体中文 汉语].include?(code) ||
                       code.start_with?("zh-", "zh_")
        return "en" if %w[en en-us en_us en-gb en_gb english 英文 英语].include?(code) || code.start_with?("en-", "en_")

        nil
      end

      def deep_merge(base, override)
        result = deep_dup(base)
        (override || {}).each do |key, value|
          key = key.to_s
          result[key] = if result[key].is_a?(Hash) && value.is_a?(Hash)
                          deep_merge(result[key], value)
                        else
                          deep_dup(value)
                        end
        end
        result
      end

      def deep_dup(value)
        case value
        when Hash
          value.each_with_object({}) { |(key, item), copy| copy[key.to_s] = deep_dup(item) }
        when Array
          value.map { |item| deep_dup(item) }
        when String
          value.dup
        else
          value
        end
      end

      # 强制把嵌套键转成字符串，防止 YAML 或 JSON 中符号键导致取值不一致。
      def stringify(value)
        case value
        when Hash
          value.each_with_object({}) { |(key, item), copy| copy[key.to_s] = stringify(item) }
        when Array
          value.map { |item| stringify(item) }
        else
          value
        end
      end
    end

    def initialize(path: nil, data: nil, overrides: {}, env: ENV, load_file: true)
      @env = env
      @path = File.expand_path(path || self.class.default_config_path(env))
      @config_dir = File.dirname(@path)
      file_data = load_file ? read_file : {}
      merged = self.class.deep_merge(DEFAULTS, file_data)
      merged = self.class.deep_merge(merged, self.class.stringify(data)) if data
      merged = self.class.deep_merge(merged, self.class.stringify(overrides)) unless overrides.empty?
      validate!(merged)
      @data = merged
    end

    # 返回带有覆盖项的新配置对象，不修改当前对象，便于单次命令临时改变代理或超时。
    def with(overrides = {}, env: @env)
      self.class.new(path: @path, data: @data, overrides: overrides, env: env, load_file: false)
    end

    def language
      @data["language"]
    end

    def language=(value)
      @data["language"] = value.nil? ? nil : self.class.normalize_language(value)
    end

    def ui
      @data["ui"]
    end

    def data_dir
      explicit = @data["data_dir"].to_s.strip
      base = if explicit.empty?
               File.join(@config_dir, "data")
             else
               File.expand_path(explicit, @config_dir)
             end
      base
    end

    def db_path
      File.join(data_dir, "hongling.sqlite3")
    end

    def reports_dir
      dir = @data.dig("output", "dir").to_s
      dir.empty? ? File.join(data_dir, "reports") : File.expand_path(dir, data_dir)
    end

    def collectors_dir
      value = @data["collectors_dir"].to_s.strip
      value.empty? ? File.join(@config_dir, "collectors") : File.expand_path(value, @config_dir)
    end

    def sites_file
      value = @data["sites_file"].to_s.strip
      value.empty? ? nil : File.expand_path(value, @config_dir)
    end

    # 显式指定的统一平台清单（platforms.yaml）。未设置时 Platforms::Manifest 会自动探测
    # 配置目录下的 platforms.yaml；此处返回 nil 表示“自动探测”，不会阻断默认内置清单。
    def platforms_file
      value = @data["platforms_file"].to_s.strip
      value.empty? ? nil : File.expand_path(value, @config_dir)
    end

    def network
      @data["network"]
    end

    def scan
      @data["scan"]
    end

    def scope
      @data["scope"]
    end

    def enrichment
      @data["enrichment"]
    end

    def output
      @data["output"]
    end

    def proxy
      value = network["proxy"].to_s.strip
      value.empty? ? nil : value
    end

    def to_h
      self.class.deep_dup(@data)
    end

    def get(key)
      dig_path(@data, key.to_s)
    end

    # 解析并写入一个可配置键，返回转换后的值；类型错误会抛出 ConfigError 而不是静默写入。
    def set!(key, raw_value)
      key = key.to_s
      type = SETTABLE_KEYS[key]
      raise ConfigError, "unknown config key: #{key}" if type.nil?

      value = coerce(type, raw_value, key)
      assign_path(@data, key, value)
      value
    end

    def save!
      FileUtils.mkdir_p(File.dirname(@path), mode: 0o700)
      temp_path = "#{@path}.tmp.#{Process.pid}"
      File.write(temp_path, YAML.dump(@data), mode: "w", perm: 0o600)
      begin
        File.rename(temp_path, @path)
      rescue SystemCallError
        # Windows 上目标文件已存在或被短暂占用时 rename 可能失败，退回先删除再重命名。
        FileUtils.rm_f(@path)
        File.rename(temp_path, @path)
      end
      File.chmod(0o600, @path)
      @path
    rescue SystemCallError => e
      FileUtils.rm_f(temp_path) if defined?(temp_path) && temp_path
      raise ConfigError, "cannot write config #{@path}: #{e.message}"
    end

    def set_language!(value)
      normalized = self.class.normalize_language(value)
      raise ConfigError, "unsupported language: #{value.inspect}" if normalized.nil?

      self.language = normalized
      save!
      normalized
    end

    def exists?
      File.file?(@path)
    end

    def env_value(name)
      @env[name].to_s
    end

    # 读取密钥类环境变量时只返回非空值，不把密钥写入配置文件或日志。
    def secret(env_name)
      value = @env[env_name.to_s].to_s
      value.empty? ? nil : value
    end

    private

    def read_file
      return {} unless File.file?(@path)

      content = File.read(@path)
      parsed = YAML.safe_load(content, permitted_classes: [Date, Time], aliases: true)
      return {} if parsed.nil?
      raise ConfigError, "config root must be a mapping: #{@path}" unless parsed.is_a?(Hash)

      self.class.stringify(parsed)
    rescue Psych::SyntaxError => e
      raise ConfigError, "invalid YAML in #{@path}: #{e.message}"
    rescue SystemCallError => e
      raise ConfigError, "cannot read config #{@path}: #{e.message}"
    end

    def validate!(data)
      @data = data
      errors = []
      errors << "language must be zh, en, or null" unless language.nil? || %w[zh en].include?(language.to_s)
      errors << "ui.theme must be one of: #{THEMES.join(', ')}" unless ui.is_a?(Hash) && THEMES.include?(ui["theme"].to_s)
      %w[concurrency per_host_rps timeout open_timeout retries cache_ttl max_body_bytes backoff_base backoff_max].each do |key|
        value = network[key]
        errors << "network.#{key} must be numeric" unless value.is_a?(Numeric)
      end
      %w[max_ct_subdomains max_subdomain_resolves max_passive_dns max_ips max_archive_urls max_repos max_employee_followups].each do |key|
        value = scan[key]
        errors << "scan.#{key} must be a non-negative integer" unless value.is_a?(Integer) && value >= 0
      end
      %w[cn_social global_social include_nsfw].each do |key|
        errors << "scan.#{key} must be boolean" unless [true, false].include?(scan[key])
      end
      %w[allow_domains deny_domains allow_usernames deny_usernames allow_asns deny_asns excluded_saas_domains].each do |key|
        errors << "scope.#{key} must be an array" unless scope[key].is_a?(Array)
      end
      raise ConfigError, errors.join("; ") unless errors.empty?
    end

    def dig_path(hash, key)
      key.split(".").reduce(hash) do |current, part|
        return nil unless current.is_a?(Hash)

        current[part]
      end
    end

    def assign_path(hash, key, value)
      parts = key.split(".")
      leaf = parts.pop
      target = parts.reduce(hash) do |current, part|
        current[part] = {} unless current[part].is_a?(Hash)
        current[part]
      end
      target[leaf] = value
    end

    def coerce(type, raw, key)
      case type
      when :language
        normalized = self.class.normalize_language(raw)
        raise ConfigError, "language must be zh or en" if normalized.nil?

        normalized
      when :theme
        value = raw.to_s.strip.downcase
        raise ConfigError, "#{key} must be one of: #{THEMES.join(', ')}" unless THEMES.include?(value)

        value
      when :string
        text = raw.to_s.strip
        raise ConfigError, "#{key} cannot be empty" if text.empty?

        text
      when :string_or_nil
        text = raw.to_s.strip
        text.empty? ? nil : text
      when :integer
        Integer(raw.to_s, 10)
      when :float
        Float(raw.to_s)
      when :boolean
        case raw.to_s.strip.downcase
        when "true", "1", "yes", "y", "on" then true
        when "false", "0", "no", "n", "off" then false
        else raise ConfigError, "#{key} must be a boolean"
        end
      when :list
        return raw.map { |item| item.to_s.strip }.reject(&:empty?) if raw.is_a?(Array)

        raw.to_s.split(",").map(&:strip).reject(&:empty?)
      else
        raw
      end
    rescue ArgumentError
      raise ConfigError, "#{key} has invalid value: #{raw.inspect}"
    end
  end
end
