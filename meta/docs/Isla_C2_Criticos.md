# Isla C2 (`maps/misiones/isla_c2`) — críticos y pendientes

**Medido 2026-12-29** con el taller de Blender headless de fuera del repo
(`..\TallerBlender\scripts\espacial.py` · `renderizar.py` · `quitar_objetos.py`) y leyendo el
JSON del `.gltf`. Todo lo de aquí son **números medidos**, no impresiones.

Contexto: ese día se limpió el **mar viejo del modelador** de `isla.gltf`
(1.214 `MAR-01_Lamina_de_mar` + `MAR_lejano`): 13.843 → **12.628 nodos**, −87.410 tris.
Quedan `MAR-02_Restos_a_la_deriva_*` (55) y `MAR-04_Bote_amarrado_*` (17).

---

## 🔴 CRÍTICO 1 — 12.596 `MeshInstance3D` sin instanciar (rendimiento)

El mapa entra al motor como **12.596 nodos de malla**, uno por brizna/piedra. El 75 % son
cuatro cosas repetidas:

| familia | nodos | qué es |
|---|---:|---|
| `Cesped` (`Cesped_mata`) | 2.511 | briznas de hierba |
| `PAN-02` | 1.283 | juncos |
| `FLO-08` | 896 | Salitrera |
| `FLO-05` | 878 | Flor de jaculatoria |
| `FLO-11` | 723 | Maguey de repisa |
| `TER-01` | 723 | rocas de marea |
| `FLO-03` | 716 | Barbacana |
| `FLO-01` | 714 | Candelaria |
| `FLO-16` | 487 | árbol mayor |
| `PAN-01` | 474 | tocones |
| **suma top 10** | **9.405 (74,7 %)** | |

Resto con ≥ 90 nodos: `PAN-03` 474 · `TER-04` 328 · `POR-01` 307 · `FLO-02` 232 · `FLO-13` 210 ·
`NIE-01` 166 · `FAU-01` 143 · `MOB-02` 141 · `MOB-01` 121 · `RUI-01` 95. **55 familias** en total.

**Por qué es crítico:** cada nodo es un `MeshInstance3D` con su transform y su draw call.
`acabado_isla.gd` solo pone `visibility_range` a los 14 prefijos de su tabla `FLORA`
(`Cesped_mata`, `FLO-01/02/03/05/08/09/11/13/14/16`, `PAN-02`); el resto (p. ej. `PAN-01`,
`PAN-03`, `TER-04`, `NIE-01`, `FAU-01`, `MOB-*`, `RUI-01`) **no tiene recorte de distancia** y se
dibuja siempre.

**Camino recomendado (en este orden):**
1. **`MultiMeshInstance3D` por asset** (son estáticos): un MultiMesh con la malla del modelo y las
   N matrices; 1 draw call por familia → de ~12,6k a ~55. El `visibility_range` va en el
   MultiMesh (o `custom_aabb` + el mismo truco de `FLORA`). El glTF puede quedarse como está: el
   MultiMesh lo genera un script al cargar a partir de los nodos (y los oculta), o se saca un JSON
   de matrices con un script del taller.
2. Alternativa en Blender: **join por familia y módulo** (p. ej. celda de 8 m) antes de exportar.
   Sube el triángulo por malla pero quita el coste de nodo; peor para LOD que MultiMesh.
3. Los colliders de `acabado_isla.gd` (`ROCAS`, `TRONCOS`, `CAIDO`) se calculan con
   `mi.global_basis` / `mi.mesh`: **si se pasa a MultiMesh hay que adaptar `_ready()`** (y el
   `punten` de convexas por malla).

---

## 🔴 CRÍTICO 2 — El mar nuevo del editor está a altitudes equivocadas y solapado

`isla_jugable.tscn` instancia `mar.tscn` 6 veces + `PantanoAgua` (medido en el `.tscn`, coords
glTF/Godot, Y arriba):

| nodo | Y | cubre (X · Z) |
|---|---:|---|
| `MAR-01` viejo (borrado) | **−0.35** (malla ±0.03) | — |
| `MAR_lejano` viejo (borrado) | **−0.40** | — |
| `Mar` | **2.5636** | X −663..−37 · Z ±1185 |
| `Mar2` | **2.5636** | X 350..814 · Z ±1182 |
| `Mar3` | **1.2258** | X −217..352 · Z −1912..982 |
| `Mar4` | **1.2258** | X −165..299 · Z −817..1546 |
| `Mar5` | **1.2258** | X −380..514 · Z −249..2114 |
| `Mar6` | **1.2258** | X −217..352 · Z −2361..533 |
| `PantanoAgua` | 4.1908 | X −18..265 · Z −95..106 |

**Lo que está mal (las tres cosas, medidas):**

1. **Dos altitudes para el mismo mar**: `Mar`/`Mar2` a 2,56 y `Mar3..6` a 1,226 → escalón de
   **1,34 m** en los bordes donde se tocan.
2. **El mapa está construido para mar a −0.35**:
   - muelle `RUI-02`: Y de **−1.90 a 1.10** → con mar a 1,226 el muelle queda 0,13 m bajo agua;
     con 2,56 ni se ve.
   - botes `MAR-04`: Y de **−0.60 a 4.65**; restos `MAR-02`: −0.02 a 6.43.
   - terreno (`Isla_terreno-col`, 243.599 vértices, Y −3.2..50.28): **5,7 % de vértices** por
     debajo de −0.35 · ~12 % por debajo de 1,2 · **26,6 % por debajo de 2,56**.
   - `espacial.py --nivel-agua -0.35`: 14 objetos mojados, 0 sumergidos.
     `--nivel-agua 2.56`: **2.001 objetos SUMERGIDOS** (todos los `PAN-03`, 306 `PAN-02`, 186
     `Cesped`, 136 `FAU-01`, 126 `FLO-05`, 111 `FLO-08`, 73 `TER-01`…) + 2.200 mojados.
3. **Se pisan coplanarios**: 4 planos a la vez a la misma Y (1,2258) sobre el centro del mapa y
   sobre el spawn de Iza (−75, −82). El shader del océano (refracción + pantalla) se ejecuta
   **4 veces por píxel** y se mezclan entre sí (z-fighting/orden). En mar abierto O/E, 1 capa;
   al N/S, 3; el centro suma además `PantanoAgua`.

**Arreglo propuesto:**
- una sola Y para todo el mar, **≈ −0.35** (o −0.30: ojo con `tide_amplitude = 0.9` de `ocean.gd`
  y `tide_level` del material, que suben/bajan la superficie);
- planos que **no se solapen** entre sí (2–4 rectángulos que cubran el mapa sin cruzarse, o uno
  grande con `MarLejano` para el horizonte);
- revalidar con `espacial.py --nivel-agua <Y>` que sumergidos = 0 y que el muelle asoma.

### 2b — `PantanoAgua` a 4.19 vs los `PAN-03` a 1.56–1.96 (revisar)
Los 474 `PAN-03_Burbujon_*` están en **1,56–1,96** (X 1..220 · Z −84..91, justo debajo del plano
del pantano) → con el agua a 4,19 quedan **~2,2 m por debajo**. Terreno en esa caja: p10 1,60 ·
p50 7,65. O la Y del pantano está alta, o los burbujones bajos. **Confirmar cuál es la cota del
pantano antes de tocar.**

---

## 🟠 PENDIENTE 3 — `acabado_isla.gd` tiene la rama del mar muerta

`src/maps/acabado_isla.gd` (l. 61-77) sigue contando nodos `MAR-01`/`MAR_lejano` para apartarlos.
Como ya no hay ninguno, `mar == 0` → **`push_warning("[acabado_isla] mar 0, flora N: han cambiado
los nombres del mapa")` en cada carga**. Quitar el bloque del mar y dejar el aviso solo para
`flora == 0` (el mapa ya monta `mar.tscn`).

---

## 🟠 PENDIENTE 4 — Fuente de verdad: `isla.blend` NO es el `isla.gltf`

- `isla.blend` (13,5 MB, versionado): **11.908 objetos, solo 33 `MAR-01`, sin `MAR_lejano`**.
- `isla.gltf` (era 13.843 nodos / 1.214 `MAR-01` / `MAR_lejano`): es **otro estado**, más nuevo.
- `isla.blend1` (13,6 MB) es un backup viejo y **está versionado** (entró en `e22354f`).
- Los `extras` de los nodos dicen `generado_por: construir_mar01.py` / `construir_flo01.py` /
  `construir_cesped.py`, pero **`construir_*.py` no está en el repo**; la biblia que menciona
  `maps/misiones/petrolera_c1/fuente/LEEME.md` (`~/Documentos/tripofobia-biblia/...`) **no existe
  en esta máquina**.

→ Hoy **`isla.gltf` es la única fuente de verdad del mapa**. No regenerar desde `isla.blend`
(retrocede a 11.908 objetos y vuelve a meter 33 láminas de mar). Decidir: borrar/señalar el
`.blend`+`.blend1`, o reconstruir con un `construir_*.py` de verdad (fuera del repo, como la
petrolera) y hacerlo fuente única.

---

## 🟡 PENDIENTE 5 — Basura y duplicados

| cosa | dónde | nota |
|---|---|---|
| `RUI_muro.png.import~RF5fbb14.TMP` | `maps/misiones/isla_c2/` | suelto, untracked |
| 4.ª copia de `MAR-01_atlas.png` | `maps/misiones/isla_c2/textures/` | ya está en `isla_c2/`, `assets/env/MAR-01/` y `petrolera_c1/` |
| `MAR-01_Lamina_de_mar.gltf` (×2) | `assets/env/MAR-01/` + `isla_c2/` | ya no lo usa la Isla (sí la Petrolera: ver abajo) |
| `isla.blend1` (13,6 MB) | `maps/misiones/isla_c2/` | versionado; backup |

**La Petrolera aún tiene mar viejo:** `petrolera.gltf` trae **530 `MAR-01` + 1 `MAR_lejano`**
(mismo caso que la Isla). Cuando se le ponga `mar.tscn`, sirve el mismo script:
`quitar_objetos.py --prefijo "MAR-01_Lamina_de_mar,MAR_lejano" --extras --luces`.

---

## ✅ Lo que NO es problema (para no volver a mirarlo)

- **Contactos** (`espacial.py`, 0,05 m): 26.450 pares; **solo 4 objetos aislados**, los cuatro
  `FAU-03_Bandada.002/.011/.017/.022` → bandada volando, normal. `MAD-01` toca `Isla`/`TER`,
  `RUI-02` toca `Isla`/`MAR-02`, `SUB-01/02/03/05` y `TOR-06` tocan `Isla` y `Sub`...
- `IND-13` (`Faro`) mide **1,55 → 121,55** (120 m): ¿es la intención? Es lo más alto del mapa
  (la colina llega a 50,3). Revisar si el faro es tan alto a propósito.
- La isla en render (Workbench, `renderizar.py`, 14,6 s): fangal oscuro central, praderas al E,
  colina al frente, muelle al SE y la torre; encaja con las coordenadas.

---

## 📏 Cómo se midió (repetir cuando se toque)

```powershell
cd "D:\Mis Juegos\Tripofobia\TallerBlender"
.\bt.ps1 scripts\espacial.py "..\Repositorio\maps\misiones\isla_c2\isla.gltf" --nivel-agua 2.56 --json out\esp.json
.\bt.ps1 scripts\espacial.py "..\Repositorio\maps\misiones\isla_c2\isla.gltf" --familias MAR-02,MAR-04,RUI-02
.\bt.ps1 scripts\renderizar.py "..\Repositorio\maps\misiones\isla_c2\isla.gltf" --salida out\isla.png
```

- `espacial.py`: 6 s por corrida (importa el gltf entero). Cajas envolventes, **no** triángulos:
  el terreno (una caja enorme) "toca" a casi todo. Para "¿se apoya en qué?" vale.
- `renderizar.py`: 14,6 s a 1280×720 Workbench.
- `quitar_objetos.py` + export gltf separado: 23 s (el `.bin` pasa de 22,7 a 25,7 MB porque
  Blender re-exporta `COLOR_0` como `VEC3` float en vez de `VEC4` ubyte; el alfa era 255 en todo).

## Orden de ataque

1. **MultiMesh/join** (crítico de rendimiento) — bloquea cualquier medición de FPS del mapa.
2. **Mar a una sola Y, sin solapes** + actualizar `acabado_isla.gd` (quitar rama mar).
3. **PantanoAgua vs PAN-03**.
4. Limpieza (`.TMP`, copias, `isla.blend`/`.blend1`) y decisión de fuente de verdad.
5. Petrolera: mismo borrado de `MAR-01`/`MAR_lejano` cuando le toque el mar.
