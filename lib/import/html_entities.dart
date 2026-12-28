// HTML / XHTML 实体解码（EPUB 导入、Markdown 导入共用的公共部分）。

const Map<String, String> _named = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'ensp': ' ',
  'emsp': '　',
  'thinsp': ' ',
  'shy': '',
  'zwj': '',
  'zwnj': '',
  'mdash': '—',
  'ndash': '–',
  'hellip': '…',
  'lsquo': '‘',
  'rsquo': '’',
  'ldquo': '“',
  'rdquo': '”',
  'laquo': '«',
  'raquo': '»',
  'lsaquo': '‹',
  'rsaquo': '›',
  'bull': '•',
  'middot': '·',
  'copy': '©',
  'reg': '®',
  'trade': '™',
  'deg': '°',
  'plusmn': '±',
  'times': '×',
  'divide': '÷',
  'frac12': '½',
  'frac14': '¼',
  'frac34': '¾',
  'sup2': '²',
  'sup3': '³',
  'micro': 'µ',
  'para': '¶',
  'sect': '§',
  'dagger': '†',
  'Dagger': '‡',
  'permil': '‰',
  'prime': '′',
  'Prime': '″',
  'larr': '←',
  'rarr': '→',
  'uarr': '↑',
  'darr': '↓',
  'harr': '↔',
  'euro': '€',
  'pound': '£',
  'yen': '¥',
  'cent': '¢',
  'curren': '¤',
  'iexcl': '¡',
  'iquest': '¿',
  'ordf': 'ª',
  'ordm': 'º',
  'not': '¬',
  'macr': '¯',
  'acute': '´',
  'cedil': '¸',
  'uml': '¨',
  'szlig': 'ß',
  'agrave': 'à',
  'aacute': 'á',
  'acirc': 'â',
  'atilde': 'ã',
  'auml': 'ä',
  'aring': 'å',
  'aelig': 'æ',
  'ccedil': 'ç',
  'egrave': 'è',
  'eacute': 'é',
  'ecirc': 'ê',
  'euml': 'ë',
  'igrave': 'ì',
  'iacute': 'í',
  'icirc': 'î',
  'iuml': 'ï',
  'ntilde': 'ñ',
  'ograve': 'ò',
  'oacute': 'ó',
  'ocirc': 'ô',
  'otilde': 'õ',
  'ouml': 'ö',
  'oslash': 'ø',
  'ugrave': 'ù',
  'uacute': 'ú',
  'ucirc': 'û',
  'uuml': 'ü',
  'yacute': 'ý',
  'yuml': 'ÿ',
  'alpha': 'α',
  'beta': 'β',
  'gamma': 'γ',
  'delta': 'δ',
  'epsilon': 'ε',
  'zeta': 'ζ',
  'eta': 'η',
  'theta': 'θ',
  'lambda': 'λ',
  'mu': 'μ',
  'pi': 'π',
  'rho': 'ρ',
  'sigma': 'σ',
  'tau': 'τ',
  'phi': 'φ',
  'chi': 'χ',
  'psi': 'ψ',
  'omega': 'ω',
};

final RegExp _entityPattern = RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]{1,31});');

/// 把 HTML 命名实体（`&mdash;` `&hellip;` `&ldquo;` …）与数字实体
/// （`&#8212;` `&#x2014;`）解成对应字符；认不出的保持原样。
///
/// 以前只认 `&nbsp; &amp; &lt; &gt; &quot; &apos;` 和数字实体，
/// 正文里的 `&mdash;` `&hellip;` 之类会原样留在书上。
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(_entityPattern, (m) {
    final body = m.group(1)!;
    if (body.startsWith('#')) {
      final isHex = body.length > 1 && (body[1] == 'x' || body[1] == 'X');
      final code = isHex
          ? int.tryParse(body.substring(2), radix: 16)
          : int.tryParse(body.substring(1));
      if (code == null || code <= 0 || code > 0x10FFFF) return m.group(0)!;
      return String.fromCharCode(code);
    }
    return _named[body] ?? _named[body.toLowerCase()] ?? m.group(0)!;
  });
}