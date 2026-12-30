import 'dart:math' as math;
import 'dart:typed_data';

/// Generadores de audio sintético para probar el detector de tono y el afinador. Son más
/// exigentes que un seno: cuerdas que se apagan y desafinan un poco, voces con
/// formantes y vibrato, ruido, zumbido de la red y el golpe del arranque.
class Rng {
  Rng(this._s);
  int _s;
  double next() {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return (_s >> 8) / (0x7fffff) * 2 - 1; // -1..1
  }
}

double midiOf(double hz) => 69 + 12 * (math.log(hz / 440) / math.ln2);
double hzOf(int midi) => 440 * math.pow(2, (midi - 69) / 12).toDouble();

/// Diferencia en cents entre dos frecuencias.
double centsBetween(double a, double b) => 1200 * (math.log(a / b) / math.ln2);

Float64List silence(int sr, double seconds, {double noise = 0.0003, int seed = 1}) {
  final rng = Rng(seed);
  return Float64List.fromList([for (var i = 0; i < (sr * seconds).round(); i++) rng.next() * noise]);
}

Float64List sine(int sr, double seconds, double hz, {double amp = 0.4}) => Float64List.fromList([
      for (var i = 0; i < (sr * seconds).round(); i++) amp * math.sin(2 * math.pi * hz * i / sr),
    ]);

/// Suma de armónicos con los pesos dados (el primero es la fundamental).
Float64List harmonicTone(int sr, double seconds, double hz, List<double> weights, {double amp = 0.4}) {
  final n = (sr * seconds).round();
  final out = Float64List(n);
  for (var k = 0; k < weights.length; k++) {
    final f = hz * (k + 1);
    if (f >= sr / 2) break;
    for (var i = 0; i < n; i++) {
      out[i] += weights[k] * math.sin(2 * math.pi * f * i / sr);
    }
  }
  return _scale(out, amp);
}

/// Cuerda de guitarra pulsada (Karplus-Strong): se apaga y su frecuencia real es
/// sr / (N + 0.5), un poco distinta de la pedida. Devuelve también esa frecuencia.
(Float64List, double) pluckedString(int sr, double seconds, double hz, {double decay = 0.9965, int seed = 7, double amp = 0.5}) {
  final n = (sr / hz - 0.5).round();
  final rng = Rng(seed);
  final buf = Float64List.fromList([for (var i = 0; i < n; i++) rng.next()]);
  var mean = 0.0;
  for (final v in buf) {
    mean += v;
  }
  mean /= n;
  for (var i = 0; i < n; i++) {
    buf[i] -= mean;
  }
  final total = (sr * seconds).round();
  final out = Float64List(total);
  var idx = 0;
  for (var i = 0; i < total; i++) {
    out[i] = buf[idx];
    buf[idx] = decay * 0.5 * (buf[idx] + buf[(idx + 1) % n]);
    idx = (idx + 1) % n;
  }
  return (_scale(out, amp), sr / (n + 0.5));
}

/// Una voz: armónicos con la envolvente de dos formantes (~700 y ~1200 Hz),
/// vibrato de ~5 Hz y un poco de temblor. [fundamentalWeight] baja la
/// fundamental (en las voces reales suele ser más débil que el segundo armónico).
Float64List voiceLike(int sr, double seconds, double hz,
    {double vibratoCents = 30, double vibratoHz = 5, double fundamentalWeight = 1, double amp = 0.4, int seed = 3}) {
  final n = (sr * seconds).round();
  final rng = Rng(seed);
  final out = Float64List(n);
  var phase = 0.0;
  final harmonics = (math.min(sr / 2 - 100, 5000) / hz).floor();
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final jitter = rng.next() * 3; // cents
    final f = hz * math.pow(2, (vibratoCents * math.sin(2 * math.pi * vibratoHz * t) + jitter) / 1200);
    phase += 2 * math.pi * f / sr;
    var s = 0.0;
    for (var k = 1; k <= harmonics; k++) {
      final fk = hz * k;
      final formant = 0.15 + math.exp(-math.pow((fk - 700) / 250, 2)) + 0.7 * math.exp(-math.pow((fk - 1200) / 300, 2));
      final w = (k == 1 ? fundamentalWeight : 1.0) * formant / k;
      s += w * math.sin(k * phase);
    }
    out[i] = s;
  }
  return _scale(out, amp);
}

/// Ruido rosa (1/f), filtro de Paul Kellet.
Float64List pinkNoise(int sr, double seconds, {double rms = 0.1, int seed = 11}) {
  final n = (sr * seconds).round();
  final rng = Rng(seed);
  final out = Float64List(n);
  var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0;
  for (var i = 0; i < n; i++) {
    final white = rng.next();
    b0 = 0.99886 * b0 + white * 0.0555179;
    b1 = 0.99332 * b1 + white * 0.0750759;
    b2 = 0.96900 * b2 + white * 0.1538520;
    b3 = 0.86650 * b3 + white * 0.3104856;
    b4 = 0.55000 * b4 + white * 0.5329522;
    b5 = -0.7616 * b5 - white * 0.0168980;
    out[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362;
    b6 = white * 0.115926;
  }
  return _scaleRms(out, rms);
}

/// Zumbido de la red (50 o 60 Hz) con sus armónicos, típico de una instalación
/// de sonido de iglesia.
Float64List hum(int sr, double seconds, double hz, {double amp = 0.1}) =>
    harmonicTone(sr, seconds, hz, [1, 0.5, 0.35, 0.2, 0.15, 0.1], amp: amp);

Float64List mix(Float64List a, Float64List b) {
  final n = math.min(a.length, b.length);
  return Float64List.fromList([for (var i = 0; i < n; i++) a[i] + b[i]]);
}

double rmsOf(Float64List x, [int from = 0, int? to]) {
  final end = to ?? x.length;
  var s = 0.0;
  for (var i = from; i < end; i++) {
    s += x[i] * x[i];
  }
  return math.sqrt(s / (end - from));
}

/// Mezcla [signal] con [noise] a la relación señal/ruido dada, en dB.
Float64List withNoise(Float64List signal, Float64List noise, double snrDb) {
  final target = rmsOf(signal) / math.pow(10, snrDb / 20);
  return mix(signal, _scaleRms(noise, target));
}

/// Cómo se ve una grabación de verdad: un silencio de reacción al principio, el
/// golpe del arranque, la nota con su ataque, y una caída suave. 1,5 s en total.
Float64List recording(int sr, Float64List note, {double lead = 0.25, double total = 1.5, bool onsetClick = true}) {
  final n = (sr * total).round();
  final out = Float64List(n);
  final rng = Rng(99);
  final start = (sr * lead).round();
  for (var i = 0; i < n; i++) {
    out[i] = rng.next() * 0.0003; // el ruido de fondo del local
  }
  for (var i = 0; i < note.length && start + i < n; i++) {
    final t = i / sr;
    final attack = math.min(1.0, t / 0.03); // 30 ms
    final fall = math.exp(-0.4 * t); // se va apagando
    out[start + i] += note[i] * attack * fall;
  }
  if (onsetClick) {
    // 20 ms de ruido de banda ancha al arrancar (el golpe de la púa, la respiración).
    for (var i = 0; i < (sr * 0.02).round(); i++) {
      out[start + i] += rng.next() * 0.25 * (1 - i / (sr * 0.02));
    }
  }
  return out;
}

/// Un deslizamiento continuo de [fromHz] a [toHz].
Float64List glide(int sr, double seconds, double fromHz, double toHz, {double amp = 0.4}) {
  final n = (sr * seconds).round();
  final out = Float64List(n);
  var phase = 0.0;
  for (var i = 0; i < n; i++) {
    final f = fromHz * math.pow(toHz / fromHz, i / n);
    phase += 2 * math.pi * f / sr;
    out[i] = amp * math.sin(phase) + 0.2 * amp * math.sin(2 * phase);
  }
  return out;
}

/// La fundamental real de un trozo de audio, medida con un análisis de Fourier
/// fino (ventana de Hann, paso de 0,02 Hz) **independiente del detector**. La de
/// Karplus-Strong no es exactamente sr/(N+0,5); medirla evita que el error del
/// fixture se cuente como error del detector.
double trueFundamental(Float64List x, int sr, double approxHz, {double from = 0.2, double to = 1.0}) {
  final a = (from * sr).round(), b = math.min((to * sr).round(), x.length);
  final n = b - a;
  final win = Float64List.fromList([for (var i = 0; i < n; i++) 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1))]);
  var best = -1.0, bestF = approxHz;
  for (var f = approxHz * 0.96; f <= approxHz * 1.04; f += 0.02) {
    var re = 0.0, im = 0.0;
    final w = 2 * math.pi * f / sr;
    for (var i = 0; i < n; i++) {
      final v = x[a + i] * win[i];
      re += v * math.cos(w * i);
      im += v * math.sin(w * i);
    }
    final mag = re * re + im * im;
    if (mag > best) {
      best = mag;
      bestF = f;
    }
  }
  return bestF;
}

Float64List concat(List<Float64List> parts) {
  final out = <double>[];
  for (final p in parts) {
    out.addAll(p);
  }
  return Float64List.fromList(out);
}

Float64List _scale(Float64List x, double peak) {
  var m = 0.0;
  for (final v in x) {
    m = math.max(m, v.abs());
  }
  if (m == 0) return x;
  return Float64List.fromList([for (final v in x) v / m * peak]);
}

Float64List _scaleRms(Float64List x, double rms) {
  final r = rmsOf(x);
  if (r == 0) return x;
  return Float64List.fromList([for (final v in x) v / r * rms]);
}


/// Una cuerda más parecida a una de verdad que un Karplus-Strong limpio: armónicos con inarmonicidad [b] (la
/// frecuencia del armónico h es f0·h·√(1 + b·h²)), que se apagan más rápido cuanto más agudos, y un pequeño
/// descenso de tono al principio ([glideCents]). [weights] son las amplitudes de los armónicos (el primero es la
/// fundamental). Normalizada a un pico de 0,3.
Float64List decayingString(int sr, double seconds, double f0, List<double> weights, {double b = 0, double glideCents = 0}) {
  final n = (sr * seconds).round();
  final out = Float64List(n);
  for (var k = 0; k < weights.length; k++) {
    final h = k + 1;
    final f = f0 * h * math.sqrt(1 + b * h * h);
    if (f > sr / 2.2) break;
    final decay = 1.2 + 0.9 * h;
    var phase = 0.0;
    for (var i = 0; i < n; i++) {
      final t = i / sr;
      phase += 2 * math.pi * f * math.pow(2, glideCents * math.exp(-t * 8) / 1200) / sr;
      out[i] += weights[k] * math.exp(-decay * t) * math.sin(phase);
    }
  }
  var peak = 0.0;
  for (final v in out) {
    if (v.abs() > peak) peak = v.abs();
  }
  for (var i = 0; i < n; i++) {
    out[i] = out[i] / peak * 0.3;
  }
  return out;
}

/// Ruido blanco (de -1 a 1 antes de mezclarlo): el soplido de un local, un ventilador.
Float64List whiteNoise(int sr, double seconds, {int seed = 21}) {
  final rng = Rng(seed);
  return Float64List.fromList([for (var i = 0; i < (sr * seconds).round(); i++) rng.next()]);
}
