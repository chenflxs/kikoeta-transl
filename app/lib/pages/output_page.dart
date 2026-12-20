import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../app_state.dart';
import '../settings_draft.dart';
import '../widgets.dart';

const _outputFormats = ['lrc', 'srt', 'vtt', 'ass'];
const _contentModes = ['target', 'bilingual', 'source_target'];
const _lrcBilingualStyles = ['same_line', 'dual_line'];
const _lrcPrecisions = [3, 2];

class OutputPage extends StatefulWidget {
  final AppState app;
  const OutputPage({super.key, required this.app});

  @override
  State<OutputPage> createState() => _OutputPageState();
}

class _OutputPageState extends State<OutputPage> {
  late final TextEditingController directory;
  late final TextEditingController llsUrl;
  late final TextEditingController llsUsername;
  late final TextEditingController llsPassword;
  late final TextEditingController llsKey;
  late Set<String> formats;
  late String contentMode;
  late String lrcBilingualStyle;
  late int lrcTimestampPrecision;
  late bool llsSync;
  late String llsAuthMode;
  late String _savedDraft;
  late final VoidCallback _unregisterPageSaver;
  bool _settingsSynced = false;
  bool _pushingCache = false;
  String Function() _cachePushMessage = () => '';
  String get _cachePushStatus => _cachePushMessage();
  List<String> _cachePushErrors = [];

  @override
  void initState() {
    super.initState();
    final output = (widget.app.settings['output'] as Map?) ?? {};
    directory = TextEditingController(text: '${output['directory'] ?? ''}');
    formats = _formatsOf(output);
    contentMode = _contentModeOf(output);
    lrcBilingualStyle = _lrcBilingualStyleOf(output);
    lrcTimestampPrecision = _lrcPrecisionOf(output);
    llsSync = output['lls_sync'] == true;
    llsAuthMode = output['lls_auth_mode'] == 'basic' ? 'basic' : 'key';
    llsUrl = TextEditingController(text: '${output['lls_url'] ?? ''}');
    llsUsername = TextEditingController(
      text: '${output['lls_username'] ?? ''}',
    );
    llsPassword = TextEditingController(
      text: '${output['lls_password'] ?? ''}',
    );
    llsKey = TextEditingController(text: '${output['lls_key'] ?? ''}');
    _savedDraft = _draft();
    _settingsSynced = widget.app.settings.isNotEmpty;
    _unregisterPageSaver = widget.app.registerPageSaver(
      5,
      () => _save(auto: true),
    );
    widget.app.addListener(_syncSettings);
  }

  List<String> _orderedFormats(Iterable<String> selected) => [
    for (final fmt in _outputFormats)
      if (selected.contains(fmt)) fmt,
  ];

  Map<String, dynamic> _draftValues() => {
    'directory': directory.text,
    'formats': _orderedFormats(formats).join(','),
    'content_mode': contentMode,
    'lrc_bilingual_style': lrcBilingualStyle,
    'lrc_timestamp_precision': lrcTimestampPrecision,
    'lls_sync': llsSync,
    'lls_auth_mode': llsAuthMode,
    'lls_url': llsUrl.text,
    'lls_username': llsUsername.text,
    'lls_password': llsPassword.text,
    'lls_key': llsKey.text,
  };

  String _draft() => jsonEncode(_draftValues());

  void _syncSettings() {
    if (!mounted || _settingsSynced || widget.app.settings.isEmpty) return;
    _settingsSynced = true;
    final output = (widget.app.settings['output'] as Map?) ?? {};
    final merged = mergeLoadedSettingsDraft(_savedDraft, _draftValues(), {
      'directory': '${output['directory'] ?? ''}',
      'formats': _orderedFormats(_formatsOf(output)).join(','),
      'content_mode': _contentModeOf(output),
      'lrc_bilingual_style': _lrcBilingualStyleOf(output),
      'lrc_timestamp_precision': _lrcPrecisionOf(output),
      'lls_sync': output['lls_sync'] == true,
      'lls_auth_mode': output['lls_auth_mode'] == 'basic' ? 'basic' : 'key',
      'lls_url': '${output['lls_url'] ?? ''}',
      'lls_username': '${output['lls_username'] ?? ''}',
      'lls_password': '${output['lls_password'] ?? ''}',
      'lls_key': '${output['lls_key'] ?? ''}',
    });
    directory.text = merged.values['directory'] as String;
    llsUrl.text = merged.values['lls_url'] as String;
    llsUsername.text = merged.values['lls_username'] as String;
    llsPassword.text = merged.values['lls_password'] as String;
    llsKey.text = merged.values['lls_key'] as String;
    final rawFormats = (merged.values['formats'] as String).split(',');
    final nextFormats = {
      for (final item in rawFormats)
        if (_outputFormats.contains(item)) item,
    };
    setState(() {
      formats = nextFormats.isEmpty ? {'lrc'} : nextFormats;
      contentMode = merged.values['content_mode'] as String;
      lrcBilingualStyle = merged.values['lrc_bilingual_style'] as String;
      lrcTimestampPrecision = merged.values['lrc_timestamp_precision'] as int;
      llsSync = merged.values['lls_sync'] as bool;
      llsAuthMode = merged.values['lls_auth_mode'] as String;
    });
    _savedDraft = merged.baseline;
  }

  @override
  void dispose() {
    _unregisterPageSaver();
    widget.app.removeListener(_syncSettings);
    directory.dispose();
    llsUrl.dispose();
    llsUsername.dispose();
    llsPassword.dispose();
    llsKey.dispose();
    super.dispose();
  }

  Set<String> _formatsOf(Map output) {
    final parsed = <String>{};
    final rawFormats = output['formats'];
    if (rawFormats is List) {
      for (final item in rawFormats) {
        final fmt = item.toString().trim().toLowerCase().replaceFirst(
          RegExp(r'^\.+'),
          '',
        );
        if (_outputFormats.contains(fmt)) parsed.add(fmt);
      }
    }
    if (parsed.isNotEmpty) return parsed;
    final rawPreset = '${output['preset'] ?? ''}'.trim().toLowerCase();
    for (final fmt in _outputFormats) {
      if (rawPreset == fmt || rawPreset.endsWith('_$fmt')) {
        return {fmt};
      }
    }
    return {'lrc'};
  }

  String _contentModeOf(Map output) {
    final rawMode = '${output['content_mode'] ?? ''}'
        .trim()
        .toLowerCase()
        .replaceAll('-', '_');
    if (_contentModes.contains(rawMode)) return rawMode;
    final rawPreset = '${output['preset'] ?? ''}'
        .trim()
        .toLowerCase()
        .replaceAll('-', '_');
    if (rawPreset.startsWith('source_target_') ||
        rawPreset.startsWith('sourcetarget')) {
      return 'source_target';
    }
    if (rawPreset.startsWith('bilingual_') ||
        rawPreset.startsWith('bilingual')) {
      return 'bilingual';
    }
    if (rawPreset.startsWith('target_') || rawPreset.startsWith('target')) {
      return 'target';
    }
    return output['bilingual'] == true ? 'bilingual' : 'target';
  }

  String _lrcBilingualStyleOf(Map output) {
    final raw = '${output['lrc_bilingual_style'] ?? ''}'
        .trim()
        .toLowerCase()
        .replaceAll('-', '_');
    return raw == 'dual_line' ? 'dual_line' : 'same_line';
  }

  int _lrcPrecisionOf(Map output) {
    final raw = output['lrc_timestamp_precision'];
    if (raw == 2 || raw == '2') return 2;
    return 3;
  }

  String _contentModeLabel(String mode) {
    final l10n = context.l10n;
    final (label, description) = switch (mode) {
      'target' => (l10n.contentModeTarget, l10n.contentModeTargetDescription),
      'bilingual' => (
        l10n.contentModeBilingual,
        l10n.translationFirstDescription,
      ),
      'source_target' => (
        l10n.contentModeSourceTarget,
        l10n.sourceFirstDescription,
      ),
      _ => (mode, ''),
    };
    return description.isEmpty ? label : '$label  ·  $description';
  }

  String _lrcPrecisionLabel(int precision) {
    final l10n = context.l10n;
    final (label, description) = precision == 2
        ? (l10n.lrcPrecisionCs, l10n.lrcPrecisionCsDescription)
        : (l10n.lrcPrecisionMs, l10n.lrcPrecisionMsDescription);
    return '$label  ·  $description';
  }

  String _lrcBilingualStyleLabel(String style) {
    final l10n = context.l10n;
    final (label, description) = style == 'dual_line'
        ? (l10n.lrcBilingualDualLine, l10n.lrcBilingualDualLineDescription)
        : (l10n.lrcBilingualSameLine, l10n.lrcBilingualSameLineDescription);
    return '$label  ·  $description';
  }

  void _toggleFormat(String fmt) {
    if (formats.contains(fmt)) {
      if (formats.length <= 1) return;
      setState(() => formats = {...formats}..remove(fmt));
    } else {
      setState(() => formats = {...formats, fmt});
    }
  }

  Future<void> _save({bool auto = false}) async {
    final draft = _draft();
    if (auto && draft == _savedDraft) return;
    final outputDirectory = directory.text.trim();
    final orderedFormats = _orderedFormats(formats);
    final selectedFormats = orderedFormats.isEmpty ? ['lrc'] : orderedFormats;
    final mode = _contentModes.contains(contentMode) ? contentMode : 'target';
    final bilingual = mode != 'target';
    final outputPreset = '${mode}_${selectedFormats.first}';
    final lrcStyle = lrcBilingualStyle;
    final lrcPrecision = lrcTimestampPrecision;
    final sync = llsSync;
    final authMode = llsAuthMode;
    final url = llsUrl.text.trim();
    final username = llsUsername.text.trim();
    final password = llsPassword.text;
    final key = llsKey.text.trim();
    await widget.app.updateSettings((next) {
      next['output'] = {
        ...(next['output'] as Map? ?? {}),
        'directory': outputDirectory,
        'preset': outputPreset,
        'formats': selectedFormats,
        'content_mode': mode,
        'bilingual': bilingual,
        'lrc_bilingual_style': lrcStyle,
        'lrc_timestamp_precision': lrcPrecision,
        'lls_sync': sync,
        'lls_url': url,
        'lls_auth_mode': authMode,
        'lls_username': username,
        'lls_password': password,
        'lls_key': key,
      };
    });
    _savedDraft = draft;
    if (!auto && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(appL10n.outputSettingsSaved)));
    }
  }

  Future<void> _pushCache() async {
    if (_pushingCache) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _pushingCache = true;
      _cachePushMessage = () => appL10n.readingLyricsCache;
      _cachePushErrors = [];
    });
    var uploaded = 0;
    final errors = <String>[];
    try {
      await _save(auto: true);
      final entries = await widget.app.engine.llsCache();
      final total = entries.fold<int>(
        0,
        (count, entry) => count + (entry['files'] as List).length,
      );
      var processed = 0;
      // Upload older results first so the latest cached translation wins.
      for (final entry in entries.reversed) {
        final files = entry['files'] as List;
        for (var index = 0; index < files.length; index++) {
          if (!mounted) return;
          final file = files[index] as Map;
          final current = processed + 1;
          final label = '${entry['work_id']} / ${file['track_path']}';
          setState(
            () =>
                _cachePushMessage = () =>
                    appL10n.pushingCacheProgress(current, total, label),
          );
          try {
            await widget.app.engine.pushLlsCachedFile(
              entry['job_id'] as String,
              index,
            );
            uploaded++;
          } catch (e) {
            errors.add('$label：$e');
          }
          processed++;
        }
      }
      if (!mounted) return;
      setState(() {
        _cachePushMessage = () => total == 0
            ? appL10n.noLyricsCacheToPush
            : appL10n.cachePushCompleted(uploaded, errors.length);
        _cachePushErrors = errors;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cachePushMessage = () => appL10n.cachePushFailed(e));
    } finally {
      if (mounted) setState(() => _pushingCache = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (formats.isEmpty) {
      formats = {'lrc'};
    }
    if (!_contentModes.contains(contentMode)) {
      contentMode = 'target';
    }
    if (!_lrcBilingualStyles.contains(lrcBilingualStyle)) {
      lrcBilingualStyle = 'same_line';
    }
    if (!_lrcPrecisions.contains(lrcTimestampPrecision)) {
      lrcTimestampPrecision = 3;
    }
    final p = paletteOf(context);
    return KtPage(
      title: context.l10n.output,
      footer: Align(
        alignment: Alignment.centerRight,
        child: FilledButton.icon(
          onPressed: () => _save(),
          icon: const Icon(Icons.save_outlined, size: 18),
          label: Text(context.l10n.save),
        ),
      ),
      children: [
        KtSection(
          title: context.l10n.files,
          icon: Icons.folder_outlined,
          children: [
            KtField(
              controller: directory,
              label: context.l10n.outputDirectory,
              hint: context.l10n.outputDirectoryHint,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final dir = await FilePicker.platform.getDirectoryPath();
                    if (dir != null) setState(() => directory.text = dir);
                  },
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: Text(context.l10n.chooseDirectory),
                ),
                TextButton(
                  onPressed: () => setState(() => directory.text = ''),
                  child: Text(context.l10n.useSourceDirectory),
                ),
              ],
            ),
          ],
        ),
        KtSection(
          title: context.l10n.format,
          icon: Icons.subtitles_outlined,
          children: [
            Text(
              context.l10n.outputFormats,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.text,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final fmt in _outputFormats)
                  FilterChip(
                    label: Text(fmt.toUpperCase()),
                    selected: formats.contains(fmt),
                    onSelected: (_) => _toggleFormat(fmt),
                    showCheckmark: true,
                    checkmarkColor: p.accent,
                    selectedColor: p.accent.withValues(alpha: 0.14),
                    backgroundColor: p.surface2,
                    side: BorderSide(
                      color: formats.contains(fmt) ? p.accent : p.line,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    labelStyle: TextStyle(
                      fontFamily: 'SarasaUI',
                      fontSize: 12.5,
                      fontWeight: formats.contains(fmt)
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: formats.contains(fmt) ? p.accent : p.text,
                    ),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.outputFormatsHint,
              style: TextStyle(fontSize: 12, color: p.muted, height: 1.4),
            ),
            const SizedBox(height: 10),
            KtSelectField<String>(
              label: context.l10n.outputContentMode,
              value: contentMode,
              values: _contentModes,
              labelOf: _contentModeLabel,
              onChanged: (value) => setState(() => contentMode = value),
            ),
            if (formats.contains('lrc')) ...[
              KtSelectField<int>(
                label: context.l10n.lrcTimestampPrecision,
                value: lrcTimestampPrecision,
                values: _lrcPrecisions,
                labelOf: _lrcPrecisionLabel,
                onChanged: (value) =>
                    setState(() => lrcTimestampPrecision = value),
              ),
              if (contentMode != 'target')
                KtSelectField<String>(
                  label: context.l10n.lrcBilingualStyle,
                  value: lrcBilingualStyle,
                  values: _lrcBilingualStyles,
                  labelOf: _lrcBilingualStyleLabel,
                  onChanged: (value) =>
                      setState(() => lrcBilingualStyle = value),
                ),
            ],
          ],
        ),
        KtSection(
          title: 'Kikoeta-LLS',
          icon: Icons.cloud_upload_outlined,
          children: [
            KtSwitchRow(
              icon: Icons.cloud_upload_outlined,
              title: context.l10n.llsSyncTitle,
              sub: context.l10n.llsSyncDescription,
              value: llsSync,
              onChanged: (value) => setState(() => llsSync = value),
              showDivider: false,
            ),
            const SizedBox(height: 6),
            ExcludeFocus(
              excluding: _pushingCache,
              child: AbsorbPointer(
                absorbing: _pushingCache,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    KtField(
                      controller: llsUrl,
                      label: context.l10n.llsUrl,
                      hint: context.l10n.llsUrlHint,
                    ),
                    KtSelectField<String>(
                      label: context.l10n.uploadAuthentication,
                      value: llsAuthMode,
                      values: const ['key', 'basic'],
                      labelOf: (value) => value == 'key'
                          ? context.l10n.twelveCharacterKey
                          : context.l10n.separateCredentials,
                      onChanged: (value) => setState(() => llsAuthMode = value),
                    ),
                    if (llsAuthMode == 'key')
                      KtField(
                        controller: llsKey,
                        label: context.l10n.uploadKey,
                        hint: context.l10n.uploadKeyHint,
                        obscure: true,
                      )
                    else ...[
                      KtField(
                        controller: llsUsername,
                        label: context.l10n.uploadUsername,
                      ),
                      KtField(
                        controller: llsPassword,
                        label: context.l10n.uploadPassword,
                        obscure: true,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
        KtSection(
          title: context.l10n.lyricsCache,
          icon: Icons.cached_outlined,
          children: [
            Text(
              context.l10n.lyricsCacheDescription,
              style: TextStyle(fontSize: 12, color: p.muted, height: 1.4),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _pushingCache ? null : _pushCache,
              icon: const Icon(Icons.cloud_upload_outlined, size: 18),
              label: Text(
                _pushingCache
                    ? context.l10n.pushingCache
                    : context.l10n.pushCacheToLls,
              ),
            ),
            if (_pushingCache) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                minHeight: 6,
                borderRadius: BorderRadius.circular(999),
              ),
            ],
            if (_cachePushStatus.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _cachePushStatus,
                style: TextStyle(fontSize: 12, color: p.text, height: 1.4),
              ),
            ],
            if (_cachePushErrors.isNotEmpty)
              Material(
                type: MaterialType.transparency,
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    context.l10n.viewFailureDetails,
                    style: TextStyle(
                      fontSize: 13,
                      color: p.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  children: [
                    for (final error in _cachePushErrors)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: SelectableText(
                          error,
                          style: TextStyle(
                            fontSize: 12,
                            color: p.muted,
                            height: 1.65,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
