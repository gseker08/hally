import '../calls/calls_repository.dart' show CallContact;
import '../measurements/measurements_repository.dart' show MeasurementKind;
import '../measurements/reading_input.dart';
import 'easy_mode.dart' show EasyMedication;

/// What a relative said to Kolay mod's "Söyle" button. Nothing here acts: the screen reads it back and waits for "Evet".
sealed class EasyVoiceCommand {
  const EasyVoiceCommand(this.heard);

  /// The words as the phone heard them, shown under the question.
  final String heard;
}

class VoiceFine extends EasyVoiceCommand {
  const VoiceFine(super.heard);
}

/// "İlacımı aldım". [meds] are the medicines that matched by name (empty: none named); [all] for "ikisini de / hepsini".
class VoiceTaken extends EasyVoiceCommand {
  const VoiceTaken(super.heard, {this.meds = const [], this.all = false});

  final List<EasyMedication> meds;
  final bool all;
}

/// "Tansiyonum 12'ye 8 nabız 72". [check] is the same rule as typing it (12 → 120); not [ReadingCheck.ok] when a
/// number is missing or impossible.
class VoiceBloodPressure extends EasyVoiceCommand {
  const VoiceBloodPressure(super.heard, this.check, {this.big, this.small, this.pulse});

  final ReadingCheck check;

  /// The numbers as said, for filling the "Tansiyon yaz" boxes.
  final String? big;
  final String? small;
  final String? pulse;
}

/// "Ayşe'yi ara". [contact] is null when no family member's name was heard ("kızımı ara"): the screen asks who.
/// [video] when "görüntülü" was said ("Ayşe'yi görüntülü ara").
class VoiceCall extends EasyVoiceCommand {
  const VoiceCall(super.heard, this.contact, {this.video = false});

  final CallContact? contact;
  final bool video;
}

/// Words that make a call a video call, per language (after [normalizeSpoken]).
const _videoWords = <String, List<String>>{
  'tr': ['görüntülü', 'goruntulu', 'görüntü', 'video', 'kamera'],
  'en': ['video', 'facetime', 'face time', 'camera'],
  'de': ['video', 'kamera'],
  'ja': ['ビデオ', 'テレビ電話'],
  'ko': ['영상', '비디오', '화상'],
  'zh': ['视频', '视讯'],
  'pt': ['vídeo', 'video', 'câmera', 'camera'],
  'hi': ['वीडियो', 'विडियो'],
  'id': ['video', 'vidio', 'kamera'],
};

/// "Ayşe'ye mesaj yaz akşam gel". [text] is empty when only "Ayşe'ye mesaj yaz" was said: the screen asks what to write.
class VoiceMessage extends EasyVoiceCommand {
  const VoiceMessage(super.heard, this.contact, this.text);

  final CallContact? contact;
  final String text;
}

/// "Bugün pek iyi değilim", "eh işte", "başım ağrıyor": [mood] is Okay or Unwell, [reason] (Pain, Tired, Down,
/// Lonely) when one was heard. A plain "İyiyim" stays [VoiceFine].
class VoiceMood extends EasyVoiceCommand {
  const VoiceMood(super.heard, this.mood, {this.reason});

  final String mood;
  final String? reason;
}

/// "Bez ve ekmek lazım", "İlacım bitiyor": [items] as said (empty when only "bir şey lazım" was heard), [today] for
/// "bugün", [health] when a medicine was named.
class VoiceNeed extends EasyVoiceCommand {
  const VoiceNeed(super.heard, this.items, {this.today = false, this.health = false});

  final List<String> items;
  final bool today;
  final bool health;
}

class VoiceHelp extends EasyVoiceCommand {
  const VoiceHelp(super.heard);
}

class VoiceUnknown extends EasyVoiceCommand {
  const VoiceUnknown(super.heard);
}

/// Words for each command, per app language. Matched against whole words or word beginnings (Turkish adds endings:
/// "ilacımı", "Ayşe'yi"), and as plain substrings for languages written without spaces.
class _Words {
  const _Words({
    required this.help,
    required this.fine,
    required this.med,
    required this.taken,
    required this.bp,
    required this.pulse,
    required this.call,
    required this.message,
    required this.messageFiller,
    required this.all,
    required this.yes,
    required this.no,
  });

  final List<String> help;
  final List<String> fine;
  final List<String> med;
  final List<String> taken;
  final List<String> bp;
  final List<String> pulse;
  final List<String> call;
  final List<String> message;

  /// Words around the message itself that are not part of it ("yaz", "gönder", "saying").
  final List<String> messageFiller;
  final List<String> all;
  final List<String> yes;
  final List<String> no;
}

const _tr = _Words(
  help: ['yardım', 'yardim', 'imdat', 'acil'],
  fine: ['iyiyim', 'iyi', 'iyiyiz', 'sağlığım yerinde'],
  med: ['ilaç', 'ilac', 'hap'],
  taken: ['aldım', 'aldim', 'içtim', 'ictim', 'yuttum'],
  bp: ['tansiyon', 'büyük', 'küçük'],
  pulse: ['nabız', 'nabiz'],
  call: ['ara', 'arayın', 'arayin', 'arar', 'telefon'],
  message: ['mesaj', 'yaz', 'söyle'],
  messageFiller: ['mesaj', 'yaz', 'gönder', 'gonder', 'at', 'ilet', 'de', 'ki', 'söyle', 'diye'],
  all: ['hepsi', 'hepsini', 'ikisi', 'ikisini', 'tümü', 'hepsinden'],
  yes: ['evet', 'tamam', 'olur', 'kaydet', 'gönder', 'ara', 'he', 'aynen', 'doğru', 'çağır'],
  no: ['hayır', 'hayir', 'yok', 'istemem', 'vazgeç', 'vazgec', 'iptal', 'dur', 'yanlış', 'yanlis', 'olmaz'],
);

const _en = _Words(
  help: ['help', 'emergency', 'sos'],
  fine: ["i'm fine", 'im fine', 'i am fine', "i'm ok", 'i am ok', "i'm okay", 'i am okay', 'fine', 'all good', 'doing well'],
  med: ['medicine', 'medication', 'pill', 'pills', 'tablet', 'meds'],
  taken: ['took', 'taken', 'take'],
  bp: ['blood pressure', 'pressure', 'bp'],
  pulse: ['pulse', 'heart rate'],
  call: ['call', 'phone', 'ring'],
  message: ['message', 'text', 'tell'],
  messageFiller: ['message', 'text', 'send', 'a', 'to', 'tell', 'saying', 'that'],
  all: ['all', 'both', 'every'],
  yes: ['yes', 'yeah', 'yep', 'okay', 'ok', 'sure', 'right', 'correct', 'do it', 'send', 'save', 'call'],
  no: ['no', 'nope', 'cancel', 'stop', "don't", 'dont', 'wrong', 'not'],
);

const _de = _Words(
  help: ['hilfe', 'notfall', 'sos'],
  fine: ['mir geht es gut', "mir geht's gut", 'mir gehts gut', 'alles gut', 'gut', 'alles in ordnung'],
  med: ['medikament', 'tablette', 'pille', 'arznei'],
  taken: ['genommen', 'eingenommen'],
  bp: ['blutdruck'],
  pulse: ['puls'],
  call: ['anrufen', 'ruf', 'rufe', 'telefonieren'],
  message: ['nachricht', 'schreib', 'schreibe'],
  messageFiller: ['nachricht', 'schreib', 'schreibe', 'an', 'schick', 'schicke', 'sende', 'dass', 'eine'],
  all: ['alle', 'beide', 'alles'],
  yes: ['ja', 'genau', 'okay', 'ok', 'richtig', 'speichern', 'senden', 'anrufen'],
  no: ['nein', 'abbrechen', 'stopp', 'falsch', 'nicht'],
);

const _ja = _Words(
  help: ['助けて', 'たすけて', '助けを', 'ヘルプ', '緊急', '救急'],
  fine: ['元気', '大丈夫', 'げんき', 'だいじょうぶ'],
  med: ['薬', 'くすり', 'クスリ'],
  taken: ['飲んだ', 'のんだ', '飲みました', 'のみました'],
  bp: ['血圧', 'けつあつ'],
  pulse: ['脈', '心拍', 'みゃく'],
  call: ['電話', 'でんわ'],
  message: ['メッセージ', 'メール'],
  messageFiller: ['メッセージ', 'メール', 'に', 'を', '送って', 'おくって', 'と'],
  all: ['全部', 'ぜんぶ', '両方', 'りょうほう'],
  yes: ['はい', 'うん', 'ええ', 'そう', 'お願い', 'おねがい', 'オッケー'],
  no: ['いいえ', 'いや', 'だめ', 'ダメ', 'やめ', 'キャンセル', '違う', 'ちがう'],
);

const _ko = _Words(
  help: ['도와', '살려', '긴급', '응급'],
  fine: ['괜찮', '잘 지내', '좋아'],
  med: ['약'],
  taken: ['먹었', '복용'],
  bp: ['혈압'],
  pulse: ['맥박', '심박'],
  call: ['전화'],
  message: ['메시지', '문자'],
  messageFiller: ['메시지', '문자', '보내', '에게', '한테', '라고'],
  all: ['모두', '전부', '둘 다', '다'],
  yes: ['네', '예', '응', '그래', '좋아', '맞아'],
  no: ['아니', '취소', '하지 마', '싫어', '틀렸'],
);

const _zh = _Words(
  help: ['救命', '帮忙', '帮帮我', '紧急', '求助'],
  fine: ['我很好', '没事', '很好', '挺好'],
  med: ['药'],
  taken: ['吃了', '服了', '吃过'],
  bp: ['血压'],
  pulse: ['脉搏', '心率', '心跳'],
  call: ['打电话', '电话', '打给'],
  message: ['消息', '短信', '信息'],
  messageFiller: ['消息', '短信', '信息', '发', '给', '说'],
  all: ['全部', '都', '两个'],
  yes: ['是', '好', '对', '可以', '行', '嗯'],
  no: ['不', '取消', '别', '没有', '错'],
);

const _pt = _Words(
  help: ['socorro', 'ajuda', 'emergência', 'emergencia'],
  fine: ['estou bem', 'tô bem', 'to bem', 'tudo bem', 'bem'],
  med: ['remédio', 'remedio', 'medicamento', 'comprimido'],
  taken: ['tomei', 'tomado'],
  bp: ['pressão', 'pressao'],
  pulse: ['pulso', 'batimento'],
  call: ['ligar', 'ligue', 'liga', 'telefonar'],
  message: ['mensagem', 'escreve', 'escreva'],
  messageFiller: ['mensagem', 'escreve', 'escreva', 'manda', 'mande', 'envia', 'para', 'pra', 'que', 'dizendo', 'uma'],
  all: ['todos', 'todas', 'os dois', 'as duas', 'tudo'],
  yes: ['sim', 'isso', 'certo', 'pode', 'ok', 'claro'],
  no: ['não', 'nao', 'cancela', 'cancelar', 'pare', 'errado'],
);

const _hi = _Words(
  help: ['मदद', 'बचाओ', 'आपातकाल', 'help'],
  fine: ['मैं ठीक', 'ठीक हूँ', 'ठीक हूं', 'ठीक', 'अच्छा हूँ'],
  med: ['दवा', 'दवाई', 'गोली'],
  taken: ['ली', 'ले ली', 'खा ली', 'खाई'],
  bp: ['बीपी', 'रक्तचाप', 'ब्लड प्रेशर'],
  pulse: ['नाड़ी', 'नब्ज', 'पल्स'],
  call: ['फोन', 'फ़ोन', 'कॉल'],
  message: ['मैसेज', 'संदेश'],
  messageFiller: ['मैसेज', 'संदेश', 'को', 'भेजो', 'भेज', 'कि', 'लिखो'],
  all: ['सब', 'सभी', 'दोनों'],
  yes: ['हाँ', 'हां', 'जी', 'ठीक है', 'सही'],
  no: ['नहीं', 'नही', 'मत', 'रद्द', 'गलत'],
);

const _id = _Words(
  help: ['tolong', 'bantuan', 'darurat'],
  fine: ['saya baik', 'baik-baik', 'baik saja', 'baik'],
  med: ['obat', 'pil', 'tablet'],
  taken: ['minum', 'sudah'],
  bp: ['tensi', 'tekanan darah'],
  pulse: ['nadi', 'denyut'],
  call: ['telepon', 'telpon', 'hubungi', 'panggil'],
  message: ['pesan', 'tulis'],
  messageFiller: ['pesan', 'tulis', 'kirim', 'ke', 'kepada', 'bahwa', 'bilang'],
  all: ['semua', 'keduanya', 'dua-duanya'],
  yes: ['ya', 'iya', 'betul', 'benar', 'oke', 'boleh'],
  no: ['tidak', 'nggak', 'enggak', 'batal', 'jangan', 'salah'],
);

/// "Bugün nasılsın?" answers other than "İyiyim", per language. [okay] is checked before [unwell] ("fena değil"), and
/// both before "iyi" ("iyi değilim"). A reason alone ("yorgunum") also means not well.
typedef _MoodWords = ({List<String> okay, List<String> unwell, Map<String, List<String>> reasons});

const _moodWords = <String, _MoodWords>{
  'tr': (
    okay: ['eh işte', 'eh iste', 'idare eder', 'şöyle böyle', 'söyle böyle', 'fena değil', 'fena degil', 'orta halli'],
    unwell: ['değil', 'degil', 'kötü', 'kotu', 'hasta', 'rahatsız', 'rahatsiz', 'berbat', 'halsiz', 'keyifsiz', 'iyi hissetmiyorum'],
    reasons: {
      'Pain': ['ağrı', 'agri', 'ağrıyor', 'sızl', 'sizl'],
      'Tired': ['yorgun', 'bitkin', 'uykusuz', 'halsiz'],
      'Down': ['sıkkın', 'sikkin', 'sıkıl', 'canım sıkı', 'moralim', 'üzgün', 'uzgun', 'keyifsiz'],
      'Lonely': ['yalnız', 'yalniz'],
    },
  ),
  'en': (
    okay: ['so so', 'not bad', 'could be better', 'meh', 'okayish', 'okay ish'],
    unwell: ['not well', 'not good', 'not great', 'not fine', 'unwell', 'sick', 'bad', 'poorly', 'ill', 'awful', 'terrible'],
    reasons: {
      'Pain': ['pain', 'hurt', 'ache', 'aching', 'sore'],
      'Tired': ['tired', 'exhausted', 'sleepy', 'weary', 'worn out'],
      'Down': ['sad', 'feel down', 'feeling down', 'low', 'blue', 'upset', 'depressed'],
      'Lonely': ['lonely', 'alone'],
    },
  ),
  'de': (
    okay: ['geht so', 'so lala', 'einigermaßen', 'mittelmäßig', 'nicht schlecht'],
    unwell: ['nicht gut', 'schlecht', 'krank', 'unwohl', 'mies'],
    reasons: {
      'Pain': ['schmerz', 'tut weh', 'weh'],
      'Tired': ['müde', 'erschöpft', 'schlapp'],
      'Down': ['traurig', 'bedrückt', 'niedergeschlagen'],
      'Lonely': ['einsam', 'allein'],
    },
  ),
  'ja': (
    okay: ['まあまあ', 'ふつう', '普通', 'そこそこ'],
    unwell: ['よくない', '良くない', '具合が悪', '調子が悪', '気分が悪', 'しんどい', 'つらい', '辛い', 'じゃない'],
    reasons: {
      'Pain': ['痛', 'いたい'],
      'Tired': ['疲れ', 'つかれ', 'だるい'],
      'Down': ['落ち込', '憂うつ', '気分が沈'],
      'Lonely': ['さみしい', '寂しい', '淋しい'],
    },
  ),
  'ko': (
    okay: ['그저 그래', '그럭저럭', '보통'],
    unwell: ['안 좋', '안좋', '나빠', '별로', '않아'],
    reasons: {
      'Pain': ['아파', '아프', '통증'],
      'Tired': ['피곤', '지쳐', '힘들'],
      'Down': ['우울', '슬퍼'],
      'Lonely': ['외로', '쓸쓸'],
    },
  ),
  'zh': (
    okay: ['还行', '一般', '马马虎虎', '凑合'],
    unwell: ['不好', '不舒服', '难受', '生病', '不太好'],
    reasons: {
      'Pain': ['疼', '痛'],
      'Tired': ['累', '疲'],
      'Down': ['难过', '心情不好', '郁闷', '伤心'],
      'Lonely': ['孤单', '寂寞'],
    },
  ),
  'pt': (
    okay: ['mais ou menos', 'assim assim', 'razoável', 'razoavel'],
    unwell: ['não estou bem', 'nao estou bem', 'não tô bem', 'mal', 'doente', 'péssimo', 'pessimo'],
    reasons: {
      'Pain': ['dor', 'doendo', 'dói', 'doi'],
      'Tired': ['cansad', 'exaust'],
      'Down': ['triste', 'desanimad', 'pra baixo'],
      'Lonely': ['sozinh', 'solitári', 'solitari'],
    },
  ),
  'hi': (
    okay: ['ठीक ठाक', 'ठीक-ठाक', 'ऐसा वैसा', 'चल रहा'],
    unwell: ['ठीक नहीं', 'अच्छा नहीं', 'बीमार', 'तबीयत खराब', 'खराब'],
    reasons: {
      'Pain': ['दर्द'],
      'Tired': ['थक', 'थकान'],
      'Down': ['उदास'],
      'Lonely': ['अकेल'],
    },
  ),
  'id': (
    okay: ['lumayan', 'biasa saja', 'begitu begitu'],
    unwell: ['tidak baik', 'kurang sehat', 'kurang baik', 'nggak enak', 'tidak enak', 'sakit', 'tidak sehat'],
    reasons: {
      'Pain': ['nyeri', 'pegal', 'sakit'],
      'Tired': ['capek', 'capai', 'lelah', 'letih'],
      'Down': ['sedih', 'murung'],
      'Lonely': ['kesepian'],
    },
  ),
};

/// "Eh işte" / "iyi değilim" / "başım ağrıyor" as a mood, or null. Checked after medicines, calls and messages.
VoiceMood? _moodIn(String heard, String text, List<String> tokens, String lang, bool ns) {
  final m = _moodWords[lang] ?? _moodWords['en']!;
  String? reason;
  for (final e in m.reasons.entries) {
    if (_hasAny(text, tokens, e.value, ns)) {
      reason = e.key;
      break;
    }
  }
  if (_hasAny(text, tokens, m.okay, ns) && reason == null) return VoiceMood(heard, 'Okay');
  if (reason != null || _hasAny(text, tokens, m.unwell, ns)) return VoiceMood(heard, 'Unwell', reason: reason);
  return null;
}

_Words _wordsFor(String lang) => switch (lang) {
      'tr' => _tr,
      'de' => _de,
      'ja' => _ja,
      'ko' => _ko,
      'zh' => _zh,
      'pt' => _pt,
      'hi' => _hi,
      'id' => _id,
      _ => _en,
    };

/// Languages written without spaces: words are found anywhere in the text.
bool _noSpaces(String lang) => lang == 'ja' || lang == 'zh';

/// Lower case the way the language does it (Turkish İ → i, I → ı), apostrophes and punctuation become spaces.
String normalizeSpoken(String text, String lang) {
  var t = text;
  if (lang == 'tr') t = t.replaceAll('İ', 'i').replaceAll('I', 'ı');
  t = t.toLowerCase();
  t = t.replaceAll(RegExp(r"[’'`´/:;!?¿¡\-–—\(\)\[\]、。，！？]"), ' ');
  // A comma inside a number ("12,5") stays; any other comma or full stop is a pause.
  t = t.replaceAllMapped(RegExp(r'(?<!\d)[.,]|[.,](?!\d)'), (_) => ' ');
  return t.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Whether [text] has [word]: for spaced languages a word that starts with it ("ilacımı" has "ilaç"... after
/// normalising "ilac"), or the phrase itself when it has a space.
bool _has(String text, List<String> tokens, String word, bool noSpaces) {
  if (noSpaces || word.contains(' ')) return text.contains(word);
  return tokens.any((t) => t.startsWith(word));
}

bool _hasAny(String text, List<String> tokens, List<String> words, bool noSpaces) => words.any((w) => _has(text, tokens, w, noSpaces));

/// Whole-word match only, for short words that start many others ("ara" in "araba", "at" in "atla").
bool _hasExact(List<String> tokens, List<String> words) => words.any(tokens.contains);

/// Spoken "evet" / "hayır". Null when it was neither. "Hayır" wins over "evet" ("hayır, evet değil").
bool? parseYesNo(String words, String lang) {
  final w = _wordsFor(lang);
  final text = normalizeSpoken(words, lang);
  if (text.isEmpty) return null;
  final tokens = text.split(' ');
  final ns = _noSpaces(lang) || lang == 'ko';
  bool match(List<String> list) => list.any((x) => ns || x.contains(' ') ? text.contains(x) : tokens.contains(x));
  if (match(w.no)) return false;
  if (match(w.yes)) return true;
  return null;
}

// ---- numbers ----

const _trUnits = {'sıfır': 0, 'bir': 1, 'iki': 2, 'üç': 3, 'dört': 4, 'beş': 5, 'altı': 6, 'yedi': 7, 'sekiz': 8, 'dokuz': 9};
const _trTens = {'on': 10, 'yirmi': 20, 'otuz': 30, 'kırk': 40, 'elli': 50, 'altmış': 60, 'yetmiş': 70, 'seksen': 80, 'doksan': 90};
const _enUnits = {
  'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, //
  'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13, 'fourteen': 14, 'fifteen': 15, 'sixteen': 16,
  'seventeen': 17, 'eighteen': 18, 'nineteen': 19,
};
const _enTens = {'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50, 'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90};

/// One piece of a spoken number: a value and its place (1 units, 10 tens, 100 hundreds).
typedef _Piece = ({int value, int place});

const _trEndings = {'', 'e', 'a', 'ye', 'ya', 'de', 'da', 'te', 'ta', 'den', 'dan', 'ten', 'tan'};

/// Pronouns that look like "on" + an ending.
const _trNotNumbers = {'ona', 'onda', 'ondan', 'altta', 'alttan'};

/// Splits a Turkish word into number pieces: "yüzyirmiye" → yüz, yirmi (+ "ye"). Null when it is not a number word.
List<_Piece>? _trPieces(String token) {
  final out = <_Piece>[];
  var rest = token;
  while (rest.isNotEmpty) {
    _Piece? hit;
    String? word;
    if (rest.startsWith('yüz')) {
      hit = (value: 100, place: 100);
      word = 'yüz';
    } else {
      // Longest first: "altmış" before "altı", "onbir" via "on" + "bir".
      for (final e in [..._trTens.entries, ..._trUnits.entries]..sort((a, b) => b.key.length.compareTo(a.key.length))) {
        if (rest.startsWith(e.key)) {
          hit = (value: e.value, place: e.value >= 10 ? 10 : 1);
          word = e.key;
          break;
        }
      }
    }
    if (hit == null) break;
    out.add(hit);
    rest = rest.substring(word!.length);
  }
  if (out.isEmpty) return null;
  // What is left must be a case ending ("ye", "e", "da"), not another word ("onu", "onlar", "biraz").
  if (!_trEndings.contains(rest)) return null;
  if (_trNotNumbers.contains(token)) return null;
  if (out.length == 1 && out.first.value == 1 && rest.isNotEmpty) return null; // "bire", "bira"…
  return out;
}

List<_Piece>? _enPieces(String token) {
  if (token == 'hundred') return [(value: 100, place: 100)];
  final u = _enUnits[token];
  if (u != null) return [(value: u, place: u >= 10 ? 10 : 1)];
  final t = _enTens[token];
  if (t != null) return [(value: t, place: 10)];
  return null;
}

/// All numbers in what was said, in order: digits ("120", "12,5") and number words in Turkish and English
/// ("yüz yirmi", "on ikiye", "one twenty"). Each number comes with the index of the word where it starts.
List<({double value, int at})> spokenNumbers(String normalized, String lang) {
  final tokens = normalized.split(' ');
  final out = <({double value, int at})>[];
  int? current;
  int start = 0;
  int lastPlace = 1000;

  void flush() {
    if (current != null) out.add((value: current!.toDouble(), at: start));
    current = null;
    lastPlace = 1000;
  }

  for (var i = 0; i < tokens.length; i++) {
    final tok = tokens[i];
    final digits = RegExp(r'^(\d+(?:[.,]\d+)?)').firstMatch(tok);
    if (digits != null) {
      flush();
      out.add((value: double.parse(digits.group(1)!.replaceAll(',', '.')), at: i));
      continue;
    }
    final pieces = lang == 'tr' ? _trPieces(tok) : _enPieces(tok);
    if (pieces == null) {
      if (lang == 'en' && tok == 'and' && current != null) continue; // "one hundred and twenty"
      flush();
      continue;
    }
    for (final p in pieces) {
      if (p.place == 100) {
        // "iki yüz": the units said just before multiply; "yüz" alone is one hundred.
        if (current != null && lastPlace == 1 && current! < 10) {
          current = current! * 100;
        } else {
          flush();
          start = i;
          current = 100;
        }
        lastPlace = 100;
        continue;
      }
      // A place already filled (or a smaller one before) starts a new number: "on iki sekiz" is 12 and 8.
      if (current == null || p.place >= lastPlace) {
        flush();
        start = i;
        current = p.value;
      } else {
        current = current! + p.value;
      }
      lastPlace = p.place;
      // English "one twenty": a single unit followed by tens means hundreds.
    }
    // A Turkish word with an ending ("ikiye", "seksene") closes the number.
    if (lang == 'tr' && !_trWordIsBare(tok)) flush();
  }
  flush();
  // "one twenty over eighty" → 120: a lone unit right before a tens number.
  if (lang == 'en') {
    for (var i = 0; i + 1 < out.length; i++) {
      final a = out[i], b = out[i + 1];
      if (a.value >= 1 && a.value <= 2 && b.at == a.at + 1 && b.value >= 10 && b.value < 100) {
        out[i] = (value: a.value * 100 + b.value, at: a.at);
        out.removeAt(i + 1);
      }
    }
  }
  return out;
}

bool _trWordIsBare(String token) {
  var rest = token;
  while (rest.isNotEmpty) {
    String? word;
    if (rest.startsWith('yüz')) {
      word = 'yüz';
    } else {
      for (final k in [..._trTens.keys, ..._trUnits.keys]..sort((a, b) => b.length.compareTo(a.length))) {
        if (rest.startsWith(k)) {
          word = k;
          break;
        }
      }
    }
    if (word == null) return false;
    rest = rest.substring(word.length);
  }
  return true;
}

/// Reads blood pressure and pulse from what was said, with the same rules as the typed form.
VoiceBloodPressure parseBloodPressure(String heard, String lang) {
  final w = _wordsFor(lang);
  final text = normalizeSpoken(heard, lang);
  final tokens = text.split(' ');
  final nums = spokenNumbers(text, lang);
  // The number right after "nabız" is the pulse; the first two others are the pressure.
  int? pulseWordAt;
  for (var i = 0; i < tokens.length; i++) {
    if (w.pulse.any((p) => tokens[i].startsWith(p.split(' ').first))) {
      pulseWordAt = i;
      break;
    }
  }
  String f(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString().replaceAll('.', ',');
  ({double value, int at})? pulse;
  if (pulseWordAt != null) pulse = nums.where((n) => n.at > pulseWordAt!).firstOrNull;
  final rest = [for (final n in nums) if (!identical(n, pulse)) n];
  if (pulse == null && rest.length >= 3) pulse = rest.removeAt(2);
  final big = rest.isNotEmpty ? f(rest[0].value) : null;
  final small = rest.length > 1 ? f(rest[1].value) : null;
  final p = pulse == null ? null : f(pulse.value);
  final check = ReadingCheck.check(MeasurementKind.bloodPressure, big ?? '', small ?? '', p ?? '');
  return VoiceBloodPressure(heard, check, big: big, small: small, pulse: p);
}

/// The family member whose first name was said ("Ayşe'yi ara" → Ayşe). Only first names: kinship words ("kızım")
/// are not known on this phone, so the screen then asks who.
CallContact? _contactIn(List<String> tokens, List<CallContact> contacts, String text, String lang) {
  for (final c in contacts) {
    final first = normalizeSpoken(c.party.name, lang).split(' ').first;
    if (first.length < 2) continue;
    if (_noSpaces(lang) ? text.contains(first) : tokens.any((t) => t == first || (t.startsWith(first) && t.length - first.length <= 4))) {
      return c;
    }
  }
  return null;
}

/// Words that make a sentence a need ("lazım", "bitti"), words around the items that are not part of them, words
/// that join items, and "today", per language.
const _needWords = <String, List<String>>{
  'tr': ['lazım', 'lazim', 'ihtiyacım', 'ihtiyacim', 'ihtiyaç', 'ihtiyac', 'bitti', 'bitiyor', 'gerek', 'gerekiyor'],
  'en': ['need', 'needs', 'run out', 'ran out', 'out of', 'running out', 'buy me', 'bring me'],
  'de': ['brauche', 'brauchen', 'benötige', 'fehlt', 'fehlen', 'ist alle', 'sind alle', 'leer'],
  'ja': ['必要', 'ほしい', '欲しい', '切れた', '切れそう', 'なくなった', '買ってきて'],
  'ko': ['필요', '떨어졌', '떨어져', '사다 줘', '사 줘'],
  'zh': ['需要', '没有了', '用完了', '快没了', '帮我买'],
  'pt': ['preciso', 'precisa', 'precisamos', 'acabou', 'acabando', 'falta', 'faltando'],
  'hi': ['चाहिए', 'ज़रूरत', 'जरूरत', 'खत्म', 'ख़त्म'],
  'id': ['perlu', 'butuh', 'habis', 'belikan'],
};

const _needFiller = <String, List<String>>{
  'tr': ['bana', 'bir', 'biraz', 'çok', 'artık', 'lütfen', 'benim', 'bize', 'de', 'da', 'şey', 'şu', 'evde', 'bugün', 'yarın', 'acele', 'olacak', 'oldu', 'için', 'alın', 'getirin', 'getirir', 'misin', 'mısın', 'mi', 'mı', 'yok'],
  'en': ['i', 'we', 'some', 'a', 'an', 'the', 'more', 'of', 'please', 'today', 'tomorrow', 'me', 'my', 'am', 'are', 'is', 'have', "i'm", 'im'],
  'de': ['ich', 'wir', 'etwas', 'ein', 'eine', 'einen', 'mehr', 'bitte', 'heute', 'morgen', 'mein', 'meine', 'die', 'der', 'das', 'ist', 'sind'],
  'pt': ['eu', 'de', 'um', 'uma', 'mais', 'por', 'favor', 'hoje', 'amanhã', 'o', 'a', 'os', 'as', 'meu', 'minha'],
  'hi': ['मुझे', 'हमें', 'कुछ', 'और', 'आज', 'कल', 'है', 'हैं', 'हो', 'गया', 'गई', 'की', 'का', 'के'],
  'id': ['saya', 'aku', 'kami', 'tolong', 'sedikit', 'lagi', 'hari', 'ini', 'besok', 'sudah'],
};

const _needJoin = <String, List<String>>{
  'tr': ['ve', 'ile', 'bir de', 'sonra'],
  'en': ['and', 'also', 'plus'],
  'de': ['und', 'auch'],
  'ja': ['と', 'や'],
  'ko': ['하고', '이랑', '랑', '과', '와'],
  'zh': ['和', '还有', '跟'],
  'pt': ['e', 'também'],
  'hi': ['और', 'भी'],
  'id': ['dan', 'juga'],
};

const _todayWords = <String, List<String>>{
  'tr': ['bugün', 'bugun', 'hemen', 'şimdi', 'simdi'],
  'en': ['today', 'now', 'right away', 'tonight'],
  'de': ['heute', 'jetzt', 'sofort'],
  'ja': ['今日', 'きょう', '今すぐ'],
  'ko': ['오늘', '지금'],
  'zh': ['今天', '马上', '现在'],
  'pt': ['hoje', 'agora'],
  'hi': ['आज', 'अभी'],
  'id': ['hari ini', 'sekarang'],
};

/// "Acelesi yok" / "Bugün" spoken under "Ne zaman lazım?": true for today, false for no hurry, null when unclear.
bool? parseNeedWhen(String words, String lang) {
  final text = normalizeSpoken(words, lang);
  if (text.isEmpty) return null;
  final ns = _noSpaces(lang);
  final tokens = text.split(' ');
  final noRush = switch (lang) {
    'tr' => ['acelesi yok', 'acele yok', 'acelesi', 'sonra', 'yarın', 'yarin'],
    'en' => ['no rush', 'no hurry', 'later', 'whenever', 'tomorrow'],
    'de' => ['keine eile', 'später', 'morgen'],
    'ja' => ['急がない', 'いそがない', '後で', 'あとで', '明日'],
    'ko' => ['급하지', '나중', '내일'],
    'zh' => ['不急', '以后', '明天'],
    'pt' => ['sem pressa', 'depois', 'amanhã'],
    'hi' => ['जल्दी नहीं', 'बाद में', 'कल'],
    'id' => ['tidak buru', 'nanti', 'besok'],
    _ => ['no rush', 'later'],
  };
  if (_hasAny(text, tokens, noRush, ns)) return false;
  if (_hasAny(text, tokens, _todayWords[lang] ?? _todayWords['en']!, ns)) return true;
  return null;
}

/// The items in "Bez ve ekmek lazım" → [Bez, ekmek]: the sentence without the need words and fillers, cut at "ve",
/// "and" or a comma. For languages without spaces the whole remaining text is one item.
List<String> parseNeedItems(String heard, String lang) {
  final need = _needWords[lang] ?? _needWords['en']!;
  final join = _needJoin[lang] ?? _needJoin['en']!;
  final today = _todayWords[lang] ?? _todayWords['en']!;
  if (_noSpaces(lang)) {
    var t = heard.trim();
    for (final w in [...need, ...today, 'が', 'を', 'は', '了', '我', '请']) {
      t = t.replaceAll(w, ' ');
    }
    for (final j in join) {
      t = t.replaceAll(j, ',');
    }
    return [
      for (final p in t.split(RegExp(r'[,，、。\s]+')))
        if (p.trim().isNotEmpty) p.trim(),
    ];
  }
  final filler = _needFiller[lang] ?? const <String>[];
  final parts = <List<String>>[[]];
  for (final raw in heard.trim().split(RegExp(r'\s+'))) {
    final comma = raw.endsWith(',');
    final word = raw.replaceAll(RegExp(r'[,.!?;:]+$'), '');
    final n = normalizeSpoken(word, lang);
    if (n.isEmpty) continue;
    if (join.contains(n)) {
      parts.add([]);
      continue;
    }
    final isNeed = need.any((w) => !w.contains(' ') && n.startsWith(w));
    if (!isNeed && !filler.contains(n) && !today.contains(n)) parts.last.add(word);
    if (comma) parts.add([]);
  }
  final items = [
    for (final p in parts)
      if (p.isNotEmpty) p.join(' '),
  ];
  // Turkish capitals: "ilaç" → "İlaç", "ırmak" → "Irmak".
  String upper(String c) => lang == 'tr' ? (c == 'i' ? 'İ' : c == 'ı' ? 'I' : c.toUpperCase()) : c.toUpperCase();
  return [for (final i in items) upper(i[0]) + i.substring(1)];
}

/// What was said, as a command. Order matters: "Yardım" first (it always asks again), then numbers (a reading), then
/// medicines, messages, calls, how they feel ("eh işte", "iyi değilim") and "İyiyim".
EasyVoiceCommand parseEasyCommand(String heard, String lang, {List<EasyMedication> meds = const [], List<CallContact> contacts = const []}) {
  final w = _wordsFor(lang);
  final ns = _noSpaces(lang);
  final text = normalizeSpoken(heard, lang);
  if (text.isEmpty) return VoiceUnknown(heard);
  final tokens = text.split(' ');

  if (_hasAny(text, tokens, w.help, ns)) return VoiceHelp(heard);

  final saysMed = _hasAny(text, tokens, w.med, ns) || (lang == 'tr' && tokens.any((t) => t.startsWith('ilac') || t.startsWith('ilaç')));
  // "Bez lazım", "İlacım bitiyor": before medicines, so "ilacım bitti" is a need and "ilacımı aldım" stays a dose.
  if (_hasAny(text, tokens, _needWords[lang] ?? _needWords['en']!, ns)) {
    var items = parseNeedItems(heard, lang);
    if (saysMed) items = [for (final i in items) if (!w.med.any(normalizeSpoken(i, lang).startsWith) && !normalizeSpoken(i, lang).startsWith('ilac')) i];
    return VoiceNeed(heard, items, today: _hasAny(text, tokens, _todayWords[lang] ?? _todayWords['en']!, ns), health: saysMed);
  }
  final named = [
    for (final m in meds)
      if (normalizeSpoken(m.name, lang).split(' ').where((x) => x.length >= 3 && !w.med.any(x.startsWith)).any((x) => _has(text, tokens, x, ns))) m,
  ];
  final nums = spokenNumbers(text, lang);
  final saysBp = _hasAny(text, tokens, w.bp, ns) || _hasAny(text, tokens, w.pulse, ns);
  if (nums.length >= 2 || (saysBp && !saysMed && named.isEmpty)) return parseBloodPressure(heard, lang);

  final saysTaken = _hasAny(text, tokens, w.taken, ns);
  if (saysMed || (named.isNotEmpty && saysTaken)) {
    return VoiceTaken(heard, meds: named, all: _hasAny(text, tokens, w.all, ns));
  }

  final contact = _contactIn(tokens, contacts, text, lang);
  final saysMessage = ns ? _hasAny(text, tokens, w.message, ns) : _hasExact(tokens, w.message) || _has(text, tokens, w.message.first, ns);
  if (saysMessage) {
    // The message is what follows the command words: "Ayşe'ye mesaj yaz akşam gel" → "akşam gel".
    final original = heard.trim();
    var body = '';
    if (!ns) {
      final words = original.split(RegExp(r'\s+'));
      final normWords = [for (final x in words) normalizeSpoken(x, lang)];
      var i = normWords.indexWhere((x) => x.split(' ').any((p) => w.message.any(p.startsWith)));
      if (i >= 0) {
        i++;
        final first = contact == null ? null : normalizeSpoken(contact.party.name, lang).split(' ').first;
        while (i < words.length) {
          final n = normWords[i].split(' ').first;
          if (w.messageFiller.contains(n) || (first != null && n.startsWith(first))) {
            i++;
          } else {
            break;
          }
        }
        body = words.sublist(i).join(' ').trim();
      }
    } else {
      // Without spaces the whole sentence is the message; the person checks it before it goes.
      body = '';
    }
    return VoiceMessage(heard, contact, body);
  }

  final saysCall = ns ? _hasAny(text, tokens, w.call, ns) : _hasExact(tokens, w.call) || tokens.any((t) => t.startsWith('telefon') || t.startsWith('arayı') || t.startsWith('call'));
  final video = _hasAny(text, tokens, _videoWords[lang] ?? _videoWords['en']!, ns);
  if (saysCall || video || (contact != null && tokens.length <= 2)) return VoiceCall(heard, contact, video: video);

  if (_moodIn(heard, text, tokens, lang, ns) case final mood?) return mood;
  if (_hasAny(text, tokens, w.fine, ns)) return VoiceFine(heard);
  return VoiceUnknown(heard);
}
