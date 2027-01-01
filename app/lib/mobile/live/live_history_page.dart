import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

import '../../app_state.dart';
import '../../theme.dart';
import 'live_mobile_shell.dart';

class LiveHistoryPage extends StatefulWidget {
  const LiveHistoryPage({super.key, required this.app});

  final AppState app;

  @override
  State<LiveHistoryPage> createState() => _LiveHistoryPageState();
}

enum _HistoryFilter { all, completed, issues }

class _LiveHistoryPageState extends State<LiveHistoryPage> {
  _HistoryFilter _filter = _HistoryFilter.all;
  List<Map<String, dynamic>> _jobs = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.app.addListener(_onAppChange);
    if (widget.app.engineOnline) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    widget.app.removeListener(_onAppChange);
    super.dispose();
  }

  void _onAppChange() {
    if (widget.app.engineOnline && _jobs.isEmpty && !_loading && _error == null) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    if (!widget.app.engineOnline) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.app.engine.recentJobs();
      if (!mounted) return;
      setState(() {
        _jobs = list;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _filtered {
    return _jobs.where((job) {
      final status = '${job['status'] ?? ''}'.toLowerCase();
      final done = status == 'done' || status == 'completed';
      return switch (_filter) {
        _HistoryFilter.all => true,
        _HistoryFilter.completed => done,
        _HistoryFilter.issues => !done,
      };
    }).toList();
  }

  String _statusLabel(String raw) => switch (raw.toLowerCase()) {
    'done' || 'completed' => '已完成',
    'cancelled' => '已取消',
    'failed' => '失败',
    _ => raw.isEmpty ? '已保存' : raw,
  };

  Color _statusColor(Palette p, String raw) => switch (raw.toLowerCase()) {
    'done' || 'completed' => p.green,
    'cancelled' => p.orange,
    'failed' => p.red,
    _ => p.muted,
  };

  String _displayTitle(Map<String, dynamic> job) {
    final files = job['files'];
    if (files is List && files.isNotEmpty) {
      final first = '${files.first}';
      return files.length > 1 ? '$first 等 ${files.length} 个文件' : first;
    }
    return '${job['job_id'] ?? '未知任务'}';
  }

  List<Map<String, dynamic>> _existingOutputs(Map<String, dynamic> job) {
    final raw = job['outputs'];
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map && item['exists'] == true)
          Map<String, dynamic>.from(item),
    ];
  }

  String _formatTime(String iso) {
    if (iso.isEmpty) return '';
    final parsed = DateTime.tryParse(iso)?.toLocal();
    if (parsed == null) return iso;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(parsed.month)}-${two(parsed.day)} ${two(parsed.hour)}:${two(parsed.minute)}';
  }

  Future<void> _exportOutput(String sourcePath) async {
    try {
      final file = File(sourcePath);
      if (!file.existsSync()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('原字幕文件不存在或已被移除')),
        );
        return;
      }
      final bytes = await file.readAsBytes();
      final name = path.basename(sourcePath);
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: '导出字幕',
        fileName: name,
        bytes: bytes,
      );
      if (!mounted || saved == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导出 $name')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$error')),
      );
    }
  }

  Future<void> _openDetailSheet(Map<String, dynamic> job) async {
    final outputs = _existingOutputs(job);
    var preview = '';
    var previewFile = '';
    if (outputs.isNotEmpty) {
      previewFile = '${outputs.first['path']}';
      try {
        final f = File(previewFile);
        if (f.existsSync()) {
          final lines = await f.readAsLines();
          preview = lines.take(40).join('\n');
        }
      } catch (_) {}
    }
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final p = liveMobilePaletteOf(sheetContext);
        final status = '${job['status'] ?? ''}';
        final statusColor = _statusColor(p, status);
        final jobId = '${job['job_id'] ?? ''}';
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _displayTitle(job),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _Pill(
                        label: _statusLabel(status),
                        color: statusColor,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '任务 ID：$jobId · ${_formatTime('${job['finished_at'] ?? job['created_at'] ?? ''}')}',
                    style: TextStyle(color: p.muted, fontSize: 11.5),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: p.bg2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.border),
                      ),
                      child: preview.isEmpty
                          ? Text(
                              '暂无可预览的字幕文件',
                              style: TextStyle(color: p.dim, fontSize: 12.5),
                            )
                          : SingleChildScrollView(
                              child: SelectableText(
                                preview,
                                style: TextStyle(
                                  color: p.text,
                                  fontSize: 12,
                                  height: 1.45,
                                ),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (previewFile.isNotEmpty) ...[
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              unawaited(_exportOutput(previewFile));
                            },
                            icon: const Icon(Icons.save_alt_rounded, size: 18),
                            label: const Text('导出字幕'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: previewFile));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制字幕路径')),
                            );
                          },
                          tooltip: '复制路径',
                          icon: Icon(Icons.copy_rounded, color: p.muted),
                        ),
                      ] else
                        const Spacer(),
                      IconButton(
                        onPressed: () async {
                          Navigator.pop(sheetContext);
                          try {
                            await widget.app.engine.deleteRecentJob(jobId);
                            if (mounted) await _refresh();
                          } catch (error) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('删除失败：$error')),
                            );
                          }
                        },
                        tooltip: '删除记录',
                        icon: Icon(Icons.delete_outline_rounded, color: p.red),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    final jobs = _filtered;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
            child: Row(
              children: [
                Text(
                  '记录',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: p.border),
                  ),
                  child: Text(
                    '${_jobs.length}',
                    style: TextStyle(
                      color: p.muted,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: _loading ? null : _refresh,
                  tooltip: '刷新记录',
                  icon: Icon(Icons.refresh_rounded, color: p.muted, size: 20),
                ),
              ],
            ),
          ),

          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _FilterChip(
                  label: '全部',
                  selected: _filter == _HistoryFilter.all,
                  onTap: () => setState(() => _filter = _HistoryFilter.all),
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: '已完成',
                  selected: _filter == _HistoryFilter.completed,
                  onTap: () =>
                      setState(() => _filter = _HistoryFilter.completed),
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: '取消 / 失败',
                  selected: _filter == _HistoryFilter.issues,
                  onTap: () => setState(() => _filter = _HistoryFilter.issues),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: _loading
                  ? const Center(
                      key: ValueKey('loading'),
                      child: CircularProgressIndicator(),
                    )
                  : _error != null
                  ? Center(
                      key: const ValueKey('error'),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          '加载失败：$_error',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.red, fontSize: 13),
                        ),
                      ),
                    )
                  : jobs.isEmpty
                  ? Center(
                      key: const ValueKey('empty'),
                      child: Text(
                        '暂无转写记录',
                        style: TextStyle(color: p.dim, fontSize: 13),
                      ),
                    )
                  : RefreshIndicator(
                      key: const ValueKey('list'),
                      onRefresh: _refresh,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                        itemCount: jobs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final job = jobs[index];
                          final status = '${job['status'] ?? ''}';
                          final statusColor = _statusColor(p, status);
                          final formats = _existingOutputs(job)
                              .map(
                                (o) => path
                                    .extension('${o['path']}')
                                    .replaceFirst('.', '')
                                    .toUpperCase(),
                              )
                              .where((e) => e.isNotEmpty)
                              .toSet()
                              .toList();
                          return Material(
                            color: p.surface,
                            animationDuration: Duration.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: BorderSide(color: p.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => unawaited(_openDetailSheet(job)),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            _displayTitle(job),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: p.text,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _Pill(
                                          label: _statusLabel(status),
                                          color: statusColor,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        for (final fmt in formats) ...[
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: p.surface2,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              fmt,
                                              style: TextStyle(
                                                color: p.muted,
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                        ],
                                        const Spacer(),
                                        Text(
                                          _formatTime(
                                            '${job['finished_at'] ?? job['created_at'] ?? ''}',
                                          ),
                                          style: TextStyle(
                                            color: p.dim,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? p.accent : p.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? p.accent : p.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : p.muted,
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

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
