# Animaciones en JSON + sistema procedural reactivo — PLAN

**Estado:** 📋 PLAN (2026-12-31) — sin implementar · **Decisión:** el General aprobó el diseño y
pidió anotarlo para trabajarlo.

**Objetivo:**

1. **Las animaciones y poses se escriben en JSON** (estilo Minecraft, un archivo por animación),
   pero con **valores procedurales**: canales semánticos que alimentan al solver de
   `PoseSourceProcedural`, **no** pistas de hueso. Fáciles de editar, de añadir y de modear.
2. Un formato que la **micro-red** pueda usar: nombres, unidades y rangos estables.
3. **Acomplejar el sistema procedural**: movimiento más "inteligente" y natural, y que
   **reaccione al entorno** (terreno, giros, inercia, mirada, viento...).

> ⚠️ **No es un configurador de sintonía.** No se trata de sacar las constantes a un perfil
> global (esa fue la primera idea, descartada): se trata de que **una pose/animación completa**
> (su ciclo, sus curvas, sus offsets) sea un dato.

---

## 1. Por qué NO son keyframes de hueso

- El ragdoll **no reproduce poses, las persigue** (servo + IK + esqueleto maestro).
- Los invariantes que hacen que la marcha se vea bien viven en el código y no los da una pista
  de hueso: **fase por desplazamiento** (el pie no patina), `duty`/apoyo, alcance de pierna
  (`alcance_pierna`), `stance_of` + foot lock, pole de rodilla, `caida_pelvis`.
- Lo que el JSON debe manejar es el **espacio de control** que ya existe en
  `src/ragdoll/pose/pose_source_procedural.gd` (hoy `const`), no cuaterniones por hueso.

---

## 2. Modelo de datos

```
canal(u) = base[canal] + Σᵢ  pesoᵢ · curvaᵢ,canal(uᵢ)
```

| Pieza | Quién | Qué es |
|---|---|---|
| **canal** | vocabulario fijo (código + esquema JSON) | nombre semántico; el `RagdollRig` mapea hueso↔canal. **Nunca** nombres de hueso del modelo |
| **curva** | JSON | generador procedural (no keyframe puro) |
| **reloj `u`** | JSON lo elige | `fase` (avanza con el desplazamiento, 0..1) o `tiempo` (`hz`) |
| **peso** | lo da el runtime | nombre de la variable de estado que ya existe (`marcha`, `sprint`, `aire_sub`, `aire_baj`, `aterrizaje`, `agachar`, `nado`, `golpe`, `lean` (=`pitch_norm`), `agarre_izq`, `agarre_der`) |
| **base** | `_base.json` | pose neutra (los valores que hoy son `BRAZO_ABD`, `TORSO_YAW`…) |

### Ejemplo — la `marcha` actual expresada como JSON

```jsonc
{
  "id": "marcha",
  "version": 1,
  "reloj": "fase",          // u = fase de marcha: avanza con el desplazamiento, no con el tiempo
  "peso": "marcha",
  "canales": {
    // L: fase local p = u. Valores reales del codigo: media/largo = duty * PASO_FACTOR
    "pierna.L.frente": { "tipo": "claves", "u": "largo_pierna",
      "claves": [[0.00, 0.478], [0.52, -0.478], [0.68, -0.30], [0.84, 0.12], [1.00, 0.478]] },
    "pierna.L.altura": { "tipo": "arco", "de": 0.52, "a": 1.00, "max": 0.13 },
    "pierna.L.pie":    { "tipo": "claves", "claves": [[0.52, 0], [0.76, 26], [1.00, -6]] },
    "pierna.R":        { "tipo": "espejo", "de": "pierna.L", "desfase": 0.5 },

    "brazo.L.balanceo": { "tipo": "seno", "amp": 13.0, "fase": 0.5 },
    "brazo.L.sway":     { "tipo": "seno", "amp": 3.0,  "fase": 0.0 },
    "brazo.R":          { "tipo": "espejo", "de": "brazo.L", "desfase": 0.5 },

    "pecho.yaw":  { "tipo": "seno", "amp": 1.0 },
    "pecho.roll": { "tipo": "seno", "amp": 0.6 }
  }
}
```

### Ficheros previstos

```
resources/ragdoll/animaciones/
├── _canales.json      ESQUEMA: canal -> { u, min, max, defecto }  (valida, clamp, normaliza la red)
├── _base.json         pose de reposo (base de todos los canales)
├── marcha.json · sprint.json · idle.json · aire_sub.json · aire_baj.json
├── aterrizaje.json · agachar.json · nado.json · golpe.json · lean.json · agarre.json
```

Un archivo por animación (`id` = nombre del archivo). Un modder puede añadir un `.json` con un
`peso` existente y se suma a la mezcla; un peso **nuevo** es estado de juego → eso va en código.
El `RagdollRig` referencia su carpeta (`pose_set_dir`, default
`res://resources/ragdoll/animaciones/`) para poder tener un set por personaje.

---

## 3. Vocabulario de canales (v0 — el esquema se cierra en F0)

| Canal | Unidad | Qué hace en el solver | De dónde sale hoy (const) |
|---|---|---|---|
| `pierna.frente` | largo_pierna | desplazamiento del pie en el plano (apoyo y vuelo) | `despl` (media = `duty`·`paso`) |
| `pierna.altura` | largo_pierna | arco del pie en el vuelo | `ALTURA_PASO_FACTOR 0.13`, `ALTURA_SPRINT 1.0` |
| `pie.pitch` | deg | orientación de la planta (+ puntera abajo) | `PIE_PITCH_VUELO 26`, `PIE_PITCH_ANTES -6`, `PIE_PITCH_AIRE 14`, `PIE_PITCH_SPRINT 0.5` |
| `rodilla.polo` | largo_muslo | polo de rodilla | hoy fijo `0.9·l1` al frente |
| `pecho.incl` | deg | pitch del pecho | `TORSO_AGACHAR 32`, `TORSO_SPRINT 10`, `TORSO_GOLPE 18`, `TORSO_AIRE 8`, `TORSO_ATERRIZAJE 10`, `TORSO_LEAN_MIRAR 26` |
| `pecho.yaw` | deg | contragiro | `TORSO_YAW 1`, `TORSO_YAW_SPRINT 2.5` |
| `pecho.roll` | deg | balanceo lateral | `TORSO_ROLL 0.6`, `TORSO_ROLL_SPRINT 1.2` |
| `pecho.resp` | deg | respiración (reloj `tiempo`) | `RESP_GRADOS 0.8`, `RESP_HZ 0.25` |
| `clavicula.elevacion` | deg | elevación de clavícula | `CLAVICULA_ELEVACION 0` (+ `-4·agachar`) |
| `clavicula.protraccion` | deg | protracción | `CLAVICULA_PROTRACCION 2` |
| `brazo.abd` | deg | abducción del hombro | `BRAZO_ABD 35.6`, `BRAZO_SWAY 3`, `AIRE_BRAZO_ABD 10` |
| `brazo.flex` | deg | antepulsión / balanceo | `BRAZO_FLEX 0`, `BRAZO_SWING 13`, `BRAZO_SWING_SPRINT 24`, `BRAZO_FLEX_SPRINT 8`, `AIRE_BRAZO_FLEX 10`, `AIRE_BRAZO_SUBE 12`, `NADO…` |
| `brazo.codo` | deg | flexión extra del antebrazo | `BRAZO_CODO 0`, `CODO_SPRINT 55`, `AIRE_CODO 8` |
| `brazo.cierre` | deg | cierre del antebrazo hacia la vertical | `BRAZO_CIERRE 22.1` |
| `mano.separacion` | m | separación lateral al agarrar | `MANO_SEPARACION 0.08` |
| `dedos.cierre` | 0..1 | cierre de dedos (relajado→agarre) | `DEDO_RELAJADO 8`, `DEDO_AGARRE 55`, `CIERRE_PALM 0.18`, `CIERRE_THUMB 0.75` |
| `pelvis.tumbo` | deg | tumbado del nado | `NADO_TUMBO 70` |

**No son canales (los resuelve el solver y se quedan en código):** el `lag` de los secundarios
(se calcula de la velocidad angular del padre), el roll de la mano (`_orientar_manos`, geometría),
los poles/longitudes (del rig), el escalado de la micro-red (`escalas`).

### Generadores de curva (vocabulario cerrado)

| Tipo | Campos | Qué hace |
|---|---|---|
| `constante` | `v` | valor fijo (una pose) |
| `claves` | `claves: [[u, v], …]`, `interp: "lineal"\|"suave"` | interpola entre claves; loop si `u=1` no cierra |
| `seno` | `amp`, `freq` (ciclos por unidad de u), `fase` (0..1), `sesgo` | `sesgo + amp·sen(2π(freq·u + fase))` |
| `arco` | `de`, `a`, `max` | `max·sen(π·(u−de)/(a−de))` dentro del tramo; 0 fuera |
| `espejo` | `de`, `desfase`, `signo` (opcional) | copia otro canal desplazando la fase (L↔R) |

Válvula de seguridad: si un canal pide un valor fuera de su rango del esquema → clamp + un
`push_warning` (con nombre del archivo/canal) al cargar, no por tick.

---

## 4. Qué se queda en código (y por qué)

- **Solvers y leyes:** `ResolverIK`, `PoseMirror`, `RagdollMotor`, foot lock, anclaje de tronco
  (`_anclar_tronco`), apoyo cinemático de pies (`_anclar_pies_en_apoyo`).
- **Invariantes de la marcha:** fase avanza por desplazamiento, `stance_of`, alcance de pierna.
- **Reloj de marcha** (`paso`, `duty`): en v1 se queda en código porque lo consumen `stance_of`,
  el foot lock y el avance de `φ`. (Abierto: si un modder necesita cambiarlo → bloque `"reloj":
  {"paso":…, "duty":…}` por animación en una fase posterior.)
- **Pesos de estado:** los decide el juego (`PoseIntent`), no el JSON.
- **Micro-red:** `MicroRedMorfologica` sigue dando las escalas; `escalas[0/1]` (paso/duty de la
  pose) se siguen aplicando como hoy.

---

## 5. Carga, validación y rendimiento

- `PoseAnimSet` (o `AnimacionesPose`) se carga en `PoseSourceProcedural.setup()` con
  `FileAccess` + `JSON.parse_string`, y **se compila a arrays planos tipados** (curvas como
  `PackedFloat32Array`); el tick solo evalúa floats, **cero diccionarios por tick**.
- Validación al cargar: canal desconocido → warning y se ignora; canal ausente → defecto de
  `_canales.json`/`_base.json`; fuera de rango → clamp + warning; archivo corrupto → se queda el
  set por defecto integrado y el personaje **sigue funcionando** (fallback, patrón micro-red).
- Modding: soltar un `.json` en la carpeta del set. Recarga en `_ready` (F5 en el editor).
- Red: el perfil no viaja. La pose es función pura del estado replicado (D15/D17); los JSON son
  datos locales como el rig → en co-op deben coincidir (mismo criterio que un rig).
- Rendimiento esperado: igual o mejor que hoy (hoy ya evalúa ~60 constantes y fórmulas por tick).

---

## 6. Red neuronal — cómo encaja el JSON

Una MLP **no lee JSON**, lee un vector. El esquema `_canales.json` es lo que hace que JSON y
red hablen igual:

- **Vector canónico** = canales aplanados con el orden del esquema, normalizados por su
  `min`/`max` (los mismos que usan el clamp y la validación).
- **Salida de la red = campos con nombre** (no "6 números anónimos"): se mantiene el patrón
  robusto actual `1.0 + 0.55·(tanh z(d) − tanh z(d_ref))` → "ajuste respecto a la referencia".
- **Dataset** = pares `(descriptor del cuerpo → animación de referencia)` en el mismo JSON;
  cada fila es un archivo editable/auditable.

---

## 7. Sistema reactivo al entorno (la "inteligencia" procedural)

Hoy `PoseIntent` solo lleva **estado de juego** (velocidad, suelo, agua, pitch…). No hay
**geometría del entorno**. Se añade un paquete `PoseEntorno` (campos nuevos del intent o struct
aparte) que rellena el personaje, y una **capa reactiva** que se aplica **después** de la suma de
canales JSON, con clamp:

| Reacción | Sensor | Efecto |
|---|---|---|
| **Pisadas reales** | rayo al suelo bajo cada pie (`suelo_L/R`: punto y normal en marco esqueleto) | el objetivo del pie va a la altura REAL del terreno: rampas, escalones, rocas; clamp a `max_paso` |
| **Inclinación del terreno** | normal bajo la pelvis | cadera/pecho se inclinan con la pendiente; zancada más corta cuesta arriba |
| **Pasos de giro** | yaw de cámara/angular cuando está quieto | ciclo de pasitos cortos con **fase dirigida por el giro** (hoy el cuerpo gira de golpe y los pies se arrastran) |
| **Inercia / anticipación** | `dv/dt` y velocidad angular | pelvis lag, contra-ladeo al girar, paso de frenado |
| **Mirada a lo interesante** | puntos de interés cercanos (jugadores, enemigos, lo que apunta el puntero) | `HeadLook` va a ellos (hoy solo a la cámara); el pecho los acompaña si pasa del límite del cuello |
| **Viento** | `wind_intensity`/`wind_direction` (ya los empuja `Atmosfera`) | cola/orejas/ropa sesgados (ya existen `SEC_LAG_TOKENS`) |
| **Agua** | altura de la ola de `Ocean` bajo el cuerpo | flotación/nado sincronizados con la ola |
| **Paredes** | distancia lateral/frontal | pole del codo adaptado, la mano no atraviesa |

**Más adelante (lo de verdad "inteligente"):** **pasos independientes por pie** — cada pie decide
cuándo dar el paso según su distancia al destino en vez de una `φ` global (girar, frenar y pisar
rocas sin robotizar). No entra en las fases de abajo; queda como dirección.

La capa reactiva es **local y visual** (los huesos no se replican): los sensores leen el mundo
local del cliente, no hace falta red.

---

## 8. Plan por fases

| Fase | Entrega | Verificación (puerta de salida) |
|---|---|---|
| **F0** | `_canales.json` + `_base.json` + intérprete (`PoseAnimSet`, generadores) + **`marcha.json` e `idle.json`**; modo JSON en `PoseSourceProcedural` para esos dos estados | **Paridad numérica**: canales aplanados por tick vs. fórmula actual (fase 0..1, N muestras) diff < 1e-4; `pose_test.gd` 0 fallos |
| **F1** | Migrar **sprint, aire, agachar, nado, golpe, aterrizaje, lean, agarre, dedos** a JSON; borrar las `const` de pose de `pose_source_procedural.gd` | `pose_test` 0 · `PG_TEST` OK · escaleras 3/3 · `ik_test` 0 · `AGUA_TEST` 17/17 |
| **F2** | Sensores de **suelo por pie + pendiente** → pisadas reales | sonda en rampa/escalones (medir altura de pie vs. suelo) + fotos (`shiba_shot`) |
| **F3** | **Pasos de giro** + inercia/anticipación | sonda: girar 180° quieto sin pies arrastrados; batería |
| **F4** | **Mirada a intereses** + viento | sonda; batería |
| **F5** | Micro-red sobre el esquema (salida nombrada, dataset = JSON) | `micro_red_test` 0 + `AUTO_VALIDAR=1` sin regresión |

F0 es el punto crítico: si la **paridad numérica es exacta**, el resto es mover estados y añadir
capas sin miedo.

---

## 9. Riesgos y mitigaciones

1. **Discontinuidades en claves** (p. ej. el pitch del pie al apoyar: hoy salta de `-6` a `0`):
   la paridad se mide por muestreo con la misma convención; si el JSON no puede reproducir un
   salto, se admite `interp: "escalon"` o clave duplicada.
2. **Mezcla aditiva vs. absoluta:** el código actual es aditivo (suma pesos de estados). El
   modelo lo respeta (`base + Σ peso·curva`). Un `"modo": "absoluto"` solo si hace falta.
3. **JSON como código encubierto:** vocabulario cerrado de generadores, sin expresiones libres
   ni scripting. Todo lo que se pueda escribir se valida contra el esquema.
4. **Rendimiento:** compilación a arrays tipadas al cargar, nunca parseo ni diccionarios por tick.
5. **Mods que rompan la pose:** clamp + warning + fallback al set por defecto.
6. **Red:** los JSON no viajan; perfiles distintos entre clientes en co-op = como rigs distintos.

---

## 10. Preguntas abiertas

- ¿Un archivo por animación (propuesto) o un JSON por personaje con todas dentro?
  (Un archivo por animación es mejor para mods y merges; un `_base.json` compartido.)
- Orden de F2/F3: propuesto terreno primero (mayor impacto visual). ¿Preferencia?
- ¿El `duty`/`paso` (reloj) pasa también a JSON más adelante?
- ¿Los mods podrán declarar **estados nuevos** (pesos) o solo animaciones sobre pesos
  existentes? (propuesto: solo animaciones; un estado nuevo es código de `PoseIntent`.)
