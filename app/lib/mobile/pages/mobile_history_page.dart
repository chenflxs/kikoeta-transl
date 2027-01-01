import 'package:flutter/material.dart';

import '../../theme.dart';
import '../mobile_demo_state.dart';
import '../mobile_shell.dart';

class MobileHistoryPage extends StatefulWidget {
  const MobileHistoryPage({super.key, required this.state});

  final MobileDemoState state;

  @override
  State<MobileHistoryPage> createState() => _MobileHistoryPageState();
}

enum _HistoryFilter { all, completed, issues }

class _MobileHistoryPageState extends State<MobileHistoryPage> {
  _HistoryFilter _filter = _HistoryFilter.all;

  List<DemoHistoryJob> _filteredJobs(List<DemoHistoryJob> all) {
    switch (_filter) {
      case _HistoryFilter.completed:
        return all.where((j) => j.status == DemoJobStatus.completed).toList();
      case _HistoryFilter.issues:
        return all.where((j) => j.status != DemoJobStatus.completed).toList();
      case _HistoryFilter.all:
        return all;
    }
  }

  void _openDetailSheet(DemoHistoryJob job) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final p = mobilePaletteOf(sheetContext);
        final statusColor = _statusColor(p, job.status);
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
                          job.fileName,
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
                        label: _statusLabel(job.status),
                        color: statusColor,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${job.modelName} · 时长 ${job.audioDuration} · 耗时 ${job.elapsed} (${job.rtfLabel})',
                    style: TextStyle(color: p.muted, fontSize: 12),
                  ),
                  if (job.note != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      job.note!,
                      style: TextStyle(color: p.orange, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: p.bg2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.border),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: job.subtitles.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 16, color: p.border),
                        itemBuilder: (context, index) {
                          final line = job.subtitles[index];
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${line.start} → ${line.end}',
                                style: TextStyle(
                                  color: p.dim,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                line.zh,
                                style: TextStyle(
                                  color: p.text,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                line.ja,
                                style: TextStyle(
                                  color: p.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Demo 模式：已导出 ${job.fileName}.srt'),
                              ),
                            );
                          },
                          icon: const Icon(Icons.subtitles_outlined, size: 18),
                          label: const Text('导出 SRT'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Demo 模式：已导出 ${job.fileName}.lrc'),
                              ),
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: p.border),
                          ),
                          icon: const Icon(Icons.lyrics_outlined, size: 18),
                          label: const Text('导出 LRC'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          widget.state.deleteHistoryJob(job.id);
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

  String _statusLabel(DemoJobStatus status) {
    switch (status) {
      case DemoJobStatus.completed:
        return '已完成';
      case DemoJobStatus.cancelled:
        return '已取消';
      case DemoJobStatus.failed:
        return '失败';
    }
  }

  Color _statusColor(Palette p, DemoJobStatus status) {
    switch (status) {
      case DemoJobStatus.completed:
        return p.green;
      case DemoJobStatus.cancelled:
        return p.orange;
      case DemoJobStatus.failed:
        return p.red;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    final jobs = _filteredJobs(widget.state.historyJobs);

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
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
                    '${widget.state.historyJobs.length}',
                    style: TextStyle(
                      color: p.muted,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Filter chips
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
            child: jobs.isEmpty
                ? Center(
                    child: Text(
                      '暂无匹配记录',
                      style: TextStyle(color: p.dim, fontSize: 13),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    itemCount: jobs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final job = jobs[index];
                      final statusColor = _statusColor(p, job.status);
                      return InkWell(
                        onTap: () => _openDetailSheet(job),
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: p.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      job.fileName,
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
                                    label: _statusLabel(job.status),
                                    color: statusColor,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${job.modelName} · 时长 ${job.audioDuration} · 耗时 ${job.elapsed}',
                                style: TextStyle(color: p.muted, fontSize: 12),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: p.surface2,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      job.rtfLabel,
                                      style: TextStyle(
                                        color: p.accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  for (final fmt in job.formats) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.surface2,
                                        borderRadius: BorderRadius.circular(8),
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
                                    job.finishedAt,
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
                      );
                    },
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
    final p = mobilePaletteOf(context);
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
