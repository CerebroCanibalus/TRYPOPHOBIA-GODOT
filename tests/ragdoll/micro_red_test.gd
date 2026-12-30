extends SceneTree
## TEST de la MICRO-RED MORFOLOGICA (P4 · M0/M3/M4).
##
##   M0 — el DESCRIPTOR (8 floats) sale del rig + esqueleto en reposo y tiene
##        sentido en el Shiba (altura, femur, tibia, brazo, torso, masa, CoM).
##   M3 — `MicroRedMorfologica`: sin JSON -> escalas 1.0 (defaults) y aviso;
##        con JSON de juguete -> predice en [0.6, 1.5] y CLAMPA;
##        el JSON corrupto / sin forma -> fallback a 1.0.
##   CONTROLADOR — las 6 escalas son 4 de locomocion (en metros; las usa
##        `RagdollCharacter`) + 2 de pose ([paso, duty], `PoseSourceProcedural`):
##        `RagdollCharacter.aplicar_escalas_morfo` clampa a [0.6, 1.5], las
##        4 primeras van por `_em(i)` y las 2 ultimas se reenvian a la pose.
##   M4 — si el JSON esta en `RUTA_PESOS`, carga y el descriptor del Shiba
##        (la referencia) da escalas ~1.0 (no cambia el gait tuneado).
##
## Uso:
##   godot --headless --path <proj> -s res://tests/ragdoll/micro_red_test.gd

const RUTA_PRUEBA := "user://micro_red_test.json"

var _hecho := false
var _fallos := 0


func _process(_delta: float) -> bool:
	if _hecho:
		return true
	_hecho = true
	print("===== TEST MICRO-RED MORFOLOGICA (P4 · M0/M3) =====")
	_probar_descriptor()
	_probar_red()
	_probar_controlador()
	_probar_activa()
	print("RESULTADO: %s (%d fallos)" % ["TODO OK" if _fallos == 0 else "FALLOS", _fallos])
	quit(0 if _fallos == 0 else 1)
	return true


func _ok(cond: bool, que: String) -> void:
	if cond:
		print("  PASS  ", que)
	else:
		_fallos += 1
		print("  FALLO ", que)


func _cargar_modelo(modelo: String) -> Skeleton3D:
	var packed := load(modelo) as PackedScene
	if packed == null:
		return null
	var inst := packed.instantiate()
	root.add_child(inst)
	var skels := inst.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		return null
	return skels[0] as Skeleton3D


func _probar_descriptor() -> void:
	print("--- M0) DESCRIPTOR ---")
	var rig: RagdollRig = load("res://src/ragdoll/rig/shiba_rig_config.tres") as RagdollRig
	var skel := _cargar_modelo("res://assets/players/shiba/shiba_V2.glb")
	if rig == null or skel == null:
		_ok(false, "carga rig + modelo del Shiba")
		return
	var d := MicroRedMorfologica.descriptor(skel, rig)
	print("    descriptor = [%s]" % ", ".join(PackedStringArray([
		"%.2f" % d[0], "%.3f" % d[1], "%.3f" % d[2], "%.3f" % d[3],
		"%.3f" % d[4], "%.1f" % d[5], "%.2f" % d[6], "%.2f" % d[7]])))
	_ok(d.size() == 8, "el descriptor tiene 8 componentes")
	_ok(d[0] > 1.0 and d[0] < 2.5, "altura total en 1..2.5 m")
	_ok(d[1] > 0.25 and d[1] < 0.6, "femur en 0.25..0.6 m (thigh -> shin)")
	_ok(d[2] > 0.25 and d[2] < 0.6, "tibia en 0.25..0.6 m (shin -> foot)")
	_ok(d[3] > 0.4 and d[3] < 0.8, "brazo en 0.4..0.8 m (upper_arm -> hand)")
	_ok(d[4] > 0.3 and d[4] < 1.2, "torso (pelvis -> head) en 0.3..1.2 m")
	_ok(d[5] > 25.0 and d[5] < 50.0, "masa total en 25..50 kg (suma de `physical_bones`)")
	_ok(d[6] > 0.2 and d[6] < d[0], "altura del centro de masas entre 0.2 y la altura")
	_ok(is_equal_approx(d[7], 1.0), "fuerza relativa = 1.0 (referencia Shiba)")


func _probar_red() -> void:
	print("--- M3) MicroRedMorfologica ---")
	var d := PackedFloat32Array([1.7, 0.4, 0.39, 0.59, 0.6, 35.6, 0.9, 1.0])
	var d_ref := PackedFloat32Array(MicroRedMorfologica.DESC_REF)
	# 1) sin JSON -> false + defaults 1.0
	var r := MicroRedMorfologica.new()
	var ok := r.cargar("res://src/ragdoll/rig/no_existe.json")
	_ok(not ok, "cargar() con ruta inexistente devuelve false")
	_ok(not r.cargada, "sin pesos: `cargada` = false")
	var e0 := r.predecir(d)
	_ok(e0.size() == 6 and _todo_uno(e0), "sin pesos: predecir() da las 6 escalas = 1.0")
	# 2) JSON de juguete (pesos 0) -> ajuste nulo -> 1.0
	_escribir_red(0.0, 0.0, 0.0, 0.0)
	r = MicroRedMorfologica.new()
	_ok(r.cargar(RUTA_PRUEBA), "cargar() el JSON de juguete devuelve true")
	var e1 := r.predecir(d)
	_ok(e1.size() == 6 and absf(e1[0] - 1.0) < 0.001, "pesos 0: salida = 1.0 (ajuste nulo)")
	# 2b) la REFERENCIA (Shiba) da EXACTAMENTE 1.0 con CUALQUIER peso
	_escribir_red(5.0, 0.0, 0.5, 0.0)
	r = MicroRedMorfologica.new()
	_ok(r.cargar(RUTA_PRUEBA), "cargar() el JSON de juguete fuerte devuelve true")
	_ok(_todo_uno(r.predecir(d_ref)),
		"DESC_REF (Shiba) -> escalas EXACTAMENTE 1.0 con cualquier peso")
	# 3) entrada lejos de la referencia -> CLAMP a 1.5 / 0.6
	var e2 := r.predecir(d)
	_ok(is_equal_approx(e2[0], 1.5), "entrada por encima -> clamp a 1.5")
	var d_bajo := PackedFloat32Array([1.0, 0.4, 0.39, 0.59, 0.6, 35.6, 0.9, 1.0])
	var e3 := r.predecir(d_bajo)
	_ok(is_equal_approx(e3[0], 0.6), "entrada por debajo -> clamp a 0.6")
	# 4) JSON corrupto -> fallback
	var f2 := FileAccess.open(RUTA_PRUEBA, FileAccess.WRITE)
	f2.store_string("{ esto no es json")
	f2.close()
	r = MicroRedMorfologica.new()
	_ok(not r.cargar(RUTA_PRUEBA), "JSON corrupto: cargar() false")
	_ok(_todo_uno(r.predecir(d)), "JSON corrupto: fallback a 1.0")
	# 5) descriptor de tamano equivocado -> fallback
	_escribir_red(0.0, 0.0, 0.0, 0.0)
	r = MicroRedMorfologica.new()
	r.cargar(RUTA_PRUEBA)
	_ok(_todo_uno(r.predecir(PackedFloat32Array([1.0, 2.0]))),
		"descriptor de tamano != 8: fallback a 1.0")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(RUTA_PRUEBA))


func _todo_uno(e: PackedFloat32Array) -> bool:
	if e.size() != 6:
		return false
	for x in e:
		if not is_equal_approx(x, 1.0):
			return false
	return true


## JSON de juguete: `w1` solo en la fila de la entrada 0 (16 valores = w1_0),
## `b1` todo `b1_v`, `w2` todo `w2_v`, `b2` todo `b2_v`. :v
func _escribir_red(w1_0: float, b1_v: float, w2_v: float, b2_v: float) -> void:
	var d := {}
	var w1: Array = []
	for i in 8 * 16:
		w1.append(w1_0 if i < 16 else 0.0)
	var b1: Array = []
	for i in 16:
		b1.append(b1_v)
	var w2: Array = []
	for i in 16 * 6:
		w2.append(w2_v)
	var b2: Array = []
	for i in 6:
		b2.append(b2_v)
	d["w1"] = w1
	d["b1"] = b1
	d["w2"] = w2
	d["b2"] = b2
	var f := FileAccess.open(RUTA_PRUEBA, FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()


func _probar_controlador() -> void:
	print("--- CONTROLADOR: aplicar_escalas (pose) + aplicar_escalas_morfo ---")
	var ps := PoseSourceProcedural.new()
	ps.aplicar_escalas(PackedFloat32Array([2.0, 0.1]))
	var e: PackedFloat32Array = ps.escalas
	_ok(e.size() == 2 and is_equal_approx(e[0], 1.5) and is_equal_approx(e[1], 0.6),
		"pose aplicar_escalas clampa [paso, duty] a [0.6, 1.5]")
	var paso_base: float = PoseSourceProcedural.PASO_FACTOR * 0.786
	_ok(absf(ps.get("_paso") - paso_base * 1.5) < 1e-3,
		"`_paso` escala con la salida `paso`")
	_ok(absf(ps.get("_altura_paso") - PoseSourceProcedural.ALTURA_PASO_FACTOR * 0.786) < 1e-3,
		"`_altura_paso` NO se escala (ya es fraccion de pierna)")
	_ok(absf(float(ps.call("_duty_v")) \
			- clampf(PoseSourceProcedural.DUTY * 0.6, 0.35, 0.80)) < 1e-4,
		"`_duty_v()` usa la salida `duty` (clampada a 0.35..0.80)")
	ps.aplicar_escalas(PackedFloat32Array([1.0, 1.0]))
	_ok(absf(ps.get("_paso") - paso_base) < 1e-3, "escalas 1.0 = los numeros de siempre")
	# --- RagdollCharacter: las 6 escalas (4 en metros + 2 de pose) ---------
	var ch := RagdollCharacter.new()
	ch.pose_source = ps
	ch.aplicar_escalas_morfo(PackedFloat32Array([2.0, 0.1, 0.5, 1.0, 2.0, 0.1]))
	var em: PackedFloat32Array = ch.escalas_morfo
	_ok(em.size() == 6 and is_equal_approx(em[0], 1.5) and is_equal_approx(em[1], 0.6) \
			and is_equal_approx(em[2], 0.6) and is_equal_approx(em[3], 1.0) \
			and is_equal_approx(em[4], 1.5) and is_equal_approx(em[5], 0.6),
		"aplicar_escalas_morfo clampa las 6 a [0.6, 1.5]")
	_ok(is_equal_approx(float(ch.call("_em", 0)), 1.5) \
			and is_equal_approx(float(ch.call("_em", 1)), 0.6),
		"`_em(i)` devuelve la escala de locomocion i (clampada)")
	var ep: PackedFloat32Array = ps.escalas
	_ok(ep.size() == 2 and is_equal_approx(ep[0], 1.5) and is_equal_approx(ep[1], 0.6),
		"las 2 ultimas escalas se reenvian a la pose ([paso, duty])")
	_ok(absf(ps.get("_paso") - paso_base * 1.5) < 1e-3,
		"el personaje reenvia `paso` y la pose recalcula `_paso`")
	ch.aplicar_escalas_morfo(PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0, 1.0]))
	_ok(is_equal_approx((ps.escalas)[0], 1.0) and absf(ps.get("_paso") - paso_base) < 1e-3,
		"volver a 1.0 = los numeros de siempre")
	ch.aplicar_escalas_morfo(PackedFloat32Array([1.0, 1.0]))
	_ok(is_equal_approx(float(ch.call("_em", 0)), 1.0),
		"un vector de < 6 escalas no toca nada")
	ch.free()
	ps.free()


## M4: el JSON activo (si esta) carga y el cuerpo de referencia da ~1.0. :v
func _probar_activa() -> void:
	print("--- M4) JSON ACTIVO ---")
	var ruta := MicroRedMorfologica.RUTA_PESOS
	if not FileAccess.file_exists(ruta):
		print("    SIN JSON en %s: la red no se enciende (el personaje usa 1.0)" % ruta)
		return
	var r := MicroRedMorfologica.new()
	_ok(r.cargar(ruta), "el JSON de pesos en RUTA_PESOS carga")
	var e := r.predecir(PackedFloat32Array(MicroRedMorfologica.DESC_REF))
	var cerca := true
	for x in e:
		if x < 0.8 or x > 1.2:
			cerca = false
	_ok(cerca, "el descriptor de referencia (Shiba) da escalas ~1.0: %s" % str(e))
