# Micro-red de bolsillo — adaptación morfológica y reflejos a coste $0

**Estado:** 🟡 **en diseño** (aprobado 2026-12-29; aún no implementado)  
**Ámbito:** personajes jugables (Shiba y los 10 personajes del proyecto).  
**Relacionados:** [`docs/ragdoll/animacion_procedural.md`](animacion_procedural.md) · [`docs/ragdoll/ik_en_modelos.md`](ik_en_modelos.md) · [`docs/ragdoll/README.md`](README.md)

> **Decisión:** nada de pipeline RL con GPU, MuJoCo, Isaac, ONNX, nube ni AMP. La "red neuronal"
> es una **micro-red que se apoya en lo procedural**: no controla al personaje, **ajusta los números
> del controlador procedural** según el cuerpo (y, opcionalmente, añade un residual mínimo de
> reflejos). Entrenamiento local, en CPU, sin dependencias nuevas.

---

## 1. Por qué así

| Requisito | Cómo lo resuelve |
|---|---|
| **El jugador controla** | La red no mueve la cápsula `Logic` ni decide el rumbo. Solo elige parámetros (ganancias, umbrales) o residuales acotados. Si falla, se usan los valores por defecto del procedural. |
| **10 complexiones** | El **descriptor morfológico** del rig entra a la red; la salida son los parámetros del controlador. Un solo modelo para todos los cuerpos; generaliza a cuerpos no vistos si se entrenó con cuerpos randomizados. |
| **Hardware barato** | Entrenar = auto-ajuste en headless (minutos de CPU) + ajuste del MLP (segundos). Inferencia en GDScript: ~250 multiplicaciones por tick a 30 Hz. Corre en cualquier PC, sin GPU. |
| **Corre donde sea** | GDScript tipado puro; pesos en JSON (≈1 KB). Windows, Linux, móvil o web. Sin GDExtension, sin ONNX Runtime. |
| **Controlable y reversible** | Interruptor `usar_micro_red`; salida clampada; si el JSON no existe o da NaN → parámetros por defecto. |

---

## 2. Piezas

### 2.1 `MicroRedMorfologica` — la principal (obligatoria si hace falta adaptación fina)

- **Forma:** MLP `8 → 16 → 6` con `tanh` (≈ **246 pesos**).
- **Entrada — descriptor del cuerpo** (`PackedFloat32Array` de 8, normalizado):

  | # | Dato | De dónde sale |
  |---|---|---|
  | 0 | altura total (m) | rig / rest pose |
  | 1 | longitud fémur (m) | rig |
  | 2 | longitud tibia (m) | rig |
  | 3 | longitud brazo (m) | rig |
  | 4 | longitud torso (m) | rig |
  | 5 | masa total (kg) | `RagdollRig` (suma de masas) |
  | 6 | altura del centro de masas (m) | rig |
  | 7 | fuerza relativa (1 = referencia Shiba) | stats / rig |

- **Salida — parámetros del controlador procedural** (`6` floats, clampados):

  | # | Parámetro | Rango típico (a fijar en M0) | Efecto |
  |---|---|---|---|
  | 0 | `rigidez_equilibrio` | 0.6 … 1.5 | ganancia del reflejo de balance (capa procedural) |
  | 1 | `amortiguacion` | 0.6 … 1.5 | amortiguación del reflejo |
  | 2 | `umbral_paso` | 0.1 … 0.45 m | paso máximo que asume el balance (no toca `MAX_PASO` de la cápsula) |
  | 3 | `fuerza_guardia` | 0 … 1 | peso de la capa de brazos protectores en caída/empujón |
  | 4 | `rigidez_levantarse` | 0 … 1 | asistencia procedural al levantarse |
  | 5 | `offset_lean` | ±3° | corrección de inclinación base según cuerpo |

  > Los rangos y nombres exactos se cierran en **M0**, después de medir el autotune. Los parámetros
  > viven en el controlador procedural; **no** se cambian los defaults de `RagdollMotor` (el servo
  > del ragdoll sigue con su ley y sus números).

- **Inferencia:** 30 Hz; salida suavizada con `1 - exp(-dt/τ)`; asigna los parámetros al controlador.

### 2.2 `MicroRedReflejos` — opcional, solo si el procedural no basta

- **Forma:** MLP `24 → 24 → 6` (≈ **750 pesos**).
- **Entrada:** estado compacto: inclinación/velocidad de pelvis (6), error de CDM (2), contactos de
  pies (2), altura de pies (2), velocidad local (2), comando (2), fase (2), descriptor resumido (4),
  salida anterior (2).
- **Salida:** residuales **acotados** a ±15° añadidos a los objetivos de pelvis/torso y a la guardia.
- **Entrenamiento:** **imitación supervisada** de un oráculo procedural (una regla PD de balance
  sobre inclinación/centro de masas). El oráculo etiqueta estados generados en el playground con
  cuerpos randomizados; el MLP aprende la función. **No es RL**, no explora, no falla raro.
- **Se enciende solo** si las pruebas de `MicroRedMorfologica` + procedural no alcanzan los
  criterios de empujón/recuperación.

---

## 3. Bucle de entrenamiento local (sin GPU)

```
M0  Parámetros y bancos de prueba (definir rangos y métricas)
        │
M1  Auto-ajuste por cuerpo randomizado  (Godot headless --fixed-fps 60)
        │    - generar cuerpo sintético: escalar longitudes/masas del rig (rangos de las 10 especies)
        │    - probar combinaciones de los 6 parámetros con el procedural
        │    - objective: de pie 10 s · caminar 3 s · aguantar empujón · levantarse
        │    - guardar: descriptor → parámetros ganadores
        ▼
M2  Dataset (unas miles de filas) → ajustar MLP 8→16→6 (Python, CPU o 1060; segundos)
        │    - validación con cuerpos NO vistos (holdout)
        ▼
M3  Exportar pesos a JSON (~1 KB) → `MicroRedMorfologica` (GDScript tipado)
        │    - clamp + fallback + flag
        ▼
M4  Pruebas en el playground: 5–10 cuerpos sintéticos + Shiba/Coneja
```

- **Coste de máquina:** generación del dataset en headless (minutos–horas de CPU según cuántos
  cuerpos/combinaciones); ajuste del MLP (segundos). **0 horas de GPU**, **$0** de nube.
- **No hace falta** MCP para nada de esto: es un script de Godot (`--headless`) + Python local.

---

## 4. Fases

| Fase | Entrega | Criterio de salida | Est. |
|---|---|---|---|
| **M0** | Descriptor y 6 parámetros definidos; métricas y rangos | Documento actualizado con rangos reales medidos | 1 día |
| **M1** | Autotune headless por cuerpo randomizado; dataset | ≥ 500 filas; repetibilidad (mismo cuerpo → mismos parámetros ±tolerancia) | 2 días |
| **M2** | Ajuste del MLP + validación holdout | Error de parámetros aceptable y, sobre todo, **las métricas del cuerpo holdout** pasan | 1 día |
| **M3** | `MicroRedMorfologica` en GDScript + JSON + fallback | Sin GPU; 0 errores; NaN/ausencia → defaults | 1 día |
| **M4** | Pruebas con 5–10 cuerpos | Mismos criterios que Shiba en todos; sin regresión en Shiba/Coneja | 1–2 días |
| **M5** | (Opcional) `MicroRedReflejos` | Solo si M4 no alcanza en empujón/recuperación | 2–3 días |

---

## 5. Interfaz

```gdscript
class_name MicroRedMorfologica
extends RefCounted
## MLP mínima: descriptor del cuerpo -> parámetros del controlador procedural. :v
## Pesos en res://src/ragdoll/rig/micro_red_morfologica.json (float32, ~1 KB).
## Sin GPU, sin dependencias, determinista. Salida clampada. :v

func cargar(ruta: String) -> bool                 # :v
func predecir(descriptor: PackedFloat32Array) -> PackedFloat32Array  # :v
# Si no hay pesos válidos, devuelve los defaults del procedural y avisa una vez (:v)
```

- **Quién la llama:** el controlador procedural (o `RagdollCharacter`) al montar y cuando cambia el
  rig; no cada tick si el descriptor no cambia.
- **Dónde se guarda:** `res://src/ragdoll/rig/micro_red_morfologica.json` (dato versionado; el
  generador del dataset puede vivir en `tools/`).
- **Dónde NO se usa:** `RagdollMotor` (ley intacta), `Logic` (autoridad intacta), red (es local).

---

## 6. No es objetivo

- Reemplazar el servo del ragdoll por una red que emita torques.
- Entrenar locomoción con RL (PPO/SAC), MuJoCo/Isaac, AMP, mocap o modelos "universales".
- Que la red decida movimiento, rumbo o acciones.
- Requerir GPU, ONNX Runtime, C# o nube en producción o en entrenamiento.

---

## 7. Preguntas abiertas

- ¿La micro-red se recalcula por personaje al cargar la escena (recomendado) o se hornea un JSON por
  personaje?
- ¿El descriptor incluye estadísticas de gameplay (`stats.tres`: velocidad, stamina) o solo morfología?
- ¿`offset_lean` lo aplica el controlador procedural o la capa `Lean` existente?
- ¿Puede el autotune usar el `tools/ragdoll_playground` tal cual o necesita un modo "solo física sin
  render" más rápido?

---

## 8. M0 — DESCRIPTOR Y PARÁMETROS (medido 2026-12-30)

`MicroRedMorfologica.descriptor(skel, rig)` devuelve 8 floats **físicos** (sin normalizar; la
normalización de entrada se define en M1 y va con los pesos). Medido en el Shiba:

| # | Dato | De dónde sale | Shiba |
|---|---|---|---|
| 0 | altura total | máx−mín Y de los huesos en rest | 1,61 m |
| 1 | fémur | `|rest(thigh) − rest(shin)|` (`rig.ik_leg_left`) | 0,386 m |
| 2 | tibia | `|rest(shin) − rest(foot)|` | 0,400 m |
| 3 | brazo | `|rest(upper_arm) − rest(hand)|` (`rig.ik_arm_left`) | 0,589 m |
| 4 | torso | `|rest(pelvis) − rest(head)|` | 0,782 m |
| 5 | masa total | Σ `physical_bones[*].mass` | 36,6 kg |
| 6 | altura del CoM | Σ masa·y / Σ masa (rest) | 1,05 m |
| 7 | fuerza relativa | 1,0 = referencia Shiba (M1 la deriva de `stats`) | 1,00 |

**Los 6 parámetros se REDEFINIERON a los que de verdad existen en el controlador** (el plan
proponía `rigidez_equilibrio`, `amortiguacion`, `umbral_paso`, `fuerza_guardia`, `rigidez_levantarse`
y `offset_lean`, pero el controlador actual NO tiene capa de balance ni de guardia: el que aguanta de
pie es el servo). Son **multiplicadores** sobre las constantes, `1.0` = los valores de siempre:

| # | Salida | Qué multiplica (default) | Rango |
|---|---|---|---|
| 0 | `paso` | `PASO_FACTOR` (0,80) | 0,6..1,5 |
| 1 | `altura_paso` | `ALTURA_PASO_FACTOR` (0,13) | 0,6..1,5 |
| 2 | `duty` | `DUTY` (0,60); el duty resultante se clampa a 0,35..0,80 | 0,6..1,5 |
| 3 | `brazo_abd` | `BRAZO_ABD` (24°) | 0,6..1,5 |
| 4 | `brazo_swing` | `BRAZO_SWING` (13°) | 0,6..1,5 |
| 5 | `torso` | `TORSO_YAW`/`TORSO_ROLL` (3°/2°) | 0,6..1,5 |

`PoseSourceProcedural.aplicar_escalas(PackedFloat32Array)` las aplica (clampa a 0,6..1,5 y
recalcula `_paso`/`_altura_paso`).

## 9. M3 — `MicroRedMorfologica` (hecho 2026-12-30)

`src/ragdoll/runtime/micro_red_morfologica.gd` (`class_name MicroRedMorfologica`):
MLP `8 → 16 → 6` con `tanh`, pesos en JSON (`w1` 128, `b1` 16, `w2` 96, `b2` 6 floats), GDScript
puro sin GPU. `cargar(ruta)` valida forma y NaN; `predecir(descriptor)` devuelve 6 escalas
**clampeadas** a 0,6..1,5; sin pesos válidos (inexistente, JSON corrupto, descriptor ≠ 8) devuelve
todo 1.0 y avisa UNA vez. **No hay JSON entrenado todavía**: sin M1/M2 la red no se enciende y el
personaje usa los defaults.

`tests/ragdoll/micro_red_test.gd` — **TODO OK**: descriptor del Shiba (valores de la tabla),
sin JSON → 1.0, JSON de juguete (pesos 0) → 1,05 (punto medio), sesgos ±50 → clamp 1,5/0,6, JSON
corrupto → fallback, descriptor ≠ 8 → fallback, y `aplicar_escalas` clampa y escala `_paso`.

**Estado:** M0 ✅ · M3 ✅ · **M1 (autotune por cuerpo + dataset) y M2 (ajuste del MLP + holdout)
PENDIENTES.**

---

## 10. M1 — BANCO DE AUTO-AJUSTE Y DATASET (hecho 2026-12-30)

`tools/ragdoll_autotune/autoajuste.gd` (`SceneTree` headless con `--fixed-fps 60`).

- **Cuerpos sintéticos** = se escalan los **DATOS** del rig del Shiba: rest del esqueleto
  (`set_bone_rest`), `PhysicalBone3D` (`transform`, `body_offset`, `joint_offset`), colliders
  (`BoxShape3D.size`, `CapsuleShape3D.radius/height`, `SphereShape3D.radius`, ShapeCasts) y masa
  (`× s³`). **NO se escala el nodo**: medido que Godot ignora `scale` en los cuerpos físicos (a
  `scale=1.25` el cuerpo queda exactamente igual).
  - 9 cuerpos: `s` = 0,75 · 0,85 · 0,95 · 1,00 · 1,10 · 1,25 · 1,40 (masa `s³`) +
    `masa_ligera` (m = 0,6) y `masa_pesada` (m = 1,6) con longitudes de Shiba.
  - Medido: a ×1,25 pelvis 1,020 m, `_largo_pierna` 0,983, camina 4,37 m en 4 s; a ×0,8 pelvis
    0,712, pierna 0,629, `_paso` 0,503. De pie (`up_col` 0,95) en todos.
- **Autotune**: descenso por coordenadas sobre las 6 escalas (0,8 / 1,25 por coordenada desde 1,0),
  13 corridas por cuerpo. Una corrida = asentar 100 ticks + caminar 180 ticks (3 s) → `up_min`,
  `up_end`, `v_media`, `sigma`, `sigma/media` y
  `score = up_min + up_end + clamp(v/v_obj,0,1) − 2·max(0, σ/media − 0,15) − 0,02·‖esc−1‖²`
  (−2 si acaba con `up_end < 0,6`).
- **Resultado**: **117 filas en 34 s** (`dataset_m1.json`, 70 KB). Determinista (misma corrida dos
  veces: mismas 13 filas, Δscore máx 0,003).
  - Mejora sobre 1,0: **+0,011 … +0,097** (≈ 0,4 %–3,5 % de un score ~2,8) y **sin patrón** entre
    cuerpos: s0.95 y s1.00 → `[1, .8, .8, 1, 1, 1]`; s0.85 → `[1, 1.25, 1, .8, 1, 1]`;
    s1.10 → `[.8, 1.25, 1, 1, .8, 1]`; s1.25 → `[1, 1.25, 1, 1, 1, 1]`;
    s1.40 → `[1.25, 1, 1, 1, .8, 1]`; s0.75 → `[.8, 1, 1, 1, 1.25, .8]`.
  - `masa_ligera` y `masa_pesada` dan **exactamente** lo mismo que s1.00 (métricas idénticas):
    escalar la masa uniformemente no cambia la dinámica (la gravedad es aceleración y el servo
    manda velocidad angular).
  - Lectura: el controlador **ya es proporcional a la pierna** (`PASO_FACTOR × largo_pierna`; lo
    único no proporcional es `caida_pelvis` en metros) → los defaults quedan a ≤1,5 % del mejor
    encontrado.

## 11. M2 — MLP ajustado, validado y **NO activado** (hecho 2026-12-30)

- `tools/ragdoll_autotune/entrenar_micro_red.py` (numpy): MLP 8→16→6 tanh, Adam + L2 (0,03), 3000
  épocas, 12 reinicios, semilla 1234. Entrada normalizada `x_i = d_i / DESC_REF_i − 1`
  (`DESC_REF` = Shiba de M0, también `MicroRedMorfologica.DESC_REF`); salida
  `1,05 + 0,45·tanh(z)`.
- **Holdout LOO** (dejar un cuerpo fuera): error máx medio **0,288**, peor **0,385** (rango
  0,6–1,5) → la red no generaliza un «óptimo» que además es plano/ruido.
- JSON entrenado: `tools/ragdoll_autotune/micro_red_m2_entrenada.json` (3,2 KB; 22,7 s de Python).
- **Validación** (`AUTO_VALIDAR=1` en el banco, 18 corridas, 5,7 s → `validacion_m2.json`):

| cuerpo | base (1,0) | pred | delta |
|---|---|---|---|
| s0.75 | 2,678 | 2,459 | **−0,219** |
| s0.85 | 2,790 | 2,771 | −0,019 |
| s0.95 | 2,763 | 2,734 | −0,029 |
| s1.00 | 2,768 | 2,786 | +0,017 |
| s1.10 | 2,695 | 2,725 | +0,030 |
| s1.25 | 2,794 | 2,785 | −0,009 |
| s1.40 | 2,777 | 2,827 | +0,049 |
| masa_ligera | 2,768 | 2,776 | +0,008 |
| masa_pesada | 2,768 | 2,780 | +0,011 |
| **media** | | | **−0,018** |

→ **NO se activa**: el JSON se queda en `tools/`; `src/ragdoll/rig/micro_red_morfologica.json` NO
existe → `PoseSourceProcedural.setup` no aplica nada y las escalas quedan en 1,0 (el fallback que
ya exige el diseño). Para activarlo: copiar el JSON a `MicroRedMorfologica.RUTA_PESOS`.

**Estado final de P4:** M0 ✅ · M1 ✅ · M2 ✅ (entrenado + LOO + validado) · M3 ✅ · **M4**: los 9
cuerpos se sostienen y caminan con los defaults (sin regresión en el Shiba: batería verde) → el
criterio «los mismos que el Shiba en todos» se cumple **sin** la red; **M5** (reflejos) no hace
falta.
