# Controles cliente provisionales (Alpha 0.1)

Este módulo separa tres responsabilidades:

- `local_player_input.gd` transforma WASD y raycasts de ratón en intenciones
  secuenciadas. No mueve el avatar.
- `local_avatar_presenter.gd` muestra predicción local para que el control sea
  responsivo. Su posición no es estado de juego autoritativo.
- `apply_authoritative_snapshot(position, acknowledged_sequence)` es la entrada
  provisional para reconciliación: descarta snapshots antiguos, corrige errores
  pequeños suavemente y hace snap ante divergencias grandes.

El click conserva su origen, `requested_target` y `presentation_target`, limitado
a 40 metros solo para que la predicción del sandbox no escape indefinidamente.
`movement_wire_adapter.gd` convierte origen→destino en un eje cuantizado y
descarta las posiciones: ninguna coordenada propuesta por el cliente cruza el
límite de confianza. Este steering es provisional hasta disponer de navegación
autoritativa; el límite local **no** concede validez ni autoridad al cliente.

El cliente legado sirvió como referencia de comportamiento: el teclado combina
direcciones respecto a la cámara y el smart-click prioriza actores/objetos antes
que suelo (`PythonPlayerInputKeyboard.cpp` y `PythonPlayerInputMouse.cpp`). No se
ha trasladado su modelo de movimiento local como diseño de red.

Provisionales que faltan antes de producción:

- transporte y buffer de reenvío de inputs pendientes con ACK real;
- navmesh/pathfinding y validación de destino en servidor;
- colisión, velocidad y estados derivados de datos autoritativos;
- animaciones y modelo definitivo; el cápsula cian está rotulado expresamente
  como `AVATAR PROVISIONAL`;
- reglas de targeting, UI y filtros de selección definitivos.

Ejecutar el sandbox:

```bash
godot --path godot -- --role=client --client-controls-sandbox
```

Ejecutar pruebas headless:

```bash
godot --headless --path godot \
  --script res://client/tests/client_controls_test_runner.gd
```
