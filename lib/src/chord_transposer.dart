/// Transposición de acordes en cifrado americano.
///
/// Mueve cada acorde un número de semitonos sobre el círculo cromático y
/// conserva la calidad (m, 7, maj7, sus4, dim...) y el bajo de los acordes
/// con barra (D/F♯). Lo que no parece un acorde (N.C., %, |) se devuelve igual.
library;

const _flatNames = ['C', 'D♭', 'D', 'E♭', 'E', 'F', 'G♭', 'G', 'A♭', 'A', 'B♭', 'B'];
const _sharpNames = ['C', 'C♯', 'D', 'D♯', 'E', 'F', 'F♯', 'G', 'G♯', 'A', 'A♯', 'B'];

// Los enarmónicos de uso común en un cancionero: C♯, E♭, F♯, A♭, B♭.
// Es lo que mostraba la maqueta y lo que más se lee en una hoja de guitarra.
const _commonNames = ['C', 'C♯', 'D', 'E♭', 'E', 'F', 'F♯', 'G', 'A♭', 'A', 'B♭', 'B'];

const _naturals = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11};

final _chordPattern = RegExp(r'^([A-G])([#♯b♭]?)([^/]*)(?:/([A-G])([#♯b♭]?))?$');

/// ¿Se escribe este tono con bemoles? F, B♭, E♭, A♭, D♭ y sus relativos
/// menores (Dm, Gm, Cm, Fm, B♭m, E♭m) llevan bemoles; los demás, sostenidos
/// (en B se lee F♯ y D♯m, no G♭ ni E♭m). Para usar con `preferFlats`/`preferSharps`
/// al transponer una hoja a [root].
bool keyPrefersFlats(int root, {bool minor = false}) =>
    minor ? const {0, 2, 3, 5, 7, 10}.contains(root) : const {1, 3, 5, 8, 10}.contains(root);

/// Clase de altura (0..11) de una nota como «F#», «B♭» o «Bb». `null` si no es una nota.
int? pitchClassOf(String note) {
  final m = RegExp(r'^([A-G])([#♯b♭]?)$').firstMatch(note.trim());
  if (m == null) return null;
  return _pitchClass(m.group(1)!, m.group(2)!);
}

int _pitchClass(String letter, String accidental) {
  final shift = (accidental == '#' || accidental == '♯')
      ? 1
      : (accidental == 'b' || accidental == '♭')
          ? -1
          : 0;
  return (_naturals[letter]! + shift) % 12;
}

/// Semitonos hacia arriba (0..11) para ir de [from] a [to].
int semitonesBetween(int from, int to) => (to - from) % 12;

/// Lo mismo, pero por el camino más corto (-5..6). Útil para mostrar «+3» o «-2».
int shortestSemitones(int from, int to) {
  final up = semitonesBetween(from, to);
  return up > 6 ? up - 12 : up;
}

/// Transpone [chord] [semitones] semitonos (puede ser negativo).
///
/// [preferFlats] fuerza bemoles (D♭, G♭), [preferSharps] fuerza sostenidos; por
/// defecto usa la grafía habitual de cancionero (C♯, E♭, F♯, A♭, B♭).
String transposeChord(
  String chord,
  int semitones, {
  bool preferFlats = false,
  bool preferSharps = false,
}) {
  final m = _chordPattern.firstMatch(chord.trim());
  if (m == null) return chord;

  final names = preferFlats
      ? _flatNames
      : preferSharps
          ? _sharpNames
          : _commonNames;

  // Sin mover el tono se respeta lo escrito (solo # y b pasan a ♯ y ♭): «G/B♯» no sale «G/C», «B♭» en G no sale «A♯».
  // La grafía de [names] solo manda cuando la nota cambia de lugar.
  String spell(String letter, String accidental, List<String> table) => semitones % 12 == 0
      ? '$letter${accidental == '#' ? '♯' : accidental == 'b' ? '♭' : accidental}'
      : table[(_pitchClass(letter, accidental) + semitones) % 12];

  final root = spell(m.group(1)!, m.group(2)!, names);
  final quality = m.group(3)!;

  // El bajo sigue la grafía de la fundamental: en E el bajo es G♯, en B♭ es D♭.
  // Si se fuerza la grafía, se respeta.
  var bass = '';
  if (m.group(4) != null) {
    final bassNames = (preferFlats || preferSharps)
        ? names
        : root.contains('♭')
            ? _flatNames
            : _sharpNames;
    bass = '/${spell(m.group(4)!, m.group(5)!, bassNames)}';
  }
  return '$root$quality$bass';
}

/// Transpone una lista de acordes.
List<String> transposeChords(List<String> chords, int semitones,
        {bool preferFlats = false, bool preferSharps = false}) =>
    [
      for (final c in chords)
        transposeChord(c, semitones, preferFlats: preferFlats, preferSharps: preferSharps),
    ];
