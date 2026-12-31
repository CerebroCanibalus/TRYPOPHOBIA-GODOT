extends RefCounted
class_name ResolverIK
## SOLVER IK ANALITICO DE 2 HUESOS (objetivo + polo), determinista y barato.
##
## Lo pide el estandar de IK en los modelos (`docs/ragdoll/ik_en_modelos.md`):
## el modelo trae huesos auxiliares `IK_Foot/IK_Knee/IK_Hand/IK_Elbow`; el
## generador de pose los COLOCA (posicion) y este solver escribe las
## rotaciones locales de la cadena en el esqueleto ANIMADO.
##
## POR QUE UN SOLVER PROPIO: glTF no exporta las constraints de IK (solo los
## huesos), y en este repo ya se midio que el `TwoBoneIK3D` de Godot no
## escribia la pose en este esqueleto. Esto es algebra vectorial, sin nodos
## ni senales, y se puede probar aislado.
##
## LEY (por cadena `raiz -> medio -> extremo`):
##   1. vector raiz->objetivo; si pasa de `L1+L2` se RECORTA (no se estira).
##   2. ley del coseno -> posicion de rodilla/codo en el plano del polo.
##   3. se orienta cada hueso para que su eje hacia-hijo apunte a la
##      articulacion siguiente (giro de camino corto: no toca el twist que
##      ya traiga la pose).
##
## ENTRADAS: la posicion de los huesos IK en el esqueleto (se leen con
## `get_bone_global_pose`, que es relativa al esqueleto).
## SALIDA: `set_bone_pose_rotation` de los huesos de la cadena.
## NO TOCA: huesos IK, posiciones de los huesos, cuerpos fisicos, `RagdollMotor`.

## Margen de alcance: el ultimo tramo nunca llega a estirarse del todo.
const MARGEN_ALCANCE := 0.999
## Evita la singularidad de pierna/brazo totalmente extendido.
const MARGEN_MINIMO := 0.006


## Una cadena a resolver: huesos + longitudes de reposo.
class Cadena extends RefCounted:
	var nombre := ""
	var raiz := -1
	var medio := -1
	var extremo := -1
	## Hueso IK que da la POSICION objetivo (IK_Foot / IK_Hand).
	var objetivo := -1
	## Hueso IK que da la POSICION del polo (IK_Knee / IK_Elbow).
	var polo := -1
	var l1 := 0.0
	var l2 := 0.0
	## Direccion hacia el hijo en el espacio local del hueso (reposo).
	var eje_raiz := Vector3.UP
	var eje_medio := Vector3.UP


var skel: Skeleton3D
## nombre -> Cadena.
var cadenas := {}


## Monta las cadenas pierna/brazo L/R a partir del rig. Devuelve cuantas
## quedaron activas (0 si el modelo no trae los huesos IK). :v
func setup(p_skel: Skeleton3D, p_rig: RagdollRig) -> int:
	skel = p_skel
	cadenas.clear()
	if skel == null or p_rig == null:
		return 0
	_anadir_cadena("pierna_l", p_rig.ik_leg_left, p_rig.ik_bone("foot_l"), p_rig.ik_bone("knee_l"))
	_anadir_cadena("pierna_r", p_rig.ik_leg_right, p_rig.ik_bone("foot_r"), p_rig.ik_bone("knee_r"))
	_anadir_cadena("brazo_l", p_rig.ik_arm_left, p_rig.ik_bone("hand_l"), p_rig.ik_bone("elbow_l"))
	_anadir_cadena("brazo_r", p_rig.ik_arm_right, p_rig.ik_bone("hand_r"), p_rig.ik_bone("elbow_r"))
	return cadenas.size()


func _anadir_cadena(nombre: String, def: Dictionary, obj: StringName, pol: StringName) -> void:
	if def.is_empty() or obj == &"" or pol == &"":
		return
	var c := Cadena.new()
	c.nombre = nombre
	c.raiz = skel.find_bone(StringName(def.get("root", &"")))
	c.medio = skel.find_bone(StringName(def.get("mid", &"")))
	c.extremo = skel.find_bone(StringName(def.get("end", &"")))
	c.objetivo = skel.find_bone(obj)
	c.polo = skel.find_bone(pol)
	if c.raiz < 0 or c.medio < 0 or c.extremo < 0 or c.objetivo < 0 or c.polo < 0:
		push_warning("[ResolverIK] cadena '%s' incompleta (raiz=%d medio=%d extremo=%d objetivo=%d polo=%d)" % [
			nombre, c.raiz, c.medio, c.extremo, c.objetivo, c.polo])
		return
	var r := skel.get_bone_global_rest(c.raiz).origin
	var m := skel.get_bone_global_rest(c.medio).origin
	var e := skel.get_bone_global_rest(c.extremo).origin
	c.l1 = r.distance_to(m)
	c.l2 = m.distance_to(e)
	if c.l1 < 1e-5 or c.l2 < 1e-5:
		return
	c.eje_raiz = skel.get_bone_rest(c.medio).origin.normalized()
	c.eje_medio = skel.get_bone_rest(c.extremo).origin.normalized()
	cadenas[nombre] = c


## Resuelve todas las cadenas montadas. :v
func resolver_todo() -> void:
	for nombre in cadenas.keys():
		resolver(String(nombre))


## Resuelve UNA cadena con su objetivo y su polo actuales. :v
func resolver(nombre: String) -> void:
	var c: Cadena = cadenas.get(nombre)
	if c == null or skel == null:
		return
	skel.force_update_all_bone_transforms()
	var pos_raiz := skel.get_bone_global_pose(c.raiz).origin
	var pos_obj := skel.get_bone_global_pose(c.objetivo).origin
	var pos_polo := skel.get_bone_global_pose(c.polo).origin
	var v := pos_obj - pos_raiz
	var largo_real := v.length()
	if largo_real < 1e-5:
		return
	var dir := v / largo_real
	# 1) recorte de alcance: NUNCA estira el hueso
	var dmin := absf(c.l1 - c.l2) + MARGEN_MINIMO
	var dmax := (c.l1 + c.l2) * MARGEN_ALCANCE - MARGEN_MINIMO
	if dmax < dmin:
		dmax = dmin
	var dist := clampf(largo_real, dmin, dmax)
	var final := pos_raiz + dir * dist
	# 2) ley del coseno: donde cae la rodilla/codo
	var a := (c.l1 * c.l1 - c.l2 * c.l2 + dist * dist) / (2.0 * dist)
	var h := sqrt(maxf(c.l1 * c.l1 - a * a, 0.0))
	var p := pos_polo - pos_raiz
	p -= dir * p.dot(dir)
	if p.length_squared() < 1e-8:
		p = dir.cross(Vector3.UP)
		if p.length_squared() < 1e-8:
			p = dir.cross(Vector3.RIGHT)
	p = p.normalized()
	var pos_medio := pos_raiz + dir * a + p * h
	# 3) orientar los dos huesos
	_alinear(c.raiz, c.eje_raiz, pos_medio - pos_raiz)
	_alinear(c.medio, c.eje_medio, final - pos_medio)


## Orienta un hueso para que su eje hacia el hijo (dado en su espacio local)
## apunte a `dir` (espacio del esqueleto), sin cambiar su twist. :v
func _alinear(hueso: int, eje_local: Vector3, dir: Vector3) -> void:
	var gp := skel.get_bone_global_pose(hueso)
	var gb := gp.basis
	var actual := (gb * eje_local).normalized()
	var q := _quat_de_giro(actual, dir.normalized())
	if q.is_equal_approx(Quaternion.IDENTITY):
		return
	var gb_nuevo := Basis(q) * gb
	var padre := skel.get_bone_parent(hueso)
	var base_padre := Basis.IDENTITY
	if padre >= 0:
		base_padre = skel.get_bone_global_pose(padre).basis
	var local := base_padre.inverse() * gb_nuevo
	skel.set_bone_pose_rotation(hueso, local.get_rotation_quaternion())
	skel.force_update_all_bone_transforms()


## Giro minimo que lleva `desde` a `hasta` (ambos unitarios). :v
static func _quat_de_giro(desde: Vector3, hasta: Vector3) -> Quaternion:
	var d := desde.dot(hasta)
	if d > 0.999999:
		return Quaternion.IDENTITY
	if d < -0.999999:
		var eje := desde.cross(Vector3.UP)
		if eje.length_squared() < 1e-8:
			eje = desde.cross(Vector3.RIGHT)
		return Quaternion(eje.normalized(), PI)
	return Quaternion(desde, hasta)
