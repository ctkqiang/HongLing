# frozen_string_literal: true

# CI 辅助脚本：把 Minitest 的失败/错误段落转换成 GitHub Actions 注解。
# 这样公开仓库的 Actions 运行页面即使不登录查看原始日志，也能直接看到失败的测试名与断言差异。
# 用法：ruby tools/ci_annotate.rb test-output.log

path = ARGV[0] || "test-output.log"
text = if File.file?(path)
         File.read(path, encoding: "UTF-8", invalid: :replace, undef: :replace)
       else
         ""
       end

blocks = text.split(/\n(?=\s*\d+\)\s*(?:Failure|Error):)/)
             .select { |block| block.match?(/\A\s*\d+\)\s*(?:Failure|Error):/) }
             .map { |block| block.split(/\n\d+ runs,/, 2).first.strip }

if blocks.empty?
  tail = text.lines.last(60).join.strip
  blocks = [tail] unless tail.empty?
end

blocks.first(10).each do |block|
  title = block.lines.find { |line| line.include?("#") && line.include?("[test/") }&.strip || "Minitest failure"
  title = title.gsub("%", "%25").gsub("\r", "").gsub("\n", " ")[0, 200]
  message = block[0, 4000].gsub("%", "%25").gsub("\r", "%0D").gsub("\n", "%0A")
  puts "::error title=#{title}::#{message}"
end
