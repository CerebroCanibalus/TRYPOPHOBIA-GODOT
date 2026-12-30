extends Node
class_name PoseSource
## CONTRATO de una fuente de pose para `RagdollCharacter`.
##
## Sustituye a `AnimationDriver`: el personaje le escribe un `PoseIntent`
## una vez por tick de fisica y lee la pose resultante. Hay dos
## implementaciones:
##   * `PoseSourceClips`       — envuelve el `AnimationDriver` (clips)      [P0]
##   * `PoseSourceProcedural`  — genera la pose por codigo (sin clips)      [P1]
## Ver `docs/ragdoll/animacion_procedural.md` §3.2. :v

## Rig del personaje (nombres de huesos, cadenas IK...).
var rig: RagdollRig
## Esqueleto ANIMADO: aqui se escribe la pose.
var animated_skel: Skeleton3D
## Raiz del personaje (la de los esqueletos, para root_node de los mixers).
var root_node: Node = null
## Opcional: nodos de clip (solo los usa `PoseSourceClips`).
var player: AnimationPlayer = null
var tree: AnimationTree = null


## Monta la fuente sobre el esqueleto animado. :v
func setup(_rig: RagdollRig, _animated_skel: Skeleton3D, _root_node: Node) -> void:
	push_error("[PoseSource] setup() sin implementar")


## Escribe la pose de este tick (en espacio del esqueleto animado). :v
func update(_delta: float, _intent: PoseIntent) -> void:
	pass


## Pose global (relativa al esqueleto) de un hueso. Mismo contrato que
## `AnimationDriver.pose_of`. :v
func pose_of(_bone_id: int) -> Transform3D:
	return Transform3D.IDENTITY


## ¿La pose ya es valida? (antes de esto el esqueleto esta en reposo) :v
func is_ready() -> bool:
	return false


## ¿El pie `bone_id` esta en APOYO en este tick? Lo usa `_seguir_logic`
## para anclar el pie al suelo (antes se inferia de la altura del clip). :v
func stance_of(_bone_id: int) -> bool:
	return false


## El personaje avisa de la altura (Y, mundo) del objetivo de un hueso en este
## tick (era `_alturas_objetivo`). `PoseSourceClips` la usa para inferir el
## apoyo del pie igual que antes; el procedural la ignora. :v
func observar_altura(_bone_id: int, _altura: float) -> void:
	pass


## Ruta del esqueleto animado DESDE la raiz del personaje (la necesitan las
## pistas del AnimationTree). :v
func ruta_del_esqueleto_animado() -> String:
	if animated_skel == null or root_node == null:
		return ""
	var partes: Array[String] = []
	var n: Node = animated_skel
	while n != null and n != root_node:
		partes.push_front(String(n.name))
		n = n.get_parent()
	return "/".join(partes)
