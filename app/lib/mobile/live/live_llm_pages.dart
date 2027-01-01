import 'package:flutter/material.dart';

import '../../app_state.dart';
import 'live_mobile_shell.dart';
import 'live_mobile_widgets.dart';

const _sourceLangs = [
  ('ja', '日本語'),
  ('en', 'English'),
  ('zh', '中文'),
  ('ko', '한국어'),
  ('ru', 'русский'),
  ('fr', 'Français'),
  ('auto', '自动检测'),
];

const _targetLangs = [
  ('zh-cn', '简体中文'),
  ('zh-tw', '繁體中文'),
  ('en', 'English'),
  ('ja', '日本語'),
  ('ko', '한국어'),
  ('ru', 'русский'),
  ('fr', 'Français'),
];

const _translators = [
  ('ForGal-json', 'ForGal-json · Gal JSON'),
  ('ForNovel', 'ForNovel · 小说 TSV'),
  ('ForGal-tsv', 'ForGal-tsv · Gal TSV'),
  ('galtransl-v3', 'galtransl-v3 · Sakura/GalTransl'),
  ('sakura-v1.0', 'sakura-v1.0 · Sakura'),
];

/// Split API configuration page:
/// 1) Source/Target language & Translator engine
/// 2) Independent Correction API card
/// 3) Independent Translation API card (OpenAI + Sakura/GalTransl endpoint)
class LiveLlmApiSubpage extends StatefulWidget {
  const LiveLlmApiSubpage({super.key, required this.app});

  final AppState app;

  @override
  State<LiveLlmApiSubpage> createState() => _LiveLlmApiSubpageState();
}

class _LiveLlmApiSubpageState extends State<LiveLlmApiSubpage> {
  late String _sourceLang;
  late String _targetLang;
  late String _translator;

  // Correction API controllers
  late final TextEditingController _correctUrl;
  late final TextEditingController _correctKey;
  late final TextEditingController _correctModel;
  bool _obscureCorrectKey = true;
  bool _testingCorrect = false;

  // Translation API controllers
  late final TextEditingController _translateUrl;
  late final TextEditingController _translateKey;
  late final TextEditingController _translateModel;
  late final TextEditingController _sakuraEndpoint;
  late final TextEditingController _sakuraModel;
  bool _obscureTranslateKey = true;
  bool _testingTranslate = false;

  @override
  void initState() {
    super.initState();
    final s = widget.app.settings;
    final correct = s['correct'] is Map ? s['correct'] as Map : const {};
    final translate = s['translate'] is Map ? s['translate'] as Map : const {};
    final openai = translate['openai'] is Map
        ? translate['openai'] as Map
        : const {};

    _sourceLang = '${s['source_lang'] ?? 'ja'}';
    _targetLang = '${s['target_lang'] ?? 'zh-cn'}';
    _translator = '${translate['translator'] ?? 'ForGal-json'}';

    _correctUrl = TextEditingController(text: '${correct['base_url'] ?? ''}');
    _correctKey = TextEditingController(text: '${correct['api_key'] ?? ''}');
    _correctModel = TextEditingController(text: '${correct['model'] ?? ''}');

    _translateUrl = TextEditingController(text: '${openai['base_url'] ?? ''}');
    _translateKey = TextEditingController(text: '${openai['api_key'] ?? ''}');
    _translateModel = TextEditingController(text: '${openai['model'] ?? ''}');
    _sakuraEndpoint = TextEditingController(
      text: '${translate['sakura_endpoint'] ?? 'http://127.0.0.1:8080'}',
    );
    _sakuraModel = TextEditingController(
      text: '${translate['sakura_model'] ?? ''}',
    );
  }

  @override
  void dispose() {
    _correctUrl.dispose();
    _correctKey.dispose();
    _correctModel.dispose();
    _translateUrl.dispose();
    _translateKey.dispose();
    _translateModel.dispose();
    _sakuraEndpoint.dispose();
    _sakuraModel.dispose();
    super.dispose();
  }

  bool get _isSakuraTranslator =>
      _translator == 'sakura-v1.0' || _translator == 'galtransl-v3';

  Future<void> _fetchModels({
    required String kind,
    required String baseUrl,
    required String apiKey,
    required TextEditingController targetModelCtrl,
  }) async {
    final trimmedUrl = baseUrl.trim();
    if (trimmedUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写接口地址（Base URL）')),
      );
      return;
    }
    setState(() {
      if (kind == 'correct') {
        _testingCorrect = true;
      } else {
        _testingTranslate = true;
      }
    });
    try {
      final models = await widget.app.engine.listOpenAiModels(
        baseUrl: trimmedUrl,
        apiKey: apiKey.trim(),
        kind: kind,
      );
      if (!mounted) return;
      if (models.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('连接成功，但接口未返回可选模型列表')),
        );
        return;
      }
      await _showModelPicker(
        title: kind == 'correct' ? '选择校对模型' : '选择翻译模型',
        models: models,
        current: targetModelCtrl.text.trim(),
        onPick: (picked) => targetModelCtrl.text = picked,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('连接/拉取失败：$error')),
      );
    } finally {
      if (mounted) {
        setState(() {
          if (kind == 'correct') {
            _testingCorrect = false;
          } else {
            _testingTranslate = false;
          }
        });
      }
    }
  }

  Future<void> _showModelPicker({
    required String title,
    required List<String> models,
    required String current,
    required ValueChanged<String> onPick,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final p = liveMobilePaletteOf(sheetContext);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${models.length} 个模型',
                        style: TextStyle(color: p.dim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: p.border),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: models.length,
                    itemBuilder: (context, index) {
                      final m = models[index];
                      final selected = m == current;
                      return ListTile(
                        dense: true,
                        title: Text(
                          m,
                          style: TextStyle(
                            color: selected ? p.accent : p.text,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        trailing: selected
                            ? Icon(Icons.check_rounded, color: p.accent)
                            : null,
                        onTap: () {
                          onPick(m);
                          Navigator.pop(sheetContext);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _save() async {
    final cUrl = _correctUrl.text.trim();
    final cKey = _correctKey.text.trim();
    final cModel = _correctModel.text.trim();
    final tUrl = _translateUrl.text.trim();
    final tKey = _translateKey.text.trim();
    final tModel = _translateModel.text.trim();
    final sEndpoint = _sakuraEndpoint.text.trim();
    final sModel = _sakuraModel.text.trim();

    await widget.app.updateSettings((next) {
      next['source_lang'] = _sourceLang;
      next['target_lang'] = _targetLang;

      final correct = next['correct'] is Map
          ? Map<String, dynamic>.from(next['correct'] as Map)
          : <String, dynamic>{};
      correct['base_url'] = cUrl;
      correct['api_key'] = cKey;
      correct['model'] = cModel;
      next['correct'] = correct;

      final translate = next['translate'] is Map
          ? Map<String, dynamic>.from(next['translate'] as Map)
          : <String, dynamic>{};
      final openai = translate['openai'] is Map
          ? Map<String, dynamic>.from(translate['openai'] as Map)
          : <String, dynamic>{};
      openai['base_url'] = tUrl;
      openai['api_key'] = tKey;
      openai['model'] = tModel;
      translate['translator'] = _translator;
      translate['openai'] = openai;
      translate['sakura_endpoint'] = sEndpoint;
      translate['sakura_model'] = sModel;
      next['translate'] = translate;
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存校对与翻译 API 设置')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('校对与翻译 API'), backgroundColor: p.bg),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          const LiveGroupLabel(text: '语言与翻译引擎'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Text(
                '源语言',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in _sourceLangs)
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: _sourceLang == entry.$1,
                      onSelected: (_) =>
                          setState(() => _sourceLang = entry.$1),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '目标语言',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in _targetLangs)
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: _targetLang == entry.$1,
                      onSelected: (_) =>
                          setState(() => _targetLang = entry.$1),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '翻译器模板',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _translators.any((t) => t.$1 == _translator)
                    ? _translator
                    : 'ForGal-json',
                isExpanded: true,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: p.surface2,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide(color: p.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide(color: p.border),
                  ),
                ),
                items: [
                  for (final t in _translators)
                    DropdownMenuItem(value: t.$1, child: Text(t.$2)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _translator = v);
                },
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: '校对模型 API'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              LiveLabeledField(
                label: '接口地址（Base URL）',
                controller: _correctUrl,
                hint: 'https://api.openai.com/v1',
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: 'API Key',
                controller: _correctKey,
                obscureText: _obscureCorrectKey,
                suffix: IconButton(
                  onPressed: () =>
                      setState(() => _obscureCorrectKey = !_obscureCorrectKey),
                  icon: Icon(
                    _obscureCorrectKey
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: p.dim,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: '校对模型名称',
                controller: _correctModel,
                hint: 'gpt-4.1-mini / deepseek-chat',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _testingCorrect
                    ? null
                    : () => _fetchModels(
                        kind: 'correct',
                        baseUrl: _correctUrl.text,
                        apiKey: _correctKey.text,
                        targetModelCtrl: _correctModel,
                      ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: p.border),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(_testingCorrect ? '拉取中…' : '测试连接并拉取校对模型'),
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: '翻译模型 API'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              LiveLabeledField(
                label: '接口地址（Base URL）',
                controller: _translateUrl,
                hint: 'https://api.deepseek.com/v1',
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: 'API Key',
                controller: _translateKey,
                obscureText: _obscureTranslateKey,
                suffix: IconButton(
                  onPressed: () => setState(
                    () => _obscureTranslateKey = !_obscureTranslateKey,
                  ),
                  icon: Icon(
                    _obscureTranslateKey
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: p.dim,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: '翻译模型名称',
                controller: _translateModel,
                hint: 'deepseek-chat / gemini-2.5-flash',
              ),
              if (_isSakuraTranslator) ...[
                const SizedBox(height: 12),
                Divider(height: 1, color: p.border),
                const SizedBox(height: 12),
                LiveLabeledField(
                  label: 'Sakura 接口地址',
                  controller: _sakuraEndpoint,
                  hint: 'http://127.0.0.1:8080',
                ),
                const SizedBox(height: 12),
                LiveLabeledField(
                  label: 'Sakura 模型名称',
                  controller: _sakuraModel,
                  hint: 'sakura-14b-qwen2.5-v1.0',
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _testingTranslate
                    ? null
                    : () => _fetchModels(
                        kind: 'translate',
                        baseUrl: _translateUrl.text,
                        apiKey: _translateKey.text,
                        targetModelCtrl: _translateModel,
                      ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: p.border),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(_testingTranslate ? '拉取中…' : '测试连接并拉取翻译模型'),
              ),
            ],
          ),

          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('保存 API 与模型'),
          ),
        ],
      ),
    );
  }
}

/// Dedicated model parameters page mirroring desktop `ModelParamsPage`.
class LiveModelParamsSubpage extends StatefulWidget {
  const LiveModelParamsSubpage({super.key, required this.app});

  final AppState app;

  @override
  State<LiveModelParamsSubpage> createState() => _LiveModelParamsSubpageState();
}

class _LiveModelParamsSubpageState extends State<LiveModelParamsSubpage> {
  late final TextEditingController _correctPrompt;
  late final TextEditingController _correctTemperature;
  late final TextEditingController _correctMaxTokens;
  late final TextEditingController _translatePrompt;
  late final TextEditingController _contextNum;
  late final TextEditingController _batchSize;
  late final TextEditingController _tokenLimit;
  bool _correctThinking = false;
  bool _translateThinking = true;
  bool _indexCompat = false;
  late String _promptMode;

  @override
  void initState() {
    super.initState();
    final s = widget.app.settings;
    final correct = s['correct'] is Map ? s['correct'] as Map : const {};
    final translate = s['translate'] is Map ? s['translate'] as Map : const {};

    _correctPrompt = TextEditingController(text: '${correct['prompt'] ?? ''}');
    _correctTemperature = TextEditingController(
      text: _text(correct['temperature'], '0.2'),
    );
    _correctMaxTokens = TextEditingController(
      text: _text(correct['max_tokens'], '4096'),
    );
    _correctThinking = correct['enable_thinking'] == true;

    _translatePrompt = TextEditingController(
      text: '${translate['prompt'] ?? ''}',
    );
    _contextNum = TextEditingController(
      text: _text(translate['context_num'], '10'),
    );
    _batchSize = TextEditingController(
      text: _text(translate['batch_size'], '10'),
    );
    _tokenLimit = TextEditingController(
      text: _text(translate['token_limit'], '1024'),
    );
    _translateThinking = translate['enable_thinking'] != false;
    _indexCompat = translate['index_compat'] == true;
    _promptMode = '${translate['prompt_mode'] ?? 'append'}' == 'overwrite'
        ? 'overwrite'
        : 'append';
  }

  String _text(Object? raw, String fallback) {
    final t = '${raw ?? ''}'.trim();
    return t.isEmpty ? fallback : t;
  }

  @override
  void dispose() {
    _correctPrompt.dispose();
    _correctTemperature.dispose();
    _correctMaxTokens.dispose();
    _translatePrompt.dispose();
    _contextNum.dispose();
    _batchSize.dispose();
    _tokenLimit.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cPrompt = _correctPrompt.text;
    final cTemp = double.tryParse(_correctTemperature.text.trim()) ?? 0.2;
    final cMaxTokens = int.tryParse(_correctMaxTokens.text.trim()) ?? 4096;
    final tPrompt = _translatePrompt.text;
    final ctx = int.tryParse(_contextNum.text.trim()) ?? 10;
    final batch = int.tryParse(_batchSize.text.trim()) ?? 10;
    final limit = int.tryParse(_tokenLimit.text.trim()) ?? 1024;

    await widget.app.updateSettings((next) {
      final correct = next['correct'] is Map
          ? Map<String, dynamic>.from(next['correct'] as Map)
          : <String, dynamic>{};
      correct['prompt'] = cPrompt;
      correct['temperature'] = cTemp;
      correct['max_tokens'] = cMaxTokens;
      correct['enable_thinking'] = _correctThinking;
      next['correct'] = correct;

      final translate = next['translate'] is Map
          ? Map<String, dynamic>.from(next['translate'] as Map)
          : <String, dynamic>{};
      translate['prompt_mode'] = _promptMode;
      translate['prompt'] = tPrompt;
      translate['context_num'] = ctx;
      translate['batch_size'] = batch;
      translate['token_limit'] = limit;
      translate['enable_thinking'] = _translateThinking;
      translate['index_compat'] = _indexCompat;
      next['translate'] = translate;
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存模型参数')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('模型参数'), backgroundColor: p.bg),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          const LiveGroupLabel(text: '校对模型参数'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Row(
                children: [
                  Expanded(
                    child: LiveLabeledField(
                      label: 'Temperature',
                      controller: _correctTemperature,
                      hint: '0.2',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LiveLabeledField(
                      label: 'Max Tokens',
                      controller: _correctMaxTokens,
                      hint: '4096',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LiveSwitchRow(
                title: '启用思考模式（Thinking）',
                subtitle: '开启后部分推理模型会先输出思考链再给出校对结果',
                value: _correctThinking,
                onChanged: (v) => setState(() => _correctThinking = v),
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: '附加校对提示词',
                controller: _correctPrompt,
                maxLines: 4,
                hint: '可选：补充常见同音误识别规则或角色口癖',
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: '翻译模型参数'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Row(
                children: [
                  Expanded(
                    child: LiveLabeledField(
                      label: '上下文条数',
                      controller: _contextNum,
                      hint: '10',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LiveLabeledField(
                      label: '每批条数',
                      controller: _batchSize,
                      hint: '10',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LiveLabeledField(
                      label: 'Token 上限',
                      controller: _tokenLimit,
                      hint: '1024',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LiveSwitchRow(
                title: '启用思考模式（Thinking）',
                subtitle: '适合复杂语境与双关台词翻译',
                value: _translateThinking,
                onChanged: (v) => setState(() => _translateThinking = v),
              ),
              const SizedBox(height: 8),
              LiveSwitchRow(
                title: '索引兼容模式（index_compat）',
                subtitle: '对易丢锚点的模型改用简化索引对齐',
                value: _indexCompat,
                onChanged: (v) => setState(() => _indexCompat = v),
              ),
              const SizedBox(height: 12),
              Text(
                '提示词模式',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'append', label: Text('追加到默认')),
                  ButtonSegment(value: 'overwrite', label: Text('覆盖默认')),
                ],
                selected: {_promptMode},
                onSelectionChanged: (values) =>
                    setState(() => _promptMode = values.first),
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: '自定义翻译提示词',
                controller: _translatePrompt,
                maxLines: 5,
                hint: '可选：自定义译风、称谓或格式要求',
              ),
            ],
          ),

          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('保存模型参数'),
          ),
        ],
      ),
    );
  }
}
