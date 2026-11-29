# LogHarbor

LogHarbor 是面向业余无线电通联日志的 MoonBit 交换库。它通过同一套数据模型处理 ADIF 3.1.8 的 ADI 和 ADX 文件，可嵌入现有工具，也可通过 Node 命令行离线运行。

- ADI 支持按块读入，解析后的完整记录可直接交给调用者。ADX 读写保留国际字符、用户字段以及应用字段的两个原始名称。
- 官方字段目录用于类型、枚举、导入兼容性和记录上下文检查。字段级问题附带记录索引和源行号。
- 互转前检查字符与标识是否可在目标格式表示。对有损文本转换，需要调用方显式选择政策，输出报告列出变动。
- 日志对比和合并保留原记录及字段来源。出现多个匹配候选或字段冲突时，默认留待复核。
- 档案筛选可按日期、模式、波段和台站生成子集，先预览索引和字段移除统计，再保存清理后的副本。

## 本地运行

需要 Git、MoonBit 和 Node.js。CI 使用 Moon CLI 0.1.20261021、moonc 0.10.17 和 Node.js 22。

```sh
git clone https://github.com/Bzdsrw-05/LogHarbor.git
cd LogHarbor
moon update
moon build host --target js --release
node scripts/logharbor.mjs inspect examples/field-log.adi
node scripts/logharbor.mjs validate examples/club-log.adx
node scripts/logharbor.mjs convert examples/field-log.adi _build/migrated.adx
node scripts/logharbor.mjs compare examples/field-log.adi examples/club-log.adx
node scripts/logharbor.mjs merge examples/field-log.adi examples/club-log.adx _build/merged.adx --report _build/merge.json
node scripts/logharbor.mjs scan examples/field-log.adi --band 20m --chunk 31
node scripts/logharbor.mjs stream-export examples/field-log.adi _build/band20.adi --band 20m
node scripts/logharbor.mjs archive examples/club-log.adx --preview --drop NOTES_INTL --group band
```

命令按扩展名识别格式，接受 `.adi`、`.adif`、`.adx`。输出路径须为新文件。归档时，`--allow` 和 `--drop` 接受逗号分隔列表。字段名含逗号时，使用可重复的 `--allow-field NAME` 或 `--drop-field NAME` 传入完整字段名。JSON 报告的记录序号从 0 开始，源行号从 1 开始。按波段筛选时，缺少 `BAND` 的记录按发射频率 `FREQ` 推断波段，导出保留原字段。

| 上述命令 | 可核对的结果 |
| --- | --- |
| `inspect`、`validate`、`convert` | ADI 和 ADX 示例各有 2 条记录。ADX 校验报告无问题。转换生成 `_build/migrated.adx`，可用 `inspect` 查看转换结果。 |
| `compare`、`merge` | 比较识别 `RST_SENT` 冲突。默认合并保留 4 条记录，字段来源写入 `_build/merge.json`。 |
| `scan`、`stream-export`、`archive` | `scan` 选中 2 条记录中的 1 条，导出的 ADI 只含该条记录。ADX 归档预览显示将移除 1 个 `NOTES_INTL` 字段。 |

`convert` 的 `exact` 是默认政策。`--policy ascii` 允许保留原文本的 ASCII 兼容表示，`--policy companions` 还允许以已有 ASCII 字段替代相应的国际字段，并在输出报告记录替换。标准或扩展字段中无法表示的数据会报出位置。ADI 应用字段存在多个可解释的下划线时，使用 `--program PROGRAMID` 明确所属程序。ADX 应用字段的两段名称无法在 ADI 中唯一复原时，默认拒绝转换。显式使用 `--allow-flat-app` 可选择拼接并报告原始名称。单独运行 `validate INPUT --export` 可定位导入可读但本版标准不允许新导出的值。

## 库入口

| 包 | 入口 |
| --- | --- |
| `model` | 带位置的 ADIF 文档与统一字段查找 |
| `adi` | `parse`、`write`、`Decoder::feed` 与 `Decoder::finish` |
| `adx` | `parse_file`、`write_file`，保留位置化应用标识 |
| `catalog` | `validate`、`band_for_frequency`、`known_field` |
| `exchange` | `adi_to_adx`、`adx_to_adi`、`project_adi` |
| `reconcile` | `analyze`、`merge`、时间容差与冲突政策 |
| `ledger` | `merge_files`，处理 USERDEF 编号与应用字段来源 |
| `stream` | `scan_adi`、`export_adi`，通过读写回调分块处理 |
| `curate` | `select`，档案筛选、字段脱敏与来源索引 |
| `host` | Node 薄适配层调用的 JavaScript 导出 |

从源码嵌入时，把本仓库和消费模块写入同一个 `moon.work`，再从消费模块导入所需包。独立消费者检查从当前 Git 提交取出源码，在干净工作区运行 ADI 解析、ADX 转换和字段校验。三个受测目标共用同一份消费代码。 [工作区示例](tools/check_consumer.py)

## 验证

```sh
moon fmt --check
moon test --target wasm
moon test --target wasm-gc
moon test --target js
moon build host --target js --release
python -m pip install lxml==6.1.1 adif-io==0.6.1
python tools/verify_standard.py --adi-oracle
python tools/count_runtime.py
python tools/check_consumer.py
```

`verify_standard.py` 核对官方 3.1.8 样例和两个 XSD 的 SHA-256，并分别验证 ADI 和 ADX 的同格式往返。官方样例各有 6,202 条记录。加上 `--adi-oracle` 可用 adif-io 0.6.1 对照 ADI 的非空字段值。ADX 由 libxml2 独立逐值校验，输入和输出均通过两份官方 XSD。为官方 ADI 样例指定 `--program Other` 后，生成的 ADX 通过两份 XSD，全部 6,202 条记录的字段名和值逐条一致。合成样例覆盖跨格式迁移、Unicode 降级阻断、默认保留冲突和分块输出失败回滚。运行不需要无线设备、在线电台服务或真实个人日志。

[标准行为与测试](docs/CONFORMANCE.md) · [生态和来源](docs/PROVENANCE.md) · [技术设计](docs/DESIGN.md)

项目代码采用 Apache-2.0。第三方组件与标准数据来源见来源说明。
