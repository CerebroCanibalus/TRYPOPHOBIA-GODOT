extends SceneTree
## BANCO DE AUTO-AJUSTE (P4 Â· M1) â€” cuerpos sinteticos + busqueda de las 6
## escalas de la micro-red morfologica (`MicroRedMorfologica`).
##
## QUE HACE
##   0. Mide la REFERENCIA: el Shiba con los defaults (escalas 1.0) -> ratio
##      de alcance de la pierna ANDANDO y AGACHADO (`pose_source.alcance_pierna`).
##      El score pide a los demas cuerpos CONSERVAR esos ratios: la marcha
##      tiene que ser proporcional al cuerpo.
##   1. Genera CUERPOS SINTETICOS del Shiba: se escalan los DATOS del rig
##      (rest del esqueleto, `PhysicalBone3D`, colliders y masas) por un
##      factor `s` (masa = s^3) y, para dos cuerpos, solo la masa (m != s^3).
##      NO se escala el nodo: Godot ignora el `scale` del nodo en los cuerpos
##      fisicos (medido 2026-12-30: con `scale`=1.25 el cuerpo no cambia).
##   2. Autotune por cuerpo: DESCENSO POR COORDENADAS sobre las 6 escalas
##      [bajada, agachado, sonda, paso_max, paso, duty]: se prueban 0.8, 1.25
##      y 1.5 por coordenada partiendo de 1.0.
##   3. Una corrida = asentar 100 ticks, caminar 180, AGACHARSE 60 y subir un
##      ESCALON de 0.40 m 120 ticks (mundo FIJO: los peldaÃ±os del mapa no
##      escalan con el personaje, pero la capsula si).
##   4. Vuelca `tools/ragdoll_autotune/dataset_m1.json`: TODAS las filas
##      (descriptor, escalas, metricas, score) + el MEJOR por cuerpo.
##
## Score (a MAXIMIZAR):
##   1 + clamp(v / v_obj, 0, 1)
##   - 4*max(0, 0.75 - up_min)  - 4*max(0, 0.85 - up_end)   (zona muerta:
##       la parte dinamica es ruidosa y solo veta caerse/inclinarse)
##   - 3*max(0, sigma/media - 0.20)            (suavidad, zona muerta)
##   - 2*|alcance_andando  - REF_ALCANCE|      (misma extension de pierna)
##   - 2*|alcance_agachado - REF_AGACHADO|     (agachado proporcional)
##   - 1.5 si NO sube el escalon               (paso_max / sonda)
##   - 0.02*||esc-1||^2                        (si no mejora claro, se queda)
##   (-2 si acaba con up_end < 0.6)
##
## USO
##   godot --headless --fixed-fps 60 --path <proj> -s res://tools/ragdoll_autotune/autoajuste.gd
##   Env: AUTO_SOLO=s1.25   -> solo ese cuerpo
##        AUTO_SALIDA=<ruta> -> otro json de salida
##        AUTO_VALIDAR=1     -> no escribe dataset: evalua el JSON activo
##                              (baseline vs prediccion) por cuerpo

const RUTA_SALIDA := "res://tools/ragdoll_autotune/dataset_m1.json"
const ESCENA := "res://src/player/shiba_player.tscn"
const RIG := "res://src/ragdoll/rig/shiba_rig_config.tres"
## Cuerpos sinteticos: factor de escala de LONGITUDES (masa = s^3).
const ESCALAS := [0.75, 0.85, 0.95, 1.0, 1.1, 1.25, 1.4]
## Variantes que SOLO cambian la masa (m != s^3), con longitudes de Shiba.
const MASAS := [["masa_ligera", 0.6], ["masa_pesada", 1.6]]
const SETTLE := 100 ## ticks quieto (1.67 s)
const WALK := 180   ## ticks caminando (3 s)
const CROUCH := 60  ## ticks agachado quieto (1 s)
const STAIRS := 120 ## ticks caminando hacia el escalon (2 s)
## Altura del escalon (m): los peldaÃ±os del mapa son fijos (20/30/40 cm,
## ver `tests/ragdoll/escaleras_test.tscn`); el mas alto es 0.40. :v
const ALTO_ESCALON := 0.40
## Candidatos por coordenada (1.0 = baseline, no se prueba: es el punto de partida).
const CANDIDATOS := [0.8, 1.25, 1.5]
const EPS_MEJORA := 0.01 ## por debajo de esto NO se cambia la escala
const N_ESC := 6

var _cuerpos: Array = []
var _ci := 0
var _filas: Array = []
var _mejores := {}
var _log: Array = []

var _estado := "INICIO"
var _t := 0
var _espera := 0
var _mundo: Node3D = null
var _ch: Node = null
## Rig duplicado con la masa del cuerpo sintetico (o null = el de la escena).
var _rig_m: RagdollRig = null

var _nom := ""
var _s := 1.0
var _m := 1.0
var _desc: Array = []
var _cand: Array = []
var _mejor: Array = []
var _mejor_score := -INF
var _coord := 0
var _fase := 0
var _sub := 0
var _scores_cand: Array = []
var _cands_cand: Array = []
var _score_ultimo := 0.0

var _speeds: Array = []
var _up_min := 1.0
## Fase en la que se dio el `up_min` (diagnostico: el transitorio del escalon
## es caotico; la marcha/crouch es estable). :v
var _up_min_estado := ""
## `up_col` MEDIO de los ultimos 20 ticks AGACHADO (estado estable; el
## transitorio del escalon es caotico: 0.82..0.96 segun la fase del paso en
## que se llega al peldano y daba por bueno un candidato que no cambiaba nada).
var _up_cola: Array = []
var _up_end := 1.0
## `up_col` medio de los ultimos 30 ticks SOBRE el escalon (solo se usa como
## condicion binaria: se subio Y no se callo en el peldano). :v
var _up_escalon: Array = []
var _pos_ant := Vector3.ZERO
## Metricas de morfologia (ver `alcance_pierna` en `PoseSourceProcedural`).
var _alcance_walk := 0.0
var _alcance_agachado := 0.0
var _subio := false
var _escalon: StaticBody3D = null

## REFERENCIA (Shiba, escalas 1.0): se mide UNA vez al arrancar.
var _midiendo_ref := false
var _arrancado := false
var _ref_alcance := 0.0
var _ref_agachado := 0.0

## Modo VALIDACION (`AUTO_VALIDAR=1`): por cuerpo se evalua el baseline (1.0)
## y la PREDICCION de `MicroRedMorfologica` (con el JSON que haya), y se
## comparan los scores. No escribe dataset. :v
var _validar := false
var _score_base := 0.0
var _pred: Array = []
var _val_resultados: Array = []


func _process(_delta: float) -> bool:
	match _estado:
		"INICIO":
			_validar = OS.get_environment("AUTO_VALIDAR") == "1"
			_inicializar_cuerpos()
			_preparar_mundo()
			_arrancado = false
			_empezar_referencia()
		"INSERTAR":
			_t += 1
			if _t == 1:
				_aplicar_candidato()
			if _t >= SETTLE:
				Input.action_press("move_forward")
				_speeds.clear()
				_up_min = 1.0
				_pos_ant = _pos_pelvis()
				_t = 0
				_estado = "CAMINAR"
		"CAMINAR":
			_muestrear()
			_t += 1
			if _t >= WALK:
				_alcance_walk = _alcance()
				Input.action_release("move_forward")
				Input.action_press("crouch")
				_t = 0
				_estado = "AGACHAR"
		"AGACHAR":
			_muestrear_up()
			_t += 1
			if _t >= CROUCH:
				_alcance_agachado = _alcance()
				Input.action_release("crouch")
				_crear_escalon()
				Input.action_press("move_forward")
				_t = 0
				_estado = "ESCALON"
		"ESCALON":
			_muestrear_up()
			_t += 1
			if _t >= STAIRS:
				Input.action_release("move_forward")
				_terminar_candidato()
		"ESPERAR":
			_espera += 1
			if _espera >= 2:
				_espera = 0
				_siguiente()
		"FIN":
			return true
	return false


func _inicializar_cuerpos() -> void:
	for s in ESCALAS:
		var f: float = float(s)
		_cuerpos.append({"nombre": "s%.2f" % f, "s": f, "m": f * f * f})
	for par in MASAS:
		_cuerpos.append({"nombre": String(par[0]), "s": 1.0, "m": float(par[1])})
	var solo := OS.get_environment("AUTO_SOLO")
	if solo != "":
		var filtrados: Array = []
		for c in _cuerpos:
			if String(c["nombre"]) == solo:
				filtrados.append(c)
		_cuerpos = filtrados


func _preparar_mundo() -> void:
	_mundo = Node3D.new()
	_mundo.name = "MundoAutoajuste"
	var suelo := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(400, 1, 400)
	cs.shape = sh
	suelo.add_child(cs)
	suelo.position = Vector3(0, -0.5, 0)
	_mundo.add_child(suelo)
	root.add_child(_mundo)


## Escala los DATOS del rig del personaje (no el nodo: `scale` no afecta a la
## fisica). `s` = longitudes, `m` = factor de masa. :v
func _morfar(char: Node, s: float, m: float) -> void:
	for sk in char.find_children("*", "Skeleton3D", true, false):
		var skel := sk as Skeleton3D
		for i in skel.get_bone_count():
			var r := skel.get_bone_rest(i)
			skel.set_bone_rest(i, Transform3D(r.basis, r.origin * s))
		skel.reset_bone_poses()
	for n in char.find_children("*", "PhysicalBone3D", true, false):
		var pb := n as PhysicalBone3D
		var t := pb.transform
		t.origin *= s
		pb.transform = t
		for prop in ["body_offset", "joint_offset"]:
			var off: Transform3D = pb.get(prop)
			off.origin *= s
			pb.set(prop, off)
		pb.mass *= m
	for n in char.find_children("*", "CollisionShape3D", true, false):
		var cs := n as CollisionShape3D
		if cs.shape != null:
			var sh: Shape3D = cs.shape.duplicate()
			_escalar_forma(sh, s)
			cs.shape = sh
		cs.position *= s
	for n in char.find_children("*", "ShapeCast3D", true, false):
		var sc := n as ShapeCast3D
		if sc.shape != null:
			var sh2: Shape3D = sc.shape.duplicate()
			_escalar_forma(sh2, s)
			sc.shape = sh2
		sc.target_position *= s


func _escalar_forma(sh: Shape3D, s: float) -> void:
	if is_equal_approx(s, 1.0):
		return
	if sh is BoxShape3D:
		(sh as BoxShape3D).size *= s
	elif sh is CapsuleShape3D:
		(sh as CapsuleShape3D).radius *= s
		(sh as CapsuleShape3D).height *= s
	elif sh is SphereShape3D:
		(sh as SphereShape3D).radius *= s


func _actual() -> Array:
	return [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]


## Mide la REFERENCIA (Shiba, escalas 1.0): ratios de alcance de pierna
## andando y agachado con los defaults. :v
func _empezar_referencia() -> void:
	_midiendo_ref = true
	_nom = "referencia"
	_s = 1.0
	_m = 1.0
	_desc = []
	_lanzar(_actual())


func _preparar_cuerpo() -> void:
	var c: Dictionary = _cuerpos[_ci]
	_nom = String(c["nombre"])
	_s = float(c["s"])
	_m = float(c["m"])
	_desc = []
	_mejor = _actual()
	_mejor_score = -INF
	_coord = 0
	_fase = 0


func _preparar_metricas() -> void:
	_speeds.clear()
	_up_min = 1.0
	_up_min_estado = ""
	_up_cola.clear()
	_up_escalon.clear()
	_up_end = 1.0
	_alcance_walk = 0.0
	_alcance_agachado = 0.0
	_subio = false
	_pos_ant = Vector3.ZERO


## Instancia el personaje (MORFADO), lo mete en el mundo y guarda `_ch`. :v
func _lanzar(escalas: Array) -> void:
	_cand = escalas.duplicate()
	var ps := load(ESCENA) as PackedScene
	var ch := ps.instantiate()
	_rig_m = null
	if not is_equal_approx(_s, 1.0) or not is_equal_approx(_m, 1.0):
		_morfar(ch, _s, _m)
		# Rig duplicado con la MASA del cuerpo: el descriptor que calcula el
		# personaje es el mismo que usa el banco (`_desc`). :v
		var rig_m := (load(RIG) as RagdollRig).duplicate(true) as RagdollRig
		for b in rig_m.physical_bones:
			b.mass *= _m
		ch.set("rig_config", rig_m)
		_rig_m = rig_m
	_ch = ch
	_mundo.add_child(ch)
	_preparar_metricas()
	_t = 0
	_estado = "INSERTAR"


func _aplicar_candidato() -> void:
	if _ch == null:
		return
	if _desc.is_empty():
		# Descriptor del cuerpo: esqueleto MORFADO + rig con la masa escalada.
		var rig := _rig_m
		if rig == null:
			rig = load(RIG) as RagdollRig
		var d := MicroRedMorfologica.descriptor(_ch.get("animated_skel"), rig)
		for x in d:
			_desc.append(float(x))
		_log.append("[%s] descriptor=%s" % [_nom, str(_desc)])
	var p := PackedFloat32Array()
	for x in _cand:
		p.append(float(x))
	_ch.call("aplicar_escalas_morfo", p)


func _pos_pelvis() -> Vector3:
	if _ch == null:
		return Vector3.ZERO
	var b: PhysicalBone3D = _ch.get("physical_bone_body")
	if b == null:
		return Vector3.ZERO
	return RagdollMotor.body_transform(b).origin


func _up_col() -> float:
	if _ch == null:
		return 0.0
	var b: PhysicalBone3D = _ch.get("physical_bone_body")
	if b == null:
		return 0.0
	return RagdollMotor.body_transform(b).basis.y.normalized().dot(Vector3.UP)


func _alcance() -> float:
	if _ch == null:
		return 0.0
	var ps: Object = _ch.get("pose_source")
	if ps == null or not ps.has_method("alcance_pierna"):
		return 0.0
	return float(ps.call("alcance_pierna"))


func _logic_y() -> float:
	if _ch == null:
		return 0.0
	var logic: Node3D = _ch.get("logic")
	if logic == null:
		return 0.0
	return logic.global_position.y


## `up_min` solo de la marcha y el agachado (estables); sobre el escalon solo
## se toma un promedio, que vale como condicion binaria. :v
func _muestrear_up() -> void:
	var u := _up_col()
	if _estado == "CAMINAR" or _estado == "AGACHAR":
		if u < _up_min:
			_up_min = u
			_up_min_estado = _estado
		if _estado == "AGACHAR" and _t >= CROUCH - 20:
			_up_cola.append(u)
	if _estado == "ESCALON" and _t >= STAIRS - 30:
		_up_escalon.append(u)
	_up_end = u


static func _media(a: Array, por_defecto: float) -> float:
	if a.is_empty():
		return por_defecto
	var s := 0.0
	for v in a:
		s += float(v)
	return s / float(a.size())


## `up_col` medio de los ultimos 20 ticks agachado (si no se llego a muestrear,
## el ultimo valor). :v
func _up_final() -> float:
	return _media(_up_cola, _up_end)


func _up_en_escalon() -> float:
	return _media(_up_escalon, _up_end)


func _muestrear() -> void:
	var pos := _pos_pelvis()
	var d := (pos - _pos_ant) * 60.0
	_speeds.append(Vector3(d.x, 0.0, d.z).length())
	_pos_ant = pos
	_muestrear_up()


## Escalon de `ALTO_ESCALON` a 1.0 m delante del personaje (la direccion de
## marcha es -Z): asi la fase es igual en todos los cuerpos y corridas. :v
func _crear_escalon() -> void:
	_borrar_escalon()
	var cuerpo := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(8.0, ALTO_ESCALON, 3.0)
	cs.shape = sh
	cuerpo.add_child(cs)
	var z0 := 0.0
	var logic: Node3D = _ch.get("logic") if _ch != null else null
	if logic != null:
		z0 = logic.global_position.z
	cuerpo.position = Vector3(0.0, ALTO_ESCALON * 0.5, z0 - 1.0 - 1.5)
	_mundo.add_child(cuerpo)
	_escalon = cuerpo


func _borrar_escalon() -> void:
	if _escalon != null:
		_escalon.queue_free()
		_escalon = null


func _terminar_candidato() -> void:
	_borrar_escalon()
	_up_end = _up_final()
	var up_esc := _up_en_escalon()
	_subio = _logic_y() > ALTO_ESCALON * 0.7 and up_esc > 0.6
	if _midiendo_ref:
		_ref_alcance = _alcance_walk
		_ref_agachado = _alcance_agachado
		_midiendo_ref = false
		_log.append("[ref] alcance andando=%.4f  agachado=%.4f  escalon=%s" % [
			_ref_alcance, _ref_agachado, str(_subio)])
		if _ch != null:
			_ch.queue_free()
			_ch = null
		_espera = 0
		_estado = "ESPERAR"
		return
	var n := _speeds.size()
	var media := 0.0
	for v in _speeds:
		media += float(v)
	if n > 0:
		media /= float(n)
	var varianza := 0.0
	for v in _speeds:
		varianza += (float(v) - media) * (float(v) - media)
	var sigma := sqrt(varianza / maxf(1.0, float(n)))
	var ratio := sigma / maxf(media, 0.001)
	var penal := 0.0
	for k in N_ESC:
		penal += (float(_cand[k]) - 1.0) * (float(_cand[k]) - 1.0)
	var v_obj := 1.1
	if _ch != null and _ch.get("stats") != null:
		v_obj = float((_ch.get("stats") as CharacterStats).walk_speed)
	# La dinamica va con ZONA MUERTA: `up_col` y `sigma` tienen ruido de fase
	# (±0.03) y solo deben VETAR lo malo (caerse, inclinarse, vibrar), no
	# decidir entre candidatos buenos. Lo que decide es la geometria
	# (`pen_alc`, `pen_agach`) y el escalon (`pen_escalon`), que son exactos. :v
	var pen_up_min := minf(2.0, 4.0 * maxf(0.0, 0.75 - _up_min))
	var pen_up_end := minf(2.0, 4.0 * maxf(0.0, 0.85 - _up_end))
	var pen_sigma := 3.0 * maxf(0.0, ratio - 0.20)
	var pen_alc := 2.0 * absf(_alcance_walk - _ref_alcance)
	var pen_agach := 2.0 * absf(_alcance_agachado - _ref_agachado)
	var pen_escalon := 0.0 if _subio else 1.5
	var score := 1.0 + clampf(media / maxf(v_obj, 0.01), 0.0, 1.0) \
		- pen_up_min - pen_up_end - pen_sigma \
		- pen_alc - pen_agach - pen_escalon - 0.02 * penal
	if _up_end < 0.6:
		score -= 2.0
	_filas.append({
		"cuerpo": _nom, "s": _s, "m": _m,
		"descriptor": _desc.duplicate(), "escalas": _cand.duplicate(),
		"score": snappedf(score, 0.0001),
		"metricas": {
			"up_min": snappedf(_up_min, 0.001), "up_min_estado": _up_min_estado,
			"up_end": snappedf(_up_end, 0.001), "up_escalon": snappedf(up_esc, 0.001),
			"v_media": snappedf(media, 0.001), "sigma": snappedf(sigma, 0.001),
			"sigma_media": snappedf(ratio, 0.001),
			"alcance_caminando": snappedf(_alcance_walk, 0.0001),
			"alcance_agachado": snappedf(_alcance_agachado, 0.0001),
			"subio_escalon": _subio,
		},
	})
	_score_ultimo = score
	# el personaje se libera al final del frame; el siguiente se crea despues
	if _ch != null:
		_ch.queue_free()
		_ch = null
	_espera = 0
	_estado = "ESPERAR"


## Decide el siguiente paso tras una medicion (descenso por coordenadas). :v
func _siguiente() -> void:
	if not _arrancado:
		# recien medida la referencia: empezar con el primer cuerpo
		_arrancado = true
		_preparar_cuerpo()
		_lanzar(_actual())
		return
	if _validar:
		_siguiente_validar()
		return
	if _fase == 0:
		# recien medido el baseline (escalas 1.0) del cuerpo
		_mejor_score = _score_ultimo
		_mejor = _cand.duplicate()
		_coord = 0
		_fase = 1
		_empezar_coord()
		return
	# fase 1: recien medido el candidato `_sub` de esta coordenada
	_scores_cand.append(_score_ultimo)
	_cands_cand.append(_cand.duplicate())
	_log.append("[%s] coord %d (%.2f): score=%.3f" % [
		_nom, _coord, float(CANDIDATOS[_sub]), _score_ultimo])
	_sub += 1
	if _sub < CANDIDATOS.size():
		_lanzar(_con(_mejor, _coord, float(CANDIDATOS[_sub])))
		return
	var mejor_i := -1
	var mejor_s := _mejor_score + EPS_MEJORA
	for i in _scores_cand.size():
		if float(_scores_cand[i]) > mejor_s:
			mejor_s = float(_scores_cand[i])
			mejor_i = i
	if mejor_i >= 0:
		_mejor = (_cands_cand[mejor_i] as Array).duplicate()
		_mejor_score = mejor_s
	_log.append("[%s] coord %d -> %s | esc=%s" % [
		_nom, _coord,
		("%.2f" % float(CANDIDATOS[mejor_i])) if mejor_i >= 0 else "se queda",
		str(_mejor)])
	_coord += 1
	if _coord >= N_ESC:
		_mejores[_nom] = {
			"descriptor": _desc.duplicate(), "escalas": _mejor.duplicate(),
			"score": snappedf(_mejor_score, 0.0001),
		}
		_log.append("[%s] MEJOR score=%.3f escalas=%s" % [_nom, _mejor_score, str(_mejor)])
		_ci += 1
		if _ci >= _cuerpos.size():
			_escribir_dataset()
			_estado = "FIN"
			return
		_preparar_cuerpo()
		_lanzar(_actual())
		return
	_empezar_coord()


## Empieza a medir los CANDIDATOS de la coordenada `_coord`. :v
func _empezar_coord() -> void:
	_scores_cand = []
	_cands_cand = []
	_sub = 0
	_lanzar(_con(_mejor, _coord, float(CANDIDATOS[0])))


func _con(base: Array, i: int, v: float) -> Array:
	var e: Array = base.duplicate()
	e[i] = v
	return e


## VALIDACION: por cuerpo, 1) baseline (1.0) -> 2) prediccion del JSON. :v
func _siguiente_validar() -> void:
	if _fase == 0:
		_score_base = _score_ultimo
		var red := MicroRedMorfologica.new()
		var ok := red.cargar()
		var pred := red.predecir(PackedFloat32Array(_desc))
		_pred = []
		for x in pred:
			_pred.append(float(x))
		if not ok:
			_log.append("[validar] %s: SIN JSON valido (predecir = 1.0)" % _nom)
		_fase = 1
		_lanzar(_pred)
		return
	# fase 1: ya se midio la prediccion
	_val_resultados.append({
		"cuerpo": _nom, "descriptor": _desc.duplicate(),
		"escalas_pred": _pred.duplicate(), "escalas_base": [1.0, 1.0, 1.0, 1.0, 1.0, 1.0],
		"score_base": snappedf(_score_base, 0.0001),
		"score_pred": snappedf(_score_ultimo, 0.0001),
	})
	_log.append("[validar] %-12s base=%.3f  pred=%.3f  delta=%+.3f  pred_esc=%s" % [
		_nom, _score_base, _score_ultimo, _score_ultimo - _score_base, str(_pred)])
	_fase = 0
	_ci += 1
	if _ci >= _cuerpos.size():
		_escribir_validacion()
		_estado = "FIN"
		return
	_preparar_cuerpo()
	_lanzar(_actual())


func _escribir_validacion() -> void:
	var ruta := "res://tools/ragdoll_autotune/validacion_m2.json"
	var suma := 0.0
	for r in _val_resultados:
		suma += float(r["score_pred"]) - float(r["score_base"])
	var datos := {
		"generado": Time.get_datetime_string_from_system(),
		"json": MicroRedMorfologica.RUTA_PESOS,
		"referencia": {"alcance_caminando": snappedf(_ref_alcance, 0.0001),
			"alcance_agachado": snappedf(_ref_agachado, 0.0001)},
		"delta_medio": snappedf(suma / maxf(1.0, float(_val_resultados.size())), 0.0001),
		"cuerpos": _val_resultados,
	}
	var f := FileAccess.open(ruta, FileAccess.WRITE)
	f.store_string(JSON.stringify(datos, "  "))
	f.close()
	for e in _log:
		print("[autoajuste] " + String(e))
	print("[autoajuste] validacion: delta_medio=%+.4f -> %s" % [
		suma / maxf(1.0, float(_val_resultados.size())), ruta])


func _escribir_dataset() -> void:
	var ruta := OS.get_environment("AUTO_SALIDA")
	if ruta == "":
		ruta = RUTA_SALIDA
	var datos := {
		"generado": Time.get_datetime_string_from_system(),
		"escena": ESCENA, "rig": RIG,
		"escalas_longitud": ESCALAS, "masas_extra": MASAS,
		"settle_ticks": SETTLE, "walk_ticks": WALK,
		"crouch_ticks": CROUCH, "stairs_ticks": STAIRS,
		"alto_escalon": ALTO_ESCALON,
		"candidatos_por_coordenada": CANDIDATOS,
		"referencia": {"alcance_caminando": snappedf(_ref_alcance, 0.0001),
			"alcance_agachado": snappedf(_ref_agachado, 0.0001)},
		"filas": _filas,
		"mejores": _mejores,
	}
	var f := FileAccess.open(ruta, FileAccess.WRITE)
	if f == null:
		push_error("no se puede escribir " + ruta)
		return
	f.store_string(JSON.stringify(datos, "  "))
	f.close()
	for e in _log:
		print("[autoajuste] " + String(e))
	print("[autoajuste] filas=%d cuerpos=%d -> %s" % [_filas.size(), _mejores.size(), ruta])
