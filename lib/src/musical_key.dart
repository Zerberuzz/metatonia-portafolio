import 'chord_transposer.dart';

/// Un tono: fundamental (0..11) y modo. «E» = (4, mayor), «F♯m» = (6, menor).
class MusicalKey {
  const MusicalKey(this.root, {this.minor = false}) : assert(root >= 0 && root < 12);

  final int root;
  final bool minor;

  // Grafía de cancionero: D♭ mayor pero C♯ menor, A♭ mayor pero G♯ menor.
  static const _majorNames = ['C', 'D♭', 'D', 'E♭', 'E', 'F', 'F♯', 'G', 'A♭', 'A', 'B♭', 'B'];
  static const _minorNames = ['C', 'C♯', 'D', 'E♭', 'E', 'F', 'F♯', 'G', 'G♯', 'A', 'B♭', 'B'];

  /// «E», «F♯m», «D♭», «C♯m»...
  String get label => '${(minor ? _minorNames : _majorNames)[root]}${minor ? 'm' : ''}';

  /// ¿Los acordes de este tono se escriben con bemoles?
  bool get prefersFlats => keyPrefersFlats(root, minor: minor);

  /// Lee «E», «F#m», «Bb», «A♭m». `null` si no es un tono.
  static MusicalKey? tryParse(String text) {
    final t = text.trim();
    final minor = t.endsWith('m') && t.length > 1;
    final root = pitchClassOf(minor ? t.substring(0, t.length - 1) : t);
    return root == null ? null : MusicalKey(root, minor: minor);
  }

  /// El mismo modo, [semitones] más arriba.
  MusicalKey transposed(int semitones) => MusicalKey((root + semitones) % 12, minor: minor);

  @override
  bool operator ==(Object other) => other is MusicalKey && other.root == root && other.minor == minor;

  @override
  int get hashCode => Object.hash(root, minor);

  @override
  String toString() => 'MusicalKey($label)';
}

/// Cuánto se movió [key] respecto a [original], por el camino más corto (−5..6): positivo = más agudo.
/// `null` si falta alguno de los dos o es el mismo tono.
int? semitoneShift(MusicalKey? original, MusicalKey? key) {
  if (original == null || key == null) return null;
  final n = shortestSemitones(original.root, key.root);
  return n == 0 ? null : n;
}

/// Un cambio de tono en tonos, **dicho con palabras** como lo dice un músico: «sube medio tono», «baja 1 tono», «sube 1½ tonos»,
/// «baja 2 tonos» (2 semitonos son un tono). [semitones] lleva el signo (el camino más corto, −5..+6). Con 0, cadena vacía.
/// Va en minúscula porque casi siempre sigue a algo («Antes en D · baja 1½ tonos»).
String toneStepText(int semitones) {
  if (semitones == 0) return '';
  final a = semitones.abs();
  final whole = a ~/ 2;
  final half = a.isOdd;
  final verb = semitones > 0 ? 'sube' : 'baja';
  if (whole == 0) return '$verb medio tono';
  return '$verb $whole${half ? '½' : ''} ${whole == 1 && !half ? 'tono' : 'tonos'}';
}

/// Un cambio de tono en semitonos, con palabras: «sube 3 semitonos», «baja 1 semitono». Con 0, cadena vacía.
String semitoneStepText(int semitones) {
  if (semitones == 0) return '';
  final a = semitones.abs();
  return '${semitones > 0 ? 'sube' : 'baja'} $a ${a == 1 ? 'semitono' : 'semitonos'}';
}

/// «subió 3 semitonos», «bajó 1 semitono» (o «Subió…» al principio de una frase).
String shiftText(int semitones, {bool capitalized = false}) {
  final verb = semitones > 0 ? 'subió' : 'bajó';
  return '${capitalized ? '${verb[0].toUpperCase()}${verb.substring(1)}' : verb} ${semitones.abs()} ${semitones.abs() == 1 ? 'semitono' : 'semitonos'}';
}
