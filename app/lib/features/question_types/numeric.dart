/// Parametric numeric questions (P1-6, SDD §22.53.3). The server draws each student's values and marks the answer;
/// the App only edits the definition and reads numbers.
library;

/// What a student typed, as a number; null while it is not one.
double? parseNumber(String text) {
  final n = double.tryParse(text.trim());
  return n == null || !n.isFinite || n.abs() > 1e15 ? null : n;
}

/// 3.0 reads "3", 2.5 reads "2.5".
String formatNumber(num n) => n == n.roundToDouble() && n.abs() < 1e15 ? n.toStringAsFixed(0) : '$n';

final _placeholder = RegExp(r'\{\{\s*([A-Za-z_]\w*)\s*\}\}');

/// The teacher's template where nobody's values apply (the projector): `{{a}}` reads ⟨a⟩.
String templateText(String prompt) => prompt.replaceAllMapped(_placeholder, (m) => '⟨${m[1]}⟩');

/// An answer in a list: the number, with the values that student was given.
String numberSummary(num n, Map<String, num> vars) => vars.isEmpty
    ? formatNumber(n)
    : '${formatNumber(n)} (${[for (final e in vars.entries) '${e.key}=${formatNumber(e.value)}'].join(', ')})';
