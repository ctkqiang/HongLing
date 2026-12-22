# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 有专用处理逻辑的内置中国平台：YAML 中的 handler 字段决定使用哪个处理器。
      HANDLERS = {
        "weibo" => Weibo,
        "wechat" => Wechat,
        "xiaohongshu" => Xiaohongshu,
        "douyin" => Douyin,
        "bilibili" => Bilibili,
        "zhihu" => Zhihu,
        "tieba" => Tieba,
        "juejin" => Juejin,
        "csdn" => Csdn,
        "gitee" => Gitee,
        "v2ex" => V2ex,
        "cnblogs" => Cnblogs,
        "douban" => Douban,
        "ximalaya" => Ximalaya,
        "kuaishou" => Kuaishou,
        "toutiao" => Toutiao,
        "baijiahao" => Baijiahao,
        "segmentfault" => Segmentfault,
        "oschina" => Oschina
      }.freeze

      # 中国平台与自定义平台的注册入口。启用的平台列表来自 platforms.yaml（按 YAML 中的顺序）：
      # * group=cn_social 且 handler 命中内置处理器时实例化对应类；
      # * 其余 group=cn_social 或 group=custom 的启用条目由 GenericPlatform 按 YAML 策略处理；
      # * enabled: false 的条目不会被注册，用户新增条目无需修改 Ruby 代码。
      def self.platforms(config: nil, env: ENV)
        manifest = Platforms::Manifest.load(config: config, env: env)
        manifest.cn_entries.filter_map do |entry|
          next if entry["enabled"] == false

          key = entry["id"].to_s
          group = entry["group"].to_s
          handler = (entry["handler"] || key).to_s
          klass = group == "cn_social" ? HANDLERS[handler] : nil
          klass ? klass.new(entry) : GenericPlatform.new(key: key, definition: entry)
        end
      end

      def self.keys(config: nil, env: ENV)
        platforms(config: config, env: env).map(&:key)
      end
    end
  end
end
