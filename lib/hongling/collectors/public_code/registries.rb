# frozen_string_literal: true

require "json"
require "uri"

module HongLing
  module Collectors
    module PublicCode
      # npm registry 的公开维护者搜索接口（/-/v1/search?text=maintainer:...）。
      # 未登录无法直接读取用户文档（/‑/user/... 返回 401），因此以维护者搜索命中作为 FOUND 证据。
      class Npm < Base
        def initialize
          super(
            name: "npm", category: "public_code", inputs: [:username], source: "npm_registry", platform: "npm",
            description_en: "npm public maintainer search: confirms packages maintained by the username",
            description_zh: "通过 npm 公开维护者搜索确认用户名维护的软件包"
          )
        end

        def collect(env, target, emit)
          username = target[:value].to_s
          encoded = URI.encode_www_form_component(username)
          size = [env.config.scan["max_repos"].to_i, 5].max
          api_url = "https://registry.npmjs.org/-/v1/search?text=maintainer%3A#{encoded}&size=#{size}"
          profile_url = "https://www.npmjs.com/~#{encoded}"
          tags = %w[code npm profile package_registry]

          response = begin
            env.http.get(api_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          rescue ScopeError => e
            return emit.call(error_result(target, e, kind: "profile", title: "npm blocked", evidence: { "scope_code" => e.code.to_s }))
          rescue HttpError => e
            return emit.call(error_result(target, e, kind: "profile", title: "npm request failed", probe_performed: true))
          end
          meta = response.meta("probe_url" => api_url, "profile_url" => profile_url)
          status = response.status.to_i
          return emit.call(gated_result(target, kind: "profile", title: "npm manual check", url: profile_url, profile_url: profile_url,
                                        reason: "npm_rate_limited",
                                        dorks: [Dorks.raw("npm", "npm Profile", profile_url), Dorks.web("google", %(site:npmjs.com "#{username}"))],
                                        evidence: { "http_status" => status, "note" => "npm registry API refused or rate-limited the request" },
                                        raw_meta: meta, tags: tags)) if [401, 403, 429, 451].include?(status)
          return emit.call(build_result(target, status: "ERROR", kind: "profile", title: "npm profile", confidence: 0.0, slug: "profile",
                                        evidence: { "http_status" => status }, raw_meta: meta, tags: tags)) if status >= 500 || !status.between?(200, 299)

          document = JSON.parse(response.body)
          objects = Array(document["objects"])
          total = document["total"].to_i
          if objects.empty? && total.zero?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "npm", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status, "total" => 0 }, raw_meta: meta, tags: tags))
          end

          packages = objects.filter_map { |object| object.dig("package", "name") }.first(size)
          monthly = objects.sum { |object| object.dig("downloads", "monthly").to_i }
          emit.call(build_result(
            target, status: "FOUND", kind: "profile", title: "npm maintainer: #{username}", url: profile_url, profile_url: profile_url,
            confidence: 0.85, slug: "profile",
            evidence: { "total_packages" => total, "sample_packages" => packages, "monthly_downloads_sample" => monthly,
                        "note" => "matched via npm public maintainer search" }.compact, raw_meta: meta, tags: tags
          ))
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "profile", title: "npm parse error", probe_performed: true))
        end
      end

      # crates.io 公开用户接口：/api/v1/users/{login} 返回公开资料，未登录即可访问。
      class CratesIo < Base
        def initialize
          super(
            name: "crates_io", category: "public_code", inputs: [:username], source: "crates_io", platform: "crates.io",
            description_en: "crates.io public user profile via the JSON API",
            description_zh: "通过 crates.io 公开 JSON API 查询用户档案"
          )
        end

        def collect(env, target, emit)
          username = target[:value].to_s
          encoded = URI.encode_www_form_component(username)
          api_url = "https://crates.io/api/v1/users/#{encoded}"
          profile_url = "https://crates.io/users/#{encoded}"
          tags = %w[code crates_io profile package_registry]
          response = env.http.get(api_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => api_url, "profile_url" => profile_url)
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "profile", title: "crates.io manual check", url: profile_url, profile_url: profile_url,
                                          reason: "crates_io_rate_limited", dorks: [Dorks.raw("crates_io", "crates.io", profile_url)],
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end
          if status == 404
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "crates.io", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end
          if status >= 500 || !status.between?(200, 299)
            return emit.call(build_result(target, status: "ERROR", kind: "profile", title: "crates.io profile", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end

          user = JSON.parse(response.body)["user"]
          if !user.is_a?(Hash) || user["login"].to_s.empty?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "crates.io", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status, "note" => "empty user object" }, raw_meta: meta, tags: tags))
          end

          login = user["login"].to_s
          emit.call(build_result(
            target, status: "FOUND", kind: "profile", title: login, url: api_url, profile_url: "https://crates.io/users/#{URI.encode_www_form_component(login)}",
            confidence: 0.93, slug: "profile",
            evidence: {
              "login" => login, "name" => user["name"], "avatar" => user["avatar"], "url" => user["url"],
              "github_username_matches" => user["github_username_matches"], "created_at" => user["created_at"]
            }.compact, raw_meta: meta, tags: tags
          ))
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "profile", title: "crates.io parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "profile", title: "crates.io blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "profile", title: "crates.io request failed", probe_performed: true))
        end
      end

      # Docker Hub 公开用户接口：/v2/users/{username}/ 返回账号公开资料。
      class DockerHub < Base
        def initialize
          super(
            name: "dockerhub", category: "public_code", inputs: [:username], source: "dockerhub", platform: "dockerhub",
            description_en: "Docker Hub public user profile via the v2 users API",
            description_zh: "通过 Docker Hub v2 公开用户接口查询账号资料"
          )
        end

        def collect(env, target, emit)
          username = target[:value].to_s
          encoded = URI.encode_www_form_component(username)
          api_url = "https://hub.docker.com/v2/users/#{encoded}/"
          profile_url = "https://hub.docker.com/u/#{encoded}/"
          tags = %w[code dockerhub profile container_registry]
          response = env.http.get(api_url, headers: { "Accept" => "application/json" }, follow_redirects: true)
          meta = response.meta("probe_url" => api_url, "profile_url" => profile_url)
          status = response.status.to_i

          if [401, 403, 429, 451].include?(status)
            return emit.call(gated_result(target, kind: "profile", title: "Docker Hub manual check", url: profile_url, profile_url: profile_url,
                                          reason: "dockerhub_rate_limited", dorks: [Dorks.raw("dockerhub", "Docker Hub", profile_url)],
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end
          if status == 404
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "Docker Hub", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end
          if status >= 500 || !status.between?(200, 299)
            return emit.call(build_result(target, status: "ERROR", kind: "profile", title: "Docker Hub profile", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status }, raw_meta: meta, tags: tags))
          end

          user = JSON.parse(response.body)
          login = user["username"].to_s
          if login.empty?
            return emit.call(build_result(target, status: "NOT_FOUND", kind: "profile", title: "Docker Hub", confidence: 0.0, slug: "profile",
                                          evidence: { "http_status" => status, "note" => "empty user object" }, raw_meta: meta, tags: tags))
          end

          emit.call(build_result(
            target, status: "FOUND", kind: "profile", title: login, url: api_url, profile_url: "https://hub.docker.com/u/#{URI.encode_www_form_component(login)}/",
            confidence: 0.93, slug: "profile",
            evidence: {
              "username" => login, "full_name" => user["full_name"], "location" => user["location"], "company" => user["company"],
              "profile_url" => user["profile_url"], "date_joined" => user["date_joined"], "type" => user["type"]
            }.compact, raw_meta: meta, tags: tags
          ))
        rescue JSON::ParserError => e
          emit.call(error_result(target, e, kind: "profile", title: "Docker Hub parse error", probe_performed: true))
        rescue ScopeError => e
          emit.call(error_result(target, e, kind: "profile", title: "Docker Hub blocked", evidence: { "scope_code" => e.code.to_s }))
        rescue HttpError => e
          emit.call(error_result(target, e, kind: "profile", title: "Docker Hub request failed", probe_performed: true))
        end
      end
    end
  end
end
