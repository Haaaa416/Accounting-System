/// 金額欄位的簡單計算：支援 + − × ÷ 和括號，例如「120+45」「3*85」「(500-20)/2」。
/// 結果四捨五入成整數；算式不完整或結果不是正數時回傳 null。
int? evaluateAmount(String input) {
  final text = input
      .replaceAll(' ', '')
      .replaceAll(',', '')
      .replaceAll('×', '*')
      .replaceAll('x', '*')
      .replaceAll('X', '*')
      .replaceAll('÷', '/')
      .replaceAll('−', '-');
  if (text.isEmpty) return null;
  final parser = _Parser(text);
  try {
    final value = parser.parseExpression();
    if (!parser.done) return null;
    if (value.isNaN || value.isInfinite) return null;
    final rounded = value.round();
    return rounded > 0 ? rounded : null;
  } on FormatException {
    return null;
  }
}

/// 輸入的內容是不是算式（而不只是一個數字），用來決定要不要顯示「= 結果」
bool looksLikeExpression(String input) =>
    RegExp(r'[+\-*/×÷x()]').hasMatch(input.trim().replaceFirst(RegExp(r'^-'), ''));

/// 遞迴下降解析器：expression = term (('+'|'-') term)*
///                   term = factor (('*'|'/') factor)*
///                   factor = number | '(' expression ')' | '-' factor
class _Parser {
  _Parser(this.s);

  final String s;
  int i = 0;
  int _depth = 0;

  bool get done => i >= s.length;

  String? get _peek => done ? null : s[i];

  double parseExpression() {
    var v = _term();
    while (_peek == '+' || _peek == '-') {
      final op = s[i++];
      final r = _term();
      v = op == '+' ? v + r : v - r;
    }
    return v;
  }

  double _term() {
    var v = _factor();
    while (_peek == '*' || _peek == '/') {
      final op = s[i++];
      final r = _factor();
      if (op == '/' && r == 0) throw const FormatException('除以零');
      v = op == '*' ? v * r : v / r;
    }
    return v;
  }

  double _factor() {
    if (_peek == '-') {
      i++;
      return -_factor();
    }
    if (_peek == '(') {
      if (++_depth > 20) throw const FormatException('括號太多層');
      i++;
      final v = parseExpression();
      if (_peek != ')') throw const FormatException('缺少右括號');
      i++;
      _depth--;
      return v;
    }
    final start = i;
    while (!done && RegExp(r'[0-9.]').hasMatch(s[i])) {
      i++;
    }
    if (start == i) throw const FormatException('缺少數字');
    final n = double.tryParse(s.substring(start, i));
    if (n == null) throw const FormatException('數字格式錯誤');
    return n;
  }
}
