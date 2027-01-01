import 'dart:async';

import 'package:flutter/material.dart';

class DemoMediaFile {
  const DemoMediaFile({
    required this.id,
    required this.name,
    required this.ext,
    required this.duration,
    required this.size,
  });

  final String id;
  final String name;
  final String ext;
  final String duration;
  final String size;
}

class DemoAsrModel {
  const DemoAsrModel({
    required this.id,
    required this.name,
    required this.shortName,
    required this.paramsLabel,
    required this.packageSize,
    required this.speedHint,
    required this.memoryHint,
    required this.summary,
    required this.installed,
    this.isDownloading = false,
    this.downloadProgress = 0,
  });

  final String id;
  final String name;
  final String shortName;
  final String paramsLabel;
  final String packageSize;
  final String speedHint;
  final String memoryHint;
  final String summary;
  final bool installed;
  final bool isDownloading;
  final double downloadProgress;

  DemoAsrModel copyWith({
    bool? installed,
    bool? isDownloading,
    double? downloadProgress,
  }) {
    return DemoAsrModel(
      id: id,
      name: name,
      shortName: shortName,
      paramsLabel: paramsLabel,
      packageSize: packageSize,
      speedHint: speedHint,
      memoryHint: memoryHint,
      summary: summary,
      installed: installed ?? this.installed,
      isDownloading: isDownloading ?? this.isDownloading,
      downloadProgress: downloadProgress ?? this.downloadProgress,
    );
  }
}

class DemoSubtitleLine {
  const DemoSubtitleLine({
    required this.start,
    required this.end,
    required this.ja,
    required this.zh,
  });

  final String start;
  final String end;
  final String ja;
  final String zh;
}

enum DemoJobStatus { completed, cancelled, failed }

class DemoHistoryJob {
  const DemoHistoryJob({
    required this.id,
    required this.fileName,
    required this.status,
    required this.modelName,
    required this.audioDuration,
    required this.elapsed,
    required this.rtfLabel,
    required this.formats,
    required this.finishedAt,
    required this.subtitles,
    this.note,
  });

  final String id;
  final String fileName;
  final DemoJobStatus status;
  final String modelName;
  final String audioDuration;
  final String elapsed;
  final String rtfLabel;
  final List<String> formats;
  final String finishedAt;
  final List<DemoSubtitleLine> subtitles;
  final String? note;
}

class DemoDictEntry {
  const DemoDictEntry({
    required this.id,
    required this.source,
    required this.target,
    required this.enabled,
  });

  final String id;
  final String source;
  final String target;
  final bool enabled;

  DemoDictEntry copyWith({bool? enabled}) {
    return DemoDictEntry(
      id: id,
      source: source,
      target: target,
      enabled: enabled ?? this.enabled,
    );
  }
}

class MobileDemoState extends ChangeNotifier {
  MobileDemoState({bool seedRunning = false}) {
    if (seedRunning) {
      seedRunningPreview();
    }
  }

  ThemeMode themeMode = ThemeMode.dark;
  int tabIndex = 0;

  final List<DemoMediaFile> pendingFiles = [
    const DemoMediaFile(
      id: 'f1',
      name: 'Track01_耳语哄睡_ASMR.m4a',
      ext: 'M4A',
      duration: '14:26',
      size: '18.4 MB',
    ),
    const DemoMediaFile(
      id: 'f2',
      name: 'Track02_雨夜咖啡馆.wav',
      ext: 'WAV',
      duration: '08:42',
      size: '46.2 MB',
    ),
  ];

  static const _samplePool = [
    DemoMediaFile(
      id: 's1',
      name: 'Track03_深夜电台闲聊.mp3',
      ext: 'MP3',
      duration: '22:15',
      size: '30.8 MB',
    ),
    DemoMediaFile(
      id: 's2',
      name: 'Track04_耳かき左右声道.flac',
      ext: 'FLAC',
      duration: '11:08',
      size: '64.5 MB',
    ),
    DemoMediaFile(
      id: 's3',
      name: 'Bonus_感谢语音.wav',
      ext: 'WAV',
      duration: '03:54',
      size: '19.7 MB',
    ),
  ];
  int _sampleCursor = 0;

  final List<DemoAsrModel> asrModels = [
    const DemoAsrModel(
      id: 'kanaria',
      name: 'Kanaria v1.0',
      shortName: 'Kanaria',
      paramsLabel: '262M · INT8',
      packageSize: '268 MB',
      speedHint: '9×–14× 实时',
      memoryHint: '~0.35 GB',
      summary: '最轻最快、发热最低，适合长轨离线与配合 LLM 校对。',
      installed: true,
    ),
    const DemoAsrModel(
      id: 'haas-ja-v1.5',
      name: 'Haas-ja v1.5',
      shortName: 'Haas v1.5',
      paramsLabel: '616M · INT4',
      packageSize: '610 MB',
      speedHint: '3×–6× 实时',
      memoryHint: '~0.70 GB',
      summary: '综合精度最高，耳语/ASMR 与强抗噪表现突出。',
      installed: false,
    ),
  ];

  bool vadInstalled = true;
  String activeModelId = 'kanaria';

  // ASR & Pipeline parameters
  int threads = 4;
  double vadThreshold = 0.30;
  int maxSegmentSec = 30;
  bool kanariaPadding = true;
  bool enableCorrect = true;
  bool enableTranslate = true;
  String additionalContext = '';
  bool foregroundServiceEnabled = true;

  // LLM config
  String llmBaseUrl = 'https://api.openai.com/v1';
  String llmApiKey = 'sk-demo-••••••••••••9a2f';
  String correctModel = 'gpt-4.1-mini';
  String translateModel = 'gpt-4.1-mini';
  String targetLang = '简体中文';

  // Output config
  final Set<String> outputFormats = {'srt', 'lrc'};
  String bilingualLayout = 'translation_first';
  String lrcPrecision = 'centisecond';
  double cacheSizeMb = 42.6;

  // Dictionary entries
  final List<DemoDictEntry> dictEntries = [
    const DemoDictEntry(
      id: 'd1',
      source: '先輩',
      target: '前辈',
      enabled: true,
    ),
    const DemoDictEntry(
      id: 'd2',
      source: 'お兄ちゃん',
      target: '哥哥',
      enabled: true,
    ),
    const DemoDictEntry(
      id: 'd3',
      source: '耳かき',
      target: '掏耳朵',
      enabled: true,
    ),
    const DemoDictEntry(
      id: 'd4',
      source: 'よしよし',
      target: '乖哦乖哦',
      enabled: false,
    ),
  ];

  // History items
  final List<DemoHistoryJob> historyJobs = [
    const DemoHistoryJob(
      id: 'j1',
      fileName: 'Track01_雨声与晚安.m4a',
      status: DemoJobStatus.completed,
      modelName: 'Kanaria v1.0',
      audioDuration: '12:04',
      elapsed: '01:18',
      rtfLabel: '9.2× 实时',
      formats: ['SRT', 'LRC'],
      finishedAt: '今天 21:40',
      subtitles: [
        DemoSubtitleLine(
          start: '00:00:04.20',
          end: '00:00:08.60',
          ja: 'こんばんは、今日も一日お疲れさま。',
          zh: '晚上好，今天一天也辛苦了。',
        ),
        DemoSubtitleLine(
          start: '00:00:09.10',
          end: '00:00:13.80',
          ja: '外は少し雨の音、聞こえるかな？',
          zh: '能听到外面轻轻的雨声吗？',
        ),
        DemoSubtitleLine(
          start: '00:00:14.50',
          end: '00:00:19.40',
          ja: 'そのまま目を閉じて、ゆっくり深呼吸してね。',
          zh: '就这样闭上眼睛，慢慢深呼吸哦。',
        ),
        DemoSubtitleLine(
          start: '00:00:20.10',
          end: '00:00:25.00',
          ja: '眠くなるまで、そばでお話しするから。',
          zh: '在你困之前，我会一直在旁边陪你说话的。',
        ),
      ],
    ),
    const DemoHistoryJob(
      id: 'j2',
      fileName: 'Ep04_深夜书屋独白.wav',
      status: DemoJobStatus.completed,
      modelName: 'Haas-ja v1.5',
      audioDuration: '18:30',
      elapsed: '03:54',
      rtfLabel: '4.7× 实时',
      formats: ['SRT', 'VTT'],
      finishedAt: '昨天 23:12',
      subtitles: [
        DemoSubtitleLine(
          start: '00:00:02.00',
          end: '00:00:07.10',
          ja: 'こんな時間まで起きているなんて、珍しいね。',
          zh: '熬到这么晚还没睡，真少见呢。',
        ),
        DemoSubtitleLine(
          start: '00:00:07.80',
          end: '00:00:12.90',
          ja: '温かい紅茶を淹れたから、少し飲んでいって。',
          zh: '我泡了热红茶，喝一点再走吧。',
        ),
        DemoSubtitleLine(
          start: '00:00:13.60',
          end: '00:00:18.20',
          ja: '本を読むなら、静かな奥の席が空いてるよ。',
          zh: '如果想看书的话，里面安静的座位还空着哦。',
        ),
      ],
    ),
    const DemoHistoryJob(
      id: 'j3',
      fileName: 'Bonus_未完成试音轨.mp3',
      status: DemoJobStatus.cancelled,
      modelName: 'Haas-ja v1.5',
      audioDuration: '26:10',
      elapsed: '00:48',
      rtfLabel: '3.9× 实时',
      formats: [],
      finishedAt: '12月30日 19:05',
      note: '用户在第 18% 处手动取消任务',
      subtitles: [
        DemoSubtitleLine(
          start: '00:00:01.20',
          end: '00:00:04.80',
          ja: 'あ、マイクテスト…聞こえてますか？',
          zh: '啊，麦克风测试……能听到吗？',
        ),
      ],
    ),
  ];

  // Job runner state
  bool isRunning = false;
  bool jobFinishedBanner = false;
  double progress = 0;
  String stageLabel = '';
  String activeRtfLabel = '';
  String activeElapsedLabel = '';
  final List<String> logs = [];

  Timer? _jobTimer;
  final Map<String, Timer> _downloadTimers = {};
  int _jobTick = 0;

  DemoAsrModel get activeModel => asrModels.firstWhere(
    (m) => m.id == activeModelId,
    orElse: () => asrModels.first,
  );

  String get threadModeHint {
    switch (threads) {
      case 1:
        return '省电后台';
      case 2:
        return '轻度静音';
      case 3:
        return '边播边转';
      default:
        return '离线满速';
    }
  }

  String get bilingualLayoutLabel {
    switch (bilingualLayout) {
      case 'source_first':
        return '原文在上';
      case 'translation_only':
        return '仅译文';
      default:
        return '译文在上';
    }
  }

  void setTab(int index) {
    if (tabIndex == index) return;
    tabIndex = index;
    notifyListeners();
  }

  void toggleTheme() {
    themeMode = themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    notifyListeners();
  }

  void setThemeMode(ThemeMode mode) {
    if (themeMode == mode) return;
    themeMode = mode;
    notifyListeners();
  }

  void addSampleFile() {
    final template = _samplePool[_sampleCursor % _samplePool.length];
    _sampleCursor++;
    pendingFiles.add(
      DemoMediaFile(
        id: '${template.id}_$_sampleCursor',
        name: template.name,
        ext: template.ext,
        duration: template.duration,
        size: template.size,
      ),
    );
    jobFinishedBanner = false;
    notifyListeners();
  }

  void removeFile(String id) {
    pendingFiles.removeWhere((f) => f.id == id);
    notifyListeners();
  }

  void clearFiles() {
    pendingFiles.clear();
    notifyListeners();
  }

  void setActiveModel(String modelId) {
    final model = asrModels.firstWhere((m) => m.id == modelId);
    if (!model.installed) return;
    activeModelId = modelId;
    notifyListeners();
  }

  void startModelDownload(String modelId) {
    final index = asrModels.indexWhere((m) => m.id == modelId);
    if (index == -1) return;
    final current = asrModels[index];
    if (current.installed || current.isDownloading) return;

    asrModels[index] = current.copyWith(
      isDownloading: true,
      downloadProgress: 0.08,
    );
    notifyListeners();

    _downloadTimers[modelId]?.cancel();
    _downloadTimers[modelId] = Timer.periodic(
      const Duration(milliseconds: 180),
      (timer) {
        final idx = asrModels.indexWhere((m) => m.id == modelId);
        if (idx == -1) {
          timer.cancel();
          return;
        }
        final next = (asrModels[idx].downloadProgress + 0.14).clamp(0.0, 1.0);
        if (next >= 1.0) {
          timer.cancel();
          _downloadTimers.remove(modelId);
          asrModels[idx] = asrModels[idx].copyWith(
            installed: true,
            isDownloading: false,
            downloadProgress: 1.0,
          );
        } else {
          asrModels[idx] = asrModels[idx].copyWith(downloadProgress: next);
        }
        notifyListeners();
      },
    );
  }

  void deleteModel(String modelId) {
    final index = asrModels.indexWhere((m) => m.id == modelId);
    if (index == -1 || modelId == activeModelId) return;
    asrModels[index] = asrModels[index].copyWith(
      installed: false,
      isDownloading: false,
      downloadProgress: 0,
    );
    notifyListeners();
  }

  void setThreads(int value) {
    threads = value.clamp(1, 4);
    notifyListeners();
  }

  void setVadThreshold(double value) {
    vadThreshold = value.clamp(0.2, 0.85);
    notifyListeners();
  }

  void setMaxSegmentSec(int value) {
    maxSegmentSec = value.clamp(10, 60);
    notifyListeners();
  }

  void setKanariaPadding(bool value) {
    kanariaPadding = value;
    notifyListeners();
  }

  void setEnableCorrect(bool value) {
    enableCorrect = value;
    notifyListeners();
  }

  void setEnableTranslate(bool value) {
    enableTranslate = value;
    notifyListeners();
  }

  void setAdditionalContext(String value) {
    additionalContext = value;
    notifyListeners();
  }

  void setForegroundService(bool value) {
    foregroundServiceEnabled = value;
    notifyListeners();
  }

  void updateLlmConfig({
    String? baseUrl,
    String? apiKey,
    String? correct,
    String? translate,
    String? lang,
  }) {
    if (baseUrl != null) llmBaseUrl = baseUrl;
    if (apiKey != null) llmApiKey = apiKey;
    if (correct != null) correctModel = correct;
    if (translate != null) translateModel = translate;
    if (lang != null) targetLang = lang;
    notifyListeners();
  }

  void toggleDictEntry(String id, bool enabled) {
    final idx = dictEntries.indexWhere((e) => e.id == id);
    if (idx == -1) return;
    dictEntries[idx] = dictEntries[idx].copyWith(enabled: enabled);
    notifyListeners();
  }

  void addDictEntry(String source, String target) {
    final s = source.trim();
    final t = target.trim();
    if (s.isEmpty || t.isEmpty) return;
    dictEntries.insert(
      0,
      DemoDictEntry(
        id: 'd_${DateTime.now().microsecondsSinceEpoch}',
        source: s,
        target: t,
        enabled: true,
      ),
    );
    notifyListeners();
  }

  void removeDictEntry(String id) {
    dictEntries.removeWhere((e) => e.id == id);
    notifyListeners();
  }

  void toggleOutputFormat(String fmt) {
    if (outputFormats.contains(fmt)) {
      if (outputFormats.length == 1) return;
      outputFormats.remove(fmt);
    } else {
      outputFormats.add(fmt);
    }
    notifyListeners();
  }

  void setBilingualLayout(String layout) {
    bilingualLayout = layout;
    notifyListeners();
  }

  void setLrcPrecision(String precision) {
    lrcPrecision = precision;
    notifyListeners();
  }

  void clearCache() {
    cacheSizeMb = 0;
    notifyListeners();
  }

  void deleteHistoryJob(String id) {
    historyJobs.removeWhere((j) => j.id == id);
    notifyListeners();
  }

  void seedRunningPreview() {
    isRunning = true;
    jobFinishedBanner = false;
    progress = 0.56;
    stageLabel = 'sherpa-onnx 本地推理';
    activeRtfLabel = '8.6× 实时';
    activeElapsedLabel = '00:54';
    logs
      ..clear()
      ..addAll([
        '[23:41:02] 已启动前台服务保活',
        '[23:41:03] MediaCodec 解码为 16kHz 单声道 PCM',
        '[23:41:08] Silero VAD 切分完成：共 42 段',
        '[23:41:10] 加载 ${activeModel.name}（$threads 线程，CPU INT8）',
        '[23:41:56] 识别进度 24/42 段 · 当前 8.6× 实时',
      ]);
  }

  void startDemoJob() {
    if (isRunning || pendingFiles.isEmpty) return;
    _jobTimer?.cancel();
    _jobTick = 0;
    isRunning = true;
    jobFinishedBanner = false;
    progress = 0.06;
    stageLabel = 'MediaCodec 音频解码';
    activeRtfLabel = '准备中';
    activeElapsedLabel = '00:01';
    logs
      ..clear()
      ..add(
        '[解码] 准备处理 ${pendingFiles.length} 个文件（${activeModel.name} · ${threads}T）',
      );
    notifyListeners();

    final firstFile = pendingFiles.first;
    _jobTimer = Timer.periodic(const Duration(milliseconds: 520), (timer) {
      _jobTick++;
      final sec = _jobTick * 6;
      activeElapsedLabel =
          '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';

      if (_jobTick == 1) {
        progress = 0.18;
        stageLabel = 'Silero VAD 切段';
        activeRtfLabel = '14.2× 实时';
        logs.add('[VAD] 阈值 ${vadThreshold.toStringAsFixed(2)}，切出 38 个语音段');
      } else if (_jobTick == 2) {
        progress = 0.36;
        stageLabel = 'sherpa-onnx 本地推理';
        activeRtfLabel = activeModel.id == 'kanaria' ? '8.9× 实时' : '4.6× 实时';
        logs.add('[ASR] 正在识别 ${firstFile.name}（14/38）');
      } else if (_jobTick == 3) {
        progress = 0.58;
        stageLabel = 'sherpa-onnx 本地推理';
        activeRtfLabel = activeModel.id == 'kanaria' ? '9.4× 实时' : '4.8× 实时';
        logs.add('[ASR] 识别进度 29/38，大中核温度稳定');
      } else if (_jobTick == 4) {
        progress = 0.76;
        stageLabel = enableCorrect ? 'LLM 文本校对' : '整理时间轴';
        logs.add(
          enableCorrect ? '[校对] 调用 $correctModel 修正同音词与标点' : '[导出] 跳过文本校对阶段',
        );
      } else if (_jobTick == 5) {
        progress = 0.90;
        stageLabel = enableTranslate ? 'LLM 字幕翻译' : '生成字幕文件';
        logs.add(
          enableTranslate
              ? '[翻译] 日语 → $targetLang（已套用词典术语）'
              : '[导出] 正在写入字幕文件',
        );
      } else {
        timer.cancel();
        _jobTimer = null;
        isRunning = false;
        jobFinishedBanner = true;
        progress = 1.0;
        stageLabel = '处理完成';
        logs.add('[完成] 已导出 ${outputFormats.map((e) => e.toUpperCase()).join(' / ')}');
        historyJobs.insert(
          0,
          DemoHistoryJob(
            id: 'j_${DateTime.now().microsecondsSinceEpoch}',
            fileName: firstFile.name,
            status: DemoJobStatus.completed,
            modelName: activeModel.name,
            audioDuration: firstFile.duration,
            elapsed: activeElapsedLabel,
            rtfLabel: activeModel.id == 'kanaria' ? '9.4× 实时' : '4.8× 实时',
            formats: outputFormats.map((e) => e.toUpperCase()).toList(),
            finishedAt: '刚刚',
            subtitles: const [
              DemoSubtitleLine(
                start: '00:00:03.40',
                end: '00:00:07.90',
                ja: 'ねえ、今日はもう寝る時間だよ。',
                zh: '呐，今天差不多该睡觉了哦。',
              ),
              DemoSubtitleLine(
                start: '00:00:08.50',
                end: '00:00:13.20',
                ja: '電気を消して、少しだけお話ししよう。',
                zh: '把灯关掉，再稍微聊一会儿吧。',
              ),
              DemoSubtitleLine(
                start: '00:00:14.00',
                end: '00:00:18.60',
                ja: '明日も良い一日になりますように。',
                zh: '愿明天也是美好的一天。',
              ),
            ],
          ),
        );
      }
      notifyListeners();
    });
  }

  void cancelDemoJob() {
    if (!isRunning) return;
    _jobTimer?.cancel();
    _jobTimer = null;
    isRunning = false;
    stageLabel = '已取消';
    logs.add('[取消] 用户手动终止当前转写任务');
    notifyListeners();
  }

  @override
  void dispose() {
    _jobTimer?.cancel();
    for (final timer in _downloadTimers.values) {
      timer.cancel();
    }
    _downloadTimers.clear();
    super.dispose();
  }
}
