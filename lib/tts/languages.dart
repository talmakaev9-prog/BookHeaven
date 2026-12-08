/// Book languages the audiobook pipeline handles. Which providers can read
/// each one differs (see each provider's caps.languages); Kokoro covers the
/// first eight.
const kBookLanguages = ['en', 'ja', 'zh', 'es', 'fr', 'it', 'pt', 'hi', 'de', 'ru', 'ko', 'nl', 'pl', 'tr'];

/// Languages Kokoro speaks (BookHeaven and custom Kokoro servers).
const kKokoroLanguages = {'en', 'ja', 'zh', 'es', 'fr', 'it', 'pt', 'hi'};

/// BCP-47 locale used when a provider wants one.
const kLocales = {
  'en': 'en-US',
  'ja': 'ja-JP',
  'zh': 'zh-CN',
  'es': 'es-ES',
  'fr': 'fr-FR',
  'it': 'it-IT',
  'pt': 'pt-BR',
  'hi': 'hi-IN',
  'de': 'de-DE',
  'ru': 'ru-RU',
  'ko': 'ko-KR',
  'nl': 'nl-NL',
  'pl': 'pl-PL',
  'tr': 'tr-TR',
};

String localeFor(String lang) => kLocales[lang] ?? 'en-US';

/// 'en-GB' / 'en_US' / 'cmn-CN' -> 'en' / 'en' / 'zh'.
String langOfLocale(String locale) {
  final l = locale.toLowerCase().split(RegExp('[-_]')).first;
  return switch (l) {
    'cmn' || 'yue' => 'zh',
    'nb' || 'nn' => 'no',
    _ => l,
  };
}

/// Short sentence per language for voice previews.
const kPreviewText = {
  'en': 'The rain had stopped by midnight, and the old library finally fell quiet. She opened the book and began to read.',
  'ja': '真夜中には雨もやみ、古い図書館はようやく静かになった。彼女は本を開き、読み始めた。',
  'zh': '午夜时分雨停了，老图书馆终于安静下来。她打开书，开始读了起来。',
  'es': 'A medianoche había dejado de llover y la vieja biblioteca por fin quedó en silencio. Abrió el libro y empezó a leer.',
  'fr': 'À minuit, la pluie avait cessé et la vieille bibliothèque était enfin silencieuse. Elle ouvrit le livre et commença à lire.',
  'it': 'A mezzanotte la pioggia era cessata e la vecchia biblioteca era finalmente silenziosa. Aprì il libro e cominciò a leggere.',
  'pt': 'À meia-noite a chuva tinha parado e a velha biblioteca finalmente ficou em silêncio. Ela abriu o livro e começou a ler.',
  'hi': 'आधी रात तक बारिश रुक गई थी, और पुराना पुस्तकालय आखिरकार शांत हो गया। उसने किताब खोली और पढ़ना शुरू किया।',
  'de': 'Um Mitternacht hatte der Regen aufgehört, und die alte Bibliothek wurde endlich still. Sie schlug das Buch auf und begann zu lesen.',
  'ru': 'К полуночи дождь прекратился, и старая библиотека наконец затихла. Она открыла книгу и начала читать.',
  'ko': '자정이 되자 비가 그쳤고, 오래된 도서관은 마침내 조용해졌다. 그녀는 책을 펴고 읽기 시작했다.',
  'nl': 'Tegen middernacht was de regen gestopt en werd de oude bibliotheek eindelijk stil. Ze sloeg het boek open en begon te lezen.',
  'pl': 'O północy deszcz ustał, a stara biblioteka wreszcie ucichła. Otworzyła książkę i zaczęła czytać.',
  'tr': 'Gece yarısı yağmur durmuştu ve eski kütüphane sonunda sessizleşti. Kitabı açtı ve okumaya başladı.',
};

String previewTextFor(String lang) => kPreviewText[lang] ?? kPreviewText['en']!;
