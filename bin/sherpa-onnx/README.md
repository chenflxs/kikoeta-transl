# sherpa-onnx 本地模型目录

Windows 桌面端 Python 后端已支持通过 `sherpa-onnx` 运行 **Haas-ja v1.5** 日语离线模型（与原有 CrispASR 双引擎并存）。

## 安装 Python 依赖

```powershell
python -m pip install sherpa-onnx numpy
```

## 目录结构

将 `haas-ja-v1.5` 模型文件夹与 `silero_vad.onnx` 放到当前目录 `bin/sherpa-onnx/` 下（也可在桌面端「模型」页点击「下载 Haas-ja 模型」自动下载）：

```text
bin/sherpa-onnx/
├── silero_vad.onnx
└── haas-ja-v1.5/
    ├── encoder.tuned.onnx
    ├── decoder.onnx
    ├── joiner.onnx
    └── tokens.txt
```

- 模型子目录必须包含 `tokens.txt` 以及 `encoder*.onnx`、`decoder*.onnx`、`joiner*.onnx`。
- 建议同时放置 `silero_vad.onnx` 并保持 VAD 开启，以提升长音频切段效果。
- 放入后在桌面端「模型」页点击刷新即可发现，并在 `backend` 中选择 `haas-ja-v1.5`。
