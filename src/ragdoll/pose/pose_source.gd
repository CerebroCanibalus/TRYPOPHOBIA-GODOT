extends Node
class_name PoseSource
## CONTRATO de una fuente de pose para `RagdollCharacter`.
##
## El personaje le escribe un `PoseIntent` una vez por tick de fisica y lee
## la pose resultante. La UNICA implementacion es `PoseSourceProcedural`
## (P3: el antiguo sistema de clips se retiro del todo). La clase base queda
## como contrato y para los dobles de test.
## Ver `docs/ragdoll/animacion_procedural.md`. :v

## Rig del personaje (nombres de huesos, cadenas IK...).
var rig: RagdollRig
## Esqueleto ANIMADO: aqui se escribe la pose.
var animated_skel: Skeleton3D
## Raiz del personaje.
var root_node: Node = null


## Monta la fuente sobre el esqueleto animado. :v
func setup(_rig: RagdollRig, _animated_skel: Skeleton3D, _root_node: Node) -> void:
	push_error("[PoseSource] setup() sin implementar")


## Escribe la pose de este tick (en espacio del esqueleto animado). :v
func update(_delta: float, _intent: PoseIntent) -> void:
	pass


## Pose global (relativa al esqueleto) de un hueso. :v
func pose_of(_bone_id: int) -> Transform3D:
	return Transform3D.IDENTITY


## ¿La pose ya es valida? (antes de esto el esqueleto esta en reposo) :v
func is_ready() -> bool:
	return false


## ¿El pie `bone_id` esta en APOYO en este tick? Lo usa `_seguir_logic`
## para anclar el pie al suelo. :v
func stance_of(_bone_id: int) -> bool:
	return false
