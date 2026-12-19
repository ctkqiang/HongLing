# frozen_string_literal: true

module HongLing
  module Services
    # 根据 ASN 名称、ISP、组织名与注册域名推断“被动托管标签”。
    # 这些标签只作为证据字段呈现，不参与打分或价值判断；未命中的网络返回空数组。
    module HostingClassifier
      RULES = [
        ["cloud", /\b(amazon|aws|microsoft|azure|google|gcp|oracle cloud|alibaba|aliyun|tencent cloud|huawei cloud|ibm cloud)\b/i],
        ["hosting", /\b(digitalocean|ovh|hetzner|linode|akamai|vultr|leaseweb|choopa|contabo|m247|datacamp|scaleway|hetzner online|hostinger|godaddy|namecheap|cloudways)\b/i],
        ["cdn", /\b(cloudflare|akamai|fastly|cloudfront|stackpath|incapsula|imperva|quantil|wangsu|cdn77|edgio|limelight)\b/i],
        ["telecom", /\b(china telecom|china unicom|china mobile|verizon|at&t|comcast|ntt|level 3|cogent|telia|orange|vodafone|deutsche telekom|softbank|kddi|chinanet|cncgroup|cmnet)\b/i],
        ["education", /\b(university|college|institute of technology|ac\.uk|edu\.cn|school)\b/i],
        ["government", /\b(government|ministry|municipal|federal|gov\.|state of|city of)\b/i],
        ["research", /\b(research network|renater|geant|internet2|cernet|cerf|surfnet)\b/i]
      ].freeze

      module_function

      def tags(org: nil, isp: nil, domain: nil, country_code: nil)
        haystack = [org, isp, domain].compact.join(" ")
        found = RULES.filter_map { |tag, pattern| tag if haystack.match?(pattern) }
        found << "china" if country_code.to_s.upcase == "CN" || domain.to_s.downcase.end_with?(".cn")
        found.uniq
      end
    end
  end
end
