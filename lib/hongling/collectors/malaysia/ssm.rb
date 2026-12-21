# frozen_string_literal: true

module HongLing
  module Collectors
    module Malaysia
      # SSM 12 位公司注册号离线解析：根据第 5-6 位实体代码推导本地公司、外国公司、商业实体或 LLP 类型。
      class Ssm < Base
        def initialize
          super(
            name: "my_ssm", category: "malaysia", inputs: [:org],
            source: "ssm", subcategory: "malaysia", platform: "ssm",
            description_en: "Offline Malaysian SSM 12-digit registration number parser (entity type lookup)",
            description_zh: "离线解析马来西亚 SSM 12 位公司注册号并推导实体类型"
          )
        end

        def collect(env, target, emit)
          info = Services::Malaysia.parse_ssm(target[:value])
          return if info.nil?

          entity = env.locale.to_s == "zh" ? info["entity_type_zh"] : info["entity_type"]
          emit.call(build_result(
            target, status: "FOUND", kind: "ssm_entity",
            title: "SSM #{info['ssm_number']} · #{entity}", url: Services::Malaysia.manual_url_for(:ssm, info["ssm_number"]),
            confidence: info["known_entity"] ? 0.9 : 0.5,
            evidence: info.merge(
              "note" => "Derived offline from the SSM number format; verify the entity on the official SSM portal.",
              "note_zh" => "仅根据 SSM 号码格式离线推导，请在 SSM 官方门户进一步核验。"
            ),
            raw_meta: { "source" => "offline_parser", "probe_performed" => false },
            tags: %w[malaysia ssm company]
          ))
        end
      end
    end
  end
end
