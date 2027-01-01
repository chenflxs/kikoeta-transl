const _presetFamilies = [
  'kanaria',
  'haas-ja-v1.0-dialogue',
  'haas-ja-v1.5',
  'haas',
  'qwen3',
  'moss',
];

String? asrPresetFamily(String name, {Object? basePreset}) {
  for (final family in _presetFamilies) {
    if (basePreset == family) return family;
  }
  for (final family in _presetFamilies) {
    if (name == family || name.startsWith('$family-自定义预设')) return family;
  }
  return null;
}

String? _modelFamily(String name) {
  final normalized = name.toLowerCase().replaceAll('_', '-');
  if (normalized.contains('kanaria')) {
    return 'kanaria';
  }
  if (normalized.contains('haas')) {
    if (normalized.endsWith('.gguf')) {
      return 'haas';
    }
    if (normalized.contains('dialogue')) {
      return 'haas-ja-v1.0-dialogue';
    }
    if (RegExp(r'v?1[.-]?5(?:[^0-9]|$)').hasMatch(normalized)) {
      return 'haas-ja-v1.5';
    }
    if (RegExp(r'v?1[.-]?0(?:[^0-9]|$)').hasMatch(normalized)) {
      return 'haas-ja-v1.0-dialogue';
    }
    return 'haas-ja-v1.5';
  }
  if (!normalized.endsWith('.gguf') ||
      normalized.contains('aligner') ||
      normalized.contains('alignment') ||
      normalized.contains('tts')) {
    return null;
  }
  if (RegExp(
    r'(?:^|-)moss-(?:transcribe-)?diarize(?:[-.]|$)',
  ).hasMatch(normalized)) {
    return 'moss';
  }
  if (RegExp(
    r'(?:^|-)qwen3-(?:asr(?:[-.]|$)|(?:1[.-]7|0[.-]6)b(?:[-.]|$))',
  ).hasMatch(normalized)) {
    return 'qwen3';
  }
  return null;
}

({String model, String backend})? selectAsrPresetModel({
  required String family,
  required Iterable<String> models,
  required String currentModel,
}) {
  final candidates = models
      .where((name) => _modelFamily(name) == family)
      .toList();
  if (candidates.isEmpty) return null;
  final currentName = currentModel
      .replaceAll('\\', '/')
      .split('/')
      .last
      .toLowerCase();
  int priority(String name) {
    final lower = name.toLowerCase();
    if (lower == currentName) return -1;
    if (family == 'qwen3') {
      return RegExp(r'1[._-]7b').hasMatch(lower) ? 0 : 1;
    }
    if (family == 'kanaria') {
      return lower.contains('q8') || lower.contains('int8') ? 0 : 1;
    }
    if (family == 'haas-ja-v1.0-dialogue' || family == 'haas-ja-v1.5') {
      if (lower.contains('int8') || lower.contains('tuned')) return 0;
      if (lower.contains('int4')) return 1;
      return 2;
    }
    if (family == 'haas') {
      if (RegExp(r'q8[_-]0').hasMatch(lower)) return 0;
      if (lower.contains('f16') || lower.contains('f32')) return 1;
      return 2;
    }
    // Prefer the Q8/F16 variants verified by Subtitle Edit for native timing.
    if (RegExp(r'q8[_-]0').hasMatch(lower)) return 0;
    if (lower.contains('f16') || lower.contains('f32')) return 1;
    return 2;
  }

  candidates.sort((a, b) {
    final order = priority(a).compareTo(priority(b));
    return order != 0 ? order : a.toLowerCase().compareTo(b.toLowerCase());
  });
  final model = candidates.first;
  final backend = switch (family) {
    'kanaria' => 'kanaria',
    'haas-ja-v1.0-dialogue' => 'haas-ja-v1.0-dialogue',
    'haas-ja-v1.5' => 'haas-ja-v1.5',
    'haas' => 'haas',
    'moss' => 'moss-diarize',
    _ => RegExp(r'1[._-]7b', caseSensitive: false).hasMatch(model)
        ? 'qwen3-1.7b'
        : 'qwen3',
  };
  return (model: model, backend: backend);
}
