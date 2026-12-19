# frozen_string_literal: true

require_relative "locales/en"
require_relative "locales/zh"

module HongLing
  # 轻量双语字典。界面字符串、报告标题与提示都从这里取，避免在业务代码里散落两套文案。
  module I18n
    SUPPORTED = %w[zh en].freeze
    DEFAULT = "en"
    LOCALES = { "en" => Locales::EN, "zh" => Locales::ZH }.freeze

    module_function

    # 把任意语言写法（zh-CN、中文、en_US 等）归一到 zh 或 en；无法识别时回退到英文。
    def normalize(value)
      Config.normalize_language(value) || DEFAULT
    end

    # 按环境变量推断语言：HONGLING_LANG 优先，其次 LC_ALL、LC_MESSAGES、LANG。
    def from_env(env = ENV)
      %w[HONGLING_LANG LC_ALL LC_MESSAGES LANG].each do |key|
        value = env[key].to_s
        next if value.empty?

        normalized = Config.normalize_language(value)
        return normalized if normalized
      end
      DEFAULT
    end

    def t(lang, key, vars = {})
      locale = normalize(lang)
      key = key.to_s
      template = LOCALES[locale][key] || LOCALES[DEFAULT][key] || key
      return template if vars.nil? || vars.empty?

      begin
        template % vars.transform_keys(&:to_sym)
      rescue KeyError, ArgumentError
        template
      end
    end

    def keys
      LOCALES[DEFAULT].keys
    end

    def locale_name(lang)
      t(lang, "lang.names.#{normalize(lang)}")
    end
  end
end
