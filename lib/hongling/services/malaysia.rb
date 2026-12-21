# frozen_string_literal: true

require "cgi/escape"
require "date"

module HongLing
  module Services
    # 马来西亚公开记录与身份号码的离线解析工具：
    # * MyKad 12 位身份证号解析出生日期、州属/联邦直辖区与性别；
    # * SSM 12 位公司注册号解析实体类型；
    # * 提供轻量 HTML 文本提取，供公共记录页面解析使用。
    module Malaysia
      STATES = {
        "01" => "Johor",
        "02" => "Kedah",
        "03" => "Kelantan",
        "04" => "Malacca",
        "05" => "Negeri Sembilan",
        "06" => "Pahang",
        "07" => "Penang",
        "08" => "Perak",
        "09" => "Perlis",
        "10" => "Selangor",
        "11" => "Terengganu",
        "12" => "Sabah",
        "13" => "Sarawak",
        "14" => "Kuala Lumpur Federal Territory",
        "15" => "Labuan Federal Territory",
        "16" => "Putrajaya Federal Territory"
      }.freeze

      STATES_ZH = {
        "01" => "柔佛",
        "02" => "吉打",
        "03" => "吉兰丹",
        "04" => "马六甲",
        "05" => "森美兰",
        "06" => "彭亨",
        "07" => "槟城",
        "08" => "霹雳",
        "09" => "玻璃市",
        "10" => "雪兰莪",
        "11" => "登嘉楼",
        "12" => "沙巴",
        "13" => "砂拉越",
        "14" => "吉隆坡联邦直辖区",
        "15" => "纳闽联邦直辖区",
        "16" => "布城联邦直辖区"
      }.freeze

      SSM_ENTITY_TYPES = {
        "01" => "Local Company",
        "02" => "Foreign Company",
        "03" => "Business Entity",
        "04" => "Local Limited Liability Partnership (LLP)",
        "05" => "Foreign Limited Liability Partnership (LLP)",
        "06" => "Local Liability Partnership for Professional Practice"
      }.freeze

      SSM_ENTITY_TYPES_ZH = {
        "01" => "本地公司",
        "02" => "外国公司",
        "03" => "商业实体",
        "04" => "本地有限责任合伙（LLP）",
        "05" => "外国有限责任合伙（LLP）",
        "06" => "专业执业本地有限责任合伙"
      }.freeze

      module_function

      # 去掉分隔符并校验 12 位马来西亚身份证号（MyKad/IC）。
      def normalize_ic(value)
        digits = value.to_s.gsub(/[^0-9]/, "")
        digits.length == 12 ? digits : nil
      end

      # 解析 MyKad：YYMMDD-PB-###G。年份按当前世纪推断，避免把 1990 年代出生者误判为 2090 年。
      def parse_mykad(value, today: Date.today)
        ic = normalize_ic(value)
        return nil unless ic

        year = infer_year(ic[0, 2].to_i, today.year)
        month = ic[2, 2].to_i
        day = ic[4, 2].to_i
        birth_date = begin
          Date.new(year, month, day)
        rescue ArgumentError
          return nil
        end
        return nil if birth_date > today

        state_code = ic[6, 2]
        {
          "ic" => ic,
          "birthday" => birth_date.iso8601,
          "birth_year" => year,
          "birth_month" => month,
          "birth_day" => day,
          "state_code" => state_code,
          "state" => STATES[state_code] || "Unknown State",
          "state_zh" => STATES_ZH[state_code] || "未知州属",
          "gender" => ic[11].to_i.even? ? "female" : "male",
          "gender_zh" => ic[11].to_i.even? ? "女性" : "男性",
          "identifier" => ic[8, 4]
        }
      end

      def infer_year(two_digit_year, current_year)
        current_two = current_year % 100
        two_digit_year <= current_two ? 2000 + two_digit_year : 1900 + two_digit_year
      end

      # 解析 SSM 12 位注册号并推导实体类型代码（第 5-6 位）。
      def parse_ssm(value)
        digits = value.to_s.gsub(/[^0-9]/, "")
        return nil unless digits.length == 12

        code = digits[4, 2]
        {
          "ssm_number" => digits,
          "entity_code" => code,
          "entity_type" => SSM_ENTITY_TYPES[code] || "Unknown Entity",
          "entity_type_zh" => SSM_ENTITY_TYPES_ZH[code] || "未知实体类型",
          "known_entity" => SSM_ENTITY_TYPES.key?(code)
        }
      end

      # 把 HTML 片段转为压缩后的纯文本，用于公共记录页面的模糊匹配。
      def strip_html(html)
        text = html.to_s.gsub(/<script\b.*?<\/script>/mi, " ").gsub(/<style\b.*?<\/style>/mi, " ")
        CGI.unescapeHTML(text.gsub(/<[^>]+>/, " ")).gsub(/\s+/, " ").strip
      end

      # 生成可供人工打开的公开查询页面链接。
      def manual_url_for(kind, query)
        encoded = CGI.escape(query.to_s)
        case kind.to_sym
        when :semak_mule then "https://semakmule.rmp.gov.my/"
        when :sspi then "https://sspi.imi.gov.my/sspi/index.php?page=sspi/bm"
        when :sprm then "https://www.sprm.gov.my/index.php?page_id=96"
        when :wanted then "https://www.rmp.gov.my/orang-dikehendaki"
        when :ecourt then "https://efs.kehakiman.gov.my/EJudgmentWeb/"
        when :ssm then "https://www.ssm.com.my/"
        when :company then "https://malaysiayp.com/?s=#{encoded}&location-address=&a=true"
        when :bnm then "https://www.bnm.gov.my/financial-consumer-alert-list"
        else ""
        end
      end
    end
  end
end
