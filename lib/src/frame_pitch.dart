import 'dart:math' as math;
import 'dart:typed_data';

import 'pitch_failure.dart';

sealed class FrameOutcome {
  const FrameOutcome();
}

class FrameHeard extends FrameOutcome {
  const FrameHeard(this.frequency, this.confidence, {this.level = 0});

  /// Hz.
  final double frequency;

  /// 0..1: qué tan clara era la periodicidad.
  final double confidence;

  /// Volumen del trozo (RMS, 0..1). Solo lo usa la pantalla para animar la cuerda; no entra en ninguna decisión.
  final double level;

  /// Nota MIDI fraccionaria (69 = La4 = 440 Hz).
  double get midi => 69 + 12 * (math.log(frequency / 440) / math.ln2);

  @override
  String toString() => 'FrameHeard(${frequency.toStringAsFixed(2)} Hz)';
}

class FrameSilent extends FrameOutcome {
  const FrameSilent(this.reason);
  final PitchFailure reason;

  @override
  String toString() => 'FrameSilent($reason)';
}

/// La nota de un trozo corto (~100 ms) de **una cuerda de guitarra**, para el afinador. Pensado
/// para repetirse 10 o 20 veces por segundo; la estimación de un solo tiro del detector de tono
/// (`PitchEstimator`) sigue aparte y no se toca.
///
/// Usa el mismo YIN. Lo que añade:
/// - **Filtro de banda** (63 Hz – [lowPassHz]) antes de YIN: fuera de ahí no hay nada de la cuerda que haga falta para
///   leerla, y sí ruido (el de un local es de banda ancha) y buena parte de la energía de una voz (sus formantes, 700
///   y 1200 Hz). El pasa-altos es de 1.er orden: se asienta enseguida ([highPassOrder]).
/// - Varios fotogramas dentro del trozo, que tienen que coincidir: si no, no hay nota.
/// - **Octava.** Si en un micrófono de teléfono apenas se oye la fundamental del Mi grave (82 Hz),
///   YIN puede leer su segundo armónico (165 Hz), una octava arriba y con seguridad. Se compara el
///   valle del periodo con el de su doble: si el del doble es claramente mejor, la nota es la de
///   abajo; si hay duda, **no se da nota** (nunca una equivocada con seguridad). No se usa la
///   energía a media frecuencia: el zumbido de la red y el ruido la tienen y daban octavas falsas.
///   Si la fundamental no está en la señal, no hay forma de distinguirla de la octava de arriba.
/// - **Al revés** ([subharmonicCheck]): con ruido, YIN puede quedarse con un múltiplo del periodo (la Sol una
///   octava abajo, el Mi agudo como un La); si un divisor del periodo se parece igual de bien, la nota es esa.
/// - **Afinado con los armónicos** ([spectral]): la frecuencia final sale de los picos de los armónicos de la nota
///   que leyó YIN (DFT del trozo entero), con la inarmonicidad de la cuerda descontada (los armónicos de una
///   cuerda de acero suben un poco: YIN la leía hasta 5 cents alta). Otra nota que suena a la vez (una voz)
///   arrastra a YIN hacia ella, pero solo toca uno o dos armónicos: se descartan. Si los armónicos no coinciden
///   entre sí, o se apartan de YIN más de [spectralTolCents], **no hay nota**. Nunca cambia de nota: solo busca
///   picos a ±1 bin de los armónicos de lo que leyó YIN.
///
/// **La frecuencia de muestreo es un parámetro, nunca una constante.**
class FramePitchEstimator {
  const FramePitchEstimator({
    this.minHz = 70,
    this.maxHz = 450,
    this.targetRate = 22050,
    this.yinThreshold = 0.12,
    this.silenceFloor = 0.004,
    this.agreeSemitones = 0.35,
    this.octaveSwitch = 0.5,
    this.octaveDoubt = 0.85,
    this.octaveFloor = 0.008,
    this.octaveSwitchGap = 0.02,
    this.octaveCandidates,
    this.octaveWindowCents = 80,
    this.lowPassHz = 750,
    this.subharmonicCheck = true,
    this.spectral = true,
    this.spectralTolCents = 35,
    this.spectralHarmonics = 10,
    this.spectralMaxHz = 1600,
    this.spectralFloor = 0.01,
    this.spectralAgreeCents = 8,
    this.spectralKeep = 0.6,
    this.maxInharmonicity = 0.002,
    this.highPassOrder = 1,
  });

  /// 70 Hz deja pasar el Mi grave (82 Hz) y el Re grave del Drop D (73 Hz).
  final double minHz;
  final double maxHz;
  final int targetRate;
  final double yinThreshold;

  /// Nivel RMS mínimo (de 0 a 1) para considerar que hay sonido.
  final double silenceFloor;

  /// Los fotogramas de un trozo deben quedar a menos de esto (en semitonos) de la mediana.
  final double agreeSemitones;

  /// Octava, con la diferencia normalizada por energía (0 = idénticos, 1 = sin relación) en el periodo leído y en su
  /// doble: si el del doble queda al menos [octaveSwitchGap] por debajo **y** vale menos de [octaveSwitch] veces el
  /// leído, la nota es la de abajo; si queda al menos [octaveFloor] por debajo y menos de [octaveDoubt] veces,
  /// duda y no se da nota. Por debajo de [octaveFloor] no hay nada que corregir (en una señal limpia la diferencia
  /// entre dos valles minúsculos es redondeo, no música). Con [octaveFloor] enorme la guarda queda apagada, pero
  /// **no** la de los divisores: esa usa la misma vara al revés y, con [octaveFloor] enorme, aceptaría cualquier
  /// divisor; para apagarla, [subharmonicCheck].
  final double octaveSwitch;
  final double octaveDoubt;
  final double octaveFloor;
  final double octaveSwitchGap;

  /// Las frecuencias (Hz) de las cuerdas de la afinación. Si se dan, la guarda de octava **solo actúa cuando la
  /// octava de abajo de lo que se leyó es una de ellas** (dentro de [octaveWindowCents]): una Sol leída a 196 Hz
  /// no tiene nada que corregir, porque 98 Hz no es ninguna cuerda. `null` = actúa siempre. (Se puso porque la
  /// guarda rechazaba una de cada cinco lecturas sanas de la Sol y la Re, visto en el teléfono. Había dos causas: el
  /// cociente de la función de YIN, que castiga al periodo corto, y el primer fotograma estropeado por el pasa-altos
  /// de antes ([highPassOrder]). Con audio sintético, la guarda nueva (diferencia normalizada) basta para que no pase;
  /// no se ha vuelto a comprobar en un teléfono. Se deja: no cuesta nada.)
  final List<double>? octaveCandidates;
  final double octaveWindowCents;

  /// Corte (Hz) del pasa-bajos (Butterworth de 4.º orden) antes de YIN. 0 = sin él.
  final double lowPassHz;

  /// Orden del pasa-altos de 63 Hz: 1 (el de ahora) o 2 (el de antes, solo en las pruebas). El de 2.º orden tardaba
  /// ~14 ms en asentarse al principio de cada trozo y estropeaba su primer fotograma (el valle del periodo salía peor
  /// que el del doble: la guarda de octava rechazaba cuerdas sanas, se perdía un fotograma de cuatro, y un tono limpio
  /// se leía con hasta 1,3 cents de error). Tirar esos 14 ms lo arreglaba pero quitaba audio, y con el zumbido de la
  /// red se perdía precisión; el de 1.er orden se asienta en ~3 ms y no hace falta tirar nada.
  final int highPassOrder;

  /// ¿Mirar si un divisor del periodo leído (½, ⅓, ¼) es la nota de verdad? Solo `false` en las pruebas.
  final bool subharmonicCheck;

  /// ¿Afinar la frecuencia con los picos de los armónicos? Solo `false` en las pruebas.
  final bool spectral;

  /// Más lejos que esto (cents) entre YIN y los armónicos: dos notas mezcladas, sin nota.
  final double spectralTolCents;

  /// Armónicos que se miran (hasta [spectralMaxHz]); los que quedan [spectralFloor] veces (en potencia) por debajo
  /// del más fuerte no cuentan. Un armónico que se aparta más de [spectralAgreeCents] del ajuste se descarta (lo
  /// tapa otra nota); si lo que queda pesa menos de [spectralKeep] de lo que sonaba, sin nota.
  final int spectralHarmonics;
  final double spectralMaxHz;
  final double spectralFloor;
  final double spectralAgreeCents;
  final double spectralKeep;

  /// Inarmonicidad máxima creíble (B en f_k = k·f0·√(1 + B·k²)); una de acero ronda 0,0001–0,0005.
  final double maxInharmonicity;

  bool _octaveRelevant(double readHz) {
    final candidates = octaveCandidates;
    if (candidates == null) return true;
    for (final c in candidates) {
      if ((1200 * (math.log(readHz / 2 / c) / math.ln2)).abs() <= octaveWindowCents) return true;
    }
    return false;
  }

  FrameOutcome estimate(Float64List samples, {required int sampleRate}) {
    assert(sampleRate > 0);
    final factor = math.max(1, sampleRate ~/ targetRate);
    final rate = sampleRate / factor;

    final tauMax = (rate / minHz).ceil();
    final tauMin = math.max(2, (rate / maxHz).floor());
    final window = math.max(tauMax, (rate * 0.04).round());
    final frameLen = window + tauMax + 2;

    if (samples.length < sampleRate * 0.07) return const FrameSilent(PitchFailure.tooShort);

    var x = _decimate(_removeDc(samples), factor);
    x = highPassOrder == 1 ? _highPass1(x, rate, minHz * 0.9) : _highPass(x, rate, minHz * 0.9);
    final wide = x; // sin el pasa-bajos: para los armónicos
    if (lowPassHz > 0 && lowPassHz < rate / 2) {
      x = _lowPass(_lowPass(x, rate, lowPassHz), rate, lowPassHz);
    }
    if (x.length < frameLen) return const FrameSilent(PitchFailure.tooShort);

    final level = _rms(x, 0, x.length);
    if (level < silenceFloor) return const FrameSilent(PitchFailure.tooQuiet);

    // Fotogramas que caben en el trozo (hasta 4, solapados), repartidos de punta a punta.
    final span = x.length - frameLen;
    final count = span < window ~/ 4 ? 1 : math.min(4, span ~/ (window ~/ 4) + 1);
    final starts = [for (var i = 0; i < count; i++) count == 1 ? 0 : (span * i / (count - 1)).round()];

    // La función de diferencia de cada fotograma (lo caro) se calcula una vez; luego se buscan los valles.
    final energy = Float64List(x.length + 1);
    for (var i = 0; i < x.length; i++) {
      energy[i + 1] = energy[i] + x[i] * x[i];
    }
    final frames = <(Float64List, Float64List)>[];
    for (final s in starts) {
      if (_rms(x, s, window) < silenceFloor) continue;
      final nd = Float64List(tauMax + 2);
      final cmnd = Float64List(tauMax + 2);
      _difference(x, energy, s, window, tauMax, nd, cmnd);
      frames.add((nd, cmnd));
    }
    if (frames.isEmpty) return const FrameSilent(PitchFailure.tooQuiet);

    final yin = _pickAll(frames, tauMin, tauMax, rate);
    if (yin is! FrameHeard || !spectral) return _withLevel(yin, level);
    final f = _harmonicF0(wide, rate, yin.frequency);
    // Sin armónicos que coincidan entre sí, o lejos de YIN: dos notas a la vez (YIN daría una lectura a medias).
    if (f == null || (1200 * (math.log(f / yin.frequency) / math.ln2)).abs() > spectralTolCents) {
      return const FrameSilent(PitchFailure.unclear);
    }
    return FrameHeard(f, yin.confidence, level: level);
  }

  /// La fundamental a partir de los picos de los armónicos (DFT con ventana de Hann sobre todo el trozo), cerca de lo
  /// que leyó YIN. `null` si no hay armónicos que coincidan entre sí.
  double? _harmonicF0(Float64List x, double rate, double approx) {
    final n = x.length;
    final xw = Float64List(n);
    for (var i = 0; i < n; i++) {
      xw[i] = x[i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1)));
    }
    double power(double f) {
      final w = 2 * math.pi * f / rate;
      final c = math.cos(w), sn = math.sin(w);
      var re = 0.0, im = 0.0, cr = 1.0, ci = 0.0;
      for (var i = 0; i < n; i++) {
        re += xw[i] * cr;
        im += xw[i] * ci;
        final t = cr * c - ci * sn;
        ci = cr * sn + ci * c;
        cr = t;
      }
      return re * re + im * im + 1e-30;
    }

    (double, double) refine(double center, double step) {
      final a = math.log(power(center - step)), b = math.log(power(center)), c = math.log(power(center + step));
      final denom = a - 2 * b + c;
      if (denom >= 0) return (center, b);
      final off = (0.5 * (a - c) / denom).clamp(-1.0, 1.0);
      return (center + off * step, b - 0.25 * (a - c) * off);
    }

    final bin = rate / n;
    final peaks = <(int, double, double)>[]; // armónico, Hz, log-potencia
    for (var k = 1; k <= spectralHarmonics; k++) {
      final fk = approx * k;
      if (fk > spectralMaxHz || fk > rate * 0.45) break;
      final step = bin / 2;
      var bestJ = 0;
      var bestP = -1.0;
      for (var j = -3; j <= 3; j++) {
        final p = power(fk + j * step);
        if (p > bestP) {
          bestP = p;
          bestJ = j;
        }
      }
      if (bestJ.abs() == 3) continue; // el máximo está en el borde: no es el pico de este armónico
      var (f, lp) = refine(fk + bestJ * step, step);
      (f, lp) = refine(f, step / 3);
      peaks.add((k, f, lp));
    }
    if (peaks.isEmpty) return null;
    final top = peaks.map((p) => p.$3).reduce(math.max);

    // (f_k / k)² = f0² · (1 + B·k²): una recta en k², con la amplitud como peso. Devuelve (f0, B).
    (double, double)? fit(List<(int, double, double)> ps) {
      var sw = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
      for (final (k, f, lp) in ps) {
        final w = math.exp(lp / 2);
        final xk = (k * k).toDouble(), yk = (f / k) * (f / k);
        sw += w;
        sx += w * xk;
        sy += w * yk;
        sxx += w * xk * xk;
        sxy += w * xk * yk;
      }
      if (sw == 0) return null;
      final den = sw * sxx - sx * sx;
      // Con menos de tres armónicos no se puede separar la inarmonicidad del ruido: sin ella.
      if (ps.length >= 3 && den.abs() > 1e-12) {
        final slope = (sw * sxy - sx * sy) / den;
        final a = (sy - slope * sx) / sw;
        if (a > 0) {
          final b = slope / a;
          if (b >= 0 && b <= maxInharmonicity) return (math.sqrt(a), b);
        }
      }
      return (math.sqrt(sy / sw), 0.0);
    }

    // Se quita el armónico que más se aparta (lo tapa otra nota) hasta que todos coinciden.
    var use = [for (final p in peaks) if (p.$3 >= top + math.log(spectralFloor)) p];
    for (var round = 0;; round++) {
      if (use.isEmpty || round > 3) return null;
      final r = fit(use);
      if (r == null) return null;
      final (f0, b) = r;
      var worst = -1;
      var worstCents = 0.0;
      for (var i = 0; i < use.length; i++) {
        final (k, f, _) = use[i];
        final c = 1200 * (math.log(f / (k * f0 * math.sqrt(1 + b * k * k))) / math.ln2);
        if (c.abs() > worstCents.abs()) {
          worstCents = c;
          worst = i;
        }
      }
      if (worstCents.abs() > spectralAgreeCents) {
        use = [...use]..removeAt(worst);
        continue;
      }
      // Lo que queda tiene que ser casi todo lo que sonaba.
      var kept = 0.0, all = 0.0;
      for (final p in peaks) {
        final w = math.exp(p.$3 / 2);
        all += w;
        if (use.contains(p)) kept += w;
      }
      return kept >= all * spectralKeep ? f0 : null;
    }
  }

  static FrameOutcome _withLevel(FrameOutcome o, double level) =>
      o is FrameHeard ? FrameHeard(o.frequency, o.confidence, level: level) : o;

  FrameOutcome _pickAll(List<(Float64List, Float64List)> frames, int tauMin, int tauMax, double rate) {
    final midis = <double>[];
    final confs = <double>[];
    for (final (nd, cmnd) in frames) {
      final f = _pick(nd, cmnd, tauMin, tauMax, rate);
      if (f == null) continue;
      midis.add(69 + 12 * (math.log(f.$1 / 440) / math.ln2));
      confs.add(f.$2);
    }
    // Con sonido pero sin nota clara en casi ningún fotograma: ruido, voz hablada, un acorde.
    if (midis.length < math.max(1, (frames.length * 0.75).ceil())) return const FrameSilent(PitchFailure.unclear);

    final ref = _median(midis);
    if (midis.any((m) => (m - ref).abs() > agreeSemitones)) return const FrameSilent(PitchFailure.unstable);
    final meanMidi = midis.reduce((a, b) => a + b) / midis.length;
    final f0 = 440 * math.pow(2, (meanMidi - 69) / 12).toDouble();
    final conf = confs.reduce((a, b) => a + b) / confs.length;
    return FrameHeard(f0, conf);
  }

  // ---- YIN ----

  /// Función de diferencia de YIN de un fotograma. Deja en [cmnd] la normalizada de YIN (la que decide si hay
  /// periodicidad) y en [nd] la diferencia dividida por la energía de los dos tramos que compara: 0 = idénticos,
  /// 1 = sin relación. [nd] sí se puede comparar entre dos periodos distintos (la de YIN no: divide por la media
  /// de lo anterior, y eso castiga al periodo corto, sobre todo con la señal filtrada).
  static void _difference(
      Float64List x, Float64List energy, int start, int window, int tauMax, Float64List nd, Float64List cmnd) {
    final e0 = energy[start + window] - energy[start];
    cmnd[0] = 1;
    var running = 0.0;
    for (var tau = 1; tau <= tauMax; tau++) {
      var sum = 0.0;
      for (var j = 0; j < window; j++) {
        final delta = x[start + j] - x[start + j + tau];
        sum += delta * delta;
      }
      final both = e0 + energy[start + tau + window] - energy[start + tau];
      nd[tau] = both <= 0 ? 1 : sum / both;
      running += sum;
      cmnd[tau] = running == 0 ? 1 : sum * tau / running;
    }
  }

  /// El mínimo de [v] cerca de [i], afinado con una parábola.
  static double _valley(Float64List v, int i) {
    final a = v[i - 1], b = v[i], c = v[i + 1];
    final denom = a - 2 * b + c;
    if (denom <= 1e-12) return b;
    final off = (0.5 * (a - c) / denom).clamp(-1.0, 1.0);
    return b - 0.25 * (a - c) * off;
  }

  /// (frecuencia, confianza) de un fotograma, o `null` si no hay una periodicidad clara.
  (double, double)? _pick(Float64List nd, Float64List cmnd, int tauMin, int tauMax, double rate) {
    // El primer valle claro, buscado desde el principio: si cae por debajo de `tauMin` la nota es más aguda
    // que `maxHz`, y NO se lee su múltiplo (659 Hz saldría como 330 Hz, 1318 Hz como 439 Hz: una nota
    // equivocada con seguridad). Es «sin nota».
    var tauEstimate = -1;
    for (var tau = 2; tau < tauMax; tau++) {
      if (cmnd[tau] < yinThreshold) {
        while (tau + 1 < tauMax && cmnd[tau + 1] < cmnd[tau]) {
          tau++;
        }
        tauEstimate = tau;
        break;
      }
    }
    if (tauEstimate < tauMin) return null;

    // Al revés: con ruido, el valle del periodo de verdad puede no bajar del umbral y el primero que baja es el de un
    // múltiplo (la Sol leída una octava abajo, el Mi agudo como un La). Si un divisor del periodo (½, ⅓, ¼) se parece
    // a la señal casi tanto como el periodo leído, la nota es ese divisor; si se parece algo menos pero no claramente
    // menos, duda y sin nota. La misma vara que la guarda de octava, en sentido contrario.
    for (var hops = 0; subharmonicCheck && hops < 3; hops++) {
      var moved = false;
      for (var k = 2; k <= 4; k++) {
        final center = tauEstimate / k;
        final lo = math.max(tauMin, (center * 0.96).floor());
        final hi = math.min((center * 1.04).ceil(), tauEstimate - 2);
        if (hi <= lo || lo < 2) continue;
        var sub = -1;
        for (var tau = lo; tau <= hi; tau++) {
          if (sub < 0 || nd[tau] < nd[sub]) sub = tau;
        }
        // En un borde y bajando hacia fuera: no es un valle, es la ladera de otro.
        if (sub == lo && nd[sub - 1] < nd[sub]) continue;
        if (sub == hi && nd[sub + 1] < nd[sub]) continue;
        final here = _valley(nd, tauEstimate), short = _valley(nd, sub);
        final gap = short - here;
        if (gap < octaveFloor) {
          tauEstimate = sub;
          moved = true;
          break;
        }
        if (gap < octaveSwitchGap || here >= short * octaveSwitch) return null;
      }
      if (!moved) break;
    }

    // Octava: el mejor valle cerca del periodo doble (±4 %), si cabe en lo calculado. Se comparan los dos valles por
    // su **diferencia** en [nd] (cuánto más se parece la señal a sí misma un periodo doble más allá), no por su
    // cociente: el ruido sube los dos por igual y la diferencia se queda, y en una señal limpia la diferencia entre
    // dos valles minúsculos es minúscula (el cociente de dos casi ceros era azar). Además, el del doble tiene que
    // ser claramente menor que el leído (el ruido, que mueve los dos al azar, no lo consigue).
    if (_octaveRelevant(rate / tauEstimate)) {
      final lo = (tauEstimate * 2 * 0.96).floor();
      final hi = math.min((tauEstimate * 2 * 1.04).ceil(), tauMax - 1);
      var best = -1;
      for (var tau = math.max(lo, tauEstimate + 2); tau <= hi; tau++) {
        if (best < 0 || nd[tau] < nd[best]) best = tau;
      }
      if (best > 0 && best < tauMax && cmnd[best] < yinThreshold) {
        final here = _valley(nd, tauEstimate), twice = _valley(nd, best);
        final gap = here - twice;
        if (gap < octaveFloor) {
          // nada que corregir
        } else if (gap >= octaveSwitchGap && twice < here * octaveSwitch) {
          tauEstimate = best;
        } else if (twice < here * octaveDoubt) {
          return null;
        }
      }
    }

    var refined = tauEstimate.toDouble();
    // Afinado con una parábola sobre la diferencia normalizada, en su mínimo local (la de YIN se tuerce con la
    // media que la divide y daba más error).
    while (tauEstimate > tauMin && nd[tauEstimate - 1] < nd[tauEstimate]) {
      tauEstimate--;
    }
    while (tauEstimate + 1 < tauMax && nd[tauEstimate + 1] < nd[tauEstimate]) {
      tauEstimate++;
    }
    if (tauEstimate > 1 && tauEstimate < tauMax) {
      final a = nd[tauEstimate - 1], b = nd[tauEstimate], c = nd[tauEstimate + 1];
      final denom = a - 2 * b + c;
      if (denom.abs() > 1e-12) refined = tauEstimate + 0.5 * (a - c) / denom;
    }
    return (rate / refined, (1 - cmnd[tauEstimate]).clamp(0.0, 1.0));
  }

  // ---- Utilidades de señal ----

  static double _rms(Float64List x, int start, int length) {
    var sum = 0.0;
    for (var i = 0; i < length; i++) {
      sum += x[start + i] * x[start + i];
    }
    return math.sqrt(sum / length);
  }

  static double _median(List<double> values) {
    final sorted = [...values]..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
  }

  static Float64List _removeDc(Float64List x) {
    var mean = 0.0;
    for (final v in x) {
      mean += v;
    }
    mean /= x.length;
    final out = Float64List(x.length);
    for (var i = 0; i < x.length; i++) {
      out[i] = x[i] - mean;
    }
    return out;
  }

  /// Pasa-bajos (sinc con ventana de Hann, 63 coeficientes) y submuestreo.
  static Float64List _decimate(Float64List x, int factor) {
    if (factor == 1) return x;
    const taps = 63;
    final cutoff = 0.45 / factor;
    final h = Float64List(taps);
    final mid = (taps - 1) / 2;
    var sum = 0.0;
    for (var i = 0; i < taps; i++) {
      final n = i - mid;
      final sinc = n == 0 ? 2 * cutoff : math.sin(2 * math.pi * cutoff * n) / (math.pi * n);
      final hann = 0.5 - 0.5 * math.cos(2 * math.pi * i / (taps - 1));
      h[i] = sinc * hann;
      sum += h[i];
    }
    for (var i = 0; i < taps; i++) {
      h[i] /= sum;
    }
    final outLen = (x.length - taps) ~/ factor;
    final out = Float64List(math.max(0, outLen));
    for (var o = 0; o < out.length; o++) {
      final base = o * factor;
      var acc = 0.0;
      for (var k = 0; k < taps; k++) {
        acc += x[base + k] * h[k];
      }
      out[o] = acc;
    }
    return out;
  }

  /// Biquad pasa-bajos (Butterworth); dos seguidos dan el de 4.º orden.
  static Float64List _lowPass(Float64List x, double rate, double cutoffHz) {
    final w0 = 2 * math.pi * cutoffHz / rate;
    final alpha = math.sin(w0) / (2 * (1 / math.sqrt2));
    final cosw = math.cos(w0);
    final b0 = (1 - cosw) / 2, b1 = 1 - cosw, b2 = (1 - cosw) / 2;
    final a0 = 1 + alpha, a1 = -2 * cosw, a2 = 1 - alpha;
    final out = Float64List(x.length);
    if (x.isEmpty) return out;
    var x1 = x[0], x2 = x[0], y1 = x[0], y2 = x[0];
    for (var i = 0; i < x.length; i++) {
      final y = (b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0;
      out[i] = y;
      x2 = x1;
      x1 = x[i];
      y2 = y1;
      y1 = y;
    }
    return out;
  }

  /// Pasa-altos de 1.er orden (RC): sin oscilar al arrancar, se asienta en ~3 ms a 63 Hz.
  static Float64List _highPass1(Float64List x, double rate, double cutoffHz) {
    final a = 1 / (1 + 2 * math.pi * cutoffHz / rate);
    final out = Float64List(x.length);
    var prevX = x.isEmpty ? 0.0 : x[0], prevY = 0.0;
    for (var i = 0; i < x.length; i++) {
      final y = a * (prevY + x[i] - prevX);
      out[i] = y;
      prevX = x[i];
      prevY = y;
    }
    return out;
  }

  /// Biquad pasa-altos (Butterworth, el de antes) con el estado inicial en régimen: el primer valor no es un
  /// escalón, así que no hay transitorio que se coma el principio de un trozo tan corto.
  static Float64List _highPass(Float64List x, double rate, double cutoffHz) {
    final w0 = 2 * math.pi * cutoffHz / rate;
    final alpha = math.sin(w0) / (2 * (1 / math.sqrt2));
    final cosw = math.cos(w0);
    final b0 = (1 + cosw) / 2, b1 = -(1 + cosw), b2 = (1 + cosw) / 2;
    final a0 = 1 + alpha, a1 = -2 * cosw, a2 = 1 - alpha;
    final out = Float64List(x.length);
    if (x.isEmpty) return out;
    var x1 = x[0], x2 = x[0], y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < x.length; i++) {
      final y = (b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0;
      out[i] = y;
      x2 = x1;
      x1 = x[i];
      y2 = y1;
      y1 = y;
    }
    return out;
  }
}
