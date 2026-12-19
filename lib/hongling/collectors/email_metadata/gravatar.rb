# frozen_string_literal: true

require "digest"
require "json"

module HongLing
  module Collectors
    module EmailMetadata
      # Gravatar 公开档案收集器。通过邮箱地址的 MD5 哈希查询 gravatar.com/{hash}.json，
      # 不直接暴露明文邮箱；命中后返回显示名、个人简介、所在地与关联账号列表，
      # 关联账号的域名与用户名会被关联分析器用于跨实体连线。
      class Gravatar < Base
        def initialize
          super(
            name: "gravatar", category: "email_metadata", inputs: [:email], source: "gravatar", platform: "gravatar",
            description_en: "Gravatar public profile lookup by MD5 email hash, including linked accounts",
            description_zh: "通过邮箱 MD5 哈希查询 Gravatar 公开档案及关联账号"
          )
        end

        def collect(env, target, emit)
          email = target[:value].to_s.downcase
          hash = Digest::MD5.hexdigest(email)
          api_url = "https://gravatar.com/#{hash}.json"
          profile_url = "https://gravatar.com/#{hash}"
          tags = %w[email gravatar profile]
          response = env.http.get(api_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => api_url, "profile_url" => profile_url, "email_hash_md5" => hash)
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "profile", title: "Gravatar manual check", url: profile_url, profile_url: profile_url,
                                          reason: "gravatar_http_#{status}", dorks: [Dorks.raw("gravatar", "Gravatar", profile_url)],
                                          evidence: { "http_status" => status, "email_hash_md5" => hash }, raw_meta: meta, tags: tags))
          end
          if status == 404 || status == 410
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "Gravatar", confidence: 0.0, slug: "gravatar:#{hash}",
                                          evidence: { "http_status" => status, "email_hash_md5" => hash }, raw_meta: meta, tags: tags))
          end
          if status >= 500 || !status.between?(200, 299)
            return emit.call(build_result(target, status: "ERROR", kind: "profile", title: "Gravatar profile", confidence: 0.0, slug: "gravatar:#{hash}",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end

          text = response.body.to_s.strip
          if text.empty?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "Gravatar", confidence: 0.0, slug: "gravatar:#{hash}",
                                          evidence: { "http_status" => status, "note" => "Gravatar returned an empty profile response" }, raw_meta: meta, tags: tags))
          end

          document = JSON.parse(text)
          entry = document.is_a?(Hash) ? (document["entry"] || document) : nil
          profile = entry.is_a?(Array) ? entry.first : entry
          unless profile.is_a?(Hash) && (profile["profileUrl"] || profile["displayName"] || profile["preferredUsername"] || profile["hash"])
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "Gravatar", confidence: 0.0, slug: "gravatar:#{hash}",
                                          evidence: { "http_status" => status, "note" => "no Gravatar profile in response" }, raw_meta: meta, tags: tags))
          end

          accounts = Array(profile["accounts"]).filter_map do |account|
            next unless account.is_a?(Hash)

            {
              "shortname" => account["shortname"], "username" => account["username"], "display" => account["display"],
              "domain" => account["domain"], "url" => account["url"], "verified" => account["verified"]
            }.compact
          end.first(25)
          display = profile["displayName"].to_s
          login = profile["preferredUsername"].to_s
          emit.call(build_result(
            target, status: "FOUND", kind: "profile", title: display.empty? ? (login.empty? ? "Gravatar profile" : login) : display,
            url: profile["profileUrl"].to_s.empty? ? profile_url : profile["profileUrl"].to_s, profile_url: profile_url,
            confidence: 0.9, slug: "gravatar:#{hash}",
            evidence: {
              "email_hash_md5" => hash, "display_name" => profile["displayName"], "preferred_username" => profile["preferredUsername"],
              "about_me" => profile["aboutMe"], "current_location" => profile["currentLocation"],
              "profile_url" => profile["profileUrl"], "accounts" => accounts,
              "platforms" => accounts.map { |account| account["shortname"] }.compact.uniq
            }.compact, raw_meta: meta, tags: tags
          ))
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "profile", title: "Gravatar parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "profile", title: "Gravatar blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "profile", title: "Gravatar request failed", probe_performed: true))
        end
      end
    end
  end
end
