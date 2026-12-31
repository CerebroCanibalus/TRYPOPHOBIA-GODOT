extends Node3D
class_name AcabadoIsla
## Acabado visual de la Isla, aplicado sobre `isla.gltf` al cargar.
##
## VIVE AQUI Y NO EN EL MAPA porque `isla.gltf` se regenera desde Blender: lo que
## se ajuste dentro se pierde en la siguiente exportacion.
##
##   1. Aparta el mar viejo (1 214 losas y el plano lejano): lo sustituye `Mar`.
##   2. Sombras del Sol, que el glTF no trae.
##   3. Viento en la flora, con el mismo viento que empuja Atmosfera.
##   4. Distancia de dibujado para la hierba y las matas pequenas.
##   5. Colision de las rocas de marea y de los troncos, que el mapa no trae.

@export var ruta_mapa: NodePath = ^"../Isla"
@export_range(5.0, 80.0, 0.5) var sol_elevacion := 27.0
@export var sol_color := Color(1.0, 0.90, 0.72)
@export_range(0.0, 8.0, 0.05) var sol_energia := 2.6
@export_range(20.0, 400.0, 5.0) var sombra_distancia := 140.0

## El cuantizador se queda con UN pixel de cada bloque de 5, asi que dibujar el 3D a
## 1080p tira casi todo el trabajo. A la mitad siguen sobrando pixeles (960 contra
## 384) y el promedio quita grano de lejos. 1.0 lo deja como estaba.
@export_range(0.25, 1.0, 0.05) var escala_3d := 0.5

const SHADER_FLORA := preload("res://src/shaders/flora_viento.gdshader")

## prefijo del nodo -> [vaiven en metros, distancia de dibujado (0 = siempre)]
const FLORA := {
	"Cesped_mata": [0.12, 90.0],
	"FLO-01": [0.10, 0.0], "FLO-02": [0.25, 0.0], "FLO-03": [0.06, 160.0],
	"FLO-05": [0.08, 110.0], "FLO-08": [0.05, 110.0], "FLO-09": [0.20, 0.0],
	"FLO-11": [0.04, 140.0], "FLO-13": [0.25, 0.0], "FLO-14": [0.25, 0.0],
	"FLO-16": [0.45, 0.0], "PAN-02": [0.14, 160.0],
}

## prefijo del nodo -> tronco que choca, en metros del modelo: [radio, alto].
## Solo el tronco: la copa, las frondas y las raices finas se atraviesan.
const TRONCOS := {
	"FLO-02": [0.45, 5.0], "FLO-09": [0.18, 3.5], "FLO-13": [0.20, 3.0],
	"FLO-14": [0.36, 5.0], "FLO-16": [0.75, 6.0],
}
const ROCAS := "TER-01"
## el zancudo caido va tumbado sobre su eje X: centro y tamano de la caja
const CAIDO := "FLO-15"
const CAIDO_CENTRO := Vector3(3.6, 0.52, 0.0)
const CAIDO_CAJA := Vector3(6.6, 0.95, 0.90)

var _materiales := {}
var _escala_previa := 1.0


## En `_enter_tree` y no en `_ready`: Atmosfera lee la direccion del Sol en su
## `_ready` para pintar el disco, y tiene que encontrarlo ya girado.
func _enter_tree() -> void:
	_escala_previa = get_viewport().scaling_3d_scale
	get_viewport().scaling_3d_scale = escala_3d
	var mapa := get_node_or_null(ruta_mapa)
	if mapa == null:
		push_warning("[acabado_isla] no encuentro el mapa en %s" % ruta_mapa)
		return
	var mar := 0
	var flora := 0
	for n in mapa.find_children("*", "VisualInstance3D", true, false):
		var nombre := String(n.name)
		if n is DirectionalLight3D:
			_sol(n)
		elif nombre.begins_with("MAR-01") or nombre.begins_with("MAR_lejano"):
			n.visible = false
			mar += 1
		elif n is MeshInstance3D:
			for p in FLORA:
				if nombre.begins_with(p):
					_flora(n, FLORA[p][0], FLORA[p][1])
					flora += 1
					break
	if mar == 0 or flora == 0:
		push_warning("[acabado_isla] mar %d, flora %d: han cambiado los nombres del mapa" % [mar, flora])


func _ready() -> void:
	var mapa := get_node_or_null(ruta_mapa)
	if mapa == null:
		return
	var cuerpo := StaticBody3D.new()
	cuerpo.name = "Choques"
	add_child(cuerpo)
	var puntos := {}                          # malla de roca -> su envolvente convexa
	var n := 0
	for mi: MeshInstance3D in mapa.find_children("*", "MeshInstance3D", true, false):
		var nombre := String(mi.name)
		if nombre.begins_with(ROCAS):
			if not puntos.has(mi.mesh):
				puntos[mi.mesh] = mi.mesh.create_convex_shape(true, true).points
			var roca := ConvexPolygonShape3D.new()
			roca.points = _escalados(puntos[mi.mesh], mi.global_basis.get_scale())
			_choque(cuerpo, mi, roca, Vector3.ZERO)
			n += 1
		elif nombre.begins_with(CAIDO):
			var caja := BoxShape3D.new()
			caja.size = CAIDO_CAJA * mi.global_basis.get_scale()
			_choque(cuerpo, mi, caja, CAIDO_CENTRO)
			n += 1
		else:
			for p in TRONCOS:
				if nombre.begins_with(p):
					var e := mi.global_basis.get_scale()
					var tronco := CylinderShape3D.new()
					tronco.radius = TRONCOS[p][0] * e.x
					tronco.height = TRONCOS[p][1] * e.y
					_choque(cuerpo, mi, tronco, Vector3(0.0, TRONCOS[p][1] * 0.5, 0.0))
					n += 1
					break
	if n == 0:
		push_warning("[acabado_isla] ninguna roca ni tronco: han cambiado los nombres del mapa")


## La escala va DENTRO de la forma: los motores de fisica no admiten formas escaladas.
func _choque(cuerpo: StaticBody3D, mi: MeshInstance3D, forma: Shape3D, centro: Vector3) -> void:
	var c := CollisionShape3D.new()
	c.shape = forma
	cuerpo.add_child(c)
	c.global_transform = Transform3D(mi.global_basis.orthonormalized(), mi.global_transform * centro)


func _escalados(puntos: PackedVector3Array, escala: Vector3) -> PackedVector3Array:
	var r := PackedVector3Array()
	for p in puntos:
		r.append(p * escala)
	return r


## La escala es de la VENTANA, no de esta escena: sin devolverla, el menu y los
## demas mapas heredarian la de la Isla.
func _exit_tree() -> void:
	get_viewport().scaling_3d_scale = _escala_previa


func _sol(sol: DirectionalLight3D) -> void:
	var giro := sol.rotation
	giro.x = -deg_to_rad(sol_elevacion)
	sol.rotation = giro
	sol.light_color = sol_color
	sol.light_energy = sol_energia
	sol.shadow_enabled = true
	sol.directional_shadow_max_distance = sombra_distancia
	sol.directional_shadow_blend_splits = true
	sol.shadow_blur = 0.6
	sol.shadow_normal_bias = 1.5


func _flora(mi: MeshInstance3D, vaiven: float, lejos: float) -> void:
	for s in mi.mesh.get_surface_count():
		var orig := mi.mesh.surface_get_material(s) as BaseMaterial3D
		if orig == null or orig.albedo_texture == null:
			continue
		var clave := [orig, mi.mesh]
		if not _materiales.has(clave):
			var m := ShaderMaterial.new()
			m.shader = SHADER_FLORA
			m.set_shader_parameter("albedo_tex", orig.albedo_texture)
			m.set_shader_parameter("altura", mi.mesh.get_aabb().end.y)
			m.set_shader_parameter("vaiven", vaiven)
			_materiales[clave] = m
		mi.set_surface_override_material(s, _materiales[clave])
	if lejos > 0.0:
		mi.visibility_range_end = lejos
		mi.visibility_range_end_margin = 6.0
