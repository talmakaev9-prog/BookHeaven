/// Japanese de-inflection (rule-based, over-generates; the dictionary decides).
/// English lemmatisation rules and a Russian suffix stripper for fallback.
library;

const _u = ['う', 'く', 'ぐ', 'す', 'つ', 'ぬ', 'ぶ', 'む', 'る'];
const _i = ['い', 'き', 'ぎ', 'し', 'ち', 'に', 'び', 'み', 'り'];
const _a = ['わ', 'か', 'が', 'さ', 'た', 'な', 'ば', 'ま', 'ら'];
const _e = ['え', 'け', 'げ', 'せ', 'て', 'ね', 'べ', 'め', 'れ'];
const _o = ['お', 'こ', 'ご', 'そ', 'と', 'の', 'ぼ', 'も', 'ろ'];

final List<(String, String)> _jaRules = _buildJaRules();

List<(String, String)> _buildJaRules() {
  final r = <(String, String)>[];
  void rows(List<String> from, String suffix) {
    for (var k = 0; k < _u.length; k++) {
      r.add(('${from[k]}$suffix', _u[k]));
    }
  }

  for (final s in ['ます', 'ました', 'ません', 'ませんでした', 'ましょう', 'まして', 'たい', 'たかった', 'たくない', 'たくて', 'たがる', 'なさい', 'そう']) {
    rows(_i, s);
    r.add((s, 'る'));
  }
  for (final s in ['ない', 'なかった', 'なくて', 'なければ', 'ず', 'ずに', 'ぬ', 'れる', 'せる', 'れた', 'せた', 'れない', 'せない']) {
    rows(_a, s);
  }
  for (final s in ['ない', 'なかった', 'なくて', 'なければ', 'ず', 'ずに', 'られる', 'させる', 'られた', 'させた', 'よう', 'れば', 'ろ', 'よ']) {
    r.add((s, 'る'));
  }
  rows(_e, 'る'); // potential: 書ける -> 書く
  rows(_e, 'ば'); // conditional
  rows(_e, 'た'); // potential past (rough)
  rows(_o, 'う'); // volitional
  // te / ta forms and friends
  for (final tail in ['', 'は', 'も', 'いる', 'いた', 'います', 'る', 'た', 'ら', 'り', 'しまう', 'しまった', 'おく', 'ください']) {
    for (final t in ['て', 'た']) {
      final d = t == 'て' ? 'で' : 'だ';
      final suffixT = t == 'た' && tail.isNotEmpty && tail != 'ら' && tail != 'り' ? null : '$t$tail';
      final suffixD = t == 'た' && tail.isNotEmpty && tail != 'ら' && tail != 'り' ? null : '$d$tail';
      if (suffixT != null) {
        for (final base in ['う', 'つ', 'る', 'く']) {
          r.add(('っ$suffixT', base));
        }
        r.add(('い$suffixT', 'く'));
        r.add(('し$suffixT', 'す'));
        r.add(('し$suffixT', 'する'));
        r.add((suffixT, 'る'));
        r.add(('き$suffixT', 'くる'));
        r.add(('来$suffixT', '来る'));
      }
      if (suffixD != null) {
        for (final base in ['む', 'ぶ', 'ぬ']) {
          r.add(('ん$suffixD', base));
        }
        r.add(('い$suffixD', 'ぐ'));
      }
    }
  }
  for (final s in ['ちゃう', 'ちゃった']) {
    for (final base in ['う', 'つ', 'る']) {
      r.add(('っ$s', base));
    }
    r.add(('い$s', 'く'));
    r.add((s, 'る'));
  }
  // する / くる
  for (final s in ['します', 'しました', 'しない', 'しなかった', 'した', 'して', 'される', 'された', 'させる', 'しよう', 'すれば', 'しろ']) {
    r.add((s, 'する'));
  }
  for (final s in ['きます', 'きました', 'こない', 'こなかった', 'きた', 'きて', 'こよう', 'くれば', 'こい']) {
    r.add((s, 'くる'));
  }
  for (final s in ['来ます', '来ました', '来ない', '来なかった', '来た', '来て', '来よう', '来れば']) {
    r.add((s, '来る'));
  }
  // i-adjectives
  for (final s in ['く', 'かった', 'くない', 'くなかった', 'くて', 'ければ', 'さ', 'そう', 'すぎる', 'かろう', 'かったら', 'き']) {
    r.add((s, 'い'));
  }
  // na-adjective / copula endings
  for (final s in ['な', 'に', 'だ', 'です', 'だった', 'でした', 'で']) {
    r.add((s, ''));
  }
  return r;
}

/// Possible dictionary forms of [word] (not including [word] itself).
List<String> deinflectJapanese(String word, {int depth = 2}) {
  final out = <String>{};
  var frontier = {word};
  for (var d = 0; d < depth; d++) {
    final next = <String>{};
    for (final w in frontier) {
      for (final (from, to) in _jaRules) {
        if (w.length > from.length && w.endsWith(from)) {
          final c = w.substring(0, w.length - from.length) + to;
          if (c.isNotEmpty && c != word && out.add(c)) next.add(c);
        } else if (w == from && to.isNotEmpty && w != to) {
          // e.g. "した" alone -> "する"
          if (out.add(to)) next.add(to);
        }
      }
    }
    frontier = next;
    if (frontier.isEmpty) break;
  }
  return out.toList();
}

const _enIrregular = {
  'was': 'be', 'were': 'be', 'been': 'be', 'is': 'be', 'are': 'be', 'am': 'be',
  'had': 'have', 'has': 'have', 'did': 'do', 'does': 'do', 'done': 'do',
  'went': 'go', 'gone': 'go', 'ran': 'run', 'saw': 'see', 'seen': 'see', 'came': 'come',
  'took': 'take', 'taken': 'take', 'made': 'make', 'said': 'say', 'got': 'get', 'gotten': 'get',
  'knew': 'know', 'known': 'know', 'thought': 'think', 'told': 'tell', 'found': 'find', 'gave': 'give',
  'given': 'give', 'felt': 'feel', 'left': 'leave', 'brought': 'bring', 'began': 'begin', 'begun': 'begin',
  'kept': 'keep', 'held': 'hold', 'stood': 'stand', 'heard': 'hear', 'meant': 'mean', 'met': 'meet',
  'paid': 'pay', 'sat': 'sit', 'spoke': 'speak', 'spoken': 'speak', 'lay': 'lie', 'led': 'lead',
  'grew': 'grow', 'grown': 'grow', 'lost': 'lose', 'fell': 'fall', 'fallen': 'fall', 'sent': 'send',
  'built': 'build', 'understood': 'understand', 'drew': 'draw', 'drawn': 'draw', 'broke': 'break',
  'broken': 'break', 'spent': 'spend', 'rose': 'rise', 'risen': 'rise', 'drove': 'drive', 'driven': 'drive',
  'bought': 'buy', 'wore': 'wear', 'worn': 'wear', 'chose': 'choose', 'chosen': 'choose', 'ate': 'eat',
  'eaten': 'eat', 'wrote': 'write', 'written': 'write', 'flew': 'fly', 'flown': 'fly', 'threw': 'throw',
  'thrown': 'throw', 'caught': 'catch', 'fought': 'fight', 'taught': 'teach', 'sold': 'sell', 'slept': 'sleep',
  'men': 'man', 'women': 'woman', 'children': 'child', 'feet': 'foot', 'teeth': 'tooth', 'mice': 'mouse',
  'better': 'good', 'best': 'good', 'worse': 'bad', 'worst': 'bad',
};

List<String> lemmatizeEnglish(String w) {
  final s = w.toLowerCase();
  final out = <String>{};
  final irr = _enIrregular[s];
  if (irr != null) out.add(irr);
  void add(String x) {
    if (x.length >= 2) out.add(x);
  }

  if (s.endsWith("'s")) add(s.substring(0, s.length - 2));
  if (s.endsWith('ies')) add('${s.substring(0, s.length - 3)}y');
  if (s.endsWith('es')) add(s.substring(0, s.length - 2));
  if (s.endsWith('s') && !s.endsWith('ss')) add(s.substring(0, s.length - 1));
  if (s.endsWith('ied')) add('${s.substring(0, s.length - 3)}y');
  if (s.endsWith('ed')) {
    final st = s.substring(0, s.length - 2);
    add(st);
    add('${st}e');
    if (st.length > 2 && st[st.length - 1] == st[st.length - 2]) add(st.substring(0, st.length - 1));
  }
  if (s.endsWith('ing')) {
    final st = s.substring(0, s.length - 3);
    add(st);
    add('${st}e');
    if (st.length > 2 && st[st.length - 1] == st[st.length - 2]) add(st.substring(0, st.length - 1));
  }
  if (s.endsWith('ier')) add('${s.substring(0, s.length - 3)}y');
  if (s.endsWith('iest')) add('${s.substring(0, s.length - 4)}y');
  if (s.endsWith('er')) add(s.substring(0, s.length - 2));
  if (s.endsWith('est')) add(s.substring(0, s.length - 3));
  if (s.endsWith('ly')) add(s.substring(0, s.length - 2));
  out.remove(s);
  return out.toList();
}

const _ruEndings = [
  'иями', 'ями', 'ами', 'ого', 'его', 'ому', 'ему', 'ыми', 'ими', 'ешь', 'ишь', 'ете', 'ите', 'ться', 'тся', 'ала', 'яла',
  'ила', 'ела', 'ало', 'ило', 'али', 'или', 'ают', 'яют', 'уют', 'ают', 'ает', 'ует', 'ое', 'ее', 'ые', 'ие', 'ый', 'ий',
  'ой', 'ая', 'яя', 'ую', 'юю', 'ом', 'ем', 'ам', 'ям', 'ах', 'ях', 'ов', 'ев', 'ей', 'ть', 'ла', 'ло', 'ли', 'ют', 'ут',
  'ет', 'ит', 'а', 'я', 'о', 'е', 'ы', 'и', 'у', 'ю', 'ь', 'й', 'л',
];

/// Candidate stems for a Russian word (used for a prefix search when the
/// dictionary has no form table).
List<String> russianStems(String w) {
  final s = w.toLowerCase().replaceAll('ё', 'е');
  final out = <String>[];
  for (final e in _ruEndings) {
    if (s.length - e.length >= 3 && s.endsWith(e)) out.add(s.substring(0, s.length - e.length));
  }
  return out;
}

String stripStress(String s) => s.replaceAll(RegExp('[̀́]'), '');

/// "ni3 hao3" -> "nǐ hǎo"
String pinyinMarks(String numbered) {
  const marks = {
    'a': ['ā', 'á', 'ǎ', 'à'],
    'e': ['ē', 'é', 'ě', 'è'],
    'i': ['ī', 'í', 'ǐ', 'ì'],
    'o': ['ō', 'ó', 'ǒ', 'ò'],
    'u': ['ū', 'ú', 'ǔ', 'ù'],
    'ü': ['ǖ', 'ǘ', 'ǚ', 'ǜ'],
  };
  String one(String syl) {
    var s = syl.replaceAll('u:', 'ü').replaceAll('v', 'ü');
    final m = RegExp(r'^([a-zü]+)([1-5])$', caseSensitive: false).firstMatch(s);
    if (m == null) return s;
    final body = m.group(1)!;
    final tone = int.parse(m.group(2)!);
    if (tone == 5) return body;
    final lower = body.toLowerCase();
    int idx;
    if (lower.contains('a')) {
      idx = lower.indexOf('a');
    } else if (lower.contains('e')) {
      idx = lower.indexOf('e');
    } else if (lower.contains('ou')) {
      idx = lower.indexOf('o');
    } else {
      idx = -1;
      for (var k = lower.length - 1; k >= 0; k--) {
        if ('aeiouü'.contains(lower[k])) {
          idx = k;
          break;
        }
      }
    }
    if (idx < 0) return body;
    final v = lower[idx];
    final rep = marks[v]![tone - 1];
    return body.substring(0, idx) + rep + body.substring(idx + 1);
  }

  return numbered.split(' ').map(one).join(' ');
}
