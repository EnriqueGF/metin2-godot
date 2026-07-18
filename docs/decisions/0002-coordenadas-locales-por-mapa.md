# ADR 0002: enteros Metin2 persistidos y coordenadas locales por mapa

- Estado: aceptada
- Fecha: 2026-07-18

## Contexto

El origen usa posiciones globales enteras con BasePosition, mientras Godot usa
floats para Node3D. Las seis ciudades están separadas globalmente, pero cada una
mide aproximadamente un kilómetro y se carga como nivel independiente.

## Decisión

Persistir y comunicar la posición canónica en enteros Metin2, con 100 unidades
por metro. Convertirla mediante un único SourceTransform a coordenadas Godot
centradas por mapa. X de origen se convierte en X de Godot; Y de origen se
convierte en Z negativa, igual que el render heredado construía su eje de suelo.
Mantener BasePosition en el manifiesto y no activar builds de doble precisión
por defecto.

## Consecuencias

- No hay pérdida acumulativa al guardar/cargar ni al comparar el legado.
- Física y render trabajan cerca del origen.
- Portales y viajes convierten por map ID más posición canónica.
- Toda inversión de ejes y redondeo debe tener tests dorados.
- Si aparece un mapa continuo mucho mayor, se reabre la ADR con mediciones.
