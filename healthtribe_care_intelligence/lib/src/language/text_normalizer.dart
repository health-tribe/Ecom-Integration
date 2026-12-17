/// Deterministic Unicode, Devanagari-to-Latin, and Hinglish transliteration
/// normalization utilities.
///
/// Original customer text is NEVER overwritten or auto-translated.
class TextNormalizer {
  const TextNormalizer._();

  static final RegExp _zeroWidthRegex = RegExp(r'[\u200B-\u200D\uFEFF]');
  static final RegExp _devanagariRegex = RegExp(r'[\u0900-\u097F]');
  static final RegExp _latinLetterRegex = RegExp(r'[A-Za-z]');
  static final RegExp _nonWordKeepDevanagariRegex = RegExp(
    r'[^\p{L}\p{N}\s]+',
    unicode: true,
  );
  static final RegExp _multiSpaceRegex = RegExp(r'\s+');

  /// Common Devanagari support terms mapped to canonical tokens used by
  /// deterministic intent matching (aligned with backend `phase4c_models.py`).
  static const Map<String, String> _devanagariTokenAliases = {
    'मेरा': 'mera',
    'मेरी': 'meri',
    'मेरे': 'mere',
    'मुझे': 'mujhe',
    'ऑर्डर': 'order',
    'आर्डर': 'order',
    'कहाँ': 'kahan',
    'कहा': 'kahan',
    'कब': 'kab',
    'आएगा': 'aayega',
    'आयेगा': 'aayega',
    'आया': 'aaya',
    'पहुंचा': 'pahuncha',
    'पहुँचा': 'pahuncha',
    'कैंसल': 'cancel',
    'रद्द': 'cancel',
    'करना': 'karna',
    'करो': 'karo',
    'करें': 'karen',
    'नहीं': 'nahi',
    'नही': 'nahi',
    'मत': 'mat',
    'रिफंड': 'refund',
    'रिफ़ंड': 'refund',
    'बैंक': 'bank',
    'वापस': 'wapas',
    'वापसी': 'return',
    'रिटर्न': 'return',
    'बदलना': 'replace',
    'रिप्लेस': 'replace',
    'फ्लेवर': 'flavour',
    'फ्लावर': 'flavour',
    'पूरा': 'complete',
    'तुरंत': 'urgent',
    'जांच': 'check',
    'जाँच': 'check',
    'स्मार्टवॉच': 'smartwatch',
    'स्टेप': 'steps',
    'दाने': 'rashes',
    'खुजली': 'itching',
    'सूजन': 'swelling',
    'दस्त': 'diarrhea',
    'अंदर': 'inside',
    'बाहर': 'outside',
    'पैसा': 'paisa',
    'पैसे': 'paise',
    'पेमेंट': 'payment',
    'भुगतान': 'payment',
    'कट': 'cut',
    'कटा': 'cut',
    'गया': 'gaya',
    'गए': 'gaye',
    'दोबारा': 'duplicate',
    'डबल': 'duplicate',
    'सिक्के': 'coins',
    'कॉइन': 'coins',
    'कॉइन्स': 'coins',
    'गोल्ड': 'gold',
    'सिल्वर': 'silver',
    'वॉलेट': 'wallet',
    'चैलेंज': 'challenge',
    'मिला': 'mila',
    'मिले': 'mile',
    'गायब': 'missing',
    'गलत': 'wrong',
    'टूटा': 'damaged',
    'टूटी': 'damaged',
    'फटा': 'damaged',
    'डैमेज': 'damaged',
    'खराब': 'spoiled',
    'सड़ा': 'spoiled',
    'फफूंद': 'fungus',
    'कीड़ा': 'insect',
    'उल्टी': 'vomiting',
    'एलर्जी': 'allergic',
    'तबीयत': 'health',
    'एक्सपायर': 'expired',
    'एक्सपायरी': 'expiry',
    'बैच': 'batch',
    'नंबर': 'number',
    'साफ': 'unclear',
    'असली': 'authentic',
    'नकली': 'fake',
    'सील': 'seal',
    'खुला': 'open',
    'पैकेट': 'pack',
    'डिब्बा': 'pack',
    'डिब्बे': 'pack',
    'प्रोडक्ट': 'product',
    'प्रॉडक्ट': 'product',
    'सामान': 'product',
    'फेल': 'failed',
    'विफल': 'failed',
    'दो': 'two',
    'बार': 'twice',
    'गई': 'gayi',
    'रहा': 'raha',
    'रही': 'rahi',
    'रहे': 'rahe',
    'चालू': 'active',
    'इस्तेमाल': 'use',
    'कैसे': 'how',
    'कॉल': 'call',
    'कॉलबैक': 'callback',
    'बात': 'talk',
    'एजेंट': 'agent',
    'सीनियर': 'senior',
    'एस्केलेट': 'escalate',
    'टिकट': 'ticket',
    'टिकिट': 'ticket',
    'पुराने': 'old',
    'शिकायत': 'complaint',
    'समस्या': 'problem',
    'हल': 'resolved',
    'खोलें': 'reopen',
    'लॉगिन': 'login',
    'अकाउंट': 'account',
    'खाता': 'account',
    'खाते': 'account',
    'सब्सक्रिप्शन': 'subscription',
    'स्टेप्स': 'steps',
    'रनिंग': 'running',
    'गतिविधि': 'activity',
    'रिकॉर्ड': 'recorded',
    'मील': 'meal',
    'लॉग': 'log',
    'सेव': 'save',
    'खाना': 'meal',
    'डिवाइस': 'device',
    'सिंक': 'sync',
    'ऐप': 'app',
    'एरर': 'error',
    'क्रैश': 'crash',
    'मदद': 'help',
    'सहायता': 'help',
    'देरी': 'delayed',
    'लेट': 'late',
    'डिलीवरी': 'delivery',
    'डिलिवरी': 'delivery',
    'ट्रैक': 'track',
    'ट्रैकिंग': 'tracking',
    'स्टेटस': 'status',
    'है': 'hai',
    'हैं': 'hain',
    'हुआ': 'hua',
    'हुई': 'hui',
    'हो': 'ho',
    'क्यों': 'kyun',
    'अभी': 'abhi',
    'तक': 'tak',
    'और': 'aur',
    'पर': 'par',
    'लेकिन': 'lekin',
    'से': 'se',
    'में': 'mein',
    'को': 'ko',
    'का': 'ka',
    'की': 'ki',
    'के': 'ke',
    'दिखाओ': 'dikhao',
    'दाम': 'price',
    'कीमत': 'price',
    'खरीदना': 'buy',
    'उपलब्ध': 'available',
    'कौन': 'kaun',
    'स्टॉक': 'stock',
    'ब्रांड': 'brand',
    'कैटेगरी': 'category',
    'मिलेगा': 'milega',
    'दवाई': 'medicine',
    'इलाज': 'cure',
    'बीमारी': 'disease',
  };

  /// Common Hinglish/English spelling & transliteration variants normalized to a
  /// canonical form ONLY inside the matching pipeline.
  static const Map<String, String> _spellingVariants = {
    'ordr': 'order',
    'ordar': 'order',
    'odr': 'order',
    'prcel': 'parcel',
    'prcl': 'parcel',
    'phuncha': 'pahuncha',
    'pahucha': 'pahuncha',
    'pohcha': 'pahuncha',
    'pohncha': 'pahuncha',
    'botle': 'bottle',
    'bottl': 'bottle',
    'btl': 'bottle',
    'dhakkan': 'cap',
    'dhakan': 'cap',
    'km': 'kam',
    'tk': 'tak',
    'pr': 'par',
    'rha': 'raha',
    'rhi': 'rahi',
    'rhe': 'rahe',
    'rifnd': 'refund',
    'rfnd': 'refund',
    'rifund': 'refund',
    'refnd': 'refund',
    'refud': 'refund',
    'pyment': 'payment',
    'paymnt': 'payment',
    'pament': 'payment',
    'dlvry': 'delivery',
    'dlvr': 'deliver',
    'dlvrd': 'delivered',
    'dlver': 'deliver',
    'delivry': 'delivery',
    'delievery': 'delivery',
    'delivary': 'delivery',
    'kansel': 'cancel',
    'cancl': 'cancel',
    'cancle': 'cancel',
    'cncl': 'cancel',
    'canceled': 'cancelled',
    'damged': 'damaged',
    'damge': 'damaged',
    'damage': 'damaged',
    'toota': 'damaged',
    'tuta': 'damaged',
    'tuti': 'damaged',
    'tooti': 'damaged',
    'phata': 'damaged',
    'fata': 'damaged',
    'kaha': 'kahan',
    'kha': 'kahan',
    'kidhar': 'kahan',
    'nhi': 'nahi',
    'nahin': 'nahi',
    'nai': 'nahi',
    'nahe': 'nahi',
    'kb': 'kab',
    'ayega': 'aayega',
    'aaega': 'aayega',
    'aega': 'aayega',
    'ayegi': 'aayega',
    'aara': 'aa raha',
    'araha': 'aa raha',
    'ara': 'aa raha',
    'huwa': 'hua',
    'huva': 'hua',
    'huya': 'hua',
    'krna': 'karna',
    'kro': 'karo',
    'kr': 'kar',
    'karke': 'karke',
    'krke': 'karke',
    'krdo': 'karo',
    'kardo': 'karo',
    'krdia': 'kar diya',
    'kardiya': 'kar diya',
    'krwaya': 'karwaya',
    'krwao': 'karwao',
    'krwa': 'karwa',
    'pese': 'paise',
    'paisa': 'paise',
    'rupay': 'rupees',
    'rs': 'rupees',
    'deduct': 'deducted',
    'kat': 'cut',
    'kata': 'cut',
    'gya': 'gaya',
    'gyi': 'gayi',
    'gye': 'gaye',
    'milla': 'mila',
    'mili': 'mila',
    'mile': 'mila',
    'chahiye': 'chahiye',
    'chahie': 'chahiye',
    'chaheye': 'chahiye',
    'kyu': 'kyun',
    'q': 'kyun',
    'pls': 'please',
    'plz': 'please',
    'hlp': 'help',
    'msg': 'message',
    'tkt': 'ticket',
    'tiket': 'ticket',
    'acount': 'account',
    'acct': 'account',
    'logn': 'login',
    'otpi': 'otp',
    'signin': 'login',
    'subscrption': 'subscription',
    'subcription': 'subscription',
    'chllenge': 'challenge',
    'calback': 'callback',
    'callbak': 'callback',
    'btao': 'batao',
    'bta': 'batao',
    'chk': 'check',
    'updt': 'update',
    'updte': 'update',
    'wapas': 'wapas',
    'vapas': 'wapas',
    'vapasi': 'return',
    'wapasi': 'return',
    'nakli': 'fake',
    'asli': 'authentic',
    'expried': 'expired',
    'expir': 'expiry',
    'exp': 'expiry',
    'btch': 'batch',
    'suport': 'support',
    'custmer': 'customer',
    'prblm': 'problem',
    'isue': 'issue',
    'eror': 'error',
    'synch': 'sync',
    'syncing': 'sync',
    'synched': 'synced',
    'khrb': 'kharab',
    'dikha': 'show',
    'bhejo': 'send',
    'bheja': 'sent',
  };

  /// Normalizes whitespace, zero-width marks, and fullwidth ASCII while
  /// preserving Devanagari and original meaning.
  static String normalizeBasic(String text) {
    var out = text.replaceAll(_zeroWidthRegex, '').trim();
    // Fold fullwidth ASCII characters (FF01..FF5E -> 0021..007E).
    final buffer = StringBuffer();
    for (final rune in out.runes) {
      if (rune >= 0xFF01 && rune <= 0xFF5E) {
        buffer.writeCharCode(rune - 0xFEE0);
      } else if (rune == 0x3000) {
        buffer.write(' ');
      } else {
        buffer.writeCharCode(rune);
      }
    }
    out = buffer.toString();
    // Normalize Devanagari nukta composites that frequently appear in OCR.
    out = out
        .replaceAll('\u0958', '\u0915\u093C')
        .replaceAll('\u0959', '\u0916\u093C')
        .replaceAll('\u095A', '\u0917\u093C')
        .replaceAll('\u095B', '\u091C\u093C')
        .replaceAll('\u095C', '\u0921\u093C')
        .replaceAll('\u095D', '\u0922\u093C')
        .replaceAll('\u095E', '\u092B\u093C');
    return out.replaceAll(_multiSpaceRegex, ' ').trim();
  }

  static final List<MapEntry<String, String>> _sortedDevanagariAliases =
      (_devanagariTokenAliases.entries.toList()
        ..sort((a, b) => b.key.length.compareTo(a.key.length)));

  /// Normalizes text for deterministic intent & language token matching.
  static String normalizeForIntentMatching(String text) {
    var s = normalizeBasic(text);
    // Replace longest Devanagari tokens first using token-aware regex so shorter
    // prefixes (e.g. 'कॉल' inside 'कॉलबैक') never corrupt longer words.
    for (final entry in _sortedDevanagariAliases) {
      if (s.contains(entry.key)) {
        s = s.replaceAll(
          RegExp(
            '(?<![\\u0900-\\u097F])${RegExp.escape(entry.key)}(?![\\u0900-\\u097F])',
          ),
          ' ${entry.value} ',
        );
      }
    }
    s = s.toLowerCase();
    s = s.replaceAll("'", '');
    s = s.replaceAll(_nonWordKeepDevanagariRegex, ' ');
    s = s.replaceAll(_multiSpaceRegex, ' ').trim();
    if (s.isEmpty) return '';

    final tokens = s.split(' ');
    final normalizedTokens = <String>[];
    for (final tok in tokens) {
      if (tok.isEmpty) continue;
      normalizedTokens.add(_spellingVariants[tok] ?? tok);
    }
    return normalizedTokens.join(' ').replaceAll(_multiSpaceRegex, ' ').trim();
  }

  static bool containsDevanagari(String text) =>
      _devanagariRegex.hasMatch(text);
  static bool containsLatin(String text) => _latinLetterRegex.hasMatch(text);

  static ScriptComposition analyzeScripts(String text) {
    var devanagariCount = 0;
    var latinCount = 0;
    var otherLetterCount = 0;
    var digitCount = 0;

    for (final rune in text.runes) {
      if (rune >= 0x0900 && rune <= 0x097F) {
        devanagariCount++;
      } else if ((rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A)) {
        latinCount++;
      } else if (rune >= 0x30 && rune <= 0x39) {
        digitCount++;
      } else if (_isNonLatinNonDevanagariLetter(rune)) {
        otherLetterCount++;
      }
    }
    return ScriptComposition(
      devanagariChars: devanagariCount,
      latinChars: latinCount,
      otherLetterChars: otherLetterCount,
      digitChars: digitCount,
    );
  }

  static bool _isNonLatinNonDevanagariLetter(int rune) {
    // Arabic, Cyrillic, CJK, Hangul, Kana, Bengali/Tamil/Telugu/Gujarati/etc.
    if (rune >= 0x0370 && rune <= 0x052F) return true; // Greek, Cyrillic
    if (rune >= 0x0590 && rune <= 0x06FF) return true; // Hebrew, Arabic
    if (rune >= 0x0980 && rune <= 0x0DFF) return true; // Other Indic scripts
    if (rune >= 0x0E00 && rune <= 0x0E7F) return true; // Thai
    if (rune >= 0x3040 && rune <= 0x30FF) return true; // Japanese Kana
    if (rune >= 0x4E00 && rune <= 0x9FFF) return true; // CJK
    if (rune >= 0xAC00 && rune <= 0xD7AF) return true; // Hangul
    if (rune >= 0x00C0 && rune <= 0x024F) {
      return true; // Latin extended diacritics
    }
    return false;
  }
}

class ScriptComposition {
  const ScriptComposition({
    required this.devanagariChars,
    required this.latinChars,
    required this.otherLetterChars,
    required this.digitChars,
  });

  final int devanagariChars;
  final int latinChars;
  final int otherLetterChars;
  final int digitChars;

  int get totalLetters => devanagariChars + latinChars + otherLetterChars;
  bool get hasDevanagari => devanagariChars > 0;
  bool get hasLatin => latinChars > 0;
  bool get hasUnsupportedScript => otherLetterChars > 0;
}
