import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:metatonia_muestra/src/frame_pitch.dart';
import 'package:metatonia_muestra/src/tuner_tracker.dart';
import 'package:metatonia_muestra/src/tuning.dart';

import 'helpers/audio_fixtures.dart';

/// El afinador de punta a punta, como en el teléfono: cada 50 ms se analizan los últimos 100 ms con
/// `FramePitchEstimator` y la lectura pasa por `TunerTracker`. Lo que se mira es lo que enseña la pantalla.
///
/// Motivo (2026-10-31): con un vídeo sonando, la aguja saltaba de nota en nota. El sonido de alrededor no debe
/// mover la aguja; una cuerda al aire, sí, y deprisa.
void main() {
  const sr = 44100;
  final standard = [for (final m in Tuning.standard.strings) midiToHz(m)];
  final estimator = FramePitchEstimator(octaveCandidates: standard);

  List<TunerState> run(TunerTracker t, Float64List x) {
    final out = <TunerState>[];
    for (var i = 0; (i * 0.05 + 0.1) * sr <= x.length; i++) {
      final from = (i * 0.05 * sr).round();
      final w = Float64List.sublistView(x, from, from + (0.1 * sr).round());
      final r = estimator.estimate(w, sampleRate: sr);
      out.add(r is FrameHeard ? t.feed(r.midi) : t.feed(null, failure: (r as FrameSilent).reason));
    }
    return out;
  }

  /// Veces por segundo que la pantalla cambia de nota (o aparece una): lo que se ve como «se vuelve loco».
  double jumpsPerSecond(List<TunerState> states) {
    var jumps = 0;
    int? prev;
    for (final s in states) {
      final n = s.noteMidi;
      if (n != null && n != prev) jumps++;
      prev = n;
    }
    return jumps / (states.length * 0.05);
  }

  double shownFraction(List<TunerState> states) => states.where((s) => s.hasNote).length / states.length;

  // Lo de alrededor: una melodía cantada (notas de 150 a 500 ms, con más o menos vibrato), habla (el tono se
  // desliza todo el rato), dos voces a la vez, y una voz con ruido de fondo.
  Float64List melody({double vibrato = 25, int seed = 3}) => concat([
        for (final (hz, secs) in [(196.0, .3), (220.0, .2), (246.9, .45), (196.0, .15), (174.6, .5), (164.8, .25), (146.8, .35), (196.0, .2), (261.6, .4), (246.9, .3)])
          voiceLike(sr, secs, hz, vibratoCents: vibrato, seed: seed),
      ]);
  Float64List speech() => concat([
        for (final (a, b, secs) in [(120.0, 180.0, .3), (180.0, 140.0, .25), (150.0, 220.0, .3), (210.0, 130.0, .4), (140.0, 160.0, .2), (160.0, 110.0, .35)])
          glide(sr, secs, a, b, amp: .3),
      ]);

  final backgrounds = <String, Float64List>{
    'melodía con vibrato fuerte (40 cents)': melody(vibrato: 40),
    'melodía con vibrato (25 cents)': melody(),
    'melodía con poco vibrato (15 cents)': melody(vibrato: 15),
    'habla': speech(),
    'dos voces': mix(melody(), concat([voiceLike(sr, 1.5, 130.8, vibratoCents: 20), voiceLike(sr, 1.6, 110, vibratoCents: 20)])),
    'voz con ruido': withNoise(melody(), pinkNoise(sr, 3.1, seed: 5), 6),
  };

  group('lo de alrededor no mueve la aguja', () {
    for (final MapEntry(key: name, value: x) in backgrounds.entries) {
      test(name, () {
        final now = run(TunerTracker(), x);
        final before = run(TunerTracker(confirmFrames: 1), x); // como era: cada nota nueva se enseñaba al instante
        // ignore: avoid_print
        print('FONDO $name: antes ${jumpsPerSecond(before).toStringAsFixed(1)} saltos/s y nota el '
            '${(shownFraction(before) * 100).round()} %; ahora ${jumpsPerSecond(now).toStringAsFixed(1)} saltos/s y '
            'nota el ${(shownFraction(now) * 100).round()} %');
        expect(jumpsPerSecond(now), lessThanOrEqualTo(0.5));
      });
    }

    test('la prueba mide algo: sin confirmar, la melodía sí movía la aguja', () {
      final before = run(TunerTracker(confirmFrames: 1), backgrounds['melodía con vibrato (25 cents)']!);
      expect(jumpsPerSecond(before), greaterThan(2));
    });
  });

  group('una cuerda al aire se lee deprisa', () {
    const profiles = [
      [1.0, .8, .6, .4, .3, .2, .15, .1],
      [.3, 1.0, .7, .5, .3, .2, .15, .1],
      [1.0, .4, .25, .15, .1, .05, .03, .02],
    ];

    /// Lo que tarda en enseñarse la cuerda correcta (ms desde que se toca), o `null` si nunca. Falla si enseña otra.
    int? acquire(Float64List x, double hz, int stringIndex, {Tuning tuning = Tuning.standard, String why = ''}) {
      final states = run(TunerTracker(tuning: tuning), x);
      for (var i = 0; i < states.length; i++) {
        final s = states[i];
        if (!s.hasNote) continue;
        expect(centsBetween(midiToHz(s.midi!), hz).abs(), lessThan(30), reason: '$why: enseñó ${s.midi}');
        expect(s.stringIndex, stringIndex, reason: why);
        return (i * 50 + 100); // el fotograma i termina a i·50 + 100 ms
      }
      return null;
    }

    for (final (i, hz) in standard.indexed) {
      test('cuerda ${6 - i} (${hz.toStringAsFixed(1)} Hz): en 300 ms o menos (350 con un ataque muy brusco)', () {
        for (final w in profiles) {
          for (final glideCents in [0.0, 25.0, 40.0]) {
            for (final b in [0.0, 0.0004]) {
              final x = decayingString(sr, 1.2, hz, w, b: b, glideCents: glideCents);
              final ms = acquire(x, hz, i, why: '$w, ataque $glideCents cents, b $b');
              expect(ms, isNotNull, reason: '$w, ataque $glideCents cents, b $b: nunca se enseñó');
              // Un ataque que baja 40 cents tarda una lectura más en asentarse.
              expect(ms, lessThanOrEqualTo(glideCents > 25 ? 350 : 300), reason: '$w, ataque $glideCents cents, b $b');
            }
          }
        }
      });
    }

    test('el Re grave del Drop D', () {
      final hz = midiToHz(Tuning.dropD.strings[0]);
      final ms = acquire(decayingString(sr, 1.2, hz, profiles[0], glideCents: 25), hz, 0, tuning: Tuning.dropD);
      expect(ms, isNotNull);
      expect(ms, lessThanOrEqualTo(300));
    });

    test('el Mi grave con la fundamental débil: Mi2 o nada, nunca Mi3', () {
      final x = decayingString(sr, 1.2, 82.41, [.25, 1.0, .1, .5, .05, .2], glideCents: 25);
      final states = run(TunerTracker(), x);
      for (final s in states.where((s) => s.hasNote)) {
        expect(centsBetween(midiToHz(s.midi!), 82.41).abs(), lessThan(30), reason: 'enseñó ${s.midi}');
      }
    });
  });

  group('una cuerda que se afina no salta de «Casi» a «Afinada» y a «Baja»', () {
    // Tres pulsaciones seguidas de la misma cuerda, con ruido: cada una entra 20 cents alta y se asienta.
    List<TunerState> plucks(TunerTracker t, int i, double off, {double snr = 25}) {
      final hz = midiToHz(Tuning.standard.strings[i] + off / 100);
      final one = decayingString(sr, 1.6, hz, [1.0, .8, .6, .4, .3, .2, .15, .1], b: .0002, glideCents: 20);
      return run(t, withNoise(concat([one, one, one]), pinkNoise(sr, 4.8, seed: 5 + i), snr));
    }

    int zoneChanges(List<TunerState> states) {
      var n = 0;
      for (var k = 1; k < states.length; k++) {
        final a = states[k - 1].zone, b = states[k].zone;
        if (a != null && b != null && a != b) n++;
      }
      return n;
    }

    /// Cuánto se mueve la aguja de una lectura a la siguiente, en cents (de media).
    double travel(List<TunerState> states) {
      final c = [for (final s in states) if (s.cents != null) s.cents!];
      var sum = 0.0;
      for (var k = 1; k < c.length; k++) {
        sum += (c[k] - c[k - 1]).abs();
      }
      return sum / (c.length - 1);
    }

    // Sin lo nuevo: cada lectura decide la palabra y mueve la aguja.
    TunerTracker old() => TunerTracker(calmFollow: 1, enterFrames: 1, leaveFrames: 1, leaveFarFrames: 1);

    test('casi afinada (0 y ±4 cents): Baja → Casi → Afinada una vez, y ahí se queda', () {
      var before = 0;
      for (var i = 0; i < 6; i++) {
        for (final off in [-4.0, 0.0, 4.0]) {
          final states = plucks(TunerTracker(), i, off);
          final why = 'cuerda ${6 - i}, $off cents';
          expect(zoneChanges(states), lessThanOrEqualTo(3), reason: why);
          expect(states.where((s) => s.justLocked), hasLength(1), reason: '$why: vibra una sola vez');
          expect(states.indexWhere((s) => s.inTune) * 50 + 100, lessThanOrEqualTo(1200), reason: '$why: sin tardar más');
          before += zoneChanges(plucks(old(), i, off));
        }
      }
      expect(before, greaterThan(18 * 3), reason: 'la prueba mide algo: sin la espera, la palabra saltaba');
    });

    test('con la cuerda quieta y ruido, la aguja tiembla menos de la mitad que siguiendo cada lectura', () {
      for (var i = 0; i < 6; i++) {
        final hz = midiToHz(Tuning.standard.strings[i] + .12);
        final x = withNoise(harmonicTone(sr, 4, hz, [1.0, .8, .6, .4, .3, .2]), pinkNoise(sr, 4, seed: 5 + i), 10);
        final now = travel(run(TunerTracker(), x)), before = travel(run(TunerTracker(calmFollow: 1), x));
        // ignore: avoid_print
        print('AGUJA cuerda ${6 - i}: antes ${before.toStringAsFixed(2)} cents por lectura, ahora ${now.toStringAsFixed(2)}');
        expect(now, lessThan(before * .5), reason: 'cuerda ${6 - i}');
      }
    });

    test('sin mermar la precisión: a 7 cents nunca dice «Afinada», y la aguja termina en su sitio', () {
      for (var i = 0; i < 6; i++) {
        for (final off in [-7.0, 7.0]) {
          final states = plucks(TunerTracker(), i, off);
          expect(states.any((s) => s.inTune), isFalse, reason: 'cuerda ${6 - i}, $off cents');
          final end = plucks(TunerTracker(), i, off, snr: 40).last;
          expect(end.cents, closeTo(off, 1), reason: 'cuerda ${6 - i}, $off cents');
        }
      }
    });

    test('al girar la clavija (de −60 a 0 en 2 s) la aguja va detrás de cerca', () {
      final x = glide(sr, 2, midiToHz(44.4), midiToHz(45));
      final states = run(TunerTracker(), x);
      for (final (k, s) in states.indexed.skip(8)) {
        if (!s.hasNote) continue;
        final real = -60 + 30 * (k * .05 + .05); // el centro del trozo analizado
        expect(s.cents, closeTo(real, 8), reason: 'lectura $k');
      }
    });
  });

  group('la cuerda con un vídeo sonando', () {
    // [snr]: cuánto más fuerte suena la cuerda que la voz (de media en 1,5 s; en el ataque, bastante más).
    List<TunerState> pluckOver(int i, double snr) {
      final string = decayingString(sr, 1.5, standard[i], [1.0, .8, .6, .4, .3, .2, .15, .1], glideCents: 25);
      final voice = Float64List.sublistView(melody(), 0, string.length);
      return run(TunerTracker(), withNoise(string, voice, snr));
    }

    /// Lo que se enseña desde que aparece la cuerda, mientras dura y como mucho 400 ms. Más tarde, con la cuerda
    /// apagándose, la voz pesa tanto como ella y lo que se lea ya no es solo la cuerda: con la 1.ª (Mi4) y la voz
    /// cantando Mi3, la mezcla se llegó a leer como Mi2 (la guarda de octava del estimador).
    Iterable<TunerState> stringPart(List<TunerState> states, int first) =>
        states.skip(first).take(8).takeWhile((s) => s.hasNote);

    test('con la voz 12 dB por debajo: se lee la cuerda, deprisa y bien', () {
      for (var i = 0; i < 6; i++) {
        final states = pluckOver(i, 12);
        final first = states.indexWhere((s) => s.hasNote);
        expect(first, isNot(-1), reason: 'cuerda ${6 - i}: nunca se enseñó');
        expect(first * 50 + 100, lessThanOrEqualTo(300), reason: 'cuerda ${6 - i}');
        // Mientras la cuerda manda (sus primeros 400 ms en pantalla), solo se enseña ella. Los ~10 cents de más del
        // principio son el ataque, que de verdad suena alto.
        for (final s in stringPart(states, first)) {
          expect(s.stringIndex, i, reason: 'cuerda ${6 - i}: enseñó ${s.midi}');
          expect(s.cents!.abs(), lessThan(15), reason: 'cuerda ${6 - i}: ${s.cents} cents');
        }
      }
    });

    test('con la voz casi tan fuerte como la cuerda: la cuerda o nada, nunca una nota a medias', () {
      for (final snr in [6.0, 3.0, 0.0]) {
        for (var i = 0; i < 6; i++) {
          final states = pluckOver(i, snr);
          final first = states.indexWhere((s) => s.hasNote);
          if (first < 0 || first * 50 > 400) continue; // lo que se enseñe más tarde ya no es la cuerda
          for (final s in stringPart(states, first)) {
            expect(s.stringIndex, i, reason: 'cuerda ${6 - i} a $snr dB: enseñó ${s.midi}');
            expect(s.cents!.abs(), lessThan(15), reason: 'cuerda ${6 - i} a $snr dB: ${s.cents} cents (${states.indexOf(s)})');
          }
        }
      }
    });
  });
}
