import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';
import 'paths.dart';

/// Optional hook for platforms that wrap API keys in OS secure storage
/// (Keystore / Keychain / DPAPI). Defaults to passthrough JSON storage.
abstract interface class SecretProtector {
  Map<String, dynamic> protect(
    Map<String, dynamic> data,
    List<List<String>> paths,
    Map<String, dynamic> stored,
  );

  Map<String, dynamic> unprotect(
    Map<String, dynamic> data,
    List<List<String>> paths,
  );
}

class PassthroughSecretProtector implements SecretProtector {
  const PassthroughSecretProtector();

  @override
  Map<String, dynamic> protect(
    Map<String, dynamic> data,
    List<List<String>> paths,
    Map<String, dynamic> stored,
  ) => data;

  @override
  Map<String, dynamic> unprotect(
    Map<String, dynamic> data,
    List<List<String>> paths,
  ) => data;
}

const List<List<String>> settingsSecretPaths = [
  ['correct', 'api_key'],
  ['translate', 'openai', 'api_key'],
  ['output', 'lls_key'],
  ['output', 'lls_password'],
  ['remote_password'],
];

const List<List<String>> checkpointSecretPaths = [
  ['correct', 'api_key'],
  ['translate', 'openai', 'api_key'],
  ['output', 'lls_key'],
  ['output', 'lls_password'],
  ['remote_password'],
];

const List<List<String>> checkpointLlsSecretPaths = [
  ['lls_key'],
  ['lls_password'],
];

class SettingsStore {
  SettingsStore(
    this.paths, {
    this.secretProtector = const PassthroughSecretProtector(),
  });

  final EnginePaths paths;
  final SecretProtector secretProtector;

  AppSettings load() {
    final file = paths.settingsFile;
    if (!file.existsSync()) return const AppSettings();
    try {
      final raw = jsonDecode(file.readAsStringSync());
      if (raw is! Map) return const AppSettings();
      final data = Map<String, dynamic>.from(raw);
      return AppSettings.fromMap(
        secretProtector.unprotect(data, settingsSecretPaths),
      );
    } catch (_) {
      return const AppSettings();
    }
  }

  Map<String, dynamic> _readStored() {
    final file = paths.settingsFile;
    if (!file.existsSync()) return const {};
    try {
      final raw = jsonDecode(file.readAsStringSync());
      return raw is Map ? Map<String, dynamic>.from(raw) : const {};
    } catch (_) {
      return const {};
    }
  }

  AppSettings save(AppSettings settings) {
    final file = paths.settingsFile;
    file.parent.createSync(recursive: true);
    final payload = secretProtector.protect(
      settings.toMap(),
      settingsSecretPaths,
      _readStored(),
    );
    const encoder = JsonEncoder.withIndent('  ');
    final temp = File(
      p.join(
        file.parent.path,
        '.${p.basename(file.path)}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      ),
    );
    try {
      temp.writeAsStringSync(encoder.convert(payload), flush: true);
      if (file.existsSync()) file.deleteSync();
      temp.renameSync(file.path);
    } finally {
      if (temp.existsSync()) {
        try {
          temp.deleteSync();
        } catch (_) {}
      }
    }
    return settings;
  }
}

AppSettings mergeSettings(AppSettings base, Map<String, dynamic>? override) {
  if (override == null || override.isEmpty) return base;
  final merged = _deepCloneMap(base.toMap());
  _deepUpdate(merged, override);
  final outOverride = override['output'];
  final mergedOut = merged['output'];
  if (outOverride is Map && mergedOut is Map<String, dynamic>) {
    if (outOverride.containsKey('preset')) {
      final normalized = normalizeOutputPreset(
        preset: '${outOverride['preset'] ?? ''}',
      );
      if (!outOverride.containsKey('formats')) {
        mergedOut['formats'] = [presetFormat(normalized)];
      }
      if (!outOverride.containsKey('content_mode') &&
          !outOverride.containsKey('bilingual')) {
        mergedOut['content_mode'] = presetContentMode(normalized);
      } else if (outOverride.containsKey('bilingual') &&
          !outOverride.containsKey('content_mode')) {
        mergedOut['content_mode'] = outOverride['bilingual'] == true
            ? 'bilingual'
            : 'target';
      }
    } else if (outOverride.containsKey('bilingual') &&
        !outOverride.containsKey('content_mode')) {
      mergedOut['content_mode'] = outOverride['bilingual'] == true
          ? 'bilingual'
          : 'target';
    }
  }
  return AppSettings.fromMap(merged);
}

Map<String, dynamic> _deepCloneMap(Map<dynamic, dynamic> input) {
  final out = <String, dynamic>{};
  for (final entry in input.entries) {
    final value = entry.value;
    if (value is Map) {
      out['${entry.key}'] = _deepCloneMap(value);
    } else if (value is List) {
      out['${entry.key}'] = [
        for (final item in value) item is Map ? _deepCloneMap(item) : item,
      ];
    } else {
      out['${entry.key}'] = value;
    }
  }
  return out;
}

void _deepUpdate(Map<String, dynamic> target, Map<dynamic, dynamic> extra) {
  for (final entry in extra.entries) {
    final key = '${entry.key}';
    final value = entry.value;
    final existing = target[key];
    if (value is Map && existing is Map<String, dynamic>) {
      _deepUpdate(existing, value);
    } else if (value is Map) {
      target[key] = _deepCloneMap(value);
    } else {
      target[key] = value;
    }
  }
}
