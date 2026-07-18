# Formatos, conversión y bloqueos

## Regla de la tubería

Los assets originales son inputs de solo lectura. La conversión se ejecutará
fuera de Godot y producirá artefactos deterministas, con manifiesto, versión de
conversor, checksum del input y diagnósticos. Godot consumirá formatos
documentados y abiertos; el juego no dependerá de SDK propietarios en tiempo de
ejecución.

La normalización de rutas es parte del contrato:

- barras invertidas y unidades Windows se convierten a rutas virtuales;
- la búsqueda es insensible a mayúsculas porque el origen lo era;
- los textos se leen como UTF-8 y, si falla, CP949;
- toda sustitución requiere un alias explícito versionado;
- una dependencia no resuelta hace fallar el build de contenido.

## Inventario inicial

| Entrada | Estructura comprobada | Destino propuesto | Riesgo |
|---|---|---|---|
| setting.txt / Setting.txt | Escala, cuadrícula, base, texture set y ambiente | Manifiesto de mapa JSON/Resource | Bajo |
| height.raw | 131×131 uint16 little-endian; el núcleo es 129×129; A3/B3 tienen 20 diferencias de borde originales | R16 exacto por sector y atlas con política/manifiesto | Bajo/medio |
| attr.atr | Cabecera 2634, 256×256 bytes | Máscara de colisión/atributos y datos del servidor | Bajo |
| tile.raw | 258×258 índices de textura | Máscaras de splat o índices GPU | Medio |
| water.wtr | Cabecera 5426, mapa 128×128 y alturas de capas | Malla/máscara de agua y Resource | Medio |
| shadowmap.raw / DDS | RGB565 y DDS 256×256 | Textura importable por Godot | Bajo |
| minimap.dds | DDS 256×256 | Atlas/minimapa generado | Bajo |
| areadata / areaproperty | Instancias, transformaciones y CRC | Escena de instancias con IDs estables | Bajo |
| property | CRC a building, tree o effect | Catálogo intermedio normalizado | Bajo |
| textureset y MSENV | Texturas de terreno y ambiente | Materiales, WorldEnvironment y manifiesto | Medio |
| DDS, TGA, PNG, JPG | Imágenes | PNG/KTX2 o importación nativa, según pruebas | Bajo/medio |
| GR2 | Granny: mallas, esqueletos y animaciones | glTF/GLB y AnimationLibrary | Alto |
| SPT | SpeedTree: árboles y billboards | GLB/billboards convertidos o reemplazo autorizado | Alto |
| MSE y scripts de efecto | Partículas, materiales y referencias anidadas | Escenas VFX de Godot | Alto |
| WAV y MP3 | Audio | WAV/OGG y buses de Godot | Bajo |
| MSM/MSA/MOTLIST y datos de actores | Modelos, movimientos y bindings | Manifiestos de actor y máquinas de estado | Alto |
| server_attr | Atributos compactos del mapa para el servidor | Grid de navegación/colisión autoritativo | Medio |
| npc/regen/stone/boss/Town | Spawns y puntos de ciudad | Recursos de contenido compartidos | Bajo |
| mob_proto/item_proto | Tablas de gameplay | Esquema intermedio validado | Medio |
| quests Lua | Lógica y estado de misiones | Migración semántica a API de quests versionada | Muy alto |

## Bloqueos que deben resolverse primero

### Granny GR2

Es la ruta crítica de geometría y animación. Que los headers y librerías
heredados estén presentes no concede por sí solo derecho de redistribución ni
garantiza una conversión moderna. El spike debe:

1. inventariar versiones y dependencias internas de todos los GR2 usados;
2. demostrar una conversión repetible de un edificio, un personaje con
   esqueleto y una animación;
3. comparar ejes, escala, bind pose, materiales, UV y clips con el original;
4. documentar la herramienta y los derechos de uso;
5. escoger reemplazo autorizado si el gate legal o técnico falla.

Los 238 GR2 únicos del slice son versión 6 little-endian de 32 bits y usan
compresión de sección tipo 2. El procedimiento y toolchains candidatas están en
docs/05-spike-gr2.md.

Estado técnico a 18 de julio de 2026: el runtime recuperado es Granny 2.4.0.10.
Un extractor CLI aislado ha convertido de forma determinista un prop y
`a1-009-hotel.gr2` (17.326 vértices fuente, 9.512 triángulos y 16 grupos) y
Godot ha cargado los dos GLB con sus texturas. Esto prueba la viabilidad de
mallas rígidas representativas, no cierra el gate GR2: faltan el lote completo,
comparaciones doradas de transformaciones/materiales, GLB directo, skinning,
animaciones, rendimiento y revisión de derechos.

### SpeedTree SPT

Las 32 referencias Tree de City1/City2 (31 SPT únicos) requieren verificar la
versión del formato y las licencias. El spike debe decidir entre conversión,
horneado de geometría y billboards, o sustitución visual. El viento y los
niveles de detalle se reconstruirán en materiales y MultiMesh de Godot, no con
el runtime antiguo.

### Efectos MSE

Ocho propiedades directas apuntan a MSE, pero un efecto puede encadenar texturas,
mallas, sonidos y otros scripts. Se necesita un parser que produzca un grafo de
dependencias antes de estimar el trabajo de VFX.

### Quests y reglas del servidor

El código C++ y Lua viejo es especificación de comportamiento, no una biblioteca
que deba cargarse dentro del servidor nuevo. Antes de portar quests hay que fijar
una API reducida, persistencia de flags, timers deterministas, cancelación,
versionado y pruebas de compatibilidad.

## Gates del pipeline de contenido

1. Integridad: cero referencias no declaradas o ambiguas.
2. Legal: herramienta y output redistribuibles según los derechos del proyecto.
3. Geometría: escala, ejes, pivotes y transformaciones comparados.
4. Apariencia: materiales, transparencias, iluminación y VFX dentro de una
   tolerancia visual acordada.
5. Animación: esqueleto, root motion, eventos y duración comparados.
6. Rendimiento: LOD, batching, memoria y tiempos de importación medidos.
7. Reproducibilidad: dos ejecuciones con el mismo input generan los mismos
   checksums o diferencias justificadas.

Hasta superar estos gates no se debe prometer paridad completa del juego.
