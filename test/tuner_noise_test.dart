import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:metatonia_muestra/src/frame_pitch.dart';
import 'package:metatonia_muestra/src/tuner_tracker.dart';
import 'package:metatonia_muestra/src/tuning.dart';

import 'helpers/audio_fixtures.dart';

/// La cuerda con ruido alrededor (2026-11-22: «que detecte la cuerda aunque haya un poco de ruido, y más preciso»), de
/// punta a punta como en el teléfono: ventanas de 100 ms cada 50 ms, `FramePitchEstimator` y `TunerTracker`. Las seis
/// cuerdas con tres timbres, inarmónicas (como una de acero), con ruido rosa (un local), blanco (un ventilador) y el
/// zumbido de la red, a varias relaciones señal/ruido (de toda la nota: al apagarse la cuerda, el ruido pesa más).
///
/// Se compara con el mismo estimador **sin lo nuevo** (sin pasa-bajos, con el pasa-altos de antes, sin mirar los
/// divisores del periodo, sin afinar con los armónicos): así la prueba mide lo que se ganó. (La guarda de octava nueva
/// y el afinado sobre la diferencia normalizada sí están en los dos: no tienen interruptor.)
void main() {
  const sr = 44100;
  final standard = [for (final m in Tuning.standard.strings) midiToHz(m)];
  final now = FramePitchEstimator(octaveCandidates: standard);
  final before = FramePitchEstimator(
      octaveCandidates: standard, lowPassHz: 0, highPassOrder: 2, subharmonicCheck: false, spectral: false);
  const profiles = [
    [1.0, .8, .6, .4, .3, .2, .15, .1],
    [.3, 1.0, .7, .5, .3, .2, .15, .1],
    [1.0, .4, .25, .15, .1, .05, .03, .02],
  ];
  final noises = <String, Float64List Function(int seed)>{
    'rosa': (seed) => pinkNoise(sr, 1.6, seed: seed),
    'blanco': (seed) => whiteNoise(sr, 1.6, seed: seed),
    'red': (seed) => mix(hum(sr, 1.6, 60), pinkNoise(sr, 1.6, seed: seed, rms: 0.02)),
  };

  /// Desde 400 ms tras tocar la cuerda (pasado el ataque): qué parte del tiempo se enseña la cuerda correcta, con qué
  /// error medio (cents), y cuántas veces el estimador dio otra nota o la pantalla otra cuerda.
  ({double shown, double cents, int rawWrong, int shownWrong}) measure(FramePitchEstimator est, String noise, double snr) {
    var frames = 0, shown = 0, rawWrong = 0, shownWrong = 0;
    var err = 0.0;
    for (final (i, hz) in standard.indexed) {
      for (final (p, w) in profiles.indexed) {
        final x = withNoise(decayingString(sr, 1.5, hz, w, b: 0.0002), noises[noise]!(i * 7 + p + 1), snr);
        final tracker = TunerTracker();
        for (var k = 0; (k * 0.05 + 0.1) * sr <= x.length; k++) {
          final from = (k * 0.05 * sr).round();
          final r = est.estimate(Float64List.sublistView(x, from, from + (0.1 * sr).round()), sampleRate: sr);
          final s = r is FrameHeard ? tracker.feed(r.midi) : tracker.feed(null, failure: (r as FrameSilent).reason);
          if (k * 0.05 + 0.1 < 0.4) continue;
          frames++;
          if (r is FrameHeard && centsBetween(r.frequency, hz).abs() > 50) rawWrong++;
          if (!s.hasNote) continue;
          final c = centsBetween(midiToHz(s.midi!), hz);
          if (s.stringIndex != i || c.abs() > 50) {
            shownWrong++;
          } else {
            shown++;
            err += c.abs();
          }
        }
      }
    }
    return (shown: shown / frames, cents: shown == 0 ? double.nan : err / shown, rawWrong: rawWrong, shownWrong: shownWrong);
  }

  // (ruido, dB): lo que se exige ahora (parte del tiempo con la cuerda en pantalla, error medio máximo).
  const cases = <(String, double, double, double)>[
    ('rosa', 20, 0.9, 1.0),
    ('rosa', 10, 0.5, 1.2),
    ('rosa', 5, 0.3, 1.2),
    ('blanco', 20, 0.95, 0.5),
    ('blanco', 10, 0.9, 0.8),
    ('blanco', 5, 0.75, 1.0),
    ('blanco', 0, 0.5, 1.0),
    ('red', 20, 0.75, 1.5),
    ('red', 10, 0.33, 2.0),
  ];

  for (final (noise, snr, minShown, maxCents) in cases) {
    test('$noise a ${snr.round()} dB', () {
      final a = measure(now, noise, snr);
      final b = measure(before, noise, snr);
      // ignore: avoid_print
      print('RUIDO $noise ${snr.round()} dB: cuerda en pantalla el ${(a.shown * 100).round()} % del tiempo '
          '(sin lo nuevo, ${(b.shown * 100).round()} %), error medio ${a.cents.toStringAsFixed(2)} cents '
          '(${b.cents.toStringAsFixed(2)}); otra nota: ${a.rawWrong} lecturas (${b.rawWrong})');
      expect(a.rawWrong, 0, reason: 'nunca una nota equivocada con seguridad');
      expect(a.shownWrong, 0);
      expect(a.shown, greaterThanOrEqualTo(minShown));
      expect(a.cents, lessThanOrEqualTo(maxCents));
      // Con el zumbido de la red se enseña la cuerda ~1 punto menos del tiempo que con el pasa-altos de antes (que
      // quitaba algo más de 60 Hz), a cambio de bastante menos error: se acepta hasta 2.
      expect(a.shown, greaterThanOrEqualTo(b.shown - 0.02), reason: 'no se pierde detección');
      if (!b.cents.isNaN) expect(a.cents, lessThan(b.cents), reason: 'más preciso que sin lo nuevo');
    });
  }
}
