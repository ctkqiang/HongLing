# frozen_string_literal: true

require "date"
require "yaml"

module HongLing
  module Services
    # 离线电话号码解析：支持中国大陆手机号/区号座机与 E.164 国际号码。
    # 只做本地规范化与公开号段/区号匹配，不发起任何网络请求，也不调用付费号码查询接口。
    #
    # 支持的输入形式：
    # * 中国大陆手机号：13800138000、8613800138000、+86 138-0013-8000、0086 13800138000
    # * 中国大陆座机：010-12345678、021 12345678、0755-12345678、+86 10 12345678
    # * 国际号码：+1 415 555 0100、0044 20 7946 0958、+81 3-1234-5678 等 E.164 形式
    module PhoneNumber
      DATA_PATH = File.expand_path("../../../data/phone_countries.yaml", __dir__)

      module_function

      # 读取离线区号/号段表并缓存为便于查询的哈希；文件缺失或损坏时退化为空表而不抛出异常。
      def data
        @data ||= begin
          parsed = YAML.safe_load(File.read(DATA_PATH), permitted_classes: [Date, Time], aliases: true) || {}
          countries = Array(parsed["countries"]).each_with_object({}) do |entry, map|
            dial = entry["dial"].to_s
            next if dial.empty?

            map[dial] = {
              "dial" => dial, "iso2" => entry["iso2"].to_s,
              "name_en" => entry["name_en"].to_s, "name_zh" => entry["name_zh"].to_s
            }
          end
          {
            countries: countries,
            dial_lengths: countries.keys.map(&:length).uniq.sort.reverse,
            mobile_prefixes: parsed["cn_mobile_prefixes"] || {},
            area_codes: parsed["cn_area_codes"] || {}
          }
        rescue Errno::ENOENT, Errno::EACCES, Psych::SyntaxError
          { countries: {}, dial_lengths: [], mobile_prefixes: {}, area_codes: {} }
        end
      end

      # 把任意受支持格式规范化为 E.164（例如 +8613800138000），非法或未知区号输入返回 nil。
      def normalize(value)
        text = value.to_s.strip.tr("０-９＋", "0-9+")
        return nil if text.empty? || text.length > 40
        return nil unless text.match?(/\A\+?[0-9()\-.\s]+\z/)

        digits = text.gsub(/[^0-9]/, "")
        return nil if digits.empty?

        if text.start_with?("+")
          parse_e164("+#{digits}")
        elsif digits.start_with?("00")
          parse_e164("+#{digits[2..]}")
        elsif digits.match?(/\A1[3-9]\d{9}\z/)
          parse_e164("+86#{digits}")
        elsif digits.match?(/\A861[3-9]\d{9}\z/)
          parse_e164("+#{digits}")
        elsif (match = digits.match(/\A860?(10|2\d|[3-9]\d{2})(\d{7,8})\z/))
          parse_e164("+86#{match[1]}#{match[2]}")
        elsif (match = digits.match(/\A0(10|2\d|[3-9]\d{2})(\d{7,8})\z/))
          parse_e164("+86#{match[1]}#{match[2]}")
        end
      end

      # 校验 E.164 语法、国家区号与号码长度；中国大陆号码额外检查手机号段或座机区号格式。
      def parse_e164(e164)
        digits = e164.delete_prefix("+")
        return nil unless digits.match?(/\A[1-9]\d{6,14}\z/)

        dial = resolve_dial(digits)
        return nil unless dial

        national = digits.delete_prefix(dial)
        # 中国大陆座机在国际区号后偶尔保留长途前缀 0（如 +86 010 12345678），仅对合法座机形态去掉该 0。
        if dial == "86" && national.start_with?("0") && national[1..].to_s.match?(/\A(?:10|2\d|[3-9]\d{2})\d{7,8}\z/)
          national = national[1..].to_s
        end
        return nil if national.length < 4 || national.length > 12
        return nil unless valid_national?(dial, national)

        "+#{dial}#{national}"
      end

      # 从完整号码中剥离最长匹配的已收录国家区号；未知区号一律判为非法，避免误把随机数字当成国际号码。
      def resolve_dial(digits)
        data[:dial_lengths].each do |length|
          prefix = digits[0, length]
          return prefix if prefix && data[:countries].key?(prefix) && (digits.length - length).between?(4, 12)
        end
        nil
      end

      # 中国大陆号码的国家长度与结构校验：手机号为 1[3-9] 开头 11 位，座机为区号加 7–8 位本地号码。
      def valid_national?(dial, national)
        return true unless dial == "86"

        national.match?(/\A1[3-9]\d{9}\z/) ||
          national.match?(/\A(?:10|2\d|[3-9]\d{2})\d{7,8}\z/)
      end

      # 对规范化号码做元数据解析；无法解析时返回 nil。
      def analyze(value)
        e164 = normalize(value)
        return nil unless e164

        digits = e164.delete_prefix("+")
        dial = resolve_dial(digits)
        return nil unless dial

        entry = data[:countries].fetch(dial)
        national = digits.delete_prefix(dial)
        info = {
          "e164" => e164,
          "valid" => true,
          "country_code" => "+#{dial}",
          "dial" => dial,
          "iso2" => entry["iso2"],
          "country" => entry["name_en"],
          "country_zh" => entry["name_zh"],
          "national_number" => national,
          "international_format" => "+#{dial} #{national.scan(/.{1,3}/).join(' ')}"
        }.compact

        if dial == "86"
          if national.match?(/\A1[3-9]\d{9}\z/)
            prefix = national[0, 3]
            carrier = data[:mobile_prefixes][prefix] || {}
            info["line_type"] = "mobile"
            info["line_type_zh"] = "手机"
            info["carrier"] = carrier["carrier"] if carrier["carrier"]
            info["carrier_zh"] = carrier["carrier_zh"] if carrier["carrier_zh"]
            info["carrier_code"] = carrier["code"] if carrier["code"]
            info["mobile_prefix"] = prefix
          else
            area = national[/\A(?:10|2\d|[3-9]\d{2})/]
            region = data[:area_codes][area] || {}
            info["line_type"] = "landline"
            info["line_type_zh"] = "座机"
            info["area_code"] = "0#{area}"
            info["city"] = region["city_en"] if region["city_en"]
            info["city_zh"] = region["city_zh"] if region["city_zh"]
          end
        else
          info["line_type"] = "international"
          info["line_type_zh"] = "国际号码"
        end

        info
      end
    end
  end
end
