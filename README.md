# Metatonía

Metatonía es una app para grupos de alabanza. Se hizo para organizar las canciones de cada domingo, con sus acordes, el tono en que se van a tocar y quién las canta.

Hay más información en [metatonia.lat](https://metatonia.lat). Está desarrollada en Flutter y se está preparando para Google Play. También compila para iOS, aunque todavía no se ha probado en un iPhone.

<p>
  <img src="capturas/servicio.webp" width="24%" alt="Canciones del domingo con su tono">
  <img src="capturas/acordes.webp" width="24%" alt="Letra con acordes">
  <img src="capturas/editor.webp" width="24%" alt="Editor de acordes">
  <img src="capturas/afinador.webp" width="24%" alt="Afinador de guitarra">
</p>

## Por qué se hizo

En un grupo de alabanza las canciones suelen acabar repartidas entre fotos, PDF y mensajes, y cada integrante trae una versión distinta. Se buscó reunir todo en un solo lugar y que cambiar el tono de una canción fuera cosa de un toque.

El primer grupo para el que se pensó toca en un local donde el wifi falla. Por eso se decidió guardar todo en el teléfono y usar la red solo para sincronizar.

## Qué se puede hacer

- Armar la lista de cada domingo y ver si una canción se repitió hace poco.
- Pasar canciones a la app desde una foto, un PDF o texto pegado.
- Cambiar el tono, hacer anotaciones y dejar que la letra avance sola mientras se toca.
- Afinar la guitarra y consultar acordes.
- Compartir el repertorio con el resto del grupo.

## Cómo se desarrolló

Los datos se guardan en SQLite con Drift. Para la sincronización se montó un servidor pequeño en Cloudflare Workers con D1.

### Sincronización

Fue una de las partes más difíciles, porque se presentaron varias situaciones:

- Dos personas pueden editar lo mismo sin conexión, y después hay que juntar los cambios.
- Una canción borrada en un teléfono podía volver a aparecer desde otro. Se optó por guardar una marca de borrado que también se sincroniza.
- Un teléfono con la fecha adelantada podía imponer sus cambios sobre los demás. Se decidió rechazar los cambios con fechas que todavía no han llegado.

También se tomó la decisión de cifrar todo en el teléfono antes de subirlo, para que el servidor no pueda leer las canciones de ningún grupo.

### Afinador

El afinador también dio trabajo. En un ensayo hay ruido y gente cantando, y a veces se detectaba la nota correcta pero en otra octava. Se agregaron filtros y una comprobación con los armónicos de la cuerda. Cuando las lecturas no coinciden no se muestra ninguna nota, ya que se consideró peor dar una equivocada.

Otro detalle fue que una cuerda suena un poco más aguda justo al pulsarla, y eso hacía parpadear el aviso de «Afinada». Se resolvió esperando a que la lectura se mantenga estable antes de cambiarlo.

## Código incluido

En este repositorio se incluyen dos partes de la app: el [transpositor de acordes](lib/src/chord_transposer.dart) y el afinador, que está en [`frame_pitch.dart`](lib/src/frame_pitch.dart) y [`tuner_tracker.dart`](lib/src/tuner_tracker.dart). El resto está en un repositorio privado.

Las pruebas se ejecutan con Dart:

```bash
dart pub get
dart test
```

El proyecto se inició en octubre de 2026 y sigue en desarrollo. Para la programación se utilizó Claude Code como apoyo.

El código se puede leer y probar, pero no reutilizar. Los detalles están en la [licencia](LICENSE).
