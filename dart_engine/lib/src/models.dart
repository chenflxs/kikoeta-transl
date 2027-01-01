const List<String> outputFormats = ['lrc', 'srt', 'vtt', 'ass'];
const List<String> outputContentModes = [
  'target',
  'bilingual',
  'source_target',
];
const List<String> lrcBilingualStyles = ['same_line', 'dual_line'];
const List<int> lrcTimestampPrecisions = [2, 3];

const List<String> outputPresets = [
  'target_lrc',
  'target_srt',
  'target_vtt',
  'target_ass',
  'bilingual_lrc',
  'bilingual_srt',
  'bilingual_vtt',
  'bilingual_ass',
  'source_target_lrc',
  'source_target_srt',
  'source_target_vtt',
  'source_target_ass',
];

const Set<String> _supportedUiLanguages = {
  'system',
  'zh-CN',
  'zh-TW',
  'en',
  'ja',
  'ru',
};

const List<String> defaultSherpaBackends = [
  'kanaria',
  'haas-ja-v1.0-dialogue',
  'haas-ja-v1.5',
];

class Cue {
  Cue({
    required this.start,
    required this.end,
    required this.message,
    String srcMessage = '',
  }) : srcMessage = srcMessage.isNotEmpty ? srcMessage : message;

  double start;
  double end;
  String message;
  String srcMessage;

  Cue copyWith({
    double? start,
    double? end,
    String? message,
    String? srcMessage,
  }) => Cue(
    start: start ?? this.start,
    end: end ?? this.end,
    message: message ?? this.message,
    srcMessage: srcMessage ?? this.srcMessage,
  );

  Map<String, dynamic> toGtItem() => <String, dynamic>{
    'start': start,
    'end': end,
    'message': message,
    'src_message': srcMessage.isNotEmpty ? srcMessage : message,
  };

  factory Cue.fromMap(Map<dynamic, dynamic> item) {
    final message = '${item['message'] ?? ''}';
    final rawSrc = item['src_message'] ?? item['org_message'] ?? message;
    final src = '$rawSrc';
    final start = _toDouble(item['start'], 0.0);
    final end = _toDouble(item['end'], start);
    return Cue(
      start: start,
      end: end,
      message: message,
      srcMessage: src.isNotEmpty ? src : message,
    );
  }
}

List<Map<String, dynamic>> cuesToGtJson(List<Cue> cues) => [
  for (final cue in cues) cue.toGtItem(),
];

List<Cue> cuesFromGtJson(List<Map<String, dynamic>> items, List<Cue> fallback) {
  final out = <Cue>[];
  for (var index = 0; index < items.length; index++) {
    final cue = Cue.fromMap(items[index]);
    if (index < fallback.length) {
      if (cue.start == 0 && cue.end == 0) {
        cue.start = fallback[index].start;
        cue.end = fallback[index].end;
      }
      if (cue.srcMessage.isEmpty) {
        cue.srcMessage = fallback[index].srcMessage.isNotEmpty
            ? fallback[index].srcMessage
            : fallback[index].message;
      }
    }
    out.add(cue);
  }
  return out;
}

class StageFlags {
  const StageFlags({
    this.enableCorrect = true,
    this.enableTranslate = true,
  });

  final bool enableCorrect;
  final bool enableTranslate;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'enable_correct': enableCorrect,
    'enable_translate': enableTranslate,
  };

  factory StageFlags.fromMap(Map<dynamic, dynamic>? raw) => StageFlags(
    enableCorrect: raw == null ? true : _asBool(raw['enable_correct'], true),
    enableTranslate: raw == null
        ? true
        : _asBool(raw['enable_translate'], true),
  );
}

class AsrSettings {
  const AsrSettings({
    this.model = '',
    this.aligner = '',
    this.backend = 'kanaria',
    this.language = 'ja',
    this.prompt = '',
    this.extraArgs = '',
    this.threads = 4,
    this.processors = 1,
    this.offsetT = 0,
    this.offsetN = 0,
    this.duration = 0,
    this.maxContext = -1,
    this.maxLen = 0,
    this.hotwords = '',
    this.splitOnWord = false,
    this.bestOf = 5,
    this.beamSize = 'greedy',
    this.audioCtx = 0,
    this.wordThold = 0.01,
    this.entropyThold = 2.4,
    this.logprobThold = -1.0,
    this.noSpeechThold = 0.6,
    this.sensitivity = 'balanced',
    this.seed = 0,
    this.temperatureInc = 0.2,
    this.noFallback = false,
    this.noPunctuation = false,
    this.puncModel = '',
    this.truecaseModel = '',
    this.flushAfter = 1,
    this.chunkSeconds = 30,
    this.chunkOverlap = 3.0,
    this.noGpu = false,
    this.device = 0,
    this.gpuBackend = 'auto',
    this.flashAttn = true,
    this.enableVad = true,
    this.vadMaxSpeechDurationS = 30.0,
    this.vadMinSilenceDurationMs = 500,
    this.vadMinSpeechDurationMs = 200,
    this.vadSpeechPadMs = 200,
    this.realAudioPadPreMs = -1,
    this.realAudioPadPostMs = -1,
    this.edgePadMs = -1,
    this.edgeFadeMs = -1,
    this.peakNormalize = -1.0,
    this.decodingMethod = 'greedy_search',
    this.maxActivePaths = 4,
    this.blankPenalty = 0.0,
    this.maxNewTokens = 512,
    this.maxNewTokensDefaultVersion = 2,
    this.frequencyPenalty = 0.0,
    this.repetitionPenalty = 1.0,
    this.conditionOnPreviousText = true,
    this.temperature = 0.0,
    this.splitOnPunct = true,
    this.vadModel = 'silero',
    this.vadModelPath = '',
    this.vadThreshold = 0.30,
    this.forceAligner = false,
  });

  final String model;
  final String aligner;
  final String backend;
  final String language;
  final String prompt;
  final String extraArgs;
  final int threads;
  final int processors;
  final int offsetT;
  final int offsetN;
  final int duration;
  final int maxContext;
  final int maxLen;
  final String hotwords;
  final bool splitOnWord;
  final int bestOf;
  final String beamSize;
  final int audioCtx;
  final double wordThold;
  final double entropyThold;
  final double logprobThold;
  final double noSpeechThold;
  final String sensitivity;
  final int seed;
  final double temperatureInc;
  final bool noFallback;
  final bool noPunctuation;
  final String puncModel;
  final String truecaseModel;
  final int flushAfter;
  final int chunkSeconds;
  final double chunkOverlap;
  final bool noGpu;
  final int device;
  final String gpuBackend;
  final bool flashAttn;
  final bool enableVad;
  final double vadMaxSpeechDurationS;
  final int vadMinSilenceDurationMs;
  final int vadMinSpeechDurationMs;
  final int vadSpeechPadMs;
  final int realAudioPadPreMs;
  final int realAudioPadPostMs;
  final int edgePadMs;
  final int edgeFadeMs;
  final double peakNormalize;
  final String decodingMethod;
  final int maxActivePaths;
  final double blankPenalty;
  final int maxNewTokens;
  final int maxNewTokensDefaultVersion;
  final double frequencyPenalty;
  final double repetitionPenalty;
  final bool conditionOnPreviousText;
  final double temperature;
  final bool splitOnPunct;
  final String vadModel;
  final String vadModelPath;
  final double vadThreshold;
  final bool forceAligner;

  AsrSettings copyWith({
    String? model,
    String? backend,
    String? vadModel,
    String? vadModelPath,
    int? threads,
    bool? enableVad,
    bool? splitOnPunct,
    double? vadMaxSpeechDurationS,
    int? vadMinSilenceDurationMs,
    int? vadMinSpeechDurationMs,
    int? realAudioPadPreMs,
    int? realAudioPadPostMs,
    int? edgePadMs,
    int? edgeFadeMs,
    double? peakNormalize,
    String? decodingMethod,
    int? maxActivePaths,
    double? blankPenalty,
    double? vadThreshold,
    int? chunkSeconds,
  }) => AsrSettings(
    model: model ?? this.model,
    aligner: aligner,
    backend: backend ?? this.backend,
    language: language,
    prompt: prompt,
    extraArgs: extraArgs,
    threads: threads ?? this.threads,
    processors: processors,
    offsetT: offsetT,
    offsetN: offsetN,
    duration: duration,
    maxContext: maxContext,
    maxLen: maxLen,
    hotwords: hotwords,
    splitOnWord: splitOnWord,
    bestOf: bestOf,
    beamSize: beamSize,
    audioCtx: audioCtx,
    wordThold: wordThold,
    entropyThold: entropyThold,
    logprobThold: logprobThold,
    noSpeechThold: noSpeechThold,
    sensitivity: sensitivity,
    seed: seed,
    temperatureInc: temperatureInc,
    noFallback: noFallback,
    noPunctuation: noPunctuation,
    puncModel: puncModel,
    truecaseModel: truecaseModel,
    flushAfter: flushAfter,
    chunkSeconds: chunkSeconds ?? this.chunkSeconds,
    chunkOverlap: chunkOverlap,
    noGpu: noGpu,
    device: device,
    gpuBackend: gpuBackend,
    flashAttn: flashAttn,
    enableVad: enableVad ?? this.enableVad,
    vadMaxSpeechDurationS: vadMaxSpeechDurationS ?? this.vadMaxSpeechDurationS,
    vadMinSilenceDurationMs:
        vadMinSilenceDurationMs ?? this.vadMinSilenceDurationMs,
    vadMinSpeechDurationMs:
        vadMinSpeechDurationMs ?? this.vadMinSpeechDurationMs,
    vadSpeechPadMs: vadSpeechPadMs,
    realAudioPadPreMs: realAudioPadPreMs ?? this.realAudioPadPreMs,
    realAudioPadPostMs: realAudioPadPostMs ?? this.realAudioPadPostMs,
    edgePadMs: edgePadMs ?? this.edgePadMs,
    edgeFadeMs: edgeFadeMs ?? this.edgeFadeMs,
    peakNormalize: peakNormalize ?? this.peakNormalize,
    decodingMethod: decodingMethod ?? this.decodingMethod,
    maxActivePaths: maxActivePaths ?? this.maxActivePaths,
    blankPenalty: blankPenalty ?? this.blankPenalty,
    maxNewTokens: maxNewTokens,
    maxNewTokensDefaultVersion: maxNewTokensDefaultVersion,
    frequencyPenalty: frequencyPenalty,
    repetitionPenalty: repetitionPenalty,
    conditionOnPreviousText: conditionOnPreviousText,
    temperature: temperature,
    splitOnPunct: splitOnPunct ?? this.splitOnPunct,
    vadModel: vadModel ?? this.vadModel,
    vadModelPath: vadModelPath ?? this.vadModelPath,
    vadThreshold: vadThreshold ?? this.vadThreshold,
    forceAligner: forceAligner,
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    'model': model,
    'aligner': aligner,
    'backend': backend,
    'language': language,
    'prompt': prompt,
    'extra_args': extraArgs,
    'threads': threads,
    'processors': processors,
    'offset_t': offsetT,
    'offset_n': offsetN,
    'duration': duration,
    'max_context': maxContext,
    'max_len': maxLen,
    'hotwords': hotwords,
    'split_on_word': splitOnWord,
    'best_of': bestOf,
    'beam_size': beamSize,
    'audio_ctx': audioCtx,
    'word_thold': wordThold,
    'entropy_thold': entropyThold,
    'logprob_thold': logprobThold,
    'no_speech_thold': noSpeechThold,
    'sensitivity': sensitivity,
    'seed': seed,
    'temperature_inc': temperatureInc,
    'no_fallback': noFallback,
    'no_punctuation': noPunctuation,
    'punc_model': puncModel,
    'truecase_model': truecaseModel,
    'flush_after': flushAfter,
    'chunk_seconds': chunkSeconds,
    'chunk_overlap': chunkOverlap,
    'no_gpu': noGpu,
    'device': device,
    'gpu_backend': gpuBackend,
    'flash_attn': flashAttn,
    'enable_vad': enableVad,
    'vad_max_speech_duration_s': vadMaxSpeechDurationS,
    'vad_min_silence_duration_ms': vadMinSilenceDurationMs,
    'vad_min_speech_duration_ms': vadMinSpeechDurationMs,
    'vad_speech_pad_ms': vadSpeechPadMs,
    'real_audio_pad_pre_ms': realAudioPadPreMs,
    'real_audio_pad_post_ms': realAudioPadPostMs,
    'edge_pad_ms': edgePadMs,
    'edge_fade_ms': edgeFadeMs,
    'peak_normalize': peakNormalize,
    'decoding_method': decodingMethod,
    'max_active_paths': maxActivePaths,
    'blank_penalty': blankPenalty,
    'max_new_tokens': maxNewTokens,
    'max_new_tokens_default_version': maxNewTokensDefaultVersion,
    'frequency_penalty': frequencyPenalty,
    'repetition_penalty': repetitionPenalty,
    'condition_on_previous_text': conditionOnPreviousText,
    'temperature': temperature,
    'split_on_punct': splitOnPunct,
    'vad_model': vadModel,
    'vad_model_path': vadModelPath,
    'vad_threshold': vadThreshold,
    'force_aligner': forceAligner,
  };

  factory AsrSettings.fromMap(Map<dynamic, dynamic> asr, String sourceLang) {
    final legacyTokenDefault =
        _asInt(asr['max_new_tokens_default_version'], 1) < 2;
    var maxNewTokens = _asInt(asr['max_new_tokens'], 512);
    if (legacyTokenDefault && maxNewTokens == 224) {
      maxNewTokens = 512;
    }
    var extraArgs = _asString(asr['extra_args']);
    if (legacyTokenDefault) {
      extraArgs = extraArgs.replaceAllMapped(
        RegExp(r'(?<!\S)((?:--max-new-tokens|-n)(?:\s+|=))224(?=\s|$)'),
        (m) => '${m.group(1)}512',
      );
    }
    final rawBackend = _asString(asr['backend']);
    final rawLang = _asString(asr['language']);
    final rawVadModel = _asString(asr['vad_model']);
    return AsrSettings(
      model: _asString(asr['model']),
      aligner: _asString(asr['aligner']),
      backend: rawBackend.isNotEmpty ? rawBackend : 'kanaria',
      language: rawLang.isNotEmpty
          ? rawLang
          : (sourceLang.isNotEmpty ? sourceLang : 'ja'),
      prompt: _asString(asr['prompt']),
      extraArgs: extraArgs,
      threads: _asInt(asr['threads'], 4),
      processors: _asInt(asr['processors'], 1),
      offsetT: _asInt(asr['offset_t'], 0),
      offsetN: _asInt(asr['offset_n'], 0),
      duration: _asInt(asr['duration'], 0),
      maxContext: _asInt(asr['max_context'], -1),
      maxLen: _asInt(asr['max_len'], 0),
      hotwords: _asString(asr['hotwords']),
      splitOnWord: _asBool(asr['split_on_word'], false),
      bestOf: _asInt(asr['best_of'], 5),
      beamSize: _asStringOr(asr['beam_size'], 'greedy'),
      audioCtx: _asInt(asr['audio_ctx'], 0),
      wordThold: _asDouble(asr['word_thold'], 0.01),
      entropyThold: _asDouble(asr['entropy_thold'], 2.4),
      logprobThold: _asDouble(asr['logprob_thold'], -1.0),
      noSpeechThold: _asDouble(asr['no_speech_thold'], 0.6),
      sensitivity: _asStringOr(asr['sensitivity'], 'balanced'),
      seed: _asInt(asr['seed'], 0),
      temperatureInc: _asDouble(asr['temperature_inc'], 0.2),
      noFallback: _asBool(asr['no_fallback'], false),
      noPunctuation: _asBool(asr['no_punctuation'], false),
      puncModel: _asString(asr['punc_model']),
      truecaseModel: _asString(asr['truecase_model']),
      flushAfter: _asInt(asr['flush_after'], 1),
      chunkSeconds: _asInt(asr['chunk_seconds'], 30),
      chunkOverlap: _asDouble(asr['chunk_overlap'], 3.0),
      noGpu: _asBool(asr['no_gpu'], false),
      device: _asInt(asr['device'], 0),
      gpuBackend: _asStringOr(asr['gpu_backend'], 'auto'),
      flashAttn: _asBool(asr['flash_attn'], true),
      enableVad: _asBool(asr['enable_vad'], true),
      vadMaxSpeechDurationS: _asDouble(asr['vad_max_speech_duration_s'], 30.0),
      vadMinSilenceDurationMs: _asInt(asr['vad_min_silence_duration_ms'], 500),
      vadMinSpeechDurationMs: _asInt(asr['vad_min_speech_duration_ms'], 200),
      vadSpeechPadMs: _asInt(asr['vad_speech_pad_ms'], 200),
      realAudioPadPreMs: _asInt(asr['real_audio_pad_pre_ms'], -1),
      realAudioPadPostMs: _asInt(asr['real_audio_pad_post_ms'], -1),
      edgePadMs: _asInt(asr['edge_pad_ms'], -1),
      edgeFadeMs: _asInt(asr['edge_fade_ms'], -1),
      peakNormalize: _asDouble(asr['peak_normalize'], -1.0),
      decodingMethod: _asStringOr(asr['decoding_method'], 'greedy_search'),
      maxActivePaths: _asInt(asr['max_active_paths'], 4),
      blankPenalty: _asDouble(asr['blank_penalty'], 0.0),
      maxNewTokens: maxNewTokens,
      maxNewTokensDefaultVersion: 2,
      frequencyPenalty: _asDouble(asr['frequency_penalty'], 0.0),
      repetitionPenalty: _asDouble(asr['repetition_penalty'], 1.0),
      conditionOnPreviousText: _asBool(
        asr['condition_on_previous_text'],
        true,
      ),
      temperature: _asDouble(asr['temperature'], 0.0),
      splitOnPunct: _asBool(asr['split_on_punct'], true),
      vadModel: rawVadModel.isNotEmpty ? rawVadModel : 'silero',
      vadModelPath: _asString(asr['vad_model_path']),
      vadThreshold: _asDouble(asr['vad_threshold'], 0.30),
      forceAligner: _asBool(asr['force_aligner'], false),
    );
  }
}

class ModelEndpoint {
  const ModelEndpoint({
    this.baseUrl = '',
    this.model = '',
    this.apiKey = '',
  });

  final String baseUrl;
  final String model;
  final String apiKey;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'base_url': baseUrl,
    'model': model,
    'api_key': apiKey,
  };

  factory ModelEndpoint.fromMap(Map<dynamic, dynamic>? raw) => ModelEndpoint(
    baseUrl: _asString(raw?['base_url']),
    model: _asString(raw?['model']),
    apiKey: _asString(raw?['api_key']),
  );
}

class CorrectionSettings {
  const CorrectionSettings({
    this.provider = 'online',
    this.baseUrl = '',
    this.model = '',
    this.apiKey = '',
    this.prompt = '',
    this.temperature = 0.2,
    this.maxTokens = 4096,
    this.enableThinking = false,
  });

  final String provider;
  final String baseUrl;
  final String model;
  final String apiKey;
  final String prompt;
  final double temperature;
  final int maxTokens;
  final bool? enableThinking;

  CorrectionSettings copyWith({
    String? provider,
    String? baseUrl,
    String? model,
    String? apiKey,
    String? prompt,
    double? temperature,
    int? maxTokens,
    bool? enableThinking,
    bool clearEnableThinking = false,
  }) => CorrectionSettings(
    provider: provider ?? this.provider,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    prompt: prompt ?? this.prompt,
    temperature: temperature ?? this.temperature,
    maxTokens: maxTokens ?? this.maxTokens,
    enableThinking: clearEnableThinking
        ? null
        : (enableThinking ?? this.enableThinking),
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    'provider': provider,
    'base_url': baseUrl,
    'model': model,
    'api_key': apiKey,
    'prompt': prompt,
    'temperature': temperature,
    'max_tokens': maxTokens,
    'enable_thinking': enableThinking,
  };

  factory CorrectionSettings.fromMap(Map<dynamic, dynamic> raw) =>
      CorrectionSettings(
        provider: _normalizeProvider(raw['provider']),
        baseUrl: _asString(raw['base_url']),
        model: _asString(raw['model']),
        apiKey: _asString(raw['api_key']),
        prompt: _asString(raw['prompt']),
        temperature: _asDouble(raw['temperature'], 0.2),
        maxTokens: _positiveInt(raw['max_tokens'], 4096),
        enableThinking: raw.containsKey('enable_thinking')
            ? _optionalBool(raw['enable_thinking'])
            : false,
      );
}

class TranslateSettings {
  const TranslateSettings({
    this.provider = 'online',
    this.translator = 'ForGal-json',
    this.openai = const ModelEndpoint(),
    this.sakuraEndpoint = 'http://127.0.0.1:8080',
    this.sakuraModel = '',
    this.promptMode = 'append',
    this.prompt = '',
    this.contextNum = 10,
    this.batchSize = 10,
    this.tokenLimit = 1024,
    this.enableThinking,
    this.indexCompat = false,
  });

  final String provider;
  final String translator;
  final ModelEndpoint openai;
  final String sakuraEndpoint;
  final String sakuraModel;
  final String promptMode;
  final String prompt;
  final int contextNum;
  final int batchSize;
  final int tokenLimit;
  final bool? enableThinking;
  final bool indexCompat;

  TranslateSettings copyWith({
    String? provider,
    String? translator,
    ModelEndpoint? openai,
    String? sakuraEndpoint,
    String? sakuraModel,
    String? promptMode,
    String? prompt,
    int? contextNum,
    int? batchSize,
    int? tokenLimit,
    bool? enableThinking,
    bool clearEnableThinking = false,
    bool? indexCompat,
  }) => TranslateSettings(
    provider: provider ?? this.provider,
    translator: translator ?? this.translator,
    openai: openai ?? this.openai,
    sakuraEndpoint: sakuraEndpoint ?? this.sakuraEndpoint,
    sakuraModel: sakuraModel ?? this.sakuraModel,
    promptMode: promptMode ?? this.promptMode,
    prompt: prompt ?? this.prompt,
    contextNum: contextNum ?? this.contextNum,
    batchSize: batchSize ?? this.batchSize,
    tokenLimit: tokenLimit ?? this.tokenLimit,
    enableThinking: clearEnableThinking
        ? null
        : (enableThinking ?? this.enableThinking),
    indexCompat: indexCompat ?? this.indexCompat,
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    'provider': provider,
    'translator': translator,
    'openai': openai.toMap(),
    'sakura_endpoint': sakuraEndpoint,
    'sakura_model': sakuraModel,
    'prompt_mode': promptMode,
    'prompt': prompt,
    'context_num': contextNum,
    'batch_size': batchSize,
    'token_limit': tokenLimit,
    'enable_thinking': enableThinking,
    'index_compat': indexCompat,
  };

  factory TranslateSettings.fromMap(Map<dynamic, dynamic> raw) {
    final openaiRaw = raw['openai'];
    return TranslateSettings(
      provider: _normalizeProvider(raw['provider']),
      translator: _asStringOr(raw['translator'], 'ForGal-json'),
      openai: ModelEndpoint.fromMap(openaiRaw is Map ? openaiRaw : null),
      sakuraEndpoint: _asStringOr(
        raw['sakura_endpoint'],
        'http://127.0.0.1:8080',
      ),
      sakuraModel: _asString(raw['sakura_model']),
      promptMode: _normalizePromptMode(raw['prompt_mode']),
      prompt: _asString(raw['prompt']),
      contextNum: _asInt(raw['context_num'], 10),
      batchSize: _asInt(raw['batch_size'], 10),
      tokenLimit: _asInt(raw['token_limit'], 1024),
      enableThinking: _optionalBool(raw['enable_thinking']),
      indexCompat: _optionalBool(raw['index_compat']) == true,
    );
  }
}

class OutputSettings {
  const OutputSettings({
    this.directory = '',
    this.preset = 'target_lrc',
    this.formats = const ['lrc'],
    this.contentMode = 'target',
    this.bilingual = false,
    this.lrcBilingualStyle = 'same_line',
    this.lrcTimestampPrecision = 3,
    this.keepGtCache = true,
    this.suffix = '',
    this.llsSync = false,
    this.llsUrl = '',
    this.llsAuthMode = 'key',
    this.llsUsername = '',
    this.llsPassword = '',
    this.llsKey = '',
  });

  final String directory;
  final String preset;
  final List<String> formats;
  final String contentMode;
  final bool bilingual;
  final String lrcBilingualStyle;
  final int lrcTimestampPrecision;
  final bool keepGtCache;
  final String suffix;
  final bool llsSync;
  final String llsUrl;
  final String llsAuthMode;
  final String llsUsername;
  final String llsPassword;
  final String llsKey;

  OutputSettings copyWith({
    String? directory,
    String? preset,
    List<String>? formats,
    String? contentMode,
    bool? bilingual,
    String? lrcBilingualStyle,
    int? lrcTimestampPrecision,
    bool? keepGtCache,
    String? suffix,
    bool? llsSync,
    String? llsUrl,
    String? llsAuthMode,
    String? llsUsername,
    String? llsPassword,
    String? llsKey,
  }) => OutputSettings(
    directory: directory ?? this.directory,
    preset: preset ?? this.preset,
    formats: formats ?? this.formats,
    contentMode: contentMode ?? this.contentMode,
    bilingual: bilingual ?? this.bilingual,
    lrcBilingualStyle: lrcBilingualStyle ?? this.lrcBilingualStyle,
    lrcTimestampPrecision: lrcTimestampPrecision ?? this.lrcTimestampPrecision,
    keepGtCache: keepGtCache ?? this.keepGtCache,
    suffix: suffix ?? this.suffix,
    llsSync: llsSync ?? this.llsSync,
    llsUrl: llsUrl ?? this.llsUrl,
    llsAuthMode: llsAuthMode ?? this.llsAuthMode,
    llsUsername: llsUsername ?? this.llsUsername,
    llsPassword: llsPassword ?? this.llsPassword,
    llsKey: llsKey ?? this.llsKey,
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    'directory': directory,
    'preset': preset,
    'formats': List<String>.of(formats),
    'content_mode': contentMode,
    'bilingual': bilingual,
    'lrc_bilingual_style': lrcBilingualStyle,
    'lrc_timestamp_precision': lrcTimestampPrecision,
    'keep_gt_cache': keepGtCache,
    'suffix': suffix,
    'lls_sync': llsSync,
    'lls_url': llsUrl,
    'lls_auth_mode': llsAuthMode,
    'lls_username': llsUsername,
    'lls_password': llsPassword,
    'lls_key': llsKey,
  };

  factory OutputSettings.fromMap(
    Map<dynamic, dynamic> output, [
    List<dynamic> fallbackFormats = const [],
  ]) {
    final rawPreset = _asString(output['preset']).trim();
    final rawFormats = output.containsKey('formats')
        ? output['formats']
        : fallbackFormats;
    final resolvedFormats = normalizeOutputFormats(
      rawFormats,
      fallbackPreset: rawPreset,
    );
    final contentMode = normalizeContentMode(
      contentMode: output['content_mode'],
      preset: rawPreset,
      bilingual: output.containsKey('bilingual') ? output['bilingual'] : null,
    );
    final preset = '${contentMode}_${resolvedFormats.first}';
    return OutputSettings(
      directory: _asString(output['directory']),
      preset: preset,
      formats: resolvedFormats,
      contentMode: contentMode,
      bilingual: contentMode != 'target',
      lrcBilingualStyle: normalizeLrcBilingualStyle(
        output['lrc_bilingual_style'],
      ),
      lrcTimestampPrecision: normalizeLrcTimestampPrecision(
        output['lrc_timestamp_precision'],
      ),
      keepGtCache: _asBool(output['keep_gt_cache'], true),
      suffix: _asString(output['suffix']),
      llsSync: _asBool(output['lls_sync'], false),
      llsUrl: _asString(output['lls_url']),
      llsAuthMode: output['lls_auth_mode'] == 'basic' ? 'basic' : 'key',
      llsUsername: _asString(output['lls_username']),
      llsPassword: _asString(output['lls_password']),
      llsKey: _asString(output['lls_key']),
    );
  }
}

class AppSettings {
  const AppSettings({
    this.ffmpegPath = '',
    this.ffprobePath = '',
    this.crispasrDir = '',
    this.llamaDir = '',
    this.llamaModel = '',
    this.proxy = '',
    this.theme = 'system',
    this.uiLanguage = 'system',
    this.remoteAccess = false,
    this.remoteUsername = 'admin',
    this.remotePassword = 'kikoeta',
    this.sourceLang = 'ja',
    this.targetLang = 'zh-cn',
    this.flags = const StageFlags(),
    this.asr = const AsrSettings(),
    this.asrPreset = 'kanaria',
    this.asrPresets = const {},
    this.correct = const CorrectionSettings(),
    this.translate = const TranslateSettings(),
    this.output = const OutputSettings(),
    this.dictPre = '',
    this.dictGpt = '',
    this.dictAfter = '',
    this.llamaCtxSize,
    this.llamaGpuLayers,
  });

  final String ffmpegPath;
  final String ffprobePath;
  final String crispasrDir;
  final String llamaDir;
  final String llamaModel;
  final String proxy;
  final String theme;
  final String uiLanguage;
  final bool remoteAccess;
  final String remoteUsername;
  final String remotePassword;
  final String sourceLang;
  final String targetLang;
  final StageFlags flags;
  final AsrSettings asr;
  final String asrPreset;
  final Map<String, Map<String, dynamic>> asrPresets;
  final CorrectionSettings correct;
  final TranslateSettings translate;
  final OutputSettings output;
  final String dictPre;
  final String dictGpt;
  final String dictAfter;
  final int? llamaCtxSize;
  final int? llamaGpuLayers;

  AppSettings copyWith({
    String? ffmpegPath,
    String? ffprobePath,
    String? proxy,
    StageFlags? flags,
    AsrSettings? asr,
    String? asrPreset,
    Map<String, Map<String, dynamic>>? asrPresets,
    CorrectionSettings? correct,
    TranslateSettings? translate,
    OutputSettings? output,
    String? sourceLang,
    String? targetLang,
    String? dictPre,
    String? dictGpt,
    String? dictAfter,
  }) => AppSettings(
    ffmpegPath: ffmpegPath ?? this.ffmpegPath,
    ffprobePath: ffprobePath ?? this.ffprobePath,
    crispasrDir: crispasrDir,
    llamaDir: llamaDir,
    llamaModel: llamaModel,
    proxy: proxy ?? this.proxy,
    theme: theme,
    uiLanguage: uiLanguage,
    remoteAccess: remoteAccess,
    remoteUsername: remoteUsername,
    remotePassword: remotePassword,
    sourceLang: sourceLang ?? this.sourceLang,
    targetLang: targetLang ?? this.targetLang,
    flags: flags ?? this.flags,
    asr: asr ?? this.asr,
    asrPreset: asrPreset ?? this.asrPreset,
    asrPresets: asrPresets ?? this.asrPresets,
    correct: correct ?? this.correct,
    translate: translate ?? this.translate,
    output: output ?? this.output,
    dictPre: dictPre ?? this.dictPre,
    dictGpt: dictGpt ?? this.dictGpt,
    dictAfter: dictAfter ?? this.dictAfter,
    llamaCtxSize: llamaCtxSize,
    llamaGpuLayers: llamaGpuLayers,
  );

  Map<String, dynamic> toMap() => <String, dynamic>{
    'ffmpeg_path': ffmpegPath,
    'ffprobe_path': ffprobePath,
    'crispasr_dir': crispasrDir,
    'llama_dir': llamaDir,
    'llama_model': llamaModel,
    'llama_ctx_size': llamaCtxSize,
    'llama_gpu_layers': llamaGpuLayers,
    'proxy': proxy,
    'theme': theme,
    'ui_language': uiLanguage,
    'remote_access': remoteAccess,
    'remote_username': remoteUsername,
    'remote_password': remotePassword,
    'source_lang': sourceLang,
    'target_lang': targetLang,
    'flags': flags.toMap(),
    'asr': asr.toMap(),
    'asr_preset': asrPreset,
    'asr_presets': {
      for (final entry in asrPresets.entries)
        entry.key: Map<String, dynamic>.from(entry.value),
    },
    'correct': correct.toMap(),
    'translate': translate.toMap(),
    'output': output.toMap(),
    'dict_pre': dictPre,
    'dict_gpt': dictGpt,
    'dict_after': dictAfter,
  };

  factory AppSettings.fromMap(Map<dynamic, dynamic>? data) {
    final raw = data ?? const <dynamic, dynamic>{};
    final flags = raw['flags'] is Map
        ? raw['flags'] as Map<dynamic, dynamic>
        : null;
    final asr = raw['asr'] is Map
        ? raw['asr'] as Map<dynamic, dynamic>
        : const <dynamic, dynamic>{};
    final correct = raw['correct'] is Map
        ? raw['correct'] as Map<dynamic, dynamic>
        : const <dynamic, dynamic>{};
    final translate = raw['translate'] is Map
        ? raw['translate'] as Map<dynamic, dynamic>
        : const <dynamic, dynamic>{};
    final output = raw['output'] is Map
        ? raw['output'] as Map<dynamic, dynamic>
        : const <dynamic, dynamic>{};
    final rawFormats = output['formats'];
    final fallbackFormats = rawFormats is String
        ? <dynamic>[rawFormats]
        : (rawFormats is List ? rawFormats : const <dynamic>[]);
    final sourceLang = _asStringOr(raw['source_lang'], 'ja');
    final uiLang = _asString(raw['ui_language']);
    final presetsRaw = raw['asr_presets'];
    final asrPresets = <String, Map<String, dynamic>>{};
    if (presetsRaw is Map) {
      for (final entry in presetsRaw.entries) {
        if (entry.value is Map) {
          asrPresets['${entry.key}'] = Map<String, dynamic>.from(
            entry.value as Map,
          );
        }
      }
    }
    return AppSettings(
      ffmpegPath: _asString(raw['ffmpeg_path']),
      ffprobePath: _asString(raw['ffprobe_path']),
      crispasrDir: _asString(raw['crispasr_dir']),
      llamaDir: _asString(raw['llama_dir']),
      llamaModel: _asString(raw['llama_model']),
      llamaCtxSize: _optionalLlamaInt(raw['llama_ctx_size']),
      llamaGpuLayers: _optionalLlamaInt(raw['llama_gpu_layers']),
      proxy: raw.containsKey('proxy') ? _asString(raw['proxy']) : '',
      theme: _asStringOr(raw['theme'], 'system'),
      uiLanguage: _supportedUiLanguages.contains(uiLang) ? uiLang : 'system',
      remoteAccess: _asBool(raw['remote_access'], false),
      remoteUsername: _remoteUsername(raw['remote_username']),
      remotePassword: _asStringOr(raw['remote_password'], 'kikoeta'),
      sourceLang: sourceLang,
      targetLang: _asStringOr(raw['target_lang'], 'zh-cn'),
      flags: StageFlags.fromMap(flags),
      asr: AsrSettings.fromMap(asr, sourceLang),
      asrPreset: _asStringOr(raw['asr_preset'], 'kanaria'),
      asrPresets: asrPresets,
      correct: CorrectionSettings.fromMap(correct),
      translate: TranslateSettings.fromMap(translate),
      output: OutputSettings.fromMap(output, fallbackFormats),
      dictPre: _asString(raw['dict_pre']),
      dictGpt: _asString(raw['dict_gpt']),
      dictAfter: _asString(raw['dict_after']),
    );
  }
}

class JobRequest {
  const JobRequest({
    required this.files,
    this.flags = const StageFlags(),
    this.settingsOverride = const {},
    this.cleanupPaths = const [],
    this.cacheContext = const {},
    this.additionalContext = '',
  });

  final List<String> files;
  final StageFlags flags;
  final Map<String, dynamic> settingsOverride;
  final List<String> cleanupPaths;
  final Map<String, dynamic> cacheContext;
  final String additionalContext;
}

class FileResult {
  FileResult({
    required this.path,
    required this.kind,
    this.status = 'queued',
    this.stage = 'queued',
    this.message = '',
    List<String>? outputs,
    this.error = '',
  }) : outputs = outputs ?? <String>[];

  String path;
  String kind;
  String status;
  String stage;
  String message;
  List<String> outputs;
  String error;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'path': path,
    'kind': kind,
    'status': status,
    'stage': stage,
    'message': message,
    'outputs': List<String>.of(outputs),
    'error': error,
  };

  factory FileResult.fromMap(Map<dynamic, dynamic> raw) => FileResult(
    path: _asString(raw['path']),
    kind: _asStringOr(raw['kind'], 'media'),
    status: _asStringOr(raw['status'], 'queued'),
    stage: _asStringOr(raw['stage'], 'queued'),
    message: _asString(raw['message']),
    outputs: [
      if (raw['outputs'] is List)
        for (final item in raw['outputs'] as List) '$item',
    ],
    error: _asString(raw['error']),
  );
}

String normalizeOutputPreset({
  String preset = '',
  List<String>? formats,
  bool? bilingual,
}) {
  var value = preset.trim().toLowerCase().replaceAll('-', '_');
  const aliases = {
    'lrc': 'target_lrc',
    'srt': 'target_srt',
    'vtt': 'target_vtt',
    'ass': 'target_ass',
    'targetlrc': 'target_lrc',
    'targetsrt': 'target_srt',
    'targetvtt': 'target_vtt',
    'targetass': 'target_ass',
    'bilinguallrc': 'bilingual_lrc',
    'bilingualsrt': 'bilingual_srt',
    'bilingualvtt': 'bilingual_vtt',
    'bilingualass': 'bilingual_ass',
    'sourcetargetlrc': 'source_target_lrc',
    'sourcetargetsrt': 'source_target_srt',
    'sourcetargetvtt': 'source_target_vtt',
    'sourcetargetass': 'source_target_ass',
  };
  value = aliases[value] ?? value;
  if (outputPresets.contains(value)) return value;
  final items = [
    for (final item in formats ?? const <String>[])
      if (item.trim().isNotEmpty) item.toLowerCase().replaceFirst(RegExp(r'^\.+'), ''),
  ];
  final fmt = items.firstWhere(
    (item) => outputFormats.contains(item),
    orElse: () => 'lrc',
  );
  return '${bilingual == true ? 'bilingual' : 'target'}_$fmt';
}

String presetFormat(String preset) {
  final value = preset.trim().toLowerCase();
  for (final fmt in outputFormats) {
    if (value == fmt || value.endsWith('_$fmt')) return fmt;
  }
  return 'lrc';
}

String presetContentMode(String preset) {
  final value = preset.trim().toLowerCase();
  if (value.startsWith('source_target_')) return 'source_target';
  if (value.startsWith('bilingual_')) return 'bilingual';
  return 'target';
}

bool presetBilingual(String preset) => presetContentMode(preset) != 'target';

bool presetSourceFirst(String preset) =>
    presetContentMode(preset) == 'source_target';

List<String> normalizeOutputFormats(
  Object? formats, {
  String fallbackPreset = '',
}) {
  final rawItems = formats is String
      ? <Object?>[formats]
      : (formats is Iterable ? formats.toList() : const <Object?>[]);
  final out = <String>[];
  final seen = <String>{};
  for (final item in rawItems) {
    final fmt = '$item'
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^\.+'), '');
    if (outputFormats.contains(fmt) && seen.add(fmt)) {
      out.add(fmt);
    }
  }
  if (out.isNotEmpty) return out;
  final rawPreset = fallbackPreset.trim();
  if (rawPreset.isNotEmpty) {
    return [presetFormat(normalizeOutputPreset(preset: rawPreset))];
  }
  return ['lrc'];
}

String normalizeContentMode({
  Object? contentMode,
  Object? preset,
  Object? bilingual,
}) {
  final mode = _asString(contentMode).trim().toLowerCase().replaceAll('-', '_');
  if (outputContentModes.contains(mode)) return mode;
  final rawPreset = _asString(preset).trim();
  if (rawPreset.isNotEmpty) {
    return presetContentMode(normalizeOutputPreset(preset: rawPreset));
  }
  if (bilingual != null) {
    return _asBool(bilingual, false) ? 'bilingual' : 'target';
  }
  return 'target';
}

String normalizeLrcBilingualStyle(Object? value) {
  final text = _asString(value).trim().toLowerCase().replaceAll('-', '_');
  return text == 'dual_line' ? 'dual_line' : 'same_line';
}

int normalizeLrcTimestampPrecision(Object? value) {
  if (value is bool || value == null || value == '') return 3;
  final parsed = _tryParseInt(value);
  return parsed == 2 ? 2 : 3;
}

String _normalizePromptMode(Object? value) {
  final mode = _asStringOr(value, 'append').trim().toLowerCase();
  if (mode == 'overwrite' || mode == 'overwriteprompt') return 'overwrite';
  return 'append';
}

String _normalizeProvider(Object? value) =>
    _asString(value).trim().toLowerCase() == 'local_llama'
    ? 'local_llama'
    : 'online';

String _remoteUsername(Object? value) {
  final username = _asStringOr(value, 'admin').trim();
  return username.isNotEmpty && !username.contains(':') ? username : 'admin';
}

String _asString(Object? value) => value == null ? '' : '$value';

String _asStringOr(Object? value, String fallback) {
  final text = _asString(value);
  return text.isNotEmpty ? text : fallback;
}

bool _asBool(Object? value, bool fallback) {
  if (value == null || value == '') return fallback;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final text = '$value'.trim().toLowerCase();
  if (const {'1', 'true', 'yes', 'on'}.contains(text)) return true;
  if (const {'0', 'false', 'no', 'off'}.contains(text)) return false;
  return fallback;
}

bool? _optionalBool(Object? value) {
  if (value == null || value == '') return null;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final text = '$value'.trim().toLowerCase();
  if (const {'1', 'true', 'yes', 'on'}.contains(text)) return true;
  if (const {'0', 'false', 'no', 'off'}.contains(text)) return false;
  return null;
}

double _asDouble(Object? value, double fallback) => _toDouble(value, fallback);

double _toDouble(Object? value, double fallback) {
  if (value == null || value == '') return fallback;
  if (value is num) return value.toDouble();
  return double.tryParse('$value'.trim()) ?? fallback;
}

int _asInt(Object? value, int fallback) => _tryParseInt(value) ?? fallback;

int _positiveInt(Object? value, int fallback) {
  final parsed = _asInt(value, fallback);
  return parsed > 0 ? parsed : fallback;
}

int? _tryParseInt(Object? value) {
  if (value == null || value == '') return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  final parsedDouble = double.tryParse('$value'.trim());
  return parsedDouble?.toInt();
}

int? _optionalLlamaInt(Object? value) {
  final int? number;
  if (value is int) {
    number = value;
  } else if (value is String) {
    number = int.tryParse(value.trim());
  } else {
    return null;
  }
  if (number == null || number < 0 || number > 2147483647) return null;
  return number;
}
