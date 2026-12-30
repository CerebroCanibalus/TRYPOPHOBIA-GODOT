# Documentación técnica — Tripofobia

**Revisado:** 2026-12-29  
**Ámbito:** documentación técnica del repositorio: código, sistemas, decisiones y planes.
Los documentos se escriben en español; los nombres de archivos, clases y funciones mantienen el
identificador real del código.

> La memoria viva sigue siendo [`AGENTS.md`](../AGENTS.md). Si un documento de `docs/` contradice
> al código, el código manda: actualizar el documento.

## Marcadores de estado

| Marcador | Significado |
|---|---|
| ✅ **vigente** | describe el código tal como está hoy |
| 🟡 **en diseño** | propuesta aprobada o en revisión; **aún no está en el código** |
| ⏳ **pendiente** | tarea identificada y sin empezar |
| ❌ **obsoleto** | se conserva por historia; no seguirlo |

## Índice general

| Documento | Estado | Qué cubre |
|---|---|---|
| [`arquitectura.md`](arquitectura.md) | ✅ | Ficha técnica, mapa de carpetas, sistemas, flujo del jugador, convenciones y comandos de prueba. |

## Ragdoll

| Documento | Estado | Qué cubre |
|---|---|---|
| [`ragdoll/README.md`](ragdoll/README.md) | ✅ | Índice del ragdoll: arquitectura actual, componentes, reglas duras y tests. |
| [`ragdoll/ik_en_modelos.md`](ragdoll/ik_en_modelos.md) | ✅ P0.5 | **Estándar obligatorio de IK en los modelos**: huesos de objetivo y polo, cómo se añadieron a Shiba/Coneja (script), solver `ResolverIK`, evidencia (`ik_test`). |
| [`ragdoll/animacion_procedural.md`](ragdoll/animacion_procedural.md) | 🟢 P1 | **Eliminar los clips del jugador**: pose por código (`PoseSource`), capas, plan P0–P5; §10 con las medidas de P0.5/P0/P1 v0. |
| [`ragdoll/micro_red_bolsillo.md`](ragdoll/micro_red_bolsillo.md) | 🟡 | Micro-red morfológica (`8→16→6`, ~250 pesos) y micro-red de reflejos opcional; entrenamiento local a coste $0. |

## Documentación existente fuera de `docs/` (no movida todavía)

| Documento | Qué es |
|---|---|
| [`meta/docs/Documento Central.md`](../meta/docs/Documento%20Central.md) | Diseño del juego (mundo, loop, roles, arte). |
| [`meta/docs/Sistema_Animacion_Ragdoll.md`](../meta/docs/Sistema_Animacion_Ragdoll.md) | **Normativo del ragdoll**: leyes, trampas medidas (T1–T30), rigs. |
| [`meta/docs/Estandar_Animaciones.md`](../meta/docs/Estandar_Animaciones.md) | Estándar de **clips** (poses + loop). Vigente mientras existan clips (NPCs, etc.); el jugador va a P3 de `animacion_procedural.md`. |
| [`meta/docs/Infeccion_Niebla_Roja.md`](../meta/docs/Infeccion_Niebla_Roja.md) | Plan de la infección (parches, venas, viento). |
| [`meta/docs/Isla_C2_Criticos.md`](../meta/docs/Isla_C2_Criticos.md) | Críticos medidos de la Isla C2. |
| [`meta/docs/Interactive_Background_System.md`](../meta/docs/Interactive_Background_System.md) | Fondo interactivo del menú. |
| [`src/ragdoll/README.md`](../src/ragdoll/README.md) | Índice de la librería de ragdoll (código). |
| [`src/water/README.md`](../src/water/README.md) | Sistema de agua (volúmenes, oxígeno, prefabs). |
| [`src/player/README_MOVEMENT_SYSTEM.md`](../src/player/README_MOVEMENT_SYSTEM.md) | Sistema de stamina/recursos de movimiento. |
| [`AGENTS.md`](../AGENTS.md) | Memoria viva del proyecto: decisiones, trampas medidas, pendientes. |
| [`changelog.md`](../changelog.md) | Registro de iteraciones. |

## Cómo se escribe la documentación

1. **Lo medido lleva número y origen.** Lo supuesto se marca como *estimado* o *suposición*.
2. **Los cambios de escena/recursos no se describen como editados a mano:** se anota el cambio y que
   se hace por el MCP de Godot (`heren`). No se editan `.tscn`, `.tres` ni `project.godot` a mano.
3. **Rutas reales.** Citar `res://...` o ruta relativa al repo, nunca "el script de animación".
4. **Estado visible.** Todo documento nuevo empieza con estado y fecha.
5. **Decisiones cerradas** se anotan como decisión con su motivo medido; las abiertas, como preguntas.

## Deuda documental detectada (2026-12-29)

- `AGENTS.md` enlazaba varios documentos "en `docs/`" que no existían en el árbol: esta carpeta los
  crea/centraliza. Queda por mover o enlazar el resto de `meta/docs/` cuando se decida.
- **Desfases en la doc antigua del ragdoll** (ver [`ragdoll/README.md`](ragdoll/README.md)):
  - `Sistema_Animacion_Ragdoll.md` habla de un PD con `k=3000`; el `RagdollMotor` vigente declara
    `stiffness = 4000` (los valores vigentes son los del código).
  - Lista `arm_ik.gd` como pieza en uso; el `RagdollCharacter` actual **no** usa `TwoBoneIK3D`: el
    estirón del brazo lo hace el servo sobre el objetivo (`_estirar_brazo_agarrado`).
- `project.godot` declara `config/features = ["4.8", "Forward Plus"]`; los comandos de prueba de
  `AGENTS.md` usan el binario `Godot_v4.7.1-stable`. Confirmar versión objetivo antes de tocar APIs.
