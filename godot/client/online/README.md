# Cliente online Alpha 0.1

Este módulo entrega una raíz instanciable sin modificar `client_runtime.gd` y
sin depender de una implementación de red concreta. Su estado solo cambia al
recibir respuestas o snapshots confirmados por un transporte inyectado.

## Contratos

- `online_client_root.gd`: compone UI, mundo, controles y presentación.
- `transport/client_transport.gd`: interfaz mínima (`submit_request` y tres
  señales). El adaptador ENet real debe implementarla.
- `online_client_state.gd`: reducer de login, personajes y HUD. No interpreta
  clics o predicción como estado confirmado.
- `presentation/avatar_registry.gd`: valida cada snapshot mediante
  `ProtocolV1`, reconcilia el avatar local y presenta jugadores remotos.
- `world/source_transform.gd`: única conversión global Metin2 ↔ Godot para los
  seis mapas; conserva enteros en red y centra cada mapa cerca del origen.
- `world/city_content_loader.gd`: carga terreno y objetos juntos. Los objetos
  aún bloqueados por GR2/SPT/MSE aparecen marcados como placeholders.
- `world/city_height_sampler.gd`: usa el R16 convertido para la altura visual;
  no modifica la posición autoritativa recibida.
- `ui/online_hud.gd`: emite comandos funcionales para chat, objetos, equipo,
  tienda, misión y viaje. Renderiza únicamente respuestas aceptadas.

Una integración crea `OnlineClientRoot`, llama a `configure(transport,
content_root, ...)` antes de añadirlo al árbol y deja que el transporte emita
`response_received` y `snapshot_received`. El movimiento reutiliza los
controles actuales y se reduce a ejes de `ProtocolV1`; ningún objetivo o
posición elegida por el cliente cruza la frontera.

## Verificación

Con los seis mapas convertidos bajo `generated/maps`:

```bash
godot --headless --path godot \
  --script res://client/online/tests/run_online_client_tests.gd
```

La suite verifica transformaciones y rotaciones doradas de los seis mapas,
reducer, presentación local/remota, snapshots obsoletos, cambio de mapa, los
108 sectores de terreno, los 5.707 objetos y el flujo completo del HUD con un
doble de transporte.

El sandbox visual puede abrirse directamente en el editor:

```bash
godot --editor --path godot \
  res://client/online/online_client_sandbox.tscn
```

Credenciales del doble: `test` / `test`. `MockOnlineClientTransport` está
rotulado como doble de integración: no simula gameplay ni acredita servidor,
combate o persistencia para la aceptación Alpha 0.1.
