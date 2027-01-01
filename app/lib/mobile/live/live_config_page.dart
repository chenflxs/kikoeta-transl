import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../../services/dart_engine_client.dart';
import '../../services/mobile_model_manager.dart';
import '../../services/theme_reveal.dart';
import '../../theme.dart';
import 'live_asr_params_subpage.dart';
import 'live_llm_pages.dart';
import 'live_mobile_shell.dart';
import 'live_mobile_widgets.dart';
import 'live_output_subpage.dart';

class LiveConfigPage extends StatefulWidget {
  const LiveConfigPage({super.key, required this.app});

  final AppState app;

  @override
  State<LiveConfigPage> createState() => _LiveConfigPageState();
}

class _LiveConfigPageState extends State<LiveConfigPage> {
  int _cacheBytes = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCacheSize());
  }

  Future<void> _loadCacheSize() async {
    final client = widget.app.engine;
    if (client is DartEngineClient) {
      final bytes = await client.decodedCacheBytes();
      if (!mounted) return;
      setState(() => _cacheBytes = bytes);
    }
  }

  Future<void> _clearCache() async {
    final client = widget.app.engine;
    if (client is DartEngineClient) {
      await client.clearDecodedCache();
      if (!mounted) return;
      setState(() => _cacheBytes = 0);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已清理临时解码缓存')),
      );
    }
  }

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  String _formatCache(int bytes) {
    if (bytes <= 0) return '已清理';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB 解码缓存';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB 解码缓存';
  }

  int _dictRuleCount(String raw) => raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('#'))
      .length;

  Future<void> _editProxyDialog() async {
    final saved = await showDialog<String>(
      context: context,
      builder: (_) => _TextInputDialog(
        title: '网络代理',
        initialValue: '${widget.app.settings['proxy'] ?? ''}',
        labelText: 'HTTP / SOCKS 代理地址',
        hintText: 'http://127.0.0.1:7890（留空为直连）',
      ),
    );
    if (saved == null) return;
    await widget.app.updateSettings((next) => next['proxy'] = saved.trim());
    if (!mounted) return;
    final trimmed = saved.trim();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(trimmed.isEmpty ? '已切换为直连' : '已保存代理：$trimmed'),
      ),
    );
  }

  void _showThemeSheet(BuildContext anchorContext) {
    final current = '${widget.app.settings['theme'] ?? 'system'}';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final p = liveMobilePaletteOf(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '外观主题',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                for (final option in const [
                  ('system', '跟随系统', Icons.brightness_auto_outlined),
                  ('light', '浅色模式', Icons.light_mode_outlined),
                  ('dark', '深色模式', Icons.dark_mode_outlined),
                ])
                  ListTile(
                    leading: Icon(
                      option.$3,
                      color: current == option.$1 ? p.accent : p.muted,
                    ),
                    title: Text(
                      option.$2,
                      style: TextStyle(
                        color: current == option.$1 ? p.accent : p.text,
                        fontWeight: current == option.$1
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                    trailing: current == option.$1
                        ? Icon(Icons.check_rounded, color: p.accent)
                        : null,
                    onTap: () {
                      final nextTheme = option.$1;
                      Navigator.pop(sheetContext);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted) return;
                        ThemeReveal.instance.fromCenter(nextTheme);
                        unawaited(
                          widget.app.updateSettings(
                            (s) => s['theme'] = nextTheme,
                          ),
                        );
                      });
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final p = liveMobilePaletteOf(context);
    final asr = app.settings['asr'] is Map
        ? app.settings['asr'] as Map
        : const {};
    final threads = ((asr['threads'] as num?)?.toInt() ?? 4).clamp(1, 4);
    final vadThreshold = (asr['vad_threshold'] as num?)?.toDouble() ?? 0.30;
    final activePreset = '${app.settings['asr_preset'] ?? 'kanaria'}';
    final backend = '${asr['backend'] ?? 'kanaria'}';
    final spec = findMobileSherpaModel(backend);
    final installedModels =
        (app.tools['asr'] is Map && app.tools['asr']['models'] is List)
        ? (app.tools['asr']['models'] as List).length
        : 0;

    final correctRaw = app.settings['correct'];
    final correct = correctRaw is Map ? correctRaw : const {};
    final correctModel = '${correct['model'] ?? ''}'.trim();
    final correctTemp = '${correct['temperature'] ?? '0.2'}';

    final translateRaw = app.settings['translate'];
    final translate = translateRaw is Map ? translateRaw : const {};
    final openai = translate['openai'] is Map
        ? translate['openai'] as Map
        : const {};
    final translateModel = '${openai['model'] ?? ''}'.trim();
    final batchSize = '${translate['batch_size'] ?? '10'}';

    final dictCount = _dictRuleCount('${app.settings['dict_gpt'] ?? ''}');
    final bundledDictCount = app.tools['gt_dicts'] is List
        ? (app.tools['gt_dicts'] as List).length
        : 0;

    final outputRaw = app.settings['output'] is Map
        ? app.settings['output'] as Map
        : const {};
    final formats = outputRaw['formats'] is List
        ? [for (final f in outputRaw['formats'] as List) '$f'.toUpperCase()]
        : const ['LRC'];
    final llsSync = outputRaw['lls_sync'] == true;
    final proxy = '${app.settings['proxy'] ?? ''}'.trim();
    final themePref = '${app.settings['theme'] ?? 'system'}';
    final themeLabel = switch (themePref) {
      'light' => '浅色模式',
      'dark' => '深色模式',
      _ => '跟随系统',
    };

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

          const LiveGroupLabel(text: '端侧语音识别 · sherpa-onnx'),
          LiveConfigCard(
            children: [
              LiveConfigTile(
                icon: Icons.memory_rounded,
                title: '本地模型管理',
                subtitle:
                    '已安装 $installedModels/${kMobileSherpaModels.length} · 当前 ${spec?.shortName ?? backend}',
                onTap: () => _push(context, LiveModelsSubpage(app: app)),
              ),
              _divider(p),
              LiveConfigTile(
                icon: Icons.speed_rounded,
                title: '听写参数',
                subtitle:
                    '预设 $activePreset · $threads 线程 · VAD ${vadThreshold.toStringAsFixed(2)}',
                onTap: () => _push(context, LiveAsrParamsSubpage(app: app)),
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: 'LLM 校对与翻译'),
          LiveConfigCard(
            children: [
              LiveConfigTile(
                icon: Icons.cloud_outlined,
                title: '校对与翻译 API',
                subtitle:
                    '校对：${correctModel.isEmpty ? '未设' : correctModel} · 翻译：${translateModel.isEmpty ? '未设' : translateModel}',
                onTap: () => _push(context, LiveLlmApiSubpage(app: app)),
              ),
              _divider(p),
              LiveConfigTile(
                icon: Icons.tune_rounded,
                title: '模型参数',
                subtitle: '温度 $correctTemp · 批大小 $batchSize · 提示词与思考模式',
                onTap: () => _push(context, LiveModelParamsSubpage(app: app)),
              ),
              _divider(p),
              LiveConfigTile(
                icon: Icons.menu_book_outlined,
                title: '词典与术语',
                subtitle: bundledDictCount > 0
                    ? '内置 $bundledDictCount 份默认词典 · 自定义 $dictCount 条'
                    : '已配置 $dictCount 条术语规则',
                onTap: () => _push(context, LiveDictSubpage(app: app)),
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: '输出与通用'),
          LiveConfigCard(
            children: [
              LiveConfigTile(
                icon: Icons.outbox_outlined,
                title: '输出与 LLS 上传',
                subtitle:
                    '${formats.join(' / ')} · ${llsSync ? 'LLS 自动上传已开启' : 'LLS 未开启'}',
                onTap: () => _push(context, LiveOutputSubpage(app: app)),
              ),
              _divider(p),
              LiveConfigTile(
                icon: Icons.public_rounded,
                title: '网络代理',
                subtitle: proxy.isEmpty ? '直连（未配置代理）' : proxy,
                onTap: _editProxyDialog,
              ),
              _divider(p),
              Builder(
                builder: (tileCtx) => LiveConfigTile(
                  icon: themePref == 'light'
                      ? Icons.light_mode_outlined
                      : themePref == 'dark'
                      ? Icons.dark_mode_outlined
                      : Icons.brightness_auto_outlined,
                  title: '外观主题',
                  subtitle: themeLabel,
                  onTap: () => _showThemeSheet(tileCtx),
                ),
              ),
              _divider(p),
              LiveConfigTile(
                icon: Icons.cleaning_services_outlined,
                title: '临时缓存',
                subtitle: _formatCache(_cacheBytes),
                trailing: Text(
                  _cacheBytes <= 0 ? '已清空' : '清理',
                  style: TextStyle(
                    color: _cacheBytes <= 0 ? p.dim : p.accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: _cacheBytes <= 0 ? null : _clearCache,
              ),
              _divider(p),
              LiveConfigTile(
                icon: Icons.info_outline_rounded,
                title: '关于',
                subtitle: 'Kikoeta Transl · Android (sherpa-onnx)',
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

class LiveModelsSubpage extends StatefulWidget {
  const LiveModelsSubpage({super.key, required this.app});

  final AppState app;

  @override
  State<LiveModelsSubpage> createState() => _LiveModelsSubpageState();
}

class _LiveModelsSubpageState extends State<LiveModelsSubpage> {
  Map<String, dynamic> _catalog = const {};
  Map<String, dynamic> _download = const {'phase': 'idle'};
  bool _loading = true;
  bool _useMirror = true;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCatalog());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    try {
      final catalog = await widget.app.engine.sherpaModelCatalog();
      final status = await widget.app.engine.sherpaModelDownloadStatus();
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _download = status;
        _loading = false;
      });
      if (status['phase'] == 'downloading') {
        _ensurePolling();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('加载模型目录失败：$error')),
      );
    }
  }

  void _ensurePolling() {
    if (_pollTimer?.isActive == true) return;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      final status = await widget.app.engine.sherpaModelDownloadStatus();
      if (!mounted) return;
      setState(() => _download = status);
      if (status['phase'] != 'downloading') {
        _pollTimer?.cancel();
        _pollTimer = null;
        await widget.app.refreshTools();
        await _loadCatalog();
        if (!mounted) return;
        final err = '${status['error'] ?? ''}'.trim();
        if (status['phase'] == 'error' && err.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('下载失败：$err')),
          );
        }
      }
    });
  }

  Future<void> _startDownload(String modelId) async {
    try {
      final status = await widget.app.engine.downloadSherpaModel(
        modelId,
        useMirror: _useMirror,
      );
      if (!mounted) return;
      setState(() => _download = status);
      _ensurePolling();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('启动下载失败：$error')),
      );
    }
  }

  Future<void> _cancelDownload() async {
    await widget.app.engine.cancelSherpaModelDownload();
  }

  Future<void> _setActive(String backend) async {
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

  Future<void> _deleteModel(String modelId) async {
    final client = widget.app.engine;
    if (client is! DartEngineClient) return;
    try {
      await client.deleteSherpaModel(modelId);
      await widget.app.refreshTools();
      await _loadCatalog();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('删除失败：$error')),
      );
    }
  }

  Future<void> _importLocal() async {
    final client = widget.app.engine;
    if (client is! DartEngineClient) return;
    try {
      final dirPath = await FilePicker.platform.getDirectoryPath(
        dialogTitle: '选择包含 ONNX 模型的目录',
      );
      if (!mounted || dirPath == null || dirPath.trim().isEmpty) return;
      await client.importLocalSherpaModel(dirPath);
      await widget.app.refreshTools();
      await _loadCatalog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('模型导入成功')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导入失败：$error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final p = liveMobilePaletteOf(context);
        final asr = widget.app.settings['asr'] is Map
            ? widget.app.settings['asr'] as Map
            : const {};
        final activeBackend = '${asr['backend'] ?? 'kanaria'}'.toLowerCase();
        final vadInstalled = _catalog['vad_installed'] == true;
        final downloadingId = _download['phase'] == 'downloading'
            ? '${_download['model_id'] ?? ''}'
            : '';
        final progress = (_download['progress'] as num?)?.toDouble() ?? 0;
        final currentFile = '${_download['current_file'] ?? ''}';
        final rawModels = _catalog['models'] is List
            ? _catalog['models'] as List
            : const [];

        return Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(title: const Text('本地模型管理'), backgroundColor: p.bg),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    LiveConfigCard(
                      children: [
                        LiveConfigTile(
                          icon: Icons.bolt_rounded,
                          title: '使用国内镜像下载',
                          subtitle: 'hf-mirror.com / GitHub 加速',
                          trailing: Switch(
                            value: _useMirror,
                            onChanged: (v) => setState(() => _useMirror = v),
                            activeThumbColor: Colors.white,
                            activeTrackColor: p.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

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
                              color: (vadInstalled ? p.green : p.orange)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              Icons.graphic_eq_rounded,
                              color: vadInstalled ? p.green : p.orange,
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
                                  'silero_vad.onnx · 0.6 MB · 静音过滤与切段',
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (vadInstalled)
                            Text(
                              '已就绪',
                              style: TextStyle(
                                color: p.green,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            )
                          else if (downloadingId == kSileroVadId)
                            TextButton(
                              onPressed: _cancelDownload,
                              child: Text(
                                '${(progress * 100).round()}%',
                                style: TextStyle(color: p.accent),
                              ),
                            )
                          else
                            FilledButton(
                              onPressed: downloadingId.isNotEmpty
                                  ? null
                                  : () => _startDownload(kSileroVadId),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              child: const Text('下载'),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    for (final raw in rawModels)
                      if (raw is Map) ...[
                        _LiveModelCard(
                          model: Map<String, dynamic>.from(raw),
                          isActive:
                              '${raw['backend']}'.toLowerCase() ==
                                  activeBackend ||
                              '${raw['id']}'.toLowerCase() == activeBackend,
                          isDownloading: downloadingId == '${raw['id']}',
                          downloadBlocked:
                              downloadingId.isNotEmpty &&
                              downloadingId != '${raw['id']}',
                          progress: progress,
                          currentFile: currentFile,
                          onSetActive: () => _setActive('${raw['backend']}'),
                          onDownload: () => _startDownload('${raw['id']}'),
                          onCancel: _cancelDownload,
                          onDelete: () => _deleteModel('${raw['id']}'),
                        ),
                        const SizedBox(height: 12),
                      ],

                    OutlinedButton.icon(
                      onPressed: _importLocal,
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

class _LiveModelCard extends StatelessWidget {
  const _LiveModelCard({
    required this.model,
    required this.isActive,
    required this.isDownloading,
    required this.downloadBlocked,
    required this.progress,
    required this.currentFile,
    required this.onSetActive,
    required this.onDownload,
    required this.onCancel,
    required this.onDelete,
  });

  final Map<String, dynamic> model;
  final bool isActive;
  final bool isDownloading;
  final bool downloadBlocked;
  final double progress;
  final String currentFile;
  final VoidCallback onSetActive;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    final installed = model['installed'] == true;
    return Material(
      color: p.surface,
      animationDuration: Duration.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isActive ? p.accent : p.border,
          width: isActive ? 1.4 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${model['name'] ?? model['id']}',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (isActive && installed)
                  LiveStatusBadge(label: '使用中', color: p.accent)
                else if (installed)
                  LiveStatusBadge(label: '已下载', color: p.green)
                else
                  LiveStatusBadge(label: '未下载', color: p.dim),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${model['params_label']} · ${model['size_label']} · ${model['speed_hint']} · 内存 ${model['memory_hint']}',
              style: TextStyle(color: p.muted, fontSize: 11.5),
            ),
            const SizedBox(height: 6),
            Text(
              '${model['description'] ?? ''}',
              style: TextStyle(color: p.dim, fontSize: 12, height: 1.35),
            ),
            if (isDownloading) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: progress > 0
                    ? TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: progress),
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        builder: (context, value, _) => LinearProgressIndicator(
                          value: value,
                          minHeight: 6,
                          backgroundColor: p.track.withValues(alpha: 0.35),
                          color: p.accent,
                        ),
                      )
                    : LinearProgressIndicator(
                        minHeight: 6,
                        backgroundColor: p.track.withValues(alpha: 0.35),
                        color: p.accent,
                      ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$currentFile (${(progress * 100).round()}%)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.accent, fontSize: 11.5),
                    ),
                  ),
                  TextButton(
                    onPressed: onCancel,
                    style: TextButton.styleFrom(
                      foregroundColor: p.red,
                      minimumSize: const Size(0, 30),
                    ),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  if (installed && !isActive) ...[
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
                  ] else if (installed && isActive) ...[
                    Text(
                      '当前默认离线识别引擎',
                      style: TextStyle(
                        color: p.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: onDelete,
                      tooltip: '删除模型',
                      icon: Icon(Icons.delete_outline_rounded, color: p.red),
                    ),
                  ] else
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: downloadBlocked ? null : onDownload,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 38),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text('下载 (${model['size_label']})'),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class LiveDictSubpage extends StatelessWidget {
  const LiveDictSubpage({super.key, required this.app});

  final AppState app;

  List<(String, String)> _parseRules(String raw) {
    final out = <(String, String)>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final parts = trimmed.split('\t');
      if (parts.length >= 2) {
        out.add((parts[0].trim(), parts.sublist(1).join('\t').trim()));
      } else {
        out.add((trimmed, ''));
      }
    }
    return out;
  }

  Future<void> _saveRules(List<(String, String)> rules) async {
    final serialized = rules
        .map((r) => r.$2.isEmpty ? r.$1 : '${r.$1}\t${r.$2}')
        .join('\n');
    await app.updateSettings((next) => next['dict_gpt'] = serialized);
  }

  Future<void> _openDictFileEditor(
    BuildContext context,
    Map<String, dynamic> dict,
  ) async {
    final filePath = '${dict['path'] ?? ''}'.trim();
    if (filePath.isEmpty) return;
    final file = File(filePath);
    String content;
    try {
      content = await file.readAsString(encoding: utf8);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取词典失败：$error')),
      );
      return;
    }
    if (!context.mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _TextInputDialog(
        title: '${dict['name'] ?? '词典编辑'}',
        initialValue: content,
        multiline: true,
        onSaveAsync: (text) async {
          await file.writeAsString(text, encoding: utf8);
        },
      ).asBoolDialog(),
    );
    if (saved == true) {
      await app.refreshTools();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('词典已保存并刷新')),
      );
    }
  }

  void _showAddDialog(BuildContext context, List<(String, String)> rules) {
    final sourceCtrl = TextEditingController();
    final targetCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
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
              final s = sourceCtrl.text.trim();
              final t = targetCtrl.text.trim();
              if (s.isNotEmpty) {
                unawaited(_saveRules([(s, t), ...rules]));
              }
              Navigator.pop(dialogContext);
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = liveMobilePaletteOf(context);
        final rules = _parseRules('${app.settings['dict_gpt'] ?? ''}');
        final bundledDicts = app.tools['gt_dicts'] is List
            ? [
                for (final item in app.tools['gt_dicts'] as List)
                  if (item is Map) Map<String, dynamic>.from(item),
              ]
            : const <Map<String, dynamic>>[];
        return Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(
            title: const Text('词典与术语'),
            backgroundColor: p.bg,
            actions: [
              IconButton(
                onPressed: () => app.refreshTools(),
                tooltip: '刷新词典',
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                onPressed: () => _showAddDialog(context, rules),
                tooltip: '新增词条',
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (bundledDicts.isNotEmpty) ...[
                const LiveGroupLabel(text: '内置默认词典（GalTransl · 点击编辑）'),
                LiveConfigCard(
                  children: [
                    for (final (i, dict) in bundledDicts.indexed) ...[
                      if (i > 0)
                        Divider(height: 1, indent: 48, color: p.border),
                      LiveConfigTile(
                        icon: Icons.library_books_outlined,
                        title: '${dict['name'] ?? ''}',
                        subtitle:
                            '${switch ('${dict['category'] ?? ''}') {
                              'gpt' => 'GPT 术语词典',
                              'post' => '译后替换词典',
                              _ => '译前替换词典',
                            }} · ${dict['count'] ?? 0} 条',
                        trailing: Icon(
                          Icons.edit_outlined,
                          size: 18,
                          color: p.dim,
                        ),
                        onTap: () => unawaited(
                          _openDictFileEditor(context, dict),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 16),
              ],
              const LiveGroupLabel(text: '自定义术语（GPT 词典）'),
              if (rules.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: p.border),
                  ),
                  child: Text(
                    '暂无自定义词条，点击右上角 + 添加',
                    style: TextStyle(color: p.dim, fontSize: 13),
                  ),
                )
              else
                for (final (index, r) in rules.indexed) ...[
                  if (index > 0) const SizedBox(height: 8),
                  Material(
                    color: p.surface,
                    animationDuration: Duration.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: p.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              r.$2.isEmpty ? r.$1 : '${r.$1}  →  ${r.$2}',
                              style: TextStyle(
                                color: p.text,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              final updated = List.of(rules)..removeAt(index);
                              unawaited(_saveRules(updated));
                            },
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: p.red,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.initialValue,
    this.labelText,
    this.hintText,
    this.multiline = false,
    this.onSaveAsync,
  });

  final String title;
  final String initialValue;
  final String? labelText;
  final String? hintText;
  final bool multiline;
  final Future<void> Function(String value)? onSaveAsync;

  Widget asBoolDialog() => this;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialValue,
  );
  bool _saving = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: widget.multiline
          ? SizedBox(
              width: double.maxFinite,
              height: 320,
              child: TextField(
                controller: _ctrl,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontSize: 12, height: 1.4),
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
            )
          : TextField(
              controller: _ctrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: widget.labelText,
                hintText: widget.hintText,
              ),
            ),
      actions: [
        TextButton(
          onPressed: _saving
              ? null
              : () => Navigator.pop(
                  context,
                  widget.onSaveAsync != null ? false : null,
                ),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving
              ? null
              : () async {
                  final callback = widget.onSaveAsync;
                  if (callback == null) {
                    Navigator.pop(context, _ctrl.text);
                    return;
                  }
                  setState(() => _saving = true);
                  try {
                    await callback(_ctrl.text);
                    if (context.mounted) Navigator.pop(context, true);
                  } catch (e) {
                    if (context.mounted) {
                      setState(() => _saving = false);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('保存失败：$e')),
                      );
                    }
                  }
                },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
