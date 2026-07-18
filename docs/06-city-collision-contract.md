# Contrato de colisión City1/City2

## Resultado

Las seis parejas `attr.atr` / `server_attr` se convierten sin alterar las
fuentes y tienen paridad completa para `block`, `water` y `banpk`: cero
discrepancias en 28.311.552 celdas de servidor. La comparación también conserva
el payload restante y coincide al excluir `0x80`, que el servidor legado
reserva para `ATTR_OBJECT` en tiempo de ejecución.

| Mapa | Cliente | Servidor autoritativo | Diferencias raw | Diferencias sin `0x80` | Diferencias flags core |
|---|---:|---:|---:|---:|---:|
| `metin2_map_a1` | 1024×1280 | 2048×2560 | 0 | 0 | 0 |
| `metin2_map_a3` | 1024×1024 | 2048×2048 | 4.194.304 | 0 | 0 |
| `metin2_map_b1` | 1024×1280 | 2048×2560 | 0 | 0 | 0 |
| `metin2_map_b3` | 1024×1024 | 2048×2048 | 0 | 0 | 0 |
| `metin2_map_c1` | 1024×1280 | 2048×2560 | 3.250.160 | 0 | 0 |
| `metin2_map_c3` | 1024×1024 | 2048×2048 | 4.194.304 | 0 | 0 |

Las diferencias raw de A3/C1/C3 son exclusivamente pares cuyo valor cliente es
el valor servidor más 128, por ejemplo `201 → 73`. Se registran; no se ocultan.
La interpretación de `0x80` como bit excluido de la comparación proviene del
contrato del servidor (`ATTR_OBJECT = 1 << 7`), no de una suposición visual.

Los valores de esos tres mapas también contienen `0x08` y `0x40`. El conversor
los conserva y los etiqueta como bits semánticamente no clasificados. No deben
reutilizarse hasta localizar el productor original o demostrar su comportamiento.

## Oráculo y formato

La implementación 0.4.1 fija los siguientes hechos:

- el cliente lee una cabecera packed de tres `uint16` little-endian con magic
  `2634`, ancho 256 y alto 256, seguida de 65.536 bytes row-major;
- cada celda cliente mide 100 unidades fuente, es decir, 1 m;
- `block=1`, `water=2` y `banpk=4` en cliente y servidor;
- el servidor divide el mapa en sectrees de 6.400 unidades y celdas de 50
  unidades: cada bloque decodificado es una matriz row-major 128×128 de
  `uint32`;
- `server_attr` empieza con ancho y alto `int32`, y para cada sección en orden
  Y/X contiene longitud `int32` y un stream LZO1X;
- el movimiento autoritativo rechaza `ATTR_BLOCK | ATTR_OBJECT`, por lo que
  agua o `banpk` no implican por sí solos una celda no caminable.

Referencias locales del oráculo:

- cliente: `src/PRTerrainLib/Terrain.h`, `Terrain.cpp` y
  `src/GameLib/MapOutdoor.cpp`;
- servidor: `src/game/src/sectree.h`, `sectree.cpp`,
  `sectree_manager.cpp`, `lzo_manager.cpp` y
  `src/libgame/src/attribute.cc`.

## Artefactos generados

`python3 tools/convert_city_attributes.py` crea, bajo
`generated/maps/<mapa>/`:

- `client_attributes_u8.bin`: raster cliente ensamblado, uint8 row-major;
- `server_attributes_le_u32.bin`: raster autoritativo descomprimido, uint32 LE
  row-major;
- `collision_manifest.json`: contrato `metin2.city_collision`, versión 1.

El manifiesto contiene commits esperados, hashes de cada `attr.atr`, hash del
`server_attr`, hashes de ambos outputs, dimensiones, resolución, base global,
histogramas de valores, conteos de flags, bits no clasificados, semántica de
`walkable` y todos los pares de discrepancia. Una diferencia core o del payload
estático normalizado hace que el comando termine con código 1. Estructuras,
tamaños, cabeceras, grids o streams LZO inválidos terminan con código 2.

Los archivos originales y sus rasters convertidos permanecen en `generated/`,
ignorado por Git. Los fixtures versionados son sintéticos y CC0; no contienen
bytes del juego.

## Consumo en Godot

`godot/shared/world/collision_grid.gd` carga exclusivamente el raster servidor,
comprueba esquema, paridad, dimensiones y SHA-256, y expone consultas por celda,
metros fuente o `Vector3` Godot para:

- flags completos;
- `block`, `water` y `banpk`;
- `walkable`, definido como ausencia de `block|object`;
- límites fuera del mapa, que siempre fallan cerrados.

La transformación centrada coincide con el loader de terreno:

```text
source_x_m = godot_x + map_width_m / 2
source_y_m = map_height_m / 2 - godot_z
```

`godot/shared/world/collision_registry.gd` carga los seis mapas de forma
atómica y coteja `server_id`, nombre, base global, dimensiones y resolución con
`CityMapRules`. Su API `is_walkable_global(map_id, Vector2i)` recibe directamente
las coordenadas enteras globales que guarda `PlayerState`. Fuera de mapa, un ID
desconocido o un registro incompleto siempre devuelven `false`.

La conexión prevista con el mundo no necesita adaptadores adicionales:

```gdscript
var collision_registry := Metin2CollisionRegistry.new()
if collision_registry.load_all(content_root) == OK:
	world.set_position_validator(collision_registry.position_validator())
```

Validación reproducible de un mapa:

```bash
godot --headless --path godot \
  --script res://tools/validate_collision_grid.gd -- \
  --collision-content-root="$PWD/generated/maps" \
  --collision-map=metin2_map_a1
```

El registro y su `Callable` se validan sobre los seis mapas con:

```bash
godot --headless --path godot \
  --script res://tools/validate_collision_registry.gd -- \
  --collision-content-root="$PWD/generated/maps"
```

La prueba coteja consultas locales y globales para una celda caminable y otra
bloqueada de cada mapa, además de los límites y un map ID desconocido.

## Límite del milestone

El raster prueba la colisión estática inicial y permite hacer autoritativo el
movimiento. `ATTR_OBJECT` también es modificado en runtime por edificios del
servidor legado; el nuevo servidor necesitará una capa mutable separada antes
de prometer paridad de objetos dinámicos. Los bits `0x08` y `0x40` siguen siendo
deuda semántica explícita.
