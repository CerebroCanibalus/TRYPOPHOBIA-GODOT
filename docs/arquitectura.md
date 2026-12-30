# Arquitectura del proyecto

**Estado:** ✅ vigente · **Revisado:** 2026-12-29  
**Documento paraguas.** El detalle de cada sistema vive en su documento (enlace en cada fila).

---

## 1. Ficha técnica

| Aspecto | Valor |
|---|---|
| Juego | **Tripofobia** — terror survival cooperativo (hasta 8 jugadores); La Carabela contra la Niebla Roja. |
| Motor | **Godot 4** · render **Forward Plus**. `project.godot`: `config/features = ["4.8", "Forward Plus"]`. |
| Física | **Box3D Physics** (fork propio v2 + M2/M3; runtime en `addons/godot-box3d/`, código en repo dedicado). Ticks a **60 Hz**. |
| Red | ENet (puerto 7777) + descubrimiento UDP (7778); listen server; `NetworkingManager` es el **único autoload**. |
| Escena de entrada | `res://main_menu.tscn`. |
| Diseño de juego | [`meta/docs/Documento Central.md`](../meta/docs/Documento%20Central.md). |
| Memoria viva | [`AGENTS.md`](../AGENTS.md) (decisiones, trampas medidas, pendientes). |

---

## 2. Mapa de carpetas

```
Repositorio/
├── src/                    código del juego
│   ├── autoload/           NetworkingManager (único autoload)
│   ├── player/             Shiba (jugador canónico), Iza (legacy), stats, cámara, linterna
│   ├── ragdoll/            LIBRERÍA del ragdoll (ver docs/ragdoll/README.md)
│   ├── water/              agua física: superficie, volumen, aire, oxígeno, prefabs
│   ├── audio/              AmbienteAudio (soundscapes por zonas), soundscapes
│   ├── weather/            Atmosfera (cielo, nubes, lluvia, viento)
│   ├── enemy/              IA enemiga (NavigationAgent3D + SoundArea)
│   ├── sounds/             SoundArea (detección por sonido)
│   ├── interactibles/      objetos interactuables
│   ├── menu/               menú principal y fondo interactivo
│   ├── ui/                 UI
│   ├── shaders/            shaders (océano, distorsión submarina, ...)
│   ├── infeccion/          base del sistema de infección (ver plan en meta/docs)
│   └── maps/               scripts de mapas
├── maps/                   escenas de mapas y misiones
├── assets/                 modelos (.glb/.gltf), texturas, audio
├── addons/                 godot-box3d, godot-jolt (referencia), roommate, csg_toolkit, heren, hammerforge, ...
├── docs/                   ESTA documentación técnica
├── meta/docs/              documentos de diseño e históricos (no movidos aún)
├── tools/                  forjas, playground, body_debugger, diagnósticos
├── tests/                  pruebas y escenas de prueba (ragdoll, agua, viento, física, infección)
└── resources/              recursos varios
```

---

## 3. Sistemas

| Sistema | Dónde vive | Entrada / pieza clave | Documento |
|---|---|---|---|
| **Jugador canónico (ragdoll)** | `src/player/shiba_player.tscn`, `src/ragdoll/` | `RagdollCharacter` + `Logic` (CharacterBody3D) + `RagdollMotor` | [`docs/ragdoll/README.md`](ragdoll/README.md) |
| **Jugador legacy (Iza)** | `src/player/IzaPlayer.tscn`, `src/player/iza_player.gd` | FPS con CharacterBody3D y clips; su rig (`iza_rig.tscn`) está **desechado** | [`AGENTS.md`](../AGENTS.md), sección "RIG DE IZA DESECHADO" |
| **Ragdoll (librería)** | `src/ragdoll/` | `RagdollMotor`, `RagdollSkeleton`, `PoseMirror`, `AnimationDriver` (a retirar), `HeadLook`, `FpClip` | [`docs/ragdoll/README.md`](ragdoll/README.md) y [`meta/docs/Sistema_Animacion_Ragdoll.md`](../meta/docs/Sistema_Animacion_Ragdoll.md) |
| **Agua física** | `src/water/` | Prefabs `mar.tscn`, `superficie_agua.tscn`, `volumen_agua.tscn`, `volumen_aire.tscn`, `cuerpo_agua.tscn`, `oxigeno.tscn`, `distorsion_submarina.tscn` | [`src/water/README.md`](../src/water/README.md) |
| **Audio ambiental** | `src/audio/` | `AmbienteAudio` (prefab `ambiente_audio.tscn`): zonas por math, soundscapes, buses en runtime | `AGENTS.md`, sección "AUDIO AMBIENTAL POR ZONAS" |
| **Atmósfera** | `src/weather/` | `atmosfera.tscn`: dueña del `WorldEnvironment`, nubes, precipitación y **viento** (globals) | `AGENTS.md`, sección "ATMOSFERA" |
| **Océano estilizado** | `src/shaders/ocean_stylized.gdshader`, `ocean.gd` | Olas Gerstner, marea, anillo de ruido; lee el viento de `Atmosfera` | `AGENTS.md`, sección "EL OCÉANO DE LA PETROLERA" |
| **Infección Niebla Roja** | plan en `meta/docs/`; `src/infeccion/` | Fase 0–1 hechas (viento); parches/venas en plan | [`meta/docs/Infeccion_Niebla_Roja.md`](../meta/docs/Infeccion_Niebla_Roja.md) |
| **Enemigos y sonido** | `src/enemy/Enemy.gd`, `src/sounds/Sound.gd` | Enemigos a 2 m/s que navegan a `SoundArea` (mecánica de sigilo) | `AGENTS.md`, sección "IA de Enemigos" |
| **Red** | `src/autoload/NetworkingManager.gd` | ENet 7777 / UDP 7778; máx. 8 | `AGENTS.md`, sección "Gaps para Multiplayer" |
| **Menú** | `main_menu.tscn`, `src/menu/` | Fondo interactivo por shader, idiomas, audio | [`meta/docs/Interactive_Background_System.md`](../meta/docs/Interactive_Background_System.md) |
| **Física** | Box3D + `tests/physics_benchmark/` | Box3D v2 (addon) | `AGENTS.md`, secciones "Física", "FIX M3", "FIX BOX3D" |

---

## 4. Arquitectura del jugador (estado actual)

Hoy el jugador canónico (`Shiba`) es un **ragdoll activo** en el que un `CharacterBody3D` hermano
(`Logic`) lleva la autoridad del movimiento y el ragdoll lo sigue como parte **visual**:

```
INPUT (WASD, ratón, salto, agarrar)
   │
   ▼
RagdollCharacter (src/ragdoll/character/ragdoll_character.gd)
   ├── Logic (CharacterBody3D) ........ move_and_slide + step assist + raycast de suelo
   ├── RagdollSkeleton ................ 15 PhysicalBone3D (datos en la ESCENA) + simulator + joints
   ├── AnimationDriver ................ AnimationPlayer + AnimationTree → pose objetivo (CLIPS)
   ├── RagdollMotor ................... servo de velocidad con objetivo absoluto en mundo (60 Hz)
   ├── HeadLook / lean / _estirar_brazo … modifican el objetivo
   ├── PoseMirror ..................... física → esqueleto visible (malla)
   ├── FpClip ......................... recorte de 1ª persona (shader)
   ├── Agua (WaterBody) + Oxigeno ...... flotación, nado, ahogo
   └── RagdollPointer / cámara ......... puntero, retícula, cámara 1ª/3ª persona
   │
   ▼
src/player/shiba_player.tscn   (root Shiba)
```

**Dependencia clave:** la pose objetivo que come `RagdollMotor` sale de un **clip** (`AnimationDriver`:
`set_walking`, `set_direction`, `pose_of`). La dirección acordada es **retirar los clips del jugador y
generar la pose por código**; el diseño y la migración están en
[`docs/ragdoll/animacion_procedural.md`](ragdoll/animacion_procedural.md) (estado 🟡).

**IK en los modelos (decisión 2026-12-29):** los modelos de personajes jugables se pueden alterar y
**deben** llevar huesos IK estándar (`IK_Foot.L/R`, `IK_Knee.L/R`, `IK_Hand.L/R`, `IK_Elbow.L/R`):
son la interfaz de la locomoción procedural y del agarre, y lo que permite un mismo generador para
las 10 complexiones. Se consideran **parte fundamental** del funcionamiento. Estándar, autoría,
solver y checklist: [`docs/ragdoll/ik_en_modelos.md`](ragdoll/ik_en_modelos.md).

Decisiones de red ya cerradas (D13–D17, ver `AGENTS.md`): los huesos físicos son **visual local**;
`Logic` es la autoridad y lo que se replicaría; la pose es función del estado replicado, **no se envían
huesos**.

---

## 5. Convenciones de trabajo

- **GDScript tipado estático** por defecto. Solo se admite tipado dinámico en prototipos marcados
  `# EXPERIMENTAL ;b`.
- **Escenas, recursos y `project.godot`:** se modifican con el **MCP de Godot (`heren`)**, nunca a mano.
  Los `.tscn`, `.tres` y `project.godot` no se editan con editor de texto.
- **Los huesos físicos son datos de escena** (REGLA DURA): `PhysicalBone3D`, su
  `CollisionShape3D`, `transform`, `body_offset`, `joint_offset`, `mass`, `joint_type` y
  `joint_constraints` se autoran en el `.tscn`; el runtime no los crea ni los ajusta. `joint_type = 2`
  (ConeJoint); **nunca `5`** (Generic6DOF no soportado por Box3D).
- **IK en el modelo:** todo modelo de personaje jugable debe traer los huesos IK de control
  (`IK_Foot`, `IK_Knee`, `IK_Hand`, `IK_Elbow`, `.L/.R`) como huesos no deformantes. Son parte
  fundamental del personaje; el estándar está en [`docs/ragdoll/ik_en_modelos.md`](ragdoll/ik_en_modelos.md).
- **No cambiar la versión del proyecto** sin confirmarlo con el General.
- **Medir antes de concluir:** los valores de referencia (error de pie, `up_col`, `dXZ`, FPS) salen de
  los tests y herramientas (`tools/ragdoll_playground`, `tests/ragdoll/escaleras_test.tscn`,
  `tools/body_debugger`), no de impresiones.
- **Comentarios y APIs:** los comentarios de código terminan con el pacman de la emoción (`:v`, `>:v`,
  `Bv`, `<:v`, `:'v`, `:{v`) cuando aportan intención; las APIs públicas se documentan con `##`.
- **Documentación:** un documento por tema, con estado y fecha; enlaces relativos al repo.

---

## 6. Comandos de prueba (referencia)

Siempre con comillas en `--path`.

```powershell
# Test canónico del ragdoll (playground; usar PG_TEST=1 para el modo test)
& "D:\Mis Juegos\Godot\Godot_v4.7.1-stable_win64_console.exe" --path "D:\Mis Juegos\Tripofobia\Repositorio" --quit-after 300 "res://tools/ragdoll_playground/ragdoll_playground.tscn"

# Escaleras (test de desniveles del ragdoll)
& "D:\Mis Juegos\Godot\Godot_v4.7.1-stable_win64_console.exe" --path "D:\Mis Juegos\Tripofobia\Repositorio" "res://tests/ragdoll/escaleras_test.tscn"

# Agua (test automático por entorno)
$env:AGUA_TEST="1"
& "D:\Mis Juegos\Godot\Godot_v4.7.1-stable_win64_console.exe" --headless --path "D:\Mis Juegos\Tripofobia\Repositorio" --quit-after 40000 "res://src/water/demo/demo_agua.tscn"

# Comprobar un GDScript sin abrir el editor
& "D:\Mis Juegos\Godot\Godot_v4.7.1-stable_win64_console.exe" --headless --path "D:\Mis Juegos\Tripofobia\Repositorio" --check-only -s res://ruta.gd
```

Notas de los gotchas de `AGENTS.md`:

- `--quit-after N` cuenta **frames**, no segundos. Los tests con fases de segundos traen auto-quit.
- `heren.validate` con `reload_err=22` es un **falso positivo** (`ERR_ALREADY_IN_USE`); un parse error es
  **43**. La verdad la da `--check-only` + el test de runtime.
- Borrar `.godot/` exige reimportar (`--headless --editor --quit-after ...`) antes de testear.

---

## 7. Mapa documental

- Índice general: [`docs/README.md`](README.md)
- Ragdoll: [`docs/ragdoll/README.md`](ragdoll/README.md)
- IK en los modelos (diseño): [`docs/ragdoll/ik_en_modelos.md`](ragdoll/ik_en_modelos.md)
- Sin clips (diseño): [`docs/ragdoll/animacion_procedural.md`](ragdoll/animacion_procedural.md)
- Micro-red de bolsillo (diseño): [`docs/ragdoll/micro_red_bolsillo.md`](ragdoll/micro_red_bolsillo.md)
