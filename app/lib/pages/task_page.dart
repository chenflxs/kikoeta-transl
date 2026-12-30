import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../l10n/strings.dart';
import '../app_state.dart';
import '../services/completion_action.dart';
import '../widgets.dart';

class TaskPage extends StatefulWidget {
  final AppState app;
  const TaskPage({super.key, required this.app});

  @override
  State<TaskPage> createState() => _TaskPageState();
}

class _TaskPageState extends State<TaskPage> {
  // Keep in sync with MEDIA_EXTS and SUBTITLE_EXTS in engine/kt/paths.py.
  static const _inputExtensions = {
    '.mp3',
    '.wav',
    '.flac',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
    '.wma',
    '.aiff',
    '.mp4',
    '.mkv',
    '.webm',
    '.avi',
    '.mov',
    '.wmv',
    '.m4v',
    '.ts',
    '.flv',
    '.srt',
    '.lrc',
    '.vtt',
    '.ass',
    '.ssa',
  };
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

  final ScrollController _logController = ScrollController();
  final TextEditingController _additionalText = TextEditingController();
  final List<String> _additionalFiles = [];
  int _pendingFileDrops = 0;
  var _stickLogsToBottom = true;
  var _lastLogCount = 0;
  String? _lastLog;

  @override
  void initState() {
    super.initState();
    _logController.addListener(_onLogScroll);
  }

  @override
  void dispose() {
    _additionalText.dispose();
    _logController
      ..removeListener(_onLogScroll)
      ..dispose();
    super.dispose();
  }

  void _onLogScroll() {
    if (!_logController.hasClients) return;
    final position = _logController.position;
    _stickLogsToBottom = position.maxScrollExtent - position.pixels <= 48;
  }

  void _scheduleLogScroll(AppState app) {
    final lastLog = app.logs.isEmpty ? null : app.logs.last;
    final changed = app.logs.length != _lastLogCount || lastLog != _lastLog;
    if (!changed) return;
    _lastLogCount = app.logs.length;
    _lastLog = lastLog;
    if (!_stickLogsToBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_stickLogsToBottom || !_logController.hasClients) {
        return;
      }
      final position = _logController.position;
      if (position.hasContentDimensions) {
        _logController.jumpTo(position.maxScrollExtent);
      }
    });
  }

  Future<void> _exportLogs(AppState app) async {
    if (app.logs.isEmpty) return;
    final logSnapshot = List<String>.unmodifiable(app.logs);
    final now = DateTime.now();
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    final fileName =
        'kikoeta-log-${now.year}${twoDigits(now.month)}${twoDigits(now.day)}-'
        '${twoDigits(now.hour)}${twoDigits(now.minute)}${twoDigits(now.second)}.txt';
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: appL10n.exportLogs,
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['txt'],
      );
      if (path == null || path.isEmpty) return;
      await File(path).writeAsString('${logSnapshot.join('\n')}\n');
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(appL10n.logsExported)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(appL10n.logExportFailed(error))));
    }
  }

  ButtonStyle get _textActionStyle => TextButton.styleFrom(
    foregroundColor: paletteOf(context).muted,
    textStyle: const TextStyle(fontFamily: 'SarasaUI', fontSize: 12),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    minimumSize: const Size(0, 36),
  );

  Widget _stageRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget trailing,
    VoidCallback? onTap,
  }) {
    final p = paletteOf(context);
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: 24,
      horizontalTitleGap: 10,
      onTap: onTap,
      leading: Icon(icon, size: 18, color: p.muted),
      title: Text(
        title,
        style: TextStyle(
          color: p.text,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: p.muted, fontSize: 11.5),
      ),
      trailing: trailing,
    );
  }

  Widget _stageCard(AppState app) {
    final p = paletteOf(context);
    return KtSection(
      title: context.l10n.processingStages,
      icon: Icons.tune_outlined,
      children: [
        _stageRow(
          icon: Icons.graphic_eq,
          title: context.l10n.transcodeAndAsr,
          subtitle: context.l10n.transcodeDescription,
          trailing: Text(
            context.l10n.fixed,
            style: TextStyle(fontSize: 12, color: p.dim),
          ),
        ),
        Divider(height: 1, color: p.line),
        _stageRow(
          icon: Icons.auto_fix_high,
          title: context.l10n.correction,
          subtitle: context.l10n.correctionStageDescription,
          onTap: () => app.setStageFlag('correct', !app.enableCorrect),
          trailing: Switch(
            value: app.enableCorrect,
            activeTrackColor: p.accent,
            onChanged: (value) => app.setStageFlag('correct', value),
          ),
        ),
        Divider(height: 1, color: p.line),
        _stageRow(
          icon: Icons.translate,
          title: context.l10n.translation,
          subtitle: context.l10n.translationStageDescription,
          onTap: () => app.setStageFlag('translate', !app.enableTranslate),
          trailing: Switch(
            value: app.enableTranslate,
            activeTrackColor: p.accent,
            onChanged: (value) => app.setStageFlag('translate', value),
          ),
        ),
      ],
    );
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result != null && mounted) {
      widget.app.addFiles(result.paths.whereType<String>());
    }
  }

  Future<void> _pickAdditionalFiles() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: _additionalFileExtensions,
      allowMultiple: true,
    );
    if (result != null && mounted) {
      final existing = _additionalFiles.toSet();
      setState(() {
        _additionalFiles.addAll(
          result.paths.whereType<String>().where(existing.add),
        );
      });
    }
  }

  Widget _additionalContentCard() {
    final l10n = context.l10n;
    return KtSection(
      title: l10n.additionalContent,
      icon: Icons.description_outlined,
      action: TextButton.icon(
        onPressed: _pickAdditionalFiles,
        icon: const Icon(Icons.attach_file, size: 18),
        label: Text(l10n.addReferenceFiles),
        style: _textActionStyle,
      ),
      children: [
        KtField(
          controller: _additionalText,
          label: l10n.referenceText,
          hint: l10n.referenceTextHint,
          maxLines: 3,
        ),
        if (_additionalFiles.isNotEmpty)
          _fileList(
            _additionalFiles,
            icon: Icons.description_outlined,
            maxHeight: 150,
            remove: (file) => setState(() => _additionalFiles.remove(file)),
          ),
      ],
    );
  }

  Widget _fileList(
    List<String> files, {
    required IconData icon,
    required double maxHeight,
    required ValueChanged<String> remove,
  }) {
    final p = paletteOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ListView.builder(
        primary: false,
        shrinkWrap: true,
        itemCount: files.length,
        itemBuilder: (context, index) {
          final file = files[index];
          return ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            minLeadingWidth: 24,
            horizontalTitleGap: 10,
            leading: Icon(icon, color: p.dim, size: 17),
            title: Text(
              file.split(RegExp(r'[\\/]')).last,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.text, fontSize: 12.5),
            ),
            subtitle: Text(
              file,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.dim, fontSize: 11),
            ),
            trailing: IconButton(
              tooltip: context.l10n.removeFile,
              onPressed: () => remove(file),
              icon: Icon(Icons.close, size: 16, color: p.dim),
            ),
          );
        },
      ),
    );
  }

  Future<void> _dropFiles(DropDoneDetails detail) async {
    if (detail.files.isEmpty) return;
    setState(() => _pendingFileDrops++);
    final files = <String>[];
    var readFailed = false;
    try {
      for (final item in detail.files) {
        try {
          final type = await FileSystemEntity.type(item.path);
          if (type == FileSystemEntityType.file) {
            files.add(item.path);
            continue;
          }
          if (type != FileSystemEntityType.directory) {
            readFailed = true;
            continue;
          }
          final contents = Directory(item.path)
              .list(recursive: true, followLinks: false)
              .handleError((Object error) {
                if (error is! FileSystemException) throw error;
                readFailed = true;
              });
          final matches = <String>[];
          await for (final entry in contents) {
            if (entry is! File) continue;
            final extension = path.extension(entry.path).toLowerCase();
            if (_inputExtensions.contains(extension)) matches.add(entry.path);
          }
          files.addAll(matches..sort());
        } on FileSystemException {
          readFailed = true;
        }
      }
      if (!mounted) return;
      widget.app.addFiles(files);
      if (readFailed || files.isEmpty) {
        final l10n = context.l10n;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              readFailed ? l10n.dropFilesReadFailed : l10n.dropFilesNoMatches,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pendingFileDrops--);
    }
  }

  Widget _inputCard(AppState app) {
    final p = paletteOf(context);
    final scanning = _pendingFileDrops > 0;
    return KtSection(
      title: context.l10n.inputFiles,
      icon: Icons.library_music_outlined,
      action: TextButton.icon(
        onPressed: scanning || app.files.isEmpty ? null : app.clearFiles,
        icon: const Icon(Icons.playlist_remove_outlined, size: 18),
        label: Text(context.l10n.clearFileList),
        style: _textActionStyle,
      ),
      children: [
        Builder(
          builder: (context) {
            final card = Material(
              color: p.surface2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: p.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _pickFiles,
                child: Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 92),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Icon(
                        Icons.file_upload_outlined,
                        color: p.accent,
                        size: 24,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        scanning
                            ? context.l10n.dropFilesScanning
                            : app.files.isEmpty
                            ? context.l10n.dropFilesHint
                            : context.l10n.selectedFiles(app.files.length),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            );
            if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
              return DropTarget(onDragDone: _dropFiles, child: card);
            }
            return card;
          },
        ),
        if (app.files.isNotEmpty) ...[
          const SizedBox(height: 10),
          _fileList(
            app.files,
            icon: Icons.audio_file_outlined,
            maxHeight: 230,
            remove: app.removeFile,
          ),
        ],
      ],
    );
  }

  Widget _runControls(AppState app) {
    final p = paletteOf(context);
    final stopping = app.jobStatus == 'cancelling';
    final scanning = _pendingFileDrops > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (Platform.isWindows) ...[
          KtSelectField<CompletionAction>(
            label: context.l10n.completionActionLabel,
            value: app.completionAction,
            values: CompletionAction.values,
            labelOf: (action) => action.label(context.l10n),
            onChanged: app.setCompletionAction,
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: app.hasActiveJob ? p.red : p.accent,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(44),
              textStyle: const TextStyle(
                fontFamily: 'SarasaUI',
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: app.submittingJob
                ? null
                : app.hasActiveJob
                ? (stopping ? null : app.cancelJob)
                : (!scanning && app.engineOnline && app.files.isNotEmpty
                      ? () => app.startJob(
                          additionalText: _additionalText.text,
                          additionalFiles: _additionalFiles.toList(),
                        )
                      : null),
            icon: Icon(
              app.submittingJob
                  ? Icons.hourglass_empty
                  : app.hasActiveJob
                  ? Icons.stop_circle_outlined
                  : Icons.graphic_eq,
            ),
            label: Text(
              app.submittingJob
                  ? context.l10n.submitting
                  : app.hasActiveJob
                  ? (stopping
                        ? context.l10n.stopping
                        : context.l10n.stopWorkflow)
                  : context.l10n.startProcessing,
            ),
          ),
        ),
      ],
    );
  }

  Widget _workflowCard(AppState app) {
    final p = paletteOf(context);
    final color = switch (app.jobStatus) {
      'running' => p.accent,
      'completed' || 'done' => p.green,
      'failed' => p.red,
      'cancelled' || 'cancelling' => p.dim,
      _ => p.muted,
    };
    return KtSection(
      title: context.l10n.currentWorkflow,
      icon: Icons.timeline,
      action: app.jobStatus.isEmpty
          ? null
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                context.l10n.jobStatusLabel(app.jobDisplayStatus),
                style: TextStyle(
                  fontFamily: 'SarasaUI',
                  color: color,
                  fontSize: 10.5,
                ),
              ),
            ),
      children: [
        Text(
          app.engineMessage,
          style: TextStyle(
            color: p.text,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (app.jobId != null) ...[
          const SizedBox(height: 4),
          Text(
            app.jobSource == 'kikoeta'
                ? context.l10n.fromKikoeta
                : context.l10n.localTask,
            style: TextStyle(color: p.muted, fontSize: 12),
          ),
          const SizedBox(height: 4),
          SelectableText(
            app.jobId!,
            style: TextStyle(color: p.dim, fontSize: 12),
          ),
        ],
        if (app.jobFileFailures.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            context.l10n.failedFiles,
            style: TextStyle(
              color: p.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: ListView.builder(
              primary: false,
              shrinkWrap: true,
              itemCount: app.jobFileFailures.length,
              itemBuilder: (context, index) {
                final failure = app.jobFileFailures[index];
                return Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.help,
                    child: Tooltip(
                      message: failure.error.trim().isEmpty
                          ? context.l10n.failureReasonUnavailable
                          : failure.error,
                      preferBelow: false,
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Text(
                          failure.path.split(RegExp(r'[\\/]')).last,
                          style: TextStyle(color: p.text, fontSize: 12.5),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _logCard(AppState app) {
    final p = paletteOf(context);
    return KtSection(
      title: context.l10n.logs,
      icon: Icons.terminal,
      action: TextButton.icon(
        onPressed: app.logs.isEmpty ? null : () => _exportLogs(app),
        icon: const Icon(Icons.download_outlined, size: 16),
        label: Text(context.l10n.exportLogs),
        style: _textActionStyle,
      ),
      children: [
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 140, maxHeight: 280),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.surface2,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.line),
          ),
          child: app.logs.isEmpty
              ? Text(
                  context.l10n.noLogs,
                  style: TextStyle(color: p.dim, fontSize: 12, height: 1.65),
                )
              : ListView.builder(
                  controller: _logController,
                  primary: false,
                  itemCount: app.logs.length,
                  itemBuilder: (context, index) => Text(
                    app.logs[index],
                    style: TextStyle(fontSize: 12, color: p.text, height: 1.65),
                  ),
                ),
        ),
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: app.jobProgress,
          minHeight: 6,
          borderRadius: BorderRadius.circular(999),
          backgroundColor: p.surface3,
          color: p.accent,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        _scheduleLogScroll(app);
        return KtPage(
          title: context.l10n.tasks,
          // KtPage splits alternating children into columns on wide windows.
          children: [
            _inputCard(app),
            _stageCard(app),
            _additionalContentCard(),
            _workflowCard(app),
            _runControls(app),
            _logCard(app),
          ],
        );
      },
    );
  }
}
