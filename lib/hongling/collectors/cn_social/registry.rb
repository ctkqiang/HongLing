# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 中国平台模块的注册入口。顺序固定，便于 `hongling sites --cn` 与报告稳定展示。
      def self.platforms
        [
          Weibo.new,
          Wechat.new,
          Xiaohongshu.new,
          Douyin.new,
          Bilibili.new,
          Zhihu.new,
          Tieba.new,
          Juejin.new,
          Csdn.new,
          Gitee.new
        ]
      end

      def self.keys
        platforms.map(&:key)
      end
    end
  end
end
