# Plan de migración completo

## Resultado buscado

Sustituir el cliente DirectX/Python 2 y los procesos heredados auth/db/game por
un juego mantenible en Godot 4.7, conservando la identidad, datos y reglas que
se puedan usar legalmente. La primera entrega jugable comprende todos los
fundamentos y las seis variantes de City1/City2; después se amplía por sistemas
y contenido hasta retirar el runtime antiguo.

No se hará una traducción fichero por fichero. El código antiguo sirve como
especificación y oráculo de paridad. El nuevo modelo será autoritativo en
servidor, con datos convertidos y contratos versionados.

## Principios de ejecución

1. Inputs originales inmutables y fijados por commit.
2. Conversores repetibles antes que importación manual.
3. Una misma definición de reglas y contenido para cliente y servidor.
4. El servidor decide movimiento, combate, inventario y recompensas.
5. Compatibilidad con el esquema MariaDB solo detrás de adaptadores.
6. Cada fase termina con evidencia automática y un gate de continuar/parar.
7. El servidor heredado permanece aislado y nunca se expone como solución
   temporal a tráfico no confiable.
8. Paridad funcional primero; modernización visual deliberada después de tener
   comparaciones fiables.

## Fases y gates

| Fase | Trabajo | Entregable verificable | Gate de salida |
|---|---|---|---|
| 0. Línea base | Recuperar fuentes, fijar commits, inventariar mapas, DB y runtime, capturar referencias | Auditor y dossier de origen | Cero ficheros obligatorios ausentes; derechos y riesgos conocidos |
| 1. Pipeline de contenido | Normalización, grafo de dependencias, terreno, texturas, GR2, SPT, MSE, audio y actores | Conversores CLI, manifiestos y fixtures | City1/City2 convierte sin referencias ocultas; spikes GR2/SPT aprobados |
| 2. Mundo offline | Streaming por sectores, terrain splat, agua, ambiente, objetos, LOD, colisión, navegación y minimapa | Visor offline de A1/A3 y después los seis mapas | Comparación visual/geométrica aprobada y presupuestos de rendimiento fijados |
| 3. Núcleo compartido | IDs, coordenadas, reloj, snapshots, atributos, input, cámara, actor, UI y sistema de recursos | Sandbox local determinista | Replays repetibles y reglas unitarias sin dependencia del cliente |
| 4. Base online | Auth, sesión, selección/creación, zone server headless, interés espacial, snapshots, predicción/interpolación y persistencia | Dos clientes conectados a un servidor nuevo | Reconexión, movimiento y guardado autoritativos; paquetes inválidos rechazados |
| 5. Vertical slice City1/City2 | Spawns, NPC, combate básico, muerte, respawn, drops, inventario, equipo, chat, tienda, primera quest y viajes | Build jugable en los seis mapas | Matriz funcional de docs/03 aprobada y soak test sin corrupción |
| 6. Juego completo | Portar sistemas y contenido por paquetes priorizados | Releases internas incrementales | Paridad acordada por sistema, migración de datos ensayada |
| 7. Producción y retirada | Seguridad, observabilidad, despliegue, parcheo, recuperación, carga y cutover | Release candidate y runbooks | Rollback probado, SLO cumplido y runtime antiguo innecesario |

Las fases 1, 3 y el diseño de 4 pueden avanzar en paralelo una vez estabilizados
los contratos de datos. La implementación online no debe bloquear el visor
offline, pero tampoco se aceptará lógica de gameplay exclusiva del cliente.

## Detalle por fase

### Fase 0 — línea base

Estado: la integridad técnica inicial está completada. Falta el gate formal de
derechos antes de distribuir assets o builds.

- Conservar hashes, tags y herramientas utilizadas.
- Capturar vídeo, screenshots, posiciones, timings y resultados del cliente
  original en una red local aislada.
- Exportar un conjunto sanitario de cuentas/personajes de prueba; no depender de
  los restos de base de datos de la papelera.
- Crear una matriz de reglas a partir de C++, Lua, tablas proto y configuración.
- Fijar qué significa paridad y qué cambios modernos se aceptan.

### Fase 1 — contenido

- Construir el grafo transitivo de dependencias con rutas normalizadas.
- Convertir primero una baldosa, un edificio estático, un árbol, un efecto, un
  actor con esqueleto y una animación.
- Fallar con un diagnóstico accionable ante CRC, rutas, versiones o materiales
  desconocidos.
- Generar catálogos con checksum y versión del conversor.
- Separar artefactos generados del repositorio de código y del input original.
- Ejecutar un build limpio de contenido en CI sobre un fixture redistribuible.

La fase no termina con “se ve un mapa”; termina cuando el mismo input genera el
mismo output y todos sus enlaces son trazables.

### Fase 2 — mundo offline

El orden de riesgo será Shinsoo A1 y A3 como sonda, seguido de B1/B3 y C1/C3.
El milestone City1/City2 solo se considera terminado con los seis.

- Representar cada mapa en coordenadas locales centradas.
- Cargar y descargar sectores alrededor de la cámara/jugador.
- Reconstruir splat de terreno, agua, sombras, ambiente y minimapa.
- Instanciar edificios, árboles y VFX con transformaciones exactas.
- Derivar colisión y navegación de attr/server_attr y geometría aprobada.
- Crear puntos de cámara dorados y comparar capturas con el original.

### Fase 3 — núcleo

- Input reasignable: ratón clásico y opción WASD.
- Cámara, selección, target, locomoción y máquina de estados del actor.
- Tipos de ID fijos, aritmética explícita y conversión de coordenadas en un solo
  módulo.
- Catálogo de prototipos validado para mobs, items, skills y NPC.
- UI escalable: login, selección, HUD, chat, inventario, equipo y diálogos.
- Reloj de simulación fijo, RNG inyectable y replay de comandos.
- Localización y fuentes con Unicode desde el principio.

### Fase 4 — online y persistencia

- Flujo login → ticket corto → entrada a zone server; ningún secreto viaja al
  cliente más allá de lo necesario.
- Protocolo explícito, limitado y versionado; nada de serializar objetos Godot
  arbitrarios desde red.
- Interés espacial, snapshots con secuencia y cliente interpolado.
- Predicción solo donde tenga reconciliación; el servidor valida velocidad,
  colisión, cooldowns, propiedad y alcance.
- Adaptador al esquema MariaDB de transición con queries parametrizadas,
  migraciones y backups probados.
- Idempotencia para operaciones económicas y reconexión.

### Fase 5 — vertical slice

La definición exhaustiva y sus pruebas están en
docs/03-vertical-slice-city1-city2.md. Esta fase crea el primer sistema cerrado:
entrar, jugar, interactuar, combatir, obtener/usar objetos, completar una quest,
viajar y volver a encontrar el estado guardado.

### Fase 6 — expansión al juego completo

Cada paquete sigue el ciclo especificar → fixture → implementar → comparar →
carga/seguridad → aprobar:

| Paquete | Sistemas incluidos |
|---|---|
| Personaje | stats completos, clases, niveles, experiencia, alignment, muerte y respawn |
| Combate | skills, estados, resistencias, críticos, proyectiles, PvE, PvP y duelo |
| Objetos | refine, sockets, bonus, consumibles, almacén, safebox y economía |
| Social | party, whisper, amigos, bloqueo, guild, guerra y rankings |
| Comercio | intercambio seguro, tiendas, NPC shops, moneda y auditoría |
| Mundo | portales, mapas restantes, dungeons, instancias, bosses y regen |
| Contenido | quests, eventos, drops, pesca, minería y crafting donde corresponda |
| Extensiones | caballo/monturas, pets, costumes y sistemas presentes en esta versión |
| Presentación | animaciones, VFX, audio, UI completa, opciones y accesibilidad |
| Operación | GM, comandos, moderación, métricas, logs, backups y herramientas de contenido |

Antes de implementar cada sistema se confirmará que realmente pertenece a la
línea 40250 fijada; no se mezclarán forks o wikis sin procedencia.

### Fase 7 — producción

- Builds reproducibles y firmadas para cliente y servidor.
- Separación de secretos, rate limits, protección de endpoints y rotación.
- Métricas de tick, colas, latencia, errores DB, economía y sesiones.
- Pruebas de carga, soak, caos controlado, backup/restore y rollback.
- Migración ensayada sobre una copia, conciliación de cuentas/items y ventana de
  corte con criterios abortar/continuar.
- Eliminar dependencias del servidor y launcher antiguos solo después de que el
  rollback nuevo esté probado.

## Estrategia de pruebas

| Nivel | Ejemplos |
|---|---|
| Formato | golden files, fuzzing de parsers, checksums y rutas con case/CP949 |
| Regla | daño, drops, requisitos, timers, transacciones e invariantes |
| Simulación | replays deterministas y comparación contra trazas de referencia |
| Red | pérdida, jitter, duplicados, reconexión, límites y paquetes malformados |
| Integración | login a persistencia, viaje, muerte, compra, quest y logout |
| Visual | cámaras doradas por sector y diffs con tolerancias acordadas |
| Rendimiento | frame/tick profiles, memoria, streaming, bots y soak |
| Migración | importación idempotente, conciliación y rollback de una copia DB |

## Estimación de capacidad, no promesa de fecha

Tras los spikes de GR2/SPT y red se debe reestimar. Como orden de magnitud, un
equipo experimentado de 5 a 8 personas podría necesitar entre 12 y 24 meses o
más para una migración completa con contenido y operación; una sola persona
debería esperar varios años. El vertical slice puede requerir aproximadamente
6 a 10 meses si los conversores propietarios son viables. Las mayores fuentes
de variación son licencias, animaciones, VFX, quests, paridad de combate y
herramientas de contenido.

La planificación se gestionará por gates y evidencia, no por porcentaje de
ficheros portados.

## Próximos paquetes ejecutables

El conversor/visor de heightfield, el grafo de las 281 propiedades y la primera
prueba de edificios GR2 ya están ejecutados. El siguiente orden reduce primero
la incertidumbre que todavía puede invalidar el slice:

1. Ejecutar la extracción estructural de los 238 GR2 City por lote en el
   conversor desechable y localizar UV1, el tag minoritario y cualquier layout
   que el extractor estático rechace.
2. Sustituir el puente diagnóstico OBJ/Assimp por GLB directo, conservando
   conteos fuente, UV0/UV1, grupos, materiales, pivotes y flags en un manifiesto
   verificable.
3. Instanciar las propiedades de A1/A3 con `SourceTransform` y capturar cámaras
   doradas del cliente original para aprobar ejes, escala, pivotes y materiales.
4. Incorporar `attr.atr`/`server_attr` y un controlador offline sobre el terreno;
   congelar ahí los contratos `MapManifest`, `Transform` y `SourceCoordinate`.
5. Ejecutar los spikes SPT y MSE, cada uno con dependencia, apariencia, LOD y
   derechos explícitos.
6. Convertir un actor con esqueleto más idle/walk/attack antes de cerrar el gate
   GR2 o comprometer una fecha del vertical slice.
