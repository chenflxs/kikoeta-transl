import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app_state.dart';
import 'live_mobile_shell.dart';
import 'live_mobile_widgets.dart';

/// Full subtitle export & LLS auto-upload settings mirroring desktop `OutputPage`.
class LiveOutputSubpage extends StatefulWidget {
  const LiveOutputSubpage({super.key, required this.app});

  final AppState app;

  @override
  State<LiveOutputSubpage> createState() => _LiveOutputSubpageState();
}

class _LiveOutputSubpageState extends State<LiveOutputSubpage> {
  static const _allFormats = ['lrc', 'srt', 'vtt', 'ass'];

  late Set<String> _formats;
  late String _contentMode;
  late String _lrcBilingualStyle;
  late int _lrcPrecision;
  late bool _keepGtCache;
  late bool _llsSync;
  late String _llsAuthMode;

  late final TextEditingController _directory;
  late final TextEditingController _suffix;
  late final TextEditingController _llsUrl;
  late final TextEditingController _llsKey;
  late final TextEditingController _llsUsername;
  late final TextEditingController _llsPassword;
  bool _obscureLlsSecret = true;
  bool _pushingCache = false;
  String _pushStatus = '';

  @override
  void initState() {
    super.initState();
    final raw = widget.app.settings['output'];
    final output = raw is Map ? raw : const {};

    final parsedFormats = <String>{};
    if (output['formats'] is List) {
      for (final f in output['formats'] as List) {
        final fmt = '$f'.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
        if (_allFormats.contains(fmt)) parsedFormats.add(fmt);
      }
    }
    _formats = parsedFormats.isEmpty ? {'lrc'} : parsedFormats;
    final rawMode = '${output['content_mode'] ?? 'target'}';
    _contentMode = const {'target', 'bilingual', 'source_target'}
            .contains(rawMode)
        ? rawMode
        : 'target';
    _lrcBilingualStyle =
        '${output['lrc_bilingual_style'] ?? 'same_line'}' == 'dual_line'
        ? 'dual_line'
        : 'same_line';
    _lrcPrecision =
        (output['lrc_timestamp_precision'] == 2 ||
            output['lrc_timestamp_precision'] == '2')
        ? 2
        : 3;
    _keepGtCache = output['keep_gt_cache'] != false;
    _llsSync = output['lls_sync'] == true;
    _llsAuthMode = output['lls_auth_mode'] == 'basic' ? 'basic' : 'key';

    _directory = TextEditingController(text: '${output['directory'] ?? ''}');
    _suffix = TextEditingController(text: '${output['suffix'] ?? ''}');
    _llsUrl = TextEditingController(text: '${output['lls_url'] ?? ''}');
    _llsKey = TextEditingController(text: '${output['lls_key'] ?? ''}');
    _llsUsername = TextEditingController(
      text: '${output['lls_username'] ?? ''}',
    );
    _llsPassword = TextEditingController(
      text: '${output['lls_password'] ?? ''}',
    );
  }

  @override
  void dispose() {
    _directory.dispose();
    _suffix.dispose();
    _llsUrl.dispose();
    _llsKey.dispose();
    _llsUsername.dispose();
    _llsPassword.dispose();
    super.dispose();
  }

  Future<void> _pickOutputDir() async {
    try {
      final dir = await FilePicker.platform.getDirectoryPath(
        dialogTitle: '选择字幕输出目录',
      );
      if (!mounted || dir == null || dir.trim().isEmpty) return;
      _directory.text = dir;
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('选择目录失败：$error')),
      );
    }
  }

  Future<void> _save({bool showToast = true}) async {
    final orderedFormats = [
      for (final fmt in _allFormats)
        if (_formats.contains(fmt)) fmt,
    ];
    final dir = _directory.text.trim();
    final suffix = _suffix.text.trim();
    final url = _llsUrl.text.trim();
    final key = _llsKey.text.trim();
    final user = _llsUsername.text.trim();
    final pass = _llsPassword.text;

    await widget.app.updateSettings((next) {
      final output = next['output'] is Map
          ? Map<String, dynamic>.from(next['output'] as Map)
          : <String, dynamic>{};
      output['directory'] = dir;
      output['suffix'] = suffix;
      output['formats'] = orderedFormats;
      output['content_mode'] = _contentMode;
      output['bilingual'] = _contentMode != 'target';
      output['preset'] = '${_contentMode}_${orderedFormats.first}';
      output['lrc_bilingual_style'] = _lrcBilingualStyle;
      output['lrc_timestamp_precision'] = _lrcPrecision;
      output['keep_gt_cache'] = _keepGtCache;
      output['lls_sync'] = _llsSync;
      output['lls_url'] = url;
      output['lls_auth_mode'] = _llsAuthMode;
      output['lls_key'] = key;
      output['lls_username'] = user;
      output['lls_password'] = pass;
      next['output'] = output;
    });
    if (showToast && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存输出与 LLS 设置')),
      );
    }
  }

  Future<void> _pushCachedToLls() async {
    if (_pushingCache) return;
    setState(() {
      _pushingCache = true;
      _pushStatus = '正在扫描未同步缓存…';
    });
    try {
      await _save(showToast: false);
      final items = await widget.app.engine.llsCache();
      if (!mounted) return;
      if (items.isEmpty) {
        setState(() => _pushStatus = '暂无待补传的 LLS 缓存记录');
        return;
      }
      var success = 0;
      var failed = 0;
      for (final item in items) {
        final jobId = '${item['job_id'] ?? ''}';
        final files = item['files'];
        if (jobId.isEmpty || files is! List) continue;
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          if (f is Map && f['synced'] == true) continue;
          try {
            await widget.app.engine.pushLlsCachedFile(jobId, i);
            success++;
          } catch (_) {
            failed++;
          }
        }
      }
      if (!mounted) return;
      setState(
        () => _pushStatus = '补传完成：成功 $success 条${failed > 0 ? '，失败 $failed 条' : ''}',
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _pushStatus = '补传失败：$error');
    } finally {
      if (mounted) setState(() => _pushingCache = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = liveMobilePaletteOf(context);
    final showLrcBilingual =
        _formats.contains('lrc') && _contentMode != 'target';

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('输出与 LLS 上传'), backgroundColor: p.bg),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          const LiveGroupLabel(text: '字幕导出格式与排版'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              Text(
                '导出格式（可多选）',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final fmt in _allFormats)
                    FilterChip(
                      label: Text(fmt.toUpperCase()),
                      selected: _formats.contains(fmt),
                      onSelected: (_) {
                        setState(() {
                          if (_formats.contains(fmt)) {
                            if (_formats.length > 1) _formats.remove(fmt);
                          } else {
                            _formats.add(fmt);
                          }
                        });
                      },
                      selectedColor: p.accent.withValues(alpha: 0.2),
                      checkmarkColor: p.accent,
                      side: BorderSide(
                        color: _formats.contains(fmt) ? p.accent : p.border,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '内容模式',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'target', label: Text('仅译文')),
                  ButtonSegment(value: 'bilingual', label: Text('译文在上')),
                  ButtonSegment(value: 'source_target', label: Text('原文在上')),
                ],
                selected: {_contentMode},
                onSelectionChanged: (values) =>
                    setState(() => _contentMode = values.first),
              ),
              if (showLrcBilingual) ...[
                const SizedBox(height: 14),
                Text(
                  'LRC 双语排版',
                  style: TextStyle(
                    color: p.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'same_line', label: Text('同行拼接')),
                    ButtonSegment(value: 'dual_line', label: Text('同时间戳双行')),
                  ],
                  selected: {_lrcBilingualStyle},
                  onSelectionChanged: (values) =>
                      setState(() => _lrcBilingualStyle = values.first),
                ),
              ],
              const SizedBox(height: 14),
              Text(
                'LRC 时间戳精度',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 2, label: Text('百分秒 (.xx)')),
                  ButtonSegment(value: 3, label: Text('毫秒 (.xxx)')),
                ],
                selected: {_lrcPrecision},
                onSelectionChanged: (values) =>
                    setState(() => _lrcPrecision = values.first),
              ),
              const SizedBox(height: 14),
              LiveLabeledField(
                label: '自定义输出目录（留空使用应用默认目录）',
                controller: _directory,
                hint: '点击右侧图标选择文件夹',
                suffix: IconButton(
                  onPressed: _pickOutputDir,
                  icon: Icon(Icons.folder_open_rounded, color: p.accent),
                ),
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: '文件名后缀（可选）',
                controller: _suffix,
                hint: '例如：.zh',
              ),
              const SizedBox(height: 12),
              LiveSwitchRow(
                title: '保留 GalTransl 缓存',
                subtitle: '便于重试翻译或补传 LLS',
                value: _keepGtCache,
                onChanged: (v) => setState(() => _keepGtCache = v),
              ),
            ],
          ),

          const SizedBox(height: 16),
          const LiveGroupLabel(text: 'LLS 自动上传'),
          LiveConfigCard(
            padding: const EdgeInsets.all(14),
            children: [
              LiveSwitchRow(
                title: '完成后自动上传到 LLS',
                subtitle: '需要配置服务端地址与认证信息',
                value: _llsSync,
                onChanged: (v) => setState(() => _llsSync = v),
              ),
              const SizedBox(height: 12),
              LiveLabeledField(
                label: 'LLS 服务地址',
                controller: _llsUrl,
                hint: 'https://your-lls-server.example.com',
              ),
              const SizedBox(height: 12),
              Text(
                '认证方式',
                style: TextStyle(
                  color: p.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'key', label: Text('API Key')),
                  ButtonSegment(value: 'basic', label: Text('账号密码 (Basic)')),
                ],
                selected: {_llsAuthMode},
                onSelectionChanged: (values) =>
                    setState(() => _llsAuthMode = values.first),
              ),
              const SizedBox(height: 12),
              if (_llsAuthMode == 'key')
                LiveLabeledField(
                  label: 'LLS API Key',
                  controller: _llsKey,
                  obscureText: _obscureLlsSecret,
                  suffix: IconButton(
                    onPressed: () =>
                        setState(() => _obscureLlsSecret = !_obscureLlsSecret),
                    icon: Icon(
                      _obscureLlsSecret
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: p.dim,
                    ),
                  ),
                )
              else ...[
                LiveLabeledField(
                  label: '用户名',
                  controller: _llsUsername,
                  hint: 'admin',
                ),
                const SizedBox(height: 10),
                LiveLabeledField(
                  label: '密码',
                  controller: _llsPassword,
                  obscureText: _obscureLlsSecret,
                  suffix: IconButton(
                    onPressed: () =>
                        setState(() => _obscureLlsSecret = !_obscureLlsSecret),
                    icon: Icon(
                      _obscureLlsSecret
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: p.dim,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _pushingCache ? null : _pushCachedToLls,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: p.border),
                ),
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: Text(_pushingCache ? '补传中…' : '补传未同步缓存到 LLS'),
              ),
              if (_pushStatus.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _pushStatus,
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
              ],
            ],
          ),

          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('保存输出与 LLS 设置'),
          ),
        ],
      ),
    );
  }
}
