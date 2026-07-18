# ADR 0001: proyecto Godot compartido con exports por rol

- Estado: aceptada
- Fecha: 2026-07-18

## Contexto

Cliente y servidor deben compartir contratos, IDs, reglas puras y manifiestos,
pero el servidor no debe cargar presentación ni aceptar decisiones del cliente.
Mantener proyectos Godot independientes duplicaría tipos y facilita que
diverjan.

## Decisión

Usar un proyecto Godot 4.7 con carpetas client, server y shared. El bootstrap
selecciona un rol; los presets de producción crean exports distintos. Shared no
depende de client. El export de servidor es headless y excluye recursos
visuales.

## Consecuencias

- Un cambio incompatible de contrato falla en un único build/test.
- Las reglas puras se pueden probar headless.
- Hay que imponer límites de dependencia y filtros de export.
- Compartir repositorio no significa compartir autoridad: el servidor sigue
  validando todos los comandos.

## Alternativas descartadas

- Dos proyectos desde el inicio: mayor aislamiento, pero duplicación y drift
  demasiado tempranos.
- Incrustar el servidor C++ antiguo: conserva red, SQL, exploits y acoplamiento
  que la migración quiere retirar.
