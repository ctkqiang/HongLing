# 内置数据说明

| 文件 | 来源 | 快照日期 | 许可 | 说明 |
| --- | --- | --- | --- | --- |
| `sites.json` | [sherlock-project/sherlock](https://github.com/sherlock-project/sherlock) 的 `sherlock_project/resources/data.json`（上游仓库标注 MIT） | 2026-12-20 | MIT | 481 个声明式站点规则，字段与 Sherlock 兼容：`url`、`urlProbe`、`urlMain`、`errorType`、`errorMsg`、`errorCode`、`regexCheck`、`request_method`、`request_payload`、`headers`、`isNSFW`。HongLing 未修改站点判定语义，只增加了 `{?}` 模板分隔符展开、WAF 门禁降级与原始响应元数据。 |
| `osint_framework.json` | [OSINT Framework](https://osintframework.com/)（上游仓库 [lockfale/OSINT-Framework](https://github.com/lockfale/OSINT-Framework) 的 `public/arf.json`） | 2026-12-20 | MIT | 33 个一级分类、1,170 个工具条目；外层加入来源、上游、许可与获取日期元数据，树结构保持原样。 |

两个文件都随 gem 打包，运行时不访问上游站点即可完成站点清单加载与目录浏览；实际扫描时只会请求各收集器明确声明的公开端点。上游清单可能随时间变化，可通过 `config.yaml` 的 `sites_file` 指向你自行更新的兼容清单。
