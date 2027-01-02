import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../widgets.dart';

String _formatBytes(num bytes) {
  final value = bytes.toDouble();
  if (value >= 1024 * 1024 * 1024) {
    return '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
  if (value >= 1024 * 1024) {
    return '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (value >= 1024) {
    return '${(value / 1024).toStringAsFixed(1)} KB';
  }
  return '${value.round()} B';
}

class _ToolActionRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String sub;
  final bool installed;
  final bool busy;
  final VoidCallback onCheck;
  final VoidCallback onQuickInstall;
  final bool showDivider;

  const _ToolActionRow({
    required this.icon,
    required this.title,
    required this.sub,
    required this.installed,
    required this.busy,
    required this.onCheck,
    required this.onQuickInstall,
    this.showDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => KtRow(
        icon: icon,
        title: title,
        sub: sub,
        trailing: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth * .62),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton(
                onPressed: busy ? null : onCheck,
                child: Text(context.l10n.crispCheckUpdate),
              ),
              FilledButton.tonalIcon(
                onPressed: busy ? null : onQuickInstall,
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_outlined, size: 17),
                label: Text(
                  installed
                      ? context.l10n.crispQuickUpdate
                      : context.l10n.crispDownload,
                ),
              ),
            ],
          ),
        ),
        showDivider: showDivider,
      ),
    );
  }
}

class _SimpleProgressDialog extends StatefulWidget {
  final String title;
  final String summary;
  final bool autoStart;
  final Future<Map<String, dynamic>> Function() start;
  final Future<Map<String, dynamic>> Function() poll;
  final Future<Map<String, dynamic>> Function() cancel;

  const _SimpleProgressDialog({
    required this.title,
    required this.summary,
    required this.autoStart,
    required this.start,
    required this.poll,
    required this.cancel,
  });

  @override
  State<_SimpleProgressDialog> createState() => _SimpleProgressDialogState();
}

class _SimpleProgressDialogState extends State<_SimpleProgressDialog> {
  Timer? _timer;
  bool _running = false;
  bool _cancelling = false;
  String _phase = 'idle';
  String _message = '';
  String _error = '';
  int _received = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart) {
      unawaited(_begin());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    if (_running) return;
    setState(() {
      _running = true;
      _cancelling = false;
      _error = '';
      _phase = 'starting';
    });
    try {
      final state = await widget.start();
      if (!mounted) return;
      _applyState(state);
      _startPolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _phase = 'error';
        _error = '$error';
      });
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      try {
        final state = await widget.poll();
        if (!mounted) return;
        _applyState(state);
        final phase = '${state['phase'] ?? ''}';
        if (phase == 'done') {
          _timer?.cancel();
          Navigator.of(context).pop(true);
        } else if (phase == 'cancelled' || phase == 'error') {
          _timer?.cancel();
          setState(() => _running = false);
        }
      } catch (error) {
        if (!mounted) return;
        _timer?.cancel();
        setState(() {
          _running = false;
          _phase = 'error';
          _error = '$error';
        });
      }
    });
  }

  void _applyState(Map<String, dynamic> state) {
    setState(() {
      _phase = '${state['phase'] ?? 'idle'}';
      _message = '${state['message'] ?? ''}';
      _error = '${state['error'] ?? ''}';
      _received = (state['received'] as num?)?.toInt() ?? 0;
      _total = (state['total'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> _cancel() async {
    if (!_running || _cancelling) return;
    setState(() => _cancelling = true);
    try {
      await widget.cancel();
    } catch (_) {}
  }

  String _phaseLabel() => switch (_phase) {
    'starting' => '正在准备…',
    'downloading' => _total > 0
        ? '正在下载 ${_formatBytes(_received)} / ${_formatBytes(_total)}'
        : (_received > 0 ? '正在下载 ${_formatBytes(_received)}' : '正在下载…'),
    'extracting' => '正在解压发行包…',
    'installing' => _message.isNotEmpty ? _message : '正在安装…',
    'cancelled' => '已取消',
    'error' => '安装失败',
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    final progress = _phase == 'downloading' && _total > 0
        ? (_received / _total).clamp(0.0, 1.0)
        : null;
    final phaseText = _phaseLabel();
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.summary, style: const TextStyle(fontSize: 13)),
            if (_running || phaseText.isNotEmpty) ...[
              const SizedBox(height: 16),
              if (_running) LinearProgressIndicator(value: progress),
              if (phaseText.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(phaseText, style: const TextStyle(fontSize: 12)),
              ],
            ],
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _error,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (_running)
          TextButton(
            onPressed: _cancelling ? null : _cancel,
            child: Text(context.l10n.cancel),
          )
        else ...[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: _begin,
            child: Text(context.l10n.crispDownload),
          ),
        ],
      ],
    );
  }
}

class FfmpegUpdateRow extends StatefulWidget {
  final AppState app;
  final Future<void> Function() prepare;
  final bool showDivider;

  const FfmpegUpdateRow({
    super.key,
    required this.app,
    required this.prepare,
    this.showDivider = true,
  });

  @override
  State<FfmpegUpdateRow> createState() => _FfmpegUpdateRowState();
}

class _FfmpegUpdateRowState extends State<FfmpegUpdateRow> {
  Map<String, dynamic>? _local;
  bool _checking = false;
  late String _configuredPath;

  @override
  void initState() {
    super.initState();
    _configuredPath = '${widget.app.settings['ffmpeg_path'] ?? ''}';
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant FfmpegUpdateRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = '${widget.app.settings['ffmpeg_path'] ?? ''}';
    if (next != _configuredPath) {
      _configuredPath = next;
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    try {
      final status = await widget.app.engine.ffmpegStatus();
      if (mounted) setState(() => _local = status);
    } catch (_) {}
  }

  Future<void> _open({bool quick = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await widget.prepare();
      final release = await widget.app.engine.ffmpegReleases();
      if (!mounted) return;
      final local = release['local'] is Map
          ? Map<String, dynamic>.from(release['local'] as Map)
          : <String, dynamic>{};
      setState(() {
        _local = local;
        _checking = false;
      });
      final assets = (release['assets'] as List?) ?? const [];
      if (assets.isEmpty) {
        throw StateError('未找到适用于 Windows x64 的 FFmpeg 发行包');
      }
      final asset = Map<String, dynamic>.from(assets.first as Map);
      final assetId = (asset['id'] as num?)?.toInt();
      final size = (asset['size'] as num?) ?? 0;
      final version = '${local['version'] ?? ''}'.trim();
      final summary = [
        '来源：BtbN/FFmpeg-Builds（${release['tag'] ?? 'latest'}）',
        '安装推荐包：${asset['name']}（${_formatBytes(size)}）',
        if (version.isNotEmpty) '当前版本：$version' else '当前未检测到可用 FFmpeg',
        '将提取 ffmpeg.exe 与 ffprobe.exe 安装至 bin/ffmpeg/bin，失败自动回滚。',
      ].join('\n');
      final installed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _SimpleProgressDialog(
          title: quick ? '正在下载/更新 FFmpeg' : 'FFmpeg 更新',
          summary: summary,
          autoStart: quick,
          start: () => widget.app.engine.installFfmpeg(assetId: assetId),
          poll: widget.app.engine.ffmpegUpdateStatus,
          cancel: widget.app.engine.cancelFfmpegUpdate,
        ),
      );
      if (installed == true) {
        await _refresh();
        await widget.app.refreshTools();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('FFmpeg 安装完成')),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.updateCheckFailed(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tools = widget.app.tools;
    final detectedPath = '${tools['ffmpeg'] ?? ''}'.trim();
    final installed =
        _local?['installed'] == true ||
        (_local == null && detectedPath.isNotEmpty);
    final version = '${_local?['version'] ?? ''}'.trim();
    final subtitle = detectedPath.isNotEmpty
        ? detectedPath
        : ('${_local?['ffmpeg'] ?? ''}'.trim().isNotEmpty
            ? '${_local?['ffmpeg']}'
            : '${tools['ffmpeg_error'] ?? context.l10n.notDetected}');
    return _ToolActionRow(
      icon: Icons.movie_outlined,
      title: version.isEmpty ? 'ffmpeg' : 'ffmpeg $version',
      sub: subtitle,
      installed: installed,
      busy: _checking,
      onCheck: () => _open(),
      onQuickInstall: () => _open(quick: true),
      showDivider: widget.showDivider,
    );
  }
}

class SherpaUpdateRow extends StatefulWidget {
  final AppState app;
  final Future<void> Function() prepare;
  final bool showDivider;

  const SherpaUpdateRow({
    super.key,
    required this.app,
    required this.prepare,
    this.showDivider = false,
  });

  @override
  State<SherpaUpdateRow> createState() => _SherpaUpdateRowState();
}

class _SherpaUpdateRowState extends State<SherpaUpdateRow> {
  Map<String, dynamic>? _local;
  bool _checking = false;
  late String _configuredDir;

  @override
  void initState() {
    super.initState();
    _configuredDir = '${widget.app.settings['sherpa_onnx_dir'] ?? ''}';
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant SherpaUpdateRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = '${widget.app.settings['sherpa_onnx_dir'] ?? ''}';
    if (next != _configuredDir) {
      _configuredDir = next;
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    try {
      final status = await widget.app.engine.sherpaStatus();
      if (mounted) setState(() => _local = status);
    } catch (_) {}
  }

  Future<void> _open({bool quick = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await widget.prepare();
      final release = await widget.app.engine.sherpaReleases();
      if (!mounted) return;
      final local = release['local'] is Map
          ? Map<String, dynamic>.from(release['local'] as Map)
          : <String, dynamic>{};
      setState(() {
        _local = local;
        _checking = false;
      });
      final latest = '${release['latest_version'] ?? ''}'.trim();
      final current = '${local['version'] ?? ''}'.trim();
      final vadInstalled = local['vad_installed'] == true;
      final recFlavor = '${release['recommended_flavor'] ?? 'cpu'}'.trim();
      final flavorLabel = switch (recFlavor) {
        'cuda12' => 'CUDA 12 / cuDNN 9 加速版',
        'cuda11' => 'CUDA 11 加速版',
        _ => 'CPU 版',
      };
      final fallbackNote = '${release['fallback_note'] ?? ''}'.trim();
      final summary = [
        if (Platform.isWindows) '提示：无独显时推荐使用 sherpa-onnx',
        '推荐安装：$flavorLabel（sherpa-onnx $latest + numpy）',
        if (current.isNotEmpty) '当前版本：$current' else '当前未安装 sherpa-onnx Python 包',
        if (fallbackNote.isNotEmpty) '提示：$fallbackNote',
        vadInstalled
            ? 'Silero VAD：已存在，跳过下载。'
            : 'Silero VAD：缺失，将同时下载 silero_vad.onnx 到 bin/sherpa-onnx。',
      ].join('\n');
      final installed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _SimpleProgressDialog(
          title: quick ? '正在安装/更新 sherpa-onnx' : 'sherpa-onnx 更新',
          summary: summary,
          autoStart: quick,
          start: () => widget.app.engine.installSherpa(
            includeVad: true,
            flavor: recFlavor,
          ),
          poll: widget.app.engine.sherpaUpdateStatus,
          cancel: widget.app.engine.cancelSherpaUpdate,
        ),
      );
      if (installed == true) {
        await _refresh();
        await widget.app.refreshTools();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('sherpa-onnx 安装/更新完成')),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.updateCheckFailed(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final asr = widget.app.tools['asr'] is Map
        ? Map<String, dynamic>.from(widget.app.tools['asr'] as Map)
        : const <String, dynamic>{};
    final installed =
        _local?['installed'] == true ||
        (_local == null && asr['sherpa_available'] == true);
    final version = '${_local?['version'] ?? ''}'.trim();
    final cudaEnabled = _local?['cuda_enabled'] == true;
    final rawModels = asr['sherpa_models'];
    final modelCount = (_local?['model_count'] as num?)?.toInt() ??
        (rawModels is List ? rawModels.length : 0);
    final vadInstalled =
        _local?['vad_installed'] == true ||
        '${asr['sherpa_vad_model'] ?? ''}'.trim().isNotEmpty;
    final dir = '${_local?['dir'] ?? asr['sherpa_dir'] ?? ''}'.trim();
    final statusLine = [
      if (installed && cudaEnabled)
        'CUDA 已就绪'
      else if (installed)
        '已就绪'
      else
        '未安装 Python 包（pip install sherpa-onnx）',
      '$modelCount 个模型',
      vadInstalled ? 'Silero VAD 已就绪' : 'Silero VAD 未检测到',
      if (installed && dir.isNotEmpty) dir,
    ].join(' · ');
    final sub = Platform.isWindows
        ? '$statusLine\n无独显时推荐使用 sherpa-onnx'
        : statusLine;
    return _ToolActionRow(
      icon: Icons.graphic_eq,
      title: version.isEmpty ? 'sherpa-onnx' : 'sherpa-onnx $version',
      sub: sub,
      installed: installed,
      busy: _checking,
      onCheck: () => _open(),
      onQuickInstall: () => _open(quick: true),
      showDivider: widget.showDivider,
    );
  }
}

Future<Map<String, String>?> showAsrModelDownloadDialog(
  BuildContext context,
  AppState app,
) {
  return showDialog<Map<String, String>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AsrModelDownloadDialog(app: app),
  );
}

Future<Map<String, String>?> showHaasModelDownloadDialog(
  BuildContext context,
  AppState app,
) => showAsrModelDownloadDialog(context, app);

class _AsrModelDownloadDialog extends StatefulWidget {
  final AppState app;
  const _AsrModelDownloadDialog({required this.app});

  @override
  State<_AsrModelDownloadDialog> createState() =>
      _AsrModelDownloadDialogState();
}

class _AsrModelDownloadDialogState extends State<_AsrModelDownloadDialog> {
  Timer? _timer;
  bool _loading = true;
  bool _downloading = false;
  bool _cancelling = false;
  bool _useMirror = false;
  String _loadError = '';
  String _actionError = '';
  String _activeSource = ''; // 'crispasr' | 'sherpa'
  String _activeModelValue = '';
  String _activeBackend = '';
  String _activeRole = 'asr';
  String _statusMessage = '';
  String _currentFile = '';
  int _fileIndex = 0;
  int _fileCount = 0;
  int _received = 0;
  int _total = 0;
  String _crispAsrDir = '';
  String _sherpaDir = '';
  bool _vadInstalled = false;
  List<Map<String, dynamic>> _crispModels = const [];
  List<Map<String, dynamic>> _sherpaModels = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadCatalogs());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _loadCatalogs() async {
    setState(() {
      _loading = true;
      _loadError = '';
    });
    try {
      final results = await Future.wait([
        widget.app.engine.crispAsrModelCatalog(),
        widget.app.engine.sherpaModelCatalog(),
      ]);
      if (!mounted) return;
      final crispData = results[0];
      final sherpaData = results[1];
      setState(() {
        _loading = false;
        _crispAsrDir = '${crispData['crispasr_dir'] ?? ''}';
        _crispModels = [
          for (final item in (crispData['models'] as List?) ?? const [])
            if (item is Map) Map<String, dynamic>.from(item),
        ];
        _sherpaDir = '${sherpaData['sherpa_dir'] ?? ''}';
        _vadInstalled = sherpaData['vad_installed'] == true;
        _sherpaModels = [
          for (final item in (sherpaData['models'] as List?) ?? const [])
            if (item is Map) Map<String, dynamic>.from(item),
        ];
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = '$error';
      });
    }
  }

  Future<void> _startDownload(String source, Map<String, dynamic> model) async {
    if (_downloading) return;
    final modelId = '${model['id'] ?? ''}';
    final filename = '${model['filename'] ?? ''}'.trim();
    final backend = '${model['backend'] ?? ''}';
    final role = '${model['role'] ?? 'asr'}';
    setState(() {
      _downloading = true;
      _cancelling = false;
      _actionError = '';
      _activeSource = source;
      _activeModelValue =
          source == 'crispasr' && filename.isNotEmpty ? filename : modelId;
      _activeBackend = backend;
      _activeRole = role;
      _currentFile = filename;
      _fileIndex = 0;
      _fileCount = 0;
      _received = 0;
      _total = (model['total_bytes'] as num?)?.toInt() ?? 0;
      _statusMessage = '正在连接下载源…';
    });
    try {
      final state = source == 'crispasr'
          ? await widget.app.engine.downloadCrispAsrModel(
              modelId,
              useMirror: _useMirror,
            )
          : await widget.app.engine.downloadSherpaModel(
              modelId,
              useMirror: _useMirror,
            );
      if (!mounted) return;
      _applyState(state);
      _startPolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _actionError = '$error';
      });
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      try {
        final state = _activeSource == 'crispasr'
            ? await widget.app.engine.crispAsrModelDownloadStatus()
            : await widget.app.engine.sherpaModelDownloadStatus();
        if (!mounted) return;
        _applyState(state);
        final phase = '${state['phase'] ?? ''}';
        if (phase == 'done') {
          _timer?.cancel();
          await widget.app.refreshTools();
          if (!mounted) return;
          Navigator.of(context).pop({
            'model': _activeModelValue,
            'backend': _activeBackend,
            'role': _activeRole,
          });
        } else if (phase == 'cancelled' || phase == 'error') {
          _timer?.cancel();
          setState(() => _downloading = false);
        }
      } catch (error) {
        if (!mounted) return;
        _timer?.cancel();
        setState(() {
          _downloading = false;
          _actionError = '$error';
        });
      }
    });
  }

  void _applyState(Map<String, dynamic> state) {
    setState(() {
      _statusMessage = '${state['message'] ?? ''}';
      _actionError = '${state['error'] ?? ''}';
      _currentFile =
          '${state['current_file'] ?? state['filename'] ?? _currentFile}';
      _fileIndex = (state['file_index'] as num?)?.toInt() ?? 0;
      _fileCount = (state['file_count'] as num?)?.toInt() ?? 0;
      _received = (state['received'] as num?)?.toInt() ?? 0;
      _total = (state['total'] as num?)?.toInt() ?? _total;
    });
  }

  Future<void> _cancelDownload() async {
    if (!_downloading || _cancelling) return;
    setState(() => _cancelling = true);
    try {
      if (_activeSource == 'crispasr') {
        await widget.app.engine.cancelCrispAsrModelDownload();
      } else {
        await widget.app.engine.cancelSherpaModelDownload();
      }
    } catch (_) {}
  }

  Widget _buildModelCard(
    BuildContext context,
    String source,
    Map<String, dynamic> model,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final installed = model['installed'] == true;
    final recommended = model['recommended'] == true;
    final deprecated = model['deprecated'] == true;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        border: Border.all(
          color: installed
              ? scheme.primary.withValues(alpha: .4)
              : deprecated
              ? Colors.amber.withValues(alpha: .4)
              : scheme.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${model['name'] ?? model['id']}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: deprecated ? scheme.onSurfaceVariant : null,
                      ),
                    ),
                    if (recommended)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: .14),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '默认推荐',
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (deprecated)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: .16),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '已过时',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.amber.shade900,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    Text(
                      _formatBytes((model['total_bytes'] as num?) ?? 0),
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (installed)
                      Text(
                        '已安装',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${model['description'] ?? ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.tonalIcon(
            onPressed: _downloading
                ? null
                : () => _startDownload(source, model),
            icon: const Icon(Icons.download_outlined, size: 16),
            label: Text(installed ? '重新下载' : '下载'),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title,
    String dir,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
          if (dir.isNotEmpty)
            Text(
              '安装目录：$dir',
              style: TextStyle(
                fontSize: 11.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;
    return AlertDialog(
      title: const Text('快速下载 ASR 模型'),
      content: SizedBox(
        width: 560,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .74,
          ),
          child: _loading
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              : _loadError.isNotEmpty
              ? Text(
                  _loadError,
                  style: TextStyle(color: scheme.error, fontSize: 13),
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        dense: true,
                        title: const Text(
                          '使用国内镜像（hf-mirror.com）',
                          style: TextStyle(fontSize: 13),
                        ),
                        value: _useMirror,
                        onChanged: _downloading
                            ? null
                            : (v) => setState(() => _useMirror = v),
                      ),
                      if (_crispModels.isNotEmpty) ...[
                        _buildSectionHeader(
                          context,
                          'CrispASR 模型（GGUF · 有独显推荐）',
                          _crispAsrDir,
                        ),
                        for (final model in _crispModels)
                          _buildModelCard(context, 'crispasr', model),
                      ],
                      if (_sherpaModels.isNotEmpty) ...[
                        _buildSectionHeader(
                          context,
                          'sherpa-onnx 模型（INT8 · 无独显推荐）',
                          _sherpaDir,
                        ),
                        for (final model in _sherpaModels)
                          _buildModelCard(context, 'sherpa', model),
                        if (!_vadInstalled)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              '提示：当前未检测到 silero_vad.onnx，下载模型时会一并自动补齐。',
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                      if (_downloading) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: progress),
                        const SizedBox(height: 6),
                        Text(
                          [
                            if (_currentFile.isNotEmpty)
                              _fileCount > 0
                                  ? '$_currentFile ($_fileIndex/$_fileCount)'
                                  : _currentFile,
                            if (_total > 0)
                              '${_formatBytes(_received)} / ${_formatBytes(_total)}'
                            else if (_statusMessage.isNotEmpty)
                              _statusMessage,
                          ].join(' · '),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ] else if (_statusMessage.isNotEmpty &&
                          _actionError.isEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          _statusMessage,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (_actionError.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          _actionError,
                          style: TextStyle(fontSize: 12, color: scheme.error),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ),
      actions: [
        if (_downloading)
          TextButton(
            onPressed: _cancelling ? null : _cancelDownload,
            child: Text(context.l10n.cancel),
          )
        else
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
      ],
    );
  }
}
