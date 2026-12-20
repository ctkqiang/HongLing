# frozen_string_literal: true

module HongLing
  module Collectors
    module PhoneMetadata
      # 离线电话号码元数据收集器：对规范化后的 E.164 号码做本地解析，返回国家/地区、
      # 号码类型、中国运营商/归属城市以及可直接打开的人工搜索链接，不发起任何网络请求。
      class Intel < Base
        def initialize
          super(
            name: "phone_intel", category: "phone_metadata", inputs: [:phone],
            source: "phone_intel", subcategory: "phone", platform: "phone",
            description_en: "Offline phone metadata: E.164 normalisation, country/region, Chinese carrier/city and passive search links",
            description_zh: "离线电话号码元数据：E.164 规范化、国家/地区、中国运营商/归属城市与被动搜索链接"
          )
        end

        def collect(env, target, emit)
          info = Services::PhoneNumber.analyze(target[:value])
          if info.nil?
            emit.call(build_result(
              target, status: "ERROR", kind: "phone", title: "Invalid phone number", confidence: 0.0,
              evidence: { "error" => "invalid phone number" }, tags: %w[phone phone_metadata]
            ))
            return
          end

          links = dorks_for(info)
          emit.call(build_result(
            target, status: "FOUND", kind: "phone_info", title: phone_title(info, env.locale), url: links.first["url"],
            confidence: 0.95,
            evidence: info.merge(
              "note" => "Offline E.164 metadata; ownership is not queried from any network service.",
              "note_zh" => "离线 E.164 元数据解析；不会向任何网络服务查询机主身份。"
            ),
            dorks: links, raw_meta: { "source" => "offline_catalog", "probe_performed" => false },
            tags: ["phone", "phone_metadata", info["line_type"]].compact
          ))
        end

        private

        # 根据运行语言拼装标题：中文显示运营商/类型/城市，英文显示英文国家或运营商信息。
        def phone_title(info, locale)
          if info["dial"] == "86"
            parts = if locale.to_s == "zh"
                      [info["carrier_zh"] || info["carrier"], info["line_type_zh"], info["city_zh"] || info["city"]]
                    else
                      [info["carrier"], info["line_type"] == "mobile" ? "mobile" : "landline", info["city"]]
                    end
            "#{parts.compact.reject(&:empty?).join(' · ')} · #{info['e164']}"
          else
            country = locale.to_s == "zh" ? info["country_zh"] : info["country"]
            "#{country} · #{info['e164']}"
          end
        end

        # 生成被动人工搜索链接：国内号码优先中文搜索引擎，国际号码优先国际搜索引擎，并附 WhatsApp/Truecaller 入口。
        def dorks_for(info)
          @dorks_cache ||= {}
          @dorks_cache[info["e164"]] ||= begin
            query = %("#{info['e164']}")
            engines = info["dial"] == "86" ? Dorks::CN_ENGINE_ORDER : Dorks::GLOBAL_ENGINE_ORDER
            links = engines.map { |engine| Dorks.web(engine, query) }
            digits = info["e164"].delete_prefix("+")
            links << Dorks.raw("whatsapp", "WhatsApp", "https://wa.me/#{digits}")
            region = info["iso2"].to_s.downcase
            region = "international" if region.empty?
            links << Dorks.raw("truecaller", "Truecaller", "https://www.truecaller.com/search/#{region}/#{digits}")
            links
          end
        end
      end
    end
  end
end
