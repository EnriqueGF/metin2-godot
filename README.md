# Metin2 Godot Migration

Migración trazable del cliente y del servidor de Metin2 40250 (`0.4.1`) a
Godot 4.7. El objetivo no es envolver el ejecutable antiguo: es sustituir el
render, la simulación y el servidor de juego manteniendo paridad funcional y
datos convertibles.

Estado actual:

- fuentes canónicas recuperadas y fijadas por commit;
- City1 y City2 de Shinsoo, Chunjo y Jinno auditadas: 112 sectores, 5.707
  instancias y cero dependencias obligatorias conocidas ausentes;
- conversor determinista de heightfields ejecutado sobre los seis mapas;
- grafo transitivo de las 281 propiedades directas construido;
- spike de GR2 estático ejecutado con una prop pequeña y un edificio City1 real,
  ambos importados y renderizados por Godot con materiales;
- proyecto mínimo compartido cliente/servidor ejecutable en Godot 4.7;
- verificador reproducible de los inputs de migración;
- plan completo, arquitectura objetivo y criterios del primer vertical slice.

Esto es una línea base y una prueba de viabilidad, no el juego ya migrado. Siguen
abiertos los gates de actores/animaciones GR2, SPT, MSE, colisión, gameplay, red,
persistencia y derechos de distribución.

Los binarios y assets originales no se copian a este repositorio. Las rutas
locales se configuran copiando `config/source-layout.example.json` a
`config/source-layout.local.json`.

## Comprobación rápida

```bash
cp config/source-layout.example.json config/source-layout.local.json
python3 tools/audit_sources.py \
  --config config/source-layout.local.json \
  --output reports/source-audit.json
godot --headless --path godot -- \
  --smoke-test --expect-role=server
godot --headless --path godot -- \
  --role=client --smoke-test --expect-role=client
```

La auditoría termina con código `0` solo cuando todas las comprobaciones
obligatorias pasan.

El primer conversor de terreno une las muestras de cada sector, comprueba todas
las costuras y genera R16 más un manifiesto determinista para los seis mapas:

```bash
python3 tools/convert_city_terrain.py
```

El grafo transitivo conocido de objetos se comprueba con:

```bash
python3 tools/audit_city_asset_dependencies.py
```

El visor de heightfield de A1 se abre con:

```bash
godot --path godot -- --role=client --terrain-map=metin2_map_a1
```

El spike Windows de GR2, el empaquetado de texturas y las validaciones GLB están
documentados en [docs/05-spike-gr2.md](docs/05-spike-gr2.md). Los outputs locales
se generan bajo `generated/`, que está ignorado por Git; el repositorio no
incluye DLL, headers, librerías ni assets propietarios.

Consulta [la auditoría](docs/00-auditoria-origen.md),
[el plan](docs/01-plan-migracion.md) y
[el alcance City1/City2](docs/03-vertical-slice-city1-city2.md).

## Evidencia visual local

- [Heightfield completo de Shinsoo City1](generated/screenshots/a1-terrain.png)
- [Prop GR2 `general_obj_brazier`](generated/screenshots/brazier.png)
- [Edificio GR2 City1 `a1-009-hotel`](generated/screenshots/a1-009-hotel.png)

Las capturas prueban que Godot consume los artefactos; todavía no son una
comparación dorada con el cliente original.

## Fuentes de referencia fijadas

| Componente | Versión | Commit | Ruta local |
|---|---:|---|---|
| Cliente y assets | `0.4.1` | `bb19e9abda71c4545d35a3f9bf8cfedf3ce3c7b7` | `/var/mnt/games/Metin2/source/client-0.4.1` |
| Servidor y gamefiles | `0.4.1` | `7ee9c84bd348b94326aeaa7d6bbb2c8c6ca34318` | `/var/mnt/games/Metin2/source/server-0.4.1` |
| Engine | `4.7.stable` | `5b4e0cb0f` | `godot` |

Estas fuentes provienen de The Old Metin2 Project y advierten expresamente de
restricciones legales y riesgos de seguridad. Antes de distribuir cualquier
build hay que completar el gate de licencias descrito en el plan.
