# Arquitectura objetivo

## Decisión central

Cliente y servidor viven en un único proyecto Godot 4.7 con tres dominios:
client, server y shared. Son ejecutables/exports distintos por rol, no el mismo
proceso en producción. El servidor arranca en modo headless y no instancia
render, audio ni UI.

Godot documenta el modo headless y exports dedicados de servidor, incluida la
posibilidad de eliminar recursos visuales del PCK:
https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_dedicated_servers.html

## Topología

~~~mermaid
flowchart LR
  C[Cliente Godot] -->|login seguro| A[Servicio de sesión/auth]
  C -->|comandos + snapshots| Z[Zone server Godot headless]
  A --> P[Adaptador de persistencia]
  Z --> P
  P --> DB[(MariaDB de transición)]
  Z --> D[Contenido compartido versionado]
  C --> D
  RAW[Fuente 0.4.1 inmutable] --> CONV[Conversores deterministas]
  CONV --> D
  OBS[Métricas, logs y trazas] --- A
  OBS --- Z
~~~

Auth puede empezar como rol del mismo proyecto y separarse como servicio cuando
la carga u operación lo justifique. El zone server es autoritativo. El cliente
nunca accede directamente a la base de datos.

## Estructura prevista

~~~text
godot/
  client/       cámara, input, render, UI y presentación
  server/       sesión, zonas, validación y adaptadores
  shared/       contratos, IDs, reglas puras y contenido
  tests/        pruebas headless de ambos roles
tools/          auditoría y conversores offline
config/         rutas locales y políticas explícitas
docs/           arquitectura, ADR, alcance y runbooks
generated/      output local no versionado de assets
~~~

Shared no puede depender de client. Las reglas compartidas deben funcionar en
headless y aceptar reloj/RNG como dependencias para poder probarse. Server puede
usar shared; client usa los contratos y una réplica de presentación, no autoridad.

## Roles de runtime

- client: ventana, input, render, audio, UI, predicción e interpolación;
- zone_server: simulación fija, interés espacial, validación, combate y spawns;
- auth: autenticación, ticket de sesión y selección de personaje;
- tooling: validadores/importadores que no se incluyen en una build pública.

El scaffold actual detecta el rol por argumento. En producción cada preset
fijará un rol y las feature tags correspondientes; no se confiará únicamente en
que el operador escriba bien un argumento.

## Coordenadas

La verdad interoperable conserva enteros Metin2 para evitar drift al persistir,
comparar o ejecutar reglas:

- 100 unidades Metin2 equivalen a 1 metro;
- CELLSCALE 200 equivale a una celda de 2 metros;
- un sector de 128 celdas mide 25.600 unidades o 256 metros;
- BasePosition se conserva como origen global entero;
- dentro de Godot cada mapa se centra en su propio origen local.

Conversión conceptual para un mapa:

~~~text
source_global = base_position + source_local
godot_x = (source_local_x - map_width / 2) / 100
godot_z = -(source_local_y - map_height / 2) / 100
godot_y = source_height / 100
~~~

La inversión de eje necesaria para igualar el cliente original se encapsulará
en SourceTransform y se fijará con fixtures, nunca repartida por scripts.

Godot recomienda mantener mapas separados cerca de su origen cuando el mundo se
divide en niveles, en vez de activar coordenadas de doble precisión sin
necesidad:
https://docs.godotengine.org/en/4.7/tutorials/physics/large_world_coordinates.html

Esta decisión se registra en docs/decisions/0002-coordenadas-locales-por-mapa.md.

## Simulación y red

- Tick de servidor fijo, con frecuencia decidida tras medir combate y carga.
- El cliente envía intención/comandos, no posiciones finales ni resultados.
- Cada comando lleva sesión, secuencia, versión y límites de tamaño.
- Snapshots llevan tick/sequence y deltas sobre estado conocido.
- La selección de transporte queda detrás de una interfaz hasta que el spike
  mida ENet/UDP frente a los requisitos reales.
- Login y recuperación de cuenta usan un canal seguro independiente del
  protocolo de gameplay.
- Ningún Variant u Object arbitrario se deserializa desde tráfico no confiable.
- Las operaciones económicas tienen ID idempotente y transacción en servidor.

El primer hito utiliza dos clientes reales y simulación de pérdida/jitter. Las
pruebas de bots y soak fijarán la frecuencia y presupuestos definitivos antes de
escalar.

## Contenido

La cadena es:

~~~text
raw fijado → parser estricto → modelo intermedio → validación →
artefacto abierto → importación Godot → manifiesto con hashes
~~~

Los conversores se ejecutan offline. Para formatos abiertos puede añadirse un
EditorImportPlugin; Godot ofrece esa extensión de importación:
https://docs.godotengine.org/en/stable/tutorials/plugins/editor/import_plugins.html

El runtime carga manifiestos por ID estable y content hash, no busca assets
mediante rutas Windows antiguas. Cliente y servidor reciben la misma versión de
catálogo, aunque el export del servidor excluya geometría/texturas.

## Persistencia

La primera versión usa un adaptador compatible con MariaDB para reducir el
riesgo de migración:

- repositorios separados para Account, Character, Inventory, Quest y Guild;
- queries parametrizadas y tipos de ancho fijo;
- migraciones de esquema versionadas;
- transacciones e idempotencia en moneda/items;
- snapshots/backups antes de cada ensayo;
- ningún SQL dentro de nodos de gameplay.

Una vez haya pruebas de compatibilidad se decide si conservar o reemplazar el
esquema. La arquitectura no ata las reglas al layout heredado.

## Lenguajes y extensiones

GDScript es la opción inicial para escenas, orquestación y reglas fáciles de
iterar. C++ mediante GDExtension solo se usa tras perfilar un cuello de botella
o cuando un conversor/librería autorizada lo exija. El C++ antiguo no se enlaza
en bloque: mezclar su memoria, SQL, red y macros con Godot conservaría justo los
riesgos que se quieren retirar.

## Seguridad y operación

- Builds de cliente y servidor separados, con allowlist de recursos.
- Secrets fuera del repositorio y del PCK.
- Límites de frecuencia/tamaño y validación semántica por comando.
- Logs estructurados con request/session/character ID, sin credenciales.
- Métricas de tick, latencia, colas, fallos DB y operaciones económicas.
- Backup/restore, shutdown ordenado y health checks.
- Fuzzing de parsers de assets y paquetes antes de procesar datos no confiables.

## Decisiones pendientes que requieren spike

1. Derechos, GLB directo y actores/animación de GR2; la viabilidad de malla
   rígida ya está demostrada.
2. Conversión o sustitución de SPT.
3. Modelo intermedio y renderer de MSE.
4. Transporte y frecuencia de tick bajo carga representativa.
5. Estrategia final de navegación en terrenos por sectores.
6. Esquema MariaDB definitivo frente a migración gradual.
7. Tecnología del launcher/parcheador.

No se congelará ninguna de estas decisiones por intuición: cada spike termina
con fixture, medición, riesgos y una ADR.
