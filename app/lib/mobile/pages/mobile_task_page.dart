import 'package:flutter/material.dart';

import '../mobile_demo_state.dart';
import '../mobile_shell.dart';

class MobileTaskPage extends StatefulWidget {
  const MobileTaskPage({super.key, required this.state});

  final MobileDemoState state;

  @override
  State<MobileTaskPage> createState() => _MobileTaskPageState();
}

class _MobileTaskPageState extends State<MobileTaskPage> {
  final TextEditingController _contextCtrl = TextEditingController();
  bool _contextExpanded = false;
  bool _logsExpanded = true;

  @override
  void dispose() {
    _contextCtrl.dispose();
    super.dispose();
  }

  void _openQuickAsrSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return ListenableBuilder(
          listenable: widget.state,
          builder: (context, _) {
            final p = mobilePaletteOf(context);
            final state = widget.state;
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
                            color: p.green.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Silero VAD 已就绪',
                            style: TextStyle(
                              color: p.green,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final model in state.asrModels) ...[
                      _QuickModelOption(
                        model: model,
                        selected: model.id == state.activeModelId,
                        onTap: model.installed
                            ? () => state.setActiveModel(model.id)
                            : () {
                                Navigator.pop(sheetContext);
                                state.setTab(2);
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
                                '${state.threads} 线程 · ${state.threadModeHint}',
                                style: TextStyle(
                                  color: p.accent,
                                  fontSize: 12,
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
                            inactiveColor: p.track.withValues(alpha: 0.45),
                            onChanged: (v) => state.setThreads(v.round()),
                          ),
                          Text(
                            'Android 端默认锁在 3–4 线程，仅调度大中核以降低持续满载发热。',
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

  void _showMockPickerSnack() {
    widget.state.addSampleFile();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Demo 模式：已添加一条示例音频到队列'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    final state = widget.state;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          // Compact header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                Text(
                  'Kikoeta',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 21,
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
                                color: p.green,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${state.activeModel.shortName} · ${state.threads}T',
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
                IconButton(
                  onPressed: state.toggleTheme,
                  tooltip: isDark ? '切换浅色模式' : '切换深色模式',
                  icon: Icon(
                    isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                    size: 20,
                    color: p.muted,
                  ),
                ),
              ],
            ),
          ),

          // Scrollable body
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              children: [
                // Import & Queue card
                _SectionCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: _showMockPickerSnack,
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
                            '待处理队列 (${state.pendingFiles.length})',
                            style: TextStyle(
                              color: p.muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: state.addSampleFile,
                            style: TextButton.styleFrom(
                              foregroundColor: p.accent,
                              minimumSize: const Size(0, 28),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('+ 示例文件'),
                          ),
                          if (state.pendingFiles.isNotEmpty)
                            TextButton(
                              onPressed: state.clearFiles,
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
                      if (state.pendingFiles.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          alignment: Alignment.center,
                          child: Text(
                            '队列为空，点击上方导入或添加示例文件',
                            style: TextStyle(color: p.dim, fontSize: 12.5),
                          ),
                        )
                      else
                        for (final (i, file) in state.pendingFiles.indexed) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _QueuedFileTile(
                            file: file,
                            onRemove: state.isRunning
                                ? null
                                : () => state.removeFile(file.id),
                          ),
                        ],
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // Pipeline card
                _SectionCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      _PipelineRow(
                        icon: Icons.memory_rounded,
                        title: '本地语音识别',
                        subtitle:
                            '${state.activeModel.name} · Silero VAD · ${state.threads} 线程',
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
                        subtitle: state.enableCorrect
                            ? state.correctModel
                            : '已关闭，保留原始识别结果',
                        trailing: Switch(
                          value: state.enableCorrect,
                          onChanged: state.isRunning
                              ? null
                              : state.setEnableCorrect,
                          activeThumbColor: Colors.white,
                          activeTrackColor: p.accent,
                        ),
                      ),
                      Divider(height: 1, indent: 48, color: p.border),
                      _PipelineRow(
                        icon: Icons.translate_rounded,
                        title: 'LLM 字幕翻译',
                        subtitle: state.enableTranslate
                            ? '${state.translateModel} · 日语 → ${state.targetLang}'
                            : '已关闭，仅输出日文字幕',
                        trailing: Switch(
                          value: state.enableTranslate,
                          onChanged: state.isRunning
                              ? null
                              : state.setEnableTranslate,
                          activeThumbColor: Colors.white,
                          activeTrackColor: p.accent,
                        ),
                      ),
                      Divider(height: 1, indent: 48, color: p.border),
                      _PipelineRow(
                        icon: Icons.notes_rounded,
                        title: '附加上下文',
                        subtitle: state.additionalContext.trim().isEmpty
                            ? '可选：填入角色名、声优或场景提示'
                            : state.additionalContext.trim(),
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
                      if (_contextExpanded)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: TextField(
                            controller: _contextCtrl,
                            maxLines: 2,
                            onChanged: state.setAdditionalContext,
                            style: TextStyle(color: p.text, fontSize: 13),
                            decoration: InputDecoration(
                              hintText: '例如：女主名为小春，雨夜咖啡馆轻声对话',
                              hintStyle: TextStyle(color: p.dim, fontSize: 12),
                              filled: true,
                              fillColor: p.surface2,
                              contentPadding: const EdgeInsets.all(10),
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
                        ),
                    ],
                  ),
                ),

                // Active / Finished status card
                if (state.isRunning || state.logs.isNotEmpty) ...[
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
                                color: (state.jobFinishedBanner
                                        ? p.green
                                        : p.accent)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                state.stageLabel.isEmpty
                                    ? '任务日志'
                                    : state.stageLabel,
                                style: TextStyle(
                                  color: state.jobFinishedBanner
                                      ? p.green
                                      : p.accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const Spacer(),
                            if (state.activeRtfLabel.isNotEmpty)
                              Text(
                                '${state.activeElapsedLabel} · ${state.activeRtfLabel}',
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
                          child: LinearProgressIndicator(
                            value: state.progress,
                            minHeight: 6,
                            backgroundColor: p.track.withValues(alpha: 0.35),
                            color: state.jobFinishedBanner ? p.green : p.accent,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              size: 14,
                              color: state.foregroundServiceEnabled
                                  ? p.green
                                  : p.dim,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              state.foregroundServiceEnabled
                                  ? '前台服务保活中'
                                  : '前台服务未启用',
                              style: TextStyle(color: p.dim, fontSize: 11),
                            ),
                            const Spacer(),
                            InkWell(
                              onTap: () =>
                                  setState(() => _logsExpanded = !_logsExpanded),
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
                        if (_logsExpanded) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: p.bg2,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: p.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final line in state.logs.reversed.take(4))
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 3),
                                    child: Text(
                                      line,
                                      maxLines: 1,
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
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Primary CTA anchored above bottom bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                if (state.isRunning)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: state.cancelDemoJob,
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
                        '取消转写 (${(state.progress * 100).round()}%)',
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: state.pendingFiles.isEmpty
                          ? null
                          : state.startDemoJob,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 22),
                      label: Text(
                        state.pendingFiles.isEmpty
                            ? '请先导入音频'
                            : '开始转写 (${state.pendingFiles.length} 个文件)',
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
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
    final p = mobilePaletteOf(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: child,
    );
  }
}

class _QueuedFileTile extends StatelessWidget {
  const _QueuedFileTile({required this.file, this.onRemove});

  final DemoMediaFile file;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.surface3,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              file.ext,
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
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '${file.duration} · ${file.size}',
                  style: TextStyle(color: p.dim, fontSize: 11.2),
                ),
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
    final p = mobilePaletteOf(context);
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
    required this.selected,
    required this.onTap,
  });

  final DemoAsrModel model;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = mobilePaletteOf(context);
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
                  : model.installed
                  ? Icons.radio_button_unchecked_rounded
                  : Icons.cloud_download_outlined,
              size: 20,
              color: selected
                  ? p.accent
                  : model.installed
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
                        model.packageSize,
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
            if (!model.installed)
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
