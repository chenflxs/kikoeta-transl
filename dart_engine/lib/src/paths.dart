import 'dart:io';

import 'package:path/path.dart' as p;

/// Subtitle extensions recognized by the pipeline.
const Set<String> subtitleExts = {'.srt', '.lrc', '.vtt', '.ass', '.ssa'};

/// Media extensions recognized by the pipeline.
const Set<String> mediaExts = {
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
};

/// Injectable filesystem layout for the Dart engine so desktop, mobile, and
/// tests can each store settings, work artifacts, caches, models, and dicts in
/// their appropriate locations.
class EnginePaths {
  EnginePaths({
    required this.rootDir,
    String? dataDir,
    String? workDir,
    String? cacheDir,
    String? modelsDir,
    String? dictsDir,
    String? outputDir,
  }) : dataDir = dataDir ?? p.join(rootDir, 'data'),
       workDir = workDir ?? p.join(rootDir, 'work'),
       cacheDir = cacheDir ?? p.join(dataDir ?? p.join(rootDir, 'data'), 'kikoeta_cache'),
       modelsDir = modelsDir ?? p.join(rootDir, 'models'),
       dictsDir = dictsDir ?? p.join(rootDir, 'dicts'),
       outputDir = outputDir ?? p.join(rootDir, 'output');

  factory EnginePaths.fromRepoRoot(String repoRoot) {
    final engineDir = p.join(repoRoot, 'engine');
    return EnginePaths(
      rootDir: repoRoot,
      dataDir: p.join(engineDir, 'data'),
      workDir: p.join(engineDir, 'work'),
      cacheDir: p.join(engineDir, 'data', 'kikoeta_cache'),
      modelsDir: p.join(repoRoot, 'bin', 'sherpa-onnx'),
      dictsDir: p.join(engineDir, 'GalTransl', 'Dict'),
      outputDir: p.join(repoRoot, 'output'),
    );
  }

  final String rootDir;
  final String dataDir;
  final String workDir;
  final String cacheDir;
  final String modelsDir;
  final String dictsDir;
  final String outputDir;

  File get settingsFile => File(p.join(dataDir, 'settings.json'));
  File get kikoetaCacheIndexFile => File(p.join(cacheDir, 'index.json'));

  Directory get dataDirectory => Directory(dataDir);
  Directory get workDirectory => Directory(workDir);
  Directory get cacheDirectory => Directory(cacheDir);
  Directory get modelsDirectory => Directory(modelsDir);
  Directory get dictsDirectory => Directory(dictsDir);
  Directory get outputDirectory => Directory(outputDir);

  Future<void> ensureDirs() async {
    for (final dir in [dataDirectory, workDirectory, cacheDirectory, modelsDirectory]) {
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
    }
  }
}

/// Remove a file or directory quietly, matching `kt/cleanup.py`.
void removePathQuietly(String targetPath) {
  if (targetPath.isEmpty) return;
  try {
    final type = FileSystemEntity.typeSync(targetPath, followLinks: false);
    if (type == FileSystemEntityType.file || type == FileSystemEntityType.link) {
      File(targetPath).deleteSync();
    } else if (type == FileSystemEntityType.directory) {
      Directory(targetPath).deleteSync(recursive: true);
    }
  } catch (_) {}
}

/// Remove multiple intermediate paths quietly.
void cleanupIntermediates(Iterable<String> paths) {
  for (final item in paths) {
    if (item.isNotEmpty) removePathQuietly(item);
  }
}
