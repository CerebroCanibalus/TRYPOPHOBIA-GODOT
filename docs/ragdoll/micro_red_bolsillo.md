# Micro-red de bolsillo — adaptación morfológica y reflejos a coste $0

**Estado:** ✅ **implementada y ACTIVA** (2026-12-30): M0/M1/M2/M3/M4 hechos; pesos en
`src/ragdoll/rig/micro_red_morfologica.json`; validación Δmedio **+0,5516** (§10-11).  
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

**Los 6 parámetros se REDEFINIERON (2ª vuelta, 2026-12-30) a los que de verdad dependen del
CUERPO**: la primera versión (`paso`, `altura_paso`, `duty`, `brazo_abd`, `brazo_swing`, `torso`)
eran todos relativos al largo de pierna (ya proporcionales) y el autotune no encontró patrón
(§10-11). Los que NO escalan con el cuerpo son los que están **en metros** en el controlador:

| # | Salida | Qué multiplica (default) | Dónde se aplica |
|---|---|---|---|
| 0 | `bajada` | `BAJADA_MARCHA` (0,075 m) y `BAJADA_SPRINT` (0,09 m) | `RagdollCharacter._seguir_logic` |
| 1 | `agachado` | `ALTURA_AGACHADO` (0,16 m) | `RagdollCharacter` (`_actualizar_logic`, `_actualizar_intent`) |
| 2 | `sonda` | `STEP_SONDA` (0,32 m) | `RagdollCharacter._actualizar_logic` |
| 3 | `paso_max` | `MAX_PASO` (0,45 m) | `RagdollCharacter` (`_actualizar_logic`, `_seguir_logic`) |
| 4 | `paso` | `PASO_FACTOR` (0,80, fracción de pierna) | `PoseSourceProcedural` (`escalas[0]`) |
| 5 | `duty` | `DUTY` (0,60, fracción del ciclo; se clampa a 0,35..0,80) | `PoseSourceProcedural` (`escalas[1]`) |

Rango 0,6..1,5, `1.0` = los defaults tuneados del Shiba.

- `RagdollCharacter.escalas_morfo` (6) + `aplicar_escalas_morfo(e)` (clampa y **reenvía [4],[5]** a
  `PoseSourceProcedural.aplicar_escalas`, que clampa y recalcula `_paso`; `_altura_paso` NO se
  escala). `RagdollCharacter._em(i)` es la escala que usan los 4 sitios en metros.
- La carga de la micro-red vive en **`RagdollCharacter._crear_componentes`** (después de
  `pose_source.setup`): `cargar()` + `descriptor(animated_skel, rig_config)` + `predecir` +
  `aplicar_escalas_morfo`. Sin JSON → todo 1.0 y sin aviso.

## 9. M3 — `MicroRedMorfologica` (hecho 2026-12-30)

`src/ragdoll/runtime/micro_red_morfologica.gd` (`class_name MicroRedMorfologica`):
MLP `8 → 16 → 6` con `tanh`, pesos en JSON (`w1` 128, `b1` 16, `w2` 96, `b2` 6 floats), GDScript
puro sin GPU. `cargar(ruta)` valida forma y NaN; `predecir(descriptor)` devuelve 6 escalas
**clampeadas** a 0,6..1,5; sin pesos válidos (inexistente, JSON corrupto, descriptor ≠ 8) devuelve
todo 1.0 y avisa UNA vez.

**La salida es el AJUSTE respecto al cuerpo de referencia** (`DESC_REF` = descriptor exacto del
Shiba): `escala_k = 1.0 + 0.55·(tanh(z_k(d)) − tanh(z_k(DESC_REF)))`. Así el Shiba recibe
**exactamente 1.0** (= sus defaults tuneados por el usuario) con cualquier peso, y la red solo
mueve los números de los otros cuerpos. (El 1.5 requiere amplitud ≥ 0.5: con `1.05+0.45·tanh` el
1.5 era inalcanzable.)

`tests/ragdoll/micro_red_test.gd` — **TODO OK**: descriptor del Shiba (tabla de §8), sin JSON → 1.0,
pesos 0 → 1.0, **`DESC_REF` → exactamente 1.0 con pesos fuertes**, entrada lejos de la referencia →
clamp 1,5 / 0,6, JSON corrupto → fallback, descriptor ≠ 8 → fallback, `PoseSourceProcedural.
aplicar_escalas([paso, duty])` clampa y escala `_paso` (no `_altura_paso`), `_duty_v()` usa `duty`,
`RagdollCharacter.aplicar_escalas_morfo` clampa las 6, `_em(i)` y reenvía las 2 últimas, y **M4**
(JSON activo: carga + el descriptor del Shiba da 1.0).

**Estado:** M0 ✅ · M1 ✅ · M2 ✅ · M3 ✅ · **M4 ✅ (la red ESTÁ ACTIVA)**.

---

## 10. M1 (2ª vuelta) — BANCO CON REFERENCIA, AGACHADO Y ESCALÓN (2026-12-30)

`tools/ragdoll_autotune/autoajuste.gd` (`SceneTree` headless, `--fixed-fps 60`).

- **Cuerpos sintéticos** = se escalan los **DATOS** del rig del Shiba: rest del esqueleto
  (`set_bone_rest`), `PhysicalBone3D` (`transform`, `body_offset`, `joint_offset`), colliders
  (`BoxShape3D.size`, `CapsuleShape3D.radius/height`, `SphereShape3D.radius`, ShapeCasts) y masa
  (`× s³`). **NO se escala el nodo** (Godot ignora `scale` en los cuerpos físicos). 9 cuerpos:
  `s` = 0,75 · 0,85 · 0,95 · 1,00 · 1,10 · 1,25 · 1,40 (masa `s³`) + `masa_ligera` (0,6) y
  `masa_pesada` (1,6). Al personaje se le da un **rig duplicado con la masa escalada** para que su
  descriptor (el de `_ready`) sea el mismo que usa el banco.
- **0) REFERENCIA**: se mide el Shiba con los defaults → `alcance andando = 1.0198`,
  `alcance agachado = 0.7917` (`PoseSourceProcedural.alcance_pierna()`, ver abajo).
- **Una corrida** = asentar 100 ticks · **caminar** 180 · **agacharse** 60 (quieto) · **subir un
  escalón de 0,40 m** 120 (mundo fijo: el peldaño mas alto de `escaleras_test`; la cápsula sí
  escala con el cuerpo).
- **Las 6 escalas** (descenso por coordenadas, candidatos **0,8 / 1,25 / 1,5** por coordenada → 19
  corridas/cuerpo) = `[bajada, agachado, sonda, paso_max, paso, duty]` (§8).
- **Métrica nueva**: `PoseSourceProcedural.alcance_pierna()` — ratio `dist(cadera, pie más lejano)
  / (l1+l2)` **analítico** (el extremo del apoyo: `sqrt((rest_len − caida)² + media²)/largo`, sin
  ruido de muestreo). 1.0 = pierna recta; **> 0,999 = el `ResolverIK` recorta el objetivo**.
- **Score** (a maximizar; **la dinámica va con zona muerta** porque `up_col` y `sigma` tienen
  ruido de fase ±0,03 y solo deben vetar lo malo):
  `1 + clamp(v/v_obj) − 4·max(0, 0,75−up_min) − 4·max(0, 0,85−up_end) − 3·max(0, σ/media−0,20)`
  `− 2·|alcance_andando − REF| − 2·|alcance_agachado − REF| − 1,5·(no subió el escalón)`
  `− 0,02·‖esc−1‖²` (−2 si `up_end < 0,6`). `up_min` solo de marcha+agachado (el transitorio del
  escalón es caótico) y `up_end` = media de los últimos 20 ticks agachado.
- **Resultado**: **171 filas en 80 s** (`dataset_m1.json`), determinista. Etiquetas por cuerpo:

| cuerpo | bajada | agachado | sonda | paso_max | paso | duty | base → best |
|---|---|---|---|---|---|---|---|
| s0.75 | 0,8 | 0,8 | 1,0 | 1 | 1 | 1 | 1,792 → 1,953 (+0,161) |
| s0.85 | 0,8 | 0,8 | 1,0 | 1 | 1 | 1 | 1,899 → 1,964 (+0,065) |
| s0.95 | 1,0 | 1,0 | 1,0 | 1 | 1 | 1 | 1,970 → 1,970 (0) |
| s1.00 | 1,0 | 1,0 | 1,0 | 1 | 1 | 1 | 2,000 → 2,000 (0) |
| s1.10 | 1,0 | 1,0 | **1,25** | 1 | 1 | 1 | 0,445 → 1,944 (+1,499) |
| s1.25 | **1,25** | **1,25** | **1,25** | 1 | 1 | 1 | 0,388 → 1,991 (+1,603) |
| s1.40 | **1,25** | **1,50** | **1,50** | 1 | 1 | 1 | 0,362 → 1,956 (+1,594) |
| masa_ligera | 1,0 | 1,0 | 1,0 | 1 | 1 | 1 | 2,000 → 2,000 (0) |
| masa_pesada | 1,0 | 1,0 | 1,0 | 1 | 1 | 1 | 2,000 → 2,000 (0) |

- **Lectura**: (a) los cuerpos grandes **no suben el escalón con el default**: la cápsula escala
  (`R = 0,3·s`) y la sonda no (`0,32`), así que `R > STEP_SONDA` lo choca y no lo ve (`s1.10`:
  0,33 > 0,32). `sonda` lo arregla. (b) `bajada` y `agachado` son metros: para conservar el ratio
  de extensión de pierna de la referencia tienen que escalar con el cuerpo. (c) `paso_max` (arriba
  de 0,40 m del mapa: 0,8 → 0,36 falla), `paso` y `duty` quedan en 1,0 (relativos al largo de pierna
  ya bien; moverlos desvía el alcance y baja el score). La masa uniforme no cambia nada.

## 11. M2 (2ª vuelta) — MLP con salida = AJUSTE respecto a la referencia, y ACTIVADA (2026-12-30)

- `tools/ragdoll_autotune/entrenar_micro_red.py` (numpy, 28 s): MLP 8→16→6 tanh, Adam + L2 (0,01),
  3000 épocas, 12 reinicios, semilla 1234, **peso doble para `sonda`** en el MSE (es un sí/no de
  1,5 puntos en el score). Entrada `x_i = d_i / DESC_REF_i − 1`; salida
  `1,0 + 0,55·(tanh(z(x)) − tanh(z(0)))` → **el cuerpo de referencia (Shiba) recibe exactamente 1.0
  con cualquier peso** (la red solo aprende el ajuste para los otros cuerpos).
- **Holdout LOO**: error máx medio **0,108**, peor **0,215** (la 1ª vuelta daba 0,288 / 0,385: los
  objetivos eran ruido).
- JSON: `tools/ragdoll_autotune/micro_red_entrenada.json` (3,6 KB) → **copiado a
  `src/ragdoll/rig/micro_red_morfologica.json`** (la red ESTÁ ACTIVA).
- **Validación** (`AUTO_VALIDAR=1`, `validacion_m2.json`; score con predicción − score con 1,0):

| cuerpo | base (1,0) | pred | delta |
|---|---|---|---|
| s0.75 | 1,792 | 1,926 | **+0,134** |
| s0.85 | 1,899 | 1,983 | +0,084 |
| s0.95 | 1,970 | 1,994 | +0,025 |
| s1.00 | 2,000 | 2,000 | **0,000** (es la referencia: 1.0 exacto) |
| s1.10 | 0,445 | 1,991 | **+1,546** |
| s1.25 | 0,387 | 1,984 | **+1,596** |
| s1.40 | 0,362 | 1,966 | **+1,605** |
| masa_ligera | 2,000 | 1,990 | −0,010 |
| masa_pesada | 2,000 | 1,984 | −0,016 |
| **media** | | | **+0,5516** |

- **Salida de la red** (lo que aplica `RagdollCharacter`): p.ej. s1.25 →
  `[1.19, 1.29, 1.25, 1, 1, 1]`; s1.40 → `[1.27, 1.45, 1.50, 1, 1, 1]`; s0.75 → `[0.79, 0.82,
  0.93, 1, 1, 1]`; s1.00 → `[1, 1, 1, 1, 1, 1]`.
- **Batería con la red activa**: `micro_red_test` TODO OK (incl. M4), `pose_test` TODO OK (0
  fallos; el Shiba queda intacto), `escaleras_test` 3/3, `ik_test` 0, `PG_TEST` (up_col 0,969,
  error máx 52,5° hand.R, salto PASS), `AGUA_TEST` 17/17.
- **Nota de margen**: la sonda solo necesita `> R` de la cápsula (si un tick la cápsula toca el
  escalón, el sondeo del tick siguiente ve el peldaño y la cápsula sube antes de `move_and_slide`);
  `s1.10` predice 1.07 → 0,342 > 0,33 ✓.
- **M5** (reflejos) no hace falta. **Pendiente**: aplicar la red a los otros personajes reales
  cuando existan sus rigs (el descriptor + `RagdollCharacter` ya son genéricos).
- **OJO (medido)**: las escenas legacy `coneja_player.tscn` y `ragdoll_character.tscn` tienen
  descriptores fuera de rango (`altura` 3,3–4,0 m y `masa` 0,0 porque su `rig_config` no tiene
  `physical_bones` con esos nombres) → la red extrapola y da `[1.35, 1.5, 1.5, 1, 1, 1]` y
  `[1.24, 1.39, 1.41, 1, 1, 1]`. Es inocuo ahí (coneja no tiene `Logic`; `ragdoll_character` solo
  vive en el demo de agua, `AGUA_TEST` 17/17) pero avisa: un rig nuevo debe traer su
  `rig_config.physical_bones` bien poblado o el descriptor miente en masa y altura.
