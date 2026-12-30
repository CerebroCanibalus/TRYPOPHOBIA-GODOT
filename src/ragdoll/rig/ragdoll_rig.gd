extends Resource
class_name RagdollRig
## Configuracion completa de UN rig de ragdoll (un modelo + como se
## convierte en personaje).
##
## TODO lo que el runtime consulta vive aqui: nombres de huesos, masas,
## limites de articulacion, clips y cadenas de IK. El codigo NO debe
## hardcodear NINGUN nombre de hueso: asi, poner un modelo nuevo en el
## sistema es escribir este Resource y nada mas.
##
## Generar este Resource a mano es tedioso: para eso esta `RigForge`, que
## lo construye solo a partir del modelo (mide la jerarquia, deduce los
## colliders, las masas por carga y avisa de los huesos "puente" que
## faltan para que la cadena de articulaciones este completa).

## ---- MODELO -------------------------------------------------------------

## Ruta del modelo (.glb) que se instancia en la escena.
@export_file("*.glb") var model_path := ""

## Ruta del Skeleton3D DENTRO del modelo. El Shiba lo tiene en
## "metarig/Skeleton3D" y la coneja en "Armature/Skeleton3D".
@export var skeleton_path_in_model := ""

## -----------------------------------------------------------------------
## ---- HUESOS CLAVE -------------------------------------------------------
## -----------------------------------------------------------------------

## Hueso fisico que recibe la velocidad del cuerpo (la "capsula" del
## personaje). El script mueve este hueso para caminar; los demas lo siguen
## por el PD contra el Animated.
@export var body_bone_name: StringName = &"Body"

## Hueso al que se ancla la camara (su origen marca la posicion de la
## cabeza; el script suaviza hacia alla con `head_distance`).
@export var head_bone_name: StringName = &"Head"

## Hueso fisico al que se ancla el `LGrabArea` / `RGrabArea`. Por diseno
## historico es el ANTEBRAZO (no la mano: las falanges no son
## PhysicalBone3D).
@export var grab_bone_left_name: StringName = &"LArm2"
@export var grab_bone_right_name: StringName = &"RArm2"

## ShapeCast3D que chequea si el pie izquierdo toca el suelo.
@export var on_floor_left_bone_name: StringName = &"LLeg2"
@export var on_floor_right_bone_name: StringName = &"RLeg2"

## -----------------------------------------------------------------------
## ---- CADENAS IK ---------------------------------------------------------
## -----------------------------------------------------------------------

## Cadenas IK de los brazos (raiz -> medio -> extremo). Se usan para medir el
## alcance real del brazo y para el estiron de agarre.
@export var ik_arm_left := {"root": &"LArm1", "mid": &"LArm2", "end": &"LArm2.001"}
@export var ik_arm_right := {"root": &"RArm1", "mid": &"RArm2", "end": &"RArm2.001"}

## Cadenas IK de las PIERNAS (cadera -> rodilla -> tobillo). Las usa el
## `ResolverIK` para resolver la pata contra `IK_Foot`/`IK_Knee`. :v
@export var ik_leg_left := {"root": &"thigh.L", "mid": &"shin.L", "end": &"foot.L"}
@export var ik_leg_right := {"root": &"thigh.R", "mid": &"shin.R", "end": &"foot.R"}

## Huesos IK del MODELO (objetivos y polos del solver). Mapeo canonico ->
## nombre real: `foot_l`, `foot_r`, `knee_l`, `knee_r`, `hand_l`, `hand_r`,
## `elbow_l`, `elbow_r` (+ `look` opcional). Son huesos auxiliares, NO
## deformantes y SIN `PhysicalBone3D`. Ver `docs/ragdoll/ik_en_modelos.md`. :v
@export var ik_bones: Dictionary = {}

## Los 8 slots IK obligatorios (ver `docs/ragdoll/ik_en_modelos.md`). :v
const IK_REQUERIDOS := [
	"foot_l", "foot_r", "knee_l", "knee_r",
	"hand_l", "hand_r", "elbow_l", "elbow_r"]

## -----------------------------------------------------------------------
## ---- FILTROS POR NOMBRE (fallback cuando el hueso no tiene grupo) ------
## -----------------------------------------------------------------------

## El script detecta "este hueso es brazo" mirando si su nombre contiene
## `arm_name_token` Y NO contiene `leg_name_token`.
@export var arm_name_token: String = "Arm"
@export var leg_name_token: String = "Leg"
## Token EXTRA que tambien marca un hueso como brazo (el Shiba tiene
## "hand.L", que NO contiene "arm").
@export var arm_name_token_extra: String = ""

## `lean_share_body` se aplica a huesos cuyo nombre TERMINA en este string.
@export var lean_body_suffix: String = "Body"
@export var lean_head_suffix: String = "Head"
## Token que marca un PIE (para el "foot lock"): un pie apoyado no se sirve
## contra el clip, se queda donde esta. `"foot"` cubre `foot.L` / `foot.R`.
@export var foot_name_token: String = "foot"

## -----------------------------------------------------------------------
## ---- CLIPS --------------------------------------------------------------
## -----------------------------------------------------------------------
## Estos nombres DEBEN existir como clips en la `AnimationLibrary`.

## Clip de reposo (el que se reproduce cuando no se camina).
@export var clip_idle: StringName = &"idle"
## Clip de paseo (se mezcla con el de reposo segun la velocidad).
@export var clip_walk: StringName = &"Walk"
## Los tres clips de la BlendSpace de direccion (por pitch de camara).
@export var clip_grab_lower: StringName = &"grab_lower"
@export var clip_grab_middle: StringName = &"grab_middle"
@export var clip_grab_upper: StringName = &"grab_upper"
## Clip futuro: dedos cerrandose para "sostener".
@export var clip_grab_hold: StringName = &""

## -----------------------------------------------------------------------
## ---- MIRADA DE CABEZA ---------------------------------------------------
## -----------------------------------------------------------------------

## Huesos que participan en el giro de cabeza, de la BASE a la PUNTA.
## Cada uno recibe la fraccion del giro indicada en `head_look_weights`.
## El peso se ACUMULA hacia la punta: el ultimo de la lista recibe el
## 100% del giro y los anteriores la parte que les toca (asi el cuello
## gira un poco y la cabeza el resto, como una persona de verdad).
## La ZANCADA del ciclo de paseo (metros por ciclo): lo que avanza el pie
## en el aire, de la despegue al contacto.
##
## Y la DURACION del ciclo (segundos). Con los dos, la VELOCIDAD NATURAL del
## clip es `walk_stride / walk_cycle` (m/s): es el ritmo al que el pie se
## mueve si el clip va a su ritmo natural.
##
## OJO (medido 2026-11-04): el TimeScale del AnimationTree NO se puede
## calcular con `velocidad / zancada` (eso son m/s por m, no tiene
## unidades de tiempo): hay que dividir por la velocidad NATURAL del clip,
## `zancada / duracion`. Con la formula erronea el ciclo iba a 3,4x de su
## ritmo (por eso los pies patinaban 3,5 m por ciclo).
@export var walk_stride := 0.72
@export var walk_cycle := 0.24

@export var head_look_bones: PackedStringArray = PackedStringArray(["Head"])
## Peso POR HUESO (fraccion del giro total). Se normalizan para que sumen 1.
@export var head_look_weights: PackedFloat32Array = PackedFloat32Array([1.0])

## -----------------------------------------------------------------------
## ---- HUESOS FISICOS -----------------------------------------------------
## -----------------------------------------------------------------------
## La lista TIENE que ser una CADENA COMPLETA: el joint de un
## `PhysicalBone3D` se crea contra el cuerpo del PADRE del hueso, asi que
## si el padre no tiene cuerpo, el joint no se crea y el hueso queda
## suelto (no tira de sus hijos). `RigForge` detecta los huecos.
@export var physical_bones: Array[RagdollBone] = []

## -----------------------------------------------------------------------
## ---- COLLIDERS DE REFERENCIA (para los rigs que no declaran huesos) -----
## -----------------------------------------------------------------------
## Tamnos de las capsulas de los cuerpos. Se dejan por compatibilidad con
## los rigs antiguos, que no declaran `physical_bones`.

@export var body_shape := {"size": Vector3(1.165, 1.2, 0.68)}
@export var arm_capsule := {"radius": 0.174, "height": 0.378}
@export var forearm_capsule := {"radius": 0.136, "height": 0.759742}
@export var thigh_capsule := {"radius": 0.202, "height": 0.484}
@export var calf_capsule := {"radius": 0.148, "height": 0.533628}
@export var head_capsule := {"radius": 0.489, "height": 1.168}
@export var grab_sphere := {"radius": 0.18}

## -----------------------------------------------------------------------
## ---- MASAS DE REFERENCIA (por grupo) ------------------------------------
## -----------------------------------------------------------------------
## Se usan cuando el rig NO declara `physical_bones` (rigs antiguos).

@export var mass_body: float = 10.0
@export var mass_head: float = 2.0
@export var mass_arm_root: float = 0.5
@export var mass_arm_mid: float = 0.5
@export var mass_arm_end: float = 0.5
@export var mass_leg_root: float = 2.0
@export var mass_leg_mid: float = 1.0


## Devuelve el `RagdollBone` de un hueso, o null.
func bone(nombre: StringName) -> RagdollBone:
	for b in physical_bones:
		if b.bone_name == nombre:
			return b
	return null


## Nombres de todos los huesos con cuerpo, en orden de la tabla.
func bone_names() -> PackedStringArray:
	var out := PackedStringArray()
	for b in physical_bones:
		out.append(String(b.bone_name))
	return out


## Devuelve el grupo del hueso ("column" / "arm" / "leg" / "") o, si no lo
## declara, lo deduce por los tokens de nombre.
func group_of(bone_name: StringName) -> String:
	var b := bone(bone_name)
	if b != null and b.group != "":
		return b.group
	var n := String(bone_name)
	if arm_name_token != "" and (n.contains(arm_name_token) \
			or (arm_name_token_extra != "" and n.contains(arm_name_token_extra))):
		if leg_name_token == "" or not n.contains(leg_name_token):
			return "arm"
	if leg_name_token != "" and n.contains(leg_name_token):
		return "leg"
	return ""


## ¿Este hueso es un PIE? Se usa para el "foot lock": un pie apoyado no se
## sirve contra el clip, se queda donde esta (ver `_calcular_objetivos`). :v
func is_foot(bone_name: StringName) -> bool:
	return foot_name_token != "" and String(bone_name).contains(foot_name_token)


## Nombre REAL del hueso IK del slot canonico (`foot_l`, `knee_r`...).
## Devuelve `&""` si el rig no lo declara. :v
func ik_bone(clave: String) -> StringName:
	var v: Variant = ik_bones.get(clave, null)
	if v == null:
		return &""
	return StringName(v)


## ¿El rig trae los 8 huesos IK obligatorios declarados? :v
func tiene_ik() -> bool:
	for k in IK_REQUERIDOS:
		if ik_bone(String(k)) == &"":
			return false
	return true


## Cuantos de los 8 huesos IK obligatorios declara el rig (para informes). :v
func ik_declarados() -> int:
	var n := 0
	for k in IK_REQUERIDOS:
		if ik_bone(String(k)) != &"":
			n += 1
	return n
