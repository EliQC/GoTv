# GOOTV

Reproductor IPTV estilo Netflix desarrollado en Flutter.

## Stack

- Flutter
- BetterPlayer (HLS / ExoPlayer)
- Hive + Hive Flutter para almacenamiento local

## Arquitectura

Arquitectura modular por features:

```text
lib/
  app/
  core/
    constants/
    storage/
    theme/
  features/
    home/
      presentation/
    player/
      data/
      domain/
      presentation/
```

## Cómo ejecutar

```bash
flutter pub get
flutter run
```

## Notas

- El catálogo inicial usa datos mock.
- Los favoritos/recientes se guardan localmente en Hive.
- Tema principal: fucsia `#FF008C` y negro `#0D0D0D`.
