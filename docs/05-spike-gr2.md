# Spike GR2

## Conclusión a 18 de julio de 2026

La conversión técnica de mallas rígidas GR2 de City1/City2 es viable. Un
extractor CLI basado en la ABI recuperada Granny 2.4.0.10 abrió dos fixtures,
generó OBJ/MTL/JSON con hashes y Godot 4.7 cargó GLB texturizados derivados de
ambos. El segundo fixture es el edificio real City1
`a1-009-hotel.gr2`: 17.326 vértices fuente, 9.512 triángulos y 16 grupos de
material.

Esto no cierra el gate GR2 completo. Solo prueba mallas rígidas
representativas. Faltan validar los 238 ficheros City por lote, escribir GLB
directamente, comparar transformaciones/materiales con el cliente original,
convertir actores y animaciones, medir rendimiento y resolver el uso permitido
de la toolchain y sus outputs.

## Inventario comprobado

| Campo | Resultado |
|---|---:|
| Ficheros únicos en City1/City2 | 238 |
| Tamaño conjunto | 5.720.698 bytes |
| Firma | `b867b0caf86db10f84728c7e5e19001e` |
| Endianness / puntero | little-endian / 32 bits |
| Versión de archivo | 6 en los 238 |
| Secciones | 8 en los 238 |
| Compresión de secciones | 1.666 secciones tipo 2 y 238 sin compresión |
| Tags | 237 con `2147483664` y 1 con `2147483663` |

Los tamaños declarados y las tablas de sección están dentro de rango en los 238
inputs. La inspección de `granny2.dll` y la comprobación en ejecución fijan su
versión exacta en 2.4.0.10; el cliente también conserva headers/import libs de
otras revisiones, pero no corresponden a la DLL usada. El extractor exige
`__GRANNY_VERSION__=4` y `granny24.lib` para impedir una mezcla silenciosa de
ABI.

La presencia local de DLL, headers o import libs no determina por sí sola los
derechos sobre ellos ni sobre los assets.

## Evaluación de toolchains

### SDK Granny

Es la interpretación técnica más cercana al cliente heredado. La
[FAQ oficial de Granny](https://www.radgametools.com/granny/faq.html) explica
que una licencia del SDK incluía el runtime y su fuente, y que los exporters se
licenciaban por separado. Esa información general no resuelve si los artefactos
recuperados de este proyecto pueden emplearse para producir o distribuir una
build nueva; hace falta una revisión específica antes de distribuir outputs.

### LSLib

[LSLib](https://github.com/Norbyte/lslib) se publica bajo MIT y declara soporte
de importación/exportación GR2. Sin embargo, su
[lector GR2](https://github.com/Norbyte/lslib/blob/master/LSLib/Granny/GR2/Reader.cs)
delega las compresiones Granny en un wrapper que carga `granny2.dll`. Como el
corpus City usa compresión tipo 2, no ofrece aquí un descompresor autónomo.

La revisión de su exportador glTF actual también muestra una única primitiva
con material `Dummy` para cada malla y transformación identidad para el camino
rígido. Eso puede servir de base de código o diagnóstico, pero no preserva por
sí solo los grupos, materiales y colocación que Metin2 necesita. La licencia
MIT de LSLib tampoco amplía derechos sobre la DLL o los assets de terceros.

### Extractor Windows aislado

Se implementó `spikes/gr2_windows/gr2_extract.cpp` contra Granny 2.4.0.10. El
ejecutable:

- lee desde memoria sin modificar el GR2;
- rechaza mallas deformables y datos inválidos en vez de fingir geometría;
- conserva posiciones, normales, UV0, índices y orden de winding crudos;
- registra UV1 en JSON cuando existe, porque OBJ no representa dos canales;
- exporta grupos por material, rutas de textura y el caso `Blend` usado por
  `EterGrnLib`;
- registra `ArtToolInfo`, `InitialPlacement`, layout y ancho de índice.

Se compiló y ejecutó dentro de una overlay qcow2 desechable. La imagen base
`win.qcow2` no se modificó, Windows se apagó limpiamente y la capa pasó
`qemu-img check`. El procedimiento reproducible está en
`spikes/gr2_windows/OVERLAY.md`. Ni la DLL, ni el SDK, ni el ejecutable
compilado, ni los assets se versionan en este repositorio.

## Resultados ejecutados

| Métrica | Brazier | Hotel City1 |
|---|---:|---:|
| Fixture | `zone/b/obj/general_obj_brazier.gr2` | `zone/a/building/a1-009-hotel.gr2` |
| SHA-256 GR2 | `130c2a0a8011f21e442bf1b17317fa48cc4ca3359aba2760806605a73ab7d7d3` | `2e83024ee6633fb839da0f71b90bdfc6d10d47833a68c2bfbfe63aa2c0ef13fa` |
| Mallas rígidas | 1 | 1 |
| Vértices fuente | 288 | 17.326 |
| Índices / triángulos | 504 / 168 | 28.536 / 9.512 |
| Grupos usados | 1 | 16 |
| Texturas únicas empaquetadas | 1 | 4 |
| Godot: superficies/materiales | 1 / 1 | 16 / 16 |
| SHA-256 GLB embebido | `58599b7ad7d1b116a0d8585dd6c5c9c5d5020e646337d2a07c192f8a3c5c2802` | `7641cacc2850e13b868cf1468ba50a36ba6b86f7c1b5eeedf9ecd70b93d435d1` |

El brazier se ejecutó dos veces y OBJ, MTL y JSON fueron idénticos byte a byte:

| Output | SHA-256 |
|---|---|
| OBJ | `f0097c109858f95ec6e1814c21895fcb69f6afdfa7cd1a5c37e00daf60fe2c39` |
| MTL | `0ec74286aec3c6ee72223aaa7abd5b9928926bdf0d7c454b71f24449a469327f` |
| JSON | `0b61e323553a875a6662b49e45924bde805d76eaaec6474b304aa7c7a362b5aa` |

Para el hotel, los outputs crudos del extractor tienen estos hashes:

| Output | SHA-256 |
|---|---|
| OBJ | `5723a869934b25e6fdadc4a78a91d300b853c6d6430fd297a116d8a89841398f` |
| MTL | `945ca5a854fb79cb1e730e31a854e0dde9f00405507332ef8da0da7186ac809b` |
| JSON | `b9399a11683f0028f409fa3bade84132343afed1dc3c2abb0a678547c8ea8b20` |

`tools/prepare_gr2_obj_assets.py` resolvió las cuatro texturas por el orden del
`pack/Index`, eligió las revisiones de `patch1` sobre `Zone`, convirtió DDS a
PNG y dejó un manifiesto determinista. Godot confirmó 28.536 índices, 9.512
triángulos, 16 superficies con material y cuatro imágenes embebidas.

El importador OBJ/Assimp produjo 15.445 vértices en Godot frente a los 17.326
del origen, al reorganizar la geometría referenciada. Los índices y triángulos
se conservaron y la imagen es coherente, pero esta diferencia descarta OBJ como
frontera final: el siguiente conversor debe escribir GLB directamente y validar
los conteos fuente desde su manifiesto.

## Coordenadas y apariencia

`ArtToolInfo` declara 100 unidades por metro y la base
`right=(1,0,0)`, `up=(0,0,1)`, `back=(0,-1,0)`. El visor aplica como hipótesis
explícita:

```text
raw (x, y, z) -> Godot (x, z, -y), escala 0,01
```

Con ella, el hotel ocupa un AABB de aproximadamente
`35,887 × 15,600 × 19,904 m`. La transformación está basada en los metadatos,
pero todavía debe compararse contra `EterGrnLib` y cámaras doradas del cliente
original. `InitialPlacement` queda registrado y aún no forma parte del puente
OBJ.

Evidencia visual local:

- `generated/screenshots/brazier.png`
- `generated/screenshots/a1-009-hotel.png`

La captura del hotel muestra geometría y texturas reales; una zona oscura del
tejado/trasera debe revisarse con la iluminación y los flags de material del
cliente original. La captura por sí sola no aprueba paridad.

## Repetir el puente diagnóstico en el host

Tras recuperar `output.obj`, `output.mtl` y `output.json` de la overlay, el
paquete portátil y su validación se reproducen así. El directorio de salida debe
ser nuevo o estar vacío:

```bash
raw_dir=generated/gr2-spike/fixture/run-1
portable_dir=generated/gr2-spike/fixture/portable

python3 tools/prepare_gr2_obj_assets.py \
  --obj "$raw_dir/output.obj" \
  --mtl "$raw_dir/output.mtl" \
  --metadata "$raw_dir/output.json" \
  --output-dir "$portable_dir"

assimp export "$portable_dir/model.obj" \
  "$portable_dir/model-external.glb" -f glb2

godot --headless --path godot \
  --script res://tools/repack_glb.gd -- \
  "../$portable_dir/model-external.glb" "../$portable_dir/model.glb"

godot --headless --path godot \
  --script res://tools/validate_glb.gd -- "../$portable_dir/model.glb"

godot --path godot -- \
  --role=client --model-glb="../$portable_dir/model.glb"
```

Este puente requiere ImageMagick para DDS→PNG y Assimp para OBJ→GLB. Es una
ruta de inspección; el ADR 0003 propone retirar Assimp/OBJ del contrato final.

## Estado frente a los criterios

| Criterio | Estado |
|---|---|
| CLI, hashes y versión de toolchain | Cumplido para los dos fixtures |
| Determinismo | Cumplido byte a byte en dos ejecuciones del brazier |
| Malla rígida, 16/32-bit, normales, UV0, grupos y texturas | Cumplido en los fixtures; UV1 solo queda en JSON |
| Importación GLB por Godot | Cumplido, con materiales e imágenes embebidas |
| Escala, ejes, pivotes y flags contra cliente original | Parcial; falta prueba dorada |
| GLB directo sin reorganización OBJ | Pendiente |
| Lote de los 238 City GR2 y tag minoritario | Pendiente |
| Esqueleto, pesos, clips, eventos y root motion | Pendiente |
| Rendimiento/LOD | Pendiente |
| Revisión de derechos de herramienta y outputs | Pendiente |

## Próximos fixtures y gate de salida

| Fixture | Estado / propósito |
|---|---|
| `general_obj_brazier.gr2` | Ejecutado: malla estática pequeña |
| `a1-009-hotel.gr2` | Ejecutado: edificio multi-grupo y cuatro texturas |
| GR2 City con UV1 | Localizar por extracción batch y validar segundo canal |
| GR2 con tag `2147483663` | Localizar y ejecutar |
| Personaje + idle/walk/attack | Validar esqueleto, pesos, clips, eventos y root motion |

GR2 deja de ser bloqueo solo cuando:

1. el lote City termina sin pérdidas silenciosas;
2. GLB directo y sus manifiestos pasan pruebas estructurales;
3. edificios y actores pasan comparaciones geométricas/visuales/animadas;
4. se fijan presupuestos de rendimiento y LOD;
5. la revisión de derechos autoriza el uso previsto o se aprueban reemplazos.

Hasta entonces no se sustituyen fallos por cajas silenciosas ni se afirma
paridad completa.
