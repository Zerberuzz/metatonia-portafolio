/// Por qué no se pudo decir una nota: el afinador **nunca adivina**.
enum PitchFailure {
  /// Menos audio del necesario.
  tooShort,

  /// Casi no se oye nada.
  tooQuiet,

  /// Hay sonido pero no una nota clara (ruido, hablar, un acorde).
  unclear,

  /// Hay una nota pero se mueve o cambia (un deslizamiento, dos notas seguidas).
  unstable,
}
