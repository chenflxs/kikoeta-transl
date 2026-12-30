/// Pure Dart Unicode helpers tailored to subtitle cleanup, correction
/// validation, and Japanese/Chinese translation detection.
///
/// NOTE: Japanese prolonged sound mark `ー` (U+30FC) is Unicode category `Lm`
/// (Letter_Modifier), NOT punctuation or symbol. Keep it out of
/// [isPunctuationOrSymbol] to match Python `unicodedata.category`.
library;

final RegExp kanaRegExp = RegExp(r'[\u3041-\u3096\u309D-\u309F\u30A1-\u30FA\u30FD-\u30FF\u31F0-\u31FF]');
final RegExp breathRegExp = RegExp(
  r'^[んンあぁアァうぅウゥえぇエェおぉオォはハふフむムっッー]+$',
);

/// True for whitespace characters (ASCII + common Unicode spaces).
bool isWhitespace(int rune) {
  return rune == 0x09 ||
      rune == 0x0A ||
      rune == 0x0B ||
      rune == 0x0C ||
      rune == 0x0D ||
      rune == 0x20 ||
      rune == 0x85 ||
      rune == 0xA0 ||
      rune == 0x1680 ||
      (rune >= 0x2000 && rune <= 0x200A) ||
      rune == 0x2028 ||
      rune == 0x2029 ||
      rune == 0x202F ||
      rune == 0x205F ||
      rune == 0x3000;
}

/// True for Unicode CJK ideographs (Extension A + Unified Ideographs).
bool isCjkIdeograph(int rune) {
  return (rune >= 0x3400 && rune <= 0x4DBF) ||
      (rune >= 0x4E00 && rune <= 0x9FFF) ||
      (rune >= 0xF900 && rune <= 0xFAFF);
}

/// True for Hiragana / Katakana characters excluding `・` and `ー`.
bool isKana(int rune) {
  return (rune >= 0x3041 && rune <= 0x3096) ||
      (rune >= 0x309D && rune <= 0x309F) ||
      (rune >= 0x30A1 && rune <= 0x30FA) ||
      (rune >= 0x30FD && rune <= 0x30FF) ||
      (rune >= 0x31F0 && rune <= 0x31FF);
}

/// True for ASCII letters or Unicode letters (broad check covering Latin,
/// Cyrillic, Greek, CJK, Kana, Hangul, and modifier letters like `ー`).
bool isLetter(int rune) {
  if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
    return true;
  }
  if (rune >= 0xC0 && rune <= 0x2AF && rune != 0xD7 && rune != 0xF7) {
    return true;
  }
  if (rune >= 0x370 && rune <= 0x52F) return true;
  if (rune >= 0x3040 && rune <= 0x309F && rune != 0x309B && rune != 0x309C) {
    return true;
  }
  if (rune >= 0x30A1 && rune <= 0x30FF && rune != 0x30FB) return true;
  if (rune >= 0x31F0 && rune <= 0x31FF) return true;
  if (isCjkIdeograph(rune)) return true;
  if (rune >= 0xAC00 && rune <= 0xD7AF) return true;
  if (rune >= 0xFF21 && rune <= 0xFF3A) return true;
  if (rune >= 0xFF41 && rune <= 0xFF5A) return true;
  if (rune >= 0xFF66 && rune <= 0xFF9F) return true;
  return false;
}

bool isDigit(int rune) => rune >= 0x30 && rune <= 0x39;

/// Broad check for Unicode punctuation (`P*`) excluding `U+FFFD` and `ー`.
bool isPunctuation(int rune) {
  if (rune == 0xFFFD || rune == 0x30FC) return false;
  // ASCII punctuation (excluding $ + < = > ^ ` | ~ which are S*)
  if ((rune >= 0x21 && rune <= 0x23) ||
      (rune >= 0x25 && rune <= 0x2A) ||
      (rune >= 0x2C && rune <= 0x2F) ||
      (rune >= 0x3A && rune <= 0x3B) ||
      (rune >= 0x3F && rune <= 0x40) ||
      (rune >= 0x5B && rune <= 0x5D) ||
      rune == 0x5F ||
      rune == 0x7B ||
      rune == 0x7D) {
    return true;
  }
  // Latin-1 punctuation
  if (rune == 0xA1 ||
      rune == 0xA7 ||
      rune == 0xAB ||
      rune == 0xB6 ||
      rune == 0xB7 ||
      rune == 0xBB ||
      rune == 0xBF) {
    return true;
  }
  // General Punctuation (dashes, quotes, ellipsis, etc.)
  if (rune >= 0x2010 && rune <= 0x2027) return true;
  if (rune >= 0x2030 && rune <= 0x205E) return true;
  // CJK Symbols & Punctuation (excluding ideographic space 0x3000)
  if ((rune >= 0x3001 && rune <= 0x3003) ||
      (rune >= 0x3008 && rune <= 0x3011) ||
      (rune >= 0x3014 && rune <= 0x301F) ||
      rune == 0x3030 ||
      rune == 0x303D ||
      rune == 0x30A0 ||
      rune == 0x30FB) {
    return true;
  }
  // Fullwidth punctuation
  if ((rune >= 0xFF01 && rune <= 0xFF03) ||
      (rune >= 0xFF05 && rune <= 0xFF0A) ||
      (rune >= 0xFF0C && rune <= 0xFF0F) ||
      (rune >= 0xFF1A && rune <= 0xFF1B) ||
      (rune >= 0xFF1F && rune <= 0xFF20) ||
      (rune >= 0xFF3B && rune <= 0xFF3D) ||
      rune == 0xFF3F ||
      rune == 0xFF5B ||
      rune == 0xFF5D ||
      (rune >= 0xFF5F && rune <= 0xFF65)) {
    return true;
  }
  return false;
}

/// Broad check for Unicode symbols (`S*`) excluding `U+FFFD` and `ー`.
bool isSymbol(int rune) {
  if (rune == 0xFFFD || rune == 0x30FC) return false;
  // ASCII symbols
  if (rune == 0x24 ||
      rune == 0x2B ||
      (rune >= 0x3C && rune <= 0x3E) ||
      rune == 0x5E ||
      rune == 0x60 ||
      rune == 0x7C ||
      rune == 0x7E) {
    return true;
  }
  // Latin-1 symbols
  if ((rune >= 0xA2 && rune <= 0xA6) ||
      (rune >= 0xA8 && rune <= 0xA9) ||
      rune == 0xAC ||
      (rune >= 0xAE && rune <= 0xB1) ||
      rune == 0xB4 ||
      rune == 0xB8 ||
      rune == 0xD7 ||
      rune == 0xF7) {
    return true;
  }
  // Arrows, math, box drawing, geometric shapes, misc symbols, dingbats, emoji
  if (rune >= 0x2190 && rune <= 0x2BFF) return true;
  if (rune == 0x3004 || rune == 0x3012 || rune == 0x3013 || rune == 0x3020) {
    return true;
  }
  if (rune == 0x309B || rune == 0x309C) return true;
  // Fullwidth symbols (＄ ＋ ＜ ＝ ＞ ＾ ｀ ｜ ～)
  if (rune == 0xFF04 ||
      rune == 0xFF0B ||
      (rune >= 0xFF1C && rune <= 0xFF1E) ||
      rune == 0xFF3E ||
      rune == 0xFF40 ||
      rune == 0xFF5C ||
      rune == 0xFF5E ||
      (rune >= 0xFFE0 && rune <= 0xFFE6)) {
    return true;
  }
  // Emoji blocks
  if (rune >= 0x1F000 && rune <= 0x1FAFF) return true;
  return false;
}

/// True for Unicode punctuation or symbol (`P*` or `S*`), excluding `U+FFFD`
/// and `ー`.
bool isPunctuationOrSymbol(int rune) => isPunctuation(rune) || isSymbol(rune);

/// Matches Python `_CONTENT_RE`: any letter (including CJK) or non-ASCII word char.
bool hasContentChar(String text) {
  for (final rune in text.runes) {
    if (isLetter(rune)) return true;
  }
  return false;
}

/// Matches Python `_is_breath`: ignoring whitespace, punctuation, and symbols,
/// all remaining characters belong to common Japanese breath/vocal syllables.
bool isBreathText(String text) {
  final buf = StringBuffer();
  for (final rune in text.runes) {
    if (!isWhitespace(rune) && !isPunctuationOrSymbol(rune)) {
      buf.writeCharCode(rune);
    }
  }
  final letters = buf.toString();
  return letters.isNotEmpty && breathRegExp.hasMatch(letters);
}

/// Matches Python `correction_result._is_nonverbal`.
bool isNonverbalText(String text) {
  final buf = StringBuffer();
  for (final rune in text.runes) {
    if (!isWhitespace(rune) && !isPunctuation(rune)) {
      buf.writeCharCode(rune);
    }
  }
  final letters = buf.toString();
  return letters.isEmpty || breathRegExp.hasMatch(letters);
}

/// Strip punctuation, symbols, and whitespace (used by Moss repetition review).
String stripNonSpeechChars(String text) {
  final buf = StringBuffer();
  for (final rune in text.runes) {
    if (!isWhitespace(rune) && !isPunctuationOrSymbol(rune)) {
      buf.writeCharCode(rune);
    }
  }
  return buf.toString();
}
