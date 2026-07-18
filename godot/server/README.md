# Base autoritativa del servidor

Este milestone introduce el núcleo de simulación y persistencia sobre el que se
conectarán auth y transporte. No abre puertos ni simula una sesión de red.

## Contratos actuales

- `protocol_v1.gd` acepta únicamente JSON primitivo con campos exactos. Un
  `move_intent` mide como máximo 512 bytes, usa versión explícita, sesión ASCII
  de hasta 64 bytes, secuencia acotada ejes enteros entre -1000 y 1000.
- El cliente entrega intención, nunca una posición final. El mundo integra esa
  intención a 20 Hz y publica snapshots validados a 10 Hz.
- Un `world_snapshot` lleva tick, secuencia, posiciones canónicas enteras y el
  último input aceptado de cada entidad. Se limita a 256 jugadores y 64 KiB;
  la zona actual limita su población a 128.
- Repetir una secuencia no vuelve a aplicar el comando. Los saltos mayores de
  120 también se rechazan, evitando que un paquete fuerce a descartar todo el
  espacio de secuencia restante.
- `join_player` presupone que auth ya autorizó sesión y personaje. Si una nueva
  sesión autorizada reclama un personaje todavía conectado, sustituye el
  binding de sesión y reutiliza la misma entidad. La sesión anterior deja de
  tener autoridad y nunca aparece un clon en la zona. El resultado declara
  `next_input_sequence`, que el cliente debe instalar al enlazar la sesión.

El transporte futuro debe entregar a `decode_client_packet()` los bytes
originales antes de invocar el mundo. No debe deserializar `Variant`, `Object`
ni llamar métodos RPC arbitrarios desde datos no confiables.

## Persistencia

`character_repository.gd` es el puerto de persistencia. El adaptador de
desarrollo `json_file_character_repository.gd` guarda un documento versionado
por personaje. Escribe y hace `flush` en un temporal del mismo directorio y
después lo renombra sobre el destino. Esa sustitución es atómica en Linux, el
target de Alpha 0.1; no existe fallback `borrar → renombrar` que deje una
ventana sin registro.

El adaptador MariaDB sigue pendiente. El mundo no contiene rutas, JSON ni SQL,
por lo que puede añadirse sin cambiar las reglas de simulación.

El runtime guarda todos los personajes conectados cada 30 segundos, además de
la salida y el cierre ordenado. La sustitución por rename es atómica para otros
procesos en Linux, pero el API GDScript no permite sincronizar el directorio:
no se promete durabilidad ante un corte eléctrico en este adaptador de Alpha.

## Decisiones provisionales y deuda visible

- El servidor heredado recibía un destino `lX/lY`, rechazaba desplazamientos de
  más de 25 m a pie y después interpolaba el movimiento. Véanse
  `src/game/src/input_main.cpp`, función `CInputMain::Move`, y
  `src/game/src/char.cpp`, funciones `GetMoveMotionSpeed` y `Move`, en la fuente
  canónica 0.4.1. El nuevo protocolo no conserva esa confianza en el destino:
  usa ejes e integración autoritativa.
- La velocidad inicial es 300 unidades Metin2/s (3 m/s), el fallback que usa
  `GetMoveMotionSpeed` cuando falta un motion. Debe sustituirse por reglas de
  clase/estado verificadas con un actor real; no afirma paridad definitiva.
- Los límites rectangulares de los seis mapas proceden de sus `setting.txt`.
  El runtime carga obligatoriamente los seis rasters autoritativos convertidos
  desde `server_attr` y conecta su `position_validator()` al mundo; un mapa
  ausente, alterado o fuera de límites falla cerrado.
- El spawn inicial usa la posición `General` de `Town.txt` para cada uno de los
  seis mapas y se valida contra `server_attr`. Una posición persistida que ya no
  sea caminable se recupera allí y se señala en el resultado de join.
- La política de catch-up limita a cinco ticks por frame. El contador/métrica de
  tiempo descartado se añadirá con observabilidad y pruebas de carga.

## Reproducción

Desde la raíz del repositorio:

```bash
godot --headless --path godot --script res://server/tests/run_server_foundation_tests.gd

godot --headless --path godot -- \
  --role=server \
  --expect-role=server \
  --smoke-test \
  --server-data-dir=/tmp/metin2-godot-server-smoke \
  --collision-content-root="$PWD/generated/maps"
```

La suite cubre el límite de bytes y campos, movimiento válido e inválido,
política de posición bloqueada, tick fijo, stop sin drift, duplicados, paquetes
antiguos, saltos de secuencia, snapshot compartido, escritura/lectura real,
desconexión, reconexión y carrera de dos sesiones sin duplicar la entidad.
