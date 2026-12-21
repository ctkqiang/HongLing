# frozen_string_literal: true

require "uri"

module HongLing
  module Collectors
    module Company
      # 公司员工/团队人工搜索入口：零网络请求，只输出可直接打开的公开搜索链接与 dork。
      # LinkedIn 的完整 People 标签页与人员搜索需要登录，HongLing 不自动化登录或抓取；
      # 因此这里给出 LinkedIn 公司/人员搜索、搜索引擎 LinkedIn 档案 dork、GitHub 用户搜索
      # 与公司官网团队页搜索，由调查员手工核验。
      class PeopleSearch < Base
        def initialize
          super(
            name: "company_people_search", category: "company", inputs: [:org],
            source: "manual_search", platform: "company_search",
            description_en: "Manual employee & team search links (LinkedIn profiles, team pages, GitHub users) — clickable dorks only, no requests",
            description_zh: "员工与团队人工搜索链接（LinkedIn 档案、团队页、GitHub 用户）——仅生成可点击 dork，不发起请求"
          )
        end

        def collect(_env, target, emit)
          org = target[:value].to_s.strip
          dorks = Support.employee_dorks(org)
          emit.call(gated_result(
            target, kind: "manual", title: "Public employee & team manual search",
            url: dorks.first ? dorks.first["url"] : nil, reason: "manual_public_source_search",
            dorks: dorks,
            evidence: {
              "company" => org,
              "note" => "No login, credential or token is used. Open these public search links manually to review " \
                        "LinkedIn profiles, company team/leadership pages and GitHub users."
            },
            tags: %w[company employees manual]
          ))
        end
      end
    end
  end
end
