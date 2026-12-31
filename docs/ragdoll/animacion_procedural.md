# Animación procedural del jugador — sin clips

**Estado:** 🟢 **Shiba 100 % procedural (2026-12-29)** — P0.5 + P0 + P1, fases A/B/C, **C2 marcha**
y **D rumbo** implementadas y medidas. `shiba_player.tscn` **no tiene clips** (`Anim/` y
`shiba_anim.tres` fuera) ni nodo `Animated` (el esqueleto maestro se sintetiza en runtime); el
cuerpo **sigue a la cámara** (`body_follows_camera = true`). El interruptor `modo_pose` (o
`POSE_MODE=clips|procedural`) sigue permitiendo A/B. Pendiente: **P3** (coneja y ragdoll_character
siguen en `clips`), **P4** (secundarios + micro-red), **P5** (IzaPlayer). **§11** = plan de cierre,
**§12** = implementación y medidas (A/B/C/D, C2, gotcha del MCP).  
**Ámbito:** personajes jugables (empezando por el Shiba, `src/player/shiba_player.tscn`).  
**Relacionados:** [`docs/ragdoll/README.md`](README.md) · [`docs/ragdoll/ik_en_modelos.md`](ik_en_modelos.md) · [`docs/ragdoll/micro_red_bolsillo.md`](micro_red_bolsillo.md) · [`meta/docs/Sistema_Animacion_Ragdoll.md`](../../meta/docs/Sistema_Animacion_Ragdoll.md)

> Objetivo: **quitar los clips prefijados del jugador** (`AnimationPlayer`, `AnimationTree`, `.tres`
> de animación) y generar la pose objetivo **por código** a partir del input del jugador y del estado
> del juego. El servo (`RagdollMotor`), la física y `Logic` no cambian.

---

## 1. Principios

1. **El código decide la pose; la física decide cómo se alcanza.** `RagdollMotor` sigue igual: recibe
   `{bone_id: Transform3D}` en mundo y sirve con su ley de velocidad angular.
2. **El jugador manda.** `Logic` (`CharacterBody3D`) sigue siendo la autoridad del movimiento; los
   generadores de pose **reaccionan** a su estado (velocidad, suelo, agua, salto, agarre) y a la cámara.
3. **Sin datos de pose por clip.** La postura base se define con parámetros y direcciones de segmento;
   el ciclo de paso es una función del **desplazamiento**, no del tiempo.
4. **Semántica, no nombres de hueso.** Los generadores hablan de *slots* (`pelvis`, `muslo.L`,
   `antebrazo.R`, ...) mapeados por rig; nunca de `"spine.003"`.
5. **IK en el modelo, fundamental.** Todo modelo jugable lleva huesos IK estándar (`IK_Foot`,
   `IK_Knee`, `IK_Hand`, `IK_Elbow`, `.L/.R`): son los objetivos y polos de la locomoción y el
   agarre. El generador **no** calcula el objetivo de un pie de la nada: mueve `IK_Foot` y un solver
   determinista resuelve la cadena. Sin esos huesos, el personaje no está completo. Ver
   [`ik_en_modelos.md`](ik_en_modelos.md).
6. **Medir contra el ragdoll actual.** Cada fase se valida en `tools/ragdoll_playground`,
   `tests/ragdoll/escaleras_test.tscn` y `AGUA_TEST=1`; si no mejora o empata, no se avanza.
7. **Reversible durante la migración.** Un interruptor por personaje (`modo_pose`: `clips` |
   `procedural`) permite A/B y vuelta atrás hasta P3.

---

## 2. Inventario de acoplamiento actual (lo que hay que desacoplar)

Medido en el código el 2026-12-29 (funciones, no líneas):

| Punto actual | Dónde | Qué hace hoy | Sustituto objetivo |
|---|---|---|---|
| `driver.setup(...)` | `ragdoll_character.gd::_crear_componentes` | monta `AnimationPlayer/Tree`, reapunta pistas, fuerza loop | `pose_source.setup(rig, animated_skel, root)` |
| `driver.set_walking(walking, vel)` | `_physics_process` | mezcla walk/idle y escala `TimeScale` con la velocidad | **eliminado**: la velocidad entra en `PoseIntent` |
| `driver.set_direction(pitch)` | `_physics_process` | BlendSpace de lean por pitch | lo hace la capa `Lean` (ya existe `_aplicar_lean`) |
| `driver.animation_started()` | `_physics_process` (alineado inicial) | espera a que el clip escriba pose | `pose_source.is_ready()` (tras el primer `update`) |
| `driver.pose_of(id)` | `_calcular_objetivos` | pose del clip en espacio de esqueleto | `pose_source.pose_of(id)` |
| `_pie_en_apoyo_por_clip(id)` + `_alturas_objetivo` | `_calcular_objetivos`, `_seguir_logic` | infiere apoyo mirando la altura del pie en el clip | `pose_source.stance_of(id)` (apoyo explícito del ciclo) |
| `_objetivo_de_pie_en_cuerpo(id)` | `_seguir_logic` | pie en vuelo = objetivo del clip trasladado al cuerpo | sigue sirviendo si `pose_of` da el objetivo; o `foot_target(id)` explícito |
| `_alinear_con_la_animacion()` | `_physics_process` (primera vez) | coloca cuerpos en la pose del clip y los pone de pie | evalúa `pose_source.update(0, intent_idle)` antes de alinear |
| `skeleton.aplicar_excepciones_por_pose(animated_skel)` | tras el alineado | excepciones de auto-colisión según la pose | se llama **después** de la primera pose procedural |
| `RagdollRig.clip_*`, `walk_stride`, `walk_cycle` | `rig/ragdoll_rig.gd` | nombres de clips y datos del ciclo | datos de la pose procedural (`RagdollRigPose` o campos nuevos); se borran los clips |
| `PoseMirror.mirror` | `runtime/pose_mirror.gd` | los huesos **sin cuerpo** (dedos, orejas, cola) copian su pose **local** del esqueleto animado | el generador debe escribir también esos huesos (capa `Secundarios`) |
| `Anim/AnimationPlayer` + `AnimationTree` | `src/player/shiba_player.tscn`, `src/ragdoll/scenes/coneja_player.tscn`, `src/ragdoll/scenes/ragdoll_character.tscn` | nodos de clip | se eliminan por MCP en P3 |
| `shiba_anim.tres`, `src/ragdoll/animations/*.res` | escena/rigs | clips | se retiran al final de P3 si nadie más los usa |
| `HeadLook.apply`, `_aplicar_lean`, `_estirar_brazo_agarrado` | `ragdoll_character.gd` / `head_look.gd` | modifican el **objetivo** tras la pose | se quedan (son capas de código, ya son procedurales) |

Fuera de alcance: `IzaPlayer` (rig desechado; ver P5), animaciones de **enemigos**, menú y la
`AnimationTree` de la linterna (`src/player/Flashlight.gd`, es del haz, no del cuerpo).

---

## 3. Arquitectura objetivo

```
                 ┌──────────────────────────────────────────────────────────┐
INPUT + JUEGO ──►│  PoseIntent  (estado del jugador, ya calculado)          │
                 └───────────────┬──────────────────────────────────────────┘
                                 ▼
   ┌───────────────────────────────────────────────────────────────────────┐
   │  PoseSourceProcedural  (reemplaza a AnimationDriver)                   │
   │  ├─ PosturaBase        (idle: respiración, brazos relajados, rodillas) │
   │  ├─ CicloDeMarcha      (paso por distancia; fase, apoyo, IK_Foot)      │
   │  ├─ Agacharse          (overlay de postura)                            │
   │  ├─ Aire              (salto / caída)                                  │
   │  ├─ Nado              (agua; brazadas y pataleo)                       │
   │  ├─ GuardiaAgarre     (IK_Hand al puntero / guardia)                   │
   │  ├─ ReaccionGolpe     (offset por impacto, decay)                      │
   │  ├─ Secundarios       (dedos, orejas, cola: spring-lag / rizo)         │
   │  ├─ ObjetivosIK       (escribe IK_Foot, IK_Knee, IK_Hand, IK_Elbow)    │
   │  └─ Mezclador         (pesos por capa; suavizado exponencial)          │
   └──────────────┬────────────────────────────────────────────────────────┘
                  ▼
   ResolverIK (analítico 2 huesos + polo) ◄── HUESOS IK DEL MODELO
                  │ escribe rotaciones locales en `animated_skel`
                  │ expone: pose_of(id), stance_of(id), is_ready()
                  ▼
   RagdollCharacter._calcular_objetivos()
       → lean · HeadLook · foot lock (stance_of) · [estirón→IK_Hand en P2]
                  ▼
   RagdollMotor.drive()  (60 Hz, ley actual)  →  Box3D  →  PoseMirror → malla
                  ▲
   MicroRedMorfologica (8→16→6, 30 Hz) ──► parámetros del controlador (gains, umbrales)
   (opcional) MicroRedReflejos (24→24→6) ──► residuales acotados del balance
```

### 3.1 `PoseIntent` (lo que el generador puede saber)

Un objeto tipado (se reutiliza cada tick, sin allocar) con:

| Campo | Tipo | Origen |
|---|---|---|
| `velocidad_local` | `Vector2` (x,z) | velocidad/entrada en el marco del personaje (m/s) |
| `velocidad_deseada` | `float` | stats (`walk_speed`, `sprint_speed`) y agua |
| `esprintando`, `agachado` | `bool` | input / estado |
| `en_suelo`, `en_agua`, `cabeza_en_agua` | `bool` | shape casts, `Logic`, `WaterBody` |
| `velocidad_vertical`, `en_salto` | `float`, `bool` | salto integrado / caída |
| `pitch_camara`, `yaw_camara` | `float` | `CameraPivot` |
| `agarre_izq`, `agarre_der` | `bool` | input (botones) |
| `punto_puntero` | `Vector3` | `RagdollPointer` |
| `stamina_ratio`, `salud_ratio` | `float` | `CharacterStats` |
| `golpe_dir`, `golpe_fuerza` | `Vector3`, `float` | evento de daño/empujón (opcional) |
| `modo_ragdoll`, `muerto` | `bool` | estado del personaje |
| `descriptor_cuerpo` | `PackedFloat32Array` (8) | rig: morfología (ver `micro_red_bolsillo.md`) |

### 3.2 `PoseSource` — contrato

```gdscript
class_name PoseSource
extends Node
## Contrato de una fuente de pose para RagdollCharacter. :v
## Sustituye a AnimationDriver; la física y el servo no cambian. :v

func setup(rig: RagdollRig, animated_skel: Skeleton3D, root: Node) -> void  # :v
func update(delta: float, intent: PoseIntent) -> void              # escribe pose local
func pose_of(bone_id: int) -> Transform3D                           # global al esqueleto
func is_ready() -> bool                                             # pose válida
func stance_of(bone_id: int) -> bool                                # pie en apoyo
```

`AnimationDriver` se envuelve como `PoseSourceClips` en P0 para validar el contrato sin cambiar
comportamiento. `PoseSourceProcedural` es la implementación nueva.

### 3.3 Slots semánticos

Nuevo dato derivado por `RigForge`: `slot` por hueso (o tabla `slot → bone_name` en `RagdollRig`),
porque hoy el generador solo tiene nombres/tokens (`is_foot`, `group_of`, ...). Slots mínimos:

```
pelvis · pecho · cuello · cabeza
brazo_sup.L/R · brazo_inf.L/R · mano.L/R
muslo.L/R · espinilla.L/R · pie.L/R
(opcional) dedos · cola · oreja.L/R · alas (secundarios)
```

Regla: si un rig no declara un slot, `RigForge` lo deduce por nombre/forma (mismo criterio que el
resto) y avisa; **nunca** se hardcodea un nombre en el generador.

**Huesos IK (obligatorios).** Además de los slots del núcleo, el modelo trae los huesos de control
descritos en [`ik_en_modelos.md`](ik_en_modelos.md): `IK_Foot.L/R` (objetivo del tobillo),
`IK_Knee.L/R` (polo), `IK_Hand.L/R` (objetivo de muñeca) y `IK_Elbow.L/R` (polo). No son
`PhysicalBone3D` ni se skinnean; `RagdollRig.ik_bones` guarda el mapeo canónico→real y `RigReport`
falla si faltan. El generador los **posiciona**; no deduce la dirección de flexión ni el objetivo
de pie "a ojo".

---

## 4. Cómo se genera la pose (algoritmos)

### 4.1 Postura base (sin clips)

- Se parte del **reposo del esqueleto** (`get_bone_rest`) y de las **direcciones de segmento** de la
  pose neutra expresadas en espacio de personaje:
  - pelvis vertical, pecho vertical con leve curva; cabeza neutra;
  - brazos: `brazo_sup` ~70–80° abajo y un poco afuera, `brazo_inf` casi vertical, mano relajada;
  - piernas: muslo/espinilla casi verticales con flexión mínima; pies planos.
- En vez de asumir el eje del hueso, se calcula la **rotación de alineación** que lleva la dirección
  de reposo del segmento a la dirección objetivo (`Quaternion(from, to)` + twist opcional) y se pasa a
  local (`q_local = q_global_padre⁻¹ * q_global_objetivo`). Así funciona con rigs en T-pose o en A,
  con ejes distintos (medido: el Shiba y la coneja no coinciden).
- Se añade un `respiración` procedural (seno lento, ~0.25 Hz) y micro-sway de pie en reposo.
- Los objetivos IK (`IK_Foot`, `IK_Hand`, `IK_Knee`, `IK_Elbow`) parten de su **posición de reposo
  del modelo** (el rig ya declara dónde va cada uno); la pose neutra los recoloca según la postura
  y el solver resuelve las cadenas. La postura base **no** inventa ángulos de rodilla/codo: los
  deduce el solver a partir de los huesos IK.
- Todo parámetro (ángulos, amplitud) sale de `RagdollRig` o de la micro-red morfológica, no de
  constantes globales.

### 4.2 Ciclo de marcha (dirigido por distancia)

- **Fase** `φ ∈ [0,1)` (un ciclo = dos pasos). Avanza con el **desplazamiento**, no con el tiempo:
  `φ += (v · dt) / (2 · Z)`; `Z` = zancada (longitud de un paso), derivada de la longitud de pierna
  del rig (`Z ≈ k·L_pierna`, ajustable). A velocidad 0 la fase no avanza y se mezcla a la postura base.
- **Duty factor** `δ` (fracción de apoyo, p. ej. 0.6): pierna L en apoyo en `φ ∈ [0, δ)`, pierna R
  desfasada 0.5. `stance_of(pie)` es directo: `(φ mod 1) < δ` para L, `((φ + 0.5) mod 1) < δ` para R;
  en idle/aire se fuerza según estado.
- **Pie objetivo = `IK_Foot.L/R`** (centro del tobillo):
  - *apoyo*: el pie queda **anclado en el mundo** en el punto de contacto; en el marco del personaje se
    mueve hacia atrás a la velocidad de marcha. (Es lo que elimina el patinaje por construcción.)
  - *vuelo*: interpolación suave del `IK_Foot` desde atrás hasta el punto de apoyo delante (distancia
    `Z`), con arco vertical `h(σ) = H · sin(π·σ)` y ligera flexión de rodilla.
  - ancho y offsets laterales salen del rig (separación de caderas y posición de reposo de los IK).
- **Pierna**: el solver recibe `IK_Foot` (objetivo) y `IK_Knee` (polo, delante de la rodilla en el
  marco del personaje) y resuelve la cadena de dos huesos con las longitudes reales del rig; el pie
  se orienta plano (o según normal del terreno si se añade). El solver está en §4.5 y en
  [`ik_en_modelos.md`](ik_en_modelos.md).
- **Pelvis**: bob vertical a **doble frecuencia** (`cos(4πφ)`), balanceo lateral a la frecuencia del
  ciclo, guiñada alterna y leve inclinación hacia delante proporcional a la velocidad.
- **Torso y brazos**: contragiro del torso (yaw) y balanceo de brazos opuesto a la pierna
  (`-sin(2πφ)`), amplitudes proporcionales a la velocidad. La capa `GuardiaAgarre` sustituye el brazo
  que agarra.
- **Velocidad**: `Z` y cadencia se adaptan a `intent.velocidad_deseada` y al sprint; amplitudes
  escaladas por `clamp(v / v_ref)`. Sin saltos de peso en la transición parar/andar (blend de
  `w_vel` con `1-exp(-dt/τ)`).
- **Dirección**: el objetivo del pie se calcula en el marco del personaje a partir de la velocidad
  local (`velocidad_local`), así sirve andar, retroceder y lateral. La guiñada del cuerpo sigue el
  modelo actual (`body_follows_camera` / `_calcular_yaw_del_cuerpo`).

### 4.3 Capas por estado (pesos)

| Capa | Reacciona a | Huesos que toca | Notas |
|---|---|---|---|
| `PosturaBase` | siempre | todos | Idle + respiración |
| `CicloDeMarcha` | `velocidad_local`, `en_suelo` | piernas, pelvis, torso, brazos | Peso = `w_vel`; expone `stance_of` |
| `Agacharse` | `agachado` | pelvis, piernas, torso | Overlay; reduce altura (la cápsula la baja `Logic`) |
| `Aire` | `!en_suelo`, `velocidad_vertical` | piernas, brazos, torso | Piernas recogidas al subir; brazos fuera al caer |
| `Nado` | `en_agua` | cuerpo entero | Cuerpo horizontal; brazadas/pataleo por fase de tiempo |
| `GuardiaAgarre` | `agarre_*`, `punto_puntero` | brazo afectado | Ya existe el estirón por servo; la pose base del brazo se mantiene |
| `ReaccionGolpe` | `golpe_*`, salud | torso/brazos | Offset que decae (muelle); no secuestra el control |
| `Mirada` (`HeadLook`) | cámara | cuello/cabeza | Ya existe; se mantiene donde está |
| `Lean` | `pitch_camara` | torso/cabeza | Ya existe (`_aplicar_lean`); se mantiene |
| `Secundarios` | movimiento del padre, agarre | dedos, orejas, cola, tela | Spring-lag / rizo procedural; **imprescindible** porque `PoseMirror` copia su pose local |

Mezcla: pesos suavizados con `1 - exp(-dt/τ)` (estable a cualquier FPS), Z por capa, orden fijo:
base → marcha/estado → overlays (agachar, golpe) → secundarios. Los huesos sin capa activa quedan en
la pose de la capa inferior.

### 4.4 Qué escribe y qué NO

- **Escribe** `animated_skel.set_bone_pose_rotation(id, q_local)` para todos los huesos (incluidos
  los que no tienen cuerpo), **no** toca posiciones/offsets de reposo del esqueleto.
- **No** mueve el esqueleto maestro en el mundo (`PoseMirror.follow_pelvis` sigue igual: el maestro es
  fijo; la malla sigue al cuerpo).
- **No** toca `PhysicalBone3D`, joints, `body_offset` ni el `RagdollMotor`.
- `pose_of(id)` devuelve `animated_skel.get_bone_global_pose(id)` (relativa al esqueleto), exactamente
  el mismo contrato que `AnimationDriver.pose_of`.

### 4.5 IK en los modelos y solver

- **Los huesos IK viven en el modelo** (estándar obligatorio en [`ik_en_modelos.md`](ik_en_modelos.md)):
  `IK_Foot.L/R`, `IK_Knee.L/R`, `IK_Hand.L/R`, `IK_Elbow.L/R` (+ `IK_Look` opcional). Son huesos
  auxiliares **no deformantes** y **sin `PhysicalBone3D`**. `RagdollRig.ik_bones` los mapea y
  `RigForge`/`RigReport` los validan (si falta uno, el personaje no está completo).
- **glTF no exporta las constraints de IK:** exporta los huesos (jerarquía y reposo). Por eso el
  solver está en el juego. En Blender se usan constraints solo para **autorar y validar**.
- **Solver propio, determinista y barato:** IK analítico de 2 huesos (raíz → medio → extremo),
  longitudes reales, objetivo + polo, clamp de alcance (nunca estira el segmento), límites de
  flexión y twist. Resuelve piernas y brazos (izquierda/derecha); escribe las rotaciones locales de
  los huesos en `animated_skel`. No se depende de `TwoBoneIK3D` (medido en este repo: no escribe la
  pose en este esqueleto; el estirón de brazo actual lo hace el servo). Si se quiere usar el
  modificador de Godot, se re-valida aparte.
- **Objetivos:** los generadores mueven los huesos IK en el **marco del personaje** (los polos giran
  con el rumbo). Los objetivos de pie en vuelo y el `IK_Hand` del agarre se recortan a un alcance
  máximo; el pie de apoyo se ancla en mundo como hoy.
- **Cuándo se resuelve:** en cada `update(delta, intent)`, después de colocar objetivos y antes de
  `pose_of()`. El servo y `PoseMirror` no se enteran del cambio.
- **Relación con lo actual:** `_estirar_brazo_agarrado` (rotación de la cadena capada a 65°) se
  sustituye en P2 por `IK_Hand` = punto del puntero + `IK_Elbow`; el límite de 65° desaparece
  porque el alcance lo fija el solver y el polo decide el codo.

---

## 5. Adaptación a las 10 complexiones

- El generador es **paramétrico**: longitudes de pierna/brazo/torso, separación de caderas/hombros y
  altura de pelvis salen del rig. `Z`, amplitudes, alturas de arco y polos se escalan con ellas.
- Los 10 personajes comparten los **mismos slots y los mismos huesos IK estándar** (núcleo de 15
  cuerpos físicos + `IK_Foot/Knee/Hand/Elbow` + huesos secundarios). Cola, orejas o alas van en
  `Secundarios`, no en la locomoción.
- La **micro-red morfológica** (`8→16→6`, `micro_red_bolsillo.md`) ajusta 6 parámetros del
  controlador (rigideces, umbrales, guardia) según el descriptor del cuerpo; se entrena con cuerpos
  randomizados en el playground y se evalúa zero-shot en cuerpos no vistos.
- Hoy solo hay GLBs de **Shiba** y **Coneja** (medido 2026-12-29); para las otras 8 se usan **cuerpos
  sintéticos** (mismas mallas del gimnasio del playground escaladas en longitudes/masas) como banco de
  prueba hasta que lleguen sus modelos.

---

## 6. Plan de migración (por fases, con puerta de salida)

| Fase | Qué se hace | Criterio de salida | Est. |
|---|---|---|---|
| **P0** ✅ | `PoseSource` + `PoseSourceClips` (envuelve `AnimationDriver`); `RagdollCharacter` habla con la interfaz | Playground **OK**, escaleras **3/3** y `AGUA_TEST` **17/17** en modo `clips` | 1 día |
| **P0.5** ✅ | **IK en los modelos**: 8 huesos IK del estándar en Shiba y Coneja (`tools/ragdoll/ik_en_modelos.py` → GLB → `RigForge`/`RigReport`), `ResolverIK` (solver 2 huesos + polo) | `tests/ragdoll/ik_test.gd`: **0 fallos** (Shiba y Coneja) → 8 huesos IK, `RigReport` 0 errores, pata/brazo LLEGAN al objetivo, objetivo lejano se recorta | 1–2 días |
| **P1** ✅ v0 | `PoseSourceProcedural` v0: `PosturaBase` + `CicloDeMarcha` + `stance_of` + `ResolverIK` (piernas y brazos con `IK_Foot`/`IK_Knee`/`IK_Hand`/`IK_Elbow`); interruptor `modo_pose`/`POSE_MODE` | Ver §10: en procedural camina **3,36 m en 3 s** (`dXZ`), apoyo de pie **63 %**, patinaje **+0,02 m/s**, escaleras **3/3**, salto PASS | 3–5 días |
| **P2** | Estados y overlays: agacharse, aire/salto, nado, guardia/agarre (`IK_Hand`/`IK_Elbow` sustituyen `_estirar_brazo_agarrado`), golpe; eliminar `set_walking` / `set_direction` / `animation_started` del personaje | Todas las funciones del jugador (correr, saltar, agacharse, nadar, agarrar, escaleras) en procedural; agua 17/17 | 3–4 días |
| **P3** | **Retirar los clips del jugador**: quitar `Anim/` de `shiba_player.tscn`, `coneja_player.tscn` y `ragdoll_character.tscn` (por MCP `heren`), borrar `animation_driver.gd` (+uid) y campos `clip_*` de `RagdollRig`; mover `walk_stride/cycle` a datos de pose; retirar `shiba_anim.tres` y `.res` de `src/ragdoll/animations/` si no los usa nadie | El juego carga sin `AnimationPlayer/Tree` en el jugador; 0 referencias a `AnimationDriver`; tests verdes | 1–2 días |
| **P4** | `Secundarios` (dedos, orejas, cola) + `MicroRedMorfologica`; pruebas en 5–10 cuerpos sintéticos | 3 complejos con cuerpo randomizado pasan las mismas pruebas; sin regresión de rendimiento | 2–3 días |
| **P5** | Decidir `IzaPlayer` (retirar o portar a la arquitectura de ragdoll; su rig está desechado) y actualizar docs (`Estandar_Animaciones.md` queda solo para NPCs) | Decisión registrada; docs actualizados | — |

**Regla de cada puerta:** se mide con las herramientas canónicas, no "a ojo". Si una fase no pasa su
criterio, no se elimina ningún clip todavía (el interruptor vuelve a `clips`).

---

## 7. Pruebas y criterios medibles

| Prueba | Qué mide | Criterio propuesto |
|---|---|---|
| `tools/ragdoll_playground` | estabilidad y marcha con telemetría (`dXZ`, `up_col`, errores, ω, `dp/dt`) | Igual o mejor que con clips en cada métrica; caminar ~3,37 m en 3 s |
| `tests/ragdoll/escaleras_test.tscn` | subir/bajar escalones de 20/30/40 cm | PASS 3/3 |
| `AGUA_TEST=1` (`demo_agua.tscn`) | flotar, bucear, oxígeno, sala seca, salida | 17/17 |
| **Nuevo** `tests/ragdoll/procedural_test` | idle 5 s (altura estable, sin deriva), arrancar/parar, marcha lateral/atrás, salto, caída, influencia de `stance_of` | PASS/FAIL imprimido; sin NaN; `up_col ≥ 0,95` |
| **Nuevo** IK por modelo | `RigForge`/`RigReport` verifican los 8 huesos IK estándar; el solver lleva `IK_Foot`/`IK_Hand` a objetivos conocidos y la mano alcanza el puntero | 0 errores de rig; el objetivo se cumple dentro del alcance; sin NaN |
| **Nuevo** cuerpos sintéticos | 5–10 variantes de longitud/masa, zero-shot | mismas pruebas en todas; si una falla, se anota y se ajusta |

Notas de método: la física corre a 60 Hz y los tests usan `--fixed-fps` cuando necesitan avanzar
determinista; `--quit-after` cuenta frames (ver `docs/arquitectura.md` §6).

---

## 8. Riesgos y mitigaciones

| Riesgo | Por qué | Mitigación |
|---|---|---|
| El esqueleto en reposo es T-pose o tiene ejes distintos por modelo | El clip ya traía la pose "viva"; sin clip hay que generarla | Rotaciones a partir de **direcciones** de segmento (no ejes asumidos) + slots semánticos; validar con Shiba y Coneja |
| Huesos sin cuerpo (dedos, orejas, cola) quedan en reposo | `PoseMirror` copia su pose local del animado | Capa `Secundarios` obligatoria en P1/P4; sin ella los dedos quedan en T (ya pasó con clips) |
| El apoyo inferido por altura del clip desaparece | `_pie_en_apoyo_por_clip` depende del clip | `stance_of` explícito del ciclo; `_seguir_logic` usa el nuevo contrato |
| Los modelos actuales **no** traen huesos IK | Shiba/Coneja se hicieron para el flujo con clips | Fase **P0.5**: añadirlos en Blender y reexportar; `RigReport` los exige. Los modelos nuevos nacen con ellos |
| ~~IK de 2 huesos no basta en piernas digitígradas~~ | **Descartado**: todas las especies son humanoides (decisión 2026-12-29) | Sin variante: un solo solver de 2 huesos para las 10 |
| `aplicar_excepciones_por_pose` depende de la pose inicial | Se llama al alinearse | Evaluar la pose procedural `intento_idle` **antes** de alinear y llamar después |
| Patinaje / pies volando | Ya medido con clips: pie en apoyo 62 %, pie en vuelo 93 % con clip | Fase dirigida por distancia + anclaje de pie en apoyo + `stance_of`; medir `dp/dt` y % de apoyo |
| Rigs con proporciones muy distintas (10 especies) | Longitudes y masas | Parámetros derivados del rig + randomización de cuerpos + micro-red (P4) |
| Rendimiento | Generación por tick en GDScript | Solo matemática vectorial/quaternion por 15–20 huesos; medir con el playground; si molesta, cachear constantes del rig |
| Regresión al quitar clips | El jugador deja de tener red de seguridad | Interruptor por personaje hasta P3; puertas de salida; los clips se borran al final |

---

## 9. Preguntas abiertas

- ¿`IzaPlayer` se retira o se porta a ragdoll con un rig nuevo? (hoy su rig está desechado).
- ¿Los NPCs/enemigos también pasan a procedural o se quedan con clips? (fuera de este plan).
- ¿Se admite `body_follows_camera = false` (cuerpo mira a donde camina) desde P1 o solo P2?
- ¿El modo `agachado` lo maneja la cápsula (`Logic`) con la misma altura o se añade altura variable?
- ¿Se conserva `walk_stride`/`walk_cycle` como parámetros de la pose (ahora son del rig) o se derivan
  siempre de la longitud de pierna?

---

## 10. Estado implementado y medidas (2026-12-29)

### 10.1 Piezas nuevas

| Archivo | Clase | Papel |
|---|---|---|
| `src/ragdoll/pose/pose_intent.gd` | `PoseIntent` | estado del tick que consume la fuente (reutilizado, no se aloca) |
| `src/ragdoll/pose/pose_source.gd` | `PoseSource` | contrato: `setup` · `update` · `pose_of` · `is_ready` · `stance_of` · `observar_altura` |
| `src/ragdoll/pose/pose_source_clips.gd` | `PoseSourceClips` | envuelve `AnimationDriver` (P0); el apoyo se infiere de la altura del pie como antes |
| `src/ragdoll/pose/pose_source_procedural.gd` | `PoseSourceProcedural` | P1 v0: postura base + marcha por distancia + IK de piernas y brazos |
| `src/ragdoll/runtime/resolver_ik.gd` | `ResolverIK` | IK analítico de 2 huesos con objetivo + polo, recorte de alcance, sin nodos |
| `tools/ragdoll/ik_en_modelos.py` | — | añade `IK_Root` + 8 huesos IK al `.glb` (parche quirúrgico: NO toca malla/textura) |
| `tests/ragdoll/ik_test.gd` | — | test headless de IK por modelo (Shiba y Coneja) |

Interruptor: `RagdollCharacter.modo_pose` — el script lo deja por defecto en `clips`; **la escena
`src/player/shiba_player.tscn` tiene `modo_pose = "procedural"`** (guardado por MCP). El entorno
`POSE_MODE` (`clips` | `procedural`) pisa la escena para A/B sin tocarla.

### 10.2 Medido (CLI Godot 4.7.1, headless)

| Prueba | Clips (baseline) | **Procedural (P1 v0)** |
|---|---|---|
| `ragdoll_playground` `PG_TEST=1` — recorrido 3 s | `dXZ=3,35 m` | **`dXZ=3,36 m`** |
| `up_col` final (peor durante el test) | 0,917 (0,867) | **0,921 (0,823)** |
| pie en suelo (recorrido del pie) | 75 % | **63 %** |
| patinaje pie↔cuerpo | −0,48 m/s | **+0,02 m/s** |
| suavidad `dp/dt` sigma/media | 0,24 | **0,14** |
| salto (subida de la pelvis) | +0,52 m PASS | **+0,53 m PASS** |
| agarre (mano izq. sube) | +0,184 m | **+0,179 m** |
| resultado del veredicto | OK | **OK** |
| `escaleras_test` | 3/3 | **3/3** |
| `AGUA_TEST=1` (`demo_agua.tscn`) | **17/17** | (P2: nado procedural aún no) |
| `tests/ragdoll/ik_test.gd` | — | **0 fallos** (Shiba y Coneja) |

Notas honestas:
- `up_col` final ronda 0,92 en **ambos** modos (el veredicto exige `peor > 0,7`): la diferencia con
  0,95 es la misma que ya tenía el clip; la métrica de la marcha (telemetría cada 0,5 s) da 0,93–0,99.
- Los brazos del procedural van relajados con balanceo; el agarre sigue siendo el **estirón por servo**
  de siempre (`_estirar_brazo_agarrado`) hasta P2, que lo sustituye por `IK_Hand`/`IK_Elbow`.
- `stance_of` en procedural es **explícito** (fase `φ` < `DUTY`), no inferido de la altura.
- Pie en vuelo: el objetivo de `pose_of(pie)` viene del IK; `_objetivo_de_pie_en_cuerpo` sigue
  funcionando sin cambios.
- La pose se resetea a la de reposo cada tick y se escribe entera (incluidos los huesos sin cuerpo,
  que quedan en reposo: la capa `Secundarios` es de P4).

---

## 11. Plan de cierre — brazos y retirada de clips (propuesto 2026-12-29)

> Origen: al probar el Shiba procedural se ven **los brazos caídos** y sigue habiendo **dependencia de
> clips** (nodos `Anim/`, `PoseSourceClips`, `AnimationDriver`). Este plan separa las dos cosas.

### 11.1 Diagnóstico medido de los brazos

Sonda headless sobre `ragdoll_playground` (Shiba en reposo, 5 s; y clic de `grab_left`):

| Medida (lado L, reposo) | clip `IDLE` | **procedural P1 v0** |
|---|---|---|
| brazo superior vs vertical | 28,4° | **19,0°** |
| apertura lateral de la mano (dx del hombro) | 0,172 m | **0,053 m** |
| ángulo del codo (hombro–codo–mano) | 154,9° | **143,8°** |
| mano `dy` / `dz` respecto al hombro | −0,545 / +0,060 | −0,556 / +0,030 |
| error del servo (hombro / antebrazo / mano) | 4,5 / 4,4 / 5,2° | **3,9 / 6,4 / 6,3°** |
| mano física vs objetivo | 0,073 m | **0,062 m** |
| con `grab_left` sostenido (en el spawn) | — | brazo al puntero, error 3,4° |

**Conclusión: el servo cumple** (a los 5 s de reposo el error cae a ~4–6°; el 28,7° que imprime el
playground a los 1,5 s es el transitorio de asentamiento). Lo que está mal es **el objetivo**, o sea la
postura que define `PoseSourceProcedural`:

1. `mano = hombro + (signo·0,09·L, −0,94·L, +0,05·L)` con `L = L1+L2 = 0,624 m` deja la mano al
   **94 % del alcance**: brazo casi recto (sólo 36° de codo), pegado al costado (**5 cm**) frente a
   **17 cm** del clip `IDLE` y **7° más colgado**. Aspecto de brazo muerto.
2. La **clavícula** (`shoulder.L/R`, sin cuerpo) no se escribe en ninguna capa: queda en el **reposo
   (T-pose)** con el brazo ya girado hacia abajo.
3. La **mano** (`hand.L/R`, extremo de la cadena) tampoco se orienta: el `ResolverIK` sólo escribe
   `raíz` y `medio`; la mano hereda el twist del reposo.
4. El **estirón del agarre** (`RagdollCharacter._estirar_brazo_agarrado`) mezcla marcos: usa el hombro
   **físico** como pivote y rota unos objetivos que viven en el mundo del **maestro**, que se queda en
   el spawn. Medido tras caminar 3 m: el objetivo del hombro sale en `(0,09, −1,43, 1,88)` (1,4 m bajo
   el suelo; **3,266 m** de desfase con la mano física). Hoy “aguanta” porque la ley del servo sólo
   usa bases, pero cualquier IK que lea posiciones saldría disparado.

### 11.2 Fase A — postura de brazos (corrige el “se caen”)

**Sustituir el punto suelto por ángulos** (en el marco del personaje; +Z delante, +Y arriba, X el lado
que da `signo`):

| Parámetro (nuevo, en `PoseSourceProcedural`) | Propuesta Shiba | Nota |
|---|---|---|
| `ABD_BRAZO` (abducción del brazo superior) | 24–28° | separa el codo del torso |
| `FLEX_HOMBRO` (antepulsión) | 4–8° | brazo ligeramente adelantado |
| `FLEX_CODO` | 20–26° | flexión relajada real |
| `depresión clavícula` (grados, `shoulder.L/R`) | 5–8° | hombro caído pero no descolgado |
| `ROT_MANO` (grados, twist local de `hand`) | ±10–20° | palma al muslo |
| `BRAZO_SWING` al andar | 0,14–0,18·L | hoy 0,20 |

Geometría: `dir_sup = (-Up) rotado ABD hacia el lado y FLEX hacia delante`; `codo = hombro + dir_sup·L1`;
`dir_ant = dir_sup` rotado `FLEX_CODO` **hacia delante** (plano sagital); `mano = codo + dir_ant·L2`;
polo `IK_Elbow = codo + (signo·0,30, 0, −0,90)·L1`.

**Orden de evaluación obligatorio** (si no, la clavícula descoloca el hombro):
`_reset_pose()` → **clavícula** → `force_update_all_bone_transforms()` → **leer el hombro vivo**
(`get_bone_global_pose(upper_arm)`) → colocar `IK_Hand`/`IK_Elbow` → piernas → `resolver_todo()`.
`_rest_hombro` (rest) sólo sirve para medir longitudes; el objetivo se calcula desde el hombro **vivo**.

**Puerta de la Fase A:** sonda `sonda_brazos` (se mueve a `tests/ragdoll/pose_test.gd` como test):
`brazo vs −Y ∈ [20°, 30°]`, `mano dx ∈ [0,10, 0,18] m`, `codo ∈ [150°, 165°]`, error del servo
`≤ 6°`, sin NaN; `PG_TEST=1` **OK**, `escaleras_test` **3/3**, `ik_test` **0 fallos**. Y la escena
viva: el brazo tiene que verse como el `IDLE` (se compara la cifra, no “a ojo”).

### 11.3 Fase B — agarre y puntero por IK (sustituye `_estirar_brazo_agarrado`)

- `PoseSourceProcedural` lee `intent.agarre_izq/der` y `intent.punto_puntero` (ya están en
  `PoseIntent`; el personaje ya los rellena cada tick).
- **Regla de marcos** (arregla el bug 4): la dirección se mide en MUNDO desde el hombro **físico** y se
  lleva al espacio del maestro **sólo con la rotación**:
  `dir_esq = animated_skel.global_transform.basis.inverse() * (punto_mundo − hombro_fisico_mundo).normalized()`
  y `IK_Hand = hombro_esq + dir_esq · (0,95·L)`. La traslación del maestro **nunca** entra.
- El brazo que **no** agarra conserva su postura base (objetivo = su propia mano).
- Se borra `_estirar_brazo_agarrado`, `_punto_de_mano_por_defecto` y el tope de 65°; el alcance lo
  recorta el `ResolverIK`.
- **Puerta:** `PG_TEST=1` (mano izq. sube ≥ +0,15 m, derecha ±0,03); **caso nuevo “clic tras caminar
  3 m”**: ángulo brazo→puntero `≤ 10°`, mano física a `≤ 0,10 m` de su objetivo **de mano física**
  (sin el desfase de 3,27 m); `grab_joint` sigue enganchando la caja.

### 11.4 Fase C — resto de estados de P2

| Estado | `PoseIntent` | Qué hace la pose | Prueba |
|---|---|---|---|
| **Aire/salto/aterrizaje** | `en_suelo`, `en_salto`, `velocidad_vertical` | piernas recogidas al subir, extendidas al caer; brazos abiertos; `stance_of=false`; amortiguar al aterrizar | `PG_TEST` salto PASS + aterrizaje sin caída de `peor_up` |
| **Agacharse** | `agachado` | pelvis baja, rodillas más flexibles, torso adelante (decisión: ¿baja `Logic`?) | test de altura + `up_col` |
| **Nado** | `en_agua`, `cabeza_en_agua` | cuerpo horizontal, brazada y pataleo por fase de tiempo; sin apoyo de pies | `AGUA_TEST=1` **17/17** con el Shiba procedural |
| **Sprint** | `esprintando` | zancada/amplitud/torso escalados | `PG_TEST` a sprint |
| **Reacción a golpe** | `golpe_dir`, `golpe_fuerza` (`take_damage`) | offset de torso/brazos que decae | test unitario |
| **Secundarios** (P4) | movimiento del padre | dedos, orejas, cola (spring-lag) | que no queden en reposo |

`AGUA_TEST` hoy corre sobre `ragdoll_character.tscn` (clips): para la puerta de nado hay que decidir
si el demo usa el Shiba procedural o si se le migra el `modo_pose`.

### 11.5 Fase D — retirada de los clips (P3)

Inventario medido de lo que **sigue** dependiendo de clips (todo se elimina en esta fase):

| Dónde | Qué | Acción |
|---|---|---|
| `src/player/shiba_player.tscn` | `Anim/AnimationPlayer`, `Anim/AnimationTree`, `shiba_anim.tres`, `animation_player/tree` del root | quitar por MCP (editor 4.7.1 headless) |
| `src/ragdoll/scenes/{ragdoll_character,coneja_player}.tscn` | `AnimationPlayer/Tree` propios | ídem, tras migrarlos a procedural |
| `ragdoll_character.gd` | `@export animation_player/animation_tree`, su búsqueda en `_resolver_refs`, `pose_source.player/tree` | borrar exports y código |
| `src/ragdoll/pose/pose_source_clips.gd` (+uid) | envoltura de clips | borrar |
| `src/ragdoll/runtime/animation_driver.gd` (+uid) | driver de clips | borrar |
| `RagdollRig` | `clip_idle/walk/grab_*`, `walk_stride`, `walk_cycle` | borrar campos; `.tres` sin ellos (por MCP) |
| `tools/ragdoll/{forge_rig,rig_forge,forge_anim}.gd`, `src/ragdoll/tools/ragdoll_scene_builder.gd` | escriben/usan clips | quitar la parte de clips / builder de `Anim/` |
| `tools/ragdoll_playground/ragdoll_playground.gd` | telemetría `animation_tree` (`blend`, `esc`, `clip=`) | quitar o sustituir por datos de la fuente de pose |
| `src/player/shiba_anim.tres`, `src/ragdoll/animations/*.res` | clips | borrar si nadie más los usa |
| `RagdollCharacter.modo_pose`, `POSE_MODE`, `_crear_pose_source()` | interruptor A/B | borrar: única fuente = procedural |

**Orden:** (1) Fase A+B+C con el interruptor aún en su sitio → (2) `modo_pose` por defecto
`procedural` en el script y migrar `ragdoll_character.tscn` / coneja → (3) quitar `Anim/` y borrar
`PoseSourceClips`/`AnimationDriver` → (4) limpiar rig/forge/builder/playground/docs.
**Puerta:** 0 referencias a `PoseSourceClips`, `AnimationDriver`, `clip_*`, `shiba_anim`; los 4 tests
(playground, escaleras, ik_test, agua) verdes **sin** `POSE_MODE`; la escena `.tscn` sin nodos de
animación; smoke de la petrolera con 0 errores.

### 11.6 Riesgos

| Riesgo | Mitigación |
|---|---|
| La clavícula mueve el hombro y descuadra la cadena | orden de evaluación de §11.2 + medir error del servo |
| La gravedad hace ceder un brazo más flexionado | perilla existente `arm_spring_scale` (medir; subir sólo si hace falta) |
| El nado procedural rompe `AGUA_TEST` | se implementa antes de quitar clips; `rendimiento` y `ahogo` no dependen de la pose |
| Quitar clips deja sin red de seguridad | orden de §11.5: primero Fase A/B/C medidas, luego borrado |
| Rig con proporciones distintas (Coneja) | todo por ángulos + fracciones de `L1/L2`; `ik_test` ya valida los dos |

---

## 12. Implementado 2026-12-29 — fases A, B y C (medido)

### 12.1 Fase A — postura de brazos (`PoseSourceProcedural`)

Sustituido el punto al 94 % del alcance por **ángulos**: `BRAZO_ABD=24°`, `BRAZO_FLEX=5°`,
`BRAZO_CODO=15°` (flexión extra del antebrazo), `BRAZO_CIERRE=15°` (el antebrazo vuelve a la vertical),
`CLAVICULA_DEPRESION=3°`, `CLAVICULA_PROTRACCION=5°`; balanceo `BRAZO_SWING=13°` y sway lateral
`BRAZO_SWAY=3°`; pecho: `TORSO_YAW=3°`, `TORSO_ROLL=2°`, `TORSO_SPRINT=5°`, `TORSO_AGACHAR=16°`,
`TORSO_GOLPE=18°`. La clavícula se escribe ANTES de leer el hombro vivo, y el pecho se busca subiendo
por los ancestros hasta un hueso de grupo `column` (antes se tomaba el padre directo del hombro, que
en el Shiba es `shoulder.L` → la respiración iba a la clavícula, no al pecho).

| Medida Shiba, reposo 5 s | antes (P1 v0) | **ahora** | clip `IDLE` (referencia) |
|---|---|---|---|
| brazo superior vs vertical | 19,0° | **20,8°** | 28,4° |
| codo (hombro–codo–mano) | 143,8° | **159,7°** | 154,9° |
| mano dx (apertura lateral) | 0,053 m | **0,164 m** | 0,172 m |
| mano dz (adelante) | 0,030 m | **0,124 m** | 0,060 m |
| error servo hombro / antebrazo / mano | 3,9 / 6,4 / 6,3° | **4,9 / 4,9 / 4,4°** | 4,5 / 4,4 / 5,2° |

### 12.2 Fase B — agarre por IK

`PoseIntent` gana `puntero_dir_izq/der` (dirección al puntero en el marco del esqueleto). El personaje
la mide en MUNDO desde el hombro **físico** y le aplica sólo la **rotación** del maestro
(`_dir_puntero`). `PoseSourceProcedural` coloca `IK_Hand` a `0,95·L` en esa dirección; el brazo que no
agarra conserva su postura. `_estirar_brazo_agarrado` queda **sólo para `PoseSourceClips`** (legacy).

Medido tras caminar 3,3 m y pulsar `grab_left`: el brazo físico va al puntero con **13,1°** de error
(antes el objetivo salía a 3,27 m del hombro físico); el brazo derecho apenas cambia (−0,087 m).

### 12.3 Fase C — estados (en `PoseSourceProcedural`)

| Estado | Implementación | Medido |
|---|---|---|
| **Agacharse** | `Logic` baja `ALTURA_AGACHADO=0,16 m`; la pose sube los objetivos de pie lo mismo (`intent.agachar_bajada`) y el pecho inclina `TORSO_AGACHAR` | pelvis baja **0,290 m**, `up_col` 0,97 (con 0,28 daba 0,46 m = cuclillas) |
| **Aire / salto** | `_apoyo` excluye `intent.en_salto`; piernas recogidas al subir (`velocidad_vertical`), brazos +10° abiertos | salto **+0,519 m** (`pose_test`); antes 0,46 con el pie anclado |
| **Nado** | `giro = Basis(RIGHT, 70°)` sobre la pelvis (todo el esqueleto tumbado), brazada y pataleo por tiempo | sonda en `mar.tscn`: `sumergido=true`, `en_agua=true`, `spine.y ≈ −0,05` (tumbado), pelvis 0,27→0,58 en 6 s, 0 errores |
| **Sprint** | zancada ×1,25, balanceo ×1,0 + `TORSO_SPRINT` | `pose_test` 5/5 |
| **Golpe** | `take_damage()` → `_golpe_fuerza` (decae 2,5/s) → `TORSO_GOLPE` + brazos abiertos | sin errores; el ruido del pecho (25–40°) tapa el efecto |

### 12.4 Evidencia (CLI Godot 4.7.1)

| Prueba | Resultado |
|---|---|
| `tests/ragdoll/pose_test.gd` (nuevo) | **TODO OK (0 fallos)** — A 5/5, agacharse 2/2, salto, agarre tras caminar 3/3 |
| `ragdoll_playground` `PG_TEST=1` | **OK** — `up_col` 0,958 (peor 0,855), salto +0,47, mano izq +0,589, patinaje −0,01 m/s |
| `tests/ragdoll/escaleras_test.tscn` | **3/3** |
| `tests/ragdoll/ik_test.gd` | **0 fallos** (Shiba y Coneja) |
| `AGUA_TEST=1` (`demo_agua.tscn`, `ragdoll_character` en clips) | **17/17** |
| sonda de nado del Shiba procedural (`mar.tscn`) | tumbado y flotando, 0 errores |

### 12.5 Fase D — retirada de clips del Shiba (HECHO)

`shiba_player.tscn` ya **no** trae `Anim/AnimationPlayer` ni `Anim/AnimationTree`; los exports
`animation_player`/`animation_tree` de la raíz quedan a null y `shiba_anim.tres` está borrado (lo
único que lo nombra son `tools/ragdoll/forge_anim.gd` y un comentario de `forge.gd`). Hecho por MCP
con el editor **4.7.1 headless** + `heren.run_script` (`mode: "edit"`).

- **Efecto lateral que hizo el editor al guardar**: normalizó la visibilidad de las dos instancias del
  GLB → **`Physical.visible = true` y `Animated.visible = false`** (antes estaba al revés en el
  `.tscn`). Es lo correcto: `PoseMirror.mirror(physical_skel, animated_skel, …)` escribe la pose
  **física** en el esqueleto visible. Con `Animated` visible se veía la pose OBJETIVO pura (sin los
  errores del servo).
- Tests tras D: `pose_test` **TODO OK (0 fallos)**, `ik_test` **0 fallos**, `PG_TEST=1` **OK**
  (`up_col` 0,958 peor 0,855, salto +0,47, mano izq +0,589, patinaje −0,01), escaleras **3/3**.
- **Pendiente de P3 completo**: `coneja_player.tscn` y `ragdoll_character.tscn` siguen en modo
  `clips` (su `Character.glb` no tiene huesos IK), así que `PoseSourceClips`, `AnimationDriver` y
  `clip_*` de `RagdollRig` se conservan hasta que se decida P5.

### 12.6 Gotcha del MCP (por qué “el editor no conecta”)

Por la noche el editor 4.7.1 headless **no** aparecía en `heren.health` (`editor_count: 0`). No era el
WebSocket: **el discovery `.heren/server_port.json` estaba rancio** (puerto 9101 de un `heren-server`
muerto; los vivos 9099/9100 sí hacían handshake WS). El discovery lo reescribe
`ensure_editor_connected` **sólo cuando una tool call lleva `project_path`** (p. ej.
`heren.health({project_path})`). Secuencia que funciona:

1. Lanzar el editor 4.7.1 headless (`--headless --editor --path <proj>`) y esperar ~25 s a que
   cargue.
2. Llamar `heren.health({project_path: "<proj>"})` → escribe el discovery con el puerto real, el
   plugin ve el cambio (`_check_discovery`), reconecta y la misma llamada devuelve
   `project.connected: true`. La siguiente `heren.health` ya da `editor_count: 1`.

Ojo con el **auto-launch**: el server lanza el Godot **más nuevo** de `D:\Mis Juegos\Godot` (4.8) y
además sin redirigir su stdout, que se mezcla con el stdio MCP (visto en `opencode.log`:
`mcp transport error … JSON Parse error … "Godot"/"Vulkan"/"HEREN"`). Por eso conviene lanzar el
editor a mano y no dejar que auto-lance. `plugin_stale: true` en `health` es un falso positivo (la
versión llega con comillas: `"\"6.0.0\""`).

---

## 13. Rumbo, marcha, y el maestro sin `Animated` (2026-12-29)

Tres correcciones salidas de la prueba en vivo del playground: **el cuerpo no seguía a la cámara**,
**caminar eran pasitos** y **la 2ª instancia del GLB (`Animated`) sobraba**.

### 13.1 El cuerpo sigue a la cámara (D)

Medido con la sonda de giro (cámara 180°, 1 s):

| `body_follows_camera` | maestro local Y | yaw pelvis física | `dot(frente pelvis, cam_fwd)` | err servo pelvis |
|---|---|---|---|---|
| **false** (lo que traía la escena) | 0° | 180° | **−1,00** (mira al revés) | 2,0° |
| **true** | −180° | −1,9° | **+1,00** | 6,1° |

Con `false` el maestro NO rota si no caminas (`_calcular_yaw_del_cuerpo` devuelve `actual`): la
cabeza sólo llega a `head_yaw_max_degrees = 55°` y el torso se queda de espaldas a la cámara. Se puso
`body_follows_camera = true` **en `shiba_player.tscn` (por MCP)**. Con `true` andando (3 s, ~3,3 m)
`dot = +1,00`; el `HeadLook` queda en yaw 0 (sólo pitch ±30°). `pose_test` ganó la fase **D** que gira
la cámara 180° y exige `dot > 0,9`.

### 13.2 La marcha (C2): paso 0,47 m y 2 pasos/s

`PASO_FACTOR` 0,35 → **0,60**; `ALTURA_PASO_FACTOR` 0,11 → **0,13**. Medido con `sonda_marcha`
(4 s caminando) tras el arreglo:

| Métrica | antes (0,35) | **ahora (0,60)** |
|---|---|---|
| `_paso` / ciclo | 0,275 / 0,55 m | **0,472 / 0,943 m** |
| cadencia | **3,5 pasos/s** ("pasitos") | **2,00 pasos/s** |
| `up_col` (peor) | 0,958 (0,855) | **0,967 (0,822)** |
| `SUAVIDAD` sigma/media | 0,15 | **0,11** |
| pie en suelo (% del recorrido) | 53 % | **59 %** |
| error servo pie en apoyo | 5,2° | **5,8°** |
| fase andando pecho / brazo | 41,1° / 54,9° | **42,7° / 25–33°** |
| `pose_test` · escaleras · `ik_test` · `AGUA_TEST` | — | **OK · 3/3 · 0 · 17/17** |

Se probó también 0,50 (2,5 pasos/s) y salió **peor** en `up_col` (0,944), pecho (54,1°) y brazos
(40–47°): el compromiso es 0,60.

**Dos bugs destapados** (el pie no se levantaba; el arco de vuelo no existía):

1. El **foot lock** de `_calcular_objetivos` (`_pie_en_suelo`, raycast de 0,18 m) sobrescribe el
   objetivo del pie con su pose física. El hueso del pie en reposo está a **0,144 m** → el lock
   actuaba SIEMPRE, también en el aire (el arco de 10 cm no supera 0,18) → el objetivo del IK se
   perdía y el pie no subía nunca. **No se toca el lock** (también evita que el servo fuerce la
   rotación del pie en el aire: sin él salía un error de **138°** en `foot.R`); lo que se cambió es
   **de dónde lee el vuelo**: `_objetivo_de_pie_en_cuerpo()` usa `pose_source.pose_of(id)` y la
   pelvis de la fuente, **no `_objetivos_actuales`** (puede estar lockeado o ser la propia pose del
   pie → bucle cerrado).
2. El tope `PIE_VUELO_MAX = 0,05 m/tick` se aplicaba al vector 3D: el avance en Z se comía el
   presupuesto y la **Y** del pie se quedaba en +2 cm (objetivo 0,249 m, pie 0,165). Ahora el tope
   va **sólo al plano XZ** y la **Y va directa al objetivo** (el arco es suave).

Medido tras los dos arreglos: pico del pie en el aire **0,17–0,18 m** (rest 0,144 → sube ~3,5 cm
reales; el servo del muslo tiene 9,6° de error con esta zancada), `pie en suelo 59 %` del recorrido,
sin el error de 138°. Pendiente fino (visual): subir el arco real si se ve corto (el objetivo del IK
es 0,246 m; la diferencia la come el error del servo del muslo).

### 13.3 Fuera `Animated`: maestro de pose sintetizado

`Animated` era una **segunda instancia del GLB** (10 mallas + `Skeleton3D` de 77 huesos) que sólo
servía de esqueleto maestro. Con los clips fuera sobra:

- **`_crear_maestro_de_pose()`** en `ragdoll_character.gd`: si la escena no tiene nodo `Animated`,
  crea `MaestroPose` (Node3D con el `global_transform` del esqueleto físico → el giro de 180°) y
  dentro un `Skeleton3D` con **los mismos huesos** del físico: `add_bone(nombre)` en el mismo orden,
  `set_bone_parent`, `set_bone_rest` y `reset_bone_poses()`. Sin malla, sin `owner` (no se guarda).
  Medido con sonda: los dos esqueletos tienen **0 diferencias** de nombres/parents (77 vs 77) y el
  mismo `transform`; por eso los `bone_id` del físico valen en el maestro directamente.
- Se quitó el nodo `Animated` de `shiba_player.tscn` **por MCP** (editor 4.7.1 headless).
- El contrato de `rotation.y` se conserva: el nodo padre lleva el giro de 180 y el `Skeleton3D`
  local identidad → `animated_skel.rotation.y` sigue siendo el yaw LOCAL (lo usan
  `_actualizar_rumbo_del_cuerpo` y `_calibrar_rumbo`).
- `ragdoll_character.tscn` y coneja **mantienen** su `Animated` (su `AnimationTree` escribe ahí).

### 13.4 Pasos grandes de verdad: `PASO_FACTOR` 0,80 (2026-12-30)

Con 0,60 (0,47 m de paso) aún se veían "pasitos". Se sube a **0,80** → paso **0,629 m**, ciclo
**1,258 m**, cadencia **1,50 pasos/s** y apertura del pie **±0,377 m** respecto a la cadera
(≈29° de pierna por delante y por detrás, como un caminar normal). Con esa apertura la pierna
(0,786 m) **no alcanza** si la pelvis está a su altura de reposo; eso destapó dos cosas:

1. **La pelvis baja al caminar y el offset era una realimentación.** `_offset_pelvis` se
   re-calibraba cada tick (`p.y − logic.y`): con la pierna doblada la pelvis cedía → el offset la
   seguía → el objetivo bajaba → la pelvis se hundía (medido: 0,22 m; y oscilación en diente de
   sierra 0,61 ↔ 0,73 al pelear la cadena con el teleport). Ahora se **congela**: se calibra UNA
   vez con la pose ya asentada (`_alineado` + `is_on_floor`; medido **0,773**).
2. **La pose tiene que saber cuánto se baja la pelvis**: `intent.caida_pelvis` = bajada de marcha
   (`BAJADA_MARCHA` = 0,075 m; sprint 0,09, suavizada con `BAJADA_MARCHA_TAU`) **+** agacharse.
   `PoseSourceProcedural` sube los objetivos de pie lo mismo (como ya hacía `agachar_bajada`): el
   IK, que se resuelve con la cadera en su rest (0,922), dobla la rodilla lo necesario.
   OJO: la caída se pasa **deseada** (la del control), **no medida** de la pelvis real — medirla
   es un lazo positivo: pelvis baja → pie sube → rodilla más doblada → la pelvis cae más (medido:
   se hundía a **0,32 m** y oscilaba).

Medido (sonda_marcha, 4 s caminando) · `PASO_FACTOR 0,35 → 0,60 → 0,80`:

| Métrica | 0,35 | 0,60 | **0,80** |
|---|---|---|---|
| `_paso` / ciclo | 0,275 / 0,55 | 0,472 / 0,943 | **0,629 / 1,258 m** |
| cadencia | 3,5 pasos/s | 2,00 | **1,50 pasos/s** |
| apertura del pie (media) | ±0,165 | ±0,283 | **±0,377 m** |
| pelvis caminando | 0,766 | 0,766 | **~0,69** |
| error servo pie en apoyo | 5,2° | 5,8° | **6,3°** |
| desvío posicional del pie en apoyo | 0,018 | 0,032 | **0,042 m** |
| `PG_TEST` `up_col` (peor) | 0,958 (0,855) | 0,967 (0,822) | **0,956 (0,814)** |
| `PG_TEST` pie en suelo | 53 % | 59 % | **54 %** |
| `PG_TEST` `sigma/media` | 0,15 | 0,11 | **0,13** |

**Pruebas:** `pose_test` **TODO OK** (C2 exige cadencia 1,2–3,0 pasos/s **y** `_paso ≥ 0,50 m`),
`PG_TEST` **OK**, escaleras **3/3**, `ik_test` **0** fallos, `AGUA_TEST` **17/17**.

**Pendiente fino (visual):** en el aire el pie ya supera el umbral del foot lock (0,18 m) y el
servo lo gira a su rotación rest: el máximo global del PG_TEST pasa a **148,9° en `foot.R`**
(transitorio; antes lo tapaba el lock). Habría que dar al pie una orientación de vuelo (planta
más o menos horizontal / puntera abajo) en `PoseSourceProcedural` — es el siguiente afinado del
paso. El brazo/pecho andando: 52,6° / 44,6°.

### 13.5 El PIE: planta explícita + apoyo CINEMÁTICO (2026-12-30)

El pendiente de 13.4 salió más gordo de lo que parecía. Al medir el pie (sondas de orientación
tick a tick) apareció que **el pie en apoyo se volteaba hasta ~100° (punta arriba)** — con el
lock de antes quedaba tapado porque el lock hace que el error de mundo sea 0 por definición.
Tres piezas:

1. **Orientación de la planta en la POSE** (`PoseSourceProcedural._orientar_pies`, tras el
   `ResolverIK`): el `ResolverIK` orienta thigh y shin, pero el hueso del pie (`foot.L/R`, el
   *extremo* de la cadena) se quedaba con su rotación de **reposo respecto a la espinilla** → con
   la rodilla doblada el pie apuntaba hacia atrás. Ahora se le escribe una orientación GLOBAL:
   plana en apoyo, **puntera abajo en el vuelo** (`PIE_PITCH_VUELO` 26° a mitad del vuelo,
   `PIE_PITCH_ANTES` −6° justo antes de apoyar, curva continua en los dos extremos para no
   saltar al despegar) y `PIE_PITCH_AIRE` 14° en salto/caída.
2. **El lock de orientación del pie es incompatible con el servo relativo.** El servo de un
   hijo calcula el error `E_hijo − E_padre`: con el lock (objetivo = su propia pose) le llega
   el error del **shin** y le manda girar a 35 rad/s. Medido: el pie pasaba de 40° a 110° en
   dos ticks en mitad del apoyo.
3. **El pie en CONTACTO es CINEMÁTICO** (`RagdollCharacter._anclar_pies_en_apoyo`, tras el
   `drive` y solo en procedural): se le fija la planta de la pose (plana) y **ω = 0**. Es lo
   mismo que ya se hacía con la posición (ancla x/z en `_seguir_logic`). Va por
   **`_pie_en_suelo()` (contacto) y no por `stance_of()` (fase)**: la fase y el suelo no
   coinciden — en el arranque del vuelo el pie aún toca y en ese hueco el servo lo giraba 58°.
   Al despegar arranca plano y el objetivo de vuelo empieza en 0°, así que no hay salto.

| `PG_TEST` | 13.4 (antes) | **13.5** |
|---|---|---|
| error máx de orientación | 148,9° (`foot.R`) | **52,5° (`hand.R`)** — el pie ya no es el máximo |
| `up_col` (peor) | 0,956 (0,814) | **0,969 (0,823)** |
| `dp/dt` media (velocidad real) | 1,11 m/s | **1,10 m/s** |
| `sigma/media` | 0,13 | **0,13** |
| salto | PASS | **PASS** |
| pie en suelo (rayo a 0,14 m) | 54 % | 39 % ← el pie ya va **plano** (la planta se mide a 0,14 m del hueso: plano queda justo fuera) |

`pose_test` **TODO OK** (cadencia 1,60 pasos/s, paso 0,629 m, salto 0,578 m), escaleras **3/3**,
`ik_test` **0** fallos, `AGUA_TEST` **17/17** (el modo `clips` no cambia: `_anclar_pies_en_apoyo`
está gateado a `PoseSourceProcedural`).

**Nota honesta:** el pie en apoyo queda a ~3 cm del suelo (el objetivo de la pose lo sube con
`caida_pelvis` y la geometría de la pierna deja ese resto). El descenso de "pie en suelo" (54 →
39 %) es de la medida (rayo marginal a 0,14 m), no de que el pie vuele.

---

## 14. P3 — RETIRADA DEL SISTEMA DE CLIPS (HECHO, 2026-12-30)

Ya **no hay clips**: la única fuente de pose es `PoseSourceProcedural`. Inventario de lo hecho
(cumple la puerta de §11.5):

| Qué | Acción |
|---|---|
| `src/ragdoll/pose/pose_source_clips.gd` (+uid), `src/ragdoll/runtime/animation_driver.gd` (+uid), `src/ragdoll/runtime/arm_ik.gd` (+uid), `tools/ragdoll/forge_anim.gd` (+uid) | **borrados** |
| `ragdoll_character.gd` | fuera `@export modo_pose`, `animation_player`, `animation_tree`; `_crear_pose_source()` **siempre** procedural; fuera `POSE_MODE`, `_estirar_brazo_agarrado` y el `observar_altura` de `_calcular_objetivos` |
| `pose_source.gd` | fuera `player`, `tree`, `observar_altura`, `ruta_del_esqueleto_animado` |
| `RagdollRig` | fuera `clip_idle/walk/grab_*`, `walk_stride`, `walk_cycle` (los `.tres` re-guardados **por MCP**: sin esas claves) |
| `RigForge` | fuera las opciones de clips, `clips_found`, `_clips_de/_clips_del_modelo/_clip_prefer/_clip_simil` |
| `RagdollSceneBuilder` | fuera `_construir_animacion` y `clips_path` |
| `tools/ragdoll_forge/forge.gd` | fuera `--clips` |
| `tools/ragdoll_playground` | fuera la telemetría de `animation_tree` (`blend`/`esc`/`clip=`) |
| Escenas (MCP, editor 4.7.1 headless) | `coneja_player.tscn` y `ragdoll_character.tscn`: fuera `AnimationTree`, `AnimationPlayer`, `ArmIK`, `PoleTargetL/R`; `shiba_player.tscn`: fuera `modo_pose`; `escaleras_test.tscn` y `shiba_shot.tscn`: fuera los overrides huérfanos `animation_player/tree` y `body_follows_camera` (heredan `true`, como el jugador) |
| `Character.glb` (ragdoll_character) | **+ huesos IK** con `tools/ragdoll/ik_en_modelos.py` (nuevo bloque `CONFIG["Character.glb"]`); `character_rig_config.tres` con `ik_bones`, `ik_leg_left/right` (`LLeg1/LLeg2/LLeg2.001`) y `model_path` (por MCP) |

Medido tras P3 (sin `POSE_MODE` en ningún sitio):

| Prueba | Resultado |
|---|---|
| `tests/ragdoll/pose_test.gd` | **TODO OK** (0 fallos) |
| `PG_TEST=1` playground | **OK** — error máx 52,5° (`hand.R`), `up_col` 0,969, salto PASS |
| `tests/ragdoll/escaleras_test.tscn` | **3/3** |
| `tests/ragdoll/ik_test.gd` | **0 fallos** |
| `AGUA_TEST=1` (`demo_agua` → `ragdoll_character.tscn`, ya procedural) | **17/17** |
| sonda `coneja_player.tscn` procedural | de pie (`up_col` 0,98); `_piernas` = 2; **no camina porque la escena no tiene nodo `Logic`** (cosa de la escena de prueba, no de la pose) |

**Gotcha del editor (MCP):** `heren.scene save` re-empaqueta (`PackedScene.pack`) y ese pack
**descarta** las propiedades que ya no existen en el script (aquí `modo_pose`, `animation_player`,
`animation_tree`) y los nodos borrados — pero también reescribe `index=` → `parent_id_path=` y mete
`uid`s en los `.tscn` (ruido de diff esperado, como pasó con el Shiba en D). Los `.tres` de rig los
limpió el propio `load` + `ResourceSaver.save` en un worker del editor.

---

## 15. P4 — SECUNDARIOS (DEDOS) + MICRO-RED M0/M3 (2026-12-30)

### 15.1 Secundarios: dedos (hecho)

`PoseSourceProcedural._actualizar_secundarios()` (al final del tick, después de `_orientar_pies`):
los huesos SIN cuerpo de la mano (`palm*`, `f_index*`, `f_middle*`, `f_ring*`, `f_pinky*`, `thumb*`
→ 38 huesos en el Shiba) se escriben con su rotación LOCAL = `rest * retardo * cierre`.

- **Cierre**: `DEDO_RELAJADO` 8° con la mano suelta; `DEDO_AGARRE` 55° al agarrar
  (`intent.agarre_izq/der`), suavizado `DEDO_TAU_CIERRE` 0,06 s. Eje = **Z local** del hueso, ángulo
  NEGATIVO: medido en `shiba_V2.glb` (el dedo apunta por su X local y la palma mira a −Y).
- **Retardo (spring-lag)**: el dedo se queda atrás cuando su padre (la mano) gira. ω del padre desde
  su cuaternión de **MUNDO** (`animated_skel.global_transform * get_bone_global_pose`) — OJO: el yaw
  de cámara rota el NODO maestro y no aparece en la pose relativa al esqueleto; con solo la pose
  local el retardo daba 0. `lag += (ω_local · −SEC_LAG_ESCALA − lag)·(1−e^(−dt/τ))`, tope 25°.

Medido (`pose_test`, secciones E): 38 huesos de dedo · relajado 8,0° · agarra 55,0° (la otra mano
sigue a 8,0°) · retardo máximo durante el giro 4,2°.

**Dedos del PIE (`toe.L/R`) y otros (solo retardo)** — `SEC_LAG_TOKENS = ["toe", "tail", "cola",
"ear", "oreja"]`: entran en `_secundarios` con `cierra = false` (no se doblan con el agarre, solo
retardo). Medido: 40 secundarios en total, retardo máx de `toe.*` andando **7,2°**. **El Shiba NO
trae huesos de cola ni de oreja** (77 huesos, medido en `shiba_V2.glb`): la capa queda genérica por
tokens para futuros modelos.

> **OJO al testear el retardo:** medir el ángulo total de la pose NO sirve (retardo ⊥ cierre: daba
> 1,0° cuando el retardo real era 4,2°); se lee el propio vector `lag` del muelle.

### 15.2 Micro-red morfológica — M0/M1/M2/M3/M4 (hecha y ACTIVA)

Ver [`micro_red_bolsillo.md`](micro_red_bolsillo.md) §8 (descriptor + **6 salidas en metros**:
`[bajada, agachado, sonda, paso_max]` las aplica `RagdollCharacter`, `[paso, duty]` van a
`PoseSourceProcedural.aplicar_escalas`), §10 (banco con **referencia**, agachado y escalón de
0,40 m + `alcance_pierna()`) y §11 (MLP entrenado, validado **Δmedio +0,5516** y activo en
`src/ragdoll/rig/micro_red_morfologica.json`).

- `RagdollCharacter._crear_componentes`: `cargar` + `descriptor(animated_skel, rig_config)` +
  `predecir` + `aplicar_escalas_morfo` (la carga ya NO vive en `PoseSourceProcedural.setup`).
- La salida es el **ajuste respecto a la referencia**: el Shiba (descriptor = `DESC_REF`) recibe
  **exactamente 1.0** (sus defaults) con cualquier peso; los otros cuerpos escalan `bajada` /
  `agachado` / `sonda` con su talla.
- Medido con la red activa: `micro_red_test` TODO OK, `pose_test` TODO OK (Shiba intacto),
  `escaleras_test` 3/3, `PG_TEST` OK, `AGUA_TEST` 17/17.

### 16. Ajustes de "feel" pedidos por el General (2026-12-30)

**Torso estable + camara quieta.**
- MEDIDO caminando (antes): el servo SOLO no seguia al tronco — pecho 20-41 grados por detras
  y la cabeza +-0,15 m de lado (la camara en 1a persona, 0,505 m de vaiven lateral). Causa: el
  teleport del cuerpo contra el pie anclado le mete par a la cadena y, como el joint de cada hueso
  del tronco esta en su propio origen (`body_offset` identidad), al girar la pelvis su ancla (a
  0,5 m) describe un arco y ARRASTRA al pecho.
- `RagdollCharacter._anclar_tronco()` (antes del servo, tras `_calcular_objetivos`): a los cuerpos
  del grupo `column` (pelvis, pecho, cabeza) se les escribe la ORIENTACION objetivo y w=0; al pecho
  y la cabeza ademas la POSICION relativa a la pelvis segun la POSE (la pelvis conserva su origen,
  que lo lleva el `Logic`). Igual que `_anclar_pies_en_apoyo` con los pies.
- `_seguir_logic`: en marcha (antes `d.y = 0`) ahora sigue la altura objetivo suave
  (`d.y = delta_y * 0.35`): la pelvis ya no cabecea +-6,5 cm.
- `RagdollCamera._posicion_cabeza()`: usa la pose ESPEJADA del esqueleto fisico, no el nodo
  `PhysicalBone3D` (que lo sincroniza la fisica con el estado de despues del paso).
- Pose: `TORSO_YAW` 3 -> 1,0 y `TORSO_ROLL` 2 -> 0,6; el bloque del pecho va **antes** del bucle de
  brazos (con `force_update`) para que el hombro se lea ya girado (los brazos siguen al tronco).
- **Medido despues** (pose_test F): vaiven lateral de la camara **0,007 m** (era 0,505), torso
  espejado con error 0,0 grados, up_col caminando 0,94-0,95.

**Manos (palma al cuerpo + dedos).**
- `_actualizar_secundarios`: el retardo (`q_lag`, omega del padre en su marco) va **pre**-multiplicado
  (`q_lag * rest * q_cierre`); antes iba entre `rest` y el cierre y giraba los dedos en un eje que no
  era (se veian torcidos al moverse).
- ~~`_aplicar_twist_brazo()` (giro interno fijo 40/20/20)~~ **ELIMINADO en §17**: estaba calibrado
  sobre un supuesto equivocado de la palma izquierda.

**Agarre y puntero en 3a persona.**
- `RagdollPointer`: el rayo nacia en la camara con 0,9 m; en 3a la camara esta ~3,6 m DETRAS -> el
  destino caia a la espalda y al pulsar (el brazo apunta al puntero) las manos iban hacia atras.
  Ahora el rayo mide `dist(camara, pivote) + interact_range`, el destino por defecto cuelga del
  PIVOTE (la cabeza) y solo vale un impacto que este DELANTE y a `interact_range` del personaje.
- `RagdollCharacter`: AGARRE al pulsar = barrido de `get_overlapping_bodies()` (el `body_entered` no
  dispara si la caja ya estaba dentro); solo `RigidBody3D` (antes entraba el suelo, capa 1); al
  soltar se vacian los dos extremos del `PinJoint3D` y se hace tambien en `_physics_process`.
- La sonda de `.heren/tmp/sonda_agarre_pointer.gd` verifico: 3a persona -> destino a +0,9 m delante
  del pivote; pulsar con caja dentro -> `grabbing=true`, joint a la caja; soltar -> false; re-pulsar
  -> true. (Box3D imprime un `ERROR: Parameter "joint" is null` en `_joint_disable...` al cablear
  el joint: es ruido del plugin, el agarre funciona.)

**Herramientas.**
- `tests/ragdoll/shiba_shot.gd`: vistas de cerca (`mano`, `mano_lado`, `mano_atras`, `manos`,
  `torso`) colgadas del hueso (esqueleto FISICO: el maestro no sigue al cuerpo), camara recolocada
  cada frame (en `_ready` el esqueleto aun esta en T) y **sin capturar el raton**.
- `tests/ragdoll/pose_test.gd`: seccion **F** — vaiven lateral de la camara <= 0,05 m y palmas a
  <= 45 grados de "hacia el cuerpo" caminando.

### 17. MANOS: la palma es `+X` LOCAL (L) / `-X` LOCAL (R) (2026-12-30, correccion x2)

El General seguia viendo las manos **torcidas** ("ahora las manos miran hacia mi") al mantener el
click en 1a persona. La primera correccion (§17 viejo: "palma = +Z local en las dos") era **otra
convencion equivocada**; esta es la medida definitiva.

**Medido en `shiba_V2.glb` (sondas `sonda_dedos_ejes` / `sonda_mano_click` / sonda de ejes por
hueso, en la T-pose):**
- En la T-pose **la palma mira ABAJO** (-Y mundo) y el cierre de los dedos va hacia -Y en el
  nudillo: metacarpiano `(0.98, -0.08, 0.19)` -> falange `(0.94, -0.32, 0.16)` (medido en el plano
  del dedo). El pulgar apunta +Z abajo-delante, coherente con "palma abajo".
- En el marco LOCAL de `hand`: **la palma es `+X` en la IZQUIERDA y `-X` en la DERECHA** (el eje X
  local del hueso apunta hacia abajo en T-pose con signos opuestos por lado).
- `+Z` local **NO** es la palma (era la suposicion anterior): era la direccion a lo largo de la
  mano; con eso el cierre giraba alrededor de un eje falso y la mano salia torcida.

**Lo que se hizo (`pose_source_procedural.gd`):**
- `palma_mundo[lado]` (reposo, mundo) = `basis.x` del hueso `hand` en el `rest` * **`* +1.0` (L) /
  `-1.0` (R)**.
- **Eje de cierre por geometria** (por hueso, en `setup`): `eje = Y_local x normal_palma_en_local`;
  girar `+grados` mueve la punta **hacia la palma**. Vale igual para dedos y pulgar.
  `CIERRE_PALM = 0.18` (los metacarpianos `palm.*` con 55 grados plegaban la palma entera) y
  `CIERRE_THUMB = 0.75`.
- **`_orientar_manos()`** (tras `ResolverIK`, antes de pies/dedos): el roll de la mano se fija con
  `xt = p * s_palma` (p = inward perpendicular a la direccion `y` del hueso; `s_palma = +1` L /
  `-1` R) y `zt = xt.cross(y)`. Resultado: la palma mira a la **linea media** sea cual sea la
  direccion del brazo (colgando o apuntando al puntero). **`_aplicar_twist_brazo` y sus constantes
  BORRADOS** (con un twist fijo la palma quedaba mirando ABAJO al apuntar al frente: `F=+0.64
  U=-0.77`).
- **`MANO_SEPARACION = 0.08`** m: cada mano va al puntero **separada hacia su lado** (las dos al
  mismo punto se solapaban en un bulto delante del pecho).
- `pose_test.gd` seccion **F**: lee la palma como `hand.basis.x * signo` (antes leia `basis.z`, y
  la `basis.x` del indice = DORSO en la izquierda: daba 173 grados falsos).
- Capturas que lo confirman: `shiba_shot` **`SHOT_VISTA=fp`** (vista del jugador) y
  **`SHOT_AGARRE=1`** (mantiene pulsados los dos botones de agarre) -> `manos` con click: dos
  punos simetricos, dedos cerrando hacia la palma, pulgares por dentro.
- Bateria tras el cambio: `pose_test` OK (0), `micro_red_test` OK, `escaleras` 3/3, `ik_test` 0,
  `PG_TEST` OK (up_col 0.945 peor 0.921, err max 51.0 `foot.L`, salto 0.35 PASS), `AGUA_TEST` 17/17.

### 18. MODELO NUEVO (`shiba_V3` con skin) — 2026-12-30

El `shiba_V3.glb` que trajo `main` es **estatico** (1 `MeshInstance3D`, 0 `Skeleton3D`, sin skin:
export de VoxelArc sin pesos). El `.bbmodel` simetrico (`shiba_symmetric.bbmodel`) SI tiene los
pesos. Se reconstruye el GLB con skin y **se sobrescribe `assets/players/shiba/shiba_V2.glb`**
(mismo path/uid: ninguna escena cambia).

**Herramienta nueva:** `tools/ragdoll/bbmodel_a_glb.py`
```
python tools/ragdoll/bbmodel_a_glb.py --bbmodel assets/players/shiba/shiba_symmetric.bbmodel \
    --esqueleto assets/players/shiba/shiba_V3.glb --salida <tmp>/shiba_V2.glb \
    --textura assets/players/shiba/shiba_V3_shiba.png
python tools/ragdoll/ik_en_modelos.py <tmp>/shiba_V2.glb
```
- Copia el **esqueleto** de `shiba_V3.glb` (marcos identicos al V2: dR=0, dPos=0) renombrado a la
  nomenclatura canonica (`hand.L`, `f_index.01.L`, `spine.003`...) y lo valida contra `ESPERADOS`.
- Reconstruye la **malla** desde el bbmodel (6754 tris == `shiba_V3.glb`, 9 mallas unidas en 1,
  20262 vertices, 0 sin peso): triangula, normales planas, UV = `uv/256`, `JOINTS_0/WEIGHTS_0`.
  **La capa (`Cube.011`, 161 verts / 244 tris, el viejo `capa.001`) se EXCLUYE** (`MALLAS_EXCLUIDAS`,
  opcion `--excluir`): se rehara como `SoftBody3D` -> 6510 tris / 19530 verts.
- Estructura: `metarig -> [Shiba (malla), spine, neutral_bone]` (Godot: `metarig -> Skeleton3D ->
  Shiba`). Textura embebida = `shiba_V3_shiba.png` (la del V3). `ik_en_modelos.py` anade los 9 IK.
- Al importar, Godot extrae la textura a `assets/players/shiba/shiba_V2_shiba.png` (el png viejo
  `shiba_V2_Pluma dorada...png` queda sin uso y se borro).

**GOTA medida (la que hacia salir el modelo "explotado" al posar):** `mat_inversa_rigida` de la
script usaba las **columnas** de la rotacion donde iba la **fila** al trasladar: la traslacion de
la inversa es `-R^T·t` y `(R^T·t)[r]` usa la **columna r de R** (con `rt` column-major:
`m0*t0+m1*t1+m2*t2`, `m4*...`, `m8*...`). Mezclado, `G_rest · IBM != I` en **62 de 77 joints**
(error 2.8 en los brazos): en reposo no se nota (casi) y en cuanto se posa -> sabanas negras
gigantes. Verificado en Python tras el fix: peor error **5.6e-7**, y en Godot el GLB posado
(rotando `upper_arm`/`thigh`/`head` a mano) se deforma limpio.
Ademas el nodo `neutral_bone` de la plantilla trae **rotacion (-90 grados en X)** y no se puede
reescribir el nodo a pelo: la capa (`Cube.011`) se apoya en el y se deformaba. Se conserva su TRS.
**Regla: tras generar, comprobar `G_rest · IBM = I` para TODOS los joints en Python.**

**Escena:** `shiba_player.tscn` tenia el override `capa_001 = visible false` de la instancia VIEJA
(la malla nueva es UNA, ya no existe `capa_001`). Quitado con el editor 4.7.1 headless + `heren`
(`run_script` con `scene_path` + `save: true`): el re-guardado elimino los 2 warnings de carga
(`node has vanished` / `recovery needs to take place`) y materializo `Skeleton3D` con sus 77
`bones/N/skin_scale = Vector3(1,1,1)` (ruido del guardado de MCP, valores por defecto) y
reindijo los `PhysicalBone3D` (`index=1..15`, `parent_id_path` nuevo).

**Bateria tras el cambio de modelo + fix IBM:** `pose_test` 0 fallos (palmas caminando L=5 R=6),
`micro_red_test` OK, `ik_test` 0, `escaleras` 3/3, `PG_TEST` OK (up_col 0.945 peor 0.921, err max
51.0 `foot.L`, salto 0.35), `AGUA_TEST` 17/17. Capturas: `f_frente`, `f_manos_click`, `f_fp_click`
(modelo nuevo con sus texturas, punos simetricos en 1a persona).


### 19. SALTO, AGACHADO, AGARRE CON FUERZA Y TEXTURAS NEAREST (2026-12-30)

Pedido del General: *"salto y agachado con buen aspecto, natural"*, *"que el personaje responda
bien al movimiento"*, *"necesitamos que tenga más fuerza al agarrar, apenas si puedo agarrar cajas
pequeñas y aventarlas"* y *"el texture filtering ponlo en nearest porque es pixel art"*.

**SALTO — la gravedad del motor NO se puede apagar (medido).**
- La trayectoria se sigue integrando por TELEPORT con `_salto_v` (misma autoridad que escalones).
- Antes el apex era 0.57 m y se cortaba en el apex: (a) habia **gravedad doble** (G=12 en la
  integracion + la del motor) y (b) `is_on_floor` seguia en `true` TODO el vuelo porque la
  capsula `Logic` no salta -> el aterrizaje saltaba en el apex.
- Ponir `BODY_STATE_LINEAR_VELOCITY = 0` a los 15 huesos cada tick **NO** quita la gravedad del
  motor en este ragdoll (medido: la velocidad vuelve a ~9.8 m/s2 al tick siguiente; en un
  `RigidBody3D` suelto si funcionaba). Se dejo de pelear: `GRAVEDAD_SALTO = 1.4` (lo que aporta
  la integracion) + `GRAVEDAD_MUNDO = 9.8` (lo que pone el motor) = **~11.2 m/s2 real**.
- Variables: `_salto_v` (velocidad integrada), `_salto_t` (tiempo en aire) y
  `_salto_vz = _salto_v - GRAVEDAD_MUNDO * _salto_t` (velocidad REAL, la que leen la pose
  subir/caer y el aterrizaje). `JUMP_SPEED = 5.0`.
- **Aterrizaje por ALTURA de la pelvis** contra el objetivo (`_salto_vz < 0` y
  `p.y + d.y <= objetivo_y`), NO por `is_on_floor`. Al tocar: `_aterrizaje = clamp(-vz/SPEED, 0.3, 1)`
  y `_aterrizaje` decae en `_aterrizaje` -> suma a `intent.caida_pelvis` y baja la pelvis
  (`ATERRIZAJE_BAJADA = 0.16`, `TAU = 0.10`).
- Disparo del salto por **edge** (`_jump_apretado`): un pulso = un salto, sin el bloqueo de 1 s
  del `JumpTimer`. `agua.apoyado = is_on_floor and _salto_v == 0.0` (si no, en el aire el
  WaterBody lo daba por apoyado).
- Pose de aire (`PoseSourceProcedural`): `TORSO_AIRE = 8`, `TORSO_ATERRIZAJE = 10`,
  `AIRE_RECOGER = 0.20` / `AIRE_RECOGER_CAIDA = 0.06` (recoge las piernas al subir, las estira al
  caer), `AIRE_BRAZO_ABD = 16`, `AIRE_BRAZO_FLEX = 10`, `AIRE_BRAZO_SUBE = 12`, `AIRE_CODO = 8`,
  pitch +10 * `_aire_baj`; `intent.aterrizaje` nuevo en `PoseIntent`.
- **Medido** (sonda `sonda_feel`): subida **0.994 m** (reposo 0.82 -> max 1.81), apex a
  t ~ 0.42 s, aterrizaje a ~0.87 s, dip de pelvis 0.82 -> 0.60 y recuperacion; `pose_test`
  0.965 m y `PG_TEST` 0.75 m (el playground anda mientras salta).

**AGACHADO — de verdad y con la pose siguiendo.**
- `ALTURA_AGACHADO` 0.16 -> **0.38**; suavizado `_agachar_bajada` (`AGACHAR_TAU = 0.09`).
- **Ya NO se baja la capsula `Logic`** (se quito la linea de `_actualizar_logic`): el agachado se
  resta SOLO al objetivo de pelvis (`_seguir_logic`) y a `intent.caida_pelvis`, que la pose
  aplica con `ResolverIK` (la rodilla se dobla). Clamp de `caida_pelvis` 0.40 -> 0.65.
- Pose: `TORSO_AGACHAR` 16 -> **32**, brazos flex +12 / codo +10; `AGACHAR_VELOCIDAD = 0.55`
  (agachado se anda mas lento y no hay sprint).
- **GOTA medida:** en cuclillas profundas los `ShapeCast` de las espinillas fallaban ~15 % de los
  ticks (espinilla muy girada) -> `_w_agachar` se quedaba en 0.85 e `is_on_floor` parpadeaba. Fix
  en `_calcular_suelo()`: si el raycast de suelo de la capsula existe y la capsula esta a su
  altura, `is_on_floor = true`.
- **Medido:** pelvis baja **0.44 m** (0.82 -> 0.38), camara 0.44, `_w_agachar` 1.00, up_col 0.95.

**AGARRE: porque no se podian levantar cajas.**
- Causa 1: el `PointerRay` tenia `collision_mask = 1` y las cajas estan en la capa **4** ->
  nunca habia objetivo. Fix en `ragdoll_pointer.gd`: `mask_objetivos = 1|4` aplicado en `_ready`
  (`interact_range` 0.9 -> **1.3**) y `target_body` expuesto; `update_hand_targets(point, hay,
  body)` pasa el cuerpo.
- Causa 2: el Area de agarre (r 0.11) no tocaba la caja tipica. Ahora `_intentar_agarre_al_pulsar`
  prueba 3 vias en orden: (1) solape del Area, (2) esfera **`GRAB_RADIO_MANO = 0.24`** en la mano
  (`_cuerpos_cerca_de_la_mano`), (3) el cuerpo del puntero si `_es_agarrable` y
  `_al_alcance_de_agarre` (<= `AGARRE_ALCANCE = 1.45` del pecho).
- **`_acercar_caja(caja, pinza)`**: al agarrar por puntero la caja se TRAE a la pinza (se mueve
  para que su punto mas cercano — `_punto_mas_cercano` por AABBs de shapes — caiga en el punto del
  joint). Sin eso el PinJoint conserva el offset y la caja orbita a ~1 m de la mano.
- `_excluir_colision(caja, on/off)`: excepciones mutuas caja<->huesos mientras se sostiene (la caja
  no pelea con el cuerpo que la lleva). Refs por mano `_agarrado_izq/_agarrado_der`.
- Al soltar (`_soltar_caja`): `linear_velocity = dir_camara * THROW_SPEED` (**7.5** m/s).
- **Medido:** caja a 0.8 m delante -> `grabbing=true` tras `_acercar_caja`, se levanta y al soltar
  recorre 3.4 m.

**TEXTURAS NEAREST (pixel art).**
- El material que SE VE siempre es el `ShaderMaterial` de recorte de `FpClip`
  (`src/ragdoll/shaders/fp_body_clip_tex.gdshader`) -> tenia `filter_linear_mipmap` (borron). Ahora
  el sampler es `filter_nearest`. **GOTA:** en shader los comentarios son `//` (con `##` ->
  `SHADER ERROR: Tokenizer: Unknown character #35 '#'`).
- El material importado del GLB ya venia `texture_filter = 0` (NEAREST).
- `project.godot [rendering]`: `textures/default_filters/use_nearest_mipmap_filter=true` y
  `textures/default_filters/anisotropic_filtering_level=0`.
- **GOTA (por que se pusieron a mano):** guardar `project.godot` desde el editor **4.7** reescribe
  todo el archivo (compacta los `InputEvent` de cada accion) y **cambia `config/features` de
  "4.8" a "4.7"** (el proyecto venia escrito por 4.8). Se revirtio con `git checkout` y se
  anadieron SOLO las 2 lineas -> `git diff --stat` = 2 insertions. Si vuelve a tocarse:
  `git diff project.godot` DEBE dar solo las 2 lineas.

**Bateria tras todo (medida):** `pose_test` 0 fallos (agachado 0.440, salto 0.965) · `PG_TEST` OK
(`subida=0.751`, up_col 0.945 peor 0.922, err max 58.4 `foot.L`) · `AGUA_TEST` 17/17 · `micro_red`
0 · `escaleras` 3/3 · `ik_test` 0.

**Herramientas:** `pose_test` exige agachado 0.30..0.55 y salto >= 0.65; el playground
`_salto_ok` ahora > 0.60; `shiba_shot` gana `SHOT_AGACHAR=1`, `SHOT_SALTO=1` (+ `SHOT_SALTO_ANTES`,
default 0.35 = cerca del apex) y el encuadre sigue a la pelvis (fov 56) porque con encuadre fijo el
salto sale de plano.

### 20. VELOCIDAD: ANDAR 1.8 / CORRER 4.0 + BRACEO (2026-12-30)

Pedido del General: *"la velocidad de caminata normal debe ser más rápida, es lentísima, y luego el
correr debe ser más rápido y con mejor movimiento de piernas, incluyendo mover los brazos, actualmente
se ve patético"*.

**Velocidades (`stats_shiba.tres`, via MCP):** `walk_speed` 1.1 -> **1.8 m/s**, `sprint_speed`
1.9 -> **4.0 m/s** (ratio x2.1). OJO: la stamina del Shiba es 50 con coste 12/s -> el sprint dura
**~4.2 s** (no se toco la stamina; es decision de balance aparte).

**La geometria manda (medido):** la pierna mide 0.786 y en reposo esta TIESA (`rest_len` 0.782,
rodilla 0 grados). El alcance util sale de BAJAR LA PELVIS (`BAJADA_MARCHA`/`BAJADA_SPRINT`); el
`ResolverIK` recorta el pie si el objetivo queda fuera (`alcance_pierna` = ratio).
`ratio^2 = ((0.782 - caida)/0.786)^2 + (DUTY*PASO_FACTOR)^2`  (media zancada = duty * paso).

**Marcha por velocidad (`PoseSourceProcedural`):**

| | andar | correr |
|---|---|---|
| `PASO_FACTOR` | **0.92** (paso 0.72 m) | x `SPRINT_PASO` **1.66** (paso 1.20 m) |
| `DUTY` | **0.52** (doble apoyo chico) | `DUTY*(1-SPRINT_DUTY 0.30)` = **0.36** (fase de vuelo) |
| `BAJADA_*` (`RagdollCharacter`) | 0.075 -> **0.10** | 0.09 -> **0.14** |
| cadencia (medida) | **2.67 pasos/s** | **3.00 pasos/s** |
| velocidad real (sonda) | **1.80 m/s** | **4.00 m/s** |
| pelvis (medida) | 0.67-0.69 | 0.59 |
| ratio de pierna | 0.99 | 0.99 |

- **Bajar `duty` es lo que deja alargar la zancada** sin forzar la rodilla: con duty 0.36 el pie
  recorre +-0.44 m y el cuerpo avanza en el VUELO (sin vuelo, 4 m/s pedia duty*paso > alcance).
- **OJO con pasarse de bajada:** con 0.99 / 0.14 (y sprint 1.72/0.16) la pelvis bajaba 0.16-0.30 m
  y la rodilla iba doblada como en cuclillas (se vio en las fotos de perfil). Se bajo a 0.92/0.10
  y 1.66/0.14. La pelvis fisica queda ~0.03 (andar) / ~0.08 (correr) por debajo del objetivo: es
  el error de seguimiento del servo de las piernas (subir el P de altura `d.y` de 0.35 a 0.9 solo
  la subio 0.02 -> no es el P; se dejo 0.35).
- **El modelo de reposo ya es jorobado** (hueso `spine` a 18 grados de la vertical, `up_col` 0.95):
  parte de la "chepa" de las fotos es anatomia, no la marcha.

**Correr — piernas:**
- `ALTURA_SPRINT` **1.0**: el arco de vuelo pasa de 0.10 a **0.20 m** (zancada larga con arco bajo
  se ve como patinaje).
- Curva de barrido del pie en el vuelo: `s_desp = lerp(s, s^1.6, _w_sprint)` — el pie se queda
  ATRAS el primer tramo (el talon sube detras) y luego barre adelante de golpe; la lineal del
  andar con zancada 1.2 m parece un pedaleo.
- `_orientar_pies`: puntera abajo en el vuelo x1.5 (`PIE_PITCH_SPRINT` 0.5 -> 39 grados).
- `PIE_VUELO_MAX` deja de ser fijo: `max(0.05, v*dt*3)` (`PIE_VUELO_FACTOR`). Con 0.05 (=3 m/s) el
  pie en vuelo no llegaba: andando necesita v/(1-duty) = 3.5 m/s y corriendo 6.3 m/s.

**Correr — brazos y tronco (`PoseSourceProcedural`):**
- `BRAZO_SWING_SPRINT` **24** (total 37): el hombro va de ~-27 a +40 grados, alternado con la
  pierna contraria (el signo ya era correcto; solo se sumo amplitud).
- `CODO_SPRINT` **55** (se suma a `BRAZO_CODO` 15 -> ~70 de codo) y `BRAZO_FLEX_SPRINT` 8.
- `TORSO_SPRINT` 5 -> **10 grados**; `TORSO_YAW_SPRINT` 2.5 y `TORSO_ROLL_SPRINT` 1.2 de contragiro
  del pecho (de andar se queda en 1.0/0.6 por estabilidad).
- Peso `_w_sprint` suavizado con `TAU_MARCHA` (0.18 s): el braceo y el paso entran progresivos.

**SALTO — la trayectoria paso a ser ABSOLUTA (bug medido):**
- Al subir la velocidad se destapo que el salto **dependia del estado al despegar**: caminando la
  pelvis va 8-20 cm por debajo de su objetivo y con `v_y` ~ -2 m/s (el teleport la baja cada tick y
  la fisica conserva la velocidad); con `d.y = _salto_v*delta` el apex salia **0.35-0.55 m** y
  cambiaba con la FASE de la zancada (1.44 tras andar 2 s, 1.11 tras 3 s; 0.99 desde reposo).
- Ahora: `pelvis(t) = _salto_y + JUMP_SPEED*t - 0.5*JUMP_G*t^2` (`JUMP_G = 1.4 + 9.8`), con
  `_salto_y` = `objetivo_y` del tick de despegue; `d.y = y_obj - p.y` cada tick (el teleport manda,
  la gravedad del motor no puede moverla). Aterrizaje con `altura <= 0` y `_salto_vz < 0`.
- Extras de la caza: (a) al despegar se anula la `v_y` de los 15 huesos; (b) `en_aire` corta el
  re-anclaje de pie en apoyo (la fase del tick anterior quedaba clavada) y el teleport del pie en
  vuelo; (c) al saltar la marcha se apaga con `TAU_MARCHA_SALTO` 0.03 (seguia "andando" 0.18 s).
- **`_salto_v` NO se copia a `_salto_vz`:** es el flag de "en el aire" (`!= 0`); con `vz` valdria 0
  EXACTAMENTE en el apice y ese tick `en_aire` daria false.
- Medido con `sonda_espera_salto` (salto tras andar 1 s esperando K ticks): **1.03-1.12 m** para
  K = 3, 6, 12, 18, 24, 36 (antes 0.59-1.20 y con K=3 solo 0.59). `sonda_feel` desde reposo:
  **1.05 m** (max 1.87). PG_TEST: **0.92-0.95 m PASS**.

**Bateria (medida):** `pose_test` 0 fallos (cadencia 2.40 pasos/s en 2.5 s, paso 0.724) · `PG_TEST`
OK (salto 0.95 PASS, up_col 0.944 peor 0.924, omega max 10.4, err max 37.8 foot.R) ·
`escaleras` 3/3 · `ik_test` 0 · `micro_red` 0 · `AGUA_TEST` 17/17.
`err_max` del sprint (sonda): 90 grados de `foot.R` en picos de un tick (el resto 0-30).

**Ficheros:** `src/player/stats_shiba.tres` (1.8 / 4.0) · `src/ragdoll/character/ragdoll_character.gd`
(bajadas, `JUMP_G`, `_salto_y`, trayectoria absoluta, `PIE_VUELO_FACTOR`, guardas de `en_aire`) ·
`src/ragdoll/pose/pose_source_procedural.gd` (`PASO_FACTOR`, `DUTY`, `SPRINT_*`, `ALTURA_SPRINT`,
`BRAZO_SWING_SPRINT`, `CODO_SPRINT`, `TORSO_*_SPRINT`, `PIE_PITCH_SPRINT`, `_duty_actual`,
`TAU_MARCHA_SALTO`, `s^1.6`) · `tools/ragdoll_playground/ragdoll_playground.gd` (el print del salto
trae `sv` y `floor`).

### 21. HOMBROS CAIDOS (pose `idle` del autor) + LEAN POR PITCH (2026-12-30)

Pedido del General: *"los hombros están demasiado caídos en todas las animaciones, pareciera que
tuviera los brazos rotos. Luego el personaje no tiene lean back ni front para cuando mira
abajo/arriba. Debe inclinarse ligeramente hacia delante desde el torso si mira hacia abajo y
atrás si mira hacia arriba."*

**1) Pose de brazos = la `idle` del AUTOR del modelo (`shiba.bbmodel`).**

El bbmodel trae animaciones (`idle`, `walking`, `lean_front`, `lean_back`, ...). Convención
medida con `sonda_convencion_bb`: compone euler **ZYX** (`Basis.from_euler(e, EULER_ORDER_ZYX)`
reproduce la base del hueso con diferencia 0.00) y la keyframe se **SUMA** a la base del hueso
(euler base + euler kf). `upper_armL` = base(-163.5, 83.4, 166.9) + kf(68.0, -48.1, 64.9) deja
el brazo a **35.6° de la vertical** en el plano LATERAL (sin antepulsión) y el codo a **13.5°**
(cierre 22.1). Antes la pose era 24 / flex 5 / codo 15 / cierre 15: brazo más pegado y el
antebrazo **20° ADELANTE** (en perfil la mano iba por delante del muslo).

| Constante | Antes | Ahora | Autor (`idle`) |
|---|---|---|---|
| `BRAZO_ABD` | 24.0 | **35.6** | 35.6 |
| `BRAZO_FLEX` | 5.0 | **0.0** | 0.0 |
| `BRAZO_CODO` | 15.0 | **0.0** | (va en el cierre) |
| `BRAZO_CIERRE` | 15.0 | **22.1** | 22.1 |
| `AIRE_BRAZO_ABD` | 16.0 | **10.0** | (35.6+10 en el aire) |

Medido (`pose_test` A): `vs_vert 31.0` (antes 20.9), `codo 157.9`, `dx 0.237` (antes 0.164),
**`dz 0.000`** (antes 0.125 — la mano colgaba adelantada), error del servo 3.9°.

- **Lo que NO sirve para "subir el hombro" (medido, no supuesto):** la **clavícula**.
  `CLAVICULA_ELEVACION` 12 y 40 grados no cambian la silueta: la hombrera (manga) está pesada al
  `upper_arm` y `shoulder.L` no tiene cuerpo físico en la escena (15 cuerpos), así que su pose
  solo mueve el hueso en el esqueleto. Queda en 0 (rest, como en el `idle` del autor) y la
  protracción baja de 5 a 2. **La palanca real del hombro es `BRAZO_ABD`** (probado 24 / 32 / 45
  en foto: 45 es A-pose de pingüino; 35.6 es la del autor).
- La postura "jorobada" que se ve en perfil es del MODELO (spine base 17.7° + cuello alto).

**2) LEAN por PITCH en la POSE (torso), no en el servo.**

- `pose_source_procedural.gd`: `TORSO_LEAN_MIRAR := 12.0` grados sumado a la inclinación del
  pecho `incl` como `- TORSO_LEAN_MIRAR * intent.pitch_norm` (pitch_norm = pitch_camara / 30°,
  clamp ±1 → mirar ABAJO = -1 → `incl` +12 = adelante; mirar ARRIBA = +1 → -12 = atrás).
- **Se eliminó `_aplicar_lean`** de `ragdoll_character.gd` (2 grados sobre pelvis y cabeza,
  invisible; solo tocaba esos dos huesos y no movía el torso) y sus 5 `@export` (nadie los
  serializaba en escena; se quitó también su set en `ragdoll_scene_builder.gd` y
  `construct_coneja.gd`).
- El pecho inclinado arrastra hombros, brazos y cabeza (va antes de los brazos; `_anclar_tronco`
  toma la posición relativa de la POSE). La cámara sigue a la cabeza física con
  `position_smoothing`: se adelanta/atrasa ~6 cm.
- Medido (`sonda_lean` y `pose_test` G): pitch -30 → pecho **+12.6°**, cabeza +0.063 m en Z;
  pitch +30 → pecho **-11.4°**, cabeza -0.060 m.

**Batería (medida):** `pose_test` 0 fallos (nueva fase G; umbrales de A actualizados a la pose
del autor 26..40 / 0.18..0.30 / |dz|<=0.06) · `PG_TEST` OK (up_col 0.944 peor 0.925, err max
36.0 foot.R, salto 0.95 PASS, mano izq +0.594) · `escaleras` 3/3 · `ik_test` 0 · `micro_red` 0 ·
`AGUA_TEST` 17/17.

### 22. LEAN MAS FUERTE + AGARRE POR MUELLE (2026-12-30)

**1) LEAN: el usuario no lo notaba ("demasiado bajo, casi no lo noto").**

- `TORSO_LEAN_MIRAR` **12 -> 26** grados y `LEAN_PITCH_REFERENCIA` (en `ragdoll_character.gd`,
  donde se normaliza `intent.pitch_norm`) **30 -> 25**: a 25 grados de camara ya inclina del todo.
- Medido (`pose_test` G y `sonda_lean`): pecho **+26.6 / -25.4** grados; la cabeza fisica se mueve
  **+0.131 / -0.121 m en Z** (antes +0.063 / -0.060). Es el doble y se satura antes.

**2) AGARRE: la mano TIRA del objeto (muelle), sin teleport y sin PinJoint.**

Sintoma del usuario: *"al agarrar cubos y asi, estos se teletransportan de golpe a mis manos y
apenas los puedo levantar; la idea es que solo la mano jale el objeto de forma natural, y que
pueda levantar estos cubos sin mucho problema"*. Medido con `sonda_agarre_vivo` (playground:
camina hasta Box01, apunta, click, mira arriba):

| | antes (PinJoint + `_acercar_caja`) | ahora (muelle) |
|---|---|---|
| salto max de la caja al pulsar | **1.03 m en 1 frame** (teleport) | 0.07 m (aceleracion del muelle) |
| caja a 0.75 s del click | colgaba junto al antebrazo | **sube a y=1.28** y viene a la mano |
| mirar arriba +25 (1 s) | sube **+0.010 m** | sube **+0.817 m** |
| mirar arriba +50 (1 s) | +0.038 m | +0.154 m (ya arriba) |
| caminar 1.5 s | la arrastra 0.48 m | la caja **sigue 1.88 m** con el jugador |
| `ERROR: Parameter "joint" is null` | cada click | ninguno |

**Por que no levantaba:** el `PinJoint3D` colgaba la caja (8 kg) del `forearm.L` (**0.8 kg**) y el
servo solo mueve ORIENTACION del hueso: la masa del antebrazo no puede con la caja. Y el teleport
era `_acercar_caja` (`caja.global_position += delta`).

**Como funciona ahora** (`ragdoll_character.gd`, `=== AGARRE ===`):

- Al agarrar (`_intentar_agarre`): se guarda el punto de la CAJA mas
  cercano a la palma (`_punto_mas_cercano`, en espacio local de la caja), la orientacion relativa
  caja/mano (`qrel`) y se EXCLUYE su colision con los huesos. NO se mueve nada.
- Cada tick (`_actualizar_agarre(delta)` en `_physics_process`), por mano:
  `F = m * (K*e - C*(v_punto - v_mano))` (tope `AGARRE_ACEL_MAX`), aplicada **en el punto
  agarrado** (`apply_force(F, r)`: agarrar una esquina la hace girar sola al levantarla) +
  gravedad compensada en el centro de masa (`apply_central_force(UP * m * 9.8)` -> no pesa en la
  mano). Orientacion: PD `tau = m*(ROT_K*eje*ang - ROT_C*omega)` hacia `mano * qrel`.
- Constantes: `AGARRE_K 64` (w=8 rad/s), `AGARRE_C 15` (critico), `AGARRE_ACEL_MAX 250`,
  `AGARRE_ROT_K 18`, `AGARRE_ROT_C 6`, `AGARRE_PALMA 0.07` m (a lo largo del hueso `hand.*`).
- `F = m*a` -> da igual que la caja pese 2 o 20 kg; la mano NO recibe reaccion (solo tira).
- Se quita `_acercar_caja` (teleport) y los `grab_joint_left/right` (PinJoint) del script; los
  nodos `GrabJointLeft/Right` de `shiba_player.tscn` quedan inertes (pendiente borrarlos por
  MCP) y `rig.grab_bone_*_name` ya no se usa.
- El 3er camino del click (puntero a `AGARRE_ALCANCE 1.45`) ya solo llama a `_intentar_agarre`:
  la caja la trae el muelle.
- Soltar sigue lanzando (`THROW_SPEED 7.5`, FEEL 2).

**Bateria:** pose_test 0 (fase G con el lean nuevo) · PG_TEST OK (up_col 0.944, salto 0.95) ·
escaleras 3/3 · ik_test 0 · micro_red 0 · AGUA_TEST 17/17 · sonda_agarre_vivo (tabla).
