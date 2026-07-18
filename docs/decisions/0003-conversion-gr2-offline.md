# ADR 0003: conversión GR2 offline y GLB como frontera

- Estado: propuesta, pendiente del gate de derechos y animación
- Fecha: 2026-07-18

## Contexto

City1/City2 depende de 238 GR2 únicos. La DLL recuperada es Granny 2.4.0.10 de
32 bits y abre los ficheros comprimidos, pero no debe convertirse en una
dependencia del cliente o servidor Godot. El spike OBJ/MTL permite inspección y
ha demostrado mallas rígidas, aunque Assimp puede reorganizar sus vértices.

## Decisión propuesta

Ejecutar la conversión como herramienta offline, aislada de los runtimes del
juego. La frontera consumida por Godot será GLB más un manifiesto versionado con
hashes, toolchain, coordenadas, conteos fuente, materiales y diagnósticos. El
OBJ queda como artefacto de depuración; el conversor de producción emitirá GLB
directamente y no distribuirá la DLL, SDK ni import libs con el juego.

La propuesta solo pasa a aceptada cuando se confirme que la herramienta y sus
outputs pueden usarse y distribuirse en el alcance del proyecto, y cuando una
malla rígida, un actor y sus animaciones pasen las comparaciones doradas.

## Consecuencias

- El runtime Godot consume formatos abiertos y no carga Granny.
- La conversión puede fijarse y repetirse en una estación autorizada.
- Un manifiesto permite detectar pérdidas aunque un importador reorganice la
  geometría interna.
- Hay que construir un escritor GLB con UV1, skinning, clips, pivotes y
  materiales compatibles con Metin2.
- Si el gate legal o técnico falla, los assets afectados necesitan un reemplazo
  autorizado; el formato runtime no cambia.
