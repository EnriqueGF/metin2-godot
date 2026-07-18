# Vertical slice: City1 y City2

## Alcance

El vertical slice es una porción cerrada del juego, no una demo de render. Un
usuario puede crear/seleccionar personaje, entrar en cualquiera de las seis
ciudades, moverse e interactuar con autoridad de servidor, combatir, obtener y
usar objetos, hablar/comprar, completar una quest sencilla, viajar, salir y
recuperar su estado.

| Reino | City1 | City2 |
|---|---|---|
| Shinsoo | metin2_map_a1, ID 1 | metin2_map_a3, ID 3 |
| Chunjo | metin2_map_b1, ID 21 | metin2_map_b3, ID 23 |
| Jinno | metin2_map_c1, ID 41 | metin2_map_c3, ID 43 |

A1 y A3 son la sonda técnica inicial. No reducen el alcance: el hito solo se
aprueba al pasar la misma matriz en A/B/C.

## Recorrido de aceptación

1. Arrancar auth, persistencia y un zone server headless desde un entorno limpio.
2. Iniciar dos clientes, autenticar dos cuentas de prueba y crear/seleccionar
   personajes.
3. Entrar en City1 del reino elegido en una posición válida.
4. Ver al otro jugador y NPC/mobs cercanos; caminar con ratón o WASD sin
   atravesar zonas bloqueadas.
5. Abrir mapa/minimapa, chat e inventario; seleccionar un objetivo.
6. Combatir un mob, recibir daño, derrotarlo, ver un drop y recogerlo.
7. Equipar o usar el item y comprobar que el servidor actualiza stats/estado.
8. Hablar con un NPC, comprar un item y completar una quest introductoria.
9. Viajar City1 ↔ City2, morir/respawnear al menos una vez y continuar.
10. Forzar una desconexión, reconectar, cerrar sesión y volver a entrar.
11. Verificar posición permitida, inventario, equipo, moneda, quest y stats
    persistidos sin duplicación.

El recorrido se automatiza en lo posible y conserva una ejecución manual para
presentación, cámara y sensación de control.

## Criterios por dominio

### Mundo y presentación

- Las 108 carpetas de sector se convierten sin fallback silencioso.
- Los R16 por sector conservan las alturas exactas; las 20 discrepancias
  originales de A3/B3 tienen una política de costura aprobada visualmente.
- Texturas de terreno/splat, agua, sombras, ambiente y niebla se reconstruyen.
- Las 5.707 instancias mantienen CRC/ID, posición, orientación y escala.
- Las 241 referencias Building (238 GR2 únicos), 32 Tree (31 SPT únicos) y 8
  Effect se convierten o tienen un reemplazo aprobado y trazado.
- Los dos alias hay_01/hay_02 se validan visualmente.
- Streaming no produce huecos, pop destructivo ni referencias colgantes.
- Minimap/atlas y marcadores coinciden con la posición canónica.
- Hay cámaras doradas en City1/City2 de cada reino para comparación de imagen.

### Control y actor

- Ratón clásico y WASD son reasignables; ambas rutas producen comandos
  equivalentes.
- Cámara orbita, hace zoom y evita clipping grave.
- Click-to-move, movimiento directo, selección y cambio de target funcionan.
- Idle, walk, run, attack, hit, death y respawn tienen transiciones válidas.
- Colisión y zonas block/water/banpk respetan los datos originales acordados.
- El cliente interpola jugadores remotos; la reconciliación local no teleporta
  en condiciones de red del test salvo corrección justificada.

### Cuenta y sesión

- Login correcto/incorrecto no filtra detalles de credenciales.
- Creación y selección aplican límites de nombre/clase/reino en servidor.
- Los tickets caducan, no se reutilizan y se invalidan al cerrar sesión.
- Una sesión duplicada sigue una política explícita y testeada.
- La reconexión recupera el personaje sin clonarlo en dos zonas.

### Mundo online

- Dos clientes ven spawn, movimiento, chat, combate, drops y despawn de forma
  coherente.
- El zone server decide posición, velocidad, colisión e interés espacial.
- Entrar/salir del radio de interés crea y retira entidades sin IDs reciclados
  prematuramente.
- Pérdida, jitter, duplicados y reordenación no duplican comandos ni corrompen
  estado.
- Cambio City1/City2 es atómico: el personaje no queda en dos zonas ni en ninguna.

### Combate básico

- Un ataque exige target, alcance, estado y cooldown válidos.
- El servidor calcula hit, daño, muerte, experiencia y recompensa.
- Al menos una clase tiene ataque normal completo; las demás pueden usar el
  mismo esqueleto temporal solo si queda visible como deuda del slice.
- Un mob básico tiene aggro, persecución, ataque, retorno y muerte.
- Muerte y respawn del jugador limpian estados y eligen un Town válido.
- RNG del test es sembrable; los resultados se pueden reproducir.

### Items e inventario

- Drop y pickup validan propietario, distancia, capacidad y existencia.
- Inventario rechaza solapes, índices fuera de rango y cantidades inválidas.
- Usar/equipar valida clase, nivel, slot y propiedad.
- Moneda y compra se actualizan en una sola transacción.
- Repetir un paquete o reconectar no duplica item, moneda ni recompensa.

### NPC, tienda y quest

- NPC se genera desde los datos del mapa y abre diálogo dentro del alcance.
- Una tienda permite listar y comprar con resultado autoritativo.
- Una quest introductoria tiene inicio, condición, recompensa y flag persistido.
- Los timers/flags de quest se prueban sin ejecutar scripts arbitrarios del
  cliente.
- El diálogo se localiza y no depende de encoding regional del sistema.

### UI y audio básicos

- Login, selección, HUD, target, chat, inventario, equipo, NPC shop, quest y
  opciones son usables a las resoluciones mínimas acordadas.
- Escala de UI y fuente no cortan los textos de prueba.
- Feedback de click, hit, item, UI y ambiente tiene volumen y bus controlables.
- Errores de red y servidor ofrecen una salida recuperable.

### Persistencia

- Account, Character, Position, Inventory, Equipment, Currency y QuestState
  tienen repositorios/adaptadores separados.
- Logout normal, desconexión y shutdown ordenado no pierden una operación
  confirmada.
- Backup y restore del dataset de prueba recrean el mismo recorrido.
- Una migración repetida es idempotente o se rechaza de forma segura.

### Seguridad mínima

- Tamaños, enums, IDs, índices, strings y frecuencia se validan antes de usar.
- Paquetes truncados, desconocidos o malformados no tumban el servidor.
- SQL usa parámetros y el cliente nunca entrega una query.
- Contraseñas/tokens no aparecen en logs.
- El servidor heredado no forma parte de la ruta pública.

## Matriz obligatoria

Cada celda se ejecuta al menos en Linux; plataformas de cliente adicionales se
añaden cuando se decida el target de release.

| Prueba | A1 | A3 | B1 | B3 | C1 | C3 |
|---|---:|---:|---:|---:|---:|---:|
| Carga y costuras de terreno | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Objetos, árboles y VFX | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Colisión/atributos | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| NPC y spawns básicos | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Entrada y Town/respawn | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Minimap y coordenadas | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Dos clientes e interés | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Viaje City1/City2 | ↔ | ↔ | ↔ | ↔ | ↔ | ↔ |

La marca representa el requisito, no el estado actual.

## Presupuestos y medición

No se inventa un hardware objetivo a mitad del port. Durante la sonda A1/A3 se
registran:

- equipo de referencia y resolución;
- percentiles de frame time de CPU/GPU, memoria y stutter de streaming;
- tick time, memoria, ancho de banda y entidades por zona;
- latencia, pérdida y jitter de los perfiles de red;
- tiempos de arranque, cambio de mapa y reconexión.

Después del perfil se congelan límites numéricos para 60 FPS de cliente donde el
hardware objetivo lo permita, frecuencia estable de servidor y una carga de
bots representativa. El slice no se aprueba solo por promedio: se revisan
percentiles y picos.

## Gates internos

1. Terrain gate: A1 sin costuras y coordenadas verificadas.
2. Asset gate: edificio, árbol, VFX y actor animado convertidos legalmente.
3. Six-map gate: los seis mapas cargan con manifiestos limpios.
4. Offline gameplay gate: control, actor, colisión y UI base.
5. Online movement gate: dos clientes, autoridad y reconexión.
6. Economy gate: combate → drop → pickup → equip/uso → compra sin duplicados.
7. Quest/travel gate: quest, City1/City2 y persistencia.
8. Release gate: matriz, seguridad, carga, soak, backup y documentación.

Un gate fallido genera un issue con fixture reproducible; no se oculta con
fallbacks de contenido.

## Fuera del vertical slice

Guild wars, comercio entre jugadores, refine completo, todas las skills, todos
los mapas/dungeons, eventos, sistemas de montura/pet y el catálogo completo de
quests pertenecen a la fase de expansión. Sus contratos pueden diseñarse, pero
no bloquean este slice salvo que una dependencia de datos lo exija.
