# Kikoeta Transl

<img src="logo/logo.png" alt="Kikoeta Transl logo" width="128">

[Kikoeta](https://github.com/chenflxs/kikoeta) 的跨端听写与翻译伴侣（支持 Windows 桌面端与 Android 移动端）：将音视频或已有字幕处理为带时间轴的歌词 / 字幕，并导出或同步给 Kikoeta 与 [Kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS) 使用。

[![GitHub release](https://img.shields.io/github/v/release/chenflxs/kikoeta-transl?display_name=tag&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC)](https://github.com/chenflxs/kikoeta-transl/releases) [![License](https://img.shields.io/github/license/chenflxs/kikoeta-transl)](LICENSE) [![Flutter](https://img.shields.io/badge/Flutter-Windows%20%7C%20Android-02569B?logo=flutter)](https://flutter.dev/) [![Python](https://img.shields.io/badge/Python-3.10%2B-3776AB?logo=python&logoColor=white)](https://www.python.org/)

> [!NOTE]
> 本项目也可作为独立字幕翻译器使用；但如果不需要配合 Kikoeta，更推荐使用 [VoiceTransl](https://github.com/shinnpuru/VoiceTransl)。

[核心特点](#核心特点) · [功能概览](#功能概览) · [快速开始](#快速开始) · [下载与模型配置](#下载与模型配置) · [Android 端性能推荐](#android-端性能推荐) · [与 Kikoeta 及 LLS 联动](#与-kikoeta-及-lls-联动) · [开发说明](#开发说明)

## 核心特点

- **音视频与字幕全流程处理**：支持音频、视频及 `SRT`、`LRC`、`VTT`、`ASS`、`SSA` 字幕。音视频可自动听写并生成时间轴（CrispASR 支持词级对齐，sherpa-onnx 支持 VAD 分段与时间轴去重叠），已有字幕保留原时间轴。
- **双平台独立引擎架构**：Windows 桌面端提供 Python 后端，**优先使用 CrispASR 引擎**（`sherpa-onnx` 仅作为无独显时的纯 CPU 兜底）；Android 移动端内置纯 Dart 引擎（`kt_engine`），默认采用 `sherpa-onnx`、`Silero VAD` 与原生 `MediaCodec` 音频解码，无需 Python 或完整 FFmpeg。
- **在线与本地模型灵活切换**：矫正和翻译均支持在线 OpenAI 兼容服务或本地 `llama.cpp`（GGUF）模型（桌面端）；本地模型会在任务开始时自动启动，结束后自动关闭。
- **内置质量复核与防漏译机制**：文本矫正采用差量校订并输出复核报告记录修改与待回听条目；翻译会自动检查空结果、照抄原文及日译中残留假名，并逐条补译最多 3 次。
- **多格式导出与 Kikoeta 生态闭环**：支持同时导出多种字幕格式与精细化 LRC 排版，并通过远程 HTTP API 或 Android 本机 AIDL/IPC 通道与 Kikoeta 客户端、Kikoeta-LLS 远程歌词库及自建站写回深度联动。

```text
音视频 → 转码 → 听写 → [矫正] → [翻译] → LRC / SRT / VTT / ASS
字幕   → 解析 ──────→ [矫正] → [翻译] → LRC / SRT / VTT / ASS
```

## 功能概览

### 听写、矫正与翻译

- **多格式输入与对齐**：导入音频、视频，以及 `SRT`、`LRC`、`VTT`、`ASS`、`SSA` 字幕；音视频支持词级强制对齐，可在听写参数中按需开关。
- **按需启停本地模型**：矫正和翻译可分别选择在线服务或本地 Llama；两项都使用本地模型时会共用所选模型会话，任务运行期间自动启动、结束后自动关闭。
- **上下文文本矫正**：根据识别文本和上下文修正错词，不能确定的内容保留原文，并在任务工作缓存中保存 `.correction.json` 矫正记录（含修改前后文本、待回听条目和时间轴问题）。工作缓存清理后记录会同步删除；文字矫正不会重新听音频或重新对齐时间轴，未修改的条目也不代表已经回听确认。
- **漏译检测与补译**：翻译会检查空结果、直接复制原文和日译中时残留的假名，并对疑似漏译条目逐条补译，最多 3 次；仍未译出时保留现有文本（空结果保留原文），继续导出歌词。同一输出目录共用 `未翻译记录.txt`，按处理顺序追加歌词文件、条目序号、时间和原文/输出文本。纯喘息可以保留原样。

### 多格式导出与缓存管理

- **多格式同时导出**：支持同时勾选并导出 `LRC`、`SRT`、`VTT`、`ASS` 多种格式；内容模式支持目标语言单语、译文在前双语、原文在前双语。
- **LRC 精细化选项**：LRC 支持配置时间戳精度（2 位百分秒 / 3 位毫秒）以及双语排版方式（同行拼接 / 同时间戳双行）；双语 SRT 在同一字幕块中换行。
- **成果与缓存管理**：「最近」页可查看并打开已记录的翻译成果，按任务清理 GalTransl 缓存，或删除单条 / 全部最近记录，同时保留已记录的导出成果和独立的 Kikoeta 歌词缓存。

### 桌面与移动端体验

- **Windows 桌面端与自动保存**：提供 Windows 桌面应用（支持系统托盘）；离开模型、听写参数、模型参数、输出或设置页时，未保存的改动会自动保存。
- **Android 移动端三 Tab 界面**：提供「任务」「最近」「配置」三 Tab 正式 UI，内置全量听写参数、API 与 LLS 配置页、Kanaria v1.0 / Haas-ja-v1.5 预设、应用内模型下载管理及 GalTransl 默认词典；音频解码直接调用原生 `MediaCodec`，校订与翻译复用纯 Dart 引擎管线。
- **统一工具/模型快下与更新检查**：「设置」页与「模型」页支持 FFmpeg、CrispASR、`sherpa-onnx` 及对应模型的一键检测与下载安装（含校验与失败回滚），并提供项目仓库入口与应用新版本检查（发现更新后可进入发布页下载）。
- **单工作流与断点恢复**：同时处理一个工作流，工作流内按顺序处理多个文件。支持通过 API 暂存、插队和恢复；引擎重启后可从检查点恢复未完成工作流。
- **多语言界面**：界面支持简体中文、繁体中文、英语、日语和俄语，可在「设置 → 界面与服务 → 界面语言」切换或跟随系统；英语、日语和俄语为 beta，不影响源语言和翻译目标。

## 快速开始

1. **配置模型**：在「模型」页配置听写模型，以及矫正、翻译使用的在线服务或本地模型。只处理已有字幕时无需听写资源。
2. **调整参数**：在「听写参数」「模型参数」和「字典」页调整需要的参数；源语言与目标语言按实际内容选择。
3. **选择输出并运行**：在「输出」页选择目录和格式，在「任务」页添加文件并开始处理。桌面任务可关闭矫正或翻译；Kikoeta 经远程 API 提交的任务可传 `flags.enable_correct`，未传时沿用服务端设置（默认启用），听写出现损坏字符时也会尝试自动矫正。未配置有效矫正模型且没有可用的翻译模型回退时，自动跳过矫正并继续翻译。
4. **查看结果**：在任务页查看进度、导出日志，或在「最近」页打开已记录的翻译成果。关闭翻译的任务不写入新的最近翻译记录。

<details>
<summary>输出命名、目录与缓存规则</summary>

- **输出目录**：本地文件默认输出到输入文件所在目录，可在「输出」页指定其他目录。经 URL / Base64 提交的远程文件输出到任务工作目录，客户端应通过 API 下载。
- **文件后缀**：翻译输出默认带目标语言后缀，例如 `song.zh.lrc`、`song.zh-tw.srt`；只矫正时使用 `.fix`，两项都关闭时不添加后缀。指定 `output.suffix` 可覆盖自动后缀。同一路径的导出文件会被覆盖。
- **工作缓存与报告**：`engine/work/{job_id}/` 保存任务工作文件；其中 `gt/reports/` 保存矫正和 ASR 重复符号处理记录，不列入成果下载。疑似漏译记录 `未翻译记录.txt` 保存在输出目录，并列入输出列表。
- **清理范围**：「删除缓存」只清理 GalTransl 工作缓存；「删除记录」还会清理该任务的其他工作文件及最近索引，保留索引中记录的成果文件。运行或暂存中的任务不能清理。关闭 `output.keep_gt_cache` 会在处理结束时删除 GalTransl 工作缓存及其中的报告。

</details>

## 下载与模型配置

部分组件和模型体积较大，需要单独下载并放到程序目录下对应的文件夹：

### 基础组件

| 资源 | 放置位置 | 快速链接 |
| --- | --- | --- |
| `ffmpeg`、`ffprobe` | `bin/ffmpeg/` | [FFmpeg 下载页](https://ffmpeg.org/download.html)（也可在桌面端「设置」页一键下载） |
| `CrispASR` 可执行文件 | `bin/crispasr/` | [CrispASR Releases](https://github.com/CrispStrobe/CrispASR/releases)（也可在「设置」页直接检测并下载推荐包） |
| `sherpa-onnx` 与 `Silero VAD`（Windows 兜底可选） | `bin/sherpa-onnx/` | [sherpa-onnx Releases](https://github.com/k2-fsa/sherpa-onnx/releases)（Windows 端仅作无独显兜底；支持在应用内一键安装运行库与 `silero_vad.onnx`） |
| 本地翻译模型与 `llama-server`（可选） | `bin/llama/` | [llama.cpp Releases](https://github.com/ggml-org/llama.cpp/releases) |

将 `ffmpeg.exe`、`ffprobe.exe` 放入 `bin/ffmpeg/`，并将 CrispASR 发布包中的 `crispasr.exe` 放入 `bin/crispasr/`。也可以将 `ffmpeg` 安装到系统 `PATH`；只处理已有字幕时不需要 CrispASR 或 `sherpa-onnx`。桌面端 `sherpa-onnx` 目录说明见 [`bin/sherpa-onnx/README.md`](bin/sherpa-onnx/README.md)。

### ASR 与时间轴对齐模型

Windows 桌面端**优先使用 CrispASR（GGUF）**，`sherpa-onnx` 仅作为无独显时的纯 CPU 兜底方案。使用 CrispASR 时，请将下表中的 `.gguf` 文件放进 `bin/crispasr/`（不要下载 Safetensors 权重），或在应用内直接快下：

| 状态 / 用途 | 建议模型与文件 | 魔搭 | Hugging Face |
| --- | --- | --- | --- |
| **推荐**：日语听写与原生时间戳（需 CrispASR `v0.8.50+`） | `Haas-ja v1.5`；推荐 `haas-ja-v1.5-q8_0.gguf`（约 626 MB，精度最高），轻量可选 `haas-ja-v1.5-q4_k.gguf`（约 386 MB） | [搜索同名 GGUF](https://modelscope.cn/models?name=Haas-ja-v1.5-GGUF) | [模型页](https://huggingface.co/cstr/Haas-ja-v1.5-GGUF) |
| **已过时**（旧版兼容）：日语动漫 / Galgame 听写 | `qwen3-asr-1.7b-ja-anime-q4_k.gguf`（约 1.5 GB，不再推荐新用户使用） | [搜索同名 GGUF](https://modelscope.cn/models?name=qwen3-asr-1.7b-ja-anime-GGUF) | [模型页](https://huggingface.co/cstr/qwen3-asr-1.7b-ja-anime-GGUF) |
| **已过时**（旧版兼容）：Qwen3 字词级时间轴 | `qwen3-forced-aligner-0.6b-q4_k.gguf`（约 0.5 GB，仅配合旧版 Qwen3-ASR 使用） | [搜索同名 GGUF](https://modelscope.cn/models?name=qwen3-forced-aligner-0.6b-GGUF) | [模型页](https://huggingface.co/cstr/qwen3-forced-aligner-0.6b-GGUF) |

推荐使用 **`Haas-ja v1.5`**：在「模型」页选择对应 `.gguf` 文件，`backend` 选择 `haas`，源语言选择 `ja`；该模型自带原生时间戳，无需额外挂载 Forced Aligner。旧版 `qwen3-asr-1.7b-ja-anime` 与 `qwen3-forced-aligner-0.6b` 已标记为过时，仅保留旧版兼容（如仍需使用，`backend` 选择 `qwen3-1.7b`）。

使用 **sherpa-onnx**（Windows 端仅建议在无独立显卡时作为兜底使用；Android 端默认使用）时，推荐使用以下模型（搭配 `silero_vad.onnx`），桌面端与移动端均支持在应用内按需下载：

| 模型 | 预设名 | 体积参考 | 特点 |
| --- | --- | --- | --- |
| `Kanaria v1.0`（仅安卓） | `kanaria` | ~268 MB（262M · INT8） | 仅安卓端提供；最轻最快、发热最低，适合长轨离线与配合 LLM 校对 |
| `Haas-ja v1.5 (INT8)` | `haas-ja-v1.5` | ~610 MB（616M · INT8） | 综合精度更高，耳语 / ASMR 与强抗噪表现突出 |

## Android 端性能推荐

Android 端要求 **Android 8.0+（API 26+）**、`arm64-v8a` 架构，默认采用 `sherpa-onnx` **纯 CPU INT8 推理**（无需依赖 NPU 驱动，默认搭配 `Silero VAD`）。模型不打入 APK 安装包，安装后可在应用内按需下载。

| 档位 | 高通骁龙（运行内存） | 联发科（运行内存） |
| --- | --- | --- |
| **基础可用（Kanaria v1.0）** | 骁龙 480 / 695 / 730 / 855+（≥4–6 GB） | Helio G99 / 天玑 6020 / 7050 / 8000 / 9000+（≥4–6 GB） |
| **完整推荐（含 Haas-ja-v1.5）** | 骁龙 6 Gen 1 / 778G / 855+（≥6–8 GB） | 天玑 7300 / 8000 / 9000+（≥6–8 GB） |

- **Kanaria v1.0**（~268 MB，峰值内存约 0.35 GB）：轻量、省电、发热低，适合入门与中端机型或长音轨离线转写。
- **Haas-ja-v1.5**（~610 MB，峰值内存约 0.70 GB）：精度与抗噪更好，建议在完整推荐档位及以上的设备上使用，并留意长音轨持续运行时的温控降频。

### 本地翻译模型

本地矫正或翻译需要下载 [llama.cpp](https://github.com/ggml-org/llama.cpp) 的 Windows 版，并与 GGUF 模型一起放入 `bin/llama/`。在「模型」页刷新模型列表、选中模型，再把矫正或翻译方式切换为「本地 Llama」即可。以下按可用显存给出建议，实际占用也受上下文长度和其他程序影响。

「模型」页可设置本地 Llama 的上下文长度和 GPU 层数。留空沿用 `llama-server` 默认值，GPU 层数设为 `0` 时使用 CPU。

| 可用显存 | 推荐模型 | 建议量化 / 说明 |
| --- | --- | --- |
| 4–6 GB | **首选：[Index-Translate-2B](https://huggingface.co/IndexTeam/Index-Translate-2B-GGUF)**<br>其他选择：[GalTransl-v4-4B-2601](https://huggingface.co/SakuraLLM/GalTransl-v4-4B-2601)、[Sakura-1.5B-Qwen2.5-v1.0-GGUF](https://huggingface.co/SakuraLLM/Sakura-1.5B-Qwen2.5-v1.0-GGUF) | Index-Translate 2B：选择 Q4_K_M（约 1.3 GB）。<br>GalTransl 4B：4 GB 选择 Q5_K_S，6 GB 选择 Q6_K。<br>Sakura 1.5B：选择 Q4。 |
| 8–10 GB | **首选：[Index-Translate-9B](https://huggingface.co/IndexTeam/Index-Translate-9B-GGUF)**<br>其他选择：[Sakura-GalTransl-7B-v3.7](https://huggingface.co/SakuraLLM/Sakura-GalTransl-7B-v3.7)、[Sakura-7B-Qwen2.5-v1.0-GGUF](https://huggingface.co/SakuraLLM/Sakura-7B-Qwen2.5-v1.0-GGUF) | Index-Translate 9B：选择 Q4_K_M（约 5.8 GB）。<br>GalTransl 7B：选择 IQ4_XS / Q4_K。<br>Sakura 7B：选择 IQ4_XS / Q4。 |
| 12–16 GB | **首选：[Index-Translate-9B](https://huggingface.co/IndexTeam/Index-Translate-9B-GGUF)**<br>其他选择：[Sakura-GalTransl-14B-v3.8](https://huggingface.co/SakuraLLM/Sakura-GalTransl-14B-v3.8)、[Sakura-14B-Qwen2.5-v1.0-GGUF](https://huggingface.co/SakuraLLM/Sakura-14B-Qwen2.5-v1.0-GGUF) | Index-Translate 9B：优先 Q8_0（约 9.8 GB），可用显存不足或需要更长上下文时选择 Q6_K（约 7.6 GB）。<br>GalTransl 14B：选择 IQ4_XS / Q5_K_S。<br>Sakura 14B：选择 IQ4_XS / Q4。 |
| 24 GB 以上 | **首选：[Index-Translate-35B-A3B（预览）](https://huggingface.co/IndexTeam/Index-Translate-35B-A3B-preview-GGUF)**<br>其他选择：[Sakura-32B-Qwen2beta-v0.9-GGUF](https://huggingface.co/SakuraLLM/Sakura-32B-Qwen2beta-v0.9-GGUF) | Index-Translate：推荐 Q4_K_M（约 21.7 GB）；24 GB 显存需控制上下文长度并为运行开销留空间，显存不足时可选 IQ4_XS（约 19.4 GB）。<br>Sakura：选择 Q4；建议保留额外显存给上下文。若更重视稳定速度，可改用 14B 的 Q6_K。 |

> [!WARNING]
> SakuraLLM 声明其模型采用 [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/deed.zh-hans) 且禁止商用，下载和使用前请同时阅读对应模型页的说明。

### 在线翻译模型

在线服务只需在「模型」页填写服务商提供的 OpenAI 兼容地址、模型名和 API Key。以下为个人推荐，实际效果和可用性以服务商为准：

| 服务 | 模型 | 说明 |
| --- | --- | --- |
| Index-Translate<br>**开源领域断层领先** | [`Index-Translate-35B-A3B`](https://github.com/bilibili/Index-Translate) | 在「模型」页启用「Index-Translate 兼容模式」，填写官方 API 地址和模型名即可直连；无需运行 Python 脚本或搭建中转服务器。 |
| 其他在线服务 | `DeepSeek-V4-Pro`、`Kimi-K2.6` | 按服务商提供的兼容地址、模型名和 API Key 配置。 |

模型推荐只是个人使用偏好，并不保证最适合所有字幕翻译场景。如果发现更适合的模型，欢迎[提交 Issue](https://github.com/chenflxs/kikoeta-transl/issues/new)分享。

## 与 Kikoeta 及 LLS 联动

### 连接与远程控制

- **Windows 桌面端**：同机使用时在 Kikoeta 中填写 `http://127.0.0.1:2370` 和 KT「设置」页的远程账号密码。跨机器时开启「远程访问」，填写 KT 所在电脑的局域网地址。默认用户名为 `admin`，默认密码为 `kikoeta`，可在「设置」页修改。
- 提供密钥字段加密传输的远程设置接口，支持在 Kikoeta 听写翻译页内置的 **KT 简易控制台** 中远程调整常用配置。
- **Android 移动端**：通过 AIDL/IPC（`IKikoetaTranslControl`）与同机 Kikoeta 完成握手、令牌刷新与保活提示，并由纯 Dart 环回服务（`127.0.0.1` 随机端口 + 临时会话令牌）复用 `/api/v1/*` 协议。

### 任务暂存、插队与恢复

- KT 不维护待执行队列，由 Kikoeta 管理作品顺序。需要插队时，先暂存当前任务，等到 `paused` 再提交新任务。
- 暂存任务可调用 `POST /api/v1/jobs/{job_id}/resume` 继续，也可按相同作品、曲目顺序与设置重新提交来匹配恢复。恢复跳过已完成且产物仍存在的文件，也保留已有失败结果；中断中的文件重新处理，不保证逐句续跑。
- 桌面任务页的「停止工作流」是取消，不是暂存；当前没有独立的恢复按钮。本地 API 同样提供暂存和恢复接口。
- 通过桌面端关闭流程或 `/api/shutdown` 关闭引擎时，会请求暂存正在执行的工作流；重启只加载可恢复检查点，不自动开始处理。接口细节见[网络接口文档](docs/网络接口.md)。

### 同步到 Kikoeta-LLS

- **自动同步**：先在 LLS 管理页设置独立的上传账号密码或 12 位密钥，再到本应用「输出」页开启「来自 Kikoeta 的翻译请求，产物同步上传到 Kikoeta-LLS」，选择验证方式并填入相同凭据。LLS 地址留空时使用本机 `http://127.0.0.1:2377`；跨机器时填写 LLS 的 HTTP/HTTPS 地址。只有来自 Kikoeta、成功完成且携带 RJ/VJ/BJ 作品号的任务会上传，结果会标记为 AI 歌词；上传失败会写入任务日志，本地导出和缓存仍保留。
- **手动推送缓存**：已有缓存可在「输出」页点击「将缓存推送到 LLS」，上传最近 5 次 Kikoeta 任务中保留的 LRC，无需开启自动同步。点击时会保存并使用当前地址和验证配置；页面显示推送进度、成功和失败数量及失败详情。同名歌词会覆盖（按缓存从旧到新上传），推送后保留本地缓存。

### 同步缓存与写回自建站

在新版 Kikoeta 中点击「同步 Transl 缓存」，导入本地歌词库后还会尝试写回支持该功能的 `kikoeru-express`。新任务缓存会记录原站点地址，不保存站点账号、令牌或写回密钥；Kikoeta 按已配置的原站点读取当前凭据，并核对作品和音轨路径。旧缓存同步时可手动选择目标站点，也可仅导入本地。来源未配置、音轨无法匹配或写回失败时保留本地导入。该功能需要同时更新 Kikoeta 和 Transl，不改变桌面输出或 LLS 推送方式。

## 与 GalTransl 的关系

KT 适配层保留 `ForGal-json`、`ForNovel`、`ForGal-tsv`、`galtransl-v3` 和 `sakura-v1.0` 入口。`engine/GalTransl/` 的 README、插件说明及翻译规范属于上游文档 / 运行资源；其中独立运行 GalTransl 的配置方式不等同于 KT 界面支持的全部功能。

本项目集成并适配了开源项目 [XD2333/GalTransl](https://github.com/XD2333/GalTransl)。感谢 GalTransl 的作者和贡献者提供翻译框架、提示词、字典、缓存及质量检查等基础能力；其完整功能、使用文档和最新版本请以上游的 [README](https://github.com/XD2333/GalTransl#readme)、[Wiki](https://github.com/XD2333/GalTransl/wiki) 与 [Releases](https://github.com/XD2333/GalTransl/releases) 为准。

Kikoeta Transl 主要在 GalTransl 之外增加音视频转码、语音识别、字幕时间轴处理、Kikoeta 歌词库导出，以及面向这些流程的 Windows 界面、命令行和任务 API，并对集成代码做了兼容与衔接调整。因此，本项目中的行为可能与上游原版不同，也不代表 GalTransl 官方立场。两个项目相互独立，不存在官方隶属、背书或合作关系；除非另有明确说明，各项目维护者只对各自仓库中的代码和发布负责。

如问题只在 Kikoeta Transl 中出现，请在[本项目 Issues](https://github.com/chenflxs/kikoeta-transl/issues/new)反馈；如能在未经本项目修改的 GalTransl 最新版中复现，再按上游的贡献说明向 GalTransl 反馈。提交问题时请注明使用的项目、版本、运行方式和复现步骤，避免把集成层问题归因给上游。使用 AI 生成的翻译成果时，也请遵守原作品版权及模型/服务商条款，并清楚标注「AI 翻译」或「机器翻译」，不要将未经完整校对的结果表述为人工汉化。

## 开发说明

### 技术栈

| 模块 | 方案 |
| --- | --- |
| 跨端界面 | Flutter (Windows / Android) |
| 后端引擎 | Python 3.10+（桌面端）/ 纯 Dart `kt_engine`（移动端） |
| 语音识别与对齐 | CrispASR (GGUF) + sherpa-onnx (ONNX) + Silero VAD |
| 翻译框架 | GalTransl 8.4.2（桌面端）/ Dart 适配层与内置默认词典（移动端） |
| 推理与音视频解码 | llama.cpp / FFmpeg（Windows）· 原生 MediaCodec（Android） |

### 项目结构

```text
kikoeta-transl/
├── app/                # Flutter 跨端应用（Windows 桌面端 + Android 移动端）
├── dart_engine/        # 纯 Dart 伴侣引擎 kt_engine（移动端与独立 CLI）
├── engine/             # Python 服务、处理管线与内置 GalTransl 8.4.2
├── bin/                # 本地工具与模型放置目录（ffmpeg / crispasr / sherpa-onnx / llama）
├── docs/               # 功能索引、网络接口与移动端设计文档
└── build.py            # Windows 发布包交互式构建脚本
```

详细源码定位见[功能索引](docs/功能索引.md)，远程接入协议见[网络接口文档](docs/网络接口.md)。

### 从源码运行与打包

运行环境：
- **Windows 桌面端**：Windows 10/11 x64、Python 3.10+、Flutter SDK。音视频听写和本地模型功能需要按上文准备 `ffmpeg`、CrispASR / `sherpa-onnx` 和模型。
- **Android 移动端**：Flutter SDK、Android SDK（`minSdk 26`，目标 ABI `arm64-v8a`）。

```powershell
# 1. 启动 Windows engine
cd engine
python -m pip install -r requirements.txt
python server.py

# 2. 另开终端启动 Windows 桌面端
cd app
flutter pub get
flutter run -d windows

# 3. 运行或打包 Android 移动端
cd app
flutter pub get
flutter run -d android
flutter build apk --release
```

构建 Windows 发布包：

```powershell
python build.py
```

也可使用命令行直接处理文件：

```powershell
cd engine
python -m kt run C:\media\song.srt --no-translate
python -m kt run C:\media\song.mkv --no-correct
python -m kt run C:\media\song.srt --no-correct --no-translate
python -m kt run C:\media\song.srt --disable-thinking
```

CLI 读取同一份 `engine/data/settings.json`，默认启用矫正和翻译；`--disable-thinking`（别名 `--no-thinking`）在接口支持时关闭两者的思考模式。CLI 使用 `engine/work/cli/`，不经过 HTTP 任务管理器，不提供其暂存恢复、最近任务索引或 Kikoeta 同步流程。

<details>
<summary>数据目录、凭据加密与隐私说明</summary>

本地验证脚本、测试夹具和临时结果不纳入版本控制。源码结构见[功能索引](docs/功能索引.md)。本机设置、工作缓存和检查点可能含模型密钥、远程服务凭据或字幕内容，不要随源码提交。

API Key、远程密码和 LLS 凭据在 `settings.json` 与检查点中已加密保存，主密钥优先存入系统密钥环（Windows 凭据管理器、macOS 钥匙串、Linux Secret Service），不可用时回退到仅当前用户可读的 `engine/data/.secret.key`。主密钥不可用时会话仍可启动，设置页对应字段显示为空并拒绝覆盖保存，恢复主密钥后即可重新读取；翻译临时写入的 `config.yaml` 在任务结束时会删除。

</details>

## 许可

[GPL-3.0](LICENSE)。集成的 GalTransl 源码沿用其 [GPL-3.0 许可证](engine/GalTransl/LICENSE)；其他第三方组件仍受各自许可证约束。项目名称、链接和致谢用于说明来源，不表示原作者对本项目提供背书或担保。
