# IK en los modelos — estándar obligatorio del personaje

**Estado:** 🟢 **estándar implementado en Shiba y Coneja (2026-12-29)** — los dos modelos traen ya los 8
huesos IK + `IK_Root`; `RigReport` da 0 errores y `tests/ragdoll/ik_test.gd` pasa con 0 fallos en ambos
(ver §9). Los modelos nuevos de las 10 especies nacen con el mismo estándar.  
**Ámbito:** modelos de personajes jugables (Shiba y las 10 especies).  
**Relacionados:** [`animacion_procedural.md`](animacion_procedural.md) · [`micro_red_bolsillo.md`](micro_red_bolsillo.md) · [`docs/ragdoll/README.md`](README.md)

> **Decisión:** podemos alterar los modelos, y **debemos hacerlo**. Un modelo de personaje jugable
> **no está completo** si no trae sus **huesos IK** (objetivos y polos) con el estándar. Son parte
> fundamental del funcionamiento, no un adorno: de ellos come la locomoción procedural, el agarre y
> la adaptación a las 10 complexiones.

---

## 1. Por qué el IK va en el modelo

- **Los polos de rodilla y codo dejan de ser magia del generador.** Antes el código tenía que
  suponer hacia dónde flexiona una rodilla o un codo (y se ha medido el problema: "ala de pollo",
  brazos torcidos, hombro con 95° de twist). El modelo lo declara con un hueso de polo.
- **Los objetivos de pie y mano son datos, no fórmulas frágiles.** El ciclo de marcha mueve
  `IK_Foot.L/R`; el agarre mueve `IK_Hand.L/R`; el solver resuelve las rotaciones de la cadena.
- **Un mismo cerebro para 10 cuerpos.** Si todos los personajes traen los mismos huesos IK con el
  mismo nombre semántico, el generador procedural es uno solo; lo único que cambia son las
  proporciones (que salen del propio rig).
- **El modelo es la fuente de verdad.** El rig de ragdoll (`RagdollRig`), el descriptor morfológico
  y el generador se derivan del modelo; no se duplican números a mano.
- No rompe la REGLA DURA: los **huesos físicos** (`PhysicalBone3D`) siguen siendo datos de escena.
  Los huesos IK son huesos **auxiliares, no deformantes y sin cuerpo físico**.

---

## 2. Realidad de Godot/glTF (para no diseñar en el aire)

- **glTF no exporta constraints de IK.** Exporta la jerarquía de huesos y la pose de reposo. Los
  *huesos* de control (objetivos y polos) **sí** sobreviven al export; las restricciones de Blender
  **no**. Por eso el solver vive en el juego (código determinista), leyendo esos huesos.
- **Sobre `TwoBoneIK3D` de Godot:** este repo ya midió (2026-11-04) que el modificador `TwoBoneIK3D`
  no escribía la pose en este esqueleto (la mano del esqueleto animado se quedaba colgando). El
  estirón de brazo se resolvió entonces por el servo (`_estirar_brazo_agarrado`). El plan es un
  **solver propio** de 2 huesos (analítico, con objetivo + polo), sin depender del modificador; si
  alguna vez se quiere usar `TwoBoneIK3D`, hay que re-validarlo (y recordar que la pose modificada
  solo es válida en `modification_processed`).
- En Blender **sí** se usan constraints de IK para autorar y validar el modelo (pose de prueba,
  estiramientos, flexión correcta). Se exporta el GLB con los huesos de control y se comprueba que
  están.

---

## 3. Estándar de huesos

### 3.1 Núcleo (los 15 cuerpos físicos + huesos de la cadena)

Los que ya conocemos (Shiba): pelvis `spine`, pecho `spine.003`, cabeza `head`, brazos/antebrazos/
manos ×2, muslos/espinillas/pies ×2. Sus nombres **pueden variar por modelo**: el rig los mapea.
El generador nunca los nombra directamente: usa **slots** (`muslo.L`, `antebrazo.R`, ...).

### 3.2 Huesos IK de control (obligatorios)

Huesos **no deformantes** (sin pesos de vértice), hijos de un control raíz del esqueleto (o del
hueso raíz del armature). Nombres canónicos (se admiten alias en el rig, pero el estándar es este):

| Hueso | Qué representa | Dónde va en reposo | Uso |
|---|---|---|---|
| `IK_Foot.L` / `IK_Foot.R` | **objetivo** del pie: centro de la articulación del tobillo | bajo el tobillo, a ras de suelo | fase de marcha, apoyo anclado, pie en vuelo, nado |
| `IK_Knee.L` / `IK_Knee.R` | **polo** de rodilla | delante de la rodilla, dirección +adelante del personaje | hacia dónde flexiona la rodilla |
| `IK_Hand.L` / `IK_Hand.R` | **objetivo** de la mano: centro de la muñeca | delante del pecho / a los lados, según pose neutra | pose neutra, guardia, estirón de agarre al puntero |
| `IK_Elbow.L` / `IK_Elbow.R` | **polo** de codo | detrás/afuera del codo | hacia dónde flexiona el codo |
| `IK_Look` (opcional) | objetivo de mirada | delante de la cara | alternativa a `HeadLook`; no obligatorio |
| `IK_Pelvis` / `CTRL_Root` (opcional) | control de cadera/raíz | en la pelvis / suelo | posturas de agacharse, salto, levantarse |

**Convenciones semánticas:**

- `.L` / `.R` = izquierda / derecha **del personaje** (no de la cámara).
- `IK_Foot` es el **tobillo**, no la punta del pie. La orientación del pie (planta) se resuelve
  aparte (hueso `pie`), con la planta paralela al suelo en apoyo salvo indicación.
- Los polos son **posiciones**, no direcciones: el solver usa la dirección desde la articulación
  (rodilla/codo) hacia el polo; por eso se colocan delante (rodilla) o detrás/afuera (codo).
- Los huesos IK **no** se skinnean al mesh. No son `PhysicalBone3D`.

### 3.3 Alias / mapeo

`RagdollRig` guarda el mapeo canónico → nombre real:

```gdscript
@export var ik_bones := {
	"foot_l": &"IK_Foot.L", "foot_r": &"IK_Foot.R",
	"knee_l": &"IK_Knee.L", "knee_r": &"IK_Knee.R",
	"hand_l": &"IK_Hand.L", "hand_r": &"IK_Hand.R",
	"elbow_l": &"IK_Elbow.L", "elbow_r": &"IK_Elbow.R",
}
```

`RigForge` rellena esto al leer el modelo; `RigReport` **falla** si falta un IK obligatorio.

---

## 4. Flujo de autoría (Blender → Godot)

1. **Armature:** huesos del núcleo + huesos IK de control. Los control se colocan en la pose de
   reposo (T/A) según la tabla.
2. **Constraints en Blender (solo para validar):** IK de 2 huesos en piernas y brazos con sus
   targets y polos. Probar: pie en el suelo, sentadillas, mano al objetivo, giro de hombro.
3. **Exportar GLB** con todos los huesos (deformantes + control). Las constraints no viajan; los
   huesos sí.
4. **Godot:** `RigForge` lee huesos y cadenas; escribe `RagdollRig` con `ik_bones`, longitudes de
   pierna/brazo, apertura de caderas/hombros, alturas y el descriptor morfológico (8 floats).
5. **`RigReport`:** comprueba lo siguiente y **no deja guardar** si falla:
   - los 15 huesos del núcleo;
   - los 8 huesos IK obligatorios con sus alias;
   - que los pies estén bajo los tobillos y los polos a una distancia razonable;
   - que los huesos IK no estén skinned ni tengan `PhysicalBone3D`.
6. **Pose procedural:** el generador escribe posiciones de `IK_Foot`/`IK_Hand` y `IK_Knee`/`IK_Elbow`
   en el espacio del personaje; el solver devuelve las rotaciones de las cadenas; `pose_of()` las
   expone como hoy.

---

## 5. Qué hace el solver (nuestro, determinista)

- **Entrada:** cadena de 2 huesos (raíz → medio → extremo), longitudes reales del rig, posición del
  objetivo (`IK_Foot` / `IK_Hand`) y posición del polo (`IK_Knee` / `IK_Elbow`), en el marco del
  personaje.
- **Proceso:** IK analítico de 2 huesos:
  1. vector raíz→objetivo; si excede `L1+L2−ε` se recorta (el brazo/pierna no se estira más de lo
     que mide; **no** se estira como chicle);
  2. ley del coseno → ángulos de cadera/hombro y rodilla/codo;
  3. plano de la cadena fijado por el polo (dirección del polo proyectada);
  4. orientaciones de los huesos → poses locales en el esqueleto maestro.
- **Salida:** se escriben las rotaciones de los huesos del núcleo en `animated_skel`; `RagdollMotor`
  las persigue como siempre. No toca Huesos Físicos, joints, masas ni `body_offset`.
- **Límites:** clamp de alcance, de flexión y de twist; si el objetivo queda dentro del torso o
  detrás del personaje, se aplica un límite (hoy el estirón de brazo se capa a 65° por la misma
  razón).
- **Coste:** unas pocas decenas de operaciones por cadena (4 cadenas), despreciable a 60 Hz.

---

## 6. Cómo encaja con el sistema actual

| Pieza actual | Cambio con IK en el modelo |
|---|---|
| `RagdollMotor` (servo) | **Sin cambios**: sigue persiguiendo poses objetivo. |
| `RagdollCharacter._calcular_objetivos` | `pose_of()` sigue viniendo del esqueleto animado; las cadenas ya salen resueltas por IK. |
| `_estirar_brazo_agarrado` | Se sustituye en P2 por `IK_Hand` = punto del puntero (con alcance y polo). Hasta entonces, se queda. |
| `_seguir_logic` + `_pie_en_apoyo_por_clip` | El apoyo pasa a `stance_of()` del ciclo; los pies ya no se infieren del clip. `IK_Foot` es el objetivo de pie. |
| `RagdollRig` | Gana `ik_bones`; `RigForge`/`RigReport` actualizados. `ik_arm_left/right` (cadenas) se conservan o se derivan. |
| `PoseMirror` | Los huesos IK (sin cuerpo) no deben aparecer en la malla: `PoseMirror` copia la pose local de huesos sin cuerpo; los IK no skinned no deforman nada. No se mueven con el servo. |
| Modelos de las 10 especies | Todos deben traer el estándar. Shiba y Coneja se **auditan y se les añaden** los huesos IK en P0.5. |
| `tests/ragdoll` / playground | Se añaden comprobaciones de que los objetivos IK existen y que el pie/apoyo sale como se pide. |

---

## 7. Lista de verificación por modelo (Definition of Done)

- [ ] Núcleo de 15 huesos presente y con los mismos slots.
- [ ] `IK_Foot.L/R`, `IK_Knee.L/R`, `IK_Hand.L/R`, `IK_Elbow.L/R` presentes (nombre o alias mapeado).
- [ ] IK validado en Blender: rodilla y codo flexionan en el sentido correcto; pie llega al suelo;
      mano llega al objetivo; sin twist raro de hombro.
- [ ] Los huesos IK no están skinned y no son `PhysicalBone3D`.
- [ ] GLB reexportado **con** los huesos de control.
- [ ] `RigForge` corre sin errores y `RigReport` da 0 fallos para los IK.
- [ ] En el juego: idle, caminar, agarrar/estirar, agacharse y levantarse usan los IK.
- [ ] El descriptor morfológico de 8 floats se calcula del modelo (para la micro-red).

---

## 8. Riesgos y preguntas abiertas

- **Piernas**: **todos los personajes son humanoides de pierna completa** (muslo → espinilla → pie,
  sin corvejón ni digitígrado). Decisión del General (2026-12-29): el estándar de 2 huesos + pie
  cubre a las 10 especies sin hueso extra ni variante del solver por especie.
- **Manos con dedos**: el IK de brazo no cierra la mano; el rizo de dedos va en `Secundarios`
  (procedural).
- **glTF y huesos auxiliares**: verificar en un export real de Shiba/Blender que los huesos de
  control salen en el `.glb` y que el `.import` de Godot los conserva; medir con `RigForge`.
- **¿Reutilizar `TwoBoneIK3D`?** Solo si se re-valida; el plan no depende de él.
- **Polos con personajes girados**: el polo debe expresarse en el marco del personaje (adelante
  del personaje), no en mundo, para que gire con el rumbo.

---

## 9. Implementación hecha (2026-12-29)

**Los huesos se añaden con `tools/ragdoll/ik_en_modelos.py`** (Python stdlib, sin Blender): lee el
`.glb`, calcula las posiciones desde los huesos del modelo y **solo añade** al JSON (9 nodos nuevos,
su entrada en `skin.joints` y su matriz de bind al final del chunk binario). Medido: el prefijo
binario viejo es idéntico byte a byte y `meshes`/`images`/`materials`/`textures`/`accessors` viejos
no cambian — **no se toca malla ni textura**.

- Jerarquía: `Armature/metarig` → `IK_Root` (hueso raíz nuevo, sin cuerpo) → los 8 huesos IK.
  No cuelgan de un hueso físico (`RigForge._longitud_hacia_hijo` mide por el primer hijo).
- Colocación en reposo: `IK_Foot` = tobillo, `IK_Hand` = muñeca; `IK_Knee` = rodilla + adelante
  (+Z glTF) × 0,8·largo del muslo; `IK_Elbow` = codo − detrás (−Z) × 0,8·largo del brazo.
- `RagdollRig` gana `ik_bones` (mapeo canónico→real) + `ik_leg_left/right`; `RigForge` detecta los
  huesos por nombre (acepta alias `ik_foot_l`, `IK_FootL`…), `RigReport` falla si falta alguno o si
  un IK está en la tabla de huesos físicos. Shiba y Coneja llevan ya `ik_bones` en su `.tres`.
- **`ResolverIK`** (`src/ragdoll/runtime/resolver_ik.gd`): IK analítico de 2 huesos (ley del coseno),
  objetivo = posición de `IK_Foot`/`IK_Hand`, polo = posición de `IK_Knee`/`IK_Elbow`, recorte de
  alcance a `0,999·(L1+L2)` y giro de camino corto (sin tocar el twist). Escribe
  `set_bone_pose_rotation` en el esqueleto animado.
- **Evidencia** (`godot --headless -s res://tests/ragdoll/ik_test.gd`): Shiba (`huesos=77`) y Coneja
  (`huesos=62`) — 8/8 huesos IK presentes, `RigReport` 0 errores, 4 cadenas montadas, pata y brazo
  alcanzan el objetivo con error 0,0000 m, la rodilla dobla +Z y el codo −Z, objetivo fuera de
  alcance recortado a 0,780 m (Shiba) / 2,449 m (Coneja), sin NaN. **RESULTADO: TODO OK (0 fallos)**.
- Después de tocar un `.glb` hay que reimportar: `Godot --headless --path <proj> --import` (y si una
  importación falló antes, quitar `valid=false` del `.import` o el editor lo salta).
