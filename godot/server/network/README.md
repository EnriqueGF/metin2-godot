# Sesión y transporte ENet de Alpha 0.1

Este módulo ya implementa un recorrido de red real, aunque todavía no está
conectado a `server_runtime.gd` ni a `client_runtime.gd`: ambos runtimes se
mantienen sin cambios para que la integración posterior elija explícitamente
argumentos, rutas de datos y UI.

## Contrato y límite de confianza

- `session_protocol_v1.gd` define login, listado, creación y selección con
  versión 1, tipos explícitos, campos exactos y límites de bytes/valores. La
  única clase admitida por este corte es `warrior`; cada cuenta tiene como
  máximo cuatro personajes.
- `enet_game_server.gd` recibe el `PackedByteArray` original de ENet y lo pasa
  por el decodificador estricto antes de invocar sesión o mundo. No expone RPC,
  `Callable`, `Variant` serializado ni objetos instanciables desde la red.
- Login liga un token opaco aleatorio al ID real del peer. Selección comprueba
  propiedad de cuenta. `move_intent` comprueba peer, token y personaje antes de
  llegar a `AuthoritativeWorld`; el cliente nunca envía una posición final.
- ENet usa entrega fiable en el canal 0. El servidor integra a 20 Hz y publica
  snapshots autoritativos a 10 Hz solo a peers con personaje seleccionado.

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
```

La prueba levanta un servidor y dos clientes ENet reales en un `SceneTree`:
login, roster vacío, dos Warriors, rechazo de propiedad cruzada, selección,
visibilidad mutua, movimiento observado por el segundo cliente, persistencia al
desconectar, reconexión con mismo ID/posición, ausencia de clon y rechazo de un
paquete hostil sobredimensionado. También verifica que un peer no puede usar el
token de sesión de otro.

## Deuda explícita antes de Internet/producción

- ENet fiable no cifra el tráfico: la contraseña y los tokens viajan sin TLS.
  Esta versión es solo para localhost o una LAN aislada/de confianza.
- SHA-256 salteado evita texto plano y tablas precalculadas, pero no es un KDF
  de contraseñas resistente. Producción necesita Argon2id/scrypt y migración de
  esquema, además de TLS o un intercambio autenticado.
- Faltan rate limiting, backoff de login, expiración/revocación temporal de
  tokens, métricas exportadas y adaptación MariaDB.
- La creación coordina roster y archivo de personaje con rollback lógico, no
  con una transacción multiarchivo durable. MariaDB deberá hacerlo atómico.
- `AuthoritativeWorld.leave_player()` falla cerrado si no puede guardar. El
  gateway contabiliza `disconnect_persistence_failures`, escribe el error y
  devuelve fallo en cierre ordenado; la entidad conservada puede quedar ghost
  hasta reintento/intervención. No se oculta ni se elimina perdiendo estado.
- El gateway limita paquetes por `pump`, población, tamaños y catch-up, pero
  faltan límites por IP/cuenta y pruebas prolongadas de soak/pérdida de red.
