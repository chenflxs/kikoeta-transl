# 移动端与 sherpa-onnx 迁移需求

> 状态：需求整理完成，待确认关键选项后动工  
> 分支：`test-asr`（当前工作区仍保留 8 个未提交的 CrispASR Haas-ja 兼容改动，尚未清理）

---

## 一、背景与总体目标

### 仓库现状
- **前端**：[`app/`](file:///home/antigravity/chenflxs/kikoeta-transl/app) 为 Flutter 工程，目前仅包含 `windows/` 平台目录，依赖桌面专属插件（`window_manager`、`tray_manager`、`desktop_drop`）。
- **后端**：[`engine/kt/`](file:///home/antigravity/chenflxs/kikoeta-transl/engine/kt) 为 Python 管线（FFmpeg 转码 → CrispASR 识别 → LLM 校对 → LLM 翻译 → 字幕导出）。
- **当前分支遗留**：`test-asr` 分支上有 8 个已修改、未提交的文件，内容为 CrispASR 的 Haas-ja 兼容改动：
  - `README.md`
  - `app/lib/asr_preset_models.dart`
  - `app/lib/pages/params_page.dart`
  - `app/lib/services/engine.dart`
  - `bin/crispasr/README.md`
  - `docs/功能索引.md`
  - `engine/kt/stages/asr.py`
  - `engine/kt/tools.py`

### 决策变更与核心目标
- **放弃 CrispASR 的 Haas-ja 兼容路线**（CrispASR 不支持 Kanaria，也无法直接嵌入手机端），**转向 `sherpa-onnx`**。
- **新增手机端**（以 Android 为首发基准）。
- 在 `sherpa-onnx` 上跑通并横评三款日语 ASR 模型：**Haas-ja-v1.0 微调版**、**Haas-ja-v1.5**、**Kanaria v1.0**。

---

## 二、硬件基准与端侧加速策略

### Android 硬件基准
- **基准芯片**：骁龙 8 Gen 1（SM8450），主流 8–12 GB 内存。
- **CPU 架构**：`1× Cortex-X2 + 3× Cortex-A710 + 4× Cortex-A510`（ARMv9，大中核均支持 `dotprod` / `fp16` / `i8mm`）。

### 关键瓶颈与调优红线
- 8 Gen 1 **不缺内存，也不缺短时算力**；真正的瓶颈是三星 4nm 持续满载后的**发热降频**。
- **线程数必须锁在 3–4 线程**：
  - 离线后台转写：**4 线程**（吃满 1×X2 + 3×A710 大中核）。
  - 边播放边转写：**3 线程**（留 1 个核给播放器与 UI）。
  - 禁止拉满 8 线程（把 A510 小核拉进来反而拖慢推理并白白增加发热）。
- **必须启用 `+dotprod+fp16+i8mm` 指令集优化**（同代 ARMv9 实测与通用 `armv8-a` 差距可达约 1.8×–2×）。若后续自编原生库，需使用运行时多架构分发，避免在不支持该指令集的老机型上闪退。

### CPU / GPU / NPU 策略
- **Android 端默认走 `sherpa-onnx` 纯 CPU（INT8 / INT4）**：
  - **不依赖安卓 NPU**：Google NNAPI 已在 Android 15 弃用；8 Gen 1 的 Hexagon v69 年代偏老，各家 ROM 驱动碎片化严重。
  - **即便 8 Gen 3+ 也不作为 ASR 主路线**：虽然 8 Gen 3+（Hexagon v75 / v79 / v81）在上层接口上更规范了（如 ONNX Runtime QNN AAR、LiteRT CompiledModel API），但预编译模型仍按芯片代次和 QAIRT/DSP 固件版本强绑定；脱离 Google Play 的 PODAI 按芯片下发机制后维护成本很高，而在手机端首次 JIT 现场编译耗时 1–3 分钟、峰值内存飙升至 5–6 GB。
  - 对 Kanaria / Haas-ja 这类轻量 ASR 模型，8 Gen 1 纯 CPU 已有 **3×–12× 实时**的速度，且一套代码通吃骁龙、天玑、麒麟全机型，零驱动兼容包袱。
- **8 Gen 3+ 高通 NPU 定位**：仅保留为远期可选实验项（更适合未来手机本地跑 2B–4B LLM 做离线翻译/校对，而非 ASR）。
- **iOS 端（后续扩展）**：可开启 Core ML 调度苹果 ANE，生态统一、无需按机型分别编译。

---

## 三、目标模型清单与适配要求

三款模型均为 **Apache-2.0** 协议，统一搭配轻量 **Silero VAD（约 1.2 MB）** 使用。

| 模型 | 参数量 | `sherpa-onnx` 现成包参考 | 8 Gen 1 纯 CPU 预估速度 | 峰值内存 | 定位与特点 |
|---|---|---|---|---|---|
| **Kanaria v1.0** | 262M | `Parakeet-Inc/kanaria` 官方 ONNX INT8（~260–280 MB） | 约 **6×–12× 实时**（10 分钟音声约 50 秒–1.5 分钟） | ~0.3–0.4 GB | 最轻最快最省电、发热最低、漏字少；适合长轨离线 + 下游 LLM 校对/翻译兜底 |
| **Haas-ja-v1.0 微调版**（默认按 `dena-ai/Haas-ja-v1.0-dialogue`） | 616M | `mikasa0231/Haas-ja-v1.0-dialogue-sherpa-onnx-int8-fast` / `Haas-ja-v1.0-dialogue-onnx-quantized` | 约 **3×–6× 实时** | ~0.5–0.8 GB | DeNA 面向口语对话专项微调，强化短回应/相槌、数字及纯噪声静默 |
| **Haas-ja-v1.5** | 616M | `csukuangfj/sherpa-onnx-nemo-haas-ja-v1.5-int4`、`mikasa0231/Haas-ja-v1.5-sherpa-onnx-int8-fast` | 约 **3×–6× 实时**（10 分钟音声约 1.5–3.5 分钟） | ~0.5–0.8 GB | 综合精度最高（严格 CER ~5.1%）、强抗噪与耳语/ASMR 最强、白噪 0 幻听 |

> 注：以上速度与内存为基于同架构 ARMv9 实测数据与模型算力比推算的量级，最终以 8 Gen 1 真机实测为准。

### 各模型适配红线
1. **Kanaria v1.0**
   - 非原生流式，单段建议控制在 **≤30 秒**（硬上限 60 秒）。
   - **必须前置 Silero VAD**：实测无 VAD 时纯白噪/静音段有 10/60 概率幻听出「う」「うん」等短字。
   - **切片首尾必须补 320 ms 静音 + 10 ms 淡入淡出**，否则识别准确率会明显下降。
   - 强噪声、生僻汉字、二次元专有名词与数字混排（如 `1.0` → `十`）偏弱，适合搭配后端 LLM 校对/翻译兜底。
   - 备注：`sherpa-onnx` 对 Kanaria 默认走 greedy 解码（与 beam 4 差距极小，约 0.05% CER），当前阶段够用。
2. **Haas-ja-v1.0 微调版（`Haas-ja-v1.0-dialogue`）**
   - 不支持原生流式与 focus mode，需配合 Silero VAD 切段使用。
   - 同样需控制长轨连续满载发热。
3. **Haas-ja-v1.5**
   - 在 `sherpa-onnx` 下通过 VAD 离线切段运行；当前 `sherpa-onnx` 路线**暂不覆盖** v1.5 原生的增量流式、focus mode（指定说话人）和逐字/整理风格切换。
   - 长轨（30–60 分钟）离线跑满时注意 8 Gen 1 温控降频。

---

## 四、推理引擎选型：`sherpa-onnx`

### 选型理由
- **一套引擎通吃**：同时覆盖 Kanaria v1.0、Haas-ja-v1.0-dialogue、Haas-ja-v1.5 和 Silero VAD，且均有现成量化 ONNX 包。
- **Flutter 集成成本最低**：官方插件 `sherpa_onnx` 提供 Android（`arm64-v8a` 等）、iOS、Windows 预编译动态库，无需从零搭 NDK/CMake 交叉编译链与手写 Dart FFI 胶水。
- **跨平台统一**：未来 Windows 桌面端也可复用同一套推理层。

### 二期备选记录
- **`speech.cpp`（`libspeech` C API）**：如果后续需要单文件 GGUF（`Q4_K` 仅 170–344 MB）缩小分发体积，或希望解锁 Haas-ja-v1.5 的原生流式、自定义词表和 focus mode，再单独评估自编译 Android `libspeech.so` + Dart FFI 方案。

---

## 五、手机端架构设计与关键改造点

### 1. 脱离桌面 Python 后端
- 手机端**不内置 Python 环境，也不打包完整 FFmpeg**。
- 手机端采用 **纯 Dart + 原生插件** 的独立处理管线；桌面端暂保留原 Python 管线或后续按需对齐。

### 2. Flutter 跨端改造
- 为 Flutter 工程补齐 `android/` 平台目录（仅保留或按需启用 `arm64-v8a`）。
- 对桌面专属插件（`window_manager`、`tray_manager`、`desktop_drop`）做平台隔离，仅在桌面端初始化和调用。
- 补齐移动端基础能力：触控布局、系统文件选择与存储权限、长音频转写时的**前台服务保活**（防止锁屏或切后台被系统杀进程）。
- **模型按需下载 / 本地导入管理**：模型体积数百 MB，不打进 APK 安装包，支持用户选择下载或从本地目录导入，并提供查看/删除入口。

### 3. 端侧核心链路
1. **音频解码与重采样**：优先使用 Android 原生 `MediaCodec` 等轻量解码方案，统一转成 **16 kHz 单声道 PCM**（避免引入重量级完整 FFmpeg）。
2. **本地识别（`sherpa_onnx`）**：Silero VAD 切段（Kanaria 额外执行首尾 320 ms 静音补白 + 10 ms 淡入淡出）→ 3–4 线程本地 ASR 推理 → 产出带时间戳字幕（SRT / LRC）。
3. **校对与翻译（完整版）**：由 Dart 直接调用远程 OpenAI 兼容 LLM API 完成校对与翻译，并复用现有字幕导出规则。

---

## 六、建议分阶段实施计划

- **阶段 0：清理旧改动**
  - 回滚/清理 `test-asr` 分支上未提交的 8 个 CrispASR Haas-ja 兼容修改文件。
- **阶段 1：Android MVP 实机横评**
  - 搭通 Android 端、`sherpa_onnx`、Silero VAD 与轻量音频解码。
  - 支持导入音频、自由切换 3 个目标模型（Kanaria v1.0 / Haas-ja-v1.0-dialogue / Haas-ja-v1.5）并配置线程数（默认 3–4）。
  - 输出耗时、RTF、峰值内存统计，并支持导出 SRT / LRC，上 8 Gen 1 真机对比效果与温控表现。
- **阶段 2：手机端完整管线**
  - 用纯 Dart 补齐远程 LLM 校对/翻译、任务进度与取消、设置管理、模型下载管理与后台保活。
- **阶段 3：桌面端统一与进阶（可选）**
  - 将 `sherpa-onnx` 同步接入 Windows 桌面端；按需扩展 iOS（Core ML）或评估 `speech.cpp` 方案。

---

## 七、待确认事项

动工前请先确认以下 5 项：

- [ ] **旧改动处理**：是否直接回滚当前 `test-asr` 工作区里那 8 个 CrispASR Haas-ja 兼容修改文件？
- [ ] **1.0 微调版确认**：“Haas-ja 1.0 微调版”是否确认指 `dena-ai/Haas-ja-v1.0-dialogue`（还是另有其他社区/自训模型）？
- [ ] **工程组织方式**：手机端是在当前 [`app/`](file:///home/antigravity/chenflxs/kikoeta-transl/app) 直接补 `android/` 做单仓跨端，还是先建一个独立的 Android 原型工程？
- [ ] **Windows 桌面端策略**：后续 Windows 端是“保留 CrispASR + 新增 `sherpa-onnx` 双引擎”，还是彻底替换为 `sherpa-onnx`？
- [ ] **阶段 1 范围**：先只做“Android 本地 ASR 切换 3 模型 + 实测计时 + 导出字幕”，还是一步到位把远程 LLM 校对/翻译也接进去？
