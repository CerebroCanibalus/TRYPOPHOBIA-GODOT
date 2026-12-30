extends SceneTree
## TEST de la MICRO-RED MORFOLOGICA (P4 · M0 + M3).
##
##   M0 — el DESCRIPTOR (8 floats) sale del rig + esqueleto en reposo y tiene
##        sentido en el Shiba (altura, femur, tibia, brazo, torso, masa, CoM).
##   M3 — `MicroRedMorfologica`: sin JSON -> escalas 1.0 (defaults) y aviso;
##        con JSON de juguete -> predice en [0.6, 1.5] y CLAMPA;
##        el JSON corrupto / sin forma -> fallback a 1.0.
##   El controlador acepta las escalas: `PoseSourceProcedural.aplicar_escalas`
##   clampa a [0.6, 1.5] y recalcula `_paso` / `_altura_paso`.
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
	# 1) sin JSON -> false + defaults 1.0
	var r := MicroRedMorfologica.new()
	var ok := r.cargar("res://src/ragdoll/rig/no_existe.json")
	_ok(not ok, "cargar() con ruta inexistente devuelve false")
	_ok(not r.cargada, "sin pesos: `cargada` = false")
	var e0 := r.predecir(d)
	_ok(e0.size() == 6 and _todo_uno(e0), "sin pesos: predecir() da las 6 escalas = 1.0")
	# 2) JSON de juguete (pesos 0) -> 1.05 (punto medio de [0.6, 1.5])
	_escribir_json("w1", 128, 0.0, "b1", 16, 0.0, "w2", 96, 0.0, "b2", 6, 0.0)
	r = MicroRedMorfologica.new()
	_ok(r.cargar(RUTA_PRUEBA), "cargar() el JSON de juguete devuelve true")
	var e1 := r.predecir(d)
	_ok(e1.size() == 6 and absf(e1[0] - 1.05) < 0.01, "pesos 0: salida = 1.05 (punto medio)")
	# 3) sesgo de salida enorme -> CLAMP a 1.5 / 0.6
	_escribir_json("w1", 128, 0.0, "b1", 16, 0.0, "w2", 96, 0.0, "b2", 6, 0.0)
	var txt := FileAccess.get_file_as_string(RUTA_PRUEBA)
	var dato: Dictionary = JSON.parse_string(txt)
	var b2: Array = dato["b2"]
	b2[0] = 50.0
	b2[1] = -50.0
	dato["b2"] = b2
	var f := FileAccess.open(RUTA_PRUEBA, FileAccess.WRITE)
	f.store_string(JSON.stringify(dato))
	f.close()
	r = MicroRedMorfologica.new()
	r.cargar(RUTA_PRUEBA)
	var e2 := r.predecir(d)
	_ok(is_equal_approx(e2[0], 1.5) and is_equal_approx(e2[1], 0.6),
		"salida clampeada a [0.6, 1.5] (b2=+50 -> 1.5, b2=-50 -> 0.6)")
	# 4) JSON corrupto -> fallback
	var f2 := FileAccess.open(RUTA_PRUEBA, FileAccess.WRITE)
	f2.store_string("{ esto no es json")
	f2.close()
	r = MicroRedMorfologica.new()
	_ok(not r.cargar(RUTA_PRUEBA), "JSON corrupto: cargar() false")
	_ok(_todo_uno(r.predecir(d)), "JSON corrupto: fallback a 1.0")
	# 5) descriptor de tamano equivocado -> fallback
	_escribir_json("w1", 128, 0.0, "b1", 16, 0.0, "w2", 96, 0.0, "b2", 6, 0.0)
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


func _escribir_json(k1: String, n1: int, v1: float, k2: String, n2: int, v2: float,
		k3: String, n3: int, v3: float, k4: String, n4: int, v4: float) -> void:
	var d := {}
	for par in [[k1, n1, v1], [k2, n2, v2], [k3, n3, v3], [k4, n4, v4]]:
		var a: Array = []
		for i in int(par[1]):
			a.append(float(par[2]))
		d[par[0]] = a
	var f := FileAccess.open(RUTA_PRUEBA, FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()


func _probar_controlador() -> void:
	print("--- CONTROLADOR: aplicar_escalas ---")
	var ps := PoseSourceProcedural.new()
	ps.aplicar_escalas(PackedFloat32Array([2.0, 0.1, 1.0, 1.0, 1.0, 1.0]))
	var e: PackedFloat32Array = ps.escalas
	_ok(is_equal_approx(e[0], 1.5) and is_equal_approx(e[1], 0.6),
		"aplicar_escalas clampa a [0.6, 1.5]")
	var paso_base: float = PoseSourceProcedural.PASO_FACTOR * 0.786
	_ok(absf(ps.get("_paso") - paso_base * 1.5) < 1e-3,
		"`_paso` escala con la salida 0 del controlador")
	ps.aplicar_escalas(PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0, 1.0]))
	_ok(absf(ps.get("_paso") - paso_base) < 1e-3, "escalas 1.0 = los numeros de siempre")
	ps.free()
