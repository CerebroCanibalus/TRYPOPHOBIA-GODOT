extends SceneTree
## TEST de la POSE PROCEDURAL (fases A/B/C) sobre el Shiba.
##
## Mide, con el playground como escena:
##   A) POSTURA de brazos en reposo: angulo vs vertical, codo, apertura y
##      error del servo (el objetivo, no la fisica: medido 2026-12-29).
##   A2) AGACHARSE: la pelvis baja (y no se hunde ni se tumba).
##   C) SALTO/AIRE: la pelvis SUBE (el pie no se ancla en el salto).
##   B) AGARRE por IK: tras CAMINAR (el maestro se queda en el spawn) la
##      direccion del brazo fisico va al puntero y el otro brazo no se mueve.
##   C2) MARCHA: cadencia en 1.5..3.0 pasos/s (con PASO_FACTOR 0.35 daba
##      3.5 = "pasitos"; medido 2026-12-29).
##   D) RUMBO: al girar la camara 180 el cuerpo la sigue
##      (`body_follows_camera = true`; con false daba dot = -1).
##   G) LEAN por PITCH: mirar abajo (pitch -30) inclina el pecho adelante
##      (>= 6 grados), mirar arriba lo echa atras (2026-12-30).
##
## Uso:
##   godot --headless --fixed-fps 60 --path <proj> -s res://tests/ragdoll/pose_test.gd

var _fallos := 0
var _f := 0
var _pg: Node = null
var _ch: Node = null
var _fase := 0
var _f0 := 0
var _pelvis_rep := 0.0
var _mano_r_rep := 0.0
var _salto_max := 0.0
const T_CAMINAR := 150 ## frames caminando en la fase B (2.5 s a 60 Hz)
var _pasos := 0
var _apoyo_l_ant := true
var _id_pie_l := -1
## Retardo maximo (grados) visto en un dedo durante el giro de camara (D).
var _lag_max := 0.0
## Cuantos huesos de dedo encontro la fuente procedural (E).
var _dedos := 0
## Retardo maximo (grados) de un dedo del PIE durante la marcha (E2).
var _toe_lag_max := 0.0
## F) ESTABILIDAD del tronco caminando: vaiven lateral de la camara (1a
## persona) y angulo de la palma respecto a "hacia el cuerpo". :v
var _cam_x := [1e9, -1e9]
var _palma_ang := {"L": 0.0, "R": 0.0}
var _palma_n := 0


func _muestrear_estab() -> void:
	var cam: Node3D = _ch.get("camera_pivot")
	if cam != null:
		var x := cam.global_position.x
		_cam_x[0] = minf(_cam_x[0], x)
		_cam_x[1] = maxf(_cam_x[1], x)
	var sk: Skeleton3D = _ch.get("physical_skel")
	if sk == null:
		return
	for lado in ["L", "R"]:
		# La palma es +X local (L) / -X local (R) del hueso de la MANO
		# (medido 2026-12-30: en la T-pose la palma mira ABAJO, y el X local
		# de hand.L es (0,-1,0) mientras el de hand.R es (0,+1,0)). :v
		var i := sk.find_bone("hand." + lado)
		if i < 0:
			continue
		var g: Transform3D = sk.global_transform * sk.get_bone_global_pose(i)
		var palma := g.basis.x.normalized() * (1.0 if lado == "L" else -1.0)
		var dentro := Vector3(1.0 if lado == "L" else -1.0, 0.0, 0.0)
		var ph := Vector3(palma.x, 0.0, palma.z)
		if ph.length() < 0.01:
			continue
		# 0 = la palma mira al cuerpo; 90 = hacia atras; 180 = hacia afuera
		_palma_ang[lado] = float(_palma_ang[lado]) \
			+ rad_to_deg(acos(clampf(ph.normalized().dot(dentro), -1.0, 1.0)))
	_palma_n += 1


## El retardo (`lag`, rad) de los huesos `toe.*` durante la marcha. :v
func _muestrear_toe() -> void:
	var sec: Array = _ch.get("pose_source").get("_secundarios")
	for d in sec:
		var skel: Skeleton3D = _ch.get("animated_skel")
		var bn := String(skel.get_bone_name(int(d["id"])))
		if bn.begins_with("toe"):
			_toe_lag_max = maxf(_toe_lag_max, rad_to_deg((d["lag"] as Vector3).length()))


## Angulo de la rotacion LOCAL que la pose ha puesto en un hueso (respecto
## de su rest): es el doblado del dedo (+ retardo). :v
func _dedo_grados(nombre: String) -> float:
	var skel: Skeleton3D = _ch.get("animated_skel")
	if skel == null:
		return 0.0
	var i := skel.find_bone(nombre)
	if i < 0:
		return 0.0
	var q_act := skel.get_bone_pose_rotation(i)
	var q_rest := skel.get_bone_rest(i).basis.get_rotation_quaternion()
	var dq := q_act * q_rest.inverse()
	if dq.w < 0.0:
		dq = -dq
	return rad_to_deg(dq.get_angle())


func _process(_d: float) -> bool:
	_f += 1
	if _f == 2:
		var ps := load("res://tools/ragdoll_playground/ragdoll_playground.tscn") as PackedScene
		_pg = ps.instantiate()
		root.add_child(_pg)
		_pg.set_process(false)
		_ch = _pg.get("character")
		return false
	if _ch == null:
		return false
	var t := _f - _f0
	if _fase == 5:
		_contar_paso()
		_muestrear_toe()
		_muestrear_estab()
	if _fase == 7:
		# Retardo de los dedos durante el giro: se lee el propio muelle del
		# dedo (`lag` = eje*angulo, rad) de la mano DERECHA (nunca agarra).
		# OJO: medir el angulo total de la pose no sirve: el retardo (eje
		# vertical) y el cierre (Z local) no se suman; daba 1,0 cuando el
		# retardo real era 4 grados. :v
		var sec: Array = _ch.get("pose_source").get("_secundarios")
		for d in sec:
			if String(d["lado"]) == "R":
				_lag_max = maxf(_lag_max, rad_to_deg((d["lag"] as Vector3).length()))
	match _fase:
		0:
			# --- A) reposo 5 s -------------------------------------------
			if t >= 300:
				_fase_a()
				_fase = 1
				_f0 = _f
				Input.action_press("crouch")
		1:
			# --- A2) agachado --------------------------------------------
			if t >= 90:
				_fase_agachar()
				Input.action_release("crouch")
				_fase = 2
				_f0 = _f
		2:
			if t >= 90:
				_fase = 3
				_f0 = _f
				Input.action_press("jump")
		3:
			if t >= 20:
				Input.action_release("jump")
				_fase = 4
				_f0 = _f
			_salto_max = maxf(_salto_max, _pos("spine").y)
		4:
			_salto_max = maxf(_salto_max, _pos("spine").y)
			if t >= 120:
				_ok(_salto_max - _pelvis_rep > 0.65,
					"SALTO: la pelvis sube %.3f m (>= 0.65; era 0.35)" % (_salto_max - _pelvis_rep))
				# --- B) caminar y luego clic -----------------------------
				_pasos = 0
				_apoyo_l_ant = true
				_cam_x = [1e9, -1e9]
				_palma_ang = {"L": 0.0, "R": 0.0}
				_palma_n = 0
				Input.action_press("move_forward")
				_fase = 5
				_f0 = _f
		5:
			if t >= T_CAMINAR:
				_fase_marcha()
				Input.action_release("move_forward")
				_mano_r_rep = _pos("hand.R").y
				Input.action_press("grab_left")
				_fase = 6
				_f0 = _f
		6:
			if t >= 60:
				_fase_agarre()
				Input.action_release("grab_left")
				# --- D) girar la camara 180 grados -----------------------
				(_ch.get("camera_pivot") as Node3D).rotation.y = PI
				_fase = 7
				_f0 = _f
		7:
			if t >= 72:
				_fase_giro()
				(_ch.get("camera_pivot") as Node3D).rotation.y = 0.0
				_fase = 8
				_f0 = _f
		8:
			if t >= 30:
				# --- G) LEAN por PITCH: mirar abajo inclina ADELANTE -------
				(_ch.get("camera_pivot") as Node3D).rotation.x = deg_to_rad(-30.0)
				_fase = 9
				_f0 = _f
		9:
			if t >= 60:
				_fase_lean("mirar ABAJO", 1.0)
				(_ch.get("camera_pivot") as Node3D).rotation.x = deg_to_rad(30.0)
				_fase = 10
				_f0 = _f
		10:
			if t >= 60:
				_fase_lean("mirar ARRIBA", -1.0)
				(_ch.get("camera_pivot") as Node3D).rotation.x = 0.0
				_fase = 11
				_f0 = _f
		11:
			if t >= 15:
				_fin()
				quit(0 if _fallos == 0 else 1)
				_fase = 12
	return false


func _ok(cond: bool, que: String) -> void:
	if cond:
		print("  PASS  ", que)
	else:
		_fallos += 1
		print("  FALLO ", que)


func _pos(nombre: String) -> Vector3:
	for b in _ch.get("skeleton").get("bones"):
		if String(b.bone_name) == nombre:
			var boff: Transform3D = b.get("body_offset")
			return (RagdollMotor.body_transform(b) * boff.affine_inverse()).origin
	return Vector3.ZERO


func _basis(nombre: String) -> Basis:
	for b in _ch.get("skeleton").get("bones"):
		if String(b.bone_name) == nombre:
			var boff: Transform3D = b.get("body_offset")
			return (RagdollMotor.body_transform(b) * boff.affine_inverse()).basis
	return Basis.IDENTITY


func _ang(a: Vector3, b: Vector3, c: Vector3) -> float:
	var d1 := (a - b).normalized()
	var d2 := (c - b).normalized()
	return rad_to_deg(acos(clampf(d1.dot(d2), -1.0, 1.0)))


## Angulo del brazo respecto a la vertical y codo, medidos en la POSE del
## esqueleto animado (es el objetivo que persigue el servo). :v
func _pose_brazo() -> Dictionary:
	var skel: Skeleton3D = _ch.get("animated_skel")
	var h := skel.get_bone_global_pose(skel.find_bone("upper_arm.L")).origin
	var c := skel.get_bone_global_pose(skel.find_bone("forearm.L")).origin
	var m := skel.get_bone_global_pose(skel.find_bone("hand.L")).origin
	return {
		"vs_vert": rad_to_deg(acos(clampf((c - h).normalized().dot(Vector3.DOWN), -1.0, 1.0))),
		"codo": _ang(h, c, m),
		"dx": m.x - h.x,
		"dz": m.z - h.z,
	}


func _error_brazo() -> float:
	var peor := 0.0
	var objs: Dictionary = _ch.call("_calcular_objetivos")
	for n in ["upper_arm.L", "forearm.L", "hand.L"]:
		var b: PhysicalBone3D = null
		for x in _ch.get("skeleton").get("bones"):
			if String(x.bone_name) == n:
				b = x
		if b == null:
			continue
		var boff: Transform3D = b.get("body_offset")
		var actual := RagdollMotor.body_transform(b) * boff.affine_inverse()
		var obj: Transform3D = objs.get(b.get_bone_id(), Transform3D.IDENTITY)
		var e := rad_to_deg(RagdollMotor.error_de_rotacion(obj.basis * actual.basis.inverse()).length())
		peor = maxf(peor, e)
	return peor


func _fase_a() -> void:
	print("--- A) POSTURA de brazos en reposo ---")
	var b: Dictionary = _pose_brazo()
	print("    posa: vs_vert=%.1f  codo=%.1f  dx=%.3f  dz=%.3f | err servo=%.1f | pelvis_y=%.3f up_col=%.2f" % [
		b["vs_vert"], b["codo"], b["dx"], b["dz"], _error_brazo(), _pos("spine").y,
		_basis("spine").y.dot(Vector3.UP)])
	# 2026-12-30: la postura de brazos de reposo es la del `idle` del autor
	# (bbmodel): brazo 35.6 de la vertical en el plano LATERAL, antebrazo a
	# 13.5 (cierre 22.1). Medido en el servo: vs_vert 31.0, codo 157.9,
	# dx 0.237, dz 0.000. Antes (24/5/15/15): 20.9 / 159.3 / 0.164 / 0.125
	# -> el antebrazo iba 20 grados ADELANTE y el hombro se veia caido. :v
	_ok(float(b["vs_vert"]) >= 26.0 and float(b["vs_vert"]) <= 40.0,
		"brazo sup vs vertical en 26..40 grados")
	_ok(float(b["codo"]) >= 150.0 and float(b["codo"]) <= 165.0,
		"codo en 150..165 grados (brazo relajado, no recto)")
	_ok(float(b["dx"]) >= 0.18 and float(b["dx"]) <= 0.30,
		"apertura lateral de la mano 0.18..0.30 m (pose idle del autor: 0.24)")
	_ok(absf(float(b["dz"])) <= 0.06,
		"la mano cuelga en el plano lateral, no adelantada")
	_ok(_error_brazo() <= 8.0, "error del servo del brazo <= 8 grados")
	_pelvis_rep = _pos("spine").y
	_ok(_basis("spine").y.dot(Vector3.UP) > 0.85, "de pie (up_col > 0.85)")
	# --- E) DEDOS relajados (sin agarre) ----------------------------------
	_dedos = _ch.get("pose_source").get("_secundarios").size()
	var d_rel := _dedo_grados("f_index.01.L")
	print("    dedos: huesos=%d  f_index.01.L relajado=%.1f grados" % [_dedos, d_rel])
	_ok(_dedos >= 30, "el modelo trae los dedos como secundarios (>= 30 huesos)")
	_ok(d_rel >= 4.0 and d_rel <= 14.0, "dedo RELAJADO a 4..14 grados (nunca en reposo/T)")
	# --- E2) dedos del PIE: solo retardo (no cierran con el agarre) --------
	var skel: Skeleton3D = _ch.get("animated_skel")
	var hay_toe := false
	for d in _ch.get("pose_source").get("_secundarios"):
		if String(skel.get_bone_name(int(d["id"]))).begins_with("toe"):
			hay_toe = true
			_ok(not bool(d["cierra"]), "toe.* es de SOLO retardo (no cierra)")
			break
	_ok(hay_toe, "los dedos del PIE (toe.*) tambien son secundarios")


func _fase_agachar() -> void:
	print("--- A2) AGACHARSE ---")
	var dy := _pelvis_rep - _pos("spine").y
	var up := _basis("spine").y.dot(Vector3.UP)
	print("    pelvis baja %.3f m  up_col=%.2f" % [dy, up])
	_ok(dy >= 0.30 and dy <= 0.55,
		"la pelvis baja 0.30..0.55 m (agachado de verdad; era 0.21)")
	_ok(up > 0.80, "sigue de pie agachado (up_col > 0.80)")


func _fase_agarre() -> void:
	print("--- B) AGARRE por IK tras caminar ---")
	var int_: PoseIntent = _ch.get("intent")
	# `puntero_dir_izq` viene en el marco del ESQUELETO (el maestro lleva el
	# yaw): para comparar con el brazo fisico se pasa a MUNDO. :v
	var skel: Skeleton3D = _ch.get("animated_skel")
	var dir_p := skel.global_transform.basis * (int_.puntero_dir_izq as Vector3)
	var hombro := _pos("upper_arm.L")
	var codo := _pos("forearm.L")
	var mano := _pos("hand.L")
	var dir_f := (mano - hombro).normalized()
	var ang := 180.0
	if dir_p.length_squared() > 0.01:
		ang = rad_to_deg(acos(clampf(dir_f.dot(dir_p.normalized()), -1.0, 1.0)))
	print("    dir puntero=%s  brazo fisico=%s  angulo=%.1f  mano_y=%.3f (rep %.3f)  mano_r cambia=%.3f" % [
		str(dir_p.snapped(Vector3(0.01, 0.01, 0.01))),
		str(dir_f.snapped(Vector3(0.01, 0.01, 0.01))), ang, mano.y,
		_mano_r_rep, _pos("hand.R").y - _mano_r_rep])
	_ok(dir_p.length_squared() > 0.01, "el intent trae direccion al puntero")
	_ok(ang <= 25.0, "el brazo apunta al puntero (angulo <= 25 grados)")
	_ok(absf(_pos("hand.R").y - _mano_r_rep) < 0.12, "el brazo que NO agarra se queda")
	# --- E) DEDOS: la mano que agarra CIERRA; la otra sigue relajada ------
	var dl := _dedo_grados("f_index.01.L")
	var dr := _dedo_grados("f_index.01.R")
	print("    dedos agarrando: f_index.01.L=%.1f  f_index.01.R=%.1f grados" % [dl, dr])
	_ok(dl >= 35.0, "mano que AGARRA: dedo cerrado (>= 35 grados)")
	_ok(dr <= 14.0, "mano que NO agarra: dedo relajado (<= 14 grados)")


## Cuenta un paso cada vez que el pie L vuelve a estar en APOYO (fase).
func _contar_paso() -> void:
	if _id_pie_l < 0:
		for b in _ch.get("skeleton").get("bones"):
			if String(b.bone_name) == "foot.L":
				_id_pie_l = b.get_bone_id()
	var p: Object = _ch.get("pose_source")
	if p == null or _id_pie_l < 0:
		return
	var a: bool = p.call("stance_of", _id_pie_l)
	if a and not _apoyo_l_ant:
		_pasos += 1
	_apoyo_l_ant = a


func _fase_marcha() -> void:
	print("--- C2) MARCHA ---")
	var seg := float(T_CAMINAR) / 60.0
	# `_pasos` cuenta cuando el pie L VUELVE a apoyar: 1 por CICLO (2 pasos).
	var cad := 2.0 * float(_pasos) / seg
	print("    apoyos de L=%d en %.1f s -> cadencia=%.2f pasos/s" % [_pasos, seg, cad])
	_ok(cad >= 1.2 and cad <= 3.0,
		"cadencia de marcha en 1.2..3.0 pasos/s (era 3.5 con PASO_FACTOR 0.35)")
	var paso: float = float(_ch.get("pose_source").get("_paso"))
	print("    paso=%.3f m  ciclo=%.3f m" % [paso, 2.0 * paso])
	_ok(paso >= 0.50, "paso largo >= 0.50 m (antes 0.275 = pasitos)")
	print("    retardo maximo del dedo del pie (toe.*) andando = %.1f grados" % _toe_lag_max)
	_ok(_toe_lag_max >= 0.5, "el dedo del PIE tiene retardo al andar (>= 0.5 grados)")
	# --- F) ESTABILIDAD del tronco y palmas caminando ----------------------
	var vaiven := float(_cam_x[1]) - float(_cam_x[0])
	var pl := float(_palma_ang["L"]) / maxf(1.0, float(_palma_n))
	var pr := float(_palma_ang["R"]) / maxf(1.0, float(_palma_n))
	print("    camara: vaiven lateral=%.3f m (era 0.505)  palmas: L=%.0f R=%.0f grados al cuerpo" % [
		vaiven, pl, pr])
	_ok(vaiven <= 0.05, "camara estable caminando: vaiven lateral <= 0.05 m")
	_ok(pl <= 45.0 and pr <= 45.0, "las palmas miran al cuerpo al caminar (<= 45 grados)")


func _fase_giro() -> void:
	print("--- D) EL CUERPO SIGUE A LA CAMARA (giro de 180 grados) ---")
	var cam: Node3D = _ch.get("camera_pivot")
	var cam_fwd := -cam.global_transform.basis.z
	cam_fwd.y = 0.0
	cam_fwd = cam_fwd.normalized()
	var frente := _basis("spine").z
	frente.y = 0.0
	frente = frente.normalized()
	var dot_p := frente.dot(cam_fwd)
	print("    dot(frente pelvis, cam_fwd)=%.2f  up_col=%.2f" % [
		dot_p, _basis("spine").y.dot(Vector3.UP)])
	_ok(dot_p > 0.9, "el cuerpo gira con la camara (dot > 0.9)")
	_ok(_basis("spine").y.dot(Vector3.UP) > 0.7, "sigue de pie tras girar")
	print("    retardo maximo del dedo durante el giro = %.1f grados" % _lag_max)
	_ok(_lag_max >= 1.5, "el dedo tiene RETARDO (spring-lag) al girar >= 1.5 grados")


## LEAN del torso por pitch de camara (lo que pidio el General 2026-12-30):
## mirar ABAJO inclina el torso adelante, mirar ARRIBA lo echa atras.
## `signo` = +1 si se espera pitch POSITIVO del pecho (mirar abajo). :v
func _fase_lean(titulo: String, signo: float) -> void:
	print("--- G) LEAN (%s) ---" % titulo)
	var sk: Skeleton3D = _ch.get("animated_skel")
	var i := sk.find_bone("spine.003")
	var q_act := sk.get_bone_global_pose(i).basis.get_rotation_quaternion()
	var q_rest := sk.get_bone_global_rest(i).basis.get_rotation_quaternion()
	var dq := q_act * q_rest.inverse()
	var pitch := rad_to_deg(dq.get_euler().x)
	print("    pecho spine.003 pitch=%+.1f grados" % pitch)
	_ok(pitch * signo >= 6.0,
		"el torso se inclina %s al %s (>= 6 grados)" % [
			"adelante" if signo > 0.0 else "atras", titulo])


func _fin() -> void:
	var up := _basis("spine").y.dot(Vector3.UP)
	print("  final: pelvis_y=%.3f up_col=%.2f" % [_pos("spine").y, up])
	_ok(up > 0.7, "sigue de pie al final del test")
	print("RESULTADO: %s (%d fallos)" % ["TODO OK" if _fallos == 0 else "FALLOS", _fallos])
