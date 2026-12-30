extends RefCounted
class_name MicroRedMorfologica
## MICRO-RED MORFOLOGICA (P4) — MLP `8 -> 16 -> 6` con `tanh`.
##
## No controla al personaje: solo AJUSTA los numeros del controlador segun el
## cuerpo, con 6 multiplicadores alrededor de 1.0 (1.0 = los defaults del
## Shiba). Las 6 salidas son los parametros que NO escalan con el cuerpo
## (los que estan en METROS: longitud) + los 2 de estilo de la pose:
##
##   [0] bajada    -> BAJADA_MARCHA / BAJADA_SPRINT  (m)   \
##   [1] agachado  -> ALTURA_AGACHADO                (m)    | RagdollCharacter
##   [2] sonda     -> STEP_SONDA                     (m)    | (`escalas_morfo`)
##   [3] paso_max  -> MAX_PASO                       (m)   /
##   [4] paso      -> PASO_FACTOR  (fraccion de pierna)     \ PoseSourceProcedural
##   [5] duty      -> DUTY         (fraccion del ciclo)     / (`aplicar_escalas`)
##
##   * Entrada  = DESCRIPTOR del cuerpo (8 floats, ver `descriptor()`).
##   * Salida   = 6 ESCALAS, cada una clampada a [ESCALA_MIN, ESCALA_MAX].
##   * Pesos    = JSON (~3 KB) en `RUTA_PESOS`; SIN GPU, SIN dependencias,
##                determinista; aritmetica en GDScript puro.
##   * Fallback = si el JSON no existe / no carga / da NaN -> todo 1.0
##                (los defaults del procedural) y UN aviso.
##
## Estado (2026-12-30): M0/M1/M2/M3 hechos; el JSON entrenado esta en
## `RUTA_PESOS` y `RagdollCharacter` lo aplica al montar.
## Ver `docs/ragdoll/micro_red_bolsillo.md`. :v

## Arquitectura del MLP.
const N_ENTRADAS := 8
const N_OCULTA := 16
const N_SALIDAS := 6
## Referencia del DESCRIPTOR (Shiba, medido con `descriptor()`): la entrada a
## la red se normaliza como `x_i = descriptor[i] / DESC_REF[i] - 1` (la
## referencia = 0). Tiene que coincidir con `desc_ref` del JSON (M2). :v
const DESC_REF: Array[float] = [1.6110405, 0.38595662, 0.4004822, 0.58874065,
	0.7822503, 36.625, 1.054232, 1.0]
## Amplitud de la salida: `escala = 1.0 + OUT_AMP*(tanh(z) - tanh(z_ref))`.
## Con 0.55 el suelo/techo sin clamp es 0.45..1.55 y el clamp 0.6..1.5 deja
## margen (con 0.45 el 1.5 no se podia alcanzar). :v
const OUT_AMP := 0.55
## Ruta por defecto de los pesos (dato versionado).
const RUTA_PESOS := "res://src/ragdoll/rig/micro_red_morfologica.json"
## Limites de cada escala (los del plan).
const ESCALA_MIN := 0.6
const ESCALA_MAX := 1.5

var _w1 := PackedFloat32Array()
var _b1 := PackedFloat32Array()
var _w2 := PackedFloat32Array()
var _b2 := PackedFloat32Array()
## true cuando hay pesos validos cargados (si no, `predecir` da los defaults).
var cargada := false
var _avisado := false


## Las 6 escalas por defecto: todo 1.0 = los numeros de siempre. :v
static func por_defecto() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in N_SALIDAS:
		out.append(1.0)
	return out


## Carga los pesos del JSON. Devuelve true solo si tiene la forma esperada
## (las 4 matrices con el tamano de la arquitectura y sin NaN). :v
func cargar(ruta: String = RUTA_PESOS) -> bool:
	cargada = false
	_w1 = PackedFloat32Array()
	_b1 = PackedFloat32Array()
	_w2 = PackedFloat32Array()
	_b2 = PackedFloat32Array()
	if ruta == "" or not FileAccess.file_exists(ruta):
		return false
	var f := FileAccess.open(ruta, FileAccess.READ)
	if f == null:
		return false
	var txt := f.get_as_text()
	f.close()
	var dato: Variant = JSON.parse_string(txt)
	if typeof(dato) != TYPE_DICTIONARY:
		return false
	var d: Dictionary = dato
	_w1 = _floats(d.get("w1", []), N_ENTRADAS * N_OCULTA)
	_b1 = _floats(d.get("b1", []), N_OCULTA)
	_w2 = _floats(d.get("w2", []), N_OCULTA * N_SALIDAS)
	_b2 = _floats(d.get("b2", []), N_SALIDAS)
	if _w1.is_empty() or _b1.is_empty() or _w2.is_empty() or _b2.is_empty():
		return false
	cargada = true
	return true


static func _floats(v: Variant, n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if typeof(v) != TYPE_ARRAY:
		return out
	var a: Array = v
	if a.size() != n:
		return out
	for x in a:
		if typeof(x) != TYPE_FLOAT and typeof(x) != TYPE_INT:
			return out
		var f := float(x)
		if is_nan(f) or is_inf(f):
			return out
		out.append(f)
	return out


## Capa oculta (tanh) para un descriptor: normaliza con `DESC_REF` y aplica
## `w1`/`b1`. :v
func _capa_oculta(d: PackedFloat32Array) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(N_OCULTA)
	for j in N_OCULTA:
		var s := _b1[j]
		for i in N_ENTRADAS:
			s += _w1[i * N_OCULTA + j] * (d[i] / DESC_REF[i] - 1.0)
		h[j] = tanh(s)
	return h


## Predice las 6 escalas para un descriptor. Si no hay pesos validos (o la
## entrada no mide 8) devuelve `por_defecto()` y avisa UNA vez.
##
## La salida es el AJUSTE respecto al cuerpo de REFERENCIA (`DESC_REF`):
##   `escala_k = 1.0 + OUT_AMP * (tanh(z_k(d)) - tanh(z_k(DESC_REF)))`
## asi que el Shiba (descriptor = referencia) recibe EXACTAMENTE 1.0 = sus
## defaults tuneados; la red solo mueve los numeros de los OTROS cuerpos. :v
func predecir(descriptor: PackedFloat32Array) -> PackedFloat32Array:
	if not cargada or descriptor.size() != N_ENTRADAS:
		if not _avisado:
			_avisado = true
			push_warning("[MicroRedMorfologica] sin pesos validos (o descriptor de %d != %d): escalas por defecto" % [
				descriptor.size(), N_ENTRADAS])
		return por_defecto()
	var h := _capa_oculta(descriptor)
	var h0 := _capa_oculta(PackedFloat32Array(DESC_REF))
	var out := PackedFloat32Array()
	out.resize(N_SALIDAS)
	for k in N_SALIDAS:
		var s := _b2[k]
		var s0 := _b2[k]
		for j in N_OCULTA:
			var w := _w2[j * N_SALIDAS + k]
			s += w * h[j]
			s0 += w * h0[j]
		out[k] = clampf(1.0 + OUT_AMP * (tanh(s) - tanh(s0)),
			ESCALA_MIN, ESCALA_MAX)
	return out


## DESCRIPTOR MORFOLOGICO (M0): 8 floats del cuerpo a partir del esqueleto
## en REPOSO y del rig. Valores FISICOS (m, kg), sin normalizar: la
## normalizacion de entrada se define en M1 (autotune) y va con los pesos.
## Orden: [altura, femur, tibia, brazo, torso, masa, altura_com, fuerza]. :v
static func descriptor(skel: Skeleton3D, rig: RagdollRig) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(N_ENTRADAS)
	if skel == null or rig == null:
		return out
	# 0) altura total: del hueso mas bajo al mas alto en REPOSO.
	var y_min := INF
	var y_max := -INF
	for i in skel.get_bone_count():
		var y := skel.get_bone_global_rest(i).origin.y
		y_min = minf(y_min, y)
		y_max = maxf(y_max, y)
	out[0] = maxf(0.0, y_max - y_min)
	# 1-3) pierna y brazo desde las cadenas IK del rig.
	var leg: Dictionary = rig.ik_leg_left
	out[1] = _largo_rest(skel, leg.get("root", &""), leg.get("mid", &""))
	out[2] = _largo_rest(skel, leg.get("mid", &""), leg.get("end", &""))
	var arm: Dictionary = rig.ik_arm_left
	out[3] = _largo_rest(skel, arm.get("root", &""), arm.get("end", &""))
	# 4) torso: de la pelvis al hueso de la cabeza (rest).
	out[4] = _largo_rest(skel, rig.body_bone_name, rig.head_bone_name)
	# 5-6) masa total y altura del centro de masas (huesos con cuerpo).
	var masa := 0.0
	var mom := 0.0
	for b in rig.physical_bones:
		var bi := skel.find_bone(b.bone_name)
		if bi < 0:
			continue
		masa += b.mass
		mom += b.mass * skel.get_bone_global_rest(bi).origin.y
	out[5] = masa
	out[6] = mom / masa if masa > 0.0 else 0.0
	# 7) fuerza relativa: referencia Shiba = 1.0 (M1 lo redefine con stats).
	out[7] = 1.0
	return out


static func _largo_rest(skel: Skeleton3D, a: StringName, b: StringName) -> float:
	if a == &"" or b == &"":
		return 0.0
	var ia := skel.find_bone(a)
	var ib := skel.find_bone(b)
	if ia < 0 or ib < 0:
		return 0.0
	return skel.get_bone_global_rest(ia).origin.distance_to(
		skel.get_bone_global_rest(ib).origin)
