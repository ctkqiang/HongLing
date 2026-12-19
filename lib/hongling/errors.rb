# frozen_string_literal: true

module HongLing
  # 所有业务异常的共同基类，命令行入口会据此区分运行时错误与用法错误。
  class Error < StandardError; end

  # 参数或命令使用方式不符合预期时抛出，进程退出码为 2。
  class UsageError < Error; end

  # 配置、站点清单或声明式收集器定义无法解析时抛出。
  class ConfigError < Error; end

  # 种子值不合法时抛出，保留字段名和原始值，方便本地化提示。
  class InvalidSeedError < UsageError
    attr_reader :field, :value

    def initialize(field:, value:)
      @field = field
      @value = value
      super("invalid #{field}: #{value.inspect}")
    end
  end

  # 范围守卫拒绝某个目标或请求时抛出。消息保持简洁的英文机器可读格式，
  # 界面层再根据 code 与 value 使用当前语言重新渲染提示。
  class ScopeError < Error
    attr_reader :code, :value

    def initialize(code:, value:)
      @code = code
      @value = value
      super("scope denied (#{code}): #{value}")
    end
  end

  # 网络请求在重试耗尽后仍然失败时抛出，调用方可以将其转换为 ERROR 结果。
  class HttpError < Error
    attr_reader :url, :attempts

    def initialize(message, url: nil, attempts: nil)
      @url = url
      @attempts = attempts
      super(message)
    end
  end

  # 离线模式下缓存中没有可用响应时抛出，与普通网络错误区分开。
  class OfflineCacheMissError < HttpError; end

  # 请求的分类名称不在支持列表内。
  class InvalidCategoryError < UsageError
    attr_reader :category

    def initialize(category)
      @category = category
      super("unknown category: #{category}")
    end
  end

  # 当前种子、分类和开关组合下没有任何可执行的收集任务。
  class NoMatchingCollectorsError < UsageError; end

  # 网络或站点清单加载失败。
  class ManifestError < Error; end

  # 公共 DNS 查询失败时抛出，由 DNS 相关收集器转换为 ERROR 结果或解析失败记录。
  class DnsError < Error; end

  # 用户主动取消扫描时用于内部流程控制的信号，不直接展示给用户。
  class ScanCancelled < Error; end
end
