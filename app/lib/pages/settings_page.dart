import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../l10n/strings.dart';
import '../app_state.dart';
import '../l10n/app_language.dart';
import '../services/theme_reveal.dart';
import '../settings_draft.dart';
import '../widgets.dart';
import '../widgets/crispasr_update.dart';
import '../widgets/tool_updates.dart';

class SettingsPage extends StatefulWidget {
  final AppState app;
  const SettingsPage({super.key, required this.app});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _repositoryUrl = 'https://github.com/chenflxs/kikoeta-transl';
  late final TextEditingController ffmpeg;
  late final TextEditingController crispasr;
  late final TextEditingController sherpaOnnx;
  late final TextEditingController proxy;
  late final TextEditingController remoteUsername;
  late final TextEditingController remotePassword;
  String? _themeSelection;
  late bool remoteAccess;
  bool _settingsSynced = false;
  late String _savedDraft;
  late final VoidCallback _unregisterPageSaver;
  Future<void>? _saving;

  @override
  void initState() {
    super.initState();
    final s = widget.app.settings;
    ffmpeg = TextEditingController(text: '${s['ffmpeg_path'] ?? ''}');
    crispasr = TextEditingController(text: '${s['crispasr_dir'] ?? ''}');
    sherpaOnnx = TextEditingController(text: '${s['sherpa_onnx_dir'] ?? ''}');
    proxy = TextEditingController(text: '${s['proxy'] ?? ''}');
    remoteUsername = TextEditingController(
      text: '${s['remote_username'] ?? 'admin'}',
    );
    remotePassword = TextEditingController(
      text: '${s['remote_password'] ?? 'kikoeta'}',
    );
    remoteAccess = s['remote_access'] == true;
    _savedDraft = _draft();
    _settingsSynced = s.isNotEmpty;
    _unregisterPageSaver = widget.app.registerPageSaver(
      6,
      () => _save(auto: true),
    );
    widget.app.addListener(_syncSettings);
  }

  Map<String, dynamic> _draftValues() => {
    'ffmpeg_path': ffmpeg.text,
    'crispasr_dir': crispasr.text,
    'sherpa_onnx_dir': sherpaOnnx.text,
    'proxy': proxy.text,
    'remote_username': remoteUsername.text,
    'remote_password': remotePassword.text,
    'remote_access': remoteAccess,
  };

  String _draft() => jsonEncode(_draftValues());

  void _syncSettings() {
    if (!mounted || _settingsSynced || widget.app.settings.isEmpty) return;
    _settingsSynced = true;
    final settings = widget.app.settings;
    final merged = mergeLoadedSettingsDraft(_savedDraft, _draftValues(), {
      'ffmpeg_path': '${settings['ffmpeg_path'] ?? ''}',
      'crispasr_dir': '${settings['crispasr_dir'] ?? ''}',
      'sherpa_onnx_dir': '${settings['sherpa_onnx_dir'] ?? ''}',
      'proxy': '${settings['proxy'] ?? ''}',
      'remote_username': '${settings['remote_username'] ?? 'admin'}',
      'remote_password': '${settings['remote_password'] ?? 'kikoeta'}',
      'remote_access': settings['remote_access'] == true,
    });
    ffmpeg.text = merged.values['ffmpeg_path'] as String;
    crispasr.text = merged.values['crispasr_dir'] as String;
    sherpaOnnx.text = merged.values['sherpa_onnx_dir'] as String;
    proxy.text = merged.values['proxy'] as String;
    remoteUsername.text = merged.values['remote_username'] as String;
    remotePassword.text = merged.values['remote_password'] as String;
    setState(() => remoteAccess = merged.values['remote_access'] as bool);
    _savedDraft = merged.baseline;
  }

  @override
  void dispose() {
    _unregisterPageSaver();
    widget.app.removeListener(_syncSettings);
    ffmpeg.dispose();
    crispasr.dispose();
    sherpaOnnx.dispose();
    proxy.dispose();
    remoteUsername.dispose();
    remotePassword.dispose();
    super.dispose();
  }

  Future<String> _persistPaths() async {
    final ffmpegPath = ffmpeg.text.trim();
    final crispasrPath = crispasr.text.trim();
    final sherpaOnnxPath = sherpaOnnx.text.trim();
    final proxyUrl = proxy.text.trim();
    final selectedTheme = themeMode;
    final allowRemote = remoteAccess;
    final username = remoteUsername.text.trim();
    final password = remotePassword.text;
    await widget.app.updateSettings((next) {
      next['ffmpeg_path'] = ffmpegPath;
      next['crispasr_dir'] = crispasrPath;
      next['sherpa_onnx_dir'] = sherpaOnnxPath;
      next['proxy'] = proxyUrl;
      next['theme'] = selectedTheme;
      next['remote_access'] = allowRemote;
      next['remote_username'] = username;
      next['remote_password'] = password;
    });
    final savedPassword = widget.app.settings['remote_password'] as String;
    if (mounted && remotePassword.text == password) {
      remotePassword.text = savedPassword;
    }
    return savedPassword;
  }

  String get themeMode {
    final value =
        _themeSelection ?? widget.app.settings['theme']?.toString() ?? 'system';
    return const ['system', 'light', 'dark'].contains(value) ? value : 'system';
  }

  Future<void> _changeTheme(String value) async {
    setState(() => _themeSelection = value);
    // 主题切换统一走圆形揭示动画：设置页从窗口中心扩散
    ThemeReveal.instance.fromCenter(value);
    await widget.app.updateSettings((next) => next['theme'] = value);
  }

  Future<void> _changeLanguage(String value) async {
    try {
      await widget.app.setUiLanguage(value);
      if (mounted) setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(appL10n.saveFailed(error))));
    }
  }

  Future<void> _save({bool auto = false}) async {
    final running = _saving;
    if (running != null) {
      await running;
      if (auto) return _save(auto: true);
      return;
    }
    final pending = _saveNow(auto: auto);
    _saving = pending;
    try {
      await pending;
    } finally {
      if (identical(_saving, pending)) _saving = null;
    }
  }

  Future<void> _saveNow({required bool auto}) async {
    final draft = _draftValues();
    if (auto && jsonEncode(draft) == _savedDraft) return;
    if (!_validRemoteCredentials(showMessage: !auto)) {
      if (auto) throw StateError(appL10n.invalidRemoteCredentials);
      return;
    }
    final previousRemoteAccess = widget.app.settings['remote_access'] == true;
    draft['remote_password'] = await _persistPaths();
    await widget.app.reload();
    if (previousRemoteAccess != draft['remote_access']) {
      await widget.app.restartEngine();
      if (!widget.app.engineOnline) {
        throw StateError(appL10n.remoteRestartFailed);
      }
    }
    _savedDraft = jsonEncode(draft);
    if (!auto && mounted) {
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(appL10n.settingsSaved)));
    }
  }

  bool _validRemoteCredentials({bool showMessage = true}) {
    final username = remoteUsername.text.trim();
    if (username.isEmpty || remotePassword.text.isEmpty) {
      if (showMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(appL10n.remoteCredentialsRequired)),
        );
      }
      return false;
    }
    if (username.contains(':')) {
      if (showMessage) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(appL10n.remoteUsernameColon)));
      }
      return false;
    }
    return true;
  }

  Future<void> _resetRemoteCredentials() async {
    await widget.app.updateSettings((next) {
      next['remote_username'] = 'admin';
      next['remote_password'] = 'kikoeta';
    });
    if (!mounted) return;
    remoteUsername.text = widget.app.settings['remote_username'] as String;
    remotePassword.text = widget.app.settings['remote_password'] as String;
    setState(() {});
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(appL10n.remoteCredentialsReset)));
  }

  bool _checkingUpdate = false;

  Future<void> _openRepository() async {
    await _openUrl(_repositoryUrl);
  }

  Future<void> _openUrl(String url) async {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已复制链接：$url')),
        );
      }
      return;
    }
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [url]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [url]);
    } else {
      await Process.start('xdg-open', [url]);
    }
  }

  Future<({String tag, String url})> _fetchLatestRelease() async {
    const headers = {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'Kikoeta-Transl',
    };
    final apiResponse = await http
        .get(
          Uri.parse(
            'https://api.github.com/repos/chenflxs/kikoeta-transl/releases/latest',
          ),
          headers: headers,
        )
        .timeout(const Duration(seconds: 15));
    if (apiResponse.statusCode == 200) {
      final release = jsonDecode(apiResponse.body) as Map<String, dynamic>;
      final tag = (release['tag_name'] as String?)?.trim();
      final url = (release['html_url'] as String?)?.trim();
      if (tag == null || tag.isEmpty) {
        throw FormatException(appL10n.releaseMissingVersion);
      }
      return (
        tag: tag,
        url: url?.isNotEmpty == true ? url! : '$_repositoryUrl/releases',
      );
    }

    if (apiResponse.statusCode != 403) {
      throw HttpException(appL10n.githubStatus(apiResponse.statusCode));
    }

    // The unauthenticated REST API is rate limited. The public Atom feed is
    // served by github.com and does not consume that API quota.
    final feedResponse = await http
        .get(
          Uri.parse('$_repositoryUrl/releases.atom'),
          headers: const {'User-Agent': 'Kikoeta-Transl'},
        )
        .timeout(const Duration(seconds: 15));
    if (feedResponse.statusCode != 200) {
      throw HttpException(appL10n.releaseFeedStatus(feedResponse.statusCode));
    }
    final entry = RegExp(
      r'<entry\b[^>]*>([\s\S]*?)</entry>',
      caseSensitive: false,
    ).firstMatch(feedResponse.body)?.group(1);
    if (entry == null) throw FormatException(appL10n.releaseFeedEmpty);
    final rawTag = RegExp(
      r'<title\b[^>]*>([\s\S]*?)</title>',
      caseSensitive: false,
    ).firstMatch(entry)?.group(1);
    final tag = rawTag?.replaceAll(RegExp(r'<[^>]*>'), '').trim();
    final rawUrl = RegExp(
      r'<link\b[^>]*href="([^"]+)"[^>]*/?>',
      caseSensitive: false,
    ).firstMatch(entry)?.group(1);
    if (tag == null || tag.isEmpty) {
      throw FormatException(appL10n.releaseFeedMissingVersion);
    }
    return (
      tag: _decodeXml(tag),
      url: rawUrl == null ? '$_repositoryUrl/releases' : _decodeXml(rawUrl),
    );
  }

  String _decodeXml(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    String message;
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;
      final release = await _fetchLatestRelease();
      final tag = release.tag;
      final url = release.url;
      final latest = tag.replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
      final currentParts = currentVersion.split('.').map(int.parse).toList();
      final latestParts = latest.split('.').map(int.tryParse).toList();
      var comparison = 0;
      for (var i = 0; i < 3; i++) {
        final current = i < currentParts.length ? currentParts[i] : 0;
        final newer = i < latestParts.length ? latestParts[i] : null;
        if (newer == null) throw FormatException(appL10n.invalidVersion);
        if (newer != current) {
          comparison = newer.compareTo(current);
          break;
        }
      }
      if (comparison > 0) {
        message = appL10n.updateAvailable(tag, currentVersion);
        await _openUrl(url);
      } else {
        message = appL10n.alreadyLatest(currentVersion);
      }
    } catch (error) {
      message = appL10n.updateCheckFailed(error);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return KtPage(
      title: context.l10n.settings,
      footer: Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: 180,
          child: FilledButton.icon(
            onPressed: () => _save(),
            icon: const Icon(Icons.save_outlined, size: 18),
            label: Text(context.l10n.save),
          ),
        ),
      ),
      children: [
        KtSection(
          title: context.l10n.tools,
          icon: Icons.handyman_outlined,
          children: [
            FfmpegUpdateRow(
              app: widget.app,
              prepare: () => _save(auto: true),
              showDivider: true,
            ),
            CrispAsrUpdateRow(
              app: widget.app,
              prepare: () => _save(auto: true),
            ),
            Divider(height: 1, color: p.line),
            SherpaUpdateRow(
              app: widget.app,
              prepare: () => _save(auto: true),
              showDivider: false,
            ),
          ],
        ),
        KtSection(
          title: context.l10n.paths,
          icon: Icons.folder_open_outlined,
          children: [
            KtField(controller: ffmpeg, label: context.l10n.ffmpegPath),
            KtField(
              controller: crispasr,
              label: context.l10n.crispAsrDirectory,
            ),
            KtField(
              controller: sherpaOnnx,
              label: 'sherpa-onnx 目录',
              hint: 'bin/sherpa-onnx',
            ),
            KtField(
              controller: proxy,
              label: context.l10n.httpProxy,
              hint: 'http://127.0.0.1:7890',
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    TextButton(
                      onPressed: () async {
                        final dir = await FilePicker.platform.getDirectoryPath();
                        if (dir != null) setState(() => crispasr.text = dir);
                      },
                      child: Text(context.l10n.chooseCrispAsrDirectory),
                    ),
                    TextButton(
                      onPressed: () async {
                        final dir = await FilePicker.platform.getDirectoryPath();
                        if (dir != null) setState(() => sherpaOnnx.text = dir);
                      },
                      child: const Text('选择 sherpa-onnx 目录'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        KtSection(
          title: context.l10n.interfaceAndService,
          icon: Icons.palette_outlined,
          children: [
            KtSelectField<String>(
              label: context.l10n.uiLanguage,
              value: widget.app.languageNotifier.value,
              values: AppLanguage.selectablePreferences,
              labelOf: (value) => switch (value) {
                AppLanguage.simplifiedChinese => '简体中文',
                AppLanguage.traditionalChinese => '繁體中文',
                AppLanguage.english => 'English (beta)',
                AppLanguage.japanese => '日本語 (beta)',
                AppLanguage.russian => 'Русский (beta)',
                _ => context.l10n.followSystem,
              },
              onChanged: _changeLanguage,
            ),
            KtRow(
              // 图标随当前主题模式变化，和 kikoeta 的设置页一致
              icon: switch (themeMode) {
                'light' => Icons.light_mode_outlined,
                'dark' => Icons.dark_mode_outlined,
                _ => Icons.brightness_auto_outlined,
              },
              title: context.l10n.theme,
              // Constrain translated labels within the existing settings row.
              trailing: Flexible(
                flex: 4,
                child: SegmentedButton<String>(
                  expandedInsets: EdgeInsets.zero,
                  segments: [
                    ButtonSegment(
                      value: 'system',
                      label: Text(context.l10n.followSystem),
                    ),
                    ButtonSegment(
                      value: 'light',
                      label: Text(context.l10n.lightTheme),
                    ),
                    ButtonSegment(
                      value: 'dark',
                      label: Text(context.l10n.darkTheme),
                    ),
                  ],
                  selected: {themeMode},
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? p.accent.withValues(alpha: .12)
                          : p.surface2,
                    ),
                    foregroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? p.accent
                          : p.muted,
                    ),
                    // 选中段加一圈同色细边：浅色调下 12% 底色对比很弱，
                    // 只靠底色不容易一眼看出当前选的是哪一段
                    side: WidgetStateProperty.resolveWith(
                      (states) => BorderSide(
                        color: states.contains(WidgetState.selected)
                            ? p.accent.withValues(alpha: .6)
                            : p.line,
                        width: 1,
                      ),
                    ),
                    // 视觉高度收窄到与设置页其它内联控件齐平
                    minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
                    textStyle: const WidgetStatePropertyAll(
                      TextStyle(
                        fontFamily: 'SarasaUI',
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 10),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  onSelectionChanged: (selection) =>
                      _changeTheme(selection.first),
                ),
              ),
            ),
            KtSwitchRow(
              icon: Icons.lan_outlined,
              title: context.l10n.allowRemoteAccess,
              sub: remoteAccess
                  ? context.l10n.remoteListenAll
                  : context.l10n.remoteListenLocal,
              value: remoteAccess,
              onChanged: (value) => setState(() => remoteAccess = value),
              showDivider: false,
            ),
          ],
        ),
        KtSection(
          title: context.l10n.remoteAuthentication,
          icon: Icons.lock_outline,
          children: [
            KtField(controller: remoteUsername, label: context.l10n.username),
            KtField(
              controller: remotePassword,
              label: context.l10n.password,
              obscure: true,
              suffixIcon: IconButton(
                tooltip: MaterialLocalizations.of(context).copyButtonLabel,
                icon: const Icon(Icons.copy_outlined, size: 18),
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: remotePassword.text)),
              ),
            ),
            KtRow(
              icon: Icons.restore,
              title: context.l10n.resetRemoteCredentials,
              trailing: TextButton(
                onPressed: _resetRemoteCredentials,
                child: Text(context.l10n.reset),
              ),
              showDivider: false,
            ),
          ],
        ),
        KtSection(
          title: context.l10n.about,
          icon: Icons.info_outline,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: _openRepository,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(context.l10n.repository),
                ),
                OutlinedButton.icon(
                  onPressed: _checkingUpdate ? null : _checkForUpdate,
                  icon: _checkingUpdate
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.system_update_alt),
                  label: Text(
                    _checkingUpdate
                        ? context.l10n.checkingUpdate
                        : context.l10n.checkForUpdates,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
