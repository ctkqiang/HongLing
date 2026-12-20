# frozen_string_literal: true

# 维护者工具：从 data/sites.json（Sherlock 快照）重建 data/platforms.yaml 中的全球站点条目，
# 同时保留文件中已有的非 Sherlock 平台（Facebook、10 个中国平台与用户/维护者自定义条目）。
#
# 运行时红绫只读取 data/platforms.yaml，不再依赖 sites.json；该脚本仅用于升级 Sherlock 快照：
#   ruby tools/build_platforms_yaml.rb

require "json"
require "set"
require "yaml"

ROOT = File.expand_path("..", __dir__)
SITES_PATH = File.join(ROOT, "data", "sites.json")
PLATFORMS_PATH = File.join(ROOT, "data", "platforms.yaml")
RETRIEVED_AT = "2026-12-20"

HEADER = <<~TEXT
  # 红绫（HongLing）统一平台清单。
  # 这是所有平台（全球社交站点、中国平台与用户自定义平台）的唯一声明式来源；运行时由
  # HongLing::Collectors::Platforms::Manifest 读取，并与用户配置目录下的 platforms.yaml 合并。
  #
  # 覆盖与新增（无需改代码）：
  #   1. 复制本文件到 ~/.config/hongling/platforms.yaml（或在 config.yaml 设置 platforms_file / 使用 --platforms-file）。
  #   2. 只写你要修改或新增的条目即可：同 id 深度合并（例如只改 url、search_url、dorks、enabled），新 id 追加。
  #   3. enabled: false 可停用某个平台。
  #
  # 平台分组：
  #   group: global     —— 兼容 Sherlock 的声明式站点检查（status_code / message / response_url）；manual_gated: true 时仅人工核验。
  #   group: cn_social  —— 中国平台处理器（handler: weibo/wechat/... 使用内置专用逻辑，配置均来自本文件）。
  #   group: custom     —— 用户自定义平台（无需 handler，由 GenericPlatform 按 strategy: link_only / web_probe / api_json 执行）。
  #
  # 模板占位符：
  #   全球站点 url / urlMain / urlProbe 支持 Sherlock 的 {} 或 {username}；search_url 与 dorks 的 url 模板可用 {query} 或 {username}。
  #   全球平台声明 manual_gated: true 时不发起探测，只输出带 search_url 与 dorks 的 GATED_MANUAL（例如 Facebook）。
  #   中国与自定义平台可用 {handle}（去掉 @ 的原始输入）、{handle_enc} / {query}（URL 编码）、{handle_path}（路径编码）、
  #   {uid}、{user_id} 以及各处理器补充的变量；dork 的 query 字段会按引擎自动编码成搜索链接。
  #   没有匹配内置 handler 的 cn_social/custom 新平台由 GenericPlatform 按 strategy（link_only / web_probe / api_json）执行。
TEXT

def slugify(name, used)
  base = name.to_s.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "")
  base = "site" if base.empty?
  candidate = base
  suffix = 2
  while used.include?(candidate)
    candidate = "#{base}_#{suffix}"
    suffix += 1
  end
  used << candidate
  candidate
end

def build_global_entry(name, definition, used_ids)
  entry = {
    "id" => slugify(name, used_ids),
    "name" => name,
    "group" => "global",
    "enabled" => true,
    "url" => definition["url"].to_s,
    "url_main" => definition["urlMain"].to_s,
    "error_type" => Array(definition["errorType"] || "status_code").map(&:to_s),
    "source" => "sherlock"
  }
  entry["probe_url"] = definition["urlProbe"].to_s if definition["urlProbe"]
  entry["error_msg"] = Array(definition["errorMsg"]).map(&:to_s) if definition["errorMsg"]
  entry["error_code"] = Array(definition["errorCode"]).map(&:to_i) if definition["errorCode"]
  entry["error_url"] = definition["errorUrl"].to_s if definition["errorUrl"]
  entry["regex"] = definition["regexCheck"].to_s if definition["regexCheck"]
  entry["method"] = definition["request_method"].to_s.upcase if definition["request_method"]
  entry["payload"] = definition["request_payload"] if definition["request_payload"]
  entry["headers"] = definition["headers"] if definition["headers"].is_a?(Hash) && !definition["headers"].empty?
  entry["nsfw"] = true if definition["isNSFW"] == true
  entry["username_claimed"] = definition["username_claimed"].to_s if definition["username_claimed"]
  entry
end

existing_doc = YAML.safe_load(File.read(PLATFORMS_PATH), permitted_classes: [Date, Time], aliases: true)
preserved = Array(existing_doc["platforms"]).reject do |entry|
  entry["group"] == "global" && entry["source"] == "sherlock"
end
used_ids = Set.new(preserved.map { |entry| entry["id"].to_s })
global_entries = []
JSON.parse(File.read(SITES_PATH)).each do |name, definition|
  next if name.start_with?("$") || !definition.is_a?(Hash)

  global_entries << build_global_entry(name, definition, used_ids)
end

document = {
  "version" => 1,
  "source" => "https://osintframework.com/ + https://github.com/sherlock-project/sherlock + HongLing built-in platform definitions",
  "retrieved_at" => RETRIEVED_AT,
  "platforms" => preserved + global_entries
}

yaml = YAML.dump(document, line_width: 140)
File.write(PLATFORMS_PATH, "#{HEADER}#{yaml}")
puts "platforms=#{document['platforms'].length} builtin=#{preserved.length} global=#{global_entries.length} bytes=#{File.size(PLATFORMS_PATH)}"
