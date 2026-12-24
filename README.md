# moontlsh

纯 MoonBit 的 TLSH v4 相似性指纹库和本地文件比较工具。输入可以是任意二进制数据。库只使用 MoonBit 标准库，支持 `wasm-gc`、`wasm`、`js` 和 `native`。CLI 通过标准库的异步文件接口分块读取文件，仅在 native 上构建。

## 快速运行

安装 MoonBit 工具链并运行 `moon version --all` 查看 `moonc` 版本。项目使用 `1.0.0-rc1+3c0520448` 开发和测试，CI 固定使用该版本。命令行示例使用 native 后端，需要本机 C 工具链。[MoonBit 安装说明](https://www.moonbitlang.com/download/)

```sh
git clone https://github.com/yiii0012/moontlsh.git
cd moontlsh
moon check
moon test
moon run examples/demo
moon run cmd/moontlsh --target native -- hash builder.mbt
moon run cmd/moontlsh --target native -- search cmd digest.mbt --top 3
```

[示例](examples/demo/main.mbt) 生成 1024 字节数据，替换其中 4 字节，分块计算指纹后保存并恢复索引。用修改版检索可得到以下结果。

```text
distance 4
0  edited
4  original
```

分数越低越相似。不同文件可能得到相同指纹，距离 0 也不能证明文件相同。用于去重时请再逐字节核实。阈值应根据自己的样本选择。

## 使用库

在使用方项目根目录添加 [Mooncakes 依赖](https://mooncakes.io/docs/yiii0012/moontlsh)。

```sh
moon add yiii0012/moontlsh@0.1.5
```

在使用方的 `moon.pkg` 中导入库。完整接口见 [pkg.generated.mbti](https://github.com/yiii0012/moontlsh/blob/main/pkg.generated.mbti)。

```moonbit
import {
  "yiii0012/moontlsh" @tlsh,
}
```

```moonbit
fn compare(data : Bytes, other : BytesView) -> Int32 raise @tlsh.TlshError {
  let b = @tlsh.TlshBuilder::new()
  let split = data.length() / 2
  b.update(data[:split])
  b.update(data[split:])
  let digest = b.finish()
  let other_digest = @tlsh.hash(other)
  digest.diff(other_digest, no_length=true)
}
```

- `hash` 和 `TlshBuilder::new` 用 `profile=Long` 等参数选择规格。`update` 接受空块、任意切片和单字节输入。状态只保存计数、校验和、累计长度及前 4 个字节。`finish()` 可重复调用，之后仍可追加数据。
- 默认最少 50 字节。`finish(conservative=true)` 或 `hash(data, conservative=true)` 提高到 256 字节。非空有效桶数必须严格超过一半。错误分别为 `TooShort` 和 `LowComplexity`。超过上游长度表上界 4,224,281,216 字节时，`update` 抛出 `TooLong` 并保留此前状态。
- `Digest::parse` 接受大写 `T1` 前缀或无前缀十六进制，十六进制数字不区分大小写。格式不合法及 `TNULL` 返回 `InvalidDigest`。`to_hex(legacy=true)` 去除前缀。`to_bytes` 与 `Digest::from_bytes` 按显示顺序直接转换，不包含前缀。解析只检查格式，无法证明指纹来源。
- `diff` 默认包含长度惩罚。`no_length=true` 只省略长度分量。不同规格之间的比较或混合建树会抛出 `ProfileMismatch`。

| Profile | CLI 规格 | 二进制字节 | 无前缀字符 | 含 T1 字符 |
|---|---|---:|---:|---:|
| Standard | 128:1 | 35 | 70 | 72 |
| Buckets128Checksum3 | 128:3 | 37 | 74 | 76 |
| Buckets256Checksum1 | 256:1 | 67 | 134 | 136 |
| Long | 256:3 | 69 | 138 | 140 |

每个指纹包含校验和、1 字节长度码、1 字节四分位比值和每桶 2 位的主体。部分上游工具仅识别默认规格或要求扩展规格省略前缀。

## 检索与聚类

```moonbit
fn neighbors(a : @tlsh.Digest, b : @tlsh.Digest) -> Array[@tlsh.Hit] raise @tlsh.TlshError {
  let tree = @tlsh.VpTree::new([
    { label: "a", digest: a },
    { label: "b", digest: b },
  ])
  let restored = @tlsh.VpTree::restore(tree.snapshot())
  restored.top_k(a, 10, threshold=30)
}
```

- `within(query, threshold)` 包含等于阈值的结果。`top_k(query, k)` 也能同时限制阈值。结果按分数升序排列，同分按输入下标排序。重复标签与重复指纹均保留。非正 k 或负阈值返回空结果。
- `clusters(threshold)` 返回阈值图的连通分量，成员为原始下标，保留单例。分组具有传递性，同组两端的距离可能超过阈值。
- `snapshot()` 生成版本为 `moontlsh/v1` 的 JSON，保存标签、指纹和长度模式。加载时接受文件开头的单个 UTF-8 BOM，并校验版本与条目，再重建树。无效快照返回 `InvalidSnapshot`。

TLSH 的长度码差 1 时罚 1，差 2 时罚 24，因此不能直接依赖原始分数的三角不等式。建树时把各个 2 位桶的绝对差、长度码与两组比值的环形距离、校验和是否不同相加。忽略长度模式去掉长度项。这个和满足三角不等式，且每项都不超过对应的 TLSH 惩罚。查询时只在这个下界能排除整棵子树时剪枝，最终排序和筛选都使用完整分数。

树按中位排名切分，存储空间 O(n)，当前逐层排序的建树时间 O(n log² n)。查询效率取决于数据和阈值，最坏需访问全部指纹。有限额的 Top-K 用大小受限的堆，返回全部命中时只在遍历结束后排序一次。聚类在遍历邻域时直接收集成员，重复指纹共享一次邻域查询。

## 命令行

`moon build --target native --release` 生成可执行文件。Windows 下为 `_build/native/release/build/cmd/moontlsh/moontlsh.exe`。以下示例假设该程序在 PATH 中，也可以把 `moontlsh` 换成 `moon run cmd/moontlsh --target native --`。

可运行 `moontlsh --help` 或 `moontlsh compare --help` 查看命令和参数。若文件名与选项同名，将它放在独立的 `--` 之后。

```sh
moontlsh hash builder.mbt
moontlsh hash cmd --profile 256:3 --legacy
moontlsh diff builder.mbt digest.mbt --no-length
moontlsh compare cmd
moontlsh compare cmd examples --threshold 300
moontlsh search cmd digest.mbt --top 5
moontlsh index cmd fingerprints.json --no-length
moontlsh query fingerprints.json digest.mbt --threshold 300 --top 3
moontlsh query-digest fingerprints.json T1A411E2663F0E4698F795A1562240DC2DD55CE12D93C69B1CAA230498F2FB273A7E07AC --top 3
moontlsh cluster cmd --threshold 30
```

| 命令 | 标准输出 |
|---|---|
| `hash FILE或DIR` | 每行一个 JSON 数组 `[路径, 指纹]` |
| `diff FILE FILE` / `score HEX HEX` | 文件间或已编码指纹间的整数距离 |
| `compare DIR [DIR]` | 单目录每对仅一次，双目录两侧配对，每行 `[路径, 路径, 距离]` |
| `search DIR FILE` / `query SNAPSHOT FILE` / `query-digest SNAPSHOT HEX` | 每行 `[距离, 路径]`，默认前 10 条，仅给阈值时返回全部命中 |
| `index DIR SNAPSHOT` | 输出条目数。快照写完后一次性移入目标路径，拒绝覆盖已有文件 |
| `cluster DIR --threshold N` | 每行一个分组的路径数组 |

指定 `compare --threshold N` 时，只输出距离不超过 N 的文件对，仍按左右路径排列。阈值为 0 时按指纹分组，直接查找零距离的文件对。`query-digest` 直接使用 TLSH 十六进制指纹查询已保存的快照，支持带或不带 `T1` 前缀。指纹规格须与快照一致。

目录扫描递归包含隐藏文件，跳过符号链接、特殊文件和快照暂存文件，按路径排序。快照暂存文件名形如 `.moontlsh-<32 个十六进制字符>.tmp`。短文件、超长文件和低复杂度文件会在标准错误中说明并跳过。单文件失败、读写失败或参数错误会以非零状态退出。`diff`、`search` 和 `query` 的文件输入须指向普通文件，程序会在尝试读取前拒绝管道等特殊文件。查询快照时自动采用建树时的规格和长度模式。以 `--` 开头的文件名请放在独立的 `--` 后面。

## 源码结构

| 路径 | 用途 |
|---|---|
| `builder.mbt`, `tables.mbt` | 流式编码、桶计数和 TLSH 查表 |
| `digest.mbt`, `distance.mbt` | 指纹序列化和距离计算 |
| `index.mbt`, `snapshot.mbt` | VP-Tree 检索、聚类和快照 |
| `cmd/moontlsh/`, `examples/demo/` | 本地文件 CLI 和可运行示例 |
| `*_test.mbt`, `tools/` | 核心回归测试、CLI 和发布包检查、上游差分验证 |

## 验证与上游来源

```sh
moon fmt --check
moon check --target wasm-gc,wasm,js,native --deny-warn
moon build --target wasm-gc,wasm,js,native
moon test --target wasm-gc,wasm,js,native
moon test --target wasm-gc --enable-coverage
moon coverage report -f full_summary
moon build --target native --release
python tools/smoke.py
python tools/package_smoke.py
git clone --depth 1 --branch 4.9.3 https://github.com/trendmicro/tlsh.git .reference
python tools/reference.py
```

验证脚本使用 Git 和 Python 3 标准库。发布包检查确认归档只包含 Git 跟踪的文件、保留许可证和上游声明，并从解压后的包运行示例。若已有上游仓库，可跳过克隆并用 `python tools/reference.py 仓库路径` 指定位置。

差分脚本从固定提交的 Git 对象提取原始字节，避免自动换行转换。测试四种规格的 `len.out_EXP` 与 `len/xlen.xref.scores_EXP`，共核对 314 条指纹和 24,338 条分数。[上游期望输出](https://github.com/trendmicro/tlsh/tree/4.9.3/Testing/exp)

本项目使用 [Apache-2.0](LICENSE)。参考 [Trend Micro TLSH 4.9.3](https://github.com/trendmicro/tlsh/tree/2cb6a04fa5bec627a3c255aec7fb6c622fa2960a)，上游提供 [Apache 或 BSD 双许可](https://github.com/trendmicro/tlsh/blob/4.9.3/LICENSE)，此处采用 Apache-2.0，见 [NOTICE](NOTICE)。Pearson 置换表、长度表、窗口映射、量化、编解码与距离规则依据上游 C++ 实现移植。测试中的部分指纹与分数取自该版本期望输出。仓库源码不分发上游样本文本。MoonBit 流式接口、VP-Tree、快照、聚类和 CLI 在本项目中实现。
