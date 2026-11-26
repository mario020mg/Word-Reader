// Pure text helpers: tokenizing, junk filtering, focus letter and pauses.
// Ported from the web app (app.js) so both behave the same.

/// A whitespace-separated token of the source text.
class Token {
  Token(this.start, this.end, this.word, this.kept);

  /// Offsets of the token in the source text.
  final int start, end;

  /// The token after [cleanWord].
  final String word;

  /// False for junk (empty after cleaning, or part of a long repeated run).
  bool kept;
}

final _wsRun = RegExp(r'\s+');
final _nonWs = RegExp(r'\S+');
final _repeatedChar = RegExp(r'(.)\1{3,}', unicode: true);

List<String> tokenize(String text) =>
    text.split(_wsRun).where((w) => w.isNotEmpty).toList();

/// Remove any run of the same character repeated more than 3 times ("....", "____").
String cleanWord(String word) => word.replaceAll(_repeatedChar, '');

/// Tokens with source offsets. Junk: tokens empty after [cleanWord], and runs of
/// more than 3 identical words in a row (case-insensitive, whole run dropped).
List<Token> parseText(String text) {
  final tokens = <Token>[
    for (final m in _nonWs.allMatches(text))
      () {
        final w = cleanWord(m[0]!);
        return Token(m.start, m.end, w, w.isNotEmpty);
      }(),
  ];
  final live = tokens.where((t) => t.kept).toList();
  for (var i = 0; i < live.length;) {
    final key = live[i].word.toLowerCase();
    var j = i + 1;
    while (j < live.length && live[j].word.toLowerCase() == key) {
      j++;
    }
    if (j - i > 3) {
      for (var k = i; k < j; k++) {
        live[k].kept = false;
      }
    }
    i = j;
  }
  return tokens;
}

final _lead = RegExp(r'^[^\p{L}\p{N}]*', unicode: true);
final _trail = RegExp(r'[^\p{L}\p{N}]+$', unicode: true);

/// Index of the "optimal recognition point" letter, ~35% into the word
/// (letters only: leading/trailing punctuation is skipped).
int orpIndex(String word) {
  final lead = _lead.firstMatch(word)?[0]?.length ?? 0;
  final core = word.substring(lead).replaceAll(_trail, '');
  if (core.isEmpty) {
    return ((word.length - 1) / 2).floor().clamp(0, word.length);
  }
  final i = (core.length * 0.35).floor();
  return lead + (i < core.length - 1 ? i : core.length - 1);
}

final _closers = RegExp(r'''["'”’»)\]}]+$''', unicode: true);

/// How much longer a word stays on screen, based on trailing punctuation.
double delayMultiplier(String word) {
  final w = word.replaceAll(_closers, '');
  if (w.isEmpty) return 1;
  final last = w[w.length - 1];
  if ('.!?…'.contains(last)) return 2.2;
  if (',;:'.contains(last)) return 1.5;
  if (last == '-' || last == '—') return 1.3;
  return 1;
}

final _twoLetters = RegExp(r'\p{L}{2,}', unicode: true);

/// True when text is mostly lone symbols / single letters ("! \" # $ a %"):
/// what PDFs with broken font encoding produce.
bool looksGarbled(String text) {
  final tokens = tokenize(text);
  if (tokens.length < 30) return false;
  final bad = tokens.where((t) => !_twoLetters.hasMatch(t)).length;
  return bad / tokens.length > 0.6;
}

final _sentenceEnd = RegExp(r'''[.!?…]["'”’»)\]]*$''', unicode: true);
bool isSentenceEnd(String w) => _sentenceEnd.hasMatch(w);

final _letters = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Letters / digits in a word (punctuation doesn't take reading time).
int letterCount(String w) => _letters.allMatches(w).length;

/// Reading time of a word relative to an average one, from its length: short
/// words ("de", "la", "a") are recognised at a glance, long ones need longer.
/// Averages ~1 over a text whose mean word length is [avg], so the overall
/// words-per-minute stays what you chose.
double lengthFactor(int letters, double avg) {
  if (avg <= 0) return 1;
  return (0.6 + 0.4 * letters / avg).clamp(0.7, 1.8);
}

/// Extra time on the first word of a new paragraph, to settle into it.
const paragraphStartPause = 1.6;

// ---------------------------------------------------------------------------
// Word difficulty (how long a word needs, before averaging to the chosen WPM)

/// Very frequent Spanish and English words: recognised at a glance.
final commonWords = <String>{
  // (not const: Spanish / English overlap, e.g. "no")
  // Spanish
  'de', 'la', 'que', 'el', 'en', 'y', 'a', 'los', 'se', 'del', 'las', 'un',
  'por', 'con', 'no', 'una', 'su', 'para', 'es', 'al', 'lo', 'como', 'más',
  'o', 'pero', 'sus', 'le', 'ha', 'me', 'si', 'sin', 'sobre', 'este', 'ya',
  'entre', 'cuando', 'todo', 'esta', 'ser', 'son', 'dos', 'también', 'fue',
  'había', 'era', 'muy', 'años', 'hasta', 'desde', 'está', 'mi', 'porque',
  'qué', 'sólo', 'solo', 'han', 'yo', 'hay', 'vez', 'puede', 'todos', 'así',
  'nos', 'ni', 'parte', 'tiene', 'él', 'uno', 'donde', 'bien', 'tiempo',
  'mismo', 'ese', 'ahora', 'cada', 'e', 'vida', 'otro', 'después', 'te',
  'otros', 'aunque', 'esa', 'eso', 'hace', 'otra', 'gobierno', 'tan',
  'durante', 'siempre', 'día', 'tanto', 'ella', 'tres', 'sí', 'dijo', 'sido',
  'gran', 'país', 'según', 'menos', 'año', 'antes', 'estado', 'contra',
  'sino', 'forma', 'caso', 'nada', 'hacer', 'general', 'estaba', 'poco',
  'estos', 'presidente', 'mayor', 'ante', 'unos', 'les', 'algo', 'hacia',
  'casa', 'ellos', 'ayer', 'hecho', 'primera', 'mucho', 'mientras', 'además',
  'quien', 'momento', 'millones', 'esto', 'españa', 'hombre', 'están', 'pues',
  'hoy', 'lugar', 'madrid', 'nacional', 'trabajo', 'otras', 'mejor', 'nuevo',
  'decir', 'algunos', 'entonces', 'todas', 'días', 'debe', 'política', 'cómo',
  'casi', 'toda', 'tal', 'luego', 'pasado', 'medio', 'estas', 'sea', 'tenía',
  'nunca', 'poder', 'aquí', 'ver', 'veces', 'embargo', 'partido', 'personas',
  'grupo', 'cuenta', 'pueden', 'tienen', 'misma', 'nueva', 'cual', 'fueron',
  'mujer', 'frente', 'josé', 'tras', 'cosas', 'fin', 'ciudad', 'he', 'social',
  'manera', 'tener', 'sistema', 'será', 'historia', 'muchos', 'juan', 'tipo',
  'cuatro', 'dentro', 'nuestro', 'punto', 'dice', 'ello', 'cualquier', 'noche',
  'aún', 'agua', 'parece', 'haber', 'situación', 'fuera', 'bajo', 'grandes',
  'nuestra', 'ejemplo', 'acuerdo', 'habían', 'usted', 'estados', 'hizo',
  'nadie', 'países', 'horas', 'posible', 'tarde', 'ley', 'importante', 'guerra',
  'desarrollo', 'proceso', 'realidad', 'sentido', 'lado', 'mí', 'tu', 'cambio',
  'allí', 'mano', 'eran', 'estar', 'san', 'número', 'sociedad', 'unas',
  'centro', 'padre', 'gente', 'final', 'relación', 'cuerpo', 'obra', 'incluso',
  'través', 'último', 'madre', 'mis', 'modo', 'problema', 'cinco', 'carlos',
  'hombres', 'información', 'ojos', 'muerte', 'nombre', 'algunas', 'público',
  'mujeres', 'siglo', 'todavía', 'meses', 'mañana', 'esos', 'nosotros', 'hora',
  'muchas', 'pueblo', 'alguna', 'dar', 'problemas', 'don', 'da', 'tú',
  'derecho', 'verdad', 'maría', 'unidos', 'podría', 'sería', 'junto', 'cabeza',
  'aquel', 'luis', 'cuanto', 'tierra', 'equipo', 'segundo', 'director', 'dicho',
  'cierto', 'casos', 'manos', 'nivel', 'podía', 'familia', 'largo', 'partir',
  'falta', 'llegar', 'propio', 'ministro', 'cosa', 'primero', 'seguridad',
  'hemos', 'mal', 'trata', 'algún', 'tuvo', 'respecto', 'semana', 'varios',
  'real', 'sé', 'voz', 'paso', 'señor', 'mil', 'quienes', 'proyecto', 'mercado',
  'mayoría', 'luz', 'claro', 'iba', 'éste', 'pesetas', 'orden', 'español',
  'buena', 'quiere', 'aquella', 'programa', 'palabras', 'internacional', 'van',
  // English
  'the', 'be', 'to', 'of', 'and', 'in', 'that', 'have', 'i', 'it', 'for',
  'not', 'on', 'with', 'as', 'you', 'do', 'at', 'this', 'but', 'his',
  'by', 'from', 'they', 'we', 'say', 'her', 'she', 'or', 'an', 'will', 'my',
  'one', 'all', 'would', 'there', 'their', 'what', 'so', 'up', 'out', 'if',
  'about', 'who', 'get', 'which', 'go', 'when', 'make', 'can', 'like',
  'time', 'just', 'him', 'know', 'take', 'people', 'into', 'year',
  'your', 'good', 'some', 'could', 'them', 'see', 'other', 'than', 'then',
  'now', 'look', 'only', 'come', 'its', 'over', 'think', 'also', 'back',
  'after', 'use', 'two', 'how', 'our', 'work', 'first', 'well', 'way', 'even',
  'new', 'want', 'because', 'any', 'these', 'give', 'day', 'most', 'us', 'is',
  'was', 'are', 'were', 'been', 'has', 'had', 'did', 'said', 'more', 'very',
  'much', 'many', 'such', 'here', 'where', 'why', 'too', 'own', 'same', 'each',
  'should', 'may', 'might', 'must', 'shall', 'off', 'down', 'again', 'still',
  'never', 'always', 'before', 'through', 'while', 'those', 'both', 'between',
  'under', 'last', 'long', 'great', 'little', 'man', 'world', 'life', 'hand',
  'part', 'child', 'eye', 'woman', 'place', 'week', 'case', 'point', 'number',
  'thing', 'tell', 'call', 'find', 'feel', 'ask', 'seem', 'leave', 'put',
  'mean', 'keep', 'let', 'begin', 'help', 'show', 'hear', 'play', 'run',
  'move', 'live', 'believe', 'old', 'big', 'high', 'different', 'small',
  'large', 'next', 'early', 'young', 'important', 'few', 'public', 'bad',
  'able', 'yes', 'yet', 'however', 'without', 'against', 'during', 'around',
  'upon', 'within', 'it\'s', 'don\'t', 'i\'m', 'that\'s', 'what\'s',
};

final _nonWordChars = RegExp(r'[^\p{L}\p{N}\x27]', unicode: true);
final _digit = RegExp(r'\p{N}', unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);
final _upperStart = RegExp(r'^[^\p{L}]*\p{Lu}', unicode: true);

/// The word as looked up in [commonWords]: lower case, no punctuation.
String bareWord(String w) => w.toLowerCase().replaceAll(_nonWordChars, '');

/// Relative effort to read a word (before averaging to the chosen WPM):
/// length, frequent vs rare words, numbers / codes, and names (a capital
/// letter in the middle of a sentence). [sentenceStart]: first word of a sentence.
double wordDifficulty(String w, {required bool sentenceStart}) {
  final n = letterCount(w);
  var f = 0.6 + 0.4 * n / 5.0; // length (5 letters ~ average)
  final bare = bareWord(w);
  if (commonWords.contains(bare)) {
    f *= 0.85; // seen a million times
  } else if (n >= 7) {
    f *= 1.12; // long and not common: likely rare / technical
  }
  final hasDigit = _digit.hasMatch(w);
  if (hasDigit) f += _letter.hasMatch(w) ? 0.6 : 0.4; // codes > plain numbers
  if (!sentenceStart && !hasDigit && _upperStart.hasMatch(w) && n >= 2) {
    f *= 1.15; // a name or place
  }
  return f.clamp(0.55, 2.4);
}

/// Two tiny words read in one glance ("de la", "in the")?
bool canPair(String a, String b) {
  final na = letterCount(a), nb = letterCount(b);
  if (na == 0 || nb == 0 || na > 3 || nb > 3 || na + nb > 5) return false;
  if (delayMultiplier(a) > 1) return false; // punctuation between them
  return commonWords.contains(bareWord(a));
}

const _vowels = 'aeiouáéíóúüAEIOUÁÉÍÓÚÜ';

/// Where to split a long word in two ("incompren" + "sibilidades"): near the
/// middle, before a consonant that sits between two vowels (a syllable break in
/// Spanish / most English words). Returns the index of the second part.
int splitPoint(String w) {
  final mid = w.length ~/ 2;
  bool v(int i) => i >= 0 && i < w.length && _vowels.contains(w[i]);
  for (var d = 0; d < w.length ~/ 3; d++) {
    for (final i in [mid + d, mid - d]) {
      if (i > 2 && i < w.length - 2 && v(i - 1) && !v(i) && v(i + 1)) return i;
    }
  }
  return mid;
}

/// Words longer than this (letters) are shown in two parts.
const splitLongerThan = 13;
