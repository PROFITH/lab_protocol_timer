/// The code of a participant: the prefix of the study and a number of three
/// digits, with nothing between them (`R4H001`, `R4H002`...).
///
/// The same text is the REDCap record, the name of the participant's folder
/// and the start of every file name, so no two programs or databases have
/// to be matched by hand. The evaluator may type the code whole or only its
/// number; [normalize] writes it the one way.
class ParticipantCode {
  /// Digits of the number: `R4H001`. A longer number keeps all its digits.
  static const digits = 3;

  static final _separators = RegExp(r'^[\s_\-]*');
  static final _number = RegExp(r'^\d+$');

  /// [typed] as the code of the study with [prefix] (`R4H`): `8`, `008`,
  /// `r4h8`, `R4H_8` and `R4H-008` all give `R4H008`.
  ///
  /// A text that is not the prefix and a number (another study's code, a
  /// pilot name) is left as typed, without the spaces around it. Without a
  /// prefix (a protocol of no study) nothing changes either.
  static String normalize(String typed, String? prefix) {
    final text = typed.trim();
    final code = (prefix ?? '').trim();
    if (text.isEmpty || code.isEmpty) return text;

    var rest = text;
    if (text.length > code.length && text.substring(0, code.length).toUpperCase() == code.toUpperCase()) {
      rest = text.substring(code.length).replaceFirst(_separators, '');
    }
    if (!_number.hasMatch(rest)) return text;

    final number = rest.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    return '$code${number.padLeft(digits, '0')}';
  }
}
