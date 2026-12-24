import 'dart:io';

void main() {
  final file = File('lib/presentation/pages/home_page.dart');
  final text = file.readAsStringSync();
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('//') ||
        trimmed.startsWith('///') ||
        trimmed.startsWith('*')) {
      continue;
    }
    // 提取单引号字符串字面量
    final re = RegExp(r"'((?:[^'\\]|\\.)*)'");
    for (final m in re.allMatches(line)) {
      final s = m.group(1)!;
      final hasChinese = s.contains(RegExp(r'[\u4e00-\u9fff]'));
      final hasFffd = s.contains('\uFFFD');
      final suspiciousQ = s.contains('?') && hasChinese;
      if ((hasChinese || hasFffd) && (suspiciousQ || hasFffd)) {
        print('${i + 1}\t$s');
      }
    }
  }
}