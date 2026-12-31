# CLAUDE.md

Este archivo proporciona orientación a Claude Code (claude.ai/code) cuando trabaja con el código de este repositorio.

## Descripción del Proyecto

**Trypophobia** es un juego de terror survival cooperativo multijugador (hasta 8 jugadores) construido en Godot 4.4 con renderizado Forward Plus. El loop principal consiste en navegar entornos 3D, evitar enemigos que detectan sonidos y completar objetivos de extracción. Los scripts y la documentación están principalmente en español.

## Comandos de Desarrollo

Este es un proyecto de Godot 4.4. El desarrollo se realiza a través del Editor de Godot — no hay sistema de build por CLI. Operaciones comunes:

- **Ejecutar el juego:** Abrir `project.godot` en Godot 4.4+ y presionar F5 (inicia desde `main_menu.tscn`)
- **Exportar (Windows):** Proyecto → Exportar → Windows Desktop → genera en `../Lanzamientos/infdev/Tripofobia.exe`
- **Escena de entrada:** `res://main_menu.tscn`
- **Probar una escena concreta (scripts que tocan el mar):**
  `& "D:\Mis Juegos\Godot\Godot_v4.7.1-stable_win64_console.exe" --path "D:\Mis Juegos\Tripofobia\Repositorio" --quit-after 300 "res://maps/misiones/petrolera_c1/petrolera.tscn"`
  Sin la ruta de escena como argumento sale `main_menu.tscn` y **el shader nunca se compila**: el log se ve limpio y no prueba nada.

## 🌊 EL OCÉANO DE LA PETROLERA (2026-09-28)

**Shader:** `src/shaders/ocean_stylized.gdshader` · **Controlador:** `src/shaders/ocean.gd`
(`class_name Ocean`) · **Material:** `src/shaders/materials/ocean_stylized_mat.tres`
· Cableado en `maps/misiones/petrolera_c1/petrolera.tscn` → `Mar/MarLejano` + `Mar/Ocean`.

**Base:** "Absorption based stylized water" (godotshaders.com) + "screen space refraction shader"
(ambos CC0). `src/shaders/agua1.gdshader` es el original descargado y **lo usa NADIE** — se
conserva solo como referencia. No conectarlo.

**Decisiones (por qué NO es agua1 con otros nombres):**

| # | Decisión | Motivo |
|---|---|---|
| O1 | 3 olas de **Gerstner analíticas por pixel** | agua1 desplaza con textura de ruido tiling. Gerstner da silueta real y la normal no depende de la densidad de malla. |
| O2 | **Desplazamiento con LOD por distancia** | La malla es de 1800 m. Bajo niebla 0.002 a 500 m no se ve nada; la geometría de lejos es geometría desperdiciada. |
| O3 | **SIN SSR** | El cielo del mapa es un color plano (`background_mode=1`). El SSR de agua1 son ~100 iteraciones × 2 muestras para reflejar un color liso. Sustituido por Fresnel contra el color de niebla: mismo resultado, 1/200 del coste. |
| O4 | **SIN caústicas simplex** | `os2NoiseWithDerivatives` de agua1 ≈ 120 ALU × 2 octavas. Aquí 4 senos (~12 ALU) y solo en agua somera. |
| O5 | Absorción en **metros de mundo** | agua1 usa distancia lineal de cámara → el color del agua cambia por mover la cámara sin que cambie el mar. |
| O6 | `unshaded` + `fog_disabled` + niebla **a mano** | `unshaded` evita que la luz multiplique un color ya iluminado a mano. `fog_disabled` evita la **niebla doble** (la pantalla refraccionada ya viene con niebla) y que el horizonte no case con el cielo. `ocean.gd` inyecta color/densidad de niebla y sol cada frame leyendo el `WorldEnvironment` y la `DirectionalLight3D`. |
| O7 | Normal map en **espacio de mundo** (T=X, B=Z) | Evita depender de `TANGENT`/`BITANGENT` (que en Godot 4 llegan ya rotados). Sobre un plano horizontal es exacto. |
| O8 | `PlaneMesh` subdividido **192×192** | Venía con subdivide **0** (un quad de 1800 m): el vertex displacement no tenía dónde trabajar. 192 → quad de 9.4 m para un swell de 34 m. 74k tris. |

**Presupuesto:** 2 depth + 1 screen + 2 normal + 2 espuma = **7 muestras/píxel**, un solo pase,
sin render targets extra. `cast_shadow = OFF` (una ola con la normal inclinada proyectando
sombra sobre sí misma da Shadow acne en todo el horizonte).

### GOTA — `INV_PROJECTION_MATRIX` dentro de una función NO compila

`SHADER ERROR: Unknown identifier in expression: 'INV_PROJECTION_MATRIX'`. El nombre es
**correcto**; el problema es el **ámbito**: dentro del cuerpo de una función el parser no lo
resuelve. En el cuerpo de `vertex()`/`fragment()` sí. Por eso `outline.gdshader` y `agua1.gdshader`
**nunca** lo leen dentro de una función: siempre lo pasan como argumento.

**Regla:** `world_from_depth(uv, d, inv_proj, inv_view)` y `cam_distance(p, cam_pos)` reciben las
matrices desde el cuerpo de `vertex()`/`fragment()`. No "simplificar" pasando a leerlas dentro.

Ojo: Godot **corta en el primer error**, así que las líneas siguientes nunca se evalúan. Un solo
error de shader esconde todos los demás. Iterar de a uno.

### GOTA — `global uniform` inexistente rompe el shader SIN avisar en consola

Declarar `global uniform float tide_level` sin crearlo en *Configuración del Proyecto →
Shader Globals* hace que **el shader no parsee**, y el error sale en un **popup del editor**,
no en la consola. `RenderingServer.global_shader_parameter_set()` con un nombre inexistente
tampoco avisa: empuja un `ERROR` **por frame**.

**Por eso el shader usa SÓLO los 2 globals que ya existen** (`wind_intensity`, `wind_direction`,
declarados en `project.godot [shader_globals]`). `tide_level` y los `ripple_*` son **uniforms
normales del material**, empujados por `ocean.gd`. Menos elegante, cero sección de configuración
que se pueda desincronizar. `heren.project shader_global` solo los crea **en runtime**, no los
persiste en `project.godot` — no sirve para esto.

### GOTA — `ShaderMaterial` guardado sin `shader_parameter/*` sale NEGRO

Las claves `shader_parameter/x` **no son propiedades del `Resource`**. `heren.resource update`
responde `{"applied": [...]}` y **no escribe nada en el `.tres`**. Por eso `ocean.gd` inyecta las
texturas en `_bind_material()` en cada arranque, con defaults en `DEFAULT_NORMAL_MAP` /
`DEFAULT_FOAM_NOISE`. Es la red de seguridad, no adorno.

### Texturas
- `assets/env/textures/nature/agua1_nm.png` → `normal_map` (normal map real, `compress/normal_map=1`)
- `assets/env/textures/nature/agua1.png` → `foam_noise` (celular en escala de grises: la espuma
  rompe en celdas, lee como dibujada a mano y no como ruido)

### Estado
- ✅ Compila limpio: **0 errores, 0 warnings** en la run del mapa.
- ⏳ **Sin verificar visualmente.** No se ha visto el agua renderizada ni se ha medido FPS.
  `heren` no tiene tool de captura y `heren.scene create` **no persiste la `.tscn`** (pasa a
  `save_to` la escena que ya estaba abierta → contamina el mapa; limpiar con `node remove` +
  `scene save` y verificar el conteo de nodos).
- ⏳ `tide_starts_high` / `tide_period` sin afinar. `wind_intensity` global sigue a **0.0** en
  `project.godot` hasta que `Ocean._process` lo empuje; el shader tiene guarda anti-NaN para
  `wind_direction = (0,0,0)`.

### "LA MAREA" — efecto propuesto (pendiente de decisión)

`maps/misiones/petrolera_c1` tiene props llamados **`TOR-03_Arranque_de_marea_001..011`**: el
mapa YA TIENE la marea como elemento de guion, solo que sin mecánica. La idea es Promote
ese prop a sistema:

1. **La marea es el reloj de la misión.** `tide_level` ya está implementado y sube/baja el plano
   del agua. Con marea baja se alcanzan rutas que con marea alta están cortadas. Coste: **1 uniform**.
   En co-op el nivel lo decide el servidor (`apply_network_tide()`), va en el mismo paquete que
   el resto del estado.
2. **El agua es el radar de sonido.** El anillo `ripple_center`/`ripple_time`/`ripple_strength`
   ya está en el shader: se inyecta en la MISMA solución de olas, así que no cuesta un draw call
   ni una textura. `Ocean.emit_noise(pos, fuerza)` se llama desde `SoundArea`. Los enemigos ya
   persiguen esos `SoundArea` → **no se cablea nada nuevo**, solo se pone en la superficie lo que
   el juego ya sabe. El anillo además revienta la película de aceite (iridiscencia invertida).
3. **Película de aceite (thin-film).** Paleta coseno, ~12 ALU, ya en el shader. Es la identidad
   visual: una refinería flotando sobre su propio producto.

**Lo que NO se ha conectado:** `emit_noise()` no tiene llamador. Hay que engancharlo al sistema
`src/sounds/Sound.gd` + `src/enemy/Enemy.gd`.

## Arquitectura

### Singletons Autoload
- `src/autoload/NetworkingManager.gd` — Multijugador ENet (servidor en puerto 7777, descubrimiento UDP en 7778, máximo 8 jugadores). **Único autoload** (`project.godot [autoload]`; ruta actualizada por MCP en la limpieza 2026-10-09).
- ~~`GameSettings.gd`~~ — **ya no existe**: figuraba en esta doc como autoload pero nunca estuvo en `[autoload]` ni tenía una sola referencia; borrado como código muerto (2026-10-09).

### Sistema de Jugador
Dos personajes jugables, y los controladores viejos YA NO existen:
1. **`src/player/IzaPlayer.tscn` + `iza_player.gd`** — Iza: FPS completo, stamina (recursos CharacterStat — ver `README_MOVEMENT_SYSTEM.md`), agarrar/lanzar, nado.
   ⚠️ **SU RIG `assets/players/zorrillo/iza_rig.tscn` ESTÁ DESECHADO** (2026-10-09): sus 14 `PhysicalBone3D` con `joint_type=5` (Generic6DOF) hacen que Box3D escupa `Generic6DOFJoint3D is not supported` al cargar. Reemplazar por rig nuevo con `joint_type=2`. Detalles y restricciones: sección **🛑 RIG DE IZA DESECHADO** más abajo.
2. **`src/ragdoll/`** — **la librería del ragdoll** (doble skeleton, FP, IK de brazos, nado). Ver §📚 RAGDOLL.

### 📚 RAGDOLL — biblioteca, rig y trampas

> **DOCUMENTO NORMATIVO: [`meta/docs/Sistema_Animacion_Ragdoll.md`](meta/docs/Sistema_Animacion_Ragdoll.md)**
> (arquitectura, el PD y sus números, y las 17 trampas medidas de Godot/Box3D).
> Índice de la librería: [`src/ragdoll/README.md`](src/ragdoll/README.md).

**Antes de tocar el ragdoll, LÉETE ese documento.** Todo lo que costó horas
está ahí con su medida. Lo que más se olvida:

- **El joint de un `PhysicalBone3D` se crea en `_ready()`** contra el cuerpo del
  PADRE: si al entrar el padre no está en el árbol, el joint **NUNCA** se crea
  (medido: la columna se abría 0,8 m; hay que crear los cuerpos **en runtime
  dentro del simulador**, padre antes que hijo, todo configurado antes de
  `add_child`).
- **`AnimationTree.active` no se serializa** → al cargar la escena el árbol
  nace apagado y la animación no llega.
- **El PD aplica TORQUE, no velocidad angular** (si no, el ragdoll sale
  disparado: la pelvis iba de 0,46 m a 13,6 m en 5 s).
- **El error de orientación va en axis-angle, no en euler** (con euler los
  brazos se quedaban a 116° del clip).
- **Masa = volumen** (la suma es el peso real); lo que un hueso **soporta**
  es ganancia del PD (`pd_gain`). Meter la carga en la masa → 216 kg (medido).
- `get_bone_global_pose()` es **relativa al esqueleto, NO al mundo**: el PD
  trabaja en MUNDO y el espejo convierte a relativa del esqueleto físico.

**Poner un rig nuevo NO es escribir código:** el `RigForge` mide el modelo,
encuentra los huesos puente, deduce colliders, masas e IK, y genera el rig y
la escena:

```bash
godot --headless --path <proj> -s res://tools/ragdoll_forge/forge.gd -- \
  --model=res://assets/players/shiba/shiba_V2.glb --body=spine --head=head \
  --hands=hand.L,hand.R --feet=foot.L,foot.R --extra=spine.003,spine.005 \
  --mass=50 --name=Shiba --rig=... --scene=...
```

**Diagnóstico:** `tools/body_debugger` (tabla por hueso físico vs animado con la
columna `rest` que clasifica el bug). NO escribir sondas a mano.

Borrados el 2026-10-09 por tener **0 referencias** (medido en escenas, scripts ni uid): `src/player/characterbody_jugador.gd`, `src/interactibles/player.gd`, `pause_screen.gd`, `src/ui/ui_barraVida.gd` y `src/import/luces_fotometricas.gd`.

### IA de Enemigos
`src/enemy/Enemy.gd` (extiende `CharacterBody3D`) usa `NavigationAgent3D` para pathfinding. Los enemigos navegan hacia objetos `SoundArea` (`src/sounds/Sound.gd`, extiende `Area3D`) — esta es la mecánica central de sigilo. Velocidad: 2 m/s.

### Organización de Escenas
- `main_menu.tscn` — Punto de entrada con efectos shader de horror y explorador de servidores (la UI está; **falta `src/menu/ServerBrowser.gd`**, nunca existió en el repo — ver Pendientes)
- `maps/lobbyv2.tscn` — Lobby actual (SM-13 + ragdoll) · `maps/lobby.tscn` — lobby antiguo (el menú aún apunta a este)
- `maps/misiones/c1/c1.tscn` — Misión 1 · `maps/misiones/isla_c2/isla_jugable.tscn` — Isla (segundo nivel) · `maps/misiones/petrolera_c1/petrolera_jugable.tscn` — wrapper jugable de la Petrolera (mapa + Iza + linterna + spawns)
- `src/water/demo/demo_agua.tscn` — demo/prueba del sistema de agua
- `tests/escenas/` — escenas de prueba sueltas (`prueba_assets`, `prueba_shader_orn01/03`)
- **NO existe `src/world/World.tscn`**: era una referencia vieja de esta doc; el "mundo" hoy son los mapas.

### Addons
- **`addons/godot-box3d/`** — **Physics engine ACTIVO** (Box3D v2 parchado: M2 + M3). Build custom en `addons/godot-box3d/bin/`.
- **`addons/godot-jolt/`** — Jolt Physics. Referencia / fallback (built-in Godot 4.4+).
- **`addons/roommate/`** — Constructor de niveles 3D procedural (reglas basadas en estilos, genera mesh + colisión en un clic)
- **`addons/csg_toolkit/`** — Herramientas CSG para diseño de niveles

### Shaders y Efectos Visuales
Post-proceso de horror (viñeta, estática, scan lines, glitch) en `src/shaders/` y `assets/shaders/`. El fondo interactivo del menú usa `src/menu/MouseTracker.gd` con shader de paralaje. Globales de viento (`wind_intensity`, `wind_direction`) en project settings.

### Acciones de Input (project.godot)
`WASD`/flechas: moverse · `Espacio`: saltar · `Ctrl`: agacharse · `Shift`: sprint · `E`: interactuar/lanzar · `Ratón`: mirar · `Escape`: menú/soltar ratón

## Documentación Clave (en `docs/`)
- **NUEVO (2026-12-29) — [`docs/README.md`](docs/README.md)**: índice técnico.
  - `docs/arquitectura.md` — mapa de sistemas, flujo del jugador, convenciones y comandos de prueba.
  - `docs/ragdoll/README.md` — índice del ragdoll (estado actual + reglas duras).
  - `docs/ragdoll/ik_en_modelos.md` — 🟡 **ESTÁNDAR OBLIGATORIO de IK en los modelos**: `IK_Foot/IK_Knee/IK_Hand/IK_Elbow` (.L/.R), no deformantes; glTF no exporta constraints → solver propio (`ResolverIK`).
  - `docs/ragdoll/animacion_procedural.md` — 🟡 **plan para eliminar los clips del jugador**: pose por código desde `PoseIntent` (capas, IK, fases P0→P5).
  - `docs/ragdoll/micro_red_bolsillo.md` — 🟡 micro-red `8→16→6` (parámetros procedurales según morfología) + reflejos opcionales; CPU, $0, sin ONNX.
- (los enlaces antiguos de esta lista a `docs/` no existían; el material real está en `meta/docs/` y `src/`)
- `Menu_System_Guide.md` — Arquitectura del menú, sistema de traducción, cómo agregar menús
- `Interactive_Background_System.md` — Efecto de paralaje/sacudida con MouseTracker
- `README_MOVEMENT_SYSTEM.md` — Sistema de stamina y recursos CharacterStat
- **`meta/docs/Isla_C2_Criticos.md`** — CRÍTICOS de la Isla (medido 2026-12-29): 12.596
  `MeshInstance3D` sin instanciar (MultiMesh/join), el `mar.tscn` nuevo a dos alturas (2.56 /
  1.226) y solapado sobre el terreno (el mapa está hecho para mar a −0.35), `PantanoAgua` a 4.19
  vs `PAN-03` a 1.56–1.96, rama `mar` muerta en `acabado_isla.gd`, e `isla.blend` desincronizado
  del `isla.gltf` (el gltf es la única fuente de verdad). Medido con `..\TallerBlender\scripts\espacial.py`.

---

## Física — Decisión, estado y plan (Box3D)

**Decisión final:** usar **Box3D con patches propios (Box3D v2)** como motor. Jolt = referencia.

> **📂 El código de Box3D ya NO vive en este repo** (limpieza 2026-10-09). Fuente
> parcheada, `patches/`, build script y PR upstream: **https://github.com/CerebroCanibalus/godot-box3d-engine**
> (README con posicionamiento, GPL-3.0, release `v1.0.0` con DLL de Windows x64).
> Aquí solo queda el addon runtime `addons/godot-box3d/` (`.gdextension` + DLL) y el
> benchmark in-game `tests/physics_benchmark/`. Rutas viejas `tools/box3d/...` de
> esta doc = `<repo-dedicado>/...`.

| Aspecto | Box3D v1 (medido) | **Box3D v2 + M2/M3** | Jolt (medido) |
|---|---|---|---|
| Throughput peak | OK al inicio | OK al inicio | OK al inicio |
| Resistencia bajo stress | colapsa a **7.6 FPS @60s** | **107 FPS @60s** | 89.6 FPS @60s |
| Ventana 60-100s | 7.6 FPS | **72-107 FPS** | 31-89 FPS |
| p99 latencia | 130ms | **31ms** | 67ms |
| Determinismo | ✓ | ✓ | ❌ |
| Joints disponibles | 3 (pin/hinge/slider) | igual | igual |

**Fix M2 (SUB_STEP_COUNT configurable):** `SUB_STEP_COUNT` estaba hardcoded en 4 (240
sub-pasos/s a 60 Hz). Ahora es `physics/box3d/sub_step_count` (default 1). Con M2, Box3D supera
a Jolt en toda la ventana 50-100s (a 80s: 72 vs 32 FPS). Cambio trivial en C++ (~30 líneas).
Patch listo para PR: `godot-box3d-engine/patches/M2-sub-step-count.patch`.

**Fix M3 (degenerate normal guard):** ver `## FIX M3`.

**Benchmark propio:** `tests/physics_benchmark/` (3000 cuerpos, blasts, tracker CSV).

### Issues pendientes

| # | Issue | Fix propuesto |
|---|---|---|
| M1 | Workers de Box3D compiten con el render thread (`std::thread` pool propio) | inyectar `b3TaskCallback` en el job system de Godot (C++, alto) |
| M3b | Métricas de solver incompletas | exponer `b3World_GetCounters()` + `b3World_GetProfile()` |
| M4 | Contact params read-only | buscar equivalente Box3D |
| Q1 | `worker_count` auto puede fallar | forzar valor en project settings |
| **H2/H2b/H2c** | **Joints rígidos (softness ignorado)** | **ver `## PENDIENTE - Box3D vs Jolt en joints` (SIGUIENTE)** |
| H1b | Sin ConeTwist/6DOF blandos | ídem H2 |
| H2e | Sin `b3World_Explode` | wrapper para explosiones/blast masivos |
| H3 | Sin SoftBody3D | sistema de springs (muy alto) |

**Limitaciones conocidas:** Area3D no detecta trimesh/heightmap; `collide_shape()` no reporta
penetration depth; friction combina `sqrt(a*b)` (no `min`); restitution `max(a,b)`.

### Gaps para Multiplayer (8 jugadores)

Box3D expone contact points/impulses y force integration (sirve para validación anti-cheat),
pero NO snapshot/replay determinista vía plugin. La red la provee Godot 4 vía
`MultiplayerSpawner`/`MultiplayerSynchronizer` (no el motor físico).

**Falta en el escenario de red (hoy no existe World.tscn; serán los mapas/lobby):** `MultiplayerSpawner`, `MultiplayerSynchronizer` en RigidBody3D,
`OS.has_feature("dedicated_server")`, predicción cliente, interpolación remota, validación
server-side, caps de bandwidth.

**Arquitectura recomendada:** server-authoritative con listen-server (host = player 1). El server
corre todo (física+lógica); los clientes predicen su movimiento y renderizan con interpolación
(~100ms). Ticks: 20-30 Hz para horror co-op lento, 60 Hz para combate intenso.

**Ventajas exclusivas de Box3D (si se arregla el multithread):** determinismo cross-platform,
reconciliación server/client con la misma sim, snapshot/replay (útil para reportes de bugs).

---

## FIX M3 — Box3D Defensive Normal Validator (2026-09-05)

**Contexto:** el plugin godot-box3d es NUESTRO motor (D11); es código nuestro, lo editamos a
necesidad. **Bug:** Box3D puede retornar normales `(0,0,0)` en casos edge (cast que empieza
dentro de un shape, formas degeneradas). `CharacterBody3D.move_and_slide()` → `slide()` requiere
un Vector3 normalizado → crash `ERROR: The normal Vector3 (0.0, 0.0, 0.0) must be normalized.`

**Fix aplicado** (código nuestro, no upstream patch).

**Archivo:** `godot-box3d-engine/godot-box3d-src/src/spaces/box3d_physics_direct_space_state_3d.cpp`

1. Helper `safe_normal(b3Vec3)` en namespace anónimo:
   ```cpp
   inline Vector3 safe_normal(const b3Vec3& p_raw) {
       const float len_sq = p_raw.x*p_raw.x + p_raw.y*p_raw.y + p_raw.z*p_raw.z;
       if (len_sq < 1e-6f) {
           return Vector3(0.0f, 1.0f, 0.0f);  // Vector3.UP fallback
       }
       const float inv_len = 1.0f / sqrtf(len_sq);
       return Vector3(p_raw.x*inv_len, p_raw.y*inv_len, p_raw.z*inv_len);
   }
   ```
2. Aplicado en 4 lugares: `cast_result_fcn()`, `_intersect_ray()`, `_rest_info()`, `test_body_motion()`.

**Archivo:** `godot-box3d-engine/godot-box3d-src/CMakeLists.txt` — flag MSVC `/Zc:forScope- /permissive-`.

**Build:** recompilado (cmake + MSVC + ninja). DLL en `addons/godot-box3d/bin/godot-box3d.dll`.
**Resultado:** ✅ no más crashes de normal `(0,0,0)`.

---

## Gotcha — orden de `_physics_process` padre/hijo (Fix M4)

Si el padre setea `input_dir` y el hijo lo resetea en su `_physics_process` (que corre DESPUES),
el input se pierde cada frame. Con teclado real no se nota (se relee), pero con input externo
(AI/tests) si. FIX: flag `_external_input` con early-return en `_read_input()`.

---

## Estado actual de motores de fisica

| Aspecto | Box3D v2 + M3 (nuestro) | Jolt (referencia) |
|---|---|---|
| Crashes por normal (0,0,0) | OK (fix M3) | N/A |
| Body se mueve con capsula simple | Si | Si |
| Body se mueve con humanoid.tscn | Si | Si |
| Procedural anim | Si | Si |
| Multithread solver | Estable | Single thread |
| Determinismo | Si | No |
| Ragdoll active (2026-09-10) | Articulado (fix doble-conversion + H2) | Articulado |

---

## Refs de investigacion

- **Jerarquia PhysicalBone3D:** `Skeleton3D -> PhysicalBoneSimulator3D -> PhysicalBone3D`. El
  simulador DEBE ser PADRE de los bones y `physical_bones_start_simulation()` se llama EN EL
  SIMULADOR (ver `## PIVOTE Y FIX - Active Ragdoll`).
- **cberry22 Active-Ragdoll** (spring Hooke sobre PhysicalBone3D): probado y DESCARTADO — el
  spring sobre huesos con joints es inestable (angvel 100+).
- **UE Locomotor** (foot-driven locomotion): los PIES mandan (targets por raycast al suelo,
  steps disparados por DISTANCIA) y el body se DERIVA de ellos; el body NO es empujado por los
  huesos. Referencia para el tuning del walk cycle (elimina foot-sliding sin importar la velocidad).
- **Multiplayer** (Gaffer On Games, Unity Netcode, MoCap Online): ver abajo.

### Hallazgo 4 — Arquitecturas de red (Glenn Fiedler, gafferongames.com)
| Arquitectura | Que viaja | Determinismo | Jugadores |
|---|---|---|---|
| Deterministic Lockstep | solo inputs | BIT-PERFECT obligatorio | 2-4 max |
| Snapshot Interpolation | estado (snapshots) | NO requerido | escala; estandar shooters |
| State Synchronization | estado comprimido | NO requerido | escala |

Para 8 jugadores co-op -> **Snapshot Interpolation**, NO lockstep. Box3D/Jolt NO decide la
animacion (decide la fisica del mundo). El determinismo de Box3D sirve para lockstep/prediccion,
NO es requisito para animar.

### Hallazgo 5 — PATRON LOGIC/VISUAL para ragdolls (Unity Netcode ECS)
DUAL: Ragdoll Logic (server/red) + Ragdoll Visual (cliente local).
- **Logic:** collider fisico simple (root/hips). UNICA entidad sincronizada por red.
- **Visual:** ragdoll completo (miembros + joints). FISICA LOCAL, solo en el cliente. NO
  sincroniza miembros; su root (Hips) es Kinematic y se ancla/interpola al Logic.
- "Exact replication of limb folding angles is rarely necessary for gameplay; synchronizing
  the general location via the Hips is sufficient for a convincing effect."
-> Nuestro CharacterBody3D = Logic (sincronizado); los PhysicalBone3D = Visual (locales).

### Hallazgo 6 — Ragdoll de MUERTE: local y cosmetico
El server sincroniza que el personaje murio + su posicion de muerte; desde ahi cada cliente
simula el ragdoll como quiera sin sincronizar (no tiene impacto en gameplay).

### Hallazgo 7 — Gang Beasts (caso extremo: la fisica ES el gameplay)
En Tripofobia la fisica central son OBJETOS (agarrables/empujables) + movimiento, NO pelear con
ragdolls. El "look marioneta" es cosmetico. Por eso el patron Logic/Visual nos sirve.

### Decisiones (2026-09-10)
- **D13:** Los PhysicalBone3D son Ragdoll VISUAL LOCAL. NO se sincronizan por red.
- **D14:** El CharacterBody3D es el Ragdoll LOGIC (autoridad + sincronizado).
- **D15:** La animacion vive como funcion PURA del estado (pos, vel, state, walk_phase,
  aim_pitch) para que replique sin enviar huesos.
- **D16:** Ragdoll de muerte = local/cosmetico.
- **D17:** La fisica de huesos NO es requisito para la animacion; es condimento visual.

**Que viaja por red:** pos, vel, state_index, speed(0-1), aim_pitch (~10-20 bytes/jugador).
NO huesos. `pose = f(estado_replicado, tiempo_local)` — funcion PURA en cada cliente.

---

## ESTÁNDAR DE ANIMACIONES (2026-09-10)

**`meta/docs/Estandar_Animaciones.md`** — v2, reescrito sobre MEDICIONES del GLB (la v1
inventaba 22 clips; el motor hace mucho de eso solo). Reglas duras nacidas de bugs MEDIDOS:

**BASES REALES (medidas):** 5 clips, **30 fps**, mismas 11 tracks en todas.
`Walk` 0.833 s **22 keys (la única animación real)** · `idle` **1 key (pose)** ·
`grab_lower/middle/upper` **1 key cada una (poses que se mezclan por el pitch)** =
el "lean" que existe hoy.

**Los 9 huesos SIN track en NINGÚN clip** (viven en reposo = T-pose):
`LShoulder, LArm2, LArm2.001, RShoulder, RArm2, RArm2.001, Neck, Head, Head.001`

- **R1 — Todos los huesos, en todos los clips.** Un hueso sin track queda en reposo y el
  ragdoll pelea por alcanzar una T-pose. **Bug medido:** los brazos se van a los costados por
  estos 9 tracks. **El fix es agregar 9 tracks constantes a los 5 clips — no clips nuevos.**
- **R2 — Cabeza y torso superior QUIETOS en FP.** La cámara vive en la cabeza (el clip `Grab`
  pliega el torso → "la vista se va adelante").
- R3 cero root motion · R4 el loop cierra (frame 1 == último) · R5 brazos con recorrido para
  el IK · R6 nada de `scale` · R7 30 fps.

**Principio:** si el motor lo hace solo (física del ragdoll, IK, código), **NO se anima**.
Quedan descartados: caer, aterrizar, daño, morir, agacharse, empujar, lanzar, usar,
transformar, wall-jump.

**Decisión operativa (2026-09-10):** en FP **no** se reproduce `Grab`; el agarre lo hace
**solo el IK**. Los brazos **sin click = idle** (el IK no escribe pose, `influence=0`);
**con click = se estiran** hacia el puntero, haya o no impacto. El `influence` se interpola
(`ik_influence_fade_speed`) para que soltar no dé un tirón.

---

## TOOL — body_debugger (diagnostico de rigs) (2026-09-10)

**`tools/body_debugger/`** — debugger de cuerpo completo, **agnostico al rig y multimodelo**.
Existe porque diagnosticar el ragdoll "a ojo" produjo DOS conclusiones falsas seguidas.

- Descubre **todos** los `Skeleton3D` bajo `target` (auto_find si queda null) y los compara
  **por NOMBRE de hueso**. Cero nombres hardcodeados: todo sale de `get_bone_name(i)`.
- Tabla en vivo con 5 columnas: `hueso` (con su **indice**: `2:LArm1`) · inclinacion vs
  vertical de A · la de B · **delta** (desacuerdo A/B del mismo hueso) · **rest** (el mismo
  delta en REPOSO).
- **`rest` es la columna que clasifica el bug**: `rest != 0` = los rigs tienen ejes distintos
  (el PD pelea un offset constante); `rest ~ 0` = los ejes coinciden y **la pose viva
  diverge** (el PD no llega). Marca los huesos que existen en un solo esqueleto.
- Dibuja cruz de 3 ejes por hueso + linea al padre en 3D (verde/rojo/amarillo), a traves de
  la malla (`no_depth_test`).

**Trampas que el tool ya resolvio (y que hay que recordar):**
1. `Skeleton3D.find_bone(nombre)` puede devolver un indice que NO parece el esperado: el
   indice real se lee de `get_bone_name(i)`. En este rig: `0:Body`, `2:LArm1`, `17:Neck`.
2. `Node.find_child()` en esta version de Godot toma **3** argumentos (no acepta `type`);
   `find_children()` si acepta los 4.
3. Comparar el esqueleto fisico contra el animado con IDs de fuentes distintas (uno por
   `find_bone`, otro por `PhysicalBone3D.get_bone_id()`) da numeros basura.

**HALLAZGO (primera corrida):** con `rest=0.00` en TODOS los huesos, `LArm1/LArm2/RArm1/RArm2`
dan **delta 90.00 grados** fisico-vs-animado. No es el modelo: es que el gate `active_arm_*`
saltea el PD de los brazos, se van a la deriva y al agarrar el PD los arranca 90 grados.
Eso explica el "flexiona raro" y el "se inclina al clickear".

---

## PIVOTE Y FIX — Active Ragdoll (Jolt/Box3D) (2026-09-10)

**Pivote (D18):** Abandonado el sistema procedural de marioneta (spring sobre PhysicalBone3D del
mismo skeleton). ADOPTADO el sistema de referencia PiCode9560 (Human Fall Flat style):
DOBLE SKELETON (Animated invisible = poses via AnimationTree; Physical = ragdoll visible).

### Causas raiz encontradas (bugs resueltos)

1. **Ticks de fisica:** el ragdoll es inestable/explota a 30 Hz. **OBLIGATORIO 60 Hz**
   (`project.godot: common/physics_ticks_per_second=60`). Box3D y Jolt OK a 60 Hz.
2. **`ragdoll_mode` por accidente:** la tecla R estaba mapeada a la accion `ragdoll` y toggleaba
   ragdoll_mode -> el script salta el bloque de movimiento ("se inclina pero no camina").
   FIX: `ragdoll_mode=false` forzado en _ready + accion `ragdoll` vaciada en project.godot.
3. **Ruta sin comillas:** `--path D:\Mis Juegos\...` se corta en `D:\Mis` -> "Invalid project
   path" -> ABORTA al instante ("la escena se cierra enseguida"). SIEMPRE comillas:
   `--path "D:\Mis Juegos\Tripofobia\Repositorio"`.
4. **Skeleton no sincronizaba (mesh tieso):** Godot 4.3+ exige `PhysicalBoneSimulator3D` como
   PADRE de los PhysicalBone3D y `simulator.physical_bones_start_simulation()` (el
   `Skeleton3D.physical_bones_start_simulation()` esta DEPRECADO y NO hace nada, sin warning).
   Ref: godot#100843, godot#94831. La escena de referencia es de 4.3 -> al portar a 4.7 el mesh
   quedaba en pose de reposo ("piernas tiesas / se arrastra").
   Implementado en `ragdoll_character.gd::_setup_physical_bone_simulator()` (reparent en runtime).
5. **Camara negra:** al reparentar, `physical_skel.get_children()` ya no devuelve los bones y el
   `SpringArm3D` no los excluia -> se metia dentro del personaje. FIX: busqueda recursiva en
   `ragdoll_camera.gd` + re-resolver `target_node` si es null.

### Archivos

- `src/ragdoll_character/ragdoll_character.gd` (port de character.gd + fixes)
- `src/ragdoll_character/ragdoll_camera.gd` (port de CameraPivot.gd + fixes)
- `src/ragdoll_character/scenes/ragdoll_character.tscn`
- `src/ragdoll_character/models/Character.glb` (identico al del repo, mismo SHA256)
- `tools/ragdoll_playground/` (test: suelo, pilares de referencia, HUD con dXZ, auto-walk T/Y)

### Limpieza

Borrado `src/marioneta/`, `resources/marioneta/`, `tools/ragdoll_test/`,
`tools/fix_humanoid_hierarchy.gd`, input `toggle_marioneta`. (Git c4373d0 tiene respaldo.)

### Estado actual

- ✅ **Single-player VALIDADO con Jolt (2026-09-10)** — el General confirmo que camina y el walk
  cycle se ve bien.
- ✅ Camina (dXZ ~9m/3s), erguido, estable, sin cerrarse.
- ✅ Piernas articulan (skeleton sincronizado con la fisica).
- ✅ Walk cycle FUNCIONA. El clip `Walk` del GLB traia **`loop_mode=NONE`** (se reproducia 1 vez,
  0.83s, y se congelaba). FIX: forzar `LOOP_LINEAR` en los clips con `length > 0.1` desde
  `ragdoll_character.gd::_ready`. Descubrimiento: los clips importados del GLB (glTF) NO
  hacen loop por defecto; hay que forzarlo.
- ⏳ Tuning fino del walk cycle: `SPEED=50` (~5 m/s) vs stride del clip (0.83s/ciclo) -> puede
  patinar. Ajustar SPEED o atar la velocidad del AnimationTree a la velocidad real.
- 🔴 **SIGUIENTE: parchear Box3D** (H2/H2b/H2c, ver abajo) — Jolt ya validado.
- ⏳ Multijugador, IK bones.

---

## FIX BOX3D — Ragdoll rigido = doble conversion de grados (2026-09-10)

**Sintoma (General):** en Box3D el ragdoll era muy RIGIDO; en Jolt, articulado.

**Contexto:** el ragdoll NO usa PinJoint. `PhysicalBone3D.joint_type = 2` = **ConeJoint**
(enum: None=0, Pin=1, Cone=2, Hinge=3, Slider=4, 6DOF=5). Los 10 huesos usan ConeJoint con
los defaults de `PhysicalBone3D::ConeJointData` (swing=45deg, twist=180deg, bias=0.3,
softness=0.8, relaxation=1.0) — en radianes en el server.

**Causa raiz (doble conversion):** `PhysicsServer3D` entrega SWING_SPAN/TWIST_SPAN YA en
radianes (`PhysicalBone3D::ConeJointData::_set` y `ConeTwistJoint3D` hacen `deg_to_rad()`
antes de llamar al server; `_reload_joint()` reenvia los 5 params siempre). Nuestro
`Box3DConeTwistJointImpl3D::set_param` convertia OTRA VEZ (`p_value * PI/180`) -> swing
45deg (0.785 rad) quedaba en 0.0137 rad (~0.78deg) -> **cone limit casi cero -> articulaciones
trabadas -> rigido**. Era el unico joint con el bug: `Box3DHingeJointImpl3D` ya pasaba los
limites sin convertir (correcto).

**Fix aplicado (2026-09-10):**
- `src/joints/box3d_cone_twist_joint_impl_3d.cpp::set_param` — eliminada la conversion; los
  spans se guardan tal cual (radianes).
- `box3d_cone_twist_joint_impl_3d.hpp` — default `swing_span` corregido de `Math_PI` a
  `Math_PI * 0.25` (45deg, igual que Godot) + comentarios de unidades.

**Resultado:** ✅ ragdoll ARTICULADO en Box3D (playground: camina ~13.8m en 6s, erguido
pos_y 1.0-1.67, angvel 4-13 rad/s, sin crashes). Build: `D:\Mis Juegos\Tripofobia\godot-box3d-engine\build-and-install.bat`.
`project.godot` ahora en `3d/physics_engine="Box3D Physics"`.

### FIX H2 — Limites cone/twist con softness propia (2026-09-10)

**Antes:** `BIAS`/`SOFTNESS`/`RELAXATION` de `ConeTwistJoint3D` se ignoraban
(`WARN_PRINT_ONCE`) y los limites usaban la `constraintSoftness` global del joint.

**Ahora:** `b3SphericalJoint` tiene un `limitConstraintSoftness` propio (core):
- `b3SphericalJointDef` += `limitSoftness` / `limitBias` / `limitRelaxation`
  (defaults 0.8 / 0.3 / 1.0, iguales a `PhysicalBone3D::ConeJointData` de Godot).
- `b3PrepareSphericalJoint` deriva `hertz = 12 / limitSoftness` (clamp 0.25/h) y
  `zeta = 2 * limitRelaxation`; `limitBiasScale = limitBias / 0.3` escala la correccion.
- API nueva: `b3SphericalJoint_SetLimitSoftness/SetLimitBias/SetLimitRelaxation` (+Get).
- El plugin mapea los 3 params Godot 1:1 a esa API (ya no hay `WARN_PRINT`).
- Recording actualizado (`b3RecW/R_SPHERICALJOINTDEF` + `_Static_assert` size 192).

**NO regresivo:** con los defaults el b3Softness derivado es identico al historico
(12/0.8 = 15 Hz, zeta 2.0). Validado: playground 13.7m/6s (vs 13.85 antes).

**Efecto real validado:** `softness=6.0` en runtime afloja el ragdoll (angvel hasta 26 rad/s).

**Nota:** el `softness` de Bullet tambien adelanta el umbral del twist; NO implementado
(se usa solo como stiffness) para no cambiar el rango efectivo por defecto.

## FIX BOX3D — PinJoint3D sin resorte angular (2026-09-10)

**Bug:** `Box3DPinJointImpl3D::_create_joint_id` creaba el spherical con
`enableSpring = true; hertz = bias*30; dampingRatio = damping`. Ese spring es ROTACIONAL
(un PD que lleva la rotacion relativa a identity) — pero Godot's `PinJoint3D` es
**punto-a-punto puro con rotacion LIBRE**:
`impulse = depth * bias / h * jacInv - damping * rel_vel * jacInv` (sin termino angular).
Resultado: todo par "pineado" quedaba rigido en orientacion.

**Afectaba directamente al ragdoll:** sus `Physical/GrabJointLeft/Right` SON `PinJoint3D`
(el script cablea `node_a`/`node_b` a `Physical Bone LArm2/RArm2` + el body agarrado). Con
el spring, lo agarrado quedaba soldado; en Jolt ya rotaba libre.

**Fix:**
- `enableSpring = false` (el spherical ya da el punto-a-punto).
- `BIAS`/`DAMPING` se mapean a `b3Joint_SetConstraintTuning`:
  `hertz = tau / (pi * h * (1 - tau))` (tau = fraccion del error corregida por step;
  reproduce la formula de Godot a 60 Hz) y `dampingRatio = damping`.
- `IMPULSE_CLAMP` sigue sin equivalente (warning, una vez).

**De paso (mismo code path):** `_joint_make_pin` / `_pin_joint_set_param` ya NO usan
`ERR_FAIL_NULL`. Godot cablea `node_a`/`node_b` de a uno -> un `make_pin` con un RID
invalido es ESPERADO (el autor ya lo contemplaba en `set_local_a`, faltaba en
make/set_param). Ahora retornan en silencio y el joint se materializa cuando ambos
extremos estan cableados. Elimina el spam `ERROR: Parameter "body_b"/"joint" is null`
al usar grab.

**Validado:** playground con grab forzado, 6 s -> 0 errores, 0 warnings; camina y
sostiene la caja (la velocidad cae a ~0.5 m/s al agarrarla).

---

## SISTEMA ANIM_EDITOR — Editor de Animaciones (PLAN, 2026-09-05)

**Concepto:** editor visual standalone (F5) de animaciones, inspirado en el proyecto UE5
WalkAnimSelector (ContinueBreak): UI always-on con sliders runtime, presets, randomize.
Adaptado a Godot 4: SubViewport + overlay + gizmos (no hay Control Rig nativo).
Naming: `anim_editor` (no `walk_visualizer`); presets en `resources/.../anims/`.

**Estado:** BLOQUEADO — dependía del sistema MARIONETA (borrado 2026-09-10). Reevaluar sobre
el ragdoll actual (doble skeleton PiCode9560): hoy el walk cycle es un clip, no procedural.

**Decisiones registradas:**
- D1 `anim_editor` (no `walk_visualizer`) · D2 carpeta `anims/` · D3 standalone (no dock)
- D4 detalle MIN..MAX escogible · D5 estado inicial WALK · D6 sin input de teclado (UI pura)
- D7 persistencia con rename/delete/duplicate · D8 Load=override runtime, Save=persistente
- D9 multi-personaje · D10 validar el ragdoll ANTES de tocar el editor

---

## SISTEMA FP + PUNTERO (plan) (2026-09-10)

**Objetivo:** el personaje pasa a **1a persona** (el juego sera full FP) con un
**puntero minimalista** = donde las manos del jugador actuan.

### Decisiones (General, 2026-09-10)

| # | Decision |
|---|---|
| 1 | **FP por defecto**; 3a persona SOLO debug (tecla conmutable, off en el juego) |
| 1b | El pivote de la camara va en la **frente** (fuera del craneo) + **shader de clip por distancia** (tambien limpia el hocico de las fursonas) |
| 2 | **Hibrido**: el rayo APUNTA (fija el destino de las manos), las manos van fisicamente |
| 3 | **La mano DEBE tocar**: sin contacto no hay interaccion. El rayo solo apunta |
| 4 | Shader de clip aprobado |
| 5 | Camara **estable** (rotacion 100% raton) pero el **pitch influye en el cuerpo**: mirar abajo -> inclinarse adelante; arriba -> atras |

### Arquitectura de camara elegida (B)

`CameraPivot` NO cuelga del esqueleto. **Rotacion = 100% raton** (1:1, sin
latencia ni mareo). **Posicion = frente del hueso Head**, suavizada en TIEMPO
(`1 - exp(-delta/tau)`), con el offset aplicado en el espacio de **yaw del
personaje** (`Animated/.../Skeleton3D`, que es quien marca el "adelante": el
nodo `Physical` lleva 180 grados de mas).

Por que NO colgar la camara del hueso fisico: la cabeza es un rigidbody con cone
joint (+-45/180) y su rotacion la lleva un PD hacia el master -> el raton iria
por delante y en un choque la camara giraria sola (mareo).

### Obstaculos verificados (2026-09-10)

- El mesh es **UNA sola superficie** (`ArrayMesh_d5t02`, skinned) -> no se puede
  ocultar la cabeza por material; de ahi el shader de clip.
- Material original: **`cull_mode = 2` (culling DESACTIVADO)** y **sin textura**
  (gris 0.906, roughness 0.5) -> el shader debe replicar `cull_disabled`.
- `Animated` esta `visible = false` -> un solo mesh visible (el `Physical`).
- `SpringArm3D.spring_length = 5.0` era la 3a persona.
- Pitch limitado a **+-45 grados** y `grab_dir` saturaba a los 43 -> reescalar.

### Estado de las fases (2026-09-10, fin de jornada)

1. ✅ **Camara FP** — `spring_length=0`, posicion a la frente del hueso Head, rotacion 100%
   raton, pitch ±85, toggle debug F2 (solo `OS.is_debug_build()`), shader de clip por distancia
   (`src/ragdoll_character/shaders/fp_body_clip.gdshader` + `materials/fp_body_clip.tres`).
   Valores ajustados por el General: `head_distance` ~0.2, `fp_clip_radius` 0.55.
1b. ✅ **Lean corporal por pitch** — es una ENTRADA DE CONTROL al spring PD (NO animacion por
   codigo), repartida `Body 0.75 / Head 0.25`. **NO hay hueso fisico Neck**: los 10 son
   `Body, LArm1/2, RArm1/2, LLeg1/2, RLeg1/2, Head`. `lean_max_degrees = 2`.
   **OJO:** a 2 grados el lean es **imperceptible en FP** (mueve la cabeza ~2 cm). Lo que el
   jugador SI siente al clickear es el **clip `Grab`, que pliega el torso entero** — no el lean.
2. ✅ **Puntero** — `ragdoll_pointer.gd` (`RayCast3D` desde la camara, `interact_range` 0.9,
   excluye los huesos propios por RID) + `pointer_reticle.gd` (reticle 2D, estados
   IDLE/TARGET/BLOCKED).
3. ✅ **IK de brazos FUNCIONANDO** — `TwoBoneIK3D` (`ArmIK`) bajo el esqueleto ANIMADO. Cuatro
   cosas que costaron y hay que recordar SIEMPRE:
   - **Requiere POLE NODE.** Con solo `pole_direction_vector` el solver procesa pero **NO
     escribe pose**. Y hace falta **UN POLO POR BRAZO** (`PoleTargetL`/`PoleTargetR`): con uno
     solo los dos codos caen en el mismo plano (ala de pollo).
   - **La pose modificada solo es valida en el instante de `modification_processed`.** Fuera de
     esa señal el `Skeleton3D` devuelve la del AnimationMixer. El PD del ragdoll lee de un
     **cache** (`_anim_pose_cache`) que se llena en esa señal.
   - **El alcance se MIDE del rig** (`_place_poles_and_measure`): hombro→muñeca = **1.397 m**;
     `arm_reach = 1.397 × 0.92 = 1.286`. Un valor corto NO acorta el brazo: **lo pliega entero**
     (el codo hace tope). Con 0.55 el codo desviaba 45° de la recta.
   - **CLICK vs IDLE:** sin click `influence = 0` (el IK no escribe pose → los brazos siguen la
     animacion, idle); con click `influence = 1` y **el brazo apretado se ESTIRA hacia el
     puntero HAYA O NO impacto** (el otro brazo se queda quieto: su objetivo es su propia mano).
     El `influence` se interpola (`ik_influence_fade_speed`) para que soltar no de un tiron.
   - **`set_influence()` es de `SkeletonModifier3D` y es UN valor para TODO el modificador**
     (no hay influence por cadena).
4. ⏳ **Interaccion** — mapa de CAPAS aplicado (**1 Entorno / 2 Jugador / 3 Interactuable**:
   grab areas `layer=0 mask=4`, huesos `layer=2 mask=7`, cajas `layer=4 mask=7`). Antes las
   grab areas tenian `mask=1` y **agarraban el SUELO**. FALTA: probar el agarre real de una caja
   y el sweep de `get_overlapping_bodies()` al activar (`body_entered` no dispara si el body ya
   estaba dentro).
5. ⏳ **Red** — estado replicable sin huesos (D13–D17).

### Deuda tecnica abierta (2026-09-10)

- **Brazos: decidir si los anima el clip o los lleva SIEMPRE el IK.** Si los lleva el IK, en los
  clips basta **1 key neutral** por hueso y **R1 se cumple sin animar nada**. (Recomendacion:
  IK — ya funciona y elimina el gradiente redundante.)
- **`Walk` patina**: 0.833 s/ciclo vs `SPEED=50` ≈ 5 m/s. Lo correcto es **escalar la velocidad
  del `AnimationTree`** con la velocidad real, no recortar frames. Falta **medir el stride del
  pie por ciclo** (se puede samplear `LLeg2.001` de la `Animation`).
- **Los clips no animan los brazos** (9 huesos sin track) → ver `## ESTANDAR DE ANIMACIONES`.
- **Diagnostico honesto:** dos rondas de diagnostico se fueron en **metricas propias ROTAS**
  (`find_bone("Body")` devuelve un indice que no parece; comparar el fisico contra el animado con
  IDs de fuentes distintas da numeros basura). De ahi el `body_debugger`: **medir con el tool,
  no a ojo.**

### Comandos de test (gotchas)

- Correr el playground:
  `& "D:\Mis Juegos\Godot\Godot_v4.7.1-stable_win64_console.exe" --path "D:\Mis Juegos\Tripofobia\Repositorio" --quit-after 300 "res://tools/ragdoll_playground/ragdoll_playground.tscn"`
- **`--quit-after N` cuenta FRAMES, no segundos** (a ~150 FPS, 300 ≈ 2 s). La fisica sigue a 60 Hz.
- **SIEMPRE comillas** en `--path`: sin comillas se corta en `D:\Mis` y aborta.
- Bash es **PowerShell**: sin `||`, usar `cmd.exe /c`, `Select-String`, `Select-Object`.

## 🛑 RIG DE IZA DESECHADO — error Box3D "Generic6DOFJoint3D not supported" (2026-10-09)

**Síntoma (consola, con Box3D activo):**
```
ERROR: Box3D: Generic6DOFJoint3D is not supported;
       use PinJoint3D, HingeJoint3D, or SliderJoint3D instead.
```

**Causa raíz (medida, no supuesta):** el rig actual de Iza,
`assets/players/zorrillo/iza_rig.tscn`, trae **14 `PhysicalBone3D` con
`joint_type = 5` = Generic6DOF** (líneas 80, 154, 228, 302, 378, 452, 526, 600,
675, 749, 823, 897, 971, 1045). Se identifican por sus `joint_constraints/x/y/z/*`
(límites lineal + angular **por eje**: firma inequívoca de 6DOF). Box3D implementa
Pin, Hinge, Slider y **ConeTwist/Cone (fix H2)**, pero **NO el 6DOF genérico** →
rechaza la creación del joint. Es el **único** origen del repo (medido):
`Generic6DOFJoint3D` = 0 nodos; `joint_type = 5` solo en este archivo; los ragdolls
válidos (`ragdoll_character.tscn`, `coneja_player.tscn`) usan `joint_type = 2`.
Ref: [godot-proposals#13392](https://github.com/godotengine/godot-proposals/issues/13392)
confirma que `PhysicalBone3D` usa internamente un 6DOF joint.

**Cadena de propagación:** `iza_rig.tscn` → instanciado en
`src/player/IzaPlayer.tscn` (l. 6, 52) → presente en los 3 mapas jugables
(`petrolera_jugable`, `isla_jugable`, `c1`). Por eso aparece al probar cualquier mapa.

**Por qué el error es "raro":** los `PhysicalBone3D` crean su joint **al entrar al
scene tree**, no al activar el solver. `iza_player.gd` (l. 63-65) pone
`simulator.active = false`, que desactiva la **simulación** pero **no** la
**creación** del joint → el error salta con solo cargar a Iza, sin tocar ragdoll.
*(Certeza de la causa: 100%. Del momento exacto de creación: inferido con certeza muy
alta; prueba empírica pendiente = aplicar el fix y confirmar que desaparece.)*
Impacto real hoy: solo spam en consola (Iza no hace ragdoll); bloquearía un ragdoll futuro.

**Decisión del General (2026-10-09):** ❌ **NO** se aplica el fix rápido
(`joint_type 5 → 2`). ✅ El rig **`iza_rig.tscn` se DESECHA entero** y se reemplaza
por uno completamente nuevo.

**Bugs latentes del rig viejo (a NO repetir):**
- `assets/players/skeleton_3d.gd` llama `physical_bones_start_simulation()` sobre el
  `Skeleton3D`: **deprecado desde Godot 4.3, no hace nada**. El válido es
  `PhysicalBoneSimulator3D.physical_bones_start_simulation()` (fix #4 de este doc;
  godot#100843, #94831).
- Contradicción de intención: `skeleton_3d.gd` **quiere** iniciar la simulación y
  `iza_player.gd` la **desactiva**. Definir una sola.

**⚠️ RESTRICCIÓN DURA para el rig NUEVO de Iza (Box3D):**
1. `joint_type` de cada `PhysicalBone3D` = **`2` (ConeJoint)**. **NUNCA `5`**
   (Generic6DOF, no soportado); evitar `1/3/4` salvo verificación. Es el patrón
   validado en `ragdoll_character.tscn` (Box3D + fix H2).
2. `PhysicalBoneSimulator3D` **PADRE** de los `PhysicalBone3D`, y arrancar con
   `simulator.physical_bones_start_simulation()` (el método del `Skeleton3D` está muerto).
3. Física a **60 Hz** para ragdolls estables (`physics_ticks_per_second=60`, ya OK).
4. Si el jugable no necesita ragdoll siempre, `simulator.active=false` está bien, pero
   con joints **válidos (tipo 2)** para que el ragdoll de muerte futuro (D16) funcione
   sin tocar nada.

**Estado (2026-10-09):** ⏳ rig nuevo pendiente de crear. Los assets del rig viejo
**YA están borrados del disco / working tree** (medido con `git status`:
`iza_rig.tscn`, `iza_rig.fbx`, `iza.tscn`, `Iza.gltf` y sus `.import`/png figuran como
`D`, sin commitear); **solo queda** `assets/players/skeleton_3d.gd` (a borrar al crear el
reemplazo). Iza sigue usable como personaje FPS (el error es cosmético mientras el
simulator esté inactivo).

## GOTCHA DE REPO — el .gitignore ocultaba el codigo fuente (2026-09-10)

`.gitignore` listaba **`*.gd` y `*.res`**. Git no re-aplica ignore a lo ya
versionado, asi que los 26 `.gd` viejos estaban bien, pero **todo script nuevo
se volvia invisible**. Consecuencias reales (corregidas en `0943c36`, `2fa84c9`):

- Los scripts del ragdoll y sus 5 `.res` **nunca** se habian commiteado (sus
  escenas referenciaban scripts inexistentes en una clonada).
- Faltaban `addons/heren` (el plugin MCP), `addons/hammerforge` (editor de
  niveles), `addons/ArmatureEditor`, `src/player`, `src/animation`,
  `tests/physics_benchmark` -> **175 `.gd` recuperados de una**.

Se quitaron `*.gd` y `*.res`; queda la excepcion `!src/**/materials/*.tres`
para que los materiales compartidos SI se versionen. `*.import` sigue sin
ignorarse (es la convención de Godot); **`.uid` TAMBIÉN se versionan** — el
`.gitignore` nunca tuvo regla `*.uid` y hay 253 trackeados: mover un `.gd`
exige mover su `.uid` junto (si no, los `uid://` de las escenas se rompen).

**Antes de crear cualquier archivo nuevo, verificar que git lo vea**
(`git status --short`): un `.gitignore` que ignora `*.gd` rompe el repo en
silencio.

## 💧 AGUA FÍSICA — buoyancy, ahogo y zonas secas (2026-10-08)

Encargo: *"parte del juego ocurre en instalaciones bajo el agua; ahora el agua
es solo una mesh visual — necesita buoyancy, que los personajes se puedan
ahogar y zonas bajo el agua donde no entre el agua"*. Sistema **genérico** en
`src/water/` + demo medible en `src/water/demo/`. Nada de esto existía (búsqueda
`swim|ahog|oxygen|buoy|buoyancy` → 0 aciertos).

### Arquitectura

| Archivo | Clase | Papel |
|---|---|---|
| `water_surface.gd` | `WaterSurface` (Node3D) | Réplica CPU de `solve_waves()` + marea. **Dueño del reloj**: empuja `wave_time` al shader |
| `water_volume.gd` | `WaterVolume` (Area3D) | Dónde hay agua (XZ + fondo), densidad, corriente. El TOPE lo da la superficie, no el shape |
| `air_volume.gd` | `AirVolume` (Area3D) | Zona SECA sumergida (sala, túnel, burbuja). **Manda sobre el agua** |
| `water_query.gd` | `WaterQuery` | Fachada: `volumen_en(p)` = aire → agua → nada |
| `water_shape_test.gd` | `WaterShapeTest` | Test de punto, **sección real** de la forma, AABB propio |
| `water_body.gd` | `WaterBody` (Node) | Componente universal de empuje/arrastre. Cuelga del cuerpo |
| `oxygen.gd` | `Oxygen` (Node) | Oxígeno, apnea, ahogo, señales para HUD |
| `demo/demo_agua.gd` + `.tscn` | — | Demo jugable + HUD + **prueba automática** (`AGUA_TEST=1`) |

### Decisiones (y por qué)

1. **Reloj compartido con el shader.** `ocean_stylized.gdshader` ganó un
   `uniform float wave_time = -1.0` (si es <0 usa `TIME`). `WaterSurface` lo
   empuja con `Time.get_ticks_msec()/1000`. Sin esto, la física CPU y la ola
   visible viven en relojes distintos (TIME no es legible desde GDScript y
   rueda cada 3600 s) y los cuerpos flotarían a otra altura que la cresta.
2. **Muestreo estratificado ponderado por SECCIÓN REAL.** Cada capa mide la
   sección (box/cylinder/sphere/capsule) y cada punto pesa
   `area * alto_capa / puntos`. Muestrear las esquinas del AABB da puntos
   FUERA de una cápsula: fracción inflada, equilibrio a ρ=700 resultaba
   "cabeza bajo el agua" (bug medido, corregido).
3. **Empuje solo por densidades**: `a = fraccion * (ρ_fluido/ρ_cuerpo) * g`.
   La masa se cancela → el mismo código sirve para huesos de 2 kg y cajas de
   60 kg ("distinta complexión").
4. **Aplicación por tipo**: RigidBody3D recibe `apply_force` por muestra (una
   sonda = un punto de volumen → rueda con la ola); CharacterBody3D y
   PhysicalBone3D reciben `velocity`/`linear_velocity` (no aceptan fuerzas de
   fuera de su script).
5. **Sin empuje apoyado**: si no, un cuerpo apoyado "salta" (el
   CharacterBody3D no tiene reacción normal). `is_on_floor()` para Iza;
   `WaterBody.apoyado` lo escribe el ragdoll con sus raycasts.
6. **Sin sistema de vida aún** (decisión del General): `Oxygen` llama
   `apply_damage(delta)` SOLO si el cuerpo lo entiende y emite `ahogado()`;
   enchufa el día que exista salud, sin inventarla hoy.

### Gotchas medidos (no volver a tropezar)

- `Shape3D` **no tiene `get_aabb()`** en Godot 4.7 → `var x := sh.get_aabb()`
  ni compila ("Cannot infer the type"). Por eso existe `WaterShapeTest.aabb_de()`.
- `AABB.transformed()` **tampoco existe** → se envuelven los 8 vértices.
- `CharacterBody3D` se llama **`velocity`** (`get/set_velocity`); `linear_velocity`
  es de RigidBody3D y PhysicalBone3D. El error en runtime es raro:
  "Invalid access to property 'linear_velocity' on CharacterBody3D".
- `CollisionObject3D` **no tiene `get_shape_owner_count()`** → `get_shape_owners()`.
- `RenderingServer.global_shader_parameter_get()` es **editor-only**: en runtime
  emite ERROR por frame. El viento sale de `Ocean.wind_intensity_actual()` /
  `wind_direction_actual()` (getters nuevos en `ocean.gd`).
- Compilar un GDScript sin abrir el editor:
  `Godot --headless --path <proj> --check-only -s res://ruta.gd` (imprime el
  Parse Error con línea). Sin esto, `heren.validate` solo da `reload_err=43`.
- Un worker de `scene_script` para escena **nueva** no sirve: el handler guarda
  con su variable local `root`, que sigue null aunque `ctx.set_scene_root()`
  funcione. Primero `heren.scene action=create`, despues el worker.

### Prueba automática (medida, no a ojo)

```
$env:AGUA_TEST="1"; & "D:\Mis Juegos\Godot\Godot_v4.7.1-stable_win64_console.exe" --headless --path "D:\Mis Juegos\Tripofobia\Repositorio" --quit-after 40000 "res://src/water/demo/demo_agua.tscn"
```
**Resultado 2026-10-08: `RESULTADO: TODO OK (3 fases)` — 10/10 comprobaciones,
exit 0.** Cubre: flota con cabeza fuera · no gasta oxígeno al flotar · bucea →
gasta oxígeno → `ahogado()` · dentro de la bolsa de aire `fraccion=0`, respira
y recupera. La telemetría confirma el equilibrio teórico: se hunde a -2,5 m,
sube a 0,98 m/s y se estabiliza en `fraccion ≈ 0,70` (= 700/1000).

Captura visual: `AGUA_SHOT=1` (sin `--headless`) guarda el viewport a los 5 s
(`OS.get_environment("AGUA_SHOT_RUTA")` para cambiar la ruta).

### Integración hecha

- `IzaPlayer.tscn` y `ragdoll_character/scenes/ragdoll_character.tscn` traen
  ya los nodos **`Agua`** (WaterBody) y **`Oxigeno`** (Oxygen).
- `iza_player.gd`: nado (Espacio sube / Ctrl baja, sostenido), velocidad ×0,55
  en agua, sin sprint bajo el agua, refs `agua`/`oxigeno`.
- `ragdoll_character.gd`: `agua.fijar_cuerpo(physical_bone_body)` en `_ready`
  (los huesos se reparentan, su ruta no existe al montar), `agua.apoyado =
  is_on_floor`, nado con `NADO_EMPUJE`.
- Shader: +1 uniform `wave_time` (validate: 0 errores, 55 uniforms).

### Iteración 2 — ragdoll como personaje de prueba + Box3D + distorsión (2026-10-08)

Decisiones del General: **el ragdoll `Character` es el personaje de prueba, no
Iza**; y **el motor de física es Box3D** (`project.godot [physics]
3d/physics_engine="Box3D Physics"` — commit `65aae14` lo había puesto en
DEFAULT, ahora vuelve a Box3D).

**Por qué el ragdoll no flotaba (medido, no supuesto):**

1. **Solo flotaba 1 de 10 cuerpos.** El ragdoll son 10 `PhysicalBone3D` con
   ~21 kg repartidos (body 10, head 2, brazos 0,5×6, piernas 2+1 ×2). El
   componente muestreaba SOLO el hueso Body ⇒ 140 N de empuje contra 206 N de
   peso del total ⇒ **neto −3,15 m/s²**, que es EXACTAMENTE lo que marcaba la
   telemetría. Y encima se quedaba clavado en y=−6,98 porque el punto de caída
   era (0,3,−6) — **justo sobre el techo de la instalación** (top en −8,6 con
   las piernas colgando): el contacto lo sujetaba y `is_on_floor` seguía en
   false (los ShapeCast de los pies no lo veían).
   → Fixes: `WaterBody` ahora es **MULTI-CUERPO** (`fijar_cuerpos_extra()` y
   cada cuerpo muestrea y flota por su cuenta), y las posiciones de prueba
   pasan a x=20 (agua abierta).
2. **Punto de respiración = hueso `Head` + 0,45 m hacia arriba** (en cada
   tick, vía `WaterBody.fijar_cabeza()`). El origen del hueso Head es el
   centro de su cápsula y en flotación ese centro queda bajo el agua: marcaba
   "ahogado" con la cara fuera.
3. **La raíz del ragdoll NO sigue al ragdoll** (solo se mueven los huesos):
   por eso `altura_cuerpo()`, `velocidad_cuerpo()` y `teletransportar()`
   (raíz + `PhysicsServer3D.body_set_state` de cada hueso) viven en
   `ragdoll_character.gd`. Medir `global_position` de la raíz daba siempre
   el mismo número.

**Resultado: `RESULTADO: TODO OK (3 fases)` — 13/13 comprobaciones bajo
Box3D** (ahora incluye: la caja de madera flota en la superficie y el ancla
se hunde al lecho — eso valida `apply_force`/`apply_torque` DEL MOTOR, que es
lo único dependiente de Box3D).

**Distorsión submarina (para saber cuándo el juego te considera bajo el agua):**
- `src/shaders/underwater_distortion.gdshader` (canvas_item): dos senos por
  eje desplazan la `hint_screen_texture`, + tinte azul + viñeta; `alpha =
  fuerza` así entrar/salir es un fundido.
- `src/water/underwater_fx.gd` (`DistorsionAgua extends CanvasLayer`): cuelga
  del personaje, se auto-monta el ColorRect, y traduce el estado del
  WaterBody: `sumergido` → 0,45 (tinte), `cabeza_sumergida` → 0,7..1,0 según
  `profundidad`. Fundido exponencial estable a cualquier FPS.
- **Regla de capas: `DistorsionAgua` va en capa 1, TODO HUD en capa ≥ 10**
  (si no, el HUD se distorsiona: medido en captura).

**Gotchas nuevos de esta iteración:**
- `heren.shader action=create` **añade el `shader_type X;` él solo**: no
  repetirlo en el código o el fichero sale doble y no parsea.
- `heren.shader create` **rechaza ficheros que ya existen** → borrar antes con
  `heren.resource action=delete` (deja backup en `.heren/backup/`).
- Un `` ` `` dentro del código que envuelves en template literal de JS rompe
  la llamada ("Unterminated template").

**Capturas (para VER sin abrir el editor):**
```
AGUA_SHOT=1                -> agua_shot.png a los 5 s
AGUA_SHOT=1 AGUA_SHOT_HONDA=1   -> cámara DENTRO del agua (muestra la distorsión)
AGUA_SHOT=1 AGUA_SHOT_FLOTA=1   -> suelta al ragdoll en agua abierta (lo ve flotando)
AGUA_SHOT_RUTA=<ruta>      -> cambia la salida
```

### Iteración 3 — controles de nado: Ctrl hunde, Espacio saca del agua (2026-10-08)

Quejas del General: *"con control no me puedo hundir"* y *"con espacio al estar
en la superficie debería impulsarme hacia afuera para volver a reincorporarme
en tierra"*. Las dos eran ciertas, y las dos estaban medidas antes de tocar nada:

1. **Ctrl no hundía**: el empuje llega a 14 m/s² (rho 700) y el tirito de
   hundimiento (12 m/s²) con el arrastre encima quedaba en velocidad terminal
   de balance → solo cabeceabas. Fix: **`WaterBody.empuje_suprimido`** (var
   pública que escribe el host cada tick) — con Ctrl el empuje se ANULA, así
   que manda la gravedad y te hundes a ~5,4 m/s. Mismo flag en Iza.
2. **Espacio no sacaba del agua**: el empuje sostenido topa en ~1,5-3 m/s
   (arrastre 4/s) y con eso no clearas el agua. Fix: **impulso ÚNICO de
   `SALIDA_AGUA = 8 m/s`** con la cabeza FUERA, capturado por EVENTO en
   `_input()` (un `is_action_just_pressed` en `_physics_process` se pierde si
   el tick no cae en el frame del pulso). Dos gotchas medidas:
   - El pulso **no se borra a ciegas**: un tick con la cabeza hundida (ola a
     la baja) se lo comía. Vive hasta usarse / soltar la tecla / un tick fuera
     del agua (ahí sí era un salto normal de tierra).
   - **`impulso_vertical()` lanza TODOS los cuerpos**: aplicado solo al hueso
     Body, los otros 9 huesos (11 kg) se quedan quietos y las articulaciones
     se comen el impulso en un par de ticks (medido: vy=8 aplicado y a los
     0,5 s el cuerpo seguía en la superficie). Ahora `WaterBody` lanza el
     conjunto entero.
3. **Bug de teletransporte encontrado de paso**: `teletransportar()` calculaba
   el desplazamiento contra la RAÍZ, que no sigue al ragdoll y ya estaba en el
   destino → `d = (0,0,0)` y el personaje no se movía (la fase 6 del test
   empezaba en y=−6,47 en vez de 0,8). El ancla ahora es el **hueso Body** y
   la raíz se mueve el MISMO `d` (así el esqueleto animado conserva su
   desfase con el físico).

**Resultado: `RESULTADO: TODO OK — 17 comprobaciones, exit 0`** (fases 1..7):
flota con cabeza fuera · no gasta oxígeno flotando · caja flota / ancla se
hunde · bucea → gasta oxígeno → `ahogado()` · sala seca `fraccion=0` respira y
recupera · **vuelve a flotar tras teletransportar** · **Ctrl lo HUNDE** ·
**Espacio en superficie lo SACA del agua**.

Test de controles: input simulado con `Input.parse_input_event(InputEventKey)`
(tecla REAL — los `InputEventAction` sintéticos no llegan a `_input()` de los
nodos, medido) e `Input.action_press/crouch` para el estado mantenido.

### Iteración 4 — formalización en prefabs reutilizables (2026-10-08)

Todo el sistema ya funciona → se convirtió en **prefabs de escena** bajo
`src/water/nodos/` (arrastrables desde el FileSystem a cualquier nivel) +
guía de uso en **`src/water/README.md`**.

| Prefab | Raíz | Qué resuelve |
|---|---|---|
| `mar.tscn` | Node3D | **Océano completo de una instancia**: `Ocean` + `MarLejano` + `Superficie` + `Volumen` enlazado (`superficie = ../Superficie`) |
| `superficie_agua.tscn` | Node3D | Réplica CPU de olas + marea, dueña del reloj `wave_time` |
| `volumen_agua.tscn` | Area3D | Dónde hay agua (BoxShape 200×80×200, tapa en y=+2) |
| `volumen_aire.tscn` | Area3D | Zona seca sumergida (8×4×8 = sala del demo) |
| `cuerpo_agua.tscn` | Node | Empuje/arrastre multi-cuerpo |
| `oxigeno.tscn` | Node | Apnea + ahogo + señales |
| `distorsion_submarina.tscn` | CanvasLayer | Post-proceso "estoy bajo el agua" |

**Adopción (con verificación, no a ciegas):**
- `ragdoll_character.tscn` → `Agua`/`Oxigeno`/`DistorsionAgua` ahora son
  **instancias** de los prefabs (mismos nombres, así no se rompe ninguna ruta).
- `IzaPlayer.tscn` → idem, y de paso gana `DistorsionSubmarina` (no la tenía).
- `demo_agua.tscn` → `Mar` entero es una instancia de `mar.tscn`;
  `Instalacion/Aire` es `volumen_aire.tscn` (posición (0,−11,−6)); los tres
  flotantes usan `cuerpo_agua.tscn` con **override de `densidad_cuerpo`**.

**Verificado:** `RESULTADO: TODO OK (7 fases, 17 comprobaciones)`, exit 0 ·
10 escenas `validate: valid:true` · playground del ragdoll sin errores ·
captura visual **idéntica** a la de antes de refactorizar.

**Gotchas de la formalización:**
- Un **override de propiedad en la RAÍZ de una instancia sí se guarda**
  (`densidad_cuerpo`, `position`, `superficie`); los HIJOS de una instancia no
  se pueden tocar desde el worker de heren (rechaza `own()` dentro de
  instancias a propósito) → para personalizar formas hay que usar *editable
  children* desde el editor. Por eso los defaults de los prefabs ya valen para
  el demo (8×4×8 = la sala, 200×80×200 = el mar).
- El código NO debe buscar estos nodos por nombre: siempre
  `WaterBody.buscar_en()` / `Oxygen.buscar_en()` (clase), así los prefabs se
  pueden renombrar al instanciar.
- Orden de hijos en `mar.tscn`: **`Ocean` antes que `Superficie`** — ella lee
  los shader globals (viento) que él empuja en el mismo tick.

### Pendiente

- **Cablear los prefabs en los mapas reales**: `maps/lobbyv2.tscn` (SM-13 +
  ragdoll) y la petrolera **siguen sin `mar.tscn` ni `volumen_aire.tscn`** —
  ahí no hay agua física. Con la formalización hecho, es arrastrar
  `src/water/nodos/mar.tscn` a la escena y colocar `volumen_aire.tscn` dentro
  del sumergible (aire del interior).
- Clip FP del rig de Iza (`fp_body_clip` solo está en el ragdoll) — ya no
  importa mientras Iza no sea el personaje.
- Red: volumen/superficie/oxígeno deben volverse server-authoritative.

---

## 🧹 LIMPIEZA Y REORGANIZACIÓN DEL REPO (2026-10-09)

Encargo: *"el repositorio es un desastre — ayúdame a organizarlo y propón basura
para borrar"* + *"sacar todo el código de Box3D a un repo dedicado"*. Todo medido
antes de borrar (**0 referencias = escenas + scripts + uid + `load()` + git history**),
commit por fase, tests entre fases. Resultado: 674 MB/16.309 ficheros →
estructura limpia, 5 commits de orden y 2 repos con escaneo de secretos activo.

### Qué se borró (`505b8da`, `2c274c4`)

| Basura de raíz (trackeada) | Código muerto (0 refs) | One-shots |
|---|---|---|
| `.DS_Store` · `battery.mtl` · `character_body_3d.gd` · `new_gd_script.gd` · `cyclops_settings.config` (0 B) · `test_capture.png` · `world.gltf`+`world0.bin` · 4 `.tmp` | Los 2 controladores viejos (`characterbody_jugador`, `interactibles/player`) · `GameSettings` (autoload fantasma: nunca estuvo en `[autoload]`) · `pause_screen` · `ui_barraVida` · `luces_fotometricas` (`src/import/` entero) · `c1_geo.tscn` · `src/ui/main_menu.tscn` (escena huérfana) · `src/shaders/agua1.gdshader` (**las texturas `agua1.png`/`agua1_nm.png` SÍ las usa el océano**) | 31 scripts `coneja`/fbx de `tools/` · `_bmad/` · `escenarios/` (vacía) |

**NO se tocó (parece muerto pero es feature SIN CABLEAR):** `Enemy.tscn`,
`DistractionSound.tscn`, `MetalImpactSound.tscn`, `post_process.tscn`,
`path_3d_rope.tscn` — 0 refs porque ningún mapa los instancia. Tampoco
`petrolera_jugable.tscn` (wrapper jugable del 6/10) ni `MiningFacility.map`
(hammerforge **sí** lee `.map`).

### Estructura nueva

- `scripts/` desapareció → `src/autoload/NetworkingManager.gd` + `src/menu/{MouseTracker,BackgroundManager,MenuAudioManager,MenuLanguageSystem}.gd` (`.uid` movidos junto, así los `uid://` sobreviven).
- `maps/prueba_*.tscn` → `tests/escenas/` · sueltos de `tools/` → `tools/diagnostico/`.
- `.gitignore`: fuera la regla obsoleta `AGENTS.md` (**SI se versiona**), dentro `.heren/` `.opencode/` `.hammerforge/` `*.orig`. Des-trackeados **55 ficheros** de caché/estado (`.godot/*`, autosaves de hammerforge, jsons de heren, memoria de opencode).
- Doc corregida: `World.tscn` no existe, `GameSettings` nunca fue autoload, los 2 controladores ya no existen, y los `.uid` **sí** se versionan (253 trackeados).

### 📂 Box3D → repo dedicado (decisión del General)

**Todo el código de Box3D fuera de Tripofobia** → **https://github.com/CerebroCanibalus/godot-box3d-engine** (público · GPL-3.0 · README con el posicionamiento *"no es un plugin simplón: instrumentaliza el motor entero"* · CONTRIBUTING/SECURITY/CoC (Contributor Covenant 2.1) · issue forms YAML + `config.yml` · secret scanning + push protection · tag anotado **`v1.0.0`** + release con la DLL de Windows x64).

- **Se movió:** `godot-box3d-src/` (172 trackeados), `patches/` (M2, M3), `PR_UPSTREAM/`, `build-and-install.bat` (ruta del addon actualizada → `..\Repositorio\addons\godot-box3d\bin`) y el `build/` de 416 MB (así **no hay que recompilar**).
- **Se queda aquí:** `addons/godot-box3d/` (runtime: `.gdextension` + DLL) y `tests/physics_benchmark/` (benchmark in-game).
- Ambos repos con **secret scanning + push protection activados** (estaban apagados).

### Bugs encontrados de paso

- **El menú cargaba un script que nunca existió:** `ServerBrowser.gd` no está en ningún commit de la historia → `load()` lanzaba SCRIPT ERROR en `setup_modules` y mataba el módulo. Guard con `FileAccess.file_exists` (`main_menu.gd`, commit `e56563c`) + warning explícito.
- **`isla_jugable.tscn` venía re-guardada de sesiones anteriores:** perdió sus `;` comentarios (recuperables con `git show 3027724:maps/misiones/isla_c2/isla_jugable.tscn`), ganó uids y **quitó la linterna inline**. Commit separado `0737723` por si hay que revertir.

### Gotchas nuevos (medidos)

- **`project.godot` por MCP = worker de heren con `ProjectSettings.set_setting` + `ProjectSettings.save()`** — heren NO tiene acción de escritura de settings (solo `autoload` de LECTURA y `shader_global`). El save deja exactamente 1 línea cambiada; verificar con `git diff`.
- **`heren.filesystem` solo implementa `action:"exists"`** — no lee ni escribe. Enumerar las tools disponibles con `Object.keys(tools.heren)` (animation, debug, filesystem, health, node, node_props, node_query, project, resource, scene, scene_script, shader, signal, ui, validate, visual).
- **El test del agua puede fallar 1 vez tras cambios grandes de disco** (ancla en `y=-9.92` en vez de hundirse): es **flaky de timing** — re-ejecutar antes de concluir regresión. Reintento → `TODO OK (7 fases, 17 comprobaciones)`.
- **Los `;` de un `.tscn` mueren en cada guardado** del editor/heren: la documentación de una escena no puede vivir solo dentro del `.tscn`.
- **Borrar `.godot/` obliga a re-importar ANTES de testear:** sin `global_script_class_cache.cfg` y sin `.imported/*.ctex`, los `class_name` (`WaterBody`, `Oxygen`, `RagdollRig`…) no resuelven y sale una **cascada de Parse Errors** (45 en el playground) que NO es regression real. Fix: `Godot --headless --path <proj> --editor --quit-after 12000` (escanea + reimporta) y re-ejecutar. Medido el 2026-10-09.

### Pendientes que dejó la limpieza

- [ ] **`src/menu/ServerBrowser.gd`**: crear el módulo del explorador (la UI ya está en `main_menu.tscn`; conecta contra `NetworkingManager`, descubrimiento UDP 7778). El guard avisa en cada arranque del menú.
- [ ] Audio del menú que falta: `audio/sfx/ui/dark_ambient.ogg` y `heavy_breath.ogg` (los pide `MenuAudioManager.gd`) + animación `horror_idle` inexistente en el AnimationPlayer del menú.
- [ ] `rigid_body_3d.tscn` apunta a `res://scripts/projectile.gd` (ruta inexistente de siempre): el nodo corre **sin script**; decidir si se re-apunta a `src/interactibles/projectile.gd`.
- [ ] ¿La linterna de la Isla era descartable? Revisar el diff de `0737723`.
- [ ] Compactar AGENTS.md (pasa de 10k tokens — pedir permiso).

---

## 🎵 AUDIO AMBIENTAL POR ZONAS — `AmbienteAudio` (2026-10-09)

Encargo: *"sistema de audio ambiental configurable por mapa, encapsulado en un solo
nodo, muy modular — por zona soundscapes enteros, variación, fade in/out entre tracks;
y que se puedan poner varios nodos en la misma escena (ej. tormenta sobre el ambiente)"*.

### Decisiones del General

| # | Decisión |
|---|---|
| A1 | Zonas por **math puro** (sin `Area3D`) **con visualización en el editor** (gizmos propios) |
| A2 | Ducking **manual** vía API (`atenuar(db, s)`), sin sidechain ni compresor |
| A3 | Audio **solo `.ogg`**, usar los que ya hay en el repo |
| A4 | Primer mapa: **submarino** = `maps/misiones/lobby/lobbyV2.tscn` (SM-13) + `audio/music/ambience/submarino/oxido.ogg` |

### Contexto medido (2026-10-09)

Cero audio en mapas: 0 buses (solo `Master`), 0 nodos de audio en `maps/**`, 0
soundscapes. 3 `.ogg` existen (`oxido`, `la edad dorada`, `el mar rojo`) con **0
referencias**; `rugosis.flp` y `negro-corazon.flp` sin exportar. `MenuAudioManager`
pide 2 `.ogg` inexistentes. El patrón zona-`Area3D` más cercano es el del agua (sin cablear).

### Arquitectura — `src/audio/`

Prefab `ambiente_audio.tscn` (Node3D + script; los hijos se generan en runtime, la
escena es solo raíz):

| Archivo | Clase | Papel |
|---|---|---|
| `ambiente_audio.gd` | `AmbienteAudio` | Motor: buses, pool de players, mezcla por zonas, gizmos, overlay F3 |
| `sound_capa.gd` | `SoundCapa` | 1 capa: pool de `.ogg` + pitch/vol aleatorio + fades |
| `sound_scape.gd` | `SoundScape` | Paisaje completo = `Array[SoundCapa]` |
| `sound_zona.gd` | `SoundZona` | Forma (esfera/caja) + `Curve` + caída → peso 0..1 |
| `demo/demo_audio.gd` | — | Test headless automático (PASS/FAIL por fase) |

**Modelo de mezcla (sin zona "dominante"):** TODAS las zonas aportan peso
simultáneamente. Peso = distancia fuera de la forma → muestrea la `Curve` a lo largo
de `caida` (0 = dentro, 1 = final de caída). Cada `SoundScape` activo es un *handle*
con sus capas moviéndose a `objetivo = base × peso × duck × volumen_instancia` con
fade exponencial `1 - exp(-delta/tau)`, `tau = fade/3` (estable a cualquier FPS).
Crossfade entre soundscapes = dos handles vivos con pesos opuestos. **Multi-instancia:**
mismo `grupo` comparte bus agrupador; grupos distintos se **apilan aditivamente** (la
tormenta nunca corta el ambiente del mapa).

**Buses (runtime, `@tool` NO toca AudioServer):** `Master ← <grupo> ← <nombre-nodo>`,
creados en `_ready`, destruidos en `_exit_tree` con refcount `static var` por grupo.

**Gizmos:** hijo `GizmosZonas` con `ImmediateMesh` (círculos/cubo de aristas, 2 tonos:
forma + caída), regenerados con throttle 0.25 s comparando firma de las zonas.
**Sin `owner`** → nunca se guardan dentro del `.tscn`.

### Fases

| Fase | Contenido | Estado |
|---|---|---|
| A+B | buses + recursos + motor (capas, fades, zonas math, curvas) + gizmos + overlay F3 + demo headless | ✅ **30/30 comprobaciones** (2026-10-09) |
| C | one-shots con peso/cooldown, rotación de tracks, semilla por partida | ☐ |
| D | reverb/lowpass por estado de zona, snapshot al pausar, ducking desde gameplay | ☐ |
| E | ~~submarino~~ ✅ · isla → petrolera (falta exportar `negro-corazon.flp`) | ⏳ |

**Fase E — submarino CABLEADO (2026-10-09):** `lobbyV2.tscn` → hijo
`AmbienteSubmarino` (prefab instanciada en (19.8, −1.5, 0), zona CAJA
27×9.5×7 m + caída 6 m ajustada al AABB real del SM-13 medido con worker)
+ recurso compartible `src/audio/soundscapes/submarino.tres` (capa
`oxido.ogg`, −6 dB, fades 2/3 s). Smoke: 0 errores, exit 0.

### Gotchas medidas (NO volver a tropezar)

- **`heren.validate` → `reload_err=22` es FALSO POSITIVO, no parse error.**
  22 = `ERR_ALREADY_IN_USE` (`ERR_PARSE_ERROR` = **43**). Le pasa a
  **cualquier `@tool` + `class_name` con instancia viva en una escena
  abierta** — confirmado con bisect (mismo script OK → 22 al adjuntarlo a
  escena abierta) y con `atmosfera.gd` (preexistente, idéntico 22).
  La verdad la da la CLI: `Godot --headless --path <proj> --check-only -s
  res://ruta.gd` (exit 0 = limpia) y el test de runtime.
- **Leak de 4 objetos OGG al salir en HEADLESS es del ENGINE, no del
  sistema:** cualquier `AudioStreamPlayer` con `.ogg` reproduciéndose al
  hacer quit en headless (driver de audio dummy) reporta `Leaked instance:
  AudioStreamOggVorbis/OggPacketSequence/...`. Medido con player estándar
  de Godot puro (cero código nuestro) → 4 leaks; **con render real →
  0**. No arreglar: es ruido del test.
- **`ogg.loop = true` en runtime ya NO se usa** (aunque el leak no era por
  eso): el loop es manual `finished → play()` en
  `AmbienteAudio._replay_si_termino()` — más un guard de `stream != null`.
- **`Array[X]` no acepta un literal `[a]` sin tipar**: `nodo.set("zonas",
  [zona])` falla **en silencio** (queda `[]`). Hay que declarar
  `var zonas_t: Array[SoundZona] = [zona]` y asignar eso. El `get_prop`
  devolvió `value: []` — siempre verificar tras guardar.
- **`ctx.instance_scene()` de heren falla en silencio** (`ran=true`, logs
  vacíos, nada añadido). Usar `load(...).instantiate()` + `owner` a mano.
- **Workers inline de `scene_script` fallan con `reload_err=43`** si la
  lógica es larga: escribirlos a `.heren/tmp/*.gd` y pasar `script_path`
  (siempre con `--check-only` antes).
- **`ScriptServer` NO existe en GDScript** (`Identifier not declared`);
  no sirve para consultar clases globales.
- **Un worker que llama `AudioServer.add_bus()` corre en el PROCESO DEL
  EDITOR** y puede persistir el bus en `default_bus_layout.tres`
  (contaminó el repo con `BusExp2`; borrado). Nunca crear buses desde un
  worker — eso es trabajo del juego en runtime.
- `play()` dentro de `_initialize()` de un `SceneTree` script falla
  (`Playback can only happen when a node is inside the scene tree`):
  crear nodos en el primer frame, no en `_initialize`.

## 🌤️ ATMOSFERA — cielo, soles, nubes y rayos (2026-09-28)

Sistema canonico de clima, **preconfigurado por nivel** (sin ciclo dia/noche ni
transiciones). Todo el cielo y toda la niebla de un mapa viven DENTRO de un nodo:

`src/weather/atmosfera.tscn` → `Atmosfera` (`atmosfera.gd`, `@tool`)
├── `WorldEnvironment`  ← HIJO: este nodo es el DUEÑO UNICO del cielo
└── `Precipitacion`     ← GPUParticles3D, emisor que sigue a la camara

**NO dejar el `WorldEnvironment` del mapa**: Godot se queda con el PRIMERO
REGISTRADO (`world_environment.cpp` → `get_first_node_in_group`) — quien manda
depende del orden del arbol, silenciosamente. `_avisar_competicion()` lo detecta
y avisa una sola vez (NO lo borra: quitarle la Environment a un mapa es destructivo).

- Preset: `AtmosferaPreset` → `resources/clima/petrolera.tres`
- Cielo: `src/shaders/sky_alien.gdshader` (dos soles + KH)
- La `DirectionalLight3D` la pone el MAPA (`Sol` en la raiz). El script solo la
  LEE (`basis.z`) para pintar el disco del sol primario → disco y sombras casan
  sin sincronizar dos cosas a mano.
- `maps/misiones/c1/c1.tscn` tiene su cielo viejo embebido, pero **se va a
  eliminar** → no migrar.

### GOTA — `PROPERTY_USAGE_SCRIPT_VARIABLE` da 0 aciertos en Godot 4.7

Enumerar las propiedades de un `Resource` con script filtrando por
`int(p.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE` (4096) **no funciona**: las
exportadas vienen con `STORAGE|EDITOR` (6) y ese bit no aparece por ningun sitio.
Usar `PROPERTY_USAGE_STORAGE` (2) + denylist (`script`, `resource_*`).

**Bug medido:** la firma de refresco salia con solo la direccion de la luz
(34 chars en vez de 2467) → tocar el preset **no refrescaba nada** y habia que
correr el juego para verlo. Ante una firma VACIA se re-aplica igual: mejor gastar
que dejar el cielo muerto.

### GOTA — `sun_a_direccion` NO existe: es `sun_a_direction`

El script escribia `sun_a_direccion`; el shader declara `sun_a_direction` (ingles).
El guard `_tiene()` lo descartaba **sin avisar** → disco del sol primario clavado
en el default `(0,1,0)`, a plomo, mientras la luz venia de `Sol`.
`get_shader_parameter()` de una clave inexistente devuelve `null`, **no** error.

### Refresco en vivo del EDITOR

`_aplicar()` solo se llamaba en `_ready` (una vez al abrir) y en el setter de
`preset` (solo si se REASIGNABA el recurso). Ahora `_process` en editor, cada
`REFREJO_EDITOR = 0.1 s`, compara una firma (73 props del preset + props del
nodo + direccion de la luz) y re-aplica SOLO si ha cambiado. En editor **no se
sigue la camara** — moveria el emisor cada frame y dejaria la escena sin guardar.

### Nubes — UN SOLO sistema Kelvin-Helmholtz

Antes convivian KH + nubes de referencia en el MISMO shader, con tres familias de
nombres (`clouds_*`, `kh_*`, `nubes_*`). `clouds_weight = 0` solo las OSCURECIA,
no las apagaba, y `_clouds_amount *= 1 - _kh_amount` las dejaba enteras donde la
KH no cubria (sobre todo cerca del horizonte) → **dos estilos en un cielo**.

Ahora: **15 uniforms `nubes_*` en espanol**, iguales en shader, preset y script.
Borrados `clouds_*` y `kh_*`. `petrolera.tres` traia `nubes_direccion = -0.255`
(rango viejo de la referencia) y `nubes_velocidad = 0` (congelaba la capa KH):
reseteados a `0.13` / `2.0`.

**Pendiente:** `petrolera.tres` tiene `precipitacion = 0` (NINGUNA) — el
anti-culling esta, pero no hay nada que se vea hasta que se active.

---

## 🦠 INFECCIÓN NIEBLA ROJA — plan (2026-10-09)

Plan completo (Fase 0, sin implementar): **`meta/docs/Infeccion_Niebla_Roja.md`**.
Resumen: plasta blanquecina/roja con agujeros Voronoi y grumos = shader sobre
**parches procedurales por raycast** (`src/infeccion/`, patrón `src/water/`).
Decisiones del General: **D-I1** visual reactiva SIN spread (cero red) ·
**D-I2** `Atmosfera` es DUEÑA de los globals de viento (**HECHO 2026-10-09**:
la racha/rumbo se movieron de `ocean.gd`; Ocean LEE si hay Atmosfera y si no,
fallback — 5 tests CLI verdes: 2 `--check-only` + `AGUA_TEST` 17/17 + smoke
petrolera + `tests/viento/test_viento.tscn` 5/5) · **D-I3** solo entorno estático.
Cero modelos 3D externos; LAS 4 texturas con placeholders (§7 del plan:
`agua1.png` / `agua1_nm.png` / GradientTexture2D — cero ficheros nuevos) +
4 .ogg. **`Decal` de Godot 4.7 NO acepta shader custom** (docs leídas): solo
relleno estático, nunca núcleo del efecto. **Descubierto en la Fase 1:**
`petrolera.tscn` NO tiene controlador `Ocean` (solo `MarLejano`) — su mar
recibe viento de `Atmosfera` desde esta fase; hook de marea sin cablear
(preexistente). `tests/viento/` está SIN COMMITEAR.

---

## 🌍 WORLDBUILDING — Reglas del universo

### El Planeta
- **NO es la Tierra.** Planeta acuoso distinto: ~70% agua, archipiélagos, ciudades flotantes, plataformas marítimas.
- Continentes propios con nombres, historia y geografía independientes.
- Civilizaciones humanas con estética **Barroco Futurismo**: ornamento ibérico + tecnología avanzada + mestizaje cultural.
- La sociedad es **mayoritariamente femenina** tras una guerra devastadora (hombres murieron en combate).

### Sistema político — Gran Iberia
- **Gran Iberia NO es feudal ni capitalista.** Es un **Estado socialista** nacido de la revolución de los pueblos íberos que derrocó a las monarquías.
- No hay nobleza feudal tradicional — las casas nobles de Mérita fueron abolidas tras la conquista.
- El servicio militar es un deber cívico, no un privilegio de clase.
- Los rangos en La Carabela reflejan entrega, no jerarquía de sangre.
- La estética Barroco Futurismo existe A PESAR del sistema socialista — es un legado cultural, no una estructura de poder.
- Los personajes vienen de familias trabajadoras, no de linajes nobles (salvo excepciones justificadas).

### Geografía — Continentes

| Continente/Región | Descripción |
|-------------------|-------------|
| **Efórobos** | Continente de donde vienen los íberos. Tierra de origen de Gran Iberia. |
| **Nepoleés** | Continente norteño, separado del resto por aguas heladas. |
| **Ostanía** | Continente sureño, clima más cálido. |
| **Mérita** | **Continente conquistado** por Gran Iberia. Aquí se desarrolla la mayor parte del conflicto. Aquí se originó la Niebla Roja en la **Zona Muerta**. |
| **Protosia** | Isla casi inexplorada al noreste. Poblada por civilizaciones menores o desconocida por completo. |
| **Zona Muerta** | Zona del planeta casi inexplorada donde las condiciones de vida son inhabitables. Hay teorías de que la Niebla Roja podría venir de ahí, pero es completamente un misterio intencional. Nadie ha vuelto de explorarla. |

**Reglas para el lore:**
- La geografía es completamente inventada — NO usar paralelos directos con la Tierra (no decir "tipo México", "tipo Japón", etc.). En cambio, decir "parábola de" + inspiración cultural real.
- Mérita es el continente principal del conflicto. Sus culturas indígenas son las que fueron conquistadas por Gran Iberia.
- La Zona Muerta es el origen propuesto de la Niebla Roja, pero NO se confirma. Es un misterio Lovecraftiano — el miedo a lo desconocido.
- Protosia puede ser hogar de civilizaciones menores o tener su propia cultura sin conquistar.

### Atmósfera — "Sentirse humano en Marte"
- **Evitar el factor "hogar."** Este mundo NO se siente como casa. Es extraño, hostil, lejano. Como visitar Marte.
- La irónia central: en un mundo que NO es el nuestro, los personajes se sienten **más humanos que nunca**. La alienación del entorno resalta la calidez de los vínculos.
- El planeta no tiene por qué ser comprensible. Hay cosas que no se explican, que simplemente **son**. No todo necesita lore — lo desconocido genera terror y asombro.
- Cada personaje carga con la sensación de "esto no es mi mundo, pero aquí es donde tengo que estar". Ninguno eligió estar aquí. Todos eligieron **quedarse**.

### Identidad cultural del juego
- **Mensaje central:** Esperanza en la crisis de la hispanidad. Los personajes luchan POR algo, no contra alguien.
- **Contra el feminismo** como ideología, **sin desmeritar a la mujer**. La fuerza femenina se celebra como madre, guerrera, protectora — NO como víctima ni como antagonista de lo masculino.
- Cada personaje es un arquetipo cultural hispano (no genérico), con lore personal que conecta con su especie animal.

### Personajes — Reglas de creación
- **10 personajes** (todos en `meta/docs/personajes/`)
- **Especies:** Rata, Coneja, Shiba, Zorra, Zorrillo, Oveja, Tlacuache, Murciélago, Rana, Llama
- **Todos:** Mujeres antropomórficas, menores de 40 años, each una representa una faceta del hispano caribeño/hispanoamericano.
- **Edades:** Todas jóvenes (18-38) — fuerza, vitalidad, pero con experiencia suficiente para ser creíbles como combatientes.
- **Lore:** Personal, irreverente, amoroso pero inusual. Cada una lucha por algo concreto (familia, pueblo, promesa, venganza justa, fe, etc.).
- **Objeto exclusivo:** Define el rol en gameplay. Conexión cultural directa.
- **Estilo visual:** Barroco Futurismo — ornamento excesivo + funcionalidad militar.
- **Frase icónica:** Corta, memorable, que refleje personalidad.
- **NO mascotas terrestres.** Todos los animales son antropomórficos (personajes). Si hay mascotas/compañeros, deben ser criaturas alienígenas del planeta — nada de perros, gatos, loros, etc.

### Sistema de Rangos de La Carabela
La Carabela es una **misión católica de exterminio**, no un ejército. Sus miembros son **voluntarias**. La misión tiene múltiples propósitos: destruir Colmenas, proteger sobrevivientes, entender la Niebla, mantener la fe.

**Rangos jugables** (nuestros 10 personajes):
| Rango | Función |
|-------|---------|
| **Madre** | Senior de misión. La que las demás acuden. Voz de experiencia. |
| **Hermana** | Miembro de pleno derecho. Ha tomado sus votos. |
| **Postulante** | En período de prueba. Acompañada siempre. |
| **Conversa** | Estuvo expuesta a la Niebla y sobrevivió. Conoce al enemigo desde dentro. |

**Rangos fuera del juego** (personajes off-screen que dan órdenes):
| Rango | Función |
|-------|---------|
| **Superiora** | Autoridad máxima de La Carabela. Decide estrategia y asigna misiones. Nunca aparece — solo se intuye que existe. |

**Reglas:**
- No hay rangos de combate. Todas pueden pelear, pero el rango mide entrega, no capacidad letal.
- Los rangos son por entrega, no por antigüedad.
- La Conversa es el rango más inquietante — puede que todavía escuche la Niebla.
- En otras naciones (población equilibrada), los rangos son mixtos y tradicionales.

### Estructura de cada ficha de personaje
```
## Identidad → Nombre, especie, género, edad
## Apariencia → Traje, rasgos, color
## Objeto Exclusivo → Nombre, tipo, función
## Stats Base → Tabla + bonificación de especie
## Lore → Afiliación, rango, historia, relaciones, "por qué personal"
## Personalidad → Rasgos, frase icónica, comportamiento
## Gameplay → Estilo, sinergias, counters
## Diseño Visual → Concepto, paleta, elementos barrocos
## Notas de Diseño → Ideas sueltas
```

---

## 🚨 REGLA DURA — LOS HUESOS FÍSICOS SON DATOS DE ESCENA (2026-11-03)

> **Ni un solo `PhysicalBone3D` (ni su `CollisionShape3D`, ni su
> `transform`, `body_offset`, `joint_offset`, `mass`, `joint_type` ni sus
> `joint_constraints`) se crea, calcula ni ajusta POR CÓDIGO en runtime.
> Todo eso va en la ESCENA (`.tscn`), como en
> `src/ragdoll/scenes/ragdoll_character.tscn`.**

**Por qué (medido, no por gusto):** el runtime que creaba los huesos en
`RagdollSkeleton` dejaba la escena **sin datos**: invisible en el editor,
sin `body_offset`/`joint_offset` correctos, y con el cuerpo y el ancla del
joint en sitios que no son la anatomía real. El resultado medido fue un
ragdoll que se caía de cabeza (columna invertida, cabeza 0,55 m por debajo
de la pelvis) y una malla deformada.

**El protocolo (idéntico al de la referencia):**

```
Shiba (Node3D, ragdoll_character.gd)
├── Physical                        ← instancia del GLB (editable)
│   └── metarig/Skeleton3D          ← los PhysicalBone3D son SUS HIJOS
│       ├── <mallas del modelo>
│       ├── Physical Bone spine     ← PhysicalBone3D + su CollisionShape3D
│       │   ├── transform      = rest del hueso con el cuerpo a MEDIA HUESO
│       │   ├── body_offset    = offset del cuerpo en espacio de HUESO
│       │   ├── joint_offset   = body_offset⁻¹  (el ancla va a la CABEZA)
│       │   ├── mass, joint_type, joint_constraints/*
│       │   └── CollisionShape3D   ← la forma, centrada en el cuerpo
│       └── ... (21 en total)
├── Animated                        ← instancia del GLB (visible = false)
├── Anim (AnimationPlayer + AnimationTree)
└── CameraPivot, HUD, Agua, ...
```

**Quién hace qué:**

| Pieza | Quién | Qué hace |
|---|---|---|
| `PhysicalBone3D`, colliders, offsets, masa, tipo de joint | **LA ESCENA** | datos, versionables, visibles en el editor |
| `RagdollSkeleton` | runtime | **solo** recoge los cuerpos ya presentes, arranca `physical_bones_start_simulation()` y normaliza la máscara de colisión |
| `RagdollMotor` (PD) | runtime | el torque que lleva los cuerpos a la pose de la animación |

**El simulador NO se crea:** lo crea Godot como hijo del `Skeleton3D`
(`@PhysicalBoneSimulator3D@N`, nombre autogenerado ⇒ **se busca por TIPO,
nunca por nombre**). Con el simulador como hijo del esqueleto, Godot recorre
el subárbol del esqueleto buscando los `PhysicalBone3D` y los enlaza
(`PhysicalBoneSimulator3D::_pb_start_simulation`); por eso tienen que estar
**authorados como hijos del `Skeleton3D`**.

**Herramienta de autoring (se ejecuta UNA VEZ, no en runtime):**
`.heren/tmp/autorar_huesos.gd` escribe los bloques `[node ...]` y
`[sub_resource ...]` de los 21 huesos en el `.tscn` con los mismos valores
que calcularía el editor de Godot (`PhysicalBone3D::update_offset`).
Equivale a `RigForge` pero para la ESCENA.

**Al tocar un rig nuevo:** generar el `.tres` del rig → autorar los huesos
en la escena → NO tocar el runtime. Si el runtime necesita saber algo de
los huesos, se lee (`get_bone_id()`, `mass`, `get("body_offset")`), no se
escribe.

---

## ðŸ¦´ SHIBA â€” ragdoll del jugador (2026-11-03)

`src/player/shiba_player.tscn` (24,6 KB) Â· `shiba_rig_config.tres` Â· `shiba_anim.tres` Â·
`tools/ragdoll_playground` (test canonico) · capturas en `tests/ragdoll/shots/`.

### Arquitectura

| Pieza | DÃ³nde | QuÃ© es |
|---|---|---|
| Instancias del GLB | `Physical/` + `Animated/` | La fÃ­sica y la animaciÃ³n, por separado (doble esqueleto) |
| `Anim/` | raÃ­z | `AnimationPlayer` + `AnimationTree` (`root_node = "../.."`) |
| (escena) | `Physical/metarig/Skeleton3D` | Los **21 `PhysicalBone3D` AUTHORADOS**, con su collider, `transform`, `body_offset`, `joint_offset`, masa y tipo de joint (ver §**REGLA DURA**) |
| `shiba_rig_config.tres` | datos | Nombres, masas, lÃ­mites de cono, clips, cadenas IK |
| `shiba_anim.tres` | datos | 11 clips con las rutas reapuntadas al esqueleto animado |

### GOTA â€” `AnimationTree.active` NO se serializa

Es una propiedad de **solo runtime**: al cargar la escena el Ã¡rbol nace **APAGADO** y
la animaciÃ³n no llega al esqueleto (medido: todos los huesos a 0Â° de su pose de reposo).
Hay que activarlo en `_ready()`.

### GOTA â€” el `root_node` del AnimationMixer tiene que ser un ANCESTRO

`root_node = "Animated"` â†’ `invalid root_node path` (lo rechaza). Con el Ã¡rbol en el
subnodo `Anim/`, el `root_node` es `"../.."` (la raÃ­z de la escena) y las pistas llevan
la ruta completa `Animated/metag/Skeleton3D:<hueso>`.

### GOTA â€” la cadena de cuerpos fÃ­sicos tiene que ser COMPLETA

El joint de un `PhysicalBone3D` se crea contra el cuerpo del **PADRE** del hueso: si el
padre no tiene cuerpo, **el joint no se crea** y el hueso queda como un cuerpo suelto
(no tira de sus hijos). En el Shiba faltaban **5** (`spine.001/002/004`, `shoulder.L/R`)
â†’ los brazos iban **sueltos del pecho** (por eso el antebrazo no seguÃ­a al brazo).


### GOTA â€” el PD tiene que aplicar TORQUE, no velocidad

Escribir la velocidad angular de cada hueso por separado hace que **cada articulaciÃ³n
pelee con el PD**: el solver de joints proyecta las velocidades y el PD las sobrescribe
â†’ la cadena se embala y el personaje sale disparado (medido: pelvis de 0,46 m a 13,6 m
en 5 s; con `k=8000` llegÃ³ a 28 m).

- `PhysicalBone3D` **no hereda de `RigidBody3D`** (extiende de `PhysicsBody3D`) y **no
  tiene `apply_torque()`** â†’ usar `PhysicsServer3D.body_apply_torque(rid, torque)`.
- `PhysicsServer3D.BODY_PARAM_INERTIA` **sÃ­ existe en Box3D** (medido) â†’ el torque se
  calcula como `I Â· Î±` en el eje local del cuerpo.
- El error de orientaciÃ³n debe ser **axis-angle**, no euler: el euler reparte el Ã¡ngulo
  entre los tres ejes y el vector **no apunta en la direcciÃ³n real**.
- Estabilidad a 60 Hz: `rigidez < 3600` (Ï‰_nÂ·dt < 1). Con 8000 el sistema es inestable.
- Tope de velocidad angular obligatorio (sin Ã©l un frame da 40 rad/s = latigazo).

### GOTA - la masa es del VOLUMEN; el SOPORTE del hueso es ganancia del PD

La masa de cada cuerpo va por su **volumen**: la suma es el peso real del
personaje (50 kg). Lo que un hueso **SOPORTA** va en `pd_gain` (el forge la
reparte proporcional a la carga, `pd_gain_max = 12`). Meter lo soportado en
la masa -> el ragdoll pesaba **216 kg** e inercia descolocada (medido).
Limites de cono: **180/180** (como la referencia) - el cono no debe pelear con el PD.

### GOTA â€” `_anim_pose_cache` se CONGELA

El cache se llena con la seÃ±al `modification_processed` del IK; con **influencia 0** el
IK no escribe nada y **la seÃ±al no se dispara** â†’ el cache se queda en la pose del
**primer frame** (la de reposo) y el PD apuntaba ahÃ­: el torso iba bien (el clip IDLE no
mueve la columna) pero **los brazos se quedaban en T** (el IDLE los baja 59Â°).
â†’ Usar la pose **actual** del esqueleto animado, salvo que el IK estÃ© activo.

### GOTA â€” el `AnimationTree` reproducÃ­a `grab_middle` en reposo

El BlendSpace `grab_dir` del rig de la coneja mezclaba poses de **agarre**; para el
Shiba son las de **inclinaciÃ³n** (`lean_back` / `IDLE` / `lean_forward`).

### ðŸ› ï¸ USAR LAS HERRAMIENTAS DEL REPO (no escribir sondas a mano)

| Herramienta | Para quÃ© |
|---|---|
| `tools/body_debugger` | Tabla por hueso (fÃ­sico vs animado) con la columna **`rest`** que clasifica el bug. Es el instrumento para diagnosticar el ragdoll |
| `tools/ragdoll_playground` | Banco con telemetrÃ­a (pos, dXZ, vel, angvel) |
| `tools/active_ragdoll_reference` | El proyecto de referencia del que se portÃ³ TODO (PD, lÃ­mites 180/90, jerarquÃ­a de la escena) |

### Estado medido (2026-11-03)

- El personaje **se sostiene de pie**: pelvis ~0,7-0,9 m y columna erguida
  (`up ~ +1` en `spine`), incluso soltado desde 1,1 m (cae, el muelle lo
  endereza y se queda de pie). Capturas: `tests/ragdoll/shots/`.
- Test automatico: `tools/ragdoll_playground` con `PG_TEST=1`.
- Joints correctos tras crear los cuerpos **en runtime dentro del simulador**
  (padre antes que hijo) - ver "GOTA - el joint de PhysicalBone3D".
- Masas = volumen (suma 50 kg), `pd_gain` por carga (spine = 13x) - ver
  "GOTA - la masa es del VOLUMEN".
- Frames consistentes: el PD trabaja en MUNDO; el espejo convierte a relativa
  del esqueleto fisico (`get_bone_global_pose` NO es el mundo).

### Pendiente

- El **hombro** (clavicula) sigue con ~95 grados de error de *twist* (el clip
  IDLE no la mueve y el PD no la gira; visualmente va bajo la armadura).
- Soltada **desde el aire**, la caida aplasta la pose; el spawn real es de pie
  en el suelo y ahi se sostiene.
- La cabeza gira con la camara y la 3a persona funciona (tecla V).

---

## 🦴 ESQUELETO CANÓNICO DEL SHIBA (2026-11-04)

**Motor:** `project.godot` volvió a **`3d/physics_engine="Box3D Physics"`** (estaba
en `Godot Physics`, sin commitear). Toda la doc y los parches M2/M3/H2 son de Box3D.

**Regla:** un `PhysicalBone3D` se pone porque el hueso **SOPORTA** o **COLISIONA**.
Los demás son **puentes** (sin cuerpo): el joint salta al ancestro con cuerpo.

| Cuerpo | Hueso del modelo | Forma | Joint | Masa |
|---|---|---|---|---|
| pelvis | `spine` | Box | raíz | 6.0 |
| pecho | `spine.003` | Capsule | 30/20 | 5.0 |
| cabeza | `head` (antes `spine.006`) | Capsule | 35/45 | 3.0 |
| brazo | `upper_arm.L/R` | Capsule | 70/40 | 1.2 |
| antebrazo | `forearm.L/R` | Capsule | 120/20 | 1.0 |
| mano | `hand.L/R` | **Sphere r=0.06** | 40/20 | 0.4 |
| muslo | `thigh.L/R` | Capsule | 50/30 | 4.0 |
| espinilla | `shin.L/R` | Capsule | 120/20 | 3.0 |
| pie | `foot.L/R` | **Box alineada al MODELO** | 30/15 | 1.2 |

**Total 15 cuerpos, 35,6 kg** (piernas 16,4 · tronco 14 · brazos 5,2).

**Quitados (7):** `spine.001/.002/.004/.005` (7 vértebras → 3 cuerpos) y
`shoulder.L/R` (95° de twist y 2 restricciones de más). **Añadidos (2):**
`foot.L/R` con caja de planta — antes el personaje se apoyaba en la **punta de
la espinilla** (`shin.L` tenía ESFERA r=0.11 y `shin.R` cápsula: colliders
asimétricos). **Renombrado:** `spine.006` → `head` en el **GLB** (nodo),
`shiba_anim.tres` (5 tracks), `shiba_rig_config.tres` y la escena.

**Medido (playground, Box3D, 900 frames):**

| Métrica | 19 cuerpos | 15 cuerpos |
|---|---|---|
| `up_col` | 0.901 (peor 0.730) | **0.969 (peor 0.890)** |
| `omega` máx | 13.03 rad/s | **4.38 rad/s** |
| error máx | **179.8°** (`spine.005`) | **96.0°** (`foot.R`) |
| columna | 23 / 27.6° | **13.0 / 22.1°** |
| brazos | 45–147° | **4.3–7.4°** |
| piernas | 4.3 / 16.3° | **4.6 / 5.2°** |
| patinaje | +0.34 m/s | **+0.03 m/s** |

**También:** `RagdollSkeleton` ya **NO** activa la auto-colisión (`mask |= 2`):
la máscara de la escena (5 = mundo + interactuables) manda. Se acabó la sopa de
excepciones por AABB. Y se quitó el `print("[MOTOR] ...")` que escribía **una
línea por tick** (363 líneas en 15 s).

**Hecho después (2026-11-04, fase 1):**
- **Foot lock:** si el pie toca suelo (raycast 0.18 m, máscara mundo), su
  objetivo es su **propia pose física** → el servo no pelea con el suelo. El
  error máximo de ~100° que queda es del **vuelo** (el clip levanta el talón),
  no del apoyo.
- **Brazo:** la dirección se mide con las posiciones **físicas** (hombro y
  mano), no con el maestro estático. Medido: la mano que agarra sube
  **+0.258 m** (antes +0.039) y la que no agarra se queda (-0.027).
- Velocidad andando **0.55 → 0.65 m/s**; el pie pasa de **+0.03** (patinaba) a
  **−0.23** (se planta y el cuerpo pasa por encima).

**Pendiente (medido, no supuesto):**
- `_base_de_objetivos()` sigue **sin llamarse**: el brazo ya no depende de él,
  pero el maestro sigue fijo en el mundo para el resto del clip.
- El `shiba_rig_config.tres` **sigue listando 19 huesos** (física duplicada que
  el runtime ignora). La verdad es la escena.
- ~~`tests/ragdoll/shiba_test`~~: **borrado 2026-11-05** (el `.gd` estaba vacio y el `.tscn` instanciaba el `ragdoll_character.tscn` viejo). El test canonico es `tools/ragdoll_playground`.

**Fase 2 (2026-11-04): ley única + `CharacterBody3D`.**
- `RagdollMotor`: **UNA ley**, servo en cadena con error RELATIVO al padre y
  quaternion siempre. Se probó el absoluto y **falla**: `hand.R` a 90° (la mano
  no tiene track y perseguía una orientación de mundo mientras el antebrazo se
  movía). k=4000, c=80, tope 40 rad/s, aceleración **20000** (con 4000 el pecho
  se iba a 37° cuando el brazo estira).
- `CharacterBody3D` **`Logic` HERMANO** del ragdoll (no cambia la jerarquía):
  autoridad **horizontal** con `move_and_slide`. El ragdoll lo sigue por
  **teleport del delta** (visual); el `TimeScale` del ciclo de paso cancela el
  avance y los pies parecen plantados.
- Medido: **dXZ 3.37 m en 3 s = 1.12 m/s** (objetivo 1.1); `up_col` 0.968;
  columna 9.3°, muslo 8.8°, espinilla 3.0°; pecho 24.6° durante el estirón del
  brazo (reacción). El máximo de 92° es `hand.R` (vuelo/pre-alineación).
- **Suelo (fase 3):** la cápsula **no lleva gravedad**; la altura la fija un
  **raycast al suelo** (`_suelo_logic`) **5 cm por encima**. Así no penetra el
  `Floor` (1 cm dentro trababa `move_and_slide`: 6 contactos con normal UP,
  velocidad conservada y posición quieta) y las rampas/escalones los sube el
  fondo redondeado de la cápsula. El salto sigue siendo del ragdoll.

**Fase 4 (2026-11-04): escaleras medidas + el pecho, cerrado.**

- **`tests/ragdoll/escaleras_test.tscn`** (nuevo test canónico de desniveles:
  peldaños de **20/30/40 cm**, `tests/ragdoll/escaleras_test.gd`). Resultado:
  **PASS 3/3, exit 0**.
- **STEP ASSIST** en `_actualizar_logic`: con `velocity.y = 0` la cápsula **NO
  sube escalones** (se quedaba pegada a la cara del peldaño de 20 cm, a 0.25 m).
  El redondeo solo trepa si algo la empuja hacia abajo. Ahora la altura se
  decide con **dos rayos**: centro y **delante** (`STEP_SONDA = 0.32`) en la
  dirección de marcha, y si el de delante sube ≤ `MAX_PASO = 0.45` se sube de
  golpe; al bajar se interpola (`BAJADA_TAU = 14`).
- **El ragdoll sube Y baja con la cápsula** (`_seguir_logic`): antes solo se
  teleportaba en XZ y con los peldaños **se quedaba a 1.15 m flotando**. Sube
  seco (≤ `MAX_PASO`/tick), baja suave y **solo apoyado**; el offset
  pelvis↔cápsula se **calibra solo** (`_offset_pelvis`, 0.75).
- **Pecho (`spine.003`) — cerrado como COMPROMISO, no como bug abierto.** El
  máximo global del playground es **transitorio** (el objetivo del brazo salta
  65°): el playground ahora reporta el error **por fase**. Medido:

  | Palanca | Pecho | Hombro | Veredicto |
  |---|---|---|---|
  | `k=2500`, `c=100` | 53° | — | `up_col` 0.25 (se cae) |
  | `column_spring_scale=1.5` | 41° | 24° | descoloca todo |
  | **cono 12/10** | **13°** | **32°** | el error se muda al hombro |
  | **cono 20/15** (el que se queda) | **24°** | **9°** | mejor reparto |
  | cono 30/20 | 42° | 25° | el pecho se dobla |

  **Conclusión medida: el error del pecho NO es ganancia, es REPARTO.** Subir o
  bajar `k` empeora (k=4000 ya está en `ω_n·dt ≈ 1.05`); estrechar el cono
  endereza el pecho y carga el hombro. Se queda **cono 20/15**. Por eso **NO**
  se fusiona el pecho en la pelvis (14 cuerpos): se perdería la cápsula del
  torso (colisión con paredes) y el error se iría al eslabón siguiente.

**Fase 5 (2026-11-05): el pie VUELA — causa real de los "pasitos".**

Con la suavidad y el patinaje instrumentados por **diferencias de posicion**
(`dp/dt`, la unica metrica que ve un `body_set_state(TRANSFORM)`):

| | teleport puro | **+ exclusion por fase** |
|---|---|---|
| Desplazamiento | 3.37 m | **3.37 m** |
| `dp/dt` / sigma / sigma-media | 1.11 / 0.20 / 0.18 | **1.11 / 0.15 / 0.13** |
| **Pie en el suelo** | **7 %** (0.32 m de 4.54) | **62 %** (2.09 m de 3.39) |

**El "diente de sierra" del teleport era falso:** sigma/media 0.18 es *mas
suave* que el servo de la rama (0.44). Y el pie **patinaba 0**: lo que hacia era
**volar el 93 % del tiempo**. El teleport movia los pies con el cuerpo, asi que
la gravedad nunca los asentaba: eso eran los pasitos.

**Fix:** `_pie_en_apoyo_por_clip(id)` — la FASE sale del **clip** (rango
deslizante de la altura del pie objetivo: apoyo = cerca del minimo), **no** del
suelo (un pie clavado por la traslacion toca siempre, asi que el suelo no
informa). Los pies en apoyo **se excluyen del teleport**: se quedan, el cuerpo
pasa por encima y la gravedad los asienta. Sin caducidad ni temporizador.

Escaleras: **PASS 3/3** tras el cambio.

**Gotas nuevas (medidas 2026-11-04):**

- **`CollisionShape3D` tiene que ser hijo DIRECTO del `CollisionObject3D`.**
  Bajo un `Node3D` intermedio Godot **no lo asocia** al cuerpo y el suelo no
  colisiona con nada. Medido al generar el banco: la pelvis caía al vacío
  (−1099 m) mientras el `Logic` andaba.
- **`--quit-after` NO hace avanzar la física en headless** (corre el idle a
  tope y el reloj de física solo avanza lo que dura el proceso). Los tests con
  fases de segundos llevan **auto-quit propio** (`get_tree().quit()`), no
  `--quit-after`.
- **`heren.scene save` guarda la escena que tenga abierta el editor** y la
  reescribe (grados→radianes con ruido float32, mueve subrecursos y hasta
  materializa nodos del GLB). No usarlo "para ver" con una escena abierta.

---

## 🎯 RAGDOLL — LEY DE CONTROL Y TEST CANÓNICO (2026-11-03)

> **El `tools/ragdoll_playground/` es EL TEST CANÓNICO del ragdoll.** Cualquier
> cambio en el ragdoll (ley, rig, masas, joints) se mide AHÍ: usa la MISMA
> librería (`src/ragdoll/`) y el MISMO motor de física que el juego.
> El test imprime la telemetría REAL (del servidor de física) y un veredicto.

### La LEY: servo de VELOCIDAD con objetivo ABSOLUTO en mundo

`src/ragdoll/runtime/ragdoll_motor.gd` (k=3000, c=80, tope de ω 40 rad/s):

```
actual   = pose del HUESO en MUNDO  (cuerpo del servidor * body_offset^-1)
objetivo = pose del HUESO en MUNDO de la ANIMACIÓN
e        = eje*angulo de (objetivo * actual^-1)      [MUNDO]
alpha    = k*e - c*omega                             [rad/s2]
omega   += alpha*dt                                  [rad/s]
```

Es la ley del proyecto de referencia (`tools/active_ragdoll_reference`), la
ÚNICA que aguanta con Box3D. La librería la había cambiado por un PD por
torque con error RELATIVO al padre, pares e inercias de subárbol + un
controlador de balance: **eso fue lo que la cagó** (medido: la pelvis giraba
a 40 rad/s y el personaje se volcaba).

### GOTA — el tope de `max_angular_speed` (6 rad/s) mataba el servo

Con 6 rad/s el servo no puede girar un hueso grande en un frame: el
personaje se ve **"aguado"** y los brazos y el pecho **parecen no seguir al
ragdoll**. El tope tiene que ser de **decenas** (40).

### GOTA — la MASA decide si el personaje se tiene en pie (medido)

El error de equilibrio del servo en aceleración es `e = tau_g /(I*k)`. Con la
pelvis del Shiba (8 kg en una caja de 30 cm, I = 0,11 kg*m2) sosteniendo
**30 kg de tronco** a 0,3 m (88 N*m) salían **15 GRADOS de error en la
pelvis**: el personaje se inclinaba y se hundía (medido: `pel_y` 0,9 -> 0,26).

**Reparto que SÍ aguanta** (medido: `pel_y` 0,75 estable, `up_col` 0,95,
error del muslo 0-1,3 grados):

| Grupo | Antes | Ahora |
|---|---|---|
| Columna (7 huesos) | 30 kg | **16,7 kg** (tronco ligero) |
| Piernas (6 huesos) | 9,6 kg | **14,9 kg** (las que SOPORTAN) |
| Brazos (8 huesos) | 7,1 kg | 7,1 kg |
| **Total** | 46,9 kg | 38,7 kg |

Regla: **el tronco es ligero y las piernas son pesadas**. El hueso que
SOPORTA necesita inercia; el que se MUEVE, no.

### GOTA — el apoyo se calcula con los COLLIDERS, no con los huesos

El collider va a MEDIA HUESO (`body_offset`): su fondo queda centímetros por
DEBAJO del origen del hueso. Si el personaje se coloca con los orígenes de
los huesos, el collider del pie nace DENTRO del suelo y el solver lo expulsa
de una patada (medido: el pie gira 50 grados y se pone a girar a 13 rad/s en
el frame 3, y de ahí venía el "aguado"). `_colocar_en_el_suelo()` usa
`_fondo_de_los_colliders()`.

OJO: `Shape3D` **no tiene `get_aabb()`** en Godot 4.7 → usar
`WaterShapeTest.aabb_de(shape)`.

### GOTA — el modelo mira a +Z y la cámara a -Z (el personaje andaba de espaldas)

El nodo `Animated` lleva un giro de **180 grados en Y**, así que el yaw GLOBAL
del esqueleto es `gamma - rotation.y` (no `rotation.y`). Con
`atan2(dir.x, dir.z)` el personaje miraba **exactamente al revés**
(medido: `dot(frente_del_modelo, camara) = -1.000`).

`_calibrar_rumbo()` mide la constante `gamma` de la escena al montar, así que
el rumbo es correcto en cualquier rig.

### GOTA — `max_angular_accel` del motor es el tope del servo, no del PD

`motor.max_angular_accel` (4000 rad/s2) topa la aceleración que se pide en
un tick; `motor.max_torque` (400 N*m) el torque de la ley por torque
(`por_torque`, **experimental y OFF**: con damping crítico sin tope el servo
explota en los huesos pequeños, y con tope no llega al error de equilibrio).

### GOTA — el balance controller está DESACTIVADO (`balance_enabled = false`)

El servo con objetivo absoluto ya mantiene al personaje de pie; el balance
(upright + centro de masas + muelle de altura) le devolvía a la pelvis el par
de todos los hijos y la ponía a girar a 40 rad/s (medido).

### GOTA — el IK de brazos necesita `update_hand_targets` (el puntero lo llama)

El puntero (`ragdoll_pointer.gd`) avisa por **duck typing**:
`root.has_method("update_hand_targets")`. Si ese metodo NO existe, el IK se
queda con la influencia por defecto (**1.0**) y los brazos se estiran al
puntero **SIEMPRE**: el personaje camina con el brazo derecho levantado y las
manos parecen **desconectadas** de los brazos (medido).

`RagdollCharacter.update_hand_targets()` lo implementa y delega en
`ArmIK.update_targets(punto, click_izq, click_der, dt)`:

- Con el raton **soltado** la influencia baja a 0 y los brazos siguen al clip.
- Con el raton **pulsado** la influencia sube a 1 y el brazo se estira.
- El brazo que **no** esta agarrando NO se estira: su objetivo es su propia
  mano (si no, los dos brazos se estiran siempre).

El estado de los botones se sondea en `_physics_process` (y no solo en
`_input`): el input sintetico (`Input.action_press`) no dispara eventos, asi
que con el solo `_input` los brazos no se estiraban nunca (medido).

### El cuerpo sigue a la CAMARA (como el script original)

`body_follows_camera = true` (por defecto): `animated_skel.rotation.y =
camera_pivot.rotation.y`. Es lo que hacia el script original y la
referencia, y **ya es correcto** con el giro de 180 grados del nodo
`Animated` (medido: `dot(frente_del_modelo, cam_fwd) = 1.000`).

El otro modo (el cuerpo gira hacia donde camina) necesita la correccion de
`gamma` de `_calibrar_rumbo()`.

---

## 🎛️ ARMATURE EDITOR — tres bugs medidos (2026-11-05)

Addon de autoria (`addons/ArmatureEditor/`). Los tres se midieron con sondas
headless (`.heren/tmp/prueba_insert.gd`, `.heren/tmp/prueba_resolucion.gd`), no
a ojo.

**1. El esqueleto de las PISTAS manda, no el seleccionado.** El Shiba tiene DOS
`Skeleton3D` (`Physical/metarig/Skeleton3D` con los `PhysicalBone3D` y
`Animated/metarig/Skeleton3D` con la malla) y `shiba_anim.tres` apunta a
`Animated/metarig/Skeleton3D`. El servicio de claves usaba `context.skeleton`
(lo que hubiera seleccionado), asi que con el fisico seleccionado construia
rutas `Physical/...` que **no casan con ninguna pista**: *Insert Tracks* e
*Insert Modified* no escribian **NADA** y sin un solo error. Medido: con la ruta
fisica `thigh.L` da -1; con la animada, 0. Ahora `animation_skeleton()` saca el
esqueleto de la ruta de la primera pista y `preferred_skeleton()` evita el que
tiene `PhysicalBone3D` cuando la animacion aun no tiene pistas.

**2. `insert_tracks` no keyeaba las pistas que YA existian** (hacia `continue`).
Como casi todos los huesos animados ya tienen pista, el boton parecia roto:
creaba 0. Ahora crea las que faltan **y** escribe la clave en todas.

**3. `track_insert_key` no reemplaza si el tiempo no coincide EXACTO.** A 0,5 ms
metia otra clave en el mismo frame (2 → 3 claves). Ahora `_key_track()` busca la
clave mas cercana a menos de `key_tolerance()` = medio `step` acotado a [1, 10]
ms y **sobrescribe** con `track_set_key_value`.

**Que huesos se keyean (`bones_to_key`):** `modified_bones()` compara la pose
contra el `rest` y marca como "modificado" TODO hueso que el clip este posando
(medido: 12 sin tocar nada), asi que manda `_gizmo_modified` (lo que el usuario
arrastro) y solo se cae a pose-vs-rest si no hay aviso del gizmo.

**Gotcha del addon:** es `@tool` → hay que **recargar el proyecto** para ver los
cambios. `--check-only` en sus `.gd` funciona igual que con el juego.

**Bolitas de las articulaciones (dos toggles).** `Bones` controla los cuerpos;
`Joints` las esferas. Regla de dibujo y picking (`_dibujar_junta`, una sola para
los dos): con cuerpos visibles solo se dibujan en huesos HOJA (puntas de dedos:
su unico handle), en el seleccionado y en el que esta bajo el cursor; con
cuerpos ocultos se dibujan todas. `Joints` desmarcado las quita del todo **y
apaga tambien el gizmo nativo de Godot** (que dibuja sus propios puntos): si no,
"sin articulaciones" seguia teniendo puntos. Y un handle que no se dibuja **no
se puede agarrar** (antes el cuerpo invisible le robaba el click a la bolita).


**Gotcha de las sondas headless:** un `-s` con `extends SceneTree` que crea
nodos dentro de `_initialize()` **se cuelga**; todo el trabajo va en el primer
`_process` y los `quit()` desde ahi.


---

## 🎞️ SISTEMA DE ANIMACIÓN PROCEDURAL — `PoseSource` (2026-12-29)

**Docs:** [`docs/ragdoll/animacion_procedural.md`](docs/ragdoll/animacion_procedural.md) (§10 = medidas) ·
[`docs/ragdoll/ik_en_modelos.md`](docs/ragdoll/ik_en_modelos.md) (§9 = implementación).
Fases hechas: **P0.5 + P0 + P1 v0**. El Shiba funciona en modo `procedural` (idle, marcha, salto,
agarre por servo, escaleras). **No** hay que tocar la malla ni la textura del modelo (solo huesos).

### Piezas

| Archivo | Clase | Papel |
|---|---|---|
| `src/ragdoll/pose/pose_intent.gd` | `PoseIntent` | estado del tick (reutilizado; `limpiar()` + campos) |
| `src/ragdoll/pose/pose_source.gd` | `PoseSource` | contrato: `setup` · `update(delta,intent)` · `pose_of` · `is_ready` · `stance_of` · `observar_altura` |
| `src/ragdoll/pose/pose_source_clips.gd` | `PoseSourceClips` | envuelve `AnimationDriver` (modo `clips`, por defecto) |
| `src/ragdoll/pose/pose_source_procedural.gd` | `PoseSourceProcedural` | P1: reposo + marcha por distancia + IK piernas/brazos |
| `src/ragdoll/runtime/resolver_ik.gd` | `ResolverIK` | IK analítico 2 huesos + polo, recorte `0.999*(L1+L2)` |
| `tools/ragdoll/ik_en_modelos.py` | — | añade `IK_Root` + 8 huesos IK al `.glb` (parche quirúrgico, sin Blender) |
| `tests/ragdoll/ik_test.gd` | — | test headless IK por modelo: `-s res://tests/ragdoll/ik_test.gd` |

Interruptor: `@export modo_pose` del `RagdollCharacter` (`clips` por defecto) y entorno
**`POSE_MODE=procedural|clips`** (pisa la escena; es como se hicieron las pruebas A/B).

### Huesos IK en los modelos (hecho)

`shiba_V2.glb` (68→**77** huesos) y `coneja.glb` (53→**62**) traen `IK_Root` (hueso raíz nuevo, sin
cuerpo) → `IK_Foot.L/R`, `IK_Knee.L/R`, `IK_Hand.L/R`, `IK_Elbow.L/R`. El script **solo añade** nodos
al JSON, joints al `skin` y matrices IBM al final del chunk binario: el prefijo binario viejo es
**idéntico byte a byte** y `meshes/images/materials/textures` no cambian (verificado antes/después).
`RagdollRig` gana `ik_bones` (mapeo canónico→real: `foot_l`…`elbow_r`), `ik_leg_left/right`;
`RigForge` detecta y `RigReport` FALLA si falta uno o si un IK está en la tabla física. Los `.tres`
de Shiba y Coneja ya lo llevan (coneja además `model_path`/`skeleton_path_in_model` y la cadena de
brazo corregida: era `hombro_L→brazo1_L→mano_L`, ahora `brazo1_L→brazo2_L→mano_L`).

### Medido (CLI 4.7.1, headless) — clips vs procedural

| Prueba | clips | procedural |
|---|---|---|
| playground `PG_TEST=1` dXZ (3 s) | 3,35 m | **3,36 m** |
| up_col final (peor) | 0,917 (0,867) | **0,921 (0,823)** |
| pie en suelo | 75 % | **63 %** |
| patinaje pie↔cuerpo | −0,48 m/s | **+0,02 m/s** |
| `dp/dt` sigma/media | 0,24 | **0,14** |
| salto / agarre / veredicto | PASS / +0,184 m / OK | **PASS / +0,179 m / OK** |
| `escaleras_test` | 3/3 | **3/3** |
| `ik_test` | — | **0 fallos** (Shiba y Coneja) |
| `AGUA_TEST=1` | **17/17** | (P2: nado procedural aún no) |

### GOTAS nuevas (medidas)

- **Reimport tras tocar un `.glb`**: `Godot --headless --path <proj> --import`. Si una importación
  falló antes, Godot deja `valid=false` + quita `path=`/`dest_files=` en el `.import` y **no vuelve a
  reimportar nunca** (`_test_for_reimport` linea `valid=false`). Fix: `git checkout -- <x>.import` y
  re-importar. Si el proyecto tiene un editor abierto, la copia de la DLL de Box3D falla (ruido).
- **`heren.run_script` con `project_path`** auto-lanza un editor **Godot 4.8** que (a) se queda como
  GUI abierto y bloquea la DLL (matarlo al terminar), (b) **al guardar un `.tscn` materializa nodos
  del GLB** (Skeleton3D + `bones/N/skin_scale`) → NO guardar escenas del Shiba con él (se revirtió);
  sí sirve para `.tres` (conserva el `uid` del header; un `-s` de 4.7 lo PIERDE).
  **Editor 4.7.1 para guardar escenas sin ruido:** lanzar en segundo plano
  `Godot_v4.7.1-stable_win64_console.exe --headless --editor --path <proj>` (el plugin se conecta a
  heren por ws; `heren.health` lo lista) → `heren.run_script` con `project_path` → matar el editor.
  Así se guardó `modo_pose = "procedural"` en `shiba_player.tscn` (solo añadió esa línea y regeneró
  los `parent_id_path`/`unique_id` que cambian al reimportar el `.glb` + ruido float ~1 ulp).
- **`ctx.output(clave, valor)`** son DOS argumentos; con uno el worker aborta en silencio.
- **`const X: PackedStringArray = PackedStringArray([...])`** no es expresión constante → usar
  `const X := [...]`.
- **`PoseSourceClips.stance_of` NO puede muestrear la pose viva**: el AnimationTree corre en idle y
  `_seguir_logic` lee antes del tick → cambió la conducta vs clips (pie en suelo 67 %→36 %, peor
  up_col 0,83→0,68 = FALLO). El personaje le pasa la ALTURA DEL OBJETIVO con `observar_altura(id, y)`
  desde `_calcular_objetivos` (antes del foot lock), como tenía `_alturas_objetivo`. :v
- **La pose procedural se resetea a reposo cada tick** (`set_bone_pose_position/rotation` de los 77
  huesos) y luego se colocan los IK; el solver lee `get_bone_global_pose` (sirve en árbol; en
  `-s` hay que `add_child` la instancia antes de resolver). :v
- **`shiba_player.tscn` trae `modo_pose = "procedural"`** (guardado por MCP con el editor 4.7.1): el
  Shiba va en procedural por defecto; `POSE_MODE=clips` (o `modo_pose`) vuelve al clip para A/B.


### Diagnostico de brazos + plan de cierre (2026-12-29, sonda; plan en animacion_procedural.md Sec. 11)

- **El servo cumple**: en reposo (5 s) el error del brazo es 3,9 / 6,4 / 6,3 grados (hombro/antebrazo/mano) y la mano fisica esta a 0,062 m del objetivo. El 28,7 grados que imprime el playground a los 1,5 s es el transitorio de asentamiento.
- **El problema es la POSTURA** que define `PoseSourceProcedural`: `mano = hombro + (0.09L, -0.94L, 0.05L)` = 94 % del alcance -> brazo casi recto (codo 144 grados) y pegado al costado (mano a 5 cm vs 17 cm del clip IDLE; brazo a 19 grados de la vertical vs 28). Ademas `shoulder.L/R` (clavicula) y `hand.L/R` quedan en reposo (T-pose).
- **`_estirar_brazo_agarrado` mezcla marcos**: pivote Fisico + objetivos del MAESTRO (que se queda en el spawn). Tras caminar 3 m el hombro objetivo sale en (0.09, -1.43, 1.88) = 3,27 m de desfase. Aguanta porque el servo solo usa BASES.
- **Plan Sec. 11**: A) postura por angulos (ABD 24-28, FLEX_CODO 20-26, clavicula, mano; orden clavicula -> hombro vivo -> IK); B) agarre por IK_Hand con `dir_esq = basis_maestro^-1 * (punto_mundo - hombro_fisico)`; C) resto P2 (aire, agachar, nado, sprint, golpe); D) retirada de clips (inventario: `Anim/` en shiba/coneja/ragdoll_character, `animation_driver.gd`, `pose_source_clips.gd`, `clip_*`/`walk_*` de RagdollRig, forge/builder, telemetria del playground, `shiba_anim.tres`).
- Sondas usadas (NO commitear): `.heren/tmp/sonda_brazos.gd` y `sonda_brazos2.gd` (`--headless --fixed-fps 60 -s ...`).


### Fases A/B/C de la pose procedural + retirada de clips (2026-12-29, §12 del doc)

- **BRAZOS (A)**: `PoseSourceProcedural` ya no pone `mano = hombro + (0.09L,-0.94L,0.05L)` (94 % del alcance = brazo recto pegado). Ahora por ANGULOS: `BRAZO_ABD=24, BRAZO_FLEX=5, BRAZO_CODO=15, BRAZO_CIERRE=15`, clavicula (`CLAVICULA_DEPRESION=3, PROTRACCION=5`) antes de leer el hombro VIVO, pecho con yaw/roll del ciclo (3/2) e inclinacion. Medido: brazo 20.8 grados vs vertical (clip 28.4), codo 159.7 (154.9), dx 0.164 (0.172), error servo 4.9.
- **GOTA**: `_hueso_pecho()` devolvia el PADRE DIRECTO del hombro = `shoulder.L` (clavicula). Ahora sube hasta un ancestro con `group_of == "column"` (spine.003).
- **AGARRE (B)**: `PoseIntent.puntero_dir_izq/der` (direccion al puntero en el marco del esqueleto). El personaje la mide en MUNDO desde el hombro FISICO y aplica SOLO la rotacion del maestro (`_dir_puntero`): el maestro NO sigue al cuerpo (tras caminar 3 m el pivote fisico y los objetivos estaban a 3,27 m). `_estirar_brazo_agarrado` solo se llama ya en `PoseSourceClips`. Medido tras caminar: 13.1 grados de desvio.
- **ESTADOS (C)**: agacharse (`ALTURA_AGACHADO=0.16` → pelvis -0.29 m; con 0.28 eran -0.46 = cuclillas), aire/salto (`_apoyo` excluye `intent.en_salto`: si no, el pie anclado dejaba el salto en +0.03 m), nado (`giro = Basis(RIGHT, 70)` sobre pelvis + brazada/pataleo: sonda en `mar.tscn` → tumbado y flotando, 0 errores), sprint, golpe (`take_damage` → `_golpe_fuerza`, decae 2.5/s).
- **TEST NUEVO**: `tests/ragdoll/pose_test.gd` (`--headless --fixed-fps 60 -s ...`) → TODO OK (0 fallos).
- **D PENDIENTE**: `shiba_player.tscn` aun trae `Anim/` + `shiba_anim.tres` INERTES. El MCP-editor NO conecto: `.heren/server_port.json` apuntaba a 9101 (muerto) y los heren-server vivos (9099/9100) no atienden WS. NO se edito el .tscn a mano. Cuando vuelva el MCP: editor 4.7.1 headless + `run_script` que borre `Anim` y ponga `animation_player/tree` a null; despues borrar `shiba_anim.tres`.
- **GOTA MCP**: `heren.health` `editor_count:0` aunque el editor 4.7.1 headless este vivo = el plugin lee `.heren/server_port.json` (puede estar rancio). Mirar ahi antes de sospechar del editor.


### D HECHA (Shiba sin clips) + como conectar el MCP-editor (2026-12-29 noche)

- **`shiba_player.tscn` YA NO TIENE `Anim/`** (ni exports animation_player/tree); `shiba_anim.tres` BORRADO. Hecho por MCP con editor 4.7.1 headless + `heren.run_script` mode edit. Tests tras D: pose_test OK, ik_test 0, PG_TEST OK (up_col 0.958 peor 0.855, salto 0.47, mano izq +0.589), escaleras 3/3.
- **El editor hizo un cambio extra al guardar**: `Physical.visible=true` y `Animated.visible=false` (antes al reves). Es lo CORRECTO: `PoseMirror.mirror(physical_skel, animated_skel, ...)` escribe la pose FISICA en el esqueleto visible; con Animated visible se veia la pose OBJETIVO pura (sin los errores del servo).
- **POR QUE EL MCP NO CONECTABA** (NO era el WS: 9099/9100 SI hacen handshake): `.heren/server_port.json` estaba RANCIO (9101 de un heren-server muerto). El discovery lo reescribe `ensure_editor_connected` SOLO en una tool call con `project_path`. Secuencia buena: (1) lanzar `Godot_v4.7.1 --headless --editor --path <proj>` y esperar ~25 s; (2) llamar `heren.health({project_path})` -> escribe discovery con el puerto real, el plugin ve el cambio (`_check_discovery`) y reconecta; la respuesta trae `project.connected: true` y la siguiente `heren.health` da `editor_count: 1`.
- **Auto-launch**: el server lanza el Godot MAS NUEVO de `D:\Mis Juegos\Godot` (4.8) y SIN redirigir stdout -> contamina el stdio MCP (`opencode.log`: `mcp transport error ... JSON parse error ... "Godot"/"Vulkan"/"HEREN"`). Lanzar el editor a mano.
- `plugin_stale: true` en health es falso positivo (la version llega con comillas: `"\"6.0.0\""`).
- Pendiente P3: `coneja_player.tscn` y `ragdoll_character.tscn` siguen en clips (Character.glb no tiene huesos IK) -> se conservan `PoseSourceClips`, `AnimationDriver`, `clip_*`.


### RUMBO, MARCHA Y MAESTRO SIN `Animated` (2026-12-29 noche)

- **`body_follows_camera = true` en `shiba_player.tscn`** (estaba en false = "cuerpo mira a donde camina"): sin eso el cuerpo NO gira al mirar atras (medido dot(frente pelvis, cam_fwd) = -1.00) y la cabeza solo llega a 55 grados. Con true dot = +1.00. `pose_test` gano la fase D (giro de camara 180).
- **Marcha**: `PASO_FACTOR` 0.35 -> 0.60 (paso 0.275 -> 0.472 m) y `ALTURA_PASO_FACTOR` 0.11 -> 0.13: cadencia **3.5 -> 2.0 pasos/s** (sonda_marcha). Con 0.50 sale PEOR (up_col 0.944, pecho 54): se queda 0.60. PG_TEST: up_col 0.967 (peor 0.822), sigma/media 0.11.
- **BUG del pie (dos)**: (1) el foot lock `_pie_en_suelo` (raycast 0.18 m; el hueso del pie en reposo esta a 0.144) lockeaba el pie SIEMPRE, tambien en el aire -> el objetivo del IK se perdia y el pie no se levantaba. NO se toca el lock (sin el, 138 grados de error en foot.R); `_objetivo_de_pie_en_cuerpo()` lee `pose_source.pose_of()` y la pelvis de la fuente, NO `_objetivos_actuales`. (2) `PIE_VUELO_MAX` se aplica solo al plano XZ y la Y va directa al objetivo.
- **`Animated` FUERA del Shiba**: `_crear_maestro_de_pose()` (nodo `MaestroPose` + `Skeleton3D` con los huesos del fisico: mismos nombres/parents/rest/ORDEN, 77, sin malla). Nodo `Animated` borrado de `shiba_player.tscn` por MCP (editor 4.7.1 headless). El contrato de `rotation.y` se conserva (padre con el giro de 180; esqueleto local identidad). `ragdoll_character.tscn` y coneja SIGUEN con `Animated` (modo clips).
- Tests: pose_test TODO OK (A/B/C + C2 cadencia + D rumbo), PG_TEST OK, escaleras 3/3, ik_test 0 fallos, AGUA_TEST 17/17.
- Sondas: `.heren/tmp/sonda_giro.gd`, `sonda_marcha.gd`, `sonda_pie.gd` (no commitear).


### MARCHA DE PASOS GRANDES (2026-12-30)

- **`PASO_FACTOR` 0.60 -> 0.80**: paso **0.629 m** (ciclo 1.258 m), cadencia **1.50 pasos/s**, apertura del pie **±0.377 m** respecto a la cadera (el usuario: "pasos grandes, como cuando se camina de verdad"; con 0.60 aun eran pasitos).
- Para que la pierna (0.786 m) alcance esa apertura la pelvis baja al caminar:
  - **`_offset_pelvis` CONGELADO**: se calibra UNA vez (`_alineado` + `is_on_floor`; medido 0.773). Recalibrarlo cada tick era una realimentacion: con la pierna doblada la pelvis cedia -> el offset la seguia -> se hundia (0.22 m; oscilaba 0.61<->0.73).
  - **`BAJADA_MARCHA` = 0.075** (sprint 0.09; `BAJADA_MARCHA_TAU` 8): `intent.caida_pelvis` = bajada deseada (marcha + agacharse) y `PoseSourceProcedural` SUBE los objetivos de pie lo mismo -> el IK (cadera en rest 0.922) dobla la rodilla. NUNCA medir la caida de la pelvis real: lazo positivo (se hundia a 0.32 m).
  - `_seguir_logic(delta, dir)` recibe `dir`; la rama de bajada usa `UMBRAL_BAJADA` 0.01 (antes `ALTURA_ESCALON_MIN` 0.12 y la bajada de marcha no reaccionaba).
- Medido: pelvis caminando ~0.69; error servo pie en apoyo 6.3 grados; desvio 0.042 m; PG_TEST up_col 0.956 (peor 0.814), pie en suelo 54%, sigma/media 0.13, salto PASS; pose_test TODO OK (C2: cadencia 1.2..3.0 y `_paso >= 0.50`), escaleras 3/3, ik_test 0, AGUA_TEST 17/17.
- PENDIENTE fino: en el aire el pie supera el umbral del foot lock (0.18) y el servo lo gira a su rest -> PG_TEST error max **148.9 grados en foot.R** (transitorio). Falta darle orientacion de vuelo (planta horizontal / puntera abajo) en `PoseSourceProcedural`.
- Doc: `docs/ragdoll/animacion_procedural.md` §13.4.


### PIE: PLANTA EXPLICITA + APOYO CINEMATICO (2026-12-30)

- **`_orientar_pies(giro)` en `PoseSourceProcedural`** (tras `ResolverIK`): el pie (`foot.L/R`, extremo de la cadena) se quedaba en su rotacion de reposo respecto a la espinilla; con la rodilla doblada apuntaba para atras. Ahora tiene orientacion GLOBAL: plana en apoyo, puntera abajo en el vuelo (`PIE_PITCH_VUELO` 26, `PIE_PITCH_ANTES` -6, continua), `PIE_PITCH_AIRE` 14 en salto.
- **CAUSA del "pie volteado 100 grados" en apoyo:** el servo de un hijo calcula el error RELATIVO al padre; con el lock (objetivo = su propia pose) al pie le llegaba el error del SHIN y le mandaba 35 rad/s. Medido: 40 -> 110 grados en dos ticks.
- **`RagdollCharacter._anclar_pies_en_apoyo()`** (tras `motor.drive`, SOLO procedural): pie EN CONTACTO = cinematico -> planta de la pose (plana) + `ANGULAR_VELOCITY` = 0. Va por `_pie_en_suelo()` (contacto) y NO por `stance_of()` (fase): en el arranque del vuelo el pie aun toca y ahi el servo lo giraba 58 grados.
- PG_TEST: error max **52.5 (hand.R)** (antes 148.9 foot.R), up_col 0.969 (peor 0.823), dp/dt 1.10 m/s, sigma/media 0.13, salto PASS. pose_test OK (1.60 pasos/s, paso 0.629), escaleras 3/3, ik_test 0, AGUA_TEST 17/17.
- Doc: `docs/ragdoll/animacion_procedural.md` 13.5. Sondas: `.heren/tmp/sonda_pie_*.gd` (no commitear).


## P3 — RETIRADA DEL SISTEMA DE CLIPS (2026-12-30)

- **Borrados:** `pose_source_clips.gd`, `animation_driver.gd`, `arm_ik.gd` (todos + .uid), `tools/ragdoll/forge_anim.gd`. `ragdoll_character.gd`: fuera `modo_pose`, `animation_player/tree`, `POSE_MODE`, `_estirar_brazo_agarrado`. `pose_source.gd`: fuera `player/tree/observar_altura/ruta_...`. `RagdollRig`: fuera `clip_*`, `walk_stride/cycle` (los .tres re-guardados por MCP). `RigForge` sin clips; `RagdollSceneBuilder` sin `_construir_animacion`; `forge.gd` sin `--clips`; playground sin telemetria de `animation_tree`.
- **Escenas (MCP editor 4.7.1 headless):** coneja y ragdoll_character sin `AnimationTree`/`AnimationPlayer`/`ArmIK`/`PoleTarget*`; shiba_player sin `modo_pose`; escaleras_test y shiba_shot sin overrides `animation_*` y con `body_follows_camera` heredado (true).
- **Character.glb**: + huesos IK (`ik_en_modelos.py`, nuevo `CONFIG["Character.glb"]` con cadenas LArm1/LArm2/LArm2.001 y LLeg1/LLeg2/LLeg2.001); `character_rig_config.tres` con `ik_bones` + `ik_leg_*` + `model_path` (MCP).
- **Medido:** pose_test TODO OK · PG_TEST OK (err max 52.5 hand.R, up_col 0.969) · escaleras 3/3 · ik_test 0 · AGUA_TEST 17/17 (ragdoll_character ya procedural) · coneja procedural de pie (up_col 0.98; sin nodo `Logic` en su escena -> no camina).
- Doc: `docs/ragdoll/animacion_procedural.md` §14; README actualizado.


## P4 (parcial) — SECUNDARIOS (DEDOS) + MICRO-RED M0/M3 (2026-12-30)

- **Dedos (`PoseSourceProcedural._actualizar_secundarios`):** los 38 huesos SIN cuerpo de la mano (`palm*`, `f_index*`, `f_middle*`, `f_ring*`, `f_pinky*`, `thumb*`) se escriben con su rotacion LOCAL = rest * retardo * cierre. Cierre: `DEDO_RELAJADO` 8 grados (mano suelta) -> `DEDO_AGARRE` 55 al agarrar (`intent.agarre_izq/der`), eje Z LOCAL negativo (medido en shiba_V2.glb: el dedo va por su X local, la palma mira a -Y). Retardo (spring-lag): omega del padre desde su cuaternion de MUNDO (el yaw de camara rota el NODO maestro y no aparece en la pose relativa); `SEC_LAG_ESCALA` 0.06, tau 0.09, tope 25 grados.
- **Medido (pose_test, seccion E):** 38 huesos dedo, relajado 8.0, agarre 55.0 (la otra mano 8.0), retardo max en el giro 4.2 grados. OJO al testear: medir el angulo total de la pose no sirve (retardo perpendicular al cierre daba 1.0); se lee el vector `lag`.
- **Micro-red morfologica (M0 + M3):** `src/ragdoll/runtime/micro_red_morfologica.gd` (`MicroRedMorfologica`): MLP 8->16->6 tanh, pesos JSON, clamp 0.6..1.5, fallback 1.0 + un aviso. `descriptor(skel, rig)` da 8 floats fisicos (Shiba: altura 1.61, femur 0.386, tibia 0.400, brazo 0.589, torso 0.782, masa 36.6, CoM 1.05, fuerza 1.0). (Las 6 salidas se redefinieron despues: ver seccion siguiente.)
- Docs: `docs/ragdoll/micro_red_bolsillo.md` 8-9, `docs/ragdoll/animacion_procedural.md` 15, README.


## P4 · MICRO-RED MORFOLOGICA FUNCIONAL Y ACTIVA (2026-12-30)

- **Red activa:** `src/ragdoll/rig/micro_red_morfologica.json` (la escribe `tools/ragdoll_autotune/entrenar_micro_red.py`: 8->16->6 tanh, L2 0.01, `sonda` x2 en el MSE, 28 s). **Salida = AJUSTE respecto a la referencia**: `escala = 1.0 + 0.55*(tanh(z(d)) - tanh(z(DESC_REF)))` -> el Shiba (descriptor = `DESC_REF` exacto) recibe **1.0 exacto** con cualquier peso. La carga vive en `RagdollCharacter._crear_componentes` (`cargar` + `descriptor` + `predecir` + `aplicar_escalas_morfo`; ya NO en `PoseSourceProcedural.setup`).
- **6 salidas = los parametros que NO escalan con el cuerpo** (en metros) + 2 de pose: `[0 bajada=BAJADA_MARCHA/SPRINT, 1 agachado=ALTURA_AGACHADO, 2 sonda=STEP_SONDA, 3 paso_max=MAX_PASO]` (aplicadas por `RagdollCharacter._em(i)`), `[4 paso=PASO_FACTOR, 5 duty=DUTY]` (reenviadas a `PoseSourceProcedural.aplicar_escalas`, que ahora tiene 2 escalas; `_altura_paso` ya no se escala).
- **Banco (`autoajuste.gd`):** mide primero la REFERENCIA (Shiba: alcance andando 1.0198, agachado 0.7917) con `PoseSourceProcedural.alcance_pierna()` (ratio analitico `sqrt((rest_len-caida)^2+media^2)/(l1+l2)`; >0.999 = el IK recorta). Corrida = asentar 100 + caminar 180 + agacharse 60 + subir escalon de 0.40 m 120. Candidatos 0.8/1.25/1.5 por coord (19 corridas/cuerpo). Score: dinamica con ZONA MUERTA (up_col/sigma tienen ruido de fase: solo vetar caerse/vibrar) + `-2*|alcance-REF|` (andando y agachado) + `-1.5` si no sube el escalon + regularizer. Al personaje se le asigna un rig duplicado con la masa escalada (descriptor = el del banco).
- **Dataset (171 filas, 80 s, `dataset_m1.json`):** etiquetas = s0.75/s0.85 `[.8,.8,1,1,1,1]`; s0.95/s1.00 `[1,1,1,1,1,1]`; s1.10 `[1,1,1.25,1,1,1]`; s1.25 `[1.25,1.25,1.25,1,1,1]`; s1.40 `[1.25,1.5,1.5,1,1,1]`; masas `[1]*6`. Motivo: los cuerpos grandes NO subian el escalon con el default (capsula R=0.3*s > STEP_SONDA 0.32 -> se choca y no ve el peldaño); bajada/agachado (metros) deben escalar con el cuerpo; paso/duty quedan 1.0 (ya relativos al largo de pierna).
- **Validacion `AUTO_VALIDAR=1` (`validacion_m2.json`): delta medio +0.5516** (s0.75 +0.134, s0.85 +0.084, s0.95 +0.025, s1.00 0.000, s1.10 +1.546, s1.25 +1.596, s1.40 +1.605, masa_ligera -0.010, masa_pesada -0.016). LOO err max medio 0.108 / peor 0.215.
- **Bateria con la red activa:** micro_red_test OK (incl. M4: JSON activo), pose_test OK (0 fallos; Shiba intacto), escaleras 3/3, ik_test 0, PG_TEST OK (up_col 0.969, err max 52.5 hand.R, salto PASS), AGUA_TEST 17/17.
- Docs: `docs/ragdoll/micro_red_bolsillo.md` 8-11, `animacion_procedural.md` 15.2, README.

- **Dedos del PIE y otros (solo retardo, 2026-12-30):** `SEC_LAG_TOKENS = ["toe","tail","cola","ear","oreja"]` entran en `_secundarios` con `cierra=false` (sin cierre, solo spring-lag). 40 secundarios en el Shiba; retardo max de `toe.*` andando 7.2 grados. El Shiba NO trae cola ni orejas (77 huesos, medido en shiba_v2.glb): la capa queda generica por tokens. pose_test secciones E/E2.


## 🎯 FEEL — TORSO ESTABLE, MANOS, AGARRE Y PUNTERO (2026-12-30)

- **Torso:** `RagdollCharacter._anclar_tronco()` (antes de `motor.drive`): a los cuerpos "column" (pelvis, pecho, cabeza) se les escribe la ORIENTACION objetivo + w=0, y al pecho/cabeza la POSICION relativa a la pelvis segun la POSE (la pelvis conserva su origen). MEDIDO antes: el servo solo se quedaba 20-41 grados en el pecho y la cabeza se movia +-0,15 m de lado (camara en 1a: 0,505 m de vaiven; el joint del tronco esta en el origen del hueso -> al girar la pelvis su ancla a 0,5 m arrastra al pecho). `_seguir_logic` en marcha: `d.y = delta_y * 0.35` (antes d.y=0 -> pelvis cabeceaba +-6,5 cm). `RagdollCamera._posicion_cabeza()` usa la pose ESPEJADA (no el nodo PhysicalBone3D). Pose: TORSO_YAW 1.0, TORSO_ROLL 0.6; el bloque del pecho va ANTES de los brazos (+force_update) -> los brazos siguen al tronco. MEDIDO: vaiven camara 0,007 m; error torso espejado 0,0 grados; pose_test F.
- **Manos:** twist interno `_aplicar_twist_brazo` (40/20/20, los topes del rig) sobre el Y local antes del IK: en el GLB la palma L mira -Z y la R +Z (marcos a 180 grados) -> colgando, una palma atras y la otra adelante. Ahora L 22-24 grados y R 3-7 grados de "hacia el cuerpo". `_actualizar_secundarios`: `q_lag` (marco del PADRE) va PRE-multiplicado: `q_lag * rest * q_cierre` (antes giraba los dedos en un eje falso -> dedos torcidos).
- **Puntero 3a persona (`ragdoll_pointer.gd`):** el rayo media 0,9 m desde la CAMARA: en 3a (camara a ~3,6 m detras) el destino caia a la ESPALDA y las manos iban atras al pulsar. Ahora largo = dist(camara,pivote)+interact_range, destino por defecto en el PIVOTE (cabeza) a interact_range y solo vale un impacto DELANTE y a interact_range del personaje.
- **Agarre (`ragdoll_character.gd`):** barrido `get_overlapping_bodies()` al pulsar (body_entered no dispara si la caja ya estaba dentro); solo `RigidBody3D` (el suelo capa 1 ya no), node_b antes que node_a, soltar en `_physics_process` y en `_input` vaciando los 2 extremos. Sonda: 3a -> +0,9 m delante del pivote; pulsar con caja dentro -> grabbing=true + joint a la caja; soltar -> false; re-pulsar -> true. (Box3D escupe `ERROR: Parameter "joint" is null` al cablear: ruido del plugin, el agarre funciona.)
- **`shiba_shot.gd`:** vistas de cerca `mano|mano_lado|mano_atras|manos|torso` (esqueleto FISICO, camara cada frame) y SIN capturar el raton (shiba_shot NO secuestra el cursor; el personaje si lo captura en su `_ready` en juego).
- Bateria: pose_test OK (0 fallos, nuevas F), micro_red_test OK, escaleras 3/3, ik_test 0, PG_TEST OK (up_col 0.947 peor 0.922, salto 0.35 PASS), AGUA_TEST 17/17; AUTO_VALIDAR delta medio +0.5548.
- Doc: `docs/ragdoll/animacion_procedural.md` 16.


## MANOS - la palma es +X LOCAL (L) / -X LOCAL (R) + MODELO NUEVO shiba_V3 (2026-12-30)

- **CORRIGE la convencion (palma = +Z): era otra equivocada.** Sintoma (General): con click en 1a persona las manos seguian "torcidas / miran hacia mi". MEDIDO: en T-pose la palma mira **ABAJO** y el cierre de dedos va hacia -Y en el nudillo (metacarpiano (0.98,-0.08,0.19) -> falange (0.94,-0.32,0.16)); pulgar +Z abajo-delante. En el marco LOCAL de `hand`: **la palma es +X en L y -X en R** (X local apunta hacia abajo con signo opuesto por lado). +Z local NO es la palma (es a lo largo de la mano).
- **Arreglo (`pose_source_procedural.gd`):** `palma_mundo[lado] = basis.x * (+1 L / -1 R)`; eje de cierre por geometria `Y_local x palma_local` (curl hacia la palma; dedos y pulgar); `_orientar_manos()` tras `ResolverIK`: `xt = p * s_palma`, `zt = xt.cross(y)` (roll: la palma mira a la linea media con el brazo colgando o apuntando); `MANO_SEPARACION` 0.08 m; `CIERRE_PALM` 0.18 / `CIERRE_THUMB` 0.75; `_aplicar_twist_brazo` BORRADO. `pose_test.gd` F lee `hand.basis.x * signo` (L=5 R=6 caminando). Capturas: `shiba_shot` `SHOT_VISTA=manos|fp` + `SHOT_AGARRE=1` -> dos punos simetricos, dedos cerrando hacia la palma.
- **MODELO NUEVO (`shiba_V3` con skin):** el `shiba_V3.glb` de main es ESTATICO (sin Skeleton3D/skin). Se reconstruye con skin desde `shiba_symmetric.bbmodel` + esqueleto de `shiba_V3.glb` (marcos identicos al V2) + textura `shiba_V3_shiba.png` y **se sobrescribe `assets/players/shiba/shiba_V2.glb`** (mismo path/uid: ninguna escena cambia). Herramienta NUEVA: `tools/ragdoll/bbmodel_a_glb.py` (68 huesos renombrados a canonico + malla 6754 tris / 20262 verts / 0 sin peso + JOINTS_0/WEIGHTS_0 + IBM), luego `ik_en_modelos.py` (77 huesos). **La CAPA (`Cube.011`, 244 tris, el viejo `capa.001`) se EXCLUYE** (`MALLAS_EXCLUIDAS` en el script; 6510 tris / 19530 verts): el General la re-hara como `SoftBody3D`. Godot extrae la textura a `shiba_V2_shiba.png` (el png viejo `shiba_V2_Pluma dorada...` se borro: sin refs).
- **GOTA (el modelo salia "explotado" al posar):** `mat_inversa_rigida` del script usaba columnas donde iban filas en `-R^T * t`; `G_rest * IBM != I` en 62/77 joints (2.8 en brazos). Fix + verificacion en Python: peor error 5.6e-7. Y `neutral_bone` de la plantilla trae rotacion (-90 X): hay que CONSERVAR su TRS (la capa `Cube.011` se apoya en el). **Regla: tras generar un GLB con skin, comprobar `G_rest * IBM = I` para todos los joints.**
- **Escena:** `shiba_player.tscn` tenia el override obsoleto `capa_001` (visible=false) de la instancia vieja -> quitado con editor 4.7.1 headless + heren (`run_script` con `scene_path` + `save: true`); el re-guardado mato los 2 warnings de carga y materializo `Skeleton3D` con sus 77 `bones/N/skin_scale = Vector3(1,1,1)` (ruido del guardado, defaults) + reindijo los `PhysicalBone3D` (index 1..15).
- **Bateria:** pose_test 0, micro_red OK, escaleras 3/3, ik_test 0, PG_TEST OK (up_col 0.945 peor 0.921, err 51.0 foot.L, salto 0.35), AGUA_TEST 17/17.
- Doc: `docs/ragdoll/animacion_procedural.md` 17 y 18.
- Nota: `shiba.bbmodel` (el de main) trae armature + 7 animaciones (idle, walking, hands_front, lean_back, lean_front, hand_grab, character_pose).


## 🎮 FEEL 2 — SALTO REAL, AGACHADO PROFUNDO, AGARRE CON FUERZA, NEAREST (2026-12-30)

- **Salto:** la trayectoria se integra por teleport con `_salto_v`/`_salto_t`, pero la gravedad del **motor sigue actuando** (anular `BODY_STATE_LINEAR_VELOCITY` cada tick NO la quita en este ragdoll: medido ~9.8 m/s²; en un `RigidBody3D` suelto sí). Se deja de pelear: `JUMP_SPEED = 5.0`, `GRAVEDAD_SALTO = 1.4` + `GRAVEDAD_MUNDO = 9.8` = ~11.2 real; `_salto_vz = _salto_v - GRAVEDAD_MUNDO*_salto_t` (velocidad REAL, para pose y aterrizaje). **Aterrizaje por ALTURA de pelvis** contra `objetivo_y` (no `is_on_floor`: la cápsula no salta y cortaba en el ápice) → `_aterrizaje` 0..1 (`ATERRIZAJE_BAJADA 0.16`, `TAU 0.10`) suma a `intent.caida_pelvis`. Disparo por edge (`_jump_apretado`). Pose de aire: `TORSO_AIRE 8`, `AIRE_RECOGER 0.20`/`0.06`, brazos abd 16/flex 10/sube 12. `agua.apoyado = is_on_floor and _salto_v == 0.0`. Medido: subida **0.994 m**, ápice ~0.42 s, vuelo ~0.87 s; pose_test 0.965, PG_TEST 0.751 PASS.
- **Agachado:** `ALTURA_AGACHADO 0.38`, `AGACHAR_TAU 0.09`, `AGACHAR_VELOCIDAD 0.55`; la cápsula `Logic` YA NO baja (se quita la línea): la pelvis baja por `_seguir_logic` + `intent.caida_pelvis` (clamp 0.40→0.65), `TORSO_AGACHAR 32`. **GOTA**: en cuclillas los ShapeCast de las espinillas fallaban ~15 % → `_calcular_suelo()` da `is_on_floor = true` si el raycast de la cápsula existe y está a su altura. Medido: pelvis baja 0.440, cámara 0.440, `w_agach 1.00`, up_col 0.95.
- **Agarre:** `PointerRay` tenía `collision_mask = 1` y las cajas están en la capa 4 → `mask_objetivos = 1|4` en `ragdoll_pointer.gd` + `interact_range 0.9→1.3`. `_intentar_agarre_al_pulsar` prueba: Area → esfera `GRAB_RADIO_MANO 0.24` en la mano → `puntero_cuerpo` si `_al_alcance_de_agarre` (≤ `AGARRE_ALCANCE 1.45` del pecho). **`_acercar_caja`**: la caja viene a la pinza (si no, el PinJoint conserva el offset y orbita a 1 m). `_excluir_colision(caja,on/off)` caja↔huesos mientras se sostiene; refs `_agarrado_izq/der`; al soltar `THROW_SPEED 7.5`. Medido: caja a 0.8 m → `grabbing=true`, se levanta, al soltar 3.4 m.
- **Texturas NEAREST:** el material que SIEMPRE se ve es el `ShaderMaterial` de `FpClip` (`fp_body_clip_tex.gdshader`, tenía `filter_linear_mipmap`) → `filter_nearest`. **GOTA shader: comentarios con `//`, con `##` da `Tokenizer: Unknown character #35`.** `project.godot [rendering]`: `textures/default_filters/use_nearest_mipmap_filter=true` y `anisotropic_filtering_level=0`.
- **GOTA project.godot:** guardarlo desde el editor **4.7** reescribe TODO (compacta los `InputEvent`) y **cambia `config/features` de "4.8" a "4.7"** → revertido con `git checkout` + las 2 líneas a mano; `git diff project.godot` = **2 insertions exactas**. Revisar siempre.
- **Herramientas:** `pose_test` exige agachado 0.30..0.55 y salto ≥ 0.65; el playground `_salto_ok > 0.60`; `shiba_shot` con `SHOT_AGACHAR=1`, `SHOT_SALTO=1` (+ `SHOT_SALTO_ANTES`), encuadre que sigue a la pelvis.
- **Batería:** pose_test 0 · PG_TEST OK (up_col 0.945 peor 0.922, err max 58.4 foot.L) · AGUA_TEST 17/17 · micro_red 0 · escaleras 3/3 · ik_test 0.
- Doc: `docs/ragdoll/animacion_procedural.md` §19 + `docs/ragdoll/README.md` §2/§8/§10.


## 🏃 VELOCIDAD Y CARRERA (2026-12-30)

Pedido del General: *"la velocidad de caminata normal debe ser más rápida, es lentísima, y luego el correr debe ser más rápido y con mejor movimiento de piernas, incluyendo mover los brazos, actualmente se ve patético"*.

- **Stats (`src/player/stats_shiba.tres`, por MCP):** `walk_speed` 1.1 -> **1.8**, `sprint_speed` 1.9 -> **4.0** m/s. (Stamina 50 / 12 por s = sprint de ~4.2 s; NO se tocó.)
- **Marcha (`pose_source_procedural.gd`):** `PASO_FACTOR` 0.80 -> **0.92** (paso 0.72), `DUTY` 0.6 -> **0.52**; al correr `paso_actual = _paso * lerp(1, SPRINT_PASO 1.66, _w_sprint)` (1.20 m) y `duty = DUTY*(1 - SPRINT_DUTY 0.30 * _w_sprint)` = **0.36** (fase de vuelo). `_duty_actual` nuevo (se usa en apoyo, `_media_ultima`, piernas y `_orientar_pies`).
- **`BAJADA_MARCHA` 0.075 -> 0.10, `BAJADA_SPRINT` 0.09 -> 0.14.** La pierna (0.786) está TIESA en reposo: el alcance sale de bajar la pelvis. **Con 0.99/0.14 y 1.72/0.16 la pelvis bajaba 0.16-0.30 m -> rodilla en cuclillas (visto en foto)** -> reducido. `ratio^2 = ((0.782-caida)/0.786)^2 + (duty*factor)^2`.
- **Medido (sonda_sprint):** andar **1.80 m/s**, 2.67 pasos/s, duty 0.52, pelvis 0.67-0.69, up_min 0.94, err_max 30; correr **4.00 m/s**, 3.00 pasos/s, duty 0.36, pelvis 0.59, up_min 0.94, err_max 90 (foot.R, pico de 1 tick).
- **Correr — piernas:** `ALTURA_SPRINT 1.0` (arco de pie 0.10 -> 0.20 m); curva de barrido `s_desp = lerp(s, s^1.6, _w_sprint)` (el talón sube detrás y luego barre); `PIE_PITCH_SPRINT 0.5` (puntera 26 -> 39 grados en el vuelo); `PIE_VUELO_MAX` pasa a `max(0.05, v*dt*3)` (`PIE_VUELO_FACTOR`): con 0.05 el pie en vuelo no llegaba (hace falta v/(1-duty) = 3.5 / 6.3 m/s).
- **Correr — brazos/tronco:** `BRAZO_SWING_SPRINT 24` (±37 grados), `CODO_SPRINT 55` (~70 de codo), `BRAZO_FLEX_SPRINT 8`, `TORSO_SPRINT` 5 -> **10** grados, `TORSO_YAW_SPRINT 2.5`, `TORSO_ROLL_SPRINT 1.2`.
- **GOTA — el SALTO dependía del estado al despegar:** con `d.y = _salto_v*delta`, tras andar la pelvis va 8-20 cm por debajo de su objetivo (y `v_y` ~ -2) -> el apex salía **0.35-0.55 m** y cambiaba con la FASE de la zancada (1.44 tras 2 s, 1.11 tras 3 s). **FIX: trayectoria ABSOLUTA** `pelvis = _salto_y + v t - 0.5*JUMP_G*t^2` (`JUMP_G = GRAVEDAD_SALTO 1.4 + GRAVEDAD_MUNDO 9.8`), `_salto_y` = `objetivo_y` del tick de despegue, `d.y = y_obj - p.y` (el teleport manda). Aterriza con `altura <= 0` y `_salto_vz < 0`. Medido: **1.03-1.12 m** para esperas K = 3..36 ticks. `sonda_feel`: 1.05 m desde reposo. PG_TEST 0.92-0.95 PASS.
- **OJO:** `_salto_v` es el flag de "en el aire" (`!= 0`): NO copiarle `_salto_vz` (valdría 0 exacto en el ápice -> `en_aire` false -> rama de suelo). Al despegar se anula la `v_y` de los 15 huesos; `en_aire` corta el re-anclaje del pie en apoyo y el teleport del pie en vuelo (la fase del tick anterior dejaba el pie clavado); y la marcha se apaga con `TAU_MARCHA_SALTO 0.03` (antes seguía "andando" 0.18 s en el aire).
- **Batería:** pose_test 0 · PG_TEST OK (salto 0.95 PASS, up_col 0.944 peor 0.924, omega max 10.4, err max 37.8 foot.R) · escaleras 3/3 · ik_test 0 · micro_red 0 · AGUA_TEST 17/17.
- Doc: `docs/ragdoll/animacion_procedural.md` §20 + `docs/ragdoll/README.md` §2. Sondas: `.heren/tmp/sonda_sprint.gd`, `sonda_espera_salto.gd`, `sonda_fotos_marcha.gd`.


## 🧍 HOMBROS (pose `idle` del autor) + LEAN POR PITCH (2026-12-30)

Queja del General: *"los hombros están demasiado caídos en todas las animaciones, pareciera que
tuviera los brazos rotos"* + *"no tiene lean back ni front: inclinarse ligeramente hacia delante
desde el torso si mira abajo y atrás si mira arriba"*.

**Pose de brazos = la `idle` del modelo (`shiba.bbmodel`).** Convención medida con
`sonda_convencion_bb`: el bbmodel compone euler **ZYX** y la keyframe **SUMA** a la base del hueso
`upper_armL` (base -163.5/83.4/166.9 + kf 68.0/-48.1/64.9 = brazo **35.6°** de la vertical, plano
lateral, codo **13.5°**). `pose_source_procedural.gd`: `BRAZO_ABD 24→35.6`, `BRAZO_FLEX 5→0`,
`BRAZO_CODO 15→0`, `BRAZO_CIERRE 15→22.1`, `AIRE_BRAZO_ABD 16→10`. Medido (`pose_test` A):
`vs_vert 31.0` (antes 20.9), `codo 157.9`, `dx 0.237`, **`dz 0.000`** (antes 0.125 = mano adelantada),
err servo 3.9.

- **La clavícula NO sirve (medido):** `CLAVICULA_ELEVACION` 12 y 40° no cambian la silueta — la
  hombrera pesa al `upper_arm` y `shoulder.L` no tiene cuerpo físico (15 cuerpos). Queda en 0 (rest,
  como la `idle` del autor); protracción 5→2. **La palanca real del hombro es `BRAZO_ABD`** (probado
  24/32/45: 45 = pingüino; 35.6 = la del autor).
- **LEAN por PITCH en la POSE:** `TORSO_LEAN_MIRAR := 12.0` en `incl` del pecho como
  `- TORSO_LEAN_MIRAR * intent.pitch_norm` (pitch_norm = pitch/30° clamp ±1; mirar abajo → +12
  adelante; arriba → -12 atrás). **Se eliminó `_aplicar_lean`** de `ragdoll_character.gd` (2° en
  pelvis y cabeza, invisible) y sus 5 `@export` (también su set en `ragdoll_scene_builder.gd` y
  `construct_coneja.gd`). Medido: pitch -30 → pecho +12.6°, cabeza +6.3 cm Z; +30 → -11.4°, -6.0 cm.
- `pose_test.gd`: umbrales de A actualizados (26..40 / 0.18..0.30 / |dz|≤0.06) + **fase G** (lean).
- Batería: pose_test 0 · PG_TEST OK (up_col 0.944 peor 0.925, err max 36.0 foot.R, salto 0.95) ·
  escaleras 3/3 · ik_test 0 · micro_red 0 · AGUA_TEST 17/17.
- Doc: `docs/ragdoll/animacion_procedural.md` §21 + README §2. Sondas: `sonda_convencion_bb.gd`,
  `sonda_lean.gd`, `sonda_foto_lean.gd`, `sonda_pesos.gd`, `sonda_hombro.gd`, `sonda_brazo_calc.gd`.


## 🧲 LEAN MÁS FUERTE + AGARRE POR MUELLE (2026-12-30)

Feedback del General: *"si hay lean es demasiado bajo, casi no lo noto"* · *"al agarrar cubos y así,
estos se teletransportan de golpe a mis manos y apenas los puedo levantar, la idea es que solo la
mano jale el objeto de forma natural, y que pueda levantar estos cubos sin mucho problema"*.

- **Lean:** `TORSO_LEAN_MIRAR` 12 → **26°**; `LEAN_PITCH_REFERENCIA` 30 → **25°** (se satura a 25
  grados de cámara). Medido: pecho **+26.6 / −25.4°**, cabeza física **±13 cm en Z** (antes ±6).
- **Agarre = MUELLE** (`ragdoll_character.gd`, `=== AGARRE ===`): fuera `_acercar_caja`
  (teleport) y fuera `PinJoint3D` (`grab_joint_left/right` y sus exports).
  - Al agarrar: se guarda el punto de la CAJA más cercano a la palma (`_punto_mas_cercano`, local),
    la orientación relativa caja/mano `qrel` y se excluye colisión con huesos. Nada se mueve.
  - Cada tick (`_actualizar_agarre(delta)`): `F = m*(K*e − C*(v_punto − v_mano))` (`K 64`, `C 15`,
    tope `AGARRE_ACEL_MAX 250`) aplicada **en el punto agarrado** (`apply_force(F, r)`) + gravedad
    compensada en el CM (`apply_central_force(UP*m*9.8)`) + PD de orientación
    (`m*(ROT_K 18*eje − ROT_C 6*ω)`). `F=m*a` → levanta igual 2 que 20 kg; la mano no recibe
    reacción. Palma = `hand.*` + `AGARRE_PALMA 0.07` m.
  - Medido (`sonda_agarre_vivo`): salto al pulsar **1.03 m → 0.07 m**; a 0.75 s la caja **sube a
    1.28**; mirar arriba **+0.817 m** (antes +0.010); caminar la arrastra 1.88 m (antes 0.48);
    sin `ERROR joint null`.
  - Por qué no levantaba: `PinJoint` colgaba 8 kg del `forearm.L` (0.8 kg) y el servo solo mueve
    orientación; la masa del antebrazo no puede con la caja.
  - Pendiente de limpieza: nodos `GrabJointLeft/Right` en `shiba_player.tscn` (inertes),
    `rig.grab_bone_*_name` sin uso. Soltar sigue lanzando (`THROW_SPEED 7.5`).
- Doc: `docs/ragdoll/animacion_procedural.md` §22. Batería: pose_test 0 · PG_TEST OK · escaleras
  3/3 · ik_test 0 · micro_red 0 · AGUA_TEST 17/17.

### ❌ CLAVÍCULA FÍSICA — probado y REVERTIDO (2026-12-30)

El General eligió *"elevar el hombro de verdad (clavícula con cuerpo)"*. Se añadieron por MCP
(editor 4.7.1 headless) los `PhysicalBone3D` `shoulder.L/R` en `shiba_player.tscn` (BoxShape
0.14×0.12×0.12 en offset 0.1074, masa 1.5, cone joint 30/15, `body_offset` identidad) y se
midió con `sonda_clavicula.gd` (playground, 3.3 s):

| variante | err clavícula | err `spine.003` | `upper_arm.L` y |
|---|---|---|---|
| sin clavícula física (15 cuerpos) | — | 8-12° | ~1.30-1.34 |
| clavícula 1.5 kg, caja 0.12 | **27°** (ω 7 constante) | 8° | 1.297 |
| + anclada en `_anclar_tronco` (grupo `clavicle`) | **44°** y **el brazo cae a y=0.887** | 10° | 0.887 |
| caja a 0.14×0.24×0.14 + masa 2.5 | 9.4° | **19.5°** | 1.317 |
| caja 0.12 + masa 4.0 | 18° | **20.2°** | 1.287 |

**Por qué falla:** la ley del servo es de **velocidad angular** (sin par máximo) y la inercia de
la clavícula (caja 0.12) es diminuta: el par del brazo colgando (~2.6 kg a 0.2 m) se come
~14 rad/s de corrección por paso → el error de equilibrio queda en **27°** (la hombrera caída,
peor que antes). Subir masa/inercia baja el error de la clavícula pero **tuerce el pecho**
(que es de donde cuelga), y anclarla con `_anclar_tronco` **rompe el joint clavícula→brazo**
(el brazo se cae 0.5 m: en Box3D el joint no sigue un teleport del padre). Con k mayor sería
inestable (`w_n·dt = sqrt(3000)/60 = 0.91`, el tope es k < 3600).

**Estado:** revertido (`git checkout shiba_player.tscn shiba_rig_config.tres`); queda el
comentario en `_anclar_tronco`. **La palanca real del hombro es `BRAZO_ABD`** (abre los brazos).

---

## 📋 PLAN — ANIMACIONES EN JSON + SISTEMA PROCEDURAL REACTIVO (2026-12-31)

**Estado:** 📋 aprobado, **sin implementar**. Doc:
[`docs/ragdoll/animaciones_json.md`](docs/ragdoll/animaciones_json.md).

**Decisión del General:** las animaciones/poses se definen en **JSON** (estilo Minecraft, una
por archivo) pero con **valores procedurales** — NO es un config de sintonía (eso se descartó):
es el formato de la animación. Y es buen momento para **acomplejar el procedural**: movimiento
más natural/inteligente y que **reaccione al entorno**.

- **Modelo:** `canal(u) = base + Σ pesoᵢ · curvaᵢ(uᵢ)`. **Canales semánticos** (vocabulario
  cerrado: `pierna.frente/altura`, `pie.pitch`, `pecho.incl/yaw/roll`, `brazo.abd/flex/codo`,
  `dedos.cierre`…, unidades deg / largo_pierna), **nunca** nombres de hueso (los mapea el rig).
  Curvas = generadores procedurales: `constante`, `claves`, `seno`, `arco`, `espejo`. Reloj `fase`
  (desplazamiento) o `tiempo` (`hz`). El **peso** lo da el runtime (marcha, sprint, aire_sub,
  aire_baj, agachar, nado, golpe, lean, agarre…). Ficheros en
  `resources/ragdoll/animaciones/` (`_canales.json` esquema con min/max, `_base.json`, una JSON
  por animación); `RagdollRig.pose_set_dir` elige el set.
- **Se queda en código:** solvers (IK, servo, mirror), foot lock, invariantes (fase por
  desplazamiento, `stance_of`, alcance), **reloj de marcha (paso/duty)**, pesos de estado.
  El tick evalúa floats (compilado a arrays tipadas al cargar); fallback si el JSON falta/está
  roto; clamp + warning por rango.
- **Red:** el esquema JSON (nombres/unidades/min-max) da el vector canónico normalizado; la
  salida pasa a campos con nombre; dataset = JSON. (La MLP no lee JSON: lee el vector del esquema.)
- **Reactivo al entorno:** falta geometría en `PoseIntent` → nuevo paquete `PoseEntorno` + capa
  reactiva tras la suma de canales: pisadas reales por rayo al suelo (rampas/escalones/rocas),
  inclinación por pendiente, pasos de giro (fase por yaw), inercia/anticipación, mirada a puntos
  de interés, viento (globals de `Atmosfera`), ola de `Ocean`, paredes. Local/visual (no viaja).
  Futuro: pasos independientes por pie.
- **Fases:** **F0** esquema + intérprete + `marcha.json`/`idle.json` → paridad numérica con la
  fórmula actual (<1e-4) y `pose_test` 0 · **F1** resto de estados, borrar `const` · **F2**
  sensores de suelo/pendiente · **F3** pasos de giro + inercia · **F4** mirada/viento · **F5**
  micro-red sobre el esquema.
