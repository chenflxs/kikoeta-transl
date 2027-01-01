import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../../asr_preset_models.dart';
import 'live_mobile_shell.dart';
import 'live_mobile_widgets.dart';

/// Full customizable `sherpa-onnx` ASR parameters subpage where every control
/// is genuinely wired to `SherpaAsrStage` / `SherpaOnnxRuntime` and persisted
/// per preset (`kanaria`, `haas-ja-v1.5`, and user-created custom presets).
class LiveAsrParamsSubpage extends StatefulWidget {
  const LiveAsrParamsSubpage({super.key, required this.app});

  final AppState app;

  @override
  State<LiveAsrParamsSubpage> createState() => _LiveAsrParamsSubpageState();
}

class _LiveAsrParamsSubpageState extends State<LiveAsrParamsSubpage> {
  static const List<String> _builtInPresets = ['kanaria', 'haas-ja-v1.5'];

  /// Windows-tuned `Haas-ja v1.5` baseline.
  static const Map<String, dynamic> _haasBaseline = {
    'threads': '4',
    'offset_t': '0',
    'duration': '0',
    'enable_vad': true,
    'vad_model': 'silero',
    'vad_threshold': '0.30',
    'vad_max_speech': '30',
    'vad_min_silence': '300',
    'vad_min_speech': '200',
    'real_audio_pad_pre_ms': '250',
    'real_audio_pad_post_ms': '150',
    'edge_pad_ms': '0',
    'edge_fade_ms': '0',
    'peak_normalize': '0.0',
    'decoding_method': 'greedy_search',
    'max_active_paths': '4',
    'blank_penalty': '0.0',
    'split_on_punct': true,
    'no_punctuation': false,
    'max_len': '0',
  };

  /// 18:22 full-audio benchmark winner for `Kanaria v1.0`.
  static final Map<String, dynamic> _kanariaBaseline = {
    ..._haasBaseline,
    'vad_min_silence': '500',
    'real_audio_pad_pre_ms': '200',
    'edge_pad_ms': '320',
    'edge_fade_ms': '10',
    'peak_normalize': '0.95',
  };

  static Map<String, dynamic> _baselineForPreset(String name) {
    final family = asrPresetFamily(name);
    if (family == 'haas-ja-v1.5') return _haasBaseline;
    return _kanariaBaseline;
  }

  final Map<String, Map<String, dynamic>> _presets = {};
  late String _selectedPreset;

  late int _threads;
  late double _vadThreshold;
  late bool _enableVad;
  late bool _enablePeakNorm;
  late String _decodingMethod;
  late bool _splitOnPunct;
  late bool _noPunctuation;
  bool _syncingThreshold = false;

  late final TextEditingController _offsetT;
  late final TextEditingController _duration;
  late final TextEditingController _vadThresholdCtrl;
  late final TextEditingController _vadMaxSpeech;
  late final TextEditingController _vadMinSilence;
  late final TextEditingController _vadMinSpeech;
  late final TextEditingController _realPadPre;
  late final TextEditingController _realPadPost;
  late final TextEditingController _edgePadMs;
  late final TextEditingController _edgeFadeMs;
  late final TextEditingController _peakNormalize;
  late final TextEditingController _maxActivePaths;
  late final TextEditingController _blankPenalty;
  late final TextEditingController _maxLen;

  @override
  void initState() {
    super.initState();
    final s = widget.app.settings;
    final asr = s['asr'] is Map ? s['asr'] as Map : const {};

    _offsetT = TextEditingController();
    _duration = TextEditingController();
    _vadThresholdCtrl = TextEditingController();
    _vadMaxSpeech = TextEditingController();
    _vadMinSilence = TextEditingController();
    _vadMinSpeech = TextEditingController();
    _realPadPre = TextEditingController();
    _realPadPost = TextEditingController();
    _edgePadMs = TextEditingController();
    _edgeFadeMs = TextEditingController();
    _peakNormalize = TextEditingController();
    _maxActivePaths = TextEditingController();
    _blankPenalty = TextEditingController();
    _maxLen = TextEditingController();

    _initPresets(s, asr);
    _applyForm(_presets[_selectedPreset] ?? _currentValuesFromAsr(asr));
  }

  void _initPresets(Map<String, dynamic> settings, Map asr) {
    _presets.clear();
    final stored = settings['asr_presets'];
    if (stored is Map) {
      for (final entry in stored.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final name = entry.key as String;
        final raw = entry.value as Map;
        final family = asrPresetFamily(name, basePreset: raw['base_preset']);
        _presets[name] = {
          ..._baselineForPreset(family ?? name),
          for (final item in raw.entries)
            if (item.key is String) item.key as String: item.value,
          'base_preset': ?family,
        };
      }
    }
    // Always refresh built-in presets with benchmarked baselines while
    // preserving user-created custom presets.
    for (final name in _builtInPresets) {
      final baseline = _baselineForPreset(name);
      _presets[name] = {
        ...baseline,
        'base_preset': name,
      };
    }

    final savedSelected = settings['asr_preset'];
    if (savedSelected is String && _presets.containsKey(savedSelected)) {
      _selectedPreset = savedSelected;
    } else {
      final backend = '${asr['backend'] ?? 'kanaria'}'.trim().toLowerCase();
      _selectedPreset = backend.contains('haas') ? 'haas-ja-v1.5' : 'kanaria';
    }
  }

  Map<String, dynamic> _currentValuesFromAsr(Map asr) {
    final backend = '${asr['backend'] ?? 'kanaria'}'.trim().toLowerCase();
    final baseline = _baselineForPreset(
      backend.contains('haas') ? 'haas-ja-v1.5' : 'kanaria',
    );
    String nonNegOrBaseline(Object? raw, String key) {
      final n = num.tryParse('${raw ?? ''}'.trim());
      if (n == null || n < 0) return '${baseline[key]}';
      return n is int ? '$n' : '$n';
    }

    return {
      ...baseline,
      'threads': _text(asr['threads'], '${baseline['threads']}'),
      'offset_t': _text(asr['offset_t'], '0'),
      'duration': _text(asr['duration'], '0'),
      'enable_vad': asr['enable_vad'] != false,
      'vad_threshold': _text(asr['vad_threshold'], '0.30'),
      'vad_max_speech': _text(asr['vad_max_speech_duration_s'], '30'),
      'vad_min_silence': _text(
        asr['vad_min_silence_duration_ms'],
        '${baseline['vad_min_silence']}',
      ),
      'vad_min_speech': _text(
        asr['vad_min_speech_duration_ms'],
        '${baseline['vad_min_speech']}',
      ),
      'real_audio_pad_pre_ms': nonNegOrBaseline(
        asr['real_audio_pad_pre_ms'],
        'real_audio_pad_pre_ms',
      ),
      'real_audio_pad_post_ms': nonNegOrBaseline(
        asr['real_audio_pad_post_ms'],
        'real_audio_pad_post_ms',
      ),
      'edge_pad_ms': nonNegOrBaseline(asr['edge_pad_ms'], 'edge_pad_ms'),
      'edge_fade_ms': nonNegOrBaseline(asr['edge_fade_ms'], 'edge_fade_ms'),
      'peak_normalize': nonNegOrBaseline(
        asr['peak_normalize'],
        'peak_normalize',
      ),
      'decoding_method': _text(asr['decoding_method'], 'greedy_search'),
      'max_active_paths': _text(asr['max_active_paths'], '4'),
      'blank_penalty': _text(asr['blank_penalty'], '0.0'),
      'split_on_punct': asr['split_on_punct'] != false,
      'no_punctuation': asr['no_punctuation'] == true,
      'max_len': _text(asr['max_len'], '0'),
    };
  }

  void _applyForm(Map<String, dynamic> values) {
    _threads = ((int.tryParse('${values['threads'] ?? '4'}') ?? 4)).clamp(1, 4);
    final rawThresh =
        double.tryParse('${values['vad_threshold'] ?? '0.30'}') ?? 0.30;
    _vadThreshold = rawThresh.clamp(0.05, 0.95);
    _syncingThreshold = true;
    _vadThresholdCtrl.text = _vadThreshold.toStringAsFixed(2);
    _syncingThreshold = false;

    _enableVad = values['enable_vad'] != false;
    final rawPeak =
        double.tryParse('${values['peak_normalize'] ?? '0.0'}') ?? 0.0;
    _enablePeakNorm = rawPeak > 0;
    _peakNormalize.text = _enablePeakNorm
        ? rawPeak.clamp(0.05, 1.0).toStringAsFixed(2)
        : '0.95';

    final method = '${values['decoding_method'] ?? 'greedy_search'}'.trim();
    _decodingMethod = method == 'modified_beam_search'
        ? 'modified_beam_search'
        : 'greedy_search';
    _splitOnPunct = values['split_on_punct'] != false;
    _noPunctuation = values['no_punctuation'] == true;

    _offsetT.text = _text(values['offset_t'], '0');
    _duration.text = _text(values['duration'], '0');
    _vadMaxSpeech.text = _text(values['vad_max_speech'], '30');
    _vadMinSilence.text = _text(values['vad_min_silence'], '500');
    _vadMinSpeech.text = _text(values['vad_min_speech'], '200');
    _realPadPre.text = _text(values['real_audio_pad_pre_ms'], '200');
    _realPadPost.text = _text(values['real_audio_pad_post_ms'], '150');
    _edgePadMs.text = _text(values['edge_pad_ms'], '0');
    _edgeFadeMs.text = _text(values['edge_fade_ms'], '0');
    _maxActivePaths.text = _text(values['max_active_paths'], '4');
    _blankPenalty.text = _text(values['blank_penalty'], '0.0');
    _maxLen.text = _text(values['max_len'], '0');
  }

  Map<String, dynamic> _collectForm({String? basePreset}) {
    final resolvedFamily =
        basePreset ??
        asrPresetFamily(
          _selectedPreset,
          basePreset: _presets[_selectedPreset]?['base_preset'],
        ) ??
        'kanaria';
    final baseline = _baselineForPreset(resolvedFamily);
    final peakVal = _enablePeakNorm
        ? (double.tryParse(_peakNormalize.text.trim()) ?? 0.95)
              .clamp(0.05, 1.0)
              .toStringAsFixed(2)
        : '0.0';

    return {
      ...baseline,
      'threads': '$_threads',
      'offset_t': _text(_offsetT.text, '0'),
      'duration': _text(_duration.text, '0'),
      'enable_vad': _enableVad,
      'vad_model': 'silero',
      'vad_threshold': _vadThreshold.toStringAsFixed(2),
      'vad_max_speech': _text(_vadMaxSpeech.text, '30'),
      'vad_min_silence': _text(
        _vadMinSilence.text,
        '${baseline['vad_min_silence']}',
      ),
      'vad_min_speech': _text(_vadMinSpeech.text, '200'),
      'real_audio_pad_pre_ms': _text(
        _realPadPre.text,
        '${baseline['real_audio_pad_pre_ms']}',
      ),
      'real_audio_pad_post_ms': _text(
        _realPadPost.text,
        '${baseline['real_audio_pad_post_ms']}',
      ),
      'edge_pad_ms': _text(_edgePadMs.text, '${baseline['edge_pad_ms']}'),
      'edge_fade_ms': _text(_edgeFadeMs.text, '${baseline['edge_fade_ms']}'),
      'peak_normalize': peakVal,
      'decoding_method': _decodingMethod,
      'max_active_paths': _text(_maxActivePaths.text, '4'),
      'blank_penalty': _text(_blankPenalty.text, '0.0'),
      'split_on_punct': _splitOnPunct,
      'no_punctuation': _noPunctuation,
      'max_len': _text(_maxLen.text, '0'),
      'base_preset': resolvedFamily,
    };
  }

  String _text(Object? raw, String fallback) {
    final t = '${raw ?? ''}'.trim();
    return t.isEmpty ? fallback : t;
  }

  String _presetDisplayName(String name) => switch (name) {
    'kanaria' => 'Kanaria v1.0 预设',
    'haas-ja-v1.5' => 'Haas-ja v1.5 预设',
    _ => name,
  };

  bool get _isCustomPreset => !_builtInPresets.contains(_selectedPreset);

  String _nextCustomPresetName() {
    final base = _selectedPreset.replaceFirst(RegExp(r'-自定义预设\d+$'), '');
    var n = 1;
    while (_presets.containsKey('$base-自定义预设$n')) {
      n++;
    }
    return '$base-自定义预设$n';
  }

  void _selectPreset(String name) {
    final target = _presets[name];
    if (target == null) return;
    setState(() {
      _selectedPreset = name;
      _applyForm(target);
    });
  }

  Future<void> _saveAsCustomPreset() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _PresetNameDialog(initialName: _nextCustomPresetName()),
    );
    if (name == null || name.isEmpty) return;
    if (_builtInPresets.contains(name)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('不能覆盖内置预设名称')),
      );
      return;
    }
    final family = asrPresetFamily(
      _selectedPreset,
      basePreset: _presets[_selectedPreset]?['base_preset'],
    );
    setState(() {
      _presets[name] = _collectForm(basePreset: family ?? 'kanaria');
      _selectedPreset = name;
    });
    await _save(toast: '已另存并应用预设：$name');
  }

  Future<void> _deleteCurrentCustomPreset() async {
    if (!_isCustomPreset) return;
    final removed = _selectedPreset;
    setState(() {
      _presets.remove(removed);
      _selectedPreset = 'kanaria';
      _applyForm(_presets[_selectedPreset]!);
    });
    await _save(toast: '已删除预设：$removed');
  }

  void _resetToWindowsBaseline() {
    final family =
        asrPresetFamily(
          _selectedPreset,
          basePreset: _presets[_selectedPreset]?['base_preset'],
        ) ??
        'kanaria';
    final baseline = _baselineForPreset(family);
    setState(() {
      _applyForm(baseline);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已重置为默认预设')),
    );
  }

  @override
  void dispose() {
    _offsetT.dispose();
    _duration.dispose();
    _vadThresholdCtrl.dispose();
    _vadMaxSpeech.dispose();
    _vadMinSilence.dispose();
    _vadMinSpeech.dispose();
    _realPadPre.dispose();
    _realPadPost.dispose();
    _edgePadMs.dispose();
    _edgeFadeMs.dispose();
    _peakNormalize.dispose();
    _maxActivePaths.dispose();
    _blankPenalty.dispose();
    _maxLen.dispose();
    super.dispose();
  }

  Future<void> _save({String toast = '已保存听写参数与预设'}) async {
    final offset = (int.tryParse(_offsetT.text.trim()) ?? 0).clamp(0, 1 << 30);
    final dur = (int.tryParse(_duration.text.trim()) ?? 0).clamp(0, 1 << 30);
    final vadMax = (double.tryParse(_vadMaxSpeech.text.trim()) ?? 30.0)
        .clamp(3.0, 30.0);
    final vadMinSil = (int.tryParse(_vadMinSilence.text.trim()) ?? 500)
        .clamp(100, 5000);
    final vadMinSpeech = (int.tryParse(_vadMinSpeech.text.trim()) ?? 200)
        .clamp(50, 5000);
    final prePad = (int.tryParse(_realPadPre.text.trim()) ?? 0).clamp(0, 2000);
    final postPad = (int.tryParse(_realPadPost.text.trim()) ?? 0).clamp(
      0,
      2000,
    );
    final edgePad = (int.tryParse(_edgePadMs.text.trim()) ?? 0).clamp(0, 2000);
    final edgeFade = (int.tryParse(_edgeFadeMs.text.trim()) ?? 0).clamp(
      0,
      500,
    );
    final peakNorm = _enablePeakNorm
        ? (double.tryParse(_peakNormalize.text.trim()) ?? 0.95)
              .clamp(0.05, 1.0)
        : 0.0;
    final maxPaths = (int.tryParse(_maxActivePaths.text.trim()) ?? 4)
        .clamp(1, 16);
    final blankPen = (double.tryParse(_blankPenalty.text.trim()) ?? 0.0)
        .clamp(-10.0, 10.0);
    final maxLen = (int.tryParse(_maxLen.text.trim()) ?? 0).clamp(0, 500);

    final family =
        asrPresetFamily(
          _selectedPreset,
          basePreset: _presets[_selectedPreset]?['base_preset'],
        ) ??
        'kanaria';
    _presets[_selectedPreset] = _collectForm(basePreset: family);

    await widget.app.updateSettings((next) {
      final asr = next['asr'] is Map
          ? Map<String, dynamic>.from(next['asr'] as Map)
          : <String, dynamic>{};
      if (family == 'kanaria' || family == 'haas-ja-v1.5') {
        asr['backend'] = family;
      }
      asr['threads'] = _threads;
      asr['offset_t'] = offset;
      asr['duration'] = dur;
      asr['enable_vad'] = _enableVad;
      asr['force_aligner'] = false;
      asr['vad_model'] = 'silero';
      asr['vad_threshold'] = double.parse(_vadThreshold.toStringAsFixed(2));
      asr['vad_max_speech_duration_s'] = vadMax;
      asr['vad_min_silence_duration_ms'] = vadMinSil;
      asr['vad_min_speech_duration_ms'] = vadMinSpeech;
      asr['real_audio_pad_pre_ms'] = prePad;
      asr['real_audio_pad_post_ms'] = postPad;
      asr['edge_pad_ms'] = edgePad;
      asr['edge_fade_ms'] = edgeFade;
      asr['peak_normalize'] = double.parse(peakNorm.toStringAsFixed(2));
      asr['decoding_method'] = _decodingMethod;
      asr['max_active_paths'] = maxPaths;
      asr['blank_penalty'] = blankPen;
      asr['split_on_punct'] = _splitOnPunct;
      asr['no_punctuation'] = _noPunctuation;
      asr['max_len'] = maxLen;
      next['asr'] = asr;
      next['asr_preset'] = _selectedPreset;
      next['asr_presets'] = {
        for (final entry in _presets.entries)
          entry.key: Map<String, dynamic>.from(entry.value),
      };
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(toast)));
  }

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    final threadHint = switch (_threads) {
      1 => '省电后台',
      2 => '轻度静音',
      3 => '边播边转',
      _ => '离线满速',
    };
    final orderedPresets = [
      ..._builtInPresets,
      for (final key in _presets.keys)
        if (!_builtInPresets.contains(key)) key,
    ];

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('听写参数'), backgroundColor: p.bg),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          const LiveGroupLabel(text: '听写预设'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in orderedPresets)
                    ChoiceChip(
                      label: Text(_presetDisplayName(name)),
                      selected: _selectedPreset == name,
                      onSelected: (_) => _selectPreset(name),
                      selectedColor: p.accent.withValues(alpha: 0.2),
                      side: BorderSide(
                        color: _selectedPreset == name ? p.accent : p.border,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: _saveAsCustomPreset,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      side: BorderSide(color: p.border),
                    ),
                    icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                    label: const Text('另存为预设'),
                  ),
                  if (_isCustomPreset)
                    OutlinedButton.icon(
                      onPressed: _deleteCurrentCustomPreset,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        foregroundColor: p.red,
                        side: BorderSide(color: p.red.withValues(alpha: 0.4)),
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                      label: const Text('删除预设'),
                    ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: '基础与截取范围'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Row(
                children: [
                  Text(
                    '推理线程数',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '$_threads 线程 · $threadHint',
                    style: TextStyle(
                      color: p.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _threads.toDouble(),
                min: 1,
                max: 4,
                divisions: 3,
                activeColor: p.accent,
                onChanged: (v) => setState(() => _threads = v.round()),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: LiveLabeledField(
                      label: '起始偏移 (ms)',
                      controller: _offsetT,
                      hint: '0',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LiveLabeledField(
                      label: '截取时长 (ms，0=全部)',
                      controller: _duration,
                      hint: '0',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: 'Silero VAD 静音检测'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              LiveSwitchRow(
                title: '启用 Silero VAD 切段',
                value: _enableVad,
                onChanged: (v) => setState(() => _enableVad = v),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'VAD 灵敏度阈值',
                          style: TextStyle(
                            color: p.text,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Slider(
                          value: _vadThreshold,
                          min: 0.05,
                          max: 0.95,
                          activeColor: p.accent,
                          onChanged: _enableVad
                              ? (v) {
                                  setState(() {
                                    _vadThreshold = v;
                                    _syncingThreshold = true;
                                    _vadThresholdCtrl.text = v.toStringAsFixed(
                                      2,
                                    );
                                    _syncingThreshold = false;
                                  });
                                }
                              : null,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 82,
                    child: LiveLabeledField(
                      label: '精确值',
                      controller: _vadThresholdCtrl,
                      hint: '0.30',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (raw) {
                        if (_syncingThreshold) return;
                        final parsed = double.tryParse(raw.trim());
                        if (parsed != null) {
                          setState(
                            () => _vadThreshold = parsed.clamp(0.05, 0.95),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: LiveLabeledField(
                      label: '最长语音段 (s)',
                      controller: _vadMaxSpeech,
                      hint: '30',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: LiveLabeledField(
                      label: '最短静音 (ms)',
                      controller: _vadMinSilence,
                      hint: '500',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: LiveLabeledField(
                      label: '最短语音 (ms)',
                      controller: _vadMinSpeech,
                      hint: '200',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: '音频预处理与补白'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Row(
                children: [
                  Expanded(
                    child: LiveLabeledField(
                      label: '实音前扩 (ms)',
                      controller: _realPadPre,
                      hint: '200',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LiveLabeledField(
                      label: '实音后扩 (ms)',
                      controller: _realPadPost,
                      hint: '150',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: LiveLabeledField(
                      label: '首尾零补白 (ms，0=关)',
                      controller: _edgePadMs,
                      hint: '320',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LiveLabeledField(
                      label: '边缘淡入淡出 (ms)',
                      controller: _edgeFadeMs,
                      hint: '10',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LiveSwitchRow(
                title: '峰值归一化',
                value: _enablePeakNorm,
                onChanged: (v) => setState(() => _enablePeakNorm = v),
              ),
              if (_enablePeakNorm) ...[
                const SizedBox(height: 10),
                LiveLabeledField(
                  label: '目标峰值（0.05–1.00）',
                  controller: _peakNormalize,
                  hint: '0.95',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ],
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: '解码与字幕后处理'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Text(
                '解码方式',
                style: TextStyle(
                  color: p.text,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('greedy_search'),
                    selected: _decodingMethod == 'greedy_search',
                    onSelected: (_) =>
                        setState(() => _decodingMethod = 'greedy_search'),
                    selectedColor: p.accent.withValues(alpha: 0.2),
                    side: BorderSide(
                      color: _decodingMethod == 'greedy_search'
                          ? p.accent
                          : p.border,
                    ),
                  ),
                  ChoiceChip(
                    label: const Text('modified_beam_search'),
                    selected: _decodingMethod == 'modified_beam_search',
                    onSelected: (_) => setState(
                      () => _decodingMethod = 'modified_beam_search',
                    ),
                    selectedColor: p.accent.withValues(alpha: 0.2),
                    side: BorderSide(
                      color: _decodingMethod == 'modified_beam_search'
                          ? p.accent
                          : p.border,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (_decodingMethod == 'modified_beam_search') ...[
                    Expanded(
                      child: LiveLabeledField(
                        label: '束宽',
                        controller: _maxActivePaths,
                        hint: '4',
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: LiveLabeledField(
                      label: 'Blank 惩罚',
                      controller: _blankPenalty,
                      hint: '0.0',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LiveSwitchRow(
                title: '按标点切分字幕',
                value: _splitOnPunct,
                onChanged: (v) => setState(() => _splitOnPunct = v),
              ),
              const SizedBox(height: 6),
              LiveSwitchRow(
                title: '去除标点符号',
                value: _noPunctuation,
                onChanged: (v) => setState(() => _noPunctuation = v),
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: '单行最大字数（0=不限制）',
                controller: _maxLen,
                hint: '0',
                keyboardType: TextInputType.number,
              ),
            ],
          ),

          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _resetToWindowsBaseline,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    side: BorderSide(color: p.border),
                  ),
                  child: const Text('重置推荐值'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('保存听写参数'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PresetNameDialog extends StatefulWidget {
  const _PresetNameDialog({required this.initialName});

  final String initialName;

  @override
  State<_PresetNameDialog> createState() => _PresetNameDialogState();
}

class _PresetNameDialogState extends State<_PresetNameDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('另存为自定义预设'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        decoration: const InputDecoration(labelText: '预设名称'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
