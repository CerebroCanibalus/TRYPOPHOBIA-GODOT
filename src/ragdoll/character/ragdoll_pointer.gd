extends RayCast3D
## EL PUNTERO: un rayo desde el centro de la camara que fija DONDE van a actuar
## las manos del jugador.
##
## El rayo NO agarra nada: solo APUNTA. La interaccion exige CONTACTO de la mano
## (decision del General, 2026-09-10). Este nodo:
##   1. lanza el rayo desde el centro de la camara,
##   2. coloca el `Pointer` (destino 3D que perseguiran las manos) en el impacto,
##   3. actualiza el reticle 2D con el estado.
##
## El alcance es CORTO a proposito: si el brazo no llega, la mano no toca y no
## hay interaccion. Por eso el reticle solo se ilumina con cosas alcanzables.

const ReticleScript = preload("res://src/ragdoll/character/pointer_reticle.gd")

## Distancia maxima del rayo (m). Antes 0.9 y desde el PECHO/PIVOTE: la caja
## tipica delante en el suelo (0.8 m) quedaba FUERA y no se podia agarrar
## (medido 2026-12-30). Ahora 1.3: marca objetivo lo que se puede agarrar con
## la "fuerza" del agarre (el joint trae la caja a la mano, ver
## `RagdollCharacter.AGARRE_ALCANCE`). :v
@export var interact_range := 1.3
## Destino 3D de las manos (invisible por ahora: es DATA, no decoracion).
## Si queda null se busca "Pointer" en la raiz de la escena.
@export var pointer: Node3D
## Reticle 2D. Si queda null se busca "Reticle" en la raiz de la escena.
@export var reticle: Control
## Mascara del rayo: capa 1 (mundo) + capa 3 (props agarrables, bit 4 = 5),
## la MISMA que las areas de agarre. OJO (medido 2026-12-30): en la escena el
## RayCast tenia la mascara 1 por defecto -> NUNCA golpeaba una caja (capa 4)
## y el reticle no la marcaba; el agarre solo podia ir por solape del area. :v
@export_flags_3d_physics var mask_objetivos: int = 1 | 4

var has_target := false
## Cuerpo golpeado por el rayo cuando `has_target` (null si no).
var target_body: Node3D = null

var _initialized := false


func _ready() -> void:
	target_position = Vector3(0.0, 0.0, -interact_range)
	collision_mask = mask_objetivos
	enabled = true
	_resolve_refs()
	_exclude_own_body()
	_initialized = true


## El ragdoll puede estar INSTANCIADO dentro de otra escena, asi que la raiz no
## es "subir hasta el padre null": es el `owner` (la raiz de la escena instanciada).
func _scene_root() -> Node:
	if owner != null:
		return owner
	var node: Node = self
	while node.get_parent() != null:
		node = node.get_parent()
	return node


func _resolve_refs() -> void:
	var root := _scene_root()
	if root == null:
		return
	if pointer == null:
		pointer = root.get_node_or_null("Pointer") as Node3D
	if reticle == null:
		reticle = root.find_child("Reticle", true, false) as Control


## El rayo nace DENTRO del propio personaje: sin excluir sus huesos, el reticle
## marcaria "objetivo" sobre los brazos del jugador todos los frames.
func _exclude_own_body() -> void:
	var root := _scene_root()
	if root == null:
		return
	for b in root.find_children("*", "PhysicalBone3D", true, false):
		add_exception_rid((b as CollisionObject3D).get_rid())


## El pivote de la camara = la CABEZA del personaje. El alcance del brazo se
## mide desde AQUI, no desde la camara. :v
func _pivote() -> Node3D:
	var root := _scene_root()
	if root == null:
		return null
	var p: Variant = root.get("camera_pivot")
	if p is Node3D:
		return p as Node3D
	return null


func _physics_process(_delta: float) -> void:
	if not _initialized:
		return
	# El rayo nace en la camara pero tiene que LLEGAR hasta `interact_range`
	# del PERSONAJE: en 3a persona la camara esta ~3,6 m DETRAS y un rayo de
	# 0,9 m no pasaba del personaje -> el destino caia a su ESPALDA y, al
	# pulsar (que es cuando el brazo apunta al puntero), las manos iban hacia
	# atras (medido 2026-12-30). :v
	var centro := global_position
	var piv := _pivote()
	if piv != null:
		centro = piv.global_position
	var largo := centro.distance_to(global_position) + interact_range
	target_position = Vector3(0.0, 0.0, -largo)
	var dir := -global_transform.basis.z.normalized()
	# Punto por defecto: sobre la linea de mira, a `interact_range` del personaje.
	var point := global_position + dir * ((centro - global_position).dot(dir) + interact_range)
	has_target = false
	target_body = null
	if is_colliding() and get_collider() is PhysicsBody3D:
		var p := get_collision_point()
		var rel := p - centro
		# Vale solo lo que esta DELANTE y al alcance del brazo desde el personaje.
		if rel.dot(dir) >= 0.0 and rel.length() <= interact_range + 0.001:
			point = p
			has_target = true
			target_body = get_collider() as Node3D

	if pointer != null:
		pointer.global_position = point
	# El IK de brazos vive en el ragdoll. Duck typing (has_method) para no acoplar
	# los scripts: el puntero solo avisa donde esta el objetivo.
	var root := _scene_root()
	if root != null and root.has_method("update_hand_targets"):
		root.update_hand_targets(point, has_target, target_body)
	if reticle != null:
		# Object.set() en vez de `reticle.state = ...`: el export esta tipado
		# como Control y el analizador no conoce la propiedad `state`.
		reticle.set("state", ReticleScript.State.TARGET if has_target else ReticleScript.State.IDLE)
