# frozen_string_literal: true

module HongLing
  module Collectors
    module Malaysia
      # MyKad 离线解析：仅根据 12 位 IC 推导出生日期、州属/联邦直辖区与性别，不发起网络请求。
      class MyKad < Base
        def initialize
          super(
            name: "my_mykad", category: "malaysia", inputs: [:ic],
            source: "mykad", subcategory: "malaysia", platform: "mykad",
            description_en: "Offline MyKad (Malaysian IC) parser: birth date, state/federal territory and gender",
            description_zh: "离线解析马来西亚 MyKad 身份证：出生日期、州属/联邦直辖区与性别"
          )
        end

        def collect(env, target, emit)
          info = Services::Malaysia.parse_mykad(target[:value])
          if info.nil?
            emit.call(error_result(
              target, RuntimeError.new("invalid Malaysian IC number"), kind: "mykad_info",
              title: "MyKad invalid IC", probe_performed: false, tags: %w[malaysia mykad identity]
            ))
            return
          end

          state = env.locale.to_s == "zh" ? info["state_zh"] : info["state"]
          gender = env.locale.to_s == "zh" ? info["gender_zh"] : info["gender"]
          emit.call(build_result(
            target, status: "FOUND", kind: "mykad_info",
            title: "MyKad · #{info['birthday']} · #{state} · #{gender}",
            confidence: 0.95,
            evidence: info.merge(
              "note" => "Derived offline from the IC format; no government database was queried.",
              "note_zh" => "仅根据 IC 号码格式离线推导，未查询任何政府数据库。"
            ),
            raw_meta: { "source" => "offline_parser", "probe_performed" => false },
            tags: %w[malaysia mykad identity]
          ))
        end
      end
    end
  end
end
