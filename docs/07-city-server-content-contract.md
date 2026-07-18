# Contrato de contenido servidor City1/City2

## Resultado

`convert_city_server_content.py` reconstruye las posiciones `Town.txt` y todas
las reglas de `npc.txt`, `regen.txt`, `stone.txt` y `boss.txt` de los seis mapas.
El resultado conserva los vnums originales y las coordenadas globales; no
inventa NPC, mobs o spawns para llenar huecos.

| Mapa | Reglas | Vnums únicos |
|---|---:|---:|
| `metin2_map_a1` | 1.052 | 70 |
| `metin2_map_a3` | 597 | 61 |
| `metin2_map_b1` | 1.037 | 71 |
| `metin2_map_b3` | 550 | 61 |
| `metin2_map_c1` | 1.048 | 71 |
| `metin2_map_c3` | 595 | 61 |
| **Total** | **4.879** | — |

Cada `server_content_manifest.json` declara el esquema
`metin2.city_server_content` versión 1, commit de servidor, hashes de las seis
fuentes, posición local/global/Godot, área, dirección, tiempo de respawn,
cantidad máxima, agresividad y referencia a fichero/línea.

## Semántica conservada

El parser sigue `src/game/src/regen.cpp`:

- `m`: mob/NPC individual;
- `g`: grupo;
- `ga`: grupo agresivo;
- `e`: área de exclusión sin vnum;
- `r`: grupo de grupos;
- `s`: spawn libre del mapa.

La duración acumula sufijos `h/m/s` como el legado; una cadena de dígitos sin
sufijo vale cero. El campo de porcentaje se conserva como
`percent_legacy_ignored`, porque el lector 0.4.1 lo consume pero no lo aplica.
Resolver `group`/`group_group` contra sus tablas y ejecutar respawns pertenece a
la simulación autoritativa, no al conversor.

## Consumo y validación

`godot/server/content/city_content_catalog.gd` carga los seis manifiestos como
una unidad y falla cerrado. Verifica esquema y campos exactos, identidad del
mapa, presencia/formato de hashes, conteos, vnums, IDs únicos, Town, bases globales,
transformación centrada y límites de cada centro de spawn. Expone consultas por
mapa/vnum y las parejas Alpha `1↔3`, `21↔23`, `41↔43`.

Las parejas son una decisión de recorrido de la Alpha, no una afirmación de que
el servidor 0.4.1 contuviera un único portal canónico. El destino usa el Town
general original y debe someterse a las reglas de viaje del gameplay.

Reproducción:

```bash
python3 tools/convert_city_server_content.py
godot --headless --path godot \
  --script res://tools/validate_city_content_catalog.gd -- \
  --content-root="$PWD/generated/maps"
```

La validación cruza además cada Town con `server_attr`; los seis son caminables.
Los artefactos derivados permanecen en `generated/`, fuera de Git.

## Límite actual

El catálogo hace los datos consumibles, pero no afirma que ya existan entidades
vivas. Instanciación, interés, IA, combate, drop y respawn solo cuentan cuando
la suite de gameplay autoritativo los recorra y el cliente los reciba por red.
