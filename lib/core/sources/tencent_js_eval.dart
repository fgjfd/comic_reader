/// 纯 Dart 的简化 JS 表达式求值器，用于解析腾讯动漫页面的 nonce 表达式。
///
/// 支持字符串拼接、数字运算、三元表达式、字符串常用方法、Math/parseInt 等，
/// 并按网页环境模拟 window/document 常量（与 Python 版 `plugin_support/js.py` 对齐）。
library;

class TencentJsEvalException implements Exception {
  final String message;
  const TencentJsEvalException(this.message);

  @override
  String toString() => message;
}

String evalTencentNonceExpr(String expression) {
  final value = _Parser(expression)._parseAll();
  return _jsString(value);
}

/// 将任意 JS 值转为字符串（同 JS String(...)）。
String _jsString(dynamic v) {
  if (v == null) return 'undefined';
  if (v is bool) return v ? 'true' : 'false';
  if (v is String) return v;
  if (v is num) {
    if (v is int) return v.toString();
    final d = v.toDouble();
    if (d.isFinite && d == d.roundToDouble()) return d.toInt().toString();
    return d.toString();
  }
  if (v is _JsMock) return v.kind == 'collection' ? '[object Object]' : '1';
  if (v is _JsCallable) return 'function';
  return v.toString();
}

double _jsNumber(dynamic v) {
  if (v == null) return double.nan;
  if (v is bool) return v ? 1 : 0;
  if (v is num) return v.toDouble();
  if (v is _JsMock) return 1;
  if (v is String) {
    final t = v.trim();
    if (t.isEmpty) return 0;
    return double.tryParse(t) ?? double.nan;
  }
  return double.nan;
}

bool _jsTruthy(dynamic v) {
  if (v == null) return false;
  if (v is bool) return v;
  if (v is num) return v != 0 && !v.isNaN;
  if (v is String) return v.isNotEmpty;
  return true;
}

dynamic _jsAdd(dynamic a, dynamic b) {
  if (a is String || b is String) return _jsString(a) + _jsString(b);
  return _jsNumber(a) + _jsNumber(b);
}

dynamic _toJsNumberValue(double d) {
  if (d.isFinite && d == d.roundToDouble()) return d.toInt();
  return d;
}

class _JsMock {
  final String kind;
  final Map<String, dynamic> props;
  const _JsMock(this.kind, [this.props = const {}]);
}

class _JsCallable {
  final String name;
  const _JsCallable(this.name);
}

class _Parser {
  final String s;
  int pos = 0;
  _Parser(this.s);

  dynamic _parseAll() {
    final v = _parseExpression();
    _skipWs();
    if (pos < s.length) {
      throw TencentJsEvalException('不支持的 JS 表达式片段: ${s.substring(pos)}');
    }
    return v;
  }

  void _skipWs() {
    while (pos < s.length) {
      final c = s.codeUnitAt(pos);
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        pos++;
      } else {
        break;
      }
    }
  }

  String? _peekOp(List<String> ops) {
    _skipWs();
    for (final op in ops) {
      if (s.startsWith(op, pos)) return op;
    }
    return null;
  }

  dynamic _parseExpression() => _parseTernary();

  dynamic _parseTernary() {
    final cond = _parseOr();
    _skipWs();
    if (pos < s.length && s[pos] == '?') {
      pos++;
      final a = _parseExpression();
      _skipWs();
      if (pos >= s.length || s[pos] != ':') {
        throw const TencentJsEvalException('三元表达式缺少 :');
      }
      pos++;
      final b = _parseExpression();
      return _jsTruthy(cond) ? a : b;
    }
    return cond;
  }

  dynamic _parseOr() {
    var v = _parseAnd();
    while (true) {
      _skipWs();
      if (s.startsWith('||', pos)) {
        pos += 2;
        final r = _parseAnd();
        v = _jsTruthy(v) ? v : r;
      } else {
        return v;
      }
    }
  }

  dynamic _parseAnd() {
    var v = _parseBitOr();
    while (true) {
      _skipWs();
      if (s.startsWith('&&', pos)) {
        pos += 2;
        final r = _parseBitOr();
        v = _jsTruthy(v) ? r : v;
      } else {
        return v;
      }
    }
  }

  dynamic _parseBitOr() {
    var v = _parseBitXor();
    while (true) {
      final op = _peekOp(['|']);
      if (op == null || s.startsWith('||', pos)) return v;
      pos += 1;
      final r = _parseBitXor();
      v = _jsNumber(v).toInt() | _jsNumber(r).toInt();
    }
  }

  dynamic _parseBitXor() {
    var v = _parseBitAnd();
    while (true) {
      final op = _peekOp(['^']);
      if (op == null) return v;
      pos += 1;
      final r = _parseBitAnd();
      v = _jsNumber(v).toInt() ^ _jsNumber(r).toInt();
    }
  }

  dynamic _parseBitAnd() {
    var v = _parseEquality();
    while (true) {
      final op = _peekOp(['&']);
      if (op == null || s.startsWith('&&', pos)) return v;
      pos += 1;
      final r = _parseEquality();
      v = _jsNumber(v).toInt() & _jsNumber(r).toInt();
    }
  }

  dynamic _parseEquality() {
    var v = _parseRelational();
    while (true) {
      String? op;
      for (final candidate in const ['===', '!==', '==', '!=']) {
        if (s.startsWith(candidate, pos)) {
          op = candidate;
          break;
        }
      }
      if (op == null) return v;
      pos += op.length;
      final r = _parseRelational();
      final equal = _looseEqual(v, r);
      v = op.startsWith('!') ? !equal : equal;
    }
  }

  bool _looseEqual(dynamic a, dynamic b) {
    if (identical(a, b)) return true;
    if (a == null && b == null) return true;
    if (a is String && b is String) return a == b;
    if (a is bool || b is bool) return _jsTruthy(a) == _jsTruthy(b);
    if (a is num || b is num || a is String || b is String) {
      final na = _jsNumber(a);
      final nb = _jsNumber(b);
      if (na.isNaN || nb.isNaN) return false;
      return na == nb;
    }
    return a == b;
  }

  dynamic _parseRelational() {
    var v = _parseShift();
    while (true) {
      String? op;
      for (final candidate in const ['<=', '>=', '<', '>']) {
        if (s.startsWith(candidate, pos)) {
          op = candidate;
          break;
        }
      }
      if (op == null) return v;
      pos += op.length;
      final r = _parseShift();
      if (v is String && r is String) {
        final c = v.compareTo(r);
        v = switch (op) {
          '<' => c < 0,
          '<=' => c <= 0,
          '>' => c > 0,
          _ => c >= 0,
        };
      } else {
        final a = _jsNumber(v);
        final b = _jsNumber(r);
        v = switch (op) {
          '<' => a < b,
          '<=' => a <= b,
          '>' => a > b,
          _ => a >= b,
        };
      }
    }
  }

  dynamic _parseShift() {
    var v = _parseAdditive();
    while (true) {
      String? op;
      for (final candidate in const ['>>>', '<<', '>>']) {
        if (s.startsWith(candidate, pos)) {
          op = candidate;
          break;
        }
      }
      if (op == null) return v;
      pos += op.length;
      final r = _parseAdditive();
      final a = _jsNumber(v).toInt();
      final b = _jsNumber(r).toInt();
      v = switch (op) {
        '<<' => a << b,
        '>>' => a >> b,
        _ => (a & 0xFFFFFFFF) >> b,
      };
    }
  }

  dynamic _parseAdditive() {
    var v = _parseMultiplicative();
    while (true) {
      _skipWs();
      if (s.startsWith('++', pos) || s.startsWith('--', pos)) return v;
      if (pos < s.length && (s[pos] == '+' || s[pos] == '-')) {
        final op = s[pos++];
        final r = _parseMultiplicative();
        if (op == '+') {
          v = _jsAdd(v, r);
        } else {
          v = _toJsNumberValue(_jsNumber(v) - _jsNumber(r));
        }
      } else {
        return v;
      }
    }
  }

  dynamic _parseMultiplicative() {
    var v = _parseUnary();
    while (true) {
      _skipWs();
      if (pos >= s.length) return v;
      final ch = s[pos];
      if (ch != '*' && ch != '/' && ch != '%') return v;
      if (ch == '*' && pos + 1 < s.length && s[pos + 1] == '*') {
        // 幂运算
        pos += 2;
        final r = _parseUnary();
        v = _toJsNumberValue(_pow(_jsNumber(v), _jsNumber(r)));
        continue;
      }
      pos++;
      final r = _parseUnary();
      final a = _jsNumber(v);
      final b = _jsNumber(r);
      if (ch == '*') {
        v = _toJsNumberValue(a * b);
      } else if (ch == '/') {
        v = _toJsNumberValue(a / b);
      } else {
        v = _toJsNumberValue(a % b);
      }
    }
  }

  double _pow(double a, double b) {
    if (b == b.roundToDouble()) {
      var result = 1.0;
      final n = b.abs().toInt();
      for (var i = 0; i < n; i++) {
        result *= a;
      }
      return b < 0 ? 1 / result : result;
    }
    return _mathPow(a, b);
  }

  double _mathPow(double a, double b) {
    // 简单指数（非整数场景极少出现）
    if (b == 0) return 1;
    if (a == 0) return 0;
    return _exp(b * _log(a));
  }

  double _exp(double x) {
    var sum = 1.0;
    var term = 1.0;
    for (var i = 1; i < 30; i++) {
      term *= x / i;
      sum += term;
    }
    return sum;
  }

  double _log(double x) {
    // 大范围/精度足够用于 nonce 表达式
    var y = 0.0;
    while (x > 2) {
      x /= 2;
      y += 0.6931471805599453;
    }
    while (x < 0.5) {
      x *= 2;
      y -= 0.6931471805599453;
    }
    final z = (x - 1) / (x + 1);
    var z2 = z * z;
    var term = z;
    var sum = 0.0;
    for (var i = 1; i < 60; i += 2) {
      sum += term / i;
      term *= z2;
    }
    return y + 2 * sum;
  }

  dynamic _parseUnary() {
    _skipWs();
    if (pos >= s.length) {
      throw const TencentJsEvalException('表达式意外结束');
    }
    final ch = s[pos];
    if (ch == '!') {
      pos++;
      return !_jsTruthy(_parseUnary());
    }
    if (ch == '~') {
      pos++;
      return ~_jsNumber(_parseUnary()).toInt();
    }
    if (ch == '+') {
      if (pos + 1 < s.length && s[pos + 1] == '+') {
        throw const TencentJsEvalException('不支持自增运算符');
      }
      pos++;
      return _toJsNumberValue(_jsNumber(_parseUnary()));
    }
    if (ch == '-') {
      if (pos + 1 < s.length && s[pos + 1] == '-') {
        throw const TencentJsEvalException('不支持自减运算符');
      }
      pos++;
      return _toJsNumberValue(-_jsNumber(_parseUnary()));
    }
    return _parsePostfix();
  }

  dynamic _parsePostfix() {
    dynamic value = _parsePrimary();
    while (true) {
      _skipWs();
      if (pos >= s.length) return value;
      if (s[pos] == '.') {
        pos++;
        _skipWs();
        final name = _readIdentifier();
        _skipWs();
        if (pos < s.length && s[pos] == '(') {
          pos++;
          final args = _parseArgs();
          value = _callMember(value, name, args);
        } else {
          value = _getMember(value, name);
        }
      } else if (s[pos] == '(') {
        pos++;
        final args = _parseArgs();
        value = _callValue(value, args);
      } else if (s[pos] == '[') {
        pos++;
        final idx = _parseExpression();
        _skipWs();
        if (pos >= s.length || s[pos] != ']') {
          throw const TencentJsEvalException('下标表达式缺少 ]');
        }
        pos++;
        value = _getMember(value, _jsString(idx));
      } else {
        return value;
      }
    }
  }

  List<dynamic> _parseArgs() {
    final args = <dynamic>[];
    _skipWs();
    if (pos < s.length && s[pos] == ')') {
      pos++;
      return args;
    }
    while (true) {
      args.add(_parseExpression());
      _skipWs();
      if (pos >= s.length) {
        throw const TencentJsEvalException('函数调用缺少 )');
      }
      if (s[pos] == ',') {
        pos++;
        _skipWs();
        if (pos < s.length && s[pos] == ')') {
          pos++;
          return args; // 允许尾随逗号
        }
        continue;
      }
      if (s[pos] == ')') {
        pos++;
        return args;
      }
      throw TencentJsEvalException('函数调用参数解析失败: ${s.substring(pos)}');
    }
  }

  dynamic _getMember(dynamic target, String name) {
    if (target is String) {
      if (name == 'length') return target.length;
      if (name == 'constructor') return const _JsMock('none');
      throw TencentJsEvalException('不支持的字符串属性: $name');
    }
    if (target is List) {
      if (name == 'length') return target.length;
      throw TencentJsEvalException('不支持的数组属性: $name');
    }
    if (target is _JsMock) {
      if (target.kind == 'window') return 1;
      if (target.kind == 'document') {
        if (const [
          'children',
          'documentElement',
          'body',
          'head',
        ].contains(name)) {
          return 1;
        }
        if (name == 'length') return 1;
        throw TencentJsEvalException('不支持的 document 属性: $name');
      }
      if (target.kind == 'collection') {
        if (name == 'length') return target.props['length'] ?? 0;
        return 0;
      }
      if (target.props.containsKey(name)) return target.props[name];
      return 0;
    }
    throw TencentJsEvalException('无法读取属性 $name');
  }

  dynamic _callMember(dynamic target, String name, List<dynamic> args) {
    if (target is String) {
      switch (name) {
        case 'charCodeAt':
          final index = args.isEmpty ? 0 : _jsNumber(args[0]).toInt();
          return (index >= 0 && index < target.length)
              ? target.codeUnitAt(index)
              : double.nan;
        case 'charAt':
          final index = args.isEmpty ? 0 : _jsNumber(args[0]).toInt();
          return (index >= 0 && index < target.length)
              ? target.substring(index, index + 1)
              : '';
        case 'substring':
          final start = args.isEmpty ? 0 : _jsNumber(args[0]).toInt();
          final end = args.length > 1
              ? _jsNumber(args[1]).toInt()
              : target.length;
          final a = start.clamp(0, target.length);
          final b = end.clamp(0, target.length);
          return a <= b ? target.substring(a, b) : target.substring(b, a);
        case 'substr':
          final start = args.isEmpty ? 0 : _jsNumber(args[0]).toInt();
          final len = args.length > 1 ? _jsNumber(args[1]).toInt() : null;
          final a = start.clamp(0, target.length);
          final b = len == null
              ? target.length
              : (a + len).clamp(0, target.length);
          return target.substring(a, b);
        case 'slice':
          var a = args.isEmpty ? 0 : _jsNumber(args[0]).toInt();
          var b = args.length > 1 ? _jsNumber(args[1]).toInt() : target.length;
          if (a < 0) a = (target.length + a).clamp(0, target.length);
          if (b < 0) b = (target.length + b).clamp(0, target.length);
          a = a.clamp(0, target.length);
          b = b.clamp(0, target.length);
          return a <= b ? target.substring(a, b) : '';
        case 'toUpperCase':
          return target.toUpperCase();
        case 'toLowerCase':
          return target.toLowerCase();
        case 'toString':
        case 'valueOf':
          return target;
        default:
          throw TencentJsEvalException('不支持的字符串方法: $name');
      }
    }
    if (target is _JsMock) {
      if (target.kind == 'Math') {
        final nums = args.map(_jsNumber).toList();
        switch (name) {
          case 'floor':
            return nums.isEmpty ? double.nan : nums.first.floor();
          case 'ceil':
            return nums.isEmpty ? double.nan : nums.first.ceil();
          case 'round':
            return nums.isEmpty ? double.nan : (nums.first + 0.5).floor();
          case 'abs':
            return nums.isEmpty ? double.nan : nums.first.abs();
          case 'max':
            return nums.isEmpty
                ? double.negativeInfinity
                : nums.reduce((a, b) => a > b ? a : b);
          case 'min':
            return nums.isEmpty
                ? double.infinity
                : nums.reduce((a, b) => a < b ? a : b);
          case 'pow':
            return nums.length >= 2 ? _pow(nums[0], nums[1]) : double.nan;
          default:
            throw TencentJsEvalException('不支持的 Math 方法: $name');
        }
      }
      if (target.kind == 'String' && name == 'fromCharCode') {
        final buffer = StringBuffer();
        for (final a in args) {
          buffer.writeCharCode(_jsNumber(a).toInt() & 0xFFFF);
        }
        return buffer.toString();
      }
      if (target.kind == 'document') {
        if (name == 'getElementsByTagName') {
          final tag = args.isEmpty ? '' : _jsString(args[0]).toLowerCase();
          return _JsMock('collection', {'length': tag == 'html' ? 1 : 0});
        }
        if (const [
          'getElementById',
          'querySelector',
          'querySelectorAll',
        ].contains(name)) {
          return 0;
        }
        return 0;
      }
      if (target.kind == 'window') return 1;
      return 0;
    }
    if (target is num) {
      if (name == 'toString') return _jsString(target);
    }
    if (target is bool && name == 'toString') return _jsString(target);
    throw TencentJsEvalException('不支持的方法调用: $name');
  }

  dynamic _callValue(dynamic target, List<dynamic> args) {
    if (target is _JsCallable) {
      switch (target.name) {
        case 'parseInt':
          if (args.isEmpty) return double.nan;
          final text = _jsString(args[0]).trim();
          final m = RegExp(r'^[+-]?\d+').firstMatch(text);
          return m == null ? double.nan : int.parse(m.group(0)!);
        case 'parseFloat':
        case 'Number':
          if (args.isEmpty) return double.nan;
          return _toJsNumberValue(_jsNumber(args[0]));
        case 'eval':
          if (args.isEmpty) return null;
          final inner = _jsString(args[0]);
          return _Parser(inner)._parseAll();
        case 'String':
          if (args.isEmpty) return '';
          return _jsString(args[0]);
        default:
          throw TencentJsEvalException('不支持的函数: ${target.name}');
      }
    }
    throw const TencentJsEvalException('表达式不可调用');
  }

  dynamic _parsePrimary() {
    _skipWs();
    if (pos >= s.length) {
      throw const TencentJsEvalException('表达式意外结束');
    }
    final ch = s[pos];
    if (ch == '(') {
      pos++;
      final v = _parseExpression();
      _skipWs();
      if (pos >= s.length || s[pos] != ')') {
        throw const TencentJsEvalException('括号未闭合');
      }
      pos++;
      return v;
    }
    if (ch == '"' || ch == "'") {
      return _readString(ch);
    }
    if (ch == '.' && pos + 1 < s.length && _isDigit(s.codeUnitAt(pos + 1))) {
      return _readNumber();
    }
    if (_isDigit(ch.codeUnitAt(0))) {
      return _readNumber();
    }
    if (_isIdentStart(ch.codeUnitAt(0))) {
      final id = _readIdentifier();
      switch (id) {
        case 'true':
          return true;
        case 'false':
          return false;
        case 'null':
        case 'undefined':
          return null;
        case 'window':
          return const _JsMock('window');
        case 'document':
          return const _JsMock('document');
        case 'Math':
          return const _JsMock('Math');
        case 'String':
          return const _JsMock('String');
        case 'parseInt':
        case 'parseFloat':
        case 'Number':
        case 'eval':
          return _JsCallable(id);
        default:
          throw TencentJsEvalException('不支持的标识符: $id');
      }
    }
    throw TencentJsEvalException('无法解析表达式: ${s.substring(pos)}');
  }

  bool _isDigit(int code) => code >= 48 && code <= 57;
  bool _isIdentStart(int code) =>
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 95 ||
      code == 36;
  bool _isIdentPart(int code) => _isIdentStart(code) || _isDigit(code);

  String _readIdentifier() {
    _skipWs();
    final start = pos;
    if (pos >= s.length || !_isIdentStart(s.codeUnitAt(pos))) {
      throw TencentJsEvalException('期望标识符: ${s.substring(pos)}');
    }
    while (pos < s.length && _isIdentPart(s.codeUnitAt(pos))) {
      pos++;
    }
    return s.substring(start, pos);
  }

  dynamic _readNumber() {
    _skipWs();
    final m = RegExp(
      r'(?:\d+\.\d*|\.\d+|\d+)(?:[eE][+-]?\d+)?',
    ).matchAsPrefix(s, pos);
    if (m == null) {
      throw TencentJsEvalException('无效数字: ${s.substring(pos)}');
    }
    final text = m.group(0)!;
    pos = m.end;
    if (text.contains('.') || text.contains('e') || text.contains('E')) {
      final d = double.parse(text);
      return _toJsNumberValue(d);
    }
    return int.parse(text);
  }

  String _readString(String quote) {
    pos++; // opening quote
    final buffer = StringBuffer();
    while (pos < s.length) {
      final ch = s[pos++];
      if (ch == quote) return buffer.toString();
      if (ch != '\\') {
        buffer.write(ch);
        continue;
      }
      if (pos >= s.length) {
        throw const TencentJsEvalException('字符串转义不完整');
      }
      final esc = s[pos++];
      switch (esc) {
        case 'n':
          buffer.write('\n');
          break;
        case 'r':
          buffer.write('\r');
          break;
        case 't':
          buffer.write('\t');
          break;
        case 'b':
          buffer.write('\b');
          break;
        case 'f':
          buffer.write('\f');
          break;
        case 'v':
          buffer.write('\v');
          break;
        case '0':
          buffer.write('\u0000');
          break;
        case '\\':
          buffer.write('\\');
          break;
        case "'":
          buffer.write("'");
          break;
        case '"':
          buffer.write('"');
          break;
        case 'x':
          if (pos + 2 <= s.length) {
            final hex = s.substring(pos, pos + 2);
            pos += 2;
            buffer.writeCharCode(int.parse(hex, radix: 16));
          } else {
            throw const TencentJsEvalException('无效的 \\x 转义');
          }
          break;
        case 'u':
          if (pos + 4 <= s.length) {
            final hex = s.substring(pos, pos + 4);
            pos += 4;
            buffer.writeCharCode(int.parse(hex, radix: 16));
          } else {
            throw const TencentJsEvalException('无效的 \\u 转义');
          }
          break;
        default:
          buffer.write(esc);
      }
    }
    throw const TencentJsEvalException('字符串未闭合');
  }
}
