# 内置数据说明

| 文件 | 来源 | 快照日期 | 许可 | 说明 |
| --- | --- | --- | --- | --- |
| `platforms.yaml` | HongLing 内置定义 + [sherlock-project/sherlock](https://github.com/sherlock-project/sherlock) 的 `sherlock_project/resources/data.json`（上游仓库标注 MIT）+ [OSINT Framework](https://osintframework.com/) | 2026-12-20 | MIT | **运行时唯一平台清单**：共 492 个条目 —— 482 个全球平台规则（481 个 Sherlock 兼容站点 + 声明为 `manual_gated` 的 Facebook）与 10 个中国平台处理器（handler：weibo、wechat、xiaohongshu、douyin、bilibili、zhihu、tieba、juejin、csdn、gitee）。每个条目的 URL 模板、`search_url`、搜索 dork、判定类型、门禁/不存在标记都写在 YAML 中，用户可在 `~/.config/hongling/platforms.yaml` 覆盖或追加。 |
| `sites.json` | [sherlock-project/sherlock](https://github.com/sherlock-project/sherlock) 的 `sherlock_project/resources/data.json`（上游仓库标注 MIT） | 2026-12-20 | MIT | 481 个声明式站点规则的原始上游快照，仅在维护者运行 `tools/build_platforms_yaml.rb` 更新 `platforms.yaml` 的全球站点部分时使用（运行时不再读取）：`url`、`urlProbe`、`urlMain`、`errorType`、`errorMsg`、`errorCode`、`regexCheck`、`request_method`、`request_payload`、`headers`、`isNSFW`。HongLing 未修改站点判定语义，只增加了 `{?}` 模板分隔符展开、`{username}` 占位符兼容、WAF 门禁降级与原始响应元数据。 |
| `osint_framework.json` | [OSINT Framework](https://osintframework.com/)（上游仓库 [lockfale/OSINT-Framework](https://github.com/lockfale/OSINT-Framework) 的 `public/arf.json`） | 2026-12-20 | MIT | 33 个一级分类、1,170 个工具条目；外层加入来源、上游、许可与获取日期元数据，树结构保持原样。 |

三个文件都随 gem 打包，运行时不访问上游站点即可完成平台清单加载与目录浏览；实际扫描时只会请求各收集器明确声明的公开端点。上游清单可能随时间变化：调整某个平台的 URL、搜索链接或 dorks，或新增平台，只需在配置目录放置 `platforms.yaml`（或通过 `platforms_file` / `--platforms-file` 指定）；只有升级 Sherlock 快照时才需要维护者运行 `ruby tools/build_platforms_yaml.rb`。
