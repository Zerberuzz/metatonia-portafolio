import 'dart:math' as math;

import 'pitch_failure.dart';
import 'tuning.dart';

/// Qué se dice de la cuerda. Lo decide [TunerTracker] con memoria: la pantalla no compara cents por su cuenta (en el
/// borde entre dos zonas, el temblor de la lectura haría parpadear la palabra).
enum TunerZone { flat, near, inTune, sharp }

/// Lo que el afinador enseña tras cada lectura.
class TunerState {
  const TunerState({this.midi, this.stringIndex, this.cents, this.shownCents, this.zone, this.justLocked = false, this.failure});

  /// Sin sonido (o sin nota clara): la aguja se queda quieta. [failure] dice por qué, si se sabe.
  const TunerState.silent([PitchFailure? failure]) : this(failure: failure);

  /// Nota MIDI suavizada (fraccionaria), o `null` si no hay lectura.
  final double? midi;

  /// Cuerda contra la que se mide (índice 0 = la más grave), o `null` si no hay ninguna que valga.
  final int? stringIndex;

  /// Cuánto se aparta de la cuerda: negativo = baja, positivo = sube. `null` sin cuerda.
  final double? cents;

  /// Los cents que se escriben: enteros, y solo cambian cuando la lectura se aparta más de 0,7 de lo escrito
  /// (con el redondeo a secas, 12,5 parpadearía entre 12 y 13).
  final int? shownCents;

  /// `null` sin cuerda.
  final TunerZone? zone;

  bool get inTune => zone == TunerZone.inTune;

  /// Solo en la lectura en que la cuerda queda afinada (para la vibración).
  final bool justLocked;

  final PitchFailure? failure;

  bool get hasNote => midi != null;

  /// Nota entera más cercana, para nombrar lo que suena aunque no sea una cuerda.
  int? get noteMidi => midi?.round();
}

/// Convierte lecturas sueltas (cada ~50 ms, con ruido y saltos) en algo que se pueda mirar:
/// mediana de las últimas, cuerda elegida sin parpadeos y «afinada» solo si se sostiene.
///
/// **No adivina:** sin lectura no inventa una; solo sostiene la última unos instantes (`holdFrames`)
/// para que la aguja no desaparezca entre dos fotogramas, y luego la suelta.
///
/// **Se enfoca en la cuerda, no en lo que suena alrededor** (un vídeo, alguien cantando, otra guitarra): una
/// nota nueva solo se enseña cuando sus [confirmFrames] últimas lecturas quedan dentro de [confirmCents] entre sí
/// (una cuerda al aire se sostiene así; la voz, que se desliza o vibra, y la música, que cambia de nota, casi
/// nunca). Mientras se enseña una cuerda, una lectura de otra nota no la tumba: cuenta como un hueco y empieza
/// una candidata que solo la reemplaza si se confirma. Lo que no evita: una nota cantada o de sintetizador que se
/// sostiene quieta sí se lee (cualquier afinador la leería).
///
/// **Quieta sin perder precisión:** tras la mediana, la lectura se acerca a la nueva despacio si la diferencia es
/// pequeña (temblor) y deprisa si es grande (alguien gira la clavija): [calmFollow], [calmCents], [quickCents]. No se
/// redondea: con la cuerda quieta termina en su valor exacto. Y las palabras cambian con el tiempo, no con una lectura
/// suelta: cada pulsación suena 10 o 20 cents alta durante ~300 ms, y eso no es desafinarse ([leaveFrames]).
class TunerTracker {
  TunerTracker({
    this.tuning = Tuning.standard,
    this.manualString,
    this.window = 5,
    this.holdFrames = 6,
    this.lockFrames = 10,
    this.lockCents = 5,
    this.unlockCents = 8,
    this.farCents = 300,
    this.switchMargin = 0.5,
    this.jump = 0.8,
    this.confirmFrames = 4,
    this.confirmCents = 15,
    this.confirmGap = 1,
    this.calmFollow = 0.25,
    this.calmCents = 3,
    this.quickCents = 12,
    this.enterFrames = 3,
    this.leaveFrames = 8,
    this.leaveFarCents = 25,
    this.leaveFarFrames = 3,
  });

  Tuning tuning;

  /// Cuerda elegida a mano; `null` = automático.
  int? manualString;

  final int window;
  final int holdFrames;
  final int lockFrames;
  final double lockCents;
  final double unlockCents;

  /// Más lejos que esto (en cents) de la cuerda, no se mide contra ella.
  final double farCents;

  /// En automático, cuánto más cerca (en semitonos) debe quedar otra cuerda para cambiar a ella.
  final double switchMargin;

  /// Un salto mayor (en semitonos) respecto a lo reciente es otra nota: tiene que confirmarse.
  final double jump;

  /// Lecturas que necesita una nota nueva para enseñarse (~200 ms con una cada 50 ms).
  final int confirmFrames;

  /// Cuánto pueden separarse (en cents, de la más grave a la más aguda) las [confirmFrames] últimas lecturas de una
  /// nota nueva. Una cuerda ya asentada se mueve 5 o menos; una voz con 10 cents de vibrato, 16 en cuatro lecturas.
  final double confirmCents;

  /// Huecos (fotogramas sin nota) que aguanta una candidata sin empezar de cero: tras el ataque de una cuerda a
  /// veces se pierde uno.
  final int confirmGap;

  /// Qué parte de la diferencia se recorre en cada lectura cuando es de [calmCents] o menos (1 = sin suavizar).
  /// Sube hasta 0,8 con una de [quickCents] o más.
  final double calmFollow;
  final double calmCents;
  final double quickCents;

  /// Lecturas seguidas a [lockCents] o menos para decir «Casi».
  final int enterFrames;

  /// Lecturas seguidas fuera (de [lockCents] en «Casi», de [unlockCents] en «Afinada») para dejar de decirlo: ~400 ms,
  /// más que el ataque de una pulsación.
  final int leaveFrames;

  /// Más lejos que esto ya no es el ataque de una pulsación: bastan [leaveFarFrames].
  final double leaveFarCents;
  final int leaveFarFrames;

  /// Lecturas de la nota que se enseña.
  final _recent = <double>[];
  double? _smooth;
  int? _shownCents;
  int _missing = 0;
  int _lockedFrames = 0;
  bool _locked = false;
  bool _near = false;
  int _insideFrames = 0;
  int _outsideFrames = 0;
  int _farFrames = 0;
  int? _autoString;

  /// La cuerda a la que se refieren las cuentas de «Casi» y «Afinada».
  int? _judged;

  /// Una nota nueva que todavía no se ha confirmado (no se enseña).
  final _candidate = <double>[];
  int _candidateGaps = 0;

  /// Lecturas seguidas sin confirmar y sin nota que enseñar: con muchas, se dice que la nota se mueve.
  int _unconfirmed = 0;
  TunerState _last = const TunerState.silent();

  /// Olvida todo (al cambiar de afinación, de modo o de cuerda).
  void reset() {
    _dropShown();
    _candidate.clear();
    _candidateGaps = 0;
    _unconfirmed = 0;
    _last = const TunerState.silent();
  }

  void _dropShown() {
    _recent.clear();
    _smooth = null;
    _missing = 0;
    _autoString = null;
    _leaveString();
  }

  /// Lo que se sabe de la cuerda contra la que se mide; con otra (o ninguna) empieza de cero.
  void _leaveString() {
    _shownCents = null;
    _lockedFrames = 0;
    _locked = false;
    _near = false;
    _insideFrames = 0;
    _outsideFrames = 0;
    _farFrames = 0;
  }

  /// Una lectura: [midi] fraccionario, o `null` con el motivo en [failure].
  TunerState feed(double? midi, {PitchFailure? failure}) {
    if (midi == null) {
      if (_candidate.isNotEmpty && ++_candidateGaps > confirmGap) _candidate.clear();
      _unconfirmed = 0;
      return _last = _hold(failure);
    }

    // De la nota que se enseña (o un empujón pequeño): entra en la mediana.
    if (_recent.isNotEmpty && (midi - _median(_recent)).abs() <= jump) {
      _candidate.clear();
      _unconfirmed = 0;
      return _last = _accept(midi);
    }

    // Otra nota: candidata. Se olvidan las lecturas más viejas que se separen demasiado de esta: el ataque de una
    // cuerda (que baja y se asienta) queda atrás enseguida; un vibrato, que va y vuelve, nunca se queda quieto.
    _candidate.add(midi);
    _candidateGaps = 0;
    while (_spreadCents(_candidate) > confirmCents) {
      _candidate.removeAt(0);
    }
    if (_candidate.length >= confirmFrames) {
      final confirmed = [..._candidate];
      _candidate.clear();
      _unconfirmed = 0;
      _dropShown();
      late TunerState s;
      var justLocked = false;
      for (final m in confirmed) {
        s = _accept(m, settle: true);
        justLocked |= s.justLocked;
      }
      return _last = _copy(s, justLocked: justLocked);
    }

    // Sin confirmar: no se enseña. La cuerda que había se sostiene como si fuera un hueco.
    _unconfirmed++;
    final fallback = _unconfirmed > confirmFrames ? PitchFailure.unstable : _last.failure;
    return _last = _hold(fallback);
  }

  /// Un fotograma sin lectura que valga para la nota que se enseña: se sostiene unos instantes y luego se suelta.
  TunerState _hold(PitchFailure? failure) {
    _missing++;
    if (_recent.isEmpty || _missing > holdFrames) {
      _dropShown();
      return TunerState.silent(failure);
    }
    return _copy(_last);
  }

  static TunerState _copy(TunerState s, {bool justLocked = false}) => TunerState(
      midi: s.midi, stringIndex: s.stringIndex, cents: s.cents, shownCents: s.shownCents, zone: s.zone, justLocked: justLocked);

  /// Una lectura de la nota que se enseña. Con [settle] (una nota recién confirmada) no se suaviza: arrastraría el
  /// principio del ataque.
  TunerState _accept(double midi, {bool settle = false}) {
    _missing = 0;
    _recent.add(midi);
    if (_recent.length > window) _recent.removeAt(0);
    final median = _median(_recent);
    final before = _smooth;
    final smooth = _smooth = before == null || settle ? median : before + (median - before) * _follow((median - before).abs() * 100);

    final target = _target(smooth);
    if (target != _judged) _leaveString();
    _judged = target;
    if (target == null) return TunerState(midi: smooth);

    final cents = (smooth - tuning.strings[target]) * 100;
    // Las palabras salen de la mediana, no de la aguja suavizada: ya esperan varias lecturas, y con las dos esperas una
    // cuerda casi afinada tardaría el doble en decirlo.
    final justLocked = _judge((median - tuning.strings[target]).abs() * 100);
    final zone = _locked
        ? TunerZone.inTune
        : _near
            ? TunerZone.near
            : cents < 0
                ? TunerZone.flat
                : TunerZone.sharp;
    final shown = _shownCents;
    if (shown == null || (cents - shown).abs() > 0.7) _shownCents = cents.round();
    return TunerState(midi: smooth, stringIndex: target, cents: cents, shownCents: _shownCents, zone: zone, justLocked: justLocked);
  }

  double _follow(double diffCents) {
    if (calmFollow >= 1) return 1;
    final k = ((diffCents - calmCents) / (quickCents - calmCents)).clamp(0.0, 1.0);
    return calmFollow + (0.8 - calmFollow) * k;
  }

  /// Actualiza «Casi» y «Afinada» con una lectura a [off] cents de la cuerda. `true` si justo ahora queda afinada.
  bool _judge(double off) {
    final inside = off <= lockCents;
    _insideFrames = inside ? _insideFrames + 1 : 0;
    _outsideFrames = off > (_locked ? unlockCents : lockCents) ? _outsideFrames + 1 : 0;
    _farFrames = off > leaveFarCents ? _farFrames + 1 : 0;
    // Una lectura justo fuera resta, no borra lo ganado: si no, una cuerda a 4 cents se quedaría en «Casi».
    _lockedFrames = inside ? _lockedFrames + 1 : math.max(0, _lockedFrames - 2);

    if (_outsideFrames >= leaveFrames || _farFrames >= leaveFarFrames) {
      _near = false;
      _locked = false;
      _lockedFrames = 0;
    } else if (_insideFrames >= enterFrames) {
      _near = true;
    }
    if (_locked || !inside || _lockedFrames < lockFrames) return false;
    _near = true;
    _locked = true;
    _outsideFrames = 0;
    return true;
  }

  int? _target(double smooth) {
    final manual = manualString;
    if (manual != null) {
      final off = (smooth - tuning.strings[manual]).abs() * 100;
      return off > farCents ? null : manual;
    }
    final nearest = tuning.nearest(smooth);
    final current = _autoString;
    if (current == null ||
        (smooth - tuning.strings[current]).abs() - (smooth - tuning.strings[nearest]).abs() > switchMargin) {
      _autoString = nearest;
    }
    final chosen = _autoString!;
    return (smooth - tuning.strings[chosen]).abs() * 100 > farCents ? null : chosen;
  }

  static double _spreadCents(List<double> values) => (values.reduce(math.max) - values.reduce(math.min)) * 100;

  static double _median(List<double> values) {
    final sorted = [...values]..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
  }
}
