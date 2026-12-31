# Ragdoll — índice del sistema

**Estado:** ✅ vigente (documento de índice) · **Revisado:** 2026-12-29  
**Código:** `src/ragdoll/` · **Normativo antiguo:** [`meta/docs/Sistema_Animacion_Ragdoll.md`](../../meta/docs/Sistema_Animacion_Ragdoll.md) ·
**Índice de código:** [`src/ragdoll/README.md`](../../src/ragdoll/README.md)

---

## 1. Qué es

Un **ragdoll activo**: el personaje tiene un esqueleto físico real (cuerpos articulados) y una
**pose objetivo** que un servo intenta alcanzar cada tick de física. La física decide cómo llegar
(peso, contactos, empujones). No es un "muñeco que se cae".

La regla de oro del diseño actual:

> **La pose objetivo NO mueve al personaje.** La autoridad del movimiento es el `CharacterBody3D`
> (`Logic`), hermano del ragdoll. El ragdoll es la parte **visual/local** que sigue a `Logic`.

Decisiones de red ya cerradas (D13–D17 en `AGENTS.md`): los huesos físicos son visual local; solo se
replicaría el estado de `Logic` (pos/vel/estado); la pose es función del estado replicado, **no se
envían huesos**.

---

## 2. Estado actual medido (Shiba)

| Dato | Valor |
|---|---|
| Rig canónico | Shiba: **15** `PhysicalBone3D` (pelvis `spine`, pecho `spine.003`, cabeza `head`, brazos ×2, antebrazos ×2, manos ×2, muslos ×2, espinillas ×2, pies ×2) |
| Masa total | ≈ **35,6 kg** (el volumen manda: tronco 14 · piernas 16,4 · brazos 5,2) |
| Motor de física | **Box3D Physics**, **60 Hz** |
| Huesos físicos | **Datos de escena** (`PhysicalBone3D` + `CollisionShape3D` autorados en el `.tscn`; el runtime no los crea) |
| Joints | `joint_type = 2` (ConeJoint). **Nunca 5** (Generic6DOF no soportado por Box3D) |
| Servo | `RagdollMotor`: ley de **velocidad angular** en cadena (error relativo al padre; raíz absoluta). Valores actuales en `runtime/ragdoll_motor.gd`: `stiffness = 4000`, `damping = 80`, `max_angular_speed = 40`, `max_angular_accel = 20000`. |
| Escena canónica | `src/player/shiba_player.tscn` (config: `src/ragdoll/rig/shiba_rig_config.tres`). **Sin clips** (ni `Anim/` ni `shiba_anim.tres`) y **sin nodo `Animated`**: el esqueleto maestro se sintetiza en runtime (`_crear_maestro_de_pose`). `body_follows_camera = true` (el cuerpo gira con la cámara) |
| Pose objetivo (hoy) | **UNA sola fuente**: `PoseSourceProcedural` (postura por ángulos + marcha + `ResolverIK` + pie con planta explícita y apoyo cinemático). **P3 (2026-12-30): el sistema de clips se retiró** (`PoseSourceClips`, `AnimationDriver`, `ArmIK`, `clip_*`, `modo_pose`, `POSE_MODE` ya no existen) |
| Huesos IK del modelo | **8 + `IK_Root`** en `shiba_V2.glb` (77 huesos), `coneja.glb` (62) y `src/ragdoll/models/Character.glb` (31): `IK_Foot/Knee/Hand/Elbow .L/.R`; `RagdollRig.ik_bones` + `RigReport` los exige |
| Modelo Shiba (2026-12-30) | `assets/players/shiba/shiba_V2.glb` se **sobrescribe** con el look `shiba_V3` **con skin**: lo genera `tools/ragdoll/bbmodel_a_glb.py` desde `shiba_symmetric.bbmodel` (malla + pesos) + esqueleto de `shiba_V3.glb` (mismos marcos) + textura `shiba_V3_shiba.png`, y luego `ik_en_modelos.py`. **Invariante a comprobar: `G_rest · IBM = I` en los 77 joints** (si no, el modelo sale "explotado" al posar) |
| Movimiento (2026-12-30) | **Salto real**: apex **~1.05-1.1 m** (`JUMP_SPEED 5.0`, `JUMP_G = 1.4+9.8`), **trayectoria absoluta** por teleport (`_salto_y + v t − g t²/2`; antes el apex dependía del estado al despegar: 0.35-0.55 tras andar), aterrizaje por altura de pelvis + amortiguación (`_aterrizaje`). **Agachado 0.44 m** (`ALTURA_AGACHADO 0.38`, `AGACHAR_VELOCIDAD 0.55`, la cápsula NO baja). **Velocidades**: andar **1.8 m/s** (`walk_speed`, 2.67 pasos/s, paso 0.72, duty 0.52), correr **4.0 m/s** (`sprint_speed`, 3.0 pasos/s, paso 1.20, duty 0.36 con vuelo, arco de pie 0.20 m, brazos ±37° con codo ~70°, tronco 10°). **Brazos en reposo = pose `idle` del autor** (`shiba.bbmodel`, euler ZYX base+kf): `BRAZO_ABD 35.6`, `FLEX 0`, `CODO 0`, `CIERRE 22.1` → brazo 31° de la vertical en el plano lateral, mano `dz=0` (antes 24/5/15/15: brazo 21° y antebrazo 20° adelante). **Lean por pitch**: `TORSO_LEAN_MIRAR 26°` en el pecho (`- pitch_norm`, referencia 25° → mirar abajo adelante, arriba atrás; ±26.6° medido, cabeza ±13 cm; el `_aplicar_lean` de 2° del servo se eliminó). **Agarre (2026-12-30)**: **MUELLE** — sin teleport (`_acercar_caja` fuera) ni PinJoint: se guarda el punto de la caja más cercano a la palma y cada tick `F = m*(K·e − C·Δv)` en ese punto + gravedad compensada + PD de orientación (`AGARRE_K 64`, `AGARRE_C 15`, `AGARRE_ROT_K 18`); levanta igual 2 que 20 kg (medido: salto al pulsar 1.03→0.07 m, mirar arriba +25 → caja **+0.817 m**). **Agarre (previo)**: `mask_objetivos = 1|4`, `GRAB_RADIO_MANO 0.24`, `AGARRE_ALCANCE 1.45`, lanzar `THROW_SPEED 7.5`. **Filtrado NEAREST** en `fp_body_clip_tex.gdshader` + `project.godot [rendering]` (`animacion_procedural.md` §19-§22) |

> **Desfase documental a tener en cuenta:** `Sistema_Animacion_Ragdoll.md` menciona `k=3000`, un
> `ArmIK` en uso y clips. El código vigente usa `stiffness = 4000` y **no hay clips ni TwoBoneIK3D**:
> la pose la genera `PoseSourceProcedural` (el IK de brazos y piernas lo resuelve `ResolverIK` con
> los huesos IK del modelo, no el `TwoBoneIK3D` de Godot: medido que no escribe la pose aquí).

---

## 3. Árbol de nodos (Shiba / `RagdollCharacter`)

```
Shiba (Node3D, ragdoll_character.gd)
├── Physical/            ← ÚNICA instancia del GLB: malla VISIBLE
│   └── metarig/Skeleton3D  (PhysicalBoneSimulator3D hijo + PhysicalBone3D con sus CollisionShape3D)
├── MaestroPose/Skeleton3D ← [RUNTIME, sin owner] esqueleto MAESTRO sintetizado con los huesos del
│                            físico (mismos nombres/padres/rest/orden, SIN malla). Sustituye al
│                            nodo `Animated` que antes era una 2ª instancia del GLB (el Shiba ya no lo tiene)
├── Logic/               ← CharacterBody3D (autoridad de movimiento, step assist, raycast de suelo)
├── CameraPivot/         ← cámara 1ª / 3ª persona (con PointerRay, SpringArm3D, Camera3D)
├── Agua, Oxigeno, DistorsionAgua  (prefabs de `src/water/` y `src/water/nodos/`)
├── Pointer, HandTargetL/R, HUD, JumpTimer, GrabJointLeft/Right
└── (ragdoll_pointer.gd, pointer_reticle.gd se montan sobre la cámara)

> En `ragdoll_character.tscn` / coneja SÍ existe el nodo `Animated/` (2ª instancia del GLB,
> invisible) y hace de **maestro de pose** (la fuente procedural escribe ahí; ya no hay
> `AnimationTree`). En el Shiba no hay 2ª instancia: la fuente procedural escribe la pose objetivo
> en `MaestroPose/Skeleton3D` (sintetizado en runtime).
```

> Los nombres exactos están en la escena; el script los resuelve con `get_node_or_null` y por tipo.
> **No** se asume `AnimationTree` en el diseño objetivo (ver `animacion_procedural.md`).

---

## 4. Flujo por tick (60 Hz, estado actual)

1. `RagdollCharacter._physics_process(delta)`: lee input (`WASD`, sprint, salto, agarrar),
   calcula dirección relativa a la cámara (`_direccion_de_movimiento`).
2. `Logic` (`CharacterBody3D`): `move_and_slide` horizontal + step assist (raycasts centro/delante,
   `MAX_PASO = 0.45`) + altura al suelo (5 cm). En agua no empuja (nada el ragdoll).
3. `_actualizar_intent(dir, delta)` rellena `PoseIntent` (velocidad real de `Logic`, estado, agua,
   pitch de cámara, agarres…) y `pose_source.update(delta, intent)` escribe la pose:
   - clips: `AnimationDriver.set_walking/set_direction` (como antes);
   - procedural: resetea a reposo, coloca `IK_Foot/IK_Knee/IK_Hand/IK_Elbow` y `ResolverIK`
     resuelve piernas y brazos.
4. `head_look.update(delta)` (mirada de cabeza) y `_actualizar_rumbo_del_cuerpo` (rumbo).
5. `_actualizar_pd()`:
   - `_calcular_objetivos()`: para cada hueso, `pose = pose_source.pose_of(id)` →
     `objetivo = animated_skel.global_transform * pose` → `_aplicar_lean` → `head_look.apply` →
     foot lock si el pie toca suelo → `_estirar_brazo_agarrado` si se agarra.
   - `motor.drive(...)`: escribe la velocidad angular objetivo de cada cuerpo.
   - `mirror.mirror(...)`: copia la pose física al esqueleto visible; los huesos sin cuerpo copian
     la **pose local** del esqueleto animado compuesta sobre el padre físico.
6. `_seguir_logic(delta)`: traslada el ragdoll con la cápsula (teleport de delta); los pies en
   apoyo (`pose_source.stance_of(id)`) se re-anclan a su punto de pisada; los pies en vuelo van a
   su objetivo **de la fuente de pose** (`pose_source.pose_of`, no `_objetivos_actuales` que
   puede estar lockeado por el foot lock) con tope en XZ (`PIE_VUELO_MAX = 0.05`) y la **Y
   directa** (es el arco de vuelo).
7. Agua/oxígeno: `agua.apoyado`, `agua.fijar_cabeza(...)`, `empuje_suprimido` al bucear.

---

## 5. Componentes (`src/ragdoll/`)

| Archivo | Clase | Responsabilidad | Estado |
|---|---|---|---|
| `rig/ragdoll_bone.gd` | `RagdollBone` | Un hueso físico: forma, masa, límites, grupo | ✅ |
| `rig/ragdoll_rig.gd` | `RagdollRig` | Datos del rig: huesos, nombres clave, cadenas IK, clips (**los clips se van en P3**) | ✅ |
| `rig/rig_forge.gd` | `RigForge` | Genera un rig desde un modelo y valida | ✅ |
| `rig/rig_report.gd` | `RigReport` | Informe de qué falta en un rig | ✅ |
| `runtime/ragdoll_skeleton.gd` | `RagdollSkeleton` | Cuerpos físicos ya presentes, simulator, arranque de simulación, excepciones por pose | ✅ |
| `runtime/ragdoll_motor.gd` | `RagdollMotor` | **El servo**: lleva cada cuerpo a la orientación objetivo | ✅ |
| `runtime/pose_mirror.gd` | `PoseMirror` | Física → esqueleto visible; pelvis y huesos sin cuerpo | ✅ |
| ~~`runtime/animation_driver.gd`~~ | ~~`AnimationDriver`~~ | ~~`AnimationPlayer` + `AnimationTree`: clips, mezcla, `pose_of`~~ | ❌ **borrado en P3** (2026-12-30) |
| `runtime/head_look.gd` | `HeadLook` | La cabeza sigue a la cámara (modifica el objetivo) | ✅ se queda |
| ~~`runtime/arm_ik.gd`~~ | ~~`ArmIK`~~ | ~~IK de brazos~~ | ❌ **borrado en P3** (2026-12-30) |
| `runtime/resolver_ik.gd` | `ResolverIK` | **IK analítico de 2 huesos** (objetivo + polo, recorte de alcance) sobre los huesos IK del modelo | ✅ P0.5 |
| `pose/pose_intent.gd` | `PoseIntent` | Estado del tick que consume la fuente de pose | ✅ P0 |
| `pose/pose_source.gd` | `PoseSource` | Contrato de fuente de pose (`setup/update/pose_of/is_ready/stance_of`) | ✅ P0 |
| ~~`pose/pose_source_clips.gd`~~ | ~~`PoseSourceClips`~~ | ~~Envoltura de `AnimationDriver` (modo `clips`)~~ | ❌ **borrado en P3** (2026-12-30) |
| `pose/pose_source_procedural.gd` | `PoseSourceProcedural` | Pose por código: brazos por ángulos + clavícula, marcha por distancia, aire, agacharse, nado, sprint, golpe y agarre por IK | ✅ P1 + A/B/C |
| `runtime/fp_clip.gd` | `FpClip` | Recorte de 1ª persona (shader) | ✅ |
| `character/ragdoll_character.gd` | `RagdollCharacter` | Raíz: input, movimiento, PD, agarre, agua, esqueleto | ✅ |
| `character/ragdoll_camera.gd` | — | Cámara 1ª/3ª persona | ✅ |
| `character/ragdoll_pointer.gd` + `pointer_reticle.gd` | — | Raycast al puntero + retícula | ✅ |
| `shaders/fp_body_clip*.gdshader`, `materials/` | — | Recorte de la cabeza/cuello en 1ª persona | ✅ |

> El apoyo del pie sale de la fuente de pose (`stance_of`): `PoseSourceClips` lo infiere de la altura
> del pie en el clip (misma lógica que tenía `_pie_en_apoyo_por_clip`), `PoseSourceProcedural` lo
> declara explícitamente por fase (`φ < DUTY`).

---

## 6. Contrato que debe cumplir una fuente de pose

El personaje no debería depender de que la pose venga de un `AnimationTree`. El contrato mínimo
(propuesto en [`animacion_procedural.md`](animacion_procedural.md)):

| Miembro | Qué devuelve | Uso actual |
|---|---|---|
| `update(delta, intent)` | evalúa y escribe la pose local en el esqueleto maestro | `_physics_process` (antes de `_actualizar_pd`) |
| `pose_of(bone_id) -> Transform3D` | pose **global relativa al esqueleto** (misma convención que `Skeleton3D.get_bone_global_pose`) | `_calcular_objetivos()` |
| `is_ready() -> bool` | la pose ya es válida (reemplaza `animation_started()`) | alineado inicial |
| `stance_of(bone_id) -> bool` | el pie está en apoyo (reemplaza la fase inferida del clip) | `_seguir_logic` / foot lock |

**IK en el modelo (decisión 2026-12-29):** los modelos jugables se alteran para llevar huesos IK
de control (`IK_Foot.L/R`, `IK_Knee.L/R`, `IK_Hand.L/R`, `IK_Elbow.L/R`) como huesos **no deformantes
y sin cuerpo físico**. Son parte fundamental del personaje: de ahí salen los objetivos y polos de la
locomoción procedural y del agarre, y es lo que permite un generador común para las 10 complexiones.
Estándar completo, solver y checklist por modelo: [`ik_en_modelos.md`](ik_en_modelos.md).

---

## 7. Reglas duras (no romper)

1. **Huesos físicos = datos de escena.** `PhysicalBone3D`, `CollisionShape3D`, `transform`,
   `body_offset`, `joint_offset`, `mass`, `joint_type` y `joint_constraints` viven en el `.tscn`
   (hijos del `Skeleton3D`). El runtime no crea ni recalcula nada de eso.
2. `PhysicalBoneSimulator3D` es hijo del `Skeleton3D` con nombre autogenerado → **se busca por tipo**,
   nunca por nombre.
3. `joint_type = 2` (ConeJoint). **Nunca `5`** (Generic6DOF → error de Box3D).
4. **60 Hz** de física para el ragdoll.
5. `CollisionShape3D` debe ser **hijo directo** del `CollisionObject3D`.
5b. **Skin de un GLB propio: `G_rest · IBM = I` en todos los joints** antes de usarlo (ver
    `animacion_procedural.md` §18; en repose casi no se nota y al posar explota).
6. La ley del servo es **velocidad angular con error en quaternion**; el tope de velocidad angular
   es de decenas (`40`), no `6`. No se vuelve al PD por torque ni al error relativo sin medir (T21–T27).
7. La masa es del **volumen**; lo que el hueso soporta es ganancia del servo.
8. El `Skin` del GLB se duplica (compartido entre `Physical` y `Animated`; en el Shiba ya no hay
   `Animated`: el maestro de pose se sintetiza con los huesos del físico).
   `_offset_pelvis` se calibra **una vez** (congelado) y la bajada de marcha (`BAJADA_MARCHA`) se
   pasa a la pose como **deseada** (`intent.caida_pelvis`) — ver `animacion_procedural.md` §13.4.
9. **Nunca** se edita `.tscn`/`.tres` a mano: cambios por el MCP de Godot (`heren`).
10. **IK en el modelo:** los huesos IK de control son huesos auxiliares sin `PhysicalBone3D` y sin
    pesos de skin; se mapean en `RagdollRig.ik_bones` y se validan con `RigReport`
    ([`ik_en_modelos.md`](ik_en_modelos.md)).
11. Todas las trampas medidas están en `meta/docs/Sistema_Animacion_Ragdoll.md` (T1–T30). Leerlo antes
    de tocar el rig.

---

## 8. Pruebas canónicas

| Prueba | Qué valida | Comando / nota |
|---|---|---|
| **Playground** | Telemetría del ragdoll (pos, `dXZ`, `up_col`, ω, error por fase). **Test canónico.** | `tools/ragdoll_playground/ragdoll_playground.tscn` (`PG_TEST=1` para modo test) |
| **Escaleras** | Subir/bajar peldaños de 20/30/40 cm | `tests/ragdoll/escaleras_test.tscn` (PASS 3/3) |
| **Agua** | Flotación, buceo, oxígeno, sala seca, salida del agua | `AGUA_TEST=1` → `src/water/demo/demo_agua.tscn` (17/17) |
| **Body debugger** | Tabla por hueso físico vs animado; columna `rest` | `tools/body_debugger/` |
| **Forge** | Genera rig y escena desde un modelo; imprime informe | `tools/ragdoll_forge/forge.gd` |
| **IK (P0.5)** | 8 huesos IK en el modelo + `ResolverIK` lleva pata/brazo a objetivo; recorte de alcance | `-s res://tests/ragdoll/ik_test.gd` (Shiba y Coneja, 0 fallos) |
| **Pose (A/B/C/D/E/F)** | postura de brazos, agacharse, salto/aire, agarre por IK tras caminar, **marcha** (cadencia 1.2–3 pasos/s y paso ≥ 0,50 m), **rumbo** (el cuerpo sigue a la cámara al girar 180°), **dedos** (relajado 8°, agarre 55°, retardo 4,2° al girar) y **F) estabilidad** (vaivén lateral de la cámara ≤ 0,05 m; palmas ≤ 45° de "hacia el cuerpo") | `-s res://tests/ragdoll/pose_test.gd` (Shiba, 0 fallos) · fotos: `tests/ragdoll/shiba_shot.tscn` (`SHOT_VISTA=mano|manos|torso|fp…`, `SHOT_AGARRE=1` pulsa el agarre, `SHOT_AGACHAR=1` y `SHOT_SALTO=1`) · umbrales: agachado 0.30–0.55 m, salto ≥ 0.65 m (§19) |
| **Micro-red (P4 · M0-M4, ACTIVA)** | descriptor de 8 floats del rig + `MicroRedMorfologica` (MLP 8→16→6 en JSON, clamp 0,6..1,5, fallback 1.0; **ajuste respecto a la referencia**: el Shiba = 1.0 exacto) + `RagdollCharacter.aplicar_escalas_morfo` (4 en metros: bajada/agachado/sonda/paso_max) y `PoseSourceProcedural.aplicar_escalas` (paso/duty) | `-s res://tests/ragdoll/micro_red_test.gd` (0 fallos) · banco: `-s res://tools/ragdoll_autotune/autoajuste.gd` · validación: `AUTO_VALIDAR=1` |

Comandos exactos y sus gotchas (`--path` con comillas, `--quit-after` en frames, `--fixed-fps`) en
[`docs/arquitectura.md`](../arquitectura.md) §6.

---

## 9. Documentos del ragdoll

| Documento | Estado | Contenido |
|---|---|---|
| [`docs/ragdoll/README.md`](README.md) | ✅ | Este índice |
| [`docs/ragdoll/ik_en_modelos.md`](ik_en_modelos.md) | 🟢 | **Estándar obligatorio de IK en los modelos**: huesos de objetivo y polo, cómo se añadieron (Shiba/Coneja), solver, evidencia (`ik_test`) |
| [`docs/ragdoll/animacion_procedural.md`](animacion_procedural.md) | 🟢 P1 | **Eliminar los clips del jugador**: pose por código, capas, contrato, P0–P5; §10 con las medidas de P0.5/P0/P1 |
| [`docs/ragdoll/micro_red_bolsillo.md`](micro_red_bolsillo.md) | 🟡 | Micro-red morfológica (`8→16→6`) + micro-red de reflejos opcional; entrenamiento local sin GPU |
| [`docs/ragdoll/animaciones_json.md`](animaciones_json.md) | 📋 PLAN | **Animaciones en JSON** (canales semánticos con generadores procedurales, no keyframes de hueso) + **sistema procedural reactivo al entorno**: F0–F5 |
| [`meta/docs/Sistema_Animacion_Ragdoll.md`](../../meta/docs/Sistema_Animacion_Ragdoll.md) | ✅ (con desfases) | Normativo histórico: PD, trampas T1–T30, rigs |
| [`src/ragdoll/README.md`](../../src/ragdoll/README.md) | ✅ | Índice del código |

---

## 10. Pendientes conocidos (medidos, no supuestos)

- **📋 Plan aprobado 2026-12-31 (SIN implementar): animaciones en JSON + sistema procedural
  reactivo al entorno** — [`animaciones_json.md`](animaciones_json.md) (canales semánticos con
  generadores procedurales; F0 intérprete + marcha/idle con paridad numérica · F1 resto de
  estados · F2 terreno por pie · F3 pasos de giro + inercia · F4 mirada/viento · F5 micro-red).
- Error de orientación en **pies** (~65–96° en vuelo: el clip levanta el talón) y en **manos** (~70°);
  hombro/clavícula con ~95° de twist (bajo la armadura).
- El **pecho** (`spine.003`) está en un compromiso de reparto (cono 20/15: pecho ~24°, hombro ~9°);
  no se mejora con más ganancia.
- **El Shiba ya es 100 % procedural** (A postura de brazos, B agarre por IK, C estados, C2 marcha
  natural de 2 pasos/s, D rumbo con la cámara) y sin clips ni nodo `Animated`. **P3 (2026-12-30)
  hecho**: `coneja_player` y `ragdoll_character` ya no tienen clips (su `Character.glb` recibió los
  huesos IK); la Coneja es procedural y se sostiene de pie, pero su escena no tiene nodo `Logic` →
  no camina. **P4** hecho: secundarios (dedos/cola/orejas) + micro-red morfológica activa.
- Los modelos Shiba y Coneja **ya traen** los 8 huesos IK (`ik_en_modelos.md` §9); falta dárselos a
  los 8 personajes restantes cuando existan.
- La adaptación a las **10 complexiones** se resuelve con pose procedural parametrizada + micro-red
  (`micro_red_bolsillo.md`); solo existen GLBs de Shiba y Coneja (medido 2026-12-29).
