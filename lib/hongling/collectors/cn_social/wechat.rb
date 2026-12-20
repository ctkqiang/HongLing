# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 微信处理器。个人微信账号没有公开网页目录，公众号与文章只能在搜狗微信搜索等公开入口中人工检索，
      # 因此本处理器不发起任何网络请求，只按 platforms.yaml 的 urls 与 dorks 模板生成搜狗微信的
      # 公众号/文章搜索链接以及通用搜索引擎 dork，并输出 GATED_MANUAL 记录。
      class Wechat < Platform
        def initialize(definition = nil)
          super(key: "wechat", definition: definition)
        end

        def run_check(_env, target)
          handle = strip_at(target[:value])
          vars = vars_for(handle)
          account_search = url("account_search", vars)
          article_search = url("article_search", vars)
          dorks = render_dorks(vars.merge("account_search_url" => account_search, "article_search_url" => article_search))

          gated_manual(
            target, reason: "wechat_private_ecosystem", url: account_search,
            dorks: dorks, evidence: {
              "note" => "Personal WeChat accounts are not publicly searchable; use Sogou WeChat to verify Official Accounts or article mentions manually.",
              "sogou_account_search" => account_search,
              "sogou_article_search" => article_search,
              "public_scope" => "official_accounts_and_articles_only",
              "gh_id_hint" => (handle.start_with?("gh_") ? true : nil)
            }.compact, raw_meta: { "probe_performed" => false, "gate_reason" => "wechat_private_ecosystem" }
          )
        end
      end
    end
  end
end
