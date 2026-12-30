extends SceneTree
## BANCO DE AUTO-AJUSTE (P4 · M1) — cuerpos sinteticos + busqueda de las 6
## escalas de `PoseSourceProcedural`.
##
## QUE HACE
##   1. Genera CUERPOS SINTETICOS del Shiba: se escalan los DATOS del rig
##      (rest del esqueleto, `PhysicalBone3D`, colliders y masas) por un
##      factor `s` (masa = s^3) y, para dos cuerpos, solo la masa (m != s^3).
##      NO se escala el nodo: Godot ignora el `scale` del nodo en los cuerpos
##      fisicos (medido 2026-12-30: con `scale`=1.25 el cuerpo no cambia).
##   2. Autotune por cuerpo: DESCENSO POR COORDENADAS sobre las 6 escalas
##      [paso, altura_paso, duty, brazo_abd, brazo_swing, torso]: se prueban
##      LO (0.8) y HI (1.25) por coordenada partiendo de 1.0; cada candidato
##      es una corrida: asentar 100 ticks, caminar 180 ticks, medir.
##   3. Vuelca `tools/ragdoll_autotune/dataset_m1.json`: TODAS las filas
##      (descriptor, escalas, metricas, score) + el MEJOR por cuerpo.
##
## Score (a MAXIMIZAR):  up_min + up_end + clamp(v / v_obj, 0, 1)
##                        - 2*max(0, sigma/media - 0.15) - 0.02*||esc-1||^2
##   (de pie y sin caerse, velocidad real, suavidad; y una penalizacion leve a
##    alejarse de 1.0: si moverse no mejora de forma clara, se queda como esta).
##
## USO
##   godot --headless --fixed-fps 60 --path <proj> -s res://tools/ragdoll_autotune/autoajuste.gd
##   Env: AUTO_SOLO=s1.25  -> solo ese cuerpo
##        AUTO_SALIDA=<ruta> -> otro json de salida

const RUTA_SALIDA := "res://tools/ragdoll_autotune/dataset_m1.json"
const ESCENA := "res://src/player/shiba_player.tscn"
const RIG := "res://src/ragdoll/rig/shiba_rig_config.tres"
## Cuerpos sinteticos: factor de escala de LONGITUDES (masa = s^3).
const ESCALAS := [0.75, 0.85, 0.95, 1.0, 1.1, 1.25, 1.4]
## Variantes que SOLO cambian la masa (m != s^3), con longitudes de Shiba.
const MASAS := [["masa_ligera", 0.6], ["masa_pesada", 1.6]]
const SETTLE := 100 ## ticks quieto (1.67 s)
const WALK := 180   ## ticks caminando (3 s)
const LO := 0.8
const HI := 1.25
const EPS_MEJORA := 0.005 ## por debajo de esto NO se cambia la escala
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

var _nom := ""
var _s := 1.0
var _m := 1.0
var _desc: Array = []
var _cand: Array = []
var _mejor: Array = []
var _mejor_score := -INF
var _coord := 0
var _fase := 0
var _score_lo := 0.0
var _esc_lo: Array = []
var _score_ultimo := 0.0

var _speeds: Array = []
var _up_min := 1.0
var _up_end := 1.0
var _pos_ant := Vector3.ZERO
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
			_ci = 0
			_preparar_cuerpo()
			if _validar:
				_lanzar(_actual())
			else:
				_lanzar(_actual())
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


## Instancia el personaje (MORFADO), lo mete en el mundo y guarda `_ch`. :v
func _lanzar(escalas: Array) -> void:
	_cand = escalas.duplicate()
	var ps := load(ESCENA) as PackedScene
	var ch := ps.instantiate()
	if not is_equal_approx(_s, 1.0) or not is_equal_approx(_m, 1.0):
		_morfar(ch, _s, _m)
	_ch = ch
	_mundo.add_child(ch)
	_t = 0
	_estado = "INSERTAR"


func _aplicar_candidato() -> void:
	if _ch == null:
		return
	if _desc.is_empty():
		# Descriptor del cuerpo: esqueleto MORFADO + rig con la masa escalada.
		var rig: RagdollRig = load(RIG) as RagdollRig
		var rig_m: RagdollRig = rig.duplicate(true) as RagdollRig
		for b in rig_m.physical_bones:
			b.mass *= _m
		var d := MicroRedMorfologica.descriptor(_ch.get("animated_skel"), rig_m)
		for x in d:
			_desc.append(float(x))
		_log.append("[%s] descriptor=%s" % [_nom, str(_desc)])
	var ps: Object = _ch.get("pose_source")
	if ps != null and ps.has_method("aplicar_escalas"):
		var p := PackedFloat32Array()
		for x in _cand:
			p.append(float(x))
		ps.call("aplicar_escalas", p)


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


func _muestrear() -> void:
	var pos := _pos_pelvis()
	var d := (pos - _pos_ant) * 60.0
	_speeds.append(Vector3(d.x, 0.0, d.z).length())
	_pos_ant = pos
	var u := _up_col()
	_up_min = minf(_up_min, u)
	_up_end = u


func _terminar_candidato() -> void:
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
	var score := _up_min + _up_end + clampf(media / maxf(v_obj, 0.01), 0.0, 1.0) \
		- 2.0 * maxf(0.0, ratio - 0.15) - 0.02 * penal
	if _up_end < 0.6:
		score -= 2.0
	_filas.append({
		"cuerpo": _nom, "s": _s, "m": _m,
		"descriptor": _desc.duplicate(), "escalas": _cand.duplicate(),
		"score": snappedf(score, 0.0001),
		"metricas": {
			"up_min": snappedf(_up_min, 0.001), "up_end": snappedf(_up_end, 0.001),
			"v_media": snappedf(media, 0.001), "sigma": snappedf(sigma, 0.001),
			"sigma_media": snappedf(ratio, 0.001),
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
	if _validar:
		_siguiente_validar()
		return
	if _fase == 0:
		# recien medido el baseline (escalas 1.0) del cuerpo
		_mejor_score = _score_ultimo
		_mejor = _cand.duplicate()
		_coord = 0
		_fase = 1
		_lanzar(_con(_mejor, _coord, LO))
		return
	if _fase == 1:
		# recien medido LO de esta coordenada
		_score_lo = _score_ultimo
		_esc_lo = _cand.duplicate()
		_fase = 2
		_lanzar(_con(_mejor, _coord, HI))
		return
	# fase 2: recien medido HI -> decidir
	var gana := ""
	if _score_lo > _mejor_score + EPS_MEJORA and _score_lo >= _score_ultimo:
		_mejor_score = _score_lo
		_mejor = _esc_lo.duplicate()
		gana = "LO"
	elif _score_ultimo > _mejor_score + EPS_MEJORA:
		_mejor_score = _score_ultimo
		_mejor = _cand.duplicate()
		gana = "HI"
	_log.append("[%s] coord %d: base=%.3f lo=%.3f hi=%.3f -> %s | esc=%s" % [
		_nom, _coord, _mejor_score, _score_lo, _score_ultimo,
		gana if gana != "" else "se queda", str(_mejor)])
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
	_fase = 1
	_lanzar(_con(_mejor, _coord, LO))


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
		"candidatos_por_coordenada": [1.0, LO, HI],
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
