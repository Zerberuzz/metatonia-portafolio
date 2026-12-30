import 'package:test/test.dart';
import 'package:metatonia_muestra/src/chord_transposer.dart';

void main() {
  group('transposeChord', () {
    test('E a G (+3), la hoja de «Castillo fuerte» de la maqueta', () {
      expect(
        transposeChords(['E', 'A', 'B', 'C♯m', 'F♯m'], 3),
        ['G', 'C', 'D', 'Em', 'Am'],
      );
    });

    test('conserva la calidad del acorde', () {
      expect(transposeChord('Dmaj7', 2), 'Emaj7');
      expect(transposeChord('A7', 5), 'D7');
      expect(transposeChord('Gsus4', -2), 'Fsus4');
      expect(transposeChord('Bdim', 1), 'Cdim');
    });

    test('mueve también el bajo de los acordes con barra', () {
      expect(transposeChord('D/F♯', 2), 'E/G♯');
      expect(transposeChord('C/E', 7), 'G/B');
    });

    test('acepta # y b como entrada', () {
      expect(transposeChord('F#m', 1), 'Gm');
      expect(transposeChord('Bb', 2), 'C');
      expect(transposeChord('Ebm7', 0), 'E♭m7');
    });

    test('sin mover el tono se respeta lo escrito, aunque se fuerce la grafía', () {
      expect(transposeChord('G/B#', 0, preferSharps: true), 'G/B♯', reason: 'B♯ suena como C, pero no se renombra');
      expect(transposeChord('Bb', 0, preferSharps: true), 'B♭');
      expect(transposeChord('D/F#', 0, preferFlats: true), 'D/F♯');
      expect(transposeChord('G/B#', 12, preferSharps: true), 'G/B♯');
      expect(transposeChord('G/B#', 2, preferSharps: true), 'A/D', reason: 'al mover el tono sí hay que nombrarla');
    });

    test('semitonos negativos y vueltas completas', () {
      expect(transposeChord('C', -1), 'B');
      expect(transposeChord('C', 12), 'C');
      expect(transposeChord('Am', -24), 'Am');
      expect(transposeChord('G', 13), 'A♭');
    });

    test('grafía forzada', () {
      expect(transposeChord('C', 1, preferFlats: true), 'D♭');
      expect(transposeChord('C', 3, preferSharps: true), 'D♯');
      expect(transposeChord('C', 3), 'E♭');
    });

    test('lo que no es un acorde se devuelve tal cual', () {
      expect(transposeChord('N.C.', 3), 'N.C.');
      expect(transposeChord('%', 3), '%');
      expect(transposeChord('|', 3), '|');
    });

    test('ida y vuelta devuelve el original', () {
      const chords = ['E', 'A', 'B', 'C♯m', 'F♯m7', 'G/B'];
      for (final n in List.generate(12, (i) => i)) {
        expect(transposeChords(transposeChords(chords, n), -n), chords);
      }
    });
  });

  group('semitonos entre tonos', () {
    test('pitchClassOf', () {
      expect(pitchClassOf('C'), 0);
      expect(pitchClassOf('F#'), 6);
      expect(pitchClassOf('B♭'), 10);
      expect(pitchClassOf('H'), isNull);
      expect(pitchClassOf('Em'), isNull);
    });

    test('semitonesBetween va siempre hacia arriba', () {
      expect(semitonesBetween(4, 7), 3); // E a G
      expect(semitonesBetween(7, 4), 9); // G a E
    });

    test('shortestSemitones elige el camino corto', () {
      expect(shortestSemitones(4, 7), 3);
      expect(shortestSemitones(7, 4), -3);
      expect(shortestSemitones(0, 6), 6);
      expect(shortestSemitones(0, 7), -5);
    });
  });
}
