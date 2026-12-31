extends SceneTree
## TEST IK (fase P0.5) — huesos IK en los modelos + `ResolverIK`.
##
## Comprueba, por modelo (Shiba y Coneja):
##   1. El `RagdollRig` declara los 8 huesos IK y EXISTEN en el esqueleto.
##   2. `RigReport` no da errores.
##   3. `ResolverIK` monta las 4 cadenas (pierna/brazo L/R).
##   4. Poner `IK_Foot.L` / `IK_Hand.L` en un objetivo alcanzable -> la pata
##      y el brazo LLEGAN al objetivo y la rodilla/codo doblan al lado del
##      polo (rodilla +Z delante, codo -Z detras).
##   5. Objetivo FUERA de alcance -> se recorta a `MARGEN_ALCANCE*(L1+L2)`
##      (no estira) y no salen NaN.
##
## Uso:
##   godot --headless --path <proj> -s res://tests/ragdoll/ik_test.gd

const MODELOS := [
	["res://assets/players/shiba/shiba_V2.glb",
		"res://src/ragdoll/rig/shiba_rig_config.tres", "Shiba"],
	["res://assets/players/coneja_p/coneja.glb",
		"res://src/ragdoll/rig/coneja_rig_config.tres", "Coneja"],
]

var _hecho := false
var _fallos := 0


func _process(_delta: float) -> bool:
	if _hecho:
		return true
	_hecho = true
	print("===== TEST IK (P0.5) =====")
	for m in MODELOS:
		_probar_modelo(m[0], m[1], m[2])
	print("RESULTADO: %s (%d fallos)" % ["TODO OK" if _fallos == 0 else "FALLOS", _fallos])
	quit(0 if _fallos == 0 else 1)
	return true


func _ok(cond: bool, que: String) -> void:
	if cond:
		print("  PASS  ", que)
	else:
		_fallos += 1
		print("  FALLO ", que)


func _probar_modelo(modelo: String, rig_path: String, nombre: String) -> void:
	print("--- %s ---" % nombre)
	var rig: RagdollRig = load(rig_path) as RagdollRig
	if rig == null:
		_ok(false, "carga el rig %s" % rig_path)
		return
	_ok(rig.tiene_ik(), "el rig declara los 8 huesos IK (ik_bones)")
	var rep := RigReport.validate(rig)
	_ok(rep.errors.is_empty(), "RigReport sin errores en %s (%d avisos) %s" % [
		nombre, rep.warnings.size(), str(rep.errors)])

	var packed := load(modelo) as PackedScene
	if packed == null:
		_ok(false, "carga el modelo %s" % modelo)
		return
	var inst := packed.instantiate()
	root.add_child(inst)
	var skels := inst.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		_ok(false, "el modelo tiene Skeleton3D")
		inst.queue_free()
		return
	var skel := skels[0] as Skeleton3D
	print("  huesos=%d" % skel.get_bone_count())
	for k in RagdollRig.IK_REQUERIDOS:
		var n := rig.ik_bone(String(k))
		_ok(n != &"" and skel.find_bone(n) >= 0, "hueso IK '%s' = '%s' existe" % [k, n])
	# Ningun hueso IK es PhysicalBone3D (en el modelo no hay; en la escena van por rig).
	for k in RagdollRig.IK_REQUERIDOS:
		var n2 := rig.ik_bone(String(k))
		_ok(rig.bone(n2) == null, "el hueso IK '%s' no esta en la tabla fisica" % n2)

	var r := ResolverIK.new()
	var nc := r.setup(skel, rig)
	_ok(nc == 4, "ResolverIK monta 4 cadenas (montadas=%d)" % nc)
	if nc < 4:
		inst.queue_free()
		return

	_probar_cadena(skel, r, "pierna_l", "IK_Foot.L", Vector3(0.05, -0.80, 0.35), 0.72, true)
	_probar_cadena(skel, r, "brazo_l", "IK_Hand.L", Vector3(0.55, -0.70, 0.30), 0.75, false)
	_probar_cadena(skel, r, "pierna_r", "IK_Foot.R", Vector3(-0.05, -0.80, 0.35), 0.72, true)
	_probar_cadena(skel, r, "brazo_r", "IK_Hand.R", Vector3(-0.55, -0.70, 0.30), 0.75, false)
	_probar_fuera_de_alcance(skel, r, "pierna_l")
	inst.queue_free()


## Largo de la cadena (L1+L2): las pruebas se dan en FRACCION de este largo
## (el Shiba mide ~0.8 m de pierna y la Coneja ~2.6 m: no valen metros fijos). :v
func _escala(c: ResolverIK.Cadena) -> float:
	return c.l1 + c.l2


## Pone el objetivo de la cadena en `raiz + dir.normalized() * factor * largo`
## (dentro del alcance), resuelve y comprueba que el extremo LLEGA y que la
## articulacion dobla hacia donde manda el polo del modelo. :v
func _probar_cadena(skel: Skeleton3D, r: ResolverIK, cadena: String, ik_nombre: String,
		dir_objetivo: Vector3, factor: float, rodilla: bool) -> void:
	var c: ResolverIK.Cadena = r.cadenas[cadena]
	if c == null:
		_ok(false, "cadena %s existe" % cadena)
		return
	var escala := _escala(c)
	# Estado de reposo (re-setea la pose para no arrastrar la prueba anterior).
	for i in skel.get_bone_count():
		var rest := skel.get_bone_rest(i)
		skel.set_bone_pose_position(i, rest.origin)
		skel.set_bone_pose_rotation(i, rest.basis.get_rotation_quaternion())
	skel.force_update_all_bone_transforms()
	var pos_raiz := skel.get_bone_global_pose(c.raiz).origin
	var objetivo := pos_raiz + dir_objetivo.normalized() * (factor * escala)
	skel.set_bone_pose_position(c.objetivo, objetivo)
	r.resolver(cadena)
	var pos_extremo := skel.get_bone_global_pose(c.extremo).origin
	var error := pos_extremo.distance_to(objetivo)
	_ok(error < 0.02 * escala, "%s: %s llega al objetivo (error=%.4f m)" % [cadena, ik_nombre, error])
	var pos_medio := skel.get_bone_global_pose(c.medio).origin
	var medio_recto := (pos_raiz + pos_extremo) * 0.5
	if rodilla:
		_ok(pos_medio.z > medio_recto.z + 0.005 * escala,
			"%s: la rodilla dobla DELANTE (+Z): z=%.3f vs recta %.3f" % [cadena, pos_medio.z, medio_recto.z])
	else:
		_ok(pos_medio.z < medio_recto.z - 0.005 * escala,
			"%s: el codo dobla DETRAS (-Z): z=%.3f vs recta %.3f" % [cadena, pos_medio.z, medio_recto.z])
	_ok(not _hay_nan(pos_extremo) and not _hay_nan(pos_medio), "%s: sin NaN" % cadena)


func _probar_fuera_de_alcance(skel: Skeleton3D, r: ResolverIK, cadena: String) -> void:
	var c: ResolverIK.Cadena = r.cadenas[cadena]
	var pos_raiz := skel.get_bone_global_pose(c.raiz).origin
	# Objetivo a 10 veces el largo de la cadena: el solver debe RECORTAR.
	skel.set_bone_pose_position(c.objetivo, pos_raiz + Vector3(0.0, 0.0, 10.0 * _escala(c)))
	r.resolver(cadena)
	var pos_extremo := skel.get_bone_global_pose(c.extremo).origin
	var dist := pos_extremo.distance_to(pos_raiz)
	var esperado := (c.l1 + c.l2) * ResolverIK.MARGEN_ALCANCE
	_ok(absf(dist - esperado) < 0.02 * _escala(c),
		"%s: objetivo fuera de alcance se RECORTA (dist=%.3f esperado=%.3f)" % [cadena, dist, esperado])
	_ok(not _hay_nan(pos_extremo), "%s: sin NaN con objetivo lejano" % cadena)


func _hay_nan(v: Vector3) -> bool:
	return is_nan(v.x) or is_nan(v.y) or is_nan(v.z)
