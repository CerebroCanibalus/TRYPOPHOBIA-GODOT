extends PoseSource
class_name PoseSourceClips
## FUENTE DE POSE CON CLIPS (fase P0): envuelve el `AnimationDriver`.
##
## Valida el contrato `PoseSource` sin cambiar la conducta: hace lo MISMO
## que hacia el personaje cuando hablaba con el driver:
##   * `update()`  -> `driver.set_walking(intent.caminando, intent.velocidad_deseada)`
##                    y `driver.set_direction(intent.pitch_norm)`.
##   * `pose_of()` -> `driver.pose_of(id)`.
##   * `is_ready()`-> `driver.animation_started()`.
##   * `stance_of()` -> el apoyo se INFIERE de la altura del pie en el clip
##                    (mismo rango deslizante que tenia `_pie_en_apoyo_por_clip`).
## :v

var driver: AnimationDriver

## Rango deslizante de la altura del pie (min/max) por hueso. :v
var _h_min := {}
var _h_max := {}
## Ultima altura objetivo (Y mundo) que aviso el personaje, por hueso.
var _alturas := {}


## Monta el driver con los clips del personaje. :v
func setup(p_rig: RagdollRig, p_animated_skel: Skeleton3D, p_root_node: Node) -> void:
	rig = p_rig
	animated_skel = p_animated_skel
	root_node = p_root_node
	driver = AnimationDriver.new()
	driver.name = "AnimationDriver"
	add_child(driver)
	driver.setup(rig, player, tree, animated_skel, ruta_del_esqueleto_animado(), root_node)


func update(_delta: float, intent: PoseIntent) -> void:
	if driver == null or intent == null:
		return
	driver.set_walking(intent.caminando, intent.velocidad_deseada)
	driver.set_direction(intent.pitch_norm)


func pose_of(bone_id: int) -> Transform3D:
	if driver == null:
		return Transform3D.IDENTITY
	return driver.pose_of(bone_id)


func is_ready() -> bool:
	return driver != null and driver.animation_started()


func observar_altura(bone_id: int, altura: float) -> void:
	_alturas[bone_id] = altura


## Inferencia de apoyo por la ALTURA del pie en el clip (rango deslizante):
## es exactamente la logica que tenia `_pie_en_apoyo_por_clip` en el personaje.
## Se usa el clip y no el suelo: un pie clavado por la traslacion toca el
## suelo siempre, asi que el suelo no informa de la fase. :v
func stance_of(bone_id: int) -> bool:
	if not _alturas.has(bone_id):
		return false
	var h := float(_alturas[bone_id])
	var mn := float(_h_min.get(bone_id, h))
	var mx := float(_h_max.get(bone_id, h))
	# El minimo baja rapido y sube lento; el maximo al reves. Asi el rango se
	# adapta solo al clip (no hay que conocer su amplitud).
	mn = minf(h, lerpf(mn, h, 0.02))
	mx = maxf(mx, lerpf(mx, h, 0.02))
	_h_min[bone_id] = mn
	_h_max[bone_id] = mx
	var rango := maxf(mx - mn, 0.02)
	return (h - mn) < 0.35 * rango
