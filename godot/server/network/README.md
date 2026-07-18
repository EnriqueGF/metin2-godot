# Sesión y transporte ENet de Alpha 0.1

Este módulo implementa el recorrido de red real sobre
`AuthoritativeGameCoordinator`. El composition root construye el gateway como
`EnetGameServer.new(coordinator, account_repository)`; `pump(delta)` es el único
dueño del tick del coordinador y `stop()` realiza el guardado final.

## Contrato y límite de confianza

- `session_protocol_v1.gd` enruta login, roster, selección, chat, movimiento y
  gameplay discreto con versión 1, campos exactos y límites de bytes/valores.
  Gameplay conserva su límite original de 1024 bytes; respuestas y snapshots
  se validan y codifican con un máximo de 64 KiB.
- `enet_game_server.gd` recibe el `PackedByteArray` original de ENet y lo pasa
  por el decodificador estricto antes de invocar sesión o mundo. No expone RPC,
  `Callable`, `Variant` serializado ni objetos instanciables desde la red.
- Login liga un token opaco aleatorio al ID real del peer. Selección comprueba
  propiedad de cuenta. El gateway vuelve a comprobar para cada orden que el
  peer conserva la selección autoritativa; una revinculación revoca al peer
  anterior de forma síncrona.
- ENet usa el canal 0 fiable para órdenes, respuestas y chat. Los snapshots
  coalescibles viajan por el canal 1 no fiable ordenado. El servidor integra a
  20 Hz y publica a 10 Hz una vista de movimiento por mapa y una vista privada
  de gameplay por personaje, nunca un snapshot global.
- `gameplay_command_response` solo confirma `request_id`, orden, secuencia y
  tick. El estado llega por `gameplay_snapshot`, evitando que un ACK fiable
  tardío rebobine un snapshot más nuevo. La cola cliente conserva hasta 256
  paquetes fiables y las dos snapshots más recientes; tráfico lossy nunca
  expulsa respuestas fiables.
- Chat tiene un máximo de 240 caracteres/960 bytes y solo se difunde, incluido
  el emisor, entre selecciones activas del mismo mapa.
- La creación mantiene por sesión un ledger acotado de 64 `request_id`: un
  reintento idéntico devuelve la respuesta almacenada y otra carga con el mismo
  ID falla con `REQUEST_ID_CONFLICT`.
- El coordinador se guarda cada 30 segundos. Un fallo se contabiliza y reintenta
  a los 5 segundos; `autosave_metrics()` expone intentos, éxitos, fallos y
  último código.

## Persistencia y cuentas de prueba

`json_file_account_repository.gd` es un adaptador local/LAN. Guarda salt y hash
SHA-256, nunca la contraseña en claro. Escribe un temporal, hace `flush` y lo
renombra sobre el destino en el mismo directorio. Esa sustitución es atómica en
Linux; no se promete durabilidad frente a corte eléctrico porque GDScript no
expone `fsync` del directorio.

No se crea ninguna cuenta implícitamente. Un launcher de desarrollo debe llamar
de forma visible a `seed_test_accounts()` con sus credenciales elegidas. La
suite usa únicamente `alpha_test / alpha-pass-01` y
`beta_test / beta-pass-02`, dentro de un directorio efímero de `/tmp`.

Para uso solo local se debe enlazar `127.0.0.1`. Para una LAN de confianza puede
enlazarse `0.0.0.0` y abrirse el puerto UDP elegido en el firewall. El cliente
se conecta a la IP LAN concreta del host, no a `0.0.0.0`.

## Verificación reproducible

Desde la raíz del repositorio:

```bash
godot --headless --path godot --script res://server/tests/run_enet_session_tests.gd
godot --headless --path godot --script res://server/tests/run_enet_gameplay_gateway_tests.gd
```

La primera prueba conserva el recorrido legacy de 74 comprobaciones. La segunda
levanta el constructor de coordinador con tres clientes reales y cubre campos
privados de selección, snapshots por mapa/personaje, chat aislado, ACK estricto,
ataques cross-owner, replay de creación, revinculación sin clon, secuencia
agotada, autosave/retry y la cola acotada (133 comprobaciones).

## Deuda explícita antes de Internet/producción

- ENet fiable no cifra el tráfico: la contraseña y los tokens viajan sin TLS.
  Esta versión es solo para localhost o una LAN aislada/de confianza.
- SHA-256 salteado evita texto plano y tablas precalculadas, pero no es un KDF
  de contraseñas resistente. Producción necesita Argon2id/scrypt y migración de
  esquema, además de TLS o un intercambio autenticado.
- Faltan rate limiting, backoff de login, expiración temporal de tokens,
  exportación externa de métricas y adaptación MariaDB.
- La creación coordina roster y archivo de personaje con rollback lógico, no
  con una transacción multiarchivo durable. MariaDB deberá hacerlo atómico.
- Un fallo al salir queda retenido como agregado pendiente en el coordinador y
  se reintenta en autosave/reconexión/cierre; el gateway contabiliza y devuelve
  los fallos de persistencia en vez de ocultarlos.
- El gateway limita paquetes por `pump`, población, tamaños y catch-up, pero
  faltan límites por IP/cuenta y pruebas prolongadas de soak/pérdida de red.
