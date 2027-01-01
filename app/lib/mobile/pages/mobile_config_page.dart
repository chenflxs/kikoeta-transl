import 'package:flutter/material.dart';

import '../../theme.dart';
import '../mobile_demo_state.dart';
import '../mobile_shell.dart';

class MobileConfigPage extends StatelessWidget {
  const MobileConfigPage({super.key, required this.state});

  final MobileDemoState state;

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final installedCount = state.asrModels.where((m) => m.installed).length;
    final activeDictCount = state.dictEntries.where((e) => e.enabled).length;

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          Text(
            '配置',
            style: TextStyle(
              color: p.text,
              fontSize: 21,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 14),

          _GroupLabel(text: '端侧语音识别 · sherpa-onnx'),
          _ConfigCard(
            children: [
              _ConfigTile(
                icon: Icons.memory_rounded,
                title: '本地模型管理',
                subtitle:
                    '已安装 $installedCount/${state.asrModels.length} · 当前 ${state.activeModel.shortName}',
                onTap: () => _push(context, MobileModelsSubpage(state: state)),
              ),
              _divider(p),
              _ConfigTile(
                icon: Icons.speed_rounded,
                title: '识别与性能参数',
                subtitle:
                    '${state.threads} 线程 (${state.threadModeHint}) · Silero VAD ${state.vadThreshold.toStringAsFixed(2)}',
                onTap: () =>
                    _push(context, MobileAsrParamsSubpage(state: state)),
              ),
            ],
          ),

          const SizedBox(height: 16),
          _GroupLabel(text: 'LLM 校对与翻译'),
          _ConfigCard(
            children: [
              _ConfigTile(
                icon: Icons.cloud_outlined,
                title: 'API 与模型',
                subtitle: '${state.correctModel} · 日语 → ${state.targetLang}',
                onTap: () => _push(context, MobileLlmSubpage(state: state)),
              ),
              _divider(p),
              _ConfigTile(
                icon: Icons.menu_book_outlined,
                title: '词典与术语',
                subtitle: '已启用 $activeDictCount 条术语规则',
                onTap: () => _push(context, MobileDictSubpage(state: state)),
              ),
            ],
          ),

          const SizedBox(height: 16),
          _GroupLabel(text: '输出与通用'),
          _ConfigCard(
            children: [
              _ConfigTile(
                icon: Icons.outbox_outlined,
                title: '字幕输出格式',
                subtitle:
                    '${state.outputFormats.map((e) => e.toUpperCase()).join(' / ')} · ${state.bilingualLayoutLabel}',
                onTap: () => _push(context, MobileOutputSubpage(state: state)),
              ),
              _divider(p),
              _ConfigTile(
                icon: isDark
                    ? Icons.dark_mode_outlined
                    : Icons.light_mode_outlined,
                title: '深色外观',
                subtitle: isDark ? '已开启深色主题' : '已开启浅色主题',
                trailing: Switch(
                  value: isDark,
                  onChanged: (_) => state.toggleTheme(),
                  activeThumbColor: Colors.white,
                  activeTrackColor: p.accent,
                ),
              ),
              _divider(p),
              _ConfigTile(
                icon: Icons.shield_outlined,
                title: '前台服务保活',
                subtitle: '长轨锁屏或切后台时降低被系统回收风险',
                trailing: Switch(
                  value: state.foregroundServiceEnabled,
                  onChanged: state.setForegroundService,
                  activeThumbColor: Colors.white,
                  activeTrackColor: p.accent,
                ),
              ),
              _divider(p),
              _ConfigTile(
                icon: Icons.cleaning_services_outlined,
                title: '临时缓存',
                subtitle: state.cacheSizeMb == 0
                    ? '已清理'
                    : '${state.cacheSizeMb.toStringAsFixed(1)} MB 解码缓存',
                trailing: Text(
                  state.cacheSizeMb == 0 ? '已清空' : '清理',
                  style: TextStyle(
                    color: state.cacheSizeMb == 0 ? p.dim : p.accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: state.cacheSizeMb == 0
                    ? null
                    : () {
                        state.clearCache();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已清理临时解码缓存')),
                        );
                      },
              ),
              _divider(p),
              _ConfigTile(
                icon: Icons.info_outline_rounded,
                title: '关于 Demo',
                subtitle: 'Kikoeta Transl · Android UI Demo',
                trailing: Text(
                  'v0.6.0',
                  style: TextStyle(color: p.dim, fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Widget _divider(Palette p) =>
      Divider(height: 1, indent: 48, color: p.border);
}

class MobileModelsSubpage extends StatelessWidget {
  const MobileModelsSubpage({super.key, required this.state});

  final MobileDemoState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final p = mobilePaletteOf(context);
        return Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(
            title: const Text('本地模型管理'),
            backgroundColor: p.bg,
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              // Silero VAD status
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.border),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: p.green.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.graphic_eq_rounded,
                        color: p.green,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Silero VAD',
                            style: TextStyle(
                              color: p.text,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'silero_vad.onnx · 1.2 MB · 静音过滤与切段',
                            style: TextStyle(color: p.muted, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '已就绪',
                      style: TextStyle(
                        color: p.green,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              for (final model in state.asrModels) ...[
                _ModelCard(
                  model: model,
                  isActive: model.id == state.activeModelId,
                  onSetActive: () => state.setActiveModel(model.id),
                  onDownload: () => state.startModelDownload(model.id),
                  onDelete: () => state.deleteModel(model.id),
                ),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Demo 模式：将打开系统文件选择器导入 ONNX 目录')),
                  );
                },
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  side: BorderSide(color: p.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text('从本地目录导入模型'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({
    required this.model,
    required this.isActive,
    required this.onSetActive,
    required this.onDownload,
    required this.onDelete,
  });

  final DemoAsrModel model;
  final bool isActive;
  final VoidCallback onSetActive;
  final VoidCallback onDownload;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isActive ? p.accent : p.border,
          width: isActive ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  model.name,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (isActive)
                _StatusBadge(label: '使用中', color: p.accent)
              else if (model.installed)
                _StatusBadge(label: '已下载', color: p.green)
              else
                _StatusBadge(label: '未下载', color: p.dim),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${model.paramsLabel} · ${model.packageSize} · ${model.speedHint} · 内存 ${model.memoryHint}',
            style: TextStyle(color: p.muted, fontSize: 11.5),
          ),
          const SizedBox(height: 6),
          Text(
            model.summary,
            style: TextStyle(color: p.dim, fontSize: 12, height: 1.35),
          ),
          if (model.isDownloading) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: model.downloadProgress,
                minHeight: 6,
                backgroundColor: p.track.withValues(alpha: 0.35),
                color: p.accent,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '下载中 ${(model.downloadProgress * 100).round()}%…',
              style: TextStyle(color: p.accent, fontSize: 11.5),
            ),
          ] else ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (model.installed && !isActive) ...[
                  Expanded(
                    child: FilledButton(
                      onPressed: onSetActive,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                      ),
                      child: const Text('设为默认'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: onDelete,
                    tooltip: '删除模型',
                    icon: Icon(Icons.delete_outline_rounded, color: p.red),
                  ),
                ] else if (model.installed && isActive)
                  Text(
                    '当前默认离线识别引擎',
                    style: TextStyle(
                      color: p.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                else
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onDownload,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text('下载 (${model.packageSize})'),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class MobileAsrParamsSubpage extends StatelessWidget {
  const MobileAsrParamsSubpage({super.key, required this.state});

  final MobileDemoState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final p = mobilePaletteOf(context);
        return Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(title: const Text('识别与性能参数'), backgroundColor: p.bg),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _ConfigCard(
                padding: const EdgeInsets.all(14),
                children: [
                  Row(
                    children: [
                      Text(
                        '推理线程数',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${state.threads} 线程 · ${state.threadModeHint}',
                        style: TextStyle(
                          color: p.accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: state.threads.toDouble(),
                    min: 1,
                    max: 4,
                    divisions: 3,
                    activeColor: p.accent,
                    onChanged: (v) => state.setThreads(v.round()),
                  ),
                  Text(
                    '骁龙 8 Gen 1 建议锁在 3（边播边转）或 4（离线满速）线程，避免拉起小核导致降频发热。',
                    style: TextStyle(color: p.dim, fontSize: 11.5, height: 1.4),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _ConfigCard(
                padding: const EdgeInsets.all(14),
                children: [
                  Row(
                    children: [
                      Text(
                        'Silero VAD 阈值',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        state.vadThreshold.toStringAsFixed(2),
                        style: TextStyle(
                          color: p.accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: state.vadThreshold,
                    min: 0.2,
                    max: 0.85,
                    activeColor: p.accent,
                    onChanged: state.setVadThreshold,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        '单段最大时长',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${state.maxSegmentSec} 秒',
                        style: TextStyle(
                          color: p.accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: state.maxSegmentSec.toDouble(),
                    min: 10,
                    max: 60,
                    divisions: 10,
                    activeColor: p.accent,
                    onChanged: (v) => state.setMaxSegmentSec(v.round()),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _ConfigCard(
                children: [
                  _ConfigTile(
                    icon: Icons.graphic_eq_outlined,
                    title: 'Kanaria 静音补白',
                    subtitle: '首尾补 320ms 静音 + 10ms 淡入淡出，减少首尾漏字',
                    trailing: Switch(
                      value: state.kanariaPadding,
                      onChanged: state.setKanariaPadding,
                      activeThumbColor: Colors.white,
                      activeTrackColor: p.accent,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class MobileLlmSubpage extends StatefulWidget {
  const MobileLlmSubpage({super.key, required this.state});

  final MobileDemoState state;

  @override
  State<MobileLlmSubpage> createState() => _MobileLlmSubpageState();
}

class _MobileLlmSubpageState extends State<MobileLlmSubpage> {
  late final TextEditingController _baseUrl;
  late final TextEditingController _apiKey;
  late final TextEditingController _correctModel;
  late final TextEditingController _translateModel;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    _baseUrl = TextEditingController(text: widget.state.llmBaseUrl);
    _apiKey = TextEditingController(text: widget.state.llmApiKey);
    _correctModel = TextEditingController(text: widget.state.correctModel);
    _translateModel = TextEditingController(text: widget.state.translateModel);
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _apiKey.dispose();
    _correctModel.dispose();
    _translateModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('API 与模型'), backgroundColor: p.bg),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _ConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              _LabeledField(
                label: 'OpenAI 兼容接口地址',
                controller: _baseUrl,
                onChanged: (v) => widget.state.updateLlmConfig(baseUrl: v),
              ),
              const SizedBox(height: 12),
              _LabeledField(
                label: 'API Key',
                controller: _apiKey,
                obscureText: _obscureKey,
                onChanged: (v) => widget.state.updateLlmConfig(apiKey: v),
                suffix: IconButton(
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                  icon: Icon(
                    _obscureKey
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: p.dim,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _LabeledField(
                label: '校对模型',
                controller: _correctModel,
                onChanged: (v) => widget.state.updateLlmConfig(correct: v),
              ),
              const SizedBox(height: 12),
              _LabeledField(
                label: '翻译模型',
                controller: _translateModel,
                onChanged: (v) => widget.state.updateLlmConfig(translate: v),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Demo 模式：连接正常，模拟延迟 312 ms')),
              );
            },
            icon: const Icon(Icons.network_check_rounded, size: 18),
            label: const Text('测试连接'),
          ),
        ],
      ),
    );
  }
}

class MobileDictSubpage extends StatelessWidget {
  const MobileDictSubpage({super.key, required this.state});

  final MobileDemoState state;

  void _showAddDialog(BuildContext context) {
    final sourceCtrl = TextEditingController();
    final targetCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('新增术语词条'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: sourceCtrl,
                decoration: const InputDecoration(labelText: '日文原词'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: targetCtrl,
                decoration: const InputDecoration(labelText: '中文译法'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                state.addDictEntry(sourceCtrl.text, targetCtrl.text);
                Navigator.pop(dialogContext);
              },
              child: const Text('添加'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final p = mobilePaletteOf(context);
        return Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(
            title: const Text('词典与术语'),
            backgroundColor: p.bg,
            actions: [
              IconButton(
                onPressed: () => _showAddDialog(context),
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          body: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: state.dictEntries.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final entry = state.dictEntries[index];
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${entry.source}  →  ${entry.target}',
                        style: TextStyle(
                          color: entry.enabled ? p.text : p.dim,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Switch(
                      value: entry.enabled,
                      onChanged: (v) => state.toggleDictEntry(entry.id, v),
                      activeThumbColor: Colors.white,
                      activeTrackColor: p.accent,
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class MobileOutputSubpage extends StatelessWidget {
  const MobileOutputSubpage({super.key, required this.state});

  final MobileDemoState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final p = mobilePaletteOf(context);
        return Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(title: const Text('字幕输出格式'), backgroundColor: p.bg),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _GroupLabel(text: '导出格式（可多选）'),
              _ConfigCard(
                padding: const EdgeInsets.all(14),
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final fmt in const ['srt', 'lrc', 'ass', 'vtt'])
                        FilterChip(
                          label: Text(fmt.toUpperCase()),
                          selected: state.outputFormats.contains(fmt),
                          onSelected: (_) => state.toggleOutputFormat(fmt),
                          selectedColor: p.accent.withValues(alpha: 0.2),
                          checkmarkColor: p.accent,
                          side: BorderSide(
                            color: state.outputFormats.contains(fmt)
                                ? p.accent
                                : p.border,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _GroupLabel(text: '双语排版'),
              _ConfigCard(
                padding: const EdgeInsets.all(14),
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'translation_first',
                        label: Text('译文在上'),
                      ),
                      ButtonSegment(
                        value: 'source_first',
                        label: Text('原文在上'),
                      ),
                      ButtonSegment(
                        value: 'translation_only',
                        label: Text('仅译文'),
                      ),
                    ],
                    selected: {state.bilingualLayout},
                    onSelectionChanged: (values) =>
                        state.setBilingualLayout(values.first),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _GroupLabel(text: 'LRC 时间戳精度'),
              _ConfigCard(
                padding: const EdgeInsets.all(14),
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'centisecond',
                        label: Text('百分秒 (.xx)'),
                      ),
                      ButtonSegment(
                        value: 'millisecond',
                        label: Text('毫秒 (.xxx)'),
                      ),
                    ],
                    selected: {state.lrcPrecision},
                    onSelectionChanged: (values) =>
                        state.setLrcPrecision(values.first),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          color: p.muted,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ConfigCard extends StatelessWidget {
  const _ConfigCard({required this.children, this.padding});

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _ConfigTile extends StatelessWidget {
  const _ConfigTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: p.muted),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: p.text,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.dim, fontSize: 11.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing ??
                Icon(Icons.chevron_right_rounded, color: p.dim, size: 20),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({
    required this.label,
    required this.controller,
    required this.onChanged,
    this.obscureText = false,
    this.suffix,
  });

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool obscureText;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: p.muted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscureText,
          onChanged: onChanged,
          style: TextStyle(color: p.text, fontSize: 13),
          decoration: InputDecoration(
            suffixIcon: suffix,
            filled: true,
            fillColor: p.surface2,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: p.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: p.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: p.accent),
            ),
          ),
        ),
      ],
    );
  }
}
