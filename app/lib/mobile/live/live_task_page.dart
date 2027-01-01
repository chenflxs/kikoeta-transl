import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../../app_state.dart';
import '../../services/mobile_model_manager.dart';
import '../../services/theme_reveal.dart';
import '../../theme.dart';
import 'live_mobile_shell.dart';

class LiveTaskPage extends StatefulWidget {
  const LiveTaskPage({
    super.key,
    required this.app,
    this.onOpenModels,
  });

  final AppState app;
  final VoidCallback? onOpenModels;

  @override
  State<LiveTaskPage> createState() => _LiveTaskPageState();
}

class _LiveTaskPageState extends State<LiveTaskPage> {
  final TextEditingController _contextCtrl = TextEditingController();
  final List<String> _additionalFiles = [];
  bool _contextExpanded = false;
  bool _logsExpanded = true;

  static const _additionalFileExtensions = [
    'txt',
    'md',
    'csv',
    'tsv',
    'json',
    'srt',
    'lrc',
    'vtt',
  ];

  Future<void> _pickAdditionalFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: _additionalFileExtensions,
      );
      if (!mounted || result == null) return;
      final existing = _additionalFiles.toSet();
      setState(() {
        for (final f in result.files) {
          final fp = f.path?.trim() ?? '';
          if (fp.isNotEmpty && existing.add(fp)) {
            _additionalFiles.add(fp);
          }
        }
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('添加参考文件失败：$error')),
      );
    }
  }

  @override
  void dispose() {
    _contextCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _asrSettings {
    final raw = widget.app.settings['asr'];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }

  String get _activeBackend {
    final value = '${_asrSettings['backend'] ?? 'kanaria'}'.trim();
    return value.isEmpty ? 'kanaria' : value;
  }

  int get _threads {
    final raw = _asrSettings['threads'];
    final parsed = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 4;
    return parsed.clamp(1, 4);
  }

  String _threadModeHint(int threads) => switch (threads) {
    1 => '省电后台',
    2 => '轻度静音',
    3 => '边播边转',
    _ => '离线满速',
  };

  MobileSherpaModelSpec? get _activeSpec =>
      findMobileSherpaModel(_activeBackend);

  bool get _vadReady {
    final asr = widget.app.tools['asr'];
    if (asr is Map) {
      return '${asr['vad_model_path'] ?? ''}'.trim().isNotEmpty;
    }
    return false;
  }

  Set<String> get _installedBackends {
    final asr = widget.app.tools['asr'];
    final out = <String>{};
    if (asr is Map && asr['model_details'] is List) {
      for (final item in asr['model_details'] as List) {
        if (item is Map) {
          final backend = '${item['backend'] ?? ''}'.trim().toLowerCase();
          final id = '${item['id'] ?? ''}'.trim().toLowerCase();
          if (backend.isNotEmpty) out.add(backend);
          if (id.isNotEmpty) out.add(id);
        }
      }
    }
    return out;
  }

  String _formatBytes(String filePath) {
    try {
      final f = File(filePath);
      if (!f.existsSync()) return '';
      final bytes = f.lengthSync();
      if (bytes < 1024 * 1024) {
        return '${(bytes / 1024).toStringAsFixed(0)} KB';
      }
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    } catch (_) {
      return '';
    }
  }

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.any,
      );
      if (!mounted || result == null) return;
      final picked = [
        for (final file in result.files)
          if (file.path != null && file.path!.trim().isNotEmpty) file.path!,
      ];
      if (picked.isNotEmpty) {
        widget.app.addFiles(picked);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('选择文件失败：$error')),
      );
    }
  }

  Future<void> _setAsrBackend(String backend) async {
    await widget.app.updateSettings((next) {
      final asr = next['asr'] is Map
          ? Map<String, dynamic>.from(next['asr'] as Map)
          : <String, dynamic>{};
      asr['backend'] = backend;
      asr['model'] = '';
      next['asr'] = asr;
      next['asr_preset'] = backend;
    });
  }

  Future<void> _setThreads(int value) async {
    final clamped = value.clamp(1, 4);
    await widget.app.updateSettings((next) {
      final asr = next['asr'] is Map
          ? Map<String, dynamic>.from(next['asr'] as Map)
          : <String, dynamic>{};
      asr['threads'] = clamped;
      next['asr'] = asr;
    });
  }

  void _openQuickAsrSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return ListenableBuilder(
          listenable: widget.app,
          builder: (context, _) {
            final p = liveMobilePaletteOf(context);
            final installed = _installedBackends;
            final currentBackend = _activeBackend.toLowerCase();
            final threads = _threads;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          '快速切换识别模型',
                          style: TextStyle(
                            color: p.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: (_vadReady ? p.green : p.orange).withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            _vadReady ? 'Silero VAD 已就绪' : '缺少 Silero VAD',
                            style: TextStyle(
                              color: _vadReady ? p.green : p.orange,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final model in kMobileSherpaModels) ...[
                      _QuickModelOption(
                        model: model,
                        installed:
                            installed.contains(model.backend.toLowerCase()) ||
                            installed.contains(model.folder.toLowerCase()),
                        selected:
                            currentBackend == model.backend.toLowerCase() ||
                            currentBackend == model.id.toLowerCase(),
                        onTap: () {
                          final isInstalled =
                              installed.contains(model.backend.toLowerCase()) ||
                              installed.contains(model.folder.toLowerCase());
                          if (isInstalled) {
                            unawaited(_setAsrBackend(model.backend));
                          } else {
                            Navigator.pop(sheetContext);
                            widget.onOpenModels?.call();
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                '$threads 线程 · ${_threadModeHint(threads)}',
                                style: TextStyle(
                                  color: p.accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: threads.toDouble(),
                            min: 1,
                            max: 4,
                            divisions: 3,
                            activeColor: p.accent,
                            inactiveColor: p.track.withValues(alpha: 0.45),
                            onChanged: (v) => unawaited(_setThreads(v.round())),
                          ),
                          Text(
                            'Android 端锁在 1–4 线程，仅调度大中核以降低持续满载发热。',
                            style: TextStyle(
                              color: p.dim,
                              fontSize: 11,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _statusLabel(String raw) => switch (raw) {
    'queued' => '排队中',
    'running' => '处理中',
    'cancelling' => '正在取消',
    'done' || 'completed' => '已完成',
    'cancelled' => '已取消',
    'partially_failed' => '部分失败',
    'failed' => '失败',
    'paused' => '已暂停',
    _ => raw.isEmpty ? '任务日志' : raw,
  };

  Color _statusColor(Palette p, String raw) => switch (raw) {
    'done' || 'completed' => p.green,
    'cancelled' || 'partially_failed' || 'paused' => p.orange,
    'failed' => p.red,
    _ => p.accent,
  };

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    final app = widget.app;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final spec = _activeSpec;
    final correctRaw = app.settings['correct'];
    final correctModel = correctRaw is Map
        ? '${correctRaw['model'] ?? ''}'.trim()
        : '';
    final translateRaw = app.settings['translate'];
    final translateModel =
        translateRaw is Map && translateRaw['openai'] is Map
        ? '${(translateRaw['openai'] as Map)['model'] ?? ''}'.trim()
        : '';
    final targetLang = '${app.settings['target_lang'] ?? 'zh-cn'}';

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [p.accent, p.accent2],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.graphic_eq_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Kikoeta',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 20.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      onTap: _openQuickAsrSheet,
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: p.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: app.engineOnline && _vadReady
                                    ? p.green
                                    : p.orange,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${spec?.shortName ?? _activeBackend} · ${_threads}T',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p.muted,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: p.dim,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Builder(
                  builder: (btnContext) => IconButton(
                    onPressed: () {
                      final next = isDark ? 'light' : 'dark';
                      ThemeReveal.instance.fromWidget(btnContext, next);
                      unawaited(app.updateSettings((s) => s['theme'] = next));
                    },
                    tooltip: isDark ? '切换浅色模式' : '切换深色模式',
                    icon: Icon(
                      isDark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      size: 20,
                      color: p.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              children: [
                _SectionCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: app.hasActiveJob ? null : _pickFiles,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: p.accent.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: p.accent.withValues(alpha: 0.30),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: p.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.audio_file_outlined,
                                  color: p.accent,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '导入音频或视频',
                                      style: TextStyle(
                                        color: p.text,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'WAV / M4A / MP3 / FLAC · 本地解码',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: p.muted,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.add_circle_outline_rounded,
                                color: p.accent,
                                size: 22,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Text(
                            '待处理队列 (${app.files.length})',
                            style: TextStyle(
                              color: p.muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          if (app.files.isNotEmpty)
                            TextButton(
                              onPressed: app.hasActiveJob ? null : app.clearFiles,
                              style: TextButton.styleFrom(
                                foregroundColor: p.dim,
                                minimumSize: const Size(0, 28),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('清空'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (app.files.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          alignment: Alignment.center,
                          child: Text(
                            '队列为空，点击上方导入音视频或字幕文件',
                            style: TextStyle(color: p.dim, fontSize: 12.5),
                          ),
                        )
                      else
                        for (final (i, filePath) in app.files.indexed) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _QueuedFileTile(
                            name: path.basename(filePath),
                            ext: path
                                .extension(filePath)
                                .replaceFirst('.', '')
                                .toUpperCase(),
                            sizeLabel: _formatBytes(filePath),
                            onRemove: app.hasActiveJob
                                ? null
                                : () => app.removeFile(filePath),
                          ),
                        ],
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                _SectionCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      _PipelineRow(
                        icon: Icons.memory_rounded,
                        title: '本地语音识别',
                        subtitle:
                            '${spec?.name ?? _activeBackend} · ${_vadReady ? 'Silero VAD' : '未下 VAD'} · $_threads 线程',
                        onTap: _openQuickAsrSheet,
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: p.dim,
                          size: 20,
                        ),
                      ),
                      Divider(height: 1, indent: 48, color: p.border),
                      _PipelineRow(
                        icon: Icons.spellcheck_rounded,
                        title: 'LLM 文本校对',
                        subtitle: app.enableCorrect
                            ? (correctModel.isEmpty
                                  ? '未配置模型（前往配置 → 校对与翻译 API）'
                                  : correctModel)
                            : '已关闭，保留原始识别结果',
                        trailing: Switch(
                          value: app.enableCorrect,
                          onChanged: app.hasActiveJob
                              ? null
                              : (v) => app.setStageFlag('correct', v),
                          activeThumbColor: Colors.white,
                          activeTrackColor: p.accent,
                        ),
                      ),
                      Divider(height: 1, indent: 48, color: p.border),
                      _PipelineRow(
                        icon: Icons.translate_rounded,
                        title: 'LLM 字幕翻译',
                        subtitle: app.enableTranslate
                            ? (translateModel.isEmpty
                                  ? '未配置模型 · 目标 $targetLang'
                                  : '$translateModel · 目标 $targetLang')
                            : '已关闭，仅输出源语言字幕',
                        trailing: Switch(
                          value: app.enableTranslate,
                          onChanged: app.hasActiveJob
                              ? null
                              : (v) => app.setStageFlag('translate', v),
                          activeThumbColor: Colors.white,
                          activeTrackColor: p.accent,
                        ),
                      ),
                      Divider(height: 1, indent: 48, color: p.border),
                      _PipelineRow(
                        icon: Icons.notes_rounded,
                        title: '附加上下文',
                        subtitle:
                            _contextCtrl.text.trim().isEmpty &&
                                _additionalFiles.isEmpty
                            ? '可选：填入角色名、参考文件或场景提示'
                            : [
                                if (_additionalFiles.isNotEmpty)
                                  '${_additionalFiles.length} 个参考文件',
                                if (_contextCtrl.text.trim().isNotEmpty)
                                  _contextCtrl.text.trim(),
                              ].join(' · '),
                        onTap: () => setState(
                          () => _contextExpanded = !_contextExpanded,
                        ),
                        trailing: Icon(
                          _contextExpanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          color: p.dim,
                          size: 20,
                        ),
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: _contextExpanded
                            ? Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  0,
                                  14,
                                  12,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    TextField(
                                      controller: _contextCtrl,
                                      maxLines: 2,
                                      onChanged: (_) => setState(() {}),
                                      style: TextStyle(
                                        color: p.text,
                                        fontSize: 13,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: '例如：女主名为小春，雨夜咖啡馆轻声对话',
                                        hintStyle: TextStyle(
                                          color: p.dim,
                                          fontSize: 12,
                                        ),
                                        filled: true,
                                        fillColor: p.surface2,
                                        contentPadding: const EdgeInsets.all(
                                          10,
                                        ),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            11,
                                          ),
                                          borderSide: BorderSide(
                                            color: p.border,
                                          ),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            11,
                                          ),
                                          borderSide: BorderSide(
                                            color: p.border,
                                          ),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            11,
                                          ),
                                          borderSide: BorderSide(
                                            color: p.accent,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        ActionChip(
                                          avatar: Icon(
                                            Icons.attach_file_rounded,
                                            size: 15,
                                            color: p.accent,
                                          ),
                                          label: const Text('添加参考文件'),
                                          onPressed: app.hasActiveJob
                                              ? null
                                              : _pickAdditionalFiles,
                                        ),
                                        for (final fp in _additionalFiles)
                                          InputChip(
                                            label: Text(
                                              path.basename(fp),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            onDeleted: app.hasActiveJob
                                                ? null
                                                : () => setState(
                                                    () => _additionalFiles
                                                        .remove(fp),
                                                  ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),

                if (app.hasActiveJob ||
                    app.logs.isNotEmpty ||
                    app.jobStatus.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _SectionCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _statusColor(
                                  p,
                                  app.jobDisplayStatus,
                                ).withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _statusLabel(app.jobDisplayStatus),
                                style: TextStyle(
                                  color: _statusColor(p, app.jobDisplayStatus),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '${(app.jobProgress * 100).round()}%',
                              style: TextStyle(
                                color: p.muted,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: app.jobProgress),
                            duration: const Duration(milliseconds: 240),
                            curve: Curves.easeOutCubic,
                            builder: (context, value, _) =>
                                LinearProgressIndicator(
                                  value: value,
                                  minHeight: 6,
                                  backgroundColor: p.track.withValues(
                                    alpha: 0.35,
                                  ),
                                  color: _statusColor(p, app.jobDisplayStatus),
                                ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                app.engineMessage,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.dim, fontSize: 11),
                              ),
                            ),
                            InkWell(
                              onTap: () => setState(
                                () => _logsExpanded = !_logsExpanded,
                              ),
                              borderRadius: BorderRadius.circular(6),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                ),
                                child: Text(
                                  _logsExpanded ? '收起日志' : '展开日志',
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          child: (_logsExpanded && app.logs.isNotEmpty)
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: p.bg2,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: p.border),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        for (final line
                                            in app.logs.reversed.take(6))
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 3,
                                            ),
                                            child: Text(
                                              line,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: p.muted,
                                                fontSize: 11,
                                                height: 1.35,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: app.hasActiveJob
                  ? SizedBox(
                      key: const ValueKey('cancel_cta'),
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: app.cancelJob,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.red,
                          minimumSize: const Size(0, 48),
                          side: BorderSide(color: p.red.withValues(alpha: 0.4)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.stop_rounded, size: 20),
                        label: Text(
                          '取消转写 (${(app.jobProgress * 100).round()}%)',
                        ),
                      ),
                    )
                  : SizedBox(
                      key: const ValueKey('start_cta'),
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: app.files.isEmpty || !app.engineOnline
                            ? null
                            : () => unawaited(
                                app.startJob(
                                  additionalText: _contextCtrl.text.trim(),
                                  additionalFiles: List.of(_additionalFiles),
                                ),
                              ),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.play_arrow_rounded, size: 22),
                        label: Text(
                          app.files.isEmpty
                              ? '请先导入音频'
                              : '开始转写 (${app.files.length} 个文件)',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    return Material(
      color: p.surface,
      animationDuration: Duration.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );
  }
}

class _QueuedFileTile extends StatelessWidget {
  const _QueuedFileTile({
    required this.name,
    required this.ext,
    required this.sizeLabel,
    this.onRemove,
  });

  final String name;
  final String ext;
  final String sizeLabel;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.surface3,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              ext.isEmpty ? 'FILE' : ext,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.accent,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (sizeLabel.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    sizeLabel,
                    style: TextStyle(color: p.dim, fontSize: 11.2),
                  ),
                ],
              ],
            ),
          ),
          if (onRemove != null)
            IconButton(
              onPressed: onRemove,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close_rounded, size: 18, color: p.dim),
            ),
        ],
      ),
    );
  }
}

class _PipelineRow extends StatelessWidget {
  const _PipelineRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
            trailing,
          ],
        ),
      ),
    );
  }
}

class _QuickModelOption extends StatelessWidget {
  const _QuickModelOption({
    required this.model,
    required this.installed,
    required this.selected,
    required this.onTap,
  });

  final MobileSherpaModelSpec model;
  final bool installed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? p.accent.withValues(alpha: 0.11) : p.surface2,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? p.accent : p.border,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : installed
                  ? Icons.radio_button_unchecked_rounded
                  : Icons.cloud_download_outlined,
              size: 20,
              color: selected
                  ? p.accent
                  : installed
                  ? p.dim
                  : p.orange,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          model.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.text,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        model.sizeLabel,
                        style: TextStyle(color: p.dim, fontSize: 11),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${model.speedHint} · 内存 ${model.memoryHint}',
                    style: TextStyle(color: p.muted, fontSize: 11.5),
                  ),
                ],
              ),
            ),
            if (!installed)
              Text(
                '去下载',
                style: TextStyle(
                  color: p.orange,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
