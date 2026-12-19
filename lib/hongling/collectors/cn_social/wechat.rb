# frozen_string_literal: true

module HongLing
  module Collectors
    module CnSocial
      # 微信处理器。个人微信账号没有公开网页目录，公众号与文章只能在搜狗微信搜索等公开入口中人工检索，
      # 因此本处理器不发起任何网络请求，只生成搜狗微信的公众号/文章搜索链接以及通用搜索引擎 dork，
      # 并输出 GATED_MANUAL 记录。这样既不会尝试私有账号抓取，也不会把“无法查询”误报成 NOT_FOUND。
      class Wechat < Platform
        def initialize
          super(
            key: "wechat",
            display: "WeChat 微信",
            strategy: "link generation only (no private scraping)",
            handle_note: "official account name, article keyword, or gh_ id",
            description_en: "WeChat official-account/article search links via Sogou WeChat; no private account scraping",
            description_zh: "微信处理器只生成搜狗微信的公众号/文章搜索链接，不抓取私域账号"
          )
        end

        def run_check(_env, target)
          handle = strip_at(target[:value])
          encoded = encode(handle)
          account_search = "https://weixin.sogou.com/weixin?type=1&query=#{encoded}"
          article_search = "https://weixin.sogou.com/weixin?type=2&query=#{encoded}"
          dorks = [
            Dorks.raw("sogou_wechat_account", "搜狗微信 · 公众号", account_search),
            Dorks.raw("sogou_wechat_article", "搜狗微信 · 文章", article_search)
          ] + web_dorks(handle, site: "mp.weixin.qq.com", extra: [Dorks.web("baidu", %(site:mp.weixin.qq.com "#{handle}"))])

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
