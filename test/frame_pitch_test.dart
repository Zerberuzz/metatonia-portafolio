import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:metatonia_muestra/src/frame_pitch.dart';
import 'package:metatonia_muestra/src/pitch_failure.dart';
import 'package:metatonia_muestra/src/tuning.dart';

import 'helpers/audio_fixtures.dart';

/// Un trozo de ~100 ms de un sonido más largo, como el que recibe el afinador.
Float64List slice(Float64List x, int sr, {double from = 0.3, double length = 0.1}) =>
    Float64List.sublistView(x, (sr * from).round(), (sr * (from + length)).round());

void main() {
  const estimator = FramePitchEstimator();
  const plainYin = FramePitchEstimator(octaveFloor: 10, subharmonicCheck: false); // las guardas de octava apagadas, para ver que hacen falta

  FrameHeard heard(FrameOutcome o, [String? why]) {
    expect(o, isA<FrameHeard>(), reason: '$why: $o');
    return o as FrameHeard;
  }

  const strings = <(String, double)>[
    ('Mi2', 82.41),
    ('La2', 110.0),
    ('Re3', 146.83),
    ('Sol3', 196.0),
    ('Si3', 246.94),
    ('Mi4', 329.63),
  ];

  for (final sr in [44100, 48000, 22050]) {
    group('a $sr Hz', () {
      for (final (name, hz) in strings) {
        test('guitarra pulsada: $name, ±5 cents', () {
          final (pluck, nominal) = pluckedString(sr, 0.8, hz);
          final truth = trueFundamental(pluck, sr, nominal, from: 0.2, to: 0.5);
          final h = heard(estimator.estimate(slice(pluck, sr), sampleRate: sr), name);
          expect(centsBetween(h.frequency, truth).abs(), lessThan(5),
              reason: '$name: leyó ${h.frequency.toStringAsFixed(2)} Hz, la cuerda suena a ${truth.toStringAsFixed(2)} Hz');
        });
      }

      test('Re grave del Drop D (73,42 Hz)', () {
        final (pluck, nominal) = pluckedString(sr, 0.8, 73.42);
        final truth = trueFundamental(pluck, sr, nominal, from: 0.2, to: 0.5);
        final h = heard(estimator.estimate(slice(pluck, sr), sampleRate: sr), 'Re2');
        expect(centsBetween(h.frequency, truth).abs(), lessThan(8));
      });

      test('La4 = 440 Hz da La ±3 cents', () {
        final h = heard(estimator.estimate(sine(sr, 0.1, 440), sampleRate: sr), 'La4');
        expect(centsBetween(h.frequency, 440).abs(), lessThan(3));
      });

      test('una cuerda desafinada 30 cents baja se lee 30 cents baja', () {
        final hz = 196.0 * 0.98281; // −30 cents
        final h = heard(estimator.estimate(sine(sr, 0.1, hz), sampleRate: sr), 'Sol3 −30');
        expect(centsBetween(h.frequency, 196.0), closeTo(-30, 4));
      });
    });
  }

  group('octava (el segundo armónico del Mi grave)', () {
    const sr = 44100;

    Float64List mi2(List<double> weights) =>
        harmonicTone(sr, 0.5, 82.41, weights).sublist((sr * .1).round(), (sr * .2).round());

    test('Mi2 con la fundamental débil: sin la guarda de octava YIN lee Mi3; con ella, Mi2', () {
      final x = mi2([0.25, 1.0, 0.1, 0.5, 0.05, 0.2]);
      final plain = plainYin.estimate(x, sampleRate: sr);
      expect(plain, isA<FrameHeard>());
      expect(centsBetween((plain as FrameHeard).frequency, 164.81).abs(), lessThan(15), reason: 'el caso sí engaña a YIN solo');

      final h = heard(estimator.estimate(x, sampleRate: sr), 'Mi2 débil');
      expect(centsBetween(h.frequency, 82.41).abs(), lessThan(10), reason: 'leyó ${h.frequency}');
    });

    test('Mi2 con la fundamental muy débil: ahora se lee Mi2 (antes, a veces ninguna nota)', () {
      // La guarda compara los valles por su diferencia normalizada (no por el cociente de la de YIN, que castiga al
      // periodo corto): un 10 % de fundamental ya basta para saber que es el Mi grave.
      for (final w in [
        [0.12, 1.0, 0.12, 0.6, 0.05, 0.3],
        [0.1, 1.0, 0.1, 0.5, 0.05, 0.2],
        [0.15, 1.0, 0.05, 0.4, 0.02, 0.2],
      ]) {
        final h = heard(estimator.estimate(mi2(w), sampleRate: sr), '$w');
        expect(centsBetween(h.frequency, 82.41).abs(), lessThan(10), reason: '$w: leyó ${h.frequency}');
      }
    });

    test('Mi2 con la fundamental muy débil: Mi2 o ninguna nota, nunca Mi3 con seguridad', () {
      for (final w in [
        [0.12, 1.0, 0.12, 0.6, 0.05, 0.3],
        [0.1, 1.0, 0.1, 0.5, 0.05, 0.2],
        [0.15, 1.0, 0.05, 0.4, 0.02, 0.2],
      ]) {
        final r = estimator.estimate(mi2(w), sampleRate: sr);
        if (r is FrameHeard) {
          expect(centsBetween(r.frequency, 82.41).abs(), lessThan(10), reason: '$w: leyó ${r.frequency}');
        }
      }
      // Sin ninguna fundamental en la señal no hay forma de distinguirla de un Mi3: es el límite del
      // micrófono.
    });

    test('un Mi3 de verdad (165 Hz) sigue siendo Mi3', () {
      final tone = harmonicTone(sr, 0.5, 164.81, [1, 0.5, 0.3, 0.15]);
      final h = heard(estimator.estimate(slice(tone, sr, from: 0.1), sampleRate: sr), 'Mi3');
      expect(centsBetween(h.frequency, 164.81).abs(), lessThan(8));
    });

    test('un Re3 con armónicos (Drop D, junto al Re2) sigue siendo Re3', () {
      final (pluck, nominal) = pluckedString(sr, 0.8, 146.83);
      final truth = trueFundamental(pluck, sr, nominal, from: 0.2, to: 0.5);
      final h = heard(estimator.estimate(slice(pluck, sr), sampleRate: sr), 'Re3');
      expect(centsBetween(h.frequency, truth).abs(), lessThan(5));
    });
  });

  group('la guarda de octava solo actúa donde hay una cuerda abajo', () {
    const sr = 44100;
    final standard = [for (final m in Tuning.standard.strings) midiToHz(m)];
    final dropD = [for (final m in Tuning.dropD.strings) midiToHz(m)];

    // Lo que se vio en el teléfono: con la guarda «en todas partes», la Sol (3.ª) perdía una de cada cinco
    // lecturas sanas («no oigo una nota clara») y la aguja saltaba y tardaba en afinar.
    (int ok, int wrong, int unclear) frames(FramePitchEstimator est, double hz, List<double> weights, {double b = 0}) {
      final x = decayingString(sr, 2.5, hz, weights, b: b, glideCents: 25);
      var ok = 0, wrong = 0, unclear = 0;
      for (var t = 0.15; t + 0.1 < 2.5; t += 0.05) {
        final w = Float64List.sublistView(x, (t * sr).round(), ((t + 0.1) * sr).round());
        final r = est.estimate(w, sampleRate: sr);
        if (r is FrameHeard) {
          centsBetween(r.frequency, hz).abs() < 30 ? ok++ : wrong++;
        } else if (r is FrameSilent && r.reason == PitchFailure.unclear) {
          unclear++;
        }
      }
      return (ok, wrong, unclear);
    }

    const profiles = [
      [1.0, .8, .6, .4, .3, .2, .15, .1],
      [.3, 1.0, .7, .5, .3, .2, .15, .1],
      [1.0, .4, .25, .15, .1, .05, .03, .02],
    ];

    test('Re y Sol (y Si) de una cuerda real se leen sin perder cuadros', () {
      final scoped = FramePitchEstimator(octaveCandidates: standard);
      for (final (name, hz) in [('Re3', 146.83), ('Sol3', 196.0), ('Si3', 246.94)]) {
        var ok = 0, wrong = 0, unclear = 0;
        for (final w in profiles) {
          for (final b in [0.0, 0.0004]) {
            final r = frames(scoped, hz, w, b: b);
            ok += r.$1;
            wrong += r.$2;
            unclear += r.$3;
          }
        }
        expect(wrong, 0, reason: '$name: nunca una nota equivocada');
        expect(unclear, lessThanOrEqualTo((ok + unclear) * 0.03), reason: '$name: casi ningún cuadro sano rechazado ($unclear de ${ok + unclear})');
      }
    });

    test('sin acotar la guarda, la Sol tampoco pierde cuadros (desde 2026-11-22)', () {
      // La guarda rechazaba una de cada cinco lecturas sanas de la Sol: la culpa era el arranque del pasa-altos de antes,
      // que estropeaba el primer fotograma de cada trozo (ver «tonos limpios», abajo), y el cociente entre dos valles
      // casi cero. Con la diferencia normalizada y el pasa-altos nuevo ya no pasa; `octaveCandidates` se queda.
      const everywhere = FramePitchEstimator();
      var unclear = 0, total = 0;
      for (final w in profiles) {
        final r = frames(everywhere, 196.0, w);
        unclear += r.$3;
        total += r.$1 + r.$3;
        expect(r.$2, 0);
      }
      expect(unclear, lessThanOrEqualTo(total * 0.03), reason: '$unclear de $total');
    });

    test('el Mi grave con la fundamental débil sigue protegido en la afinación estándar', () {
      final scoped = FramePitchEstimator(octaveCandidates: standard);
      for (final w in [
        [0.25, 1.0, 0.1, 0.5, 0.05, 0.2],
        [0.12, 1.0, 0.12, 0.6, 0.05, 0.3],
        [0.1, 1.0, 0.1, 0.5, 0.05, 0.2],
      ]) {
        final tone = harmonicTone(sr, 0.5, 82.41, w);
        final r = scoped.estimate(tone.sublist((sr * .1).round(), (sr * .2).round()), sampleRate: sr);
        if (r is FrameHeard) expect(centsBetween(r.frequency, 82.41).abs(), lessThan(10), reason: '$w: leyó ${r.frequency}');
      }
    });

    test('y el Re grave del Drop D, con la suya', () {
      final scoped = FramePitchEstimator(octaveCandidates: dropD);
      for (final w in [
        [0.25, 1.0, 0.1, 0.5, 0.05, 0.2],
        [0.12, 1.0, 0.12, 0.6, 0.05, 0.3],
      ]) {
        final tone = harmonicTone(sr, 0.5, 73.42, w);
        final r = scoped.estimate(tone.sublist((sr * .1).round(), (sr * .2).round()), sampleRate: sr);
        if (r is FrameHeard) expect(centsBetween(r.frequency, 73.42).abs(), lessThan(10), reason: '$w: leyó ${r.frequency}');
      }
    });
  });

  group('lo que debe rechazar (no adivinar)', () {
    const sr = 44100;

    FrameSilent silent(FrameOutcome o) {
      expect(o, isA<FrameSilent>(), reason: '$o');
      return o as FrameSilent;
    }

    test('silencio', () {
      expect(silent(estimator.estimate(silence(sr, 0.1), sampleRate: sr)).reason, PitchFailure.tooQuiet);
    });

    test('muy poco audio', () {
      expect(silent(estimator.estimate(sine(sr, 0.03, 220), sampleRate: sr)).reason, PitchFailure.tooShort);
    });

    test('una nota más aguda que la guitarra (más de 450 Hz) no se lee como su múltiplo grave', () {
      // Sin esto, 659 Hz salía como 330 Hz, 1000 Hz como 333 Hz (Mi, una nota equivocada) y 1318 Hz como 439 Hz.
      for (final hz in [500.0, 659.26, 880.0, 1000.0, 1318.5]) {
        final r = estimator.estimate(sine(sr, 0.1, hz), sampleRate: sr);
        expect(r, isA<FrameSilent>(), reason: '${hz.toStringAsFixed(0)} Hz: $r');
      }
      for (final hz in [500.0, 659.26, 1000.0]) {
        final r = estimator.estimate(harmonicTone(sr, 0.1, hz, [1, 0.5, 0.25]), sampleRate: sr);
        expect(r, isA<FrameSilent>(), reason: 'con armónicos, ${hz.toStringAsFixed(0)} Hz: $r');
      }
    });

    test('lo más agudo que sí se lee: el Mi4 con cejilla (329 Hz) y 440 Hz', () {
      for (final hz in [329.63, 392.0, 440.0]) {
        heard(estimator.estimate(sine(sr, 0.1, hz), sampleRate: sr), '$hz Hz');
      }
    });

    test('ruido', () {
      final r = estimator.estimate(pinkNoise(sr, 0.1, rms: 0.1), sampleRate: sr);
      expect(r, isA<FrameSilent>(), reason: '$r');
    });

    test('solo el zumbido de la red (50 y 60 Hz)', () {
      for (final mains in [50.0, 60.0]) {
        final r = estimator.estimate(hum(sr, 0.1, mains), sampleRate: sr);
        expect(r, isA<FrameSilent>(), reason: 'zumbido de $mains Hz: $r');
      }
    });

    test('un deslizamiento no es una nota', () {
      final r = estimator.estimate(glide(sr, 0.1, 150, 330), sampleRate: sr);
      expect(r, isA<FrameSilent>(), reason: '$r');
    });

    test('un acorde (Do mayor) no da una nota con seguridad', () {
      final notes = [for (final hz in [130.81, 164.81, 196.0, 261.63, 329.63]) pluckedString(sr, 0.8, hz).$1];
      var chord = notes.first;
      for (final n in notes.skip(1)) {
        chord = mix(chord, n);
      }
      final r = estimator.estimate(slice(chord, sr), sampleRate: sr);
      // ignore: avoid_print
      print('ACORDE Do mayor → $r');
      expect(r, isA<FrameSilent>(), reason: 'un acorde no tiene una sola nota: $r');
    });
  });

  group('nunca una nota equivocada con seguridad (cuerda + ruido o zumbido)', () {
    const sr = 44100;
    for (final (name, hz) in strings) {
      test(name, () {
        final (pluck, nominal) = pluckedString(sr, 0.8, hz);
        final truth = trueFundamental(pluck, sr, nominal, from: 0.2, to: 0.5);
        var correct = 0, refused = 0;
        for (final snr in [25.0, 18.0, 12.0, 8.0, 4.0, 0.0, -4.0]) {
          for (final noise in [pinkNoise(sr, 0.1, seed: 3), hum(sr, 0.1, 60), hum(sr, 0.1, 50)]) {
            final noisy = withNoise(slice(pluck, sr), noise, snr);
            final r = estimator.estimate(noisy, sampleRate: sr);
            if (r is FrameHeard) {
              expect(centsBetween(r.frequency, truth).abs(), lessThan(40),
                  reason: '$name a $snr dB: leyó ${r.frequency.toStringAsFixed(1)} Hz, la cuerda suena a ${truth.toStringAsFixed(1)} Hz');
              correct++;
            } else {
              refused++;
            }
          }
        }
        // ignore: avoid_print
        print('SEGURIDAD $name: $correct acertó, $refused se negó, 0 se equivocó');
        expect(correct, greaterThanOrEqualTo(3), reason: 'con buena señal tiene que acertar');
      });
    }
  });

  group('ruido, otra nota y cuerdas de verdad (2026-11-22)', () {
    const sr = 44100;
    final standard = [for (final m in Tuning.standard.strings) midiToHz(m)];
    const profiles = [
      [1.0, .8, .6, .4, .3, .2, .15, .1],
      [.3, 1.0, .7, .5, .3, .2, .15, .1],
      [1.0, .4, .25, .15, .1, .05, .03, .02],
    ];

    Iterable<FrameOutcome> every50ms(FramePitchEstimator est, Float64List x, {double from = 0.3}) sync* {
      for (var t = from; t + 0.1 <= x.length / sr; t += 0.05) {
        yield est.estimate(Float64List.sublistView(x, (t * sr).round(), ((t + 0.1) * sr).round()), sampleRate: sr);
      }
    }

    test('tonos limpios de 75 a 440 Hz: ±0,5 cents; con el pasa-altos de antes, no', () {
      double worst(FramePitchEstimator est) {
        var w = 0.0;
        for (var hz = 75.0; hz < 440; hz *= 1.031) {
          for (final weights in [
            [1.0],
            [1.0, .5, .3, .2],
            [.3, 1.0, .6, .4, .2],
          ]) {
            final h = heard(est.estimate(harmonicTone(sr, 0.1, hz, weights), sampleRate: sr), '$hz Hz $weights');
            w = math.max(w, centsBetween(h.frequency, hz).abs());
          }
        }
        return w;
      }

      expect(worst(estimator), lessThan(0.5));
      // El de 2.º orden oscilaba al arrancar cada trozo y estropeaba su primer fotograma.
      expect(worst(const FramePitchEstimator(highPassOrder: 2)), greaterThan(1), reason: 'la prueba mide algo');
    });

    test('con ruido rosa, nunca una octava (ni dos) por debajo; sin mirar los divisores del periodo, sí', () {
      (int, int) count(FramePitchEstimator est) {
        var ok = 0, wrong = 0;
        for (final (i, hz) in standard.indexed) {
          for (final (p, w) in profiles.indexed) {
            for (final snr in [20.0, 10.0, 5.0]) {
              final x = withNoise(decayingString(sr, 1.5, hz, w, b: 0.0002), pinkNoise(sr, 2.0, seed: i * 7 + p + 1), snr);
              for (final r in every50ms(est, x)) {
                if (r is FrameHeard) centsBetween(r.frequency, hz).abs() < 50 ? ok++ : wrong++;
              }
            }
          }
        }
        return (ok, wrong);
      }

      final (ok, wrong) = count(FramePitchEstimator(octaveCandidates: standard));
      expect(wrong, 0, reason: '$ok bien');
      expect(ok, greaterThan(400));
      final (_, before) = count(FramePitchEstimator(octaveCandidates: standard, subharmonicCheck: false));
      expect(before, greaterThan(0), reason: 'la prueba mide algo');
    });

    test('una cuerda de acero (inarmónica) se lee en su fundamental, no alta', () {
      // Los armónicos de una cuerda real suben un poco (f_k = k·f0·√(1 + B·k²)); YIN mide el conjunto y la leía alta.
      for (final (i, hz) in standard.indexed) {
        final x = decayingString(sr, 1.0, hz, profiles[0], b: 0.0004);
        final now = [for (final r in every50ms(estimator, x, from: 0.15)) centsBetween(heard(r, 'cuerda ${6 - i}').frequency, hz)];
        expect(now.map((c) => c.abs()).reduce(math.max), lessThan(0.5), reason: 'cuerda ${6 - i}: $now');
      }
      final x = decayingString(sr, 1.0, standard[1], profiles[0], b: 0.0004);
      final yinOnly = [
        for (final r in every50ms(const FramePitchEstimator(spectral: false), x, from: 0.15))
          centsBetween(heard(r, 'La2').frequency, standard[1]),
      ];
      expect(yinOnly.reduce(math.max), greaterThan(2), reason: 'la prueba mide algo: $yinOnly');
    });

    test('la Sol con una voz cantando un La casi igual de fuerte: la Sol, la voz o nada, nunca una lectura a medias', () {
      // El riesgo de un umbral más tolerante: dos notas mezcladas, y YIN arrastrado hacia la otra.
      final string = decayingString(sr, 1.0, standard[3], profiles[0]);
      final voice = voiceLike(sr, 1.0, 220.0, vibratoCents: 25);
      for (final snr in [6.0, 3.0, 0.0]) {
        final x = withNoise(string, voice, snr);
        for (final r in every50ms(FramePitchEstimator(octaveCandidates: standard), x, from: 0.15)) {
          if (r is FrameHeard) {
            // La Sol, o la voz (un La con su vibrato, como cualquier afinador la leería), nunca algo entre las dos.
            final c = centsBetween(r.frequency, standard[3]);
            expect(c.abs() < 10 || (c - 200).abs() < 35, isTrue, reason: 'a $snr dB: leyó ${r.frequency} ($c cents)');
          }
        }
      }
      var halfway = 0;
      for (final snr in [6.0, 3.0, 0.0]) {
        for (final r in every50ms(FramePitchEstimator(octaveCandidates: standard, spectral: false), withNoise(string, voice, snr), from: 0.15)) {
          if (r is FrameHeard) {
            final c = centsBetween(r.frequency, standard[3]);
            if (c.abs() > 15 && (c - 200).abs() > 35) halfway++;
          }
        }
      }
      expect(halfway, greaterThan(0), reason: 'la prueba mide algo: sin los armónicos, YIN sí da lecturas a medias');
    });
  });
}
