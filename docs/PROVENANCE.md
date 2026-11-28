# 生态定位与来源

LogHarbor 由这次本地开发从规范独立实现，使用 ADIF Developers Group 的 ADIF 3.1.8 数据模型。核心的解析协调、可表示性、匹配和合并逻辑使用 MoonBit；Node 端处理文件输入输出与 JSON 报告。

## 生态检索和功能交集

2026-11-28 对 Mooncakes 的 `adif`、`amateur radio`、`ham radio`、`ADIF export` 查询以及 GitHub 的 `adif language:MoonBit`、`ham radio language:MoonBit` 仓库查询均未发现直接对应包。选择主题前还对照了 Matrix Market、RDF canonicalization、CoNLL-U、Touchstone、OpenMetrics、OTIO 和离散事件框架的同类实现。

| 对象 | 交集 | LogHarbor 需要追加验收的能力 |
| --- | --- | --- |
| `Milky2018/xml` | ADX 底层的 XML 事件 | 实现 ADIF 文件结构、APP 和 USERDEF 映射、跨格式损失决策 |
| `adif-io` | 在 Python 中导入 ADI 和访问 QSO 字段 | MoonBit 同芯部署、双格式往返、歧义报告和字段级溯源 |
| QLog | 桌面日志管理中的 ADIF 读写与日志工作流 | 把数据交换与对比做成宿主可调用的无界面库，脚本与 Wasm 使用同一核心 |

检索结果是上述关键词、平台、日期的观察。以维护者的仓库作为功能对照来源。
[Mooncakes](https://mooncakes.io/) · [XML 实现](https://github.com/moonbit-community/xml-mbt) · [adif-io](https://pypi.org/project/adif-io/) · [QLog](https://github.com/foldynl/QLog)

## 依赖与标准数据

- 项目代码采用 Apache-2.0。运行依赖 `Milky2018/xml@0.6.1` 采用 Apache-2.0，经 Mooncakes 下载，项目内不携带它的代码。[依赖页面](https://mooncakes.io/docs/Milky2018/xml)
- `catalog/official_tables.mbt` 为程序使用的数据表，由 `catalog/generate_tables.py` 从官方资源的字段名、枚举、上下文和数值事实生成。规范说明该导出可用于生成程序数据。生成器固定原始 ZIP 的版本和 SHA-256，保留来源与复现入口。官方规范全文、原始 ZIP、官方测试文件和两份 XSD 使用时获取并缓存到忽略目录。[官方资源](https://www.adif.org.uk/318/ADIF_318_resources.htm)
- ADX 互操作测试工具为 Python 的 lxml/libxml2，在本地测试使用，运行库及 Node 命令行无需 Python。[lxml](https://lxml.de/)
- 示例数据为本项目自建的合成案例。
