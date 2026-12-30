import 'dart:math' as math;

import 'musical_key.dart';

/// La = 440 Hz, fijo.
const double concertA = 440;

/// Frecuencia (Hz) de una nota MIDI, que puede ser fraccionaria (69 = La4 = 440 Hz).
double midiToHz(num midi) => concertA * math.pow(2, (midi - 69) / 12).toDouble();

/// Nota MIDI fraccionaria de una frecuencia en Hz.
double hzToMidi(double hz) => 69 + 12 * (math.log(hz / concertA) / math.ln2);

/// «E», «B♭», «F♯»: la misma grafía de cancionero que los tonos (y los colores, que son por tono).
String noteLetter(int midi) => MusicalKey(midi % 12).label;

const _spanish = ['Do', 'Re♭', 'Re', 'Mi♭', 'Mi', 'Fa', 'Fa♯', 'Sol', 'La♭', 'La', 'Si♭', 'Si'];

/// «Mi», «Si♭», «Fa♯».
String noteSpanish(int midi) => _spanish[midi % 12];

/// Octava científica (60 = Do4 → 4).
int noteOctave(int midi) => midi ~/ 12 - 1;

/// Una afinación de la guitarra de 6 cuerdas: las notas MIDI de la más grave (6.ª) a la más aguda (1.ª).
class Tuning {
  const Tuning(this.id, this.name, this.strings);

  final String id;
  final String name;
  final List<int> strings;

  static const standard = Tuning('standard', 'Estándar', [40, 45, 50, 55, 59, 64]);
  static const dropD = Tuning('drop-d', 'Drop D', [38, 45, 50, 55, 59, 64]);
  static const all = [standard, dropD];

  /// Número de cuerda como lo dice un guitarrista: la más aguda es la 1.ª.
  int stringNumber(int index) => 6 - index;

  /// Índice de la cuerda más cercana a [midi] (fraccionario).
  int nearest(double midi) {
    var best = 0;
    for (var i = 1; i < strings.length; i++) {
      if ((midi - strings[i]).abs() < (midi - strings[best]).abs()) best = i;
    }
    return best;
  }
}
