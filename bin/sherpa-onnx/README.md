# sherpa-onnx 本地模型目录

Windows 桌面端**优先使用 CrispASR 引擎**（推荐 `Haas-ja v1.5` GGUF）；`sherpa-onnx` 仅作为**无独显时的纯 CPU 兜底方案**，支持运行 **Haas-ja v1.5** 日语离线模型（`Kanaria v1.0` 仅安卓端提供）。

## 安装 Python 依赖

```powershell
python -m pip install sherpa-onnx numpy
```

## 目录结构

将模型文件夹与 `silero_vad.onnx` 放到当前目录 `bin/sherpa-onnx/` 下（也可在桌面端「设置 / 模型」页一键安装 `sherpa-onnx` 运行库、`silero_vad.onnx` 与对应模型）：

```text
bin/sherpa-onnx/
├── silero_vad.onnx
└── haas-ja-v1.5/
    ├── encoder.tuned.onnx
    ├── decoder.onnx
    ├── joiner.onnx
    └── tokens.txt
```

- 每个模型子目录必须包含 `tokens.txt` 以及 `encoder*.onnx`、`decoder*.onnx`、`joiner*.onnx`。
- 建议同时放置 `silero_vad.onnx` 并保持 VAD 开启，以提升长音频切段效果。
- 放入后在桌面端「模型」页点击刷新即可发现，并在 `backend` 中选择 `haas-ja-v1.5`。
