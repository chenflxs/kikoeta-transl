import 'dart:convert';
import 'dart:io';

import 'package:kt_engine/kt_engine.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first != 'run' || args.length < 2) {
    stderr.writeln(
      '用法: dart run kt_engine run [--no-correct] [--no-translate] '
      '[--disable-thinking] <file1> [file2...]',
    );
    exitCode = 64;
    return;
  }

  var enableCorrect = true;
  var enableTranslate = true;
  var disableThinking = false;
  final files = <String>[];
  for (final arg in args.skip(1)) {
    switch (arg) {
      case '--correct':
        enableCorrect = true;
      case '--no-correct':
        enableCorrect = false;
      case '--no-translate':
        enableTranslate = false;
      case '--disable-thinking' || '--no-thinking':
        disableThinking = true;
      default:
        files.add(arg);
    }
  }
  if (files.isEmpty) {
    stderr.writeln('未指定输入文件');
    exitCode = 64;
    return;
  }

  final paths = EnginePaths.fromRepoRoot(Directory.current.path);
  await paths.ensureDirs();
  final store = SettingsStore(paths);
  var settings = store.load();
  if (disableThinking) {
    settings = settings.copyWith(
      correct: settings.correct.copyWith(enableThinking: false),
      translate: settings.translate.copyWith(enableThinking: false),
    );
  }
  final flags = StageFlags(
    enableCorrect: enableCorrect,
    enableTranslate: enableTranslate,
  );
  const encoder = JsonEncoder.withIndent('  ');
  for (final file in files) {
    final jobDir = Directory(
      p.join(paths.workDir, 'cli', p.basenameWithoutExtension(file)),
    )..createSync(recursive: true);
    final result = await processFile(
      path: file,
      settings: settings,
      flags: flags,
      jobDir: jobDir,
      paths: paths,
      emit: (event, [payload = const {}]) {
        stdout.writeln('$event $payload');
      },
    );
    stdout.writeln(encoder.convert(result.toMap()));
  }
}
