extends Node3D
class_name RagdollCharacter
## PERSONAJE RAGDOLL: la raiz que COMPONE los componentes de la libreria
## (`src/ragdoll/`) y a la vez lo que es de este personaje concreto: el
## input, el movimiento y el agarre.
##
## La idea de la libreria es que todo lo que es "sistema" (el esqueleto
## fisico, el motor, la animacion, la mirada, el IK, el recorte de 1a
## persona y el balance) viva en componentes que se pueden reusar con
## CUALQUIER rig. Aqui solo queda lo que es del juego.
##
## Montar un personaje nuevo = un `RagdollRig` (que genera el `RigForge`)
## + esta escena. Nada de tocar codigo.

## La salud llega a 0 â†’ la muerte es local y cosmetica (decision D16 de la
## guia de red): se suelta el ragdoll y se emite `murio()`. AÃºn no hay
## fuentes de dano en el juego; es el gancho para cuando existan.
signal murio

## === NODOS DE LA ESCENA =================================================

@export var rig_config: RagdollRig
@export var camera_pivot: Node3D
@export var physical_skel: Skeleton3D
@export var animated_skel: Skeleton3D
@export var hand_target_l: Node3D
@export var hand_target_r: Node3D
@export var jump_timer: Timer

## === COMPONENTES (se crean en runtime) ==================================
##
## Se crean aqui y no en la escena para que CUALQUIER escena que tenga el
## script funcione: la libreria se monta sola.

var skeleton: RagdollSkeleton       ## Cuerpos fisicos y simulator.
var motor: RagdollMotor             ## El servo que lleva los cuerpos a la pose.
var mirror: PoseMirror              ## Copia las poses de la fisica al mesh.
var pose_source: PoseSource         ## Fuente de pose (clips o procedural).
var intent := PoseIntent.new()      ## Estado del tick que consume la fuente.
var head_look: HeadLook             ## La cabeza que sigue a la camara.
var fp_clip: FpClip                 ## El recorte de 1a persona.
##
## NO hay componente de IK de brazos (`TwoBoneIK3D`): MEDIDO (2026-11-04) que
## el modificador de Godot NO escribe la pose en este esqueleto (con la
## influencia a 1,0 la mano del esqueleto animado se queda en la pose del
## clip: y=0,839 colgando). El estiron del brazo lo hace el SERVO, sobre el
## objetivo (`_estirar_brazo_agarrado`), que es lo que de verdad mueve al
## personaje. Y NO hay controlador de balance: el servo con objetivo absoluto
## ya mantiene al personaje de pie, y el balance le devolvia a la pelvis el par
## de todos los hijos (medido: la pelvis giraba a 40 rad/s y se volcaba).

## === ESTADISTICAS (Yuki Romero: Velocidad Baja Â· Stamina 50 Â· Salud 300)
## Los valores viven en `stats_shiba.tres`; la escena la asigna.
@export var stats: CharacterStats

var current_stamina := 0.0
var health := 0.0
var is_sprinting := false

## === MOVIMIENTO ========================================================
## Autoridad de movimiento: un `CharacterBody3D` HERMANO del ragdoll (no
## cambia la jerarquia). El ragdoll (visual) lo sigue; el suelo, las
## paredes y las escaleras los resuelve `move_and_slide`.
## SALTO (2026-12-30, re-medido 2 veces): trayectoria ABSOLUTA por teleport:
##   pelvis(t) = `_salto_y` + JUMP_SPEED*t - 0.5*JUMP_G*t^2
## `_salto_y` es el `objetivo_y` del tick de despegue. Antes se integraba con
## `d.y = v*delta` y la fisica le restaba su gravedad: el apex dependia del
## estado al despegar (caminando la pelvis va 8-20 cm baja y con v_y ~-2 ->
## saltaba 0.35-0.55 m en vez de ~1). Con la trayectoria absoluta el teleport
## fija la pelvis cada tick y da igual la fisica. El aterrizaje se detecta
## por la ALTURA de la pelvis contra el objetivo (no por `is_on_floor`: la
## capsula `Logic` no salta). Apex ~1.1 m, ~0.9 s de vuelo.
const JUMP_SPEED := 5.0
## Gravedad del SALTO (m/s2) = la del salto + la del mundo que el motor aplica
## igualmente (la trayectoria absoluta ya la compensa).
const GRAVEDAD_SALTO := 1.4
## Gravedad del mundo (m/s2) que el motor aplica igualmente (documental).
const GRAVEDAD_MUNDO := 9.8
## Gravedad EFECTIVA de la parabola del salto (m/s2).
const JUMP_G := GRAVEDAD_SALTO + GRAVEDAD_MUNDO
## Cuanto baja la pelvis al AMPLIAR el aterrizaje (m) y su tiempo caracteristico
## de recuperacion (s). Se suma a la bajada del objetivo y a `caida_pelvis`.
const ATERRIZAJE_BAJADA := 0.16
const ATERRIZAJE_TAU := 0.10
## Pitch (grados) que lleva el lean al maximo. Mirar 30 grados abajo ya
## inclina del todo: mas seria incÃ³modo en 1a persona.
const LEAN_PITCH_REFERENCIA := 25.0
## Altura de la capsula sobre el suelo que pisa (evita penetrar el `Floor`).
const ALTURA_SOBRE_SUELO := 0.05
## Cuanto baja la pelvis al agacharse (m). La pose sube los pies lo mismo
## (asi la rodilla dobla sin pelear con el ancla). Se baja por SEPARADO del
## `Logic` (la capsula no se hunde en el suelo) y suavizado (`AGACHAR_TAU`).
## MEDIDO (2026-12-30): 0.16 daba 0.21 m de descenso ("apenas se agacha");
## ahora 0.38 = agachado de verdad (la pelvis baja ~0.42 m y el torso se
## inclina 30 grados). :v
const ALTURA_AGACHADO := 0.38
## Tiempo caracteristico del agachado / levantarse (s).
const AGACHAR_TAU := 0.09
## Multiplicador de velocidad andando agachado.
const AGACHAR_VELOCIDAD := 0.55
## Cuanto BAJA la pelvis al caminar / sprintar (m). La pierna tiene que
## alcanzar el paso largo: con paso de 0.63 m (PASO_FACTOR 0.80) la cadera
## necesita ir a ~0.69 m (con 0.075 la pelvis quedaba a 0.75 y el alcance
## horizontal era 0.33 < 0.377; medido 2026-12-30). La pose lo compensa
## subiendo los pies con `intent.caida_pelvis`. :v
## 2026-12-30 (velocidades nuevas): andar 1.8 m/s -> paso 0.72 y media
## zancada 0.37 m -> 0.10 de bajada (ratio de pierna 0.99); correr 4.0 ->
## paso 1.20 y media zancada 0.44 m -> 0.14 de bajada (ratio 0.99). Con
## 0.14/0.20 la pelvis bajaba 0.16-0.30 m y la rodilla iba doblada como en
## cuclillas (visto en foto); sin la bajada el `ResolverIK` recorta el
## objetivo del pie a mitad de zancada. :v
const BAJADA_MARCHA := 0.10
const BAJADA_SPRINT := 0.14
## Rapidez del suavizado de la bajada de marcha (1/s).
const BAJADA_MARCHA_TAU := 8.0
## Decaimiento de la fuerza del golpe recibido (1/s).
const GOLPE_DECAIMIENTO := 2.5
## Distancia a la que se sondea el suelo por delante (radio de la capsula +
## margen): es el STEP ASSIST.
const STEP_SONDA := 0.32
## Peldano maximo que sube la capsula y que el ragdoll puede acompanar.
const MAX_PASO := 0.45
## Desnivel minimo para que el ragdoll se deje subir (evita micro-tirones).
const ALTURA_ESCALON_MIN := 0.12
## Error minimo para bajar la pelvis suave (m). Antes era `ALTURA_ESCALON_MIN`
## (0.12) y con la bajada de marcha (0.075) no llegaba a reaccionar.
const UMBRAL_BAJADA := 0.01
## Rapidez con la que la capsula BAJA un desnivel (1/s).
const BAJADA_TAU := 14.0
## La amortiguacion horizontal del empuje (la de la referencia: 0,9).
const AMORTIGUACION := 0.9
## Escala de velocidad horizontal dentro del agua.
const NADO_ESCALA := 0.5
## Empuje vertical de nado en m/s2.
const NADO_EMPUJE := 12.0
## Impulso UNICO de salida del agua (m/s hacia arriba).
const SALIDA_AGUA := 8.0
## === AGARRE =============================================================
## (2026-12-30) LA MANO TIRA DEL OBJETO CON UN MUELLE; sin teleport y sin
## PinJoint. Antes `_acercar_caja` TELETRANSPORTABA la caja a la pinza al
## pulsar ("se teletransportan de golpe a mis manos") y un `PinJoint3D` al
## `forearm.L` la colgaba: con el antebrazo a 0.8 kg y la caja a 8 kg el joint
## NO podia levantarla ("apenas los puedo levantar"). Ahora al agarrar se
## guarda el punto de la CAJA mas cercano a la palma y su orientacion relativa
## a la mano; cada tick un muelle amortiguado lleva ese punto a la palma con
## `apply_force` EN EL PUNTO (asi la caja gira al tirar de una esquina) +
## gravedad compensada, y un PD lleva la caja a la orientacion de la mano.
## La fuerza escala con la masa (`F = m*a`) -> da igual que pese 2 o 20 kg y
## la mano no recibe reaccion: solo tira. :v
## Radio (m) de la esfera de rastreo alrededor de la mano al pulsar: agarra
## lo que TOCA la mano aunque el area de la escena (r 0.11) no lo pille.
const GRAB_RADIO_MANO := 0.24
## Alcance maximo (m, desde el PECHO) para agarrar el objetivo del PUNTERO
## aunque la mano no llegue: el muelle lo trae hasta la mano ("jale").
## El puntero ya corta a `interact_range` (1.3) desde la CABEZA, que esta
## ~0.4 m por encima del pecho -> 1.45 deja pasar todo lo que el puntero marca.
const AGARRE_ALCANCE := 1.45
## Velocidad (m/s) con la que sale lo agarrado al SOLTAR (lanzar hacia la
## camara). Antes solo se soltaba: no se podia lanzar. :v
const THROW_SPEED := 7.5
## Frecuencia natural (rad/s, al cuadrado) del muelle que lleva el punto
## agarrado a la palma: k=64 -> w=8 rad/s, el objeto llega a la mano en
## ~0.25 s y la sigue sin retraso visible en regimen.
const AGARRE_K := 64.0
## Amortiguacion del muelle (1/s): ~critica (2*zeta*w con zeta 0.94).
const AGARRE_C := 15.0
## Tope de aceleracion del muelle (m/s2): sin el, agarrar a 1.4 m da 90 m/s2
## y la caja sale volando hacia la mano.
const AGARRE_ACEL_MAX := 250.0
## PD de ORIENTACION (multiplicado por la masa, igual que la fuerza): la caja
## gira con la mano (rigidez 1/s2, amortiguacion 1/s).
const AGARRE_ROT_K := 18.0
const AGARRE_ROT_C := 6.0
## Punto de la PALMA (m a lo largo del hueso `hand.*`, hacia los dedos). :v
const AGARRE_PALMA := 0.07
## El cuerpo sigue a la camara (como el script ORIGINAL y la
## referencia) o mira hacia donde camina.
##
## Con true (original): `animated_skel.rotation.y = camera_pivot.rotation.y`.
## OJO: el modelo mira a +Z y la camara a -Z, pero el nodo Animated lleva
## un giro de 180 grados en Y, asi que con esta linea el modelo mira
## EXACTAMENTE donde mira la camara (medido: dot(frente, cam_fwd) = 1.000).
@export var body_follows_camera := true
## Velocidad de giro del cuerpo (rad/s).
@export var body_turn_speed := 7.0

## === MOTOR ===
##
## La ley, la rigidez, el amortiguamiento y los topes los gobierna el
## `RagdollMotor` (una sola fuente). El personaje NO los sobreescribe: si
## hay que afinarlos, se tocan en el motor.

## === MIRADA DE CABEZA ===================================================
@export var head_look_enabled := true
@export var head_yaw_max_degrees := 55.0
@export var head_pitch_max_degrees := 30.0
@export var head_look_smoothing := 0.12

## === LEAN DEL TORSO ====================================================
## (2026-12-30) EL LEAN VIVE EN LA POSE: `pose_source_procedural` lo mete en
## la inclinacion del pecho (`TORSO_LEAN_MIRAR` con `intent.pitch_norm`).
## Aqui habia un `_aplicar_lean` de 2 grados sobre pelvis y cabeza que era
## invisible (medido) y ademas no movia el torso. Se elimino. :v

## === IK DE BRAZOS ======================================================
## NO hay componente de IK (`TwoBoneIK3D`): MEDIDO (2026-11-04) que el
## modificador de Godot NO escribe la pose en este esqueleto (con la
## influencia a 1,0 la mano del esqueleto animado se queda en la pose del
## clip: y=0,839 colgando). El estiron lo hace el SERVO, sobre el objetivo
## (`_estirar_brazo_agarrado`).
@export var ik_enabled := true

## === RECORTE DE 1a PERSONA ============================================
@export var fp_clip_radius := 0.20
@export var fp_clip_meshes := PackedStringArray()

## === ESTADO ===========================================================
var ragdoll_mode := false
var walking := false
var is_on_floor := false
var can_jump := true
var active_arm_left := false
## El ULTIMO punto que dio el puntero (y cuando): si nadie lo
## actualiza, el IK usa el punto por defecto de la camara.
var _puntero_punto := Vector3.ZERO
var _puntero_momento := -999.0
var active_arm_right := false
var grabbing_arm_left := false
var grabbing_arm_right := false
var grabbed_object: Node3D = null

var agua: WaterBody = null
## La AUTORIDAD de movimiento (CharacterBody3D). Es un nodo HERMANO del
## ragdoll: no cambia la jerarquia de la escena.
var logic: CharacterBody3D = null
## Diferencia pelvica entre la pelvis fisica y la capsula (`Logic`) cuando el
## ragdoll esta de pie. Se calibra sola en el primer apoyo: asi el teleport
## vertical sirve para cualquier rig.
var _offset_pelvis := 0.75
## Punto del mundo donde piso cada pie (`bone_id -> Vector3`). Mientras dura
## la fase de apoyo el pie se re-ancla ahi cada tick.
var _ancla_pie := {}
## Objetivos del tick (pose del clip en mundo), para el pie en vuelo.
var _objetivos_actuales := {}
## Indice del hueso de la pelvis (para trasladar el clip al cuerpo).
var _id_pelvis := -1
## Bajada de marcha suavizada que se resta al objetivo de altura de la pelvis.
var _bajada_marcha := 0.0
## `_offset_pelvis` se calibra UNA vez en el primer apoyo y se CONGELA.
## OJO (medido 2026-12-30): recalibrarlo cada tick era una realimentacion:
## si la pelvis cedia (rodillas dobladas) `p.y - logic.y` bajaba -> el offset
## bajaba -> el objetivo bajaba -> la pelvis se hundia hasta el suelo
## (medido: pelvis a 0.22 m caminando con PASO_FACTOR 0.80).
var _offset_listo := false
## Tope de desplazamiento del pie por tick (m). 0.05 a 60 Hz son 3 m/s.
## Ese valor era justo el limite con el andar viejo (1.1 m/s: el pie en vuelo
## recupera a v/(1-duty) = 2.75 m/s). Con 1.8/4.0 m/s el pie tiene que avanzar
## 3.5 / 6.3 m/s (0.058 / 0.105 m por tick): el tope se ESCALA con la velocidad
## (`PIE_VUELO_FACTOR` x v x dt) y este queda como minimo. :v
const PIE_VUELO_MAX := 0.05
const PIE_VUELO_FACTOR := 3.0
## === MICRO-RED MORFOLOGICA (P4) ========================================
## 6 multiplicadores (clampados 0.6..1.5; 1.0 = los defaults del Shiba) que
## predice `MicroRedMorfologica` desde el descriptor del cuerpo. Los 4
## primeros son los parametros de la LOCOMOCION que viven en METROS (no
## escalan con el cuerpo) y los aplica este script; los 2 ultimos son de la
## pose y se reenvian a `pose_source.aplicar_escalas`.
## Orden: [0 bajada, 1 agachado, 2 sonda, 3 paso_max, 4 paso, 5 duty]. :v
const ESCALA_MIN := 0.6
const ESCALA_MAX := 1.5
var escalas_morfo := PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0, 1.0])
## Velocidad vertical del salto (m/s). Distinto de 0 = EN EL AIRE (lo leen
## `en_aire`, `en_salto`, el agua y la pose).
var _salto_v := 0.0
## Tiempo en el aire desde el despegue (s): parametriza la parabola.
var _salto_t := 0.0
## Velocidad vertical REAL del salto (m/s) = `JUMP_SPEED - JUMP_G * t`.
## Es la que usan la pose (subir/caer) y el ATERRIZAJE.
var _salto_vz := 0.0
## Altura de la pelvis (mundo) de la que cuelga la parabola: el `objetivo_y`
## del tick de despegue. Fija = el salto no depende del estado de la fisica. :v
var _salto_y := 0.0
## El salto se acaba de disparar: hay que capturar `_salto_y` en `_seguir_logic`.
var _salto_nuevo := false
var oxigeno: Oxygen = null
var _cabeza_fisica: Node3D = null
var _salto_evento := false
## El boton de salto estaba apretado el tick anterior (edge: un pulso = un salto).
var _jump_apretado := false
## Bajada de pelvis por AGACHARSE suavizada (m).
var _agachar_bajada := 0.0
## Amortiguacion de aterrizaje 0..1 (decae con `ATERRIZAJE_TAU`).
var _aterrizaje := 0.0
## Cuerpo que estaba bajo el PUNTERO este tick (null si ninguno/util).
var _puntero_cuerpo: Node3D = null
## Lo que agarra cada mano (para lanzar/soltar y las excepciones de colision).
var _agarrado_izq: RigidBody3D = null
var _agarrado_der: RigidBody3D = null
## Estado del agarre por mano (muelle): punto agarrado en el espacio LOCAL de
## la caja, orientacion caja/mano al agarrar y ultima posicion de la palma
## (para la velocidad de la mano). :v
var _agarre_manos := {
	"L": {"local": Vector3.ZERO, "qrel": Quaternion.IDENTITY, "palma_ant": Vector3.ZERO, "ok": false},
	"R": {"local": Vector3.ZERO, "qrel": Quaternion.IDENTITY, "palma_ant": Vector3.ZERO, "ok": false},
}
## Fuerza del ultimo golpe recibido (0..1); decae cada tick (ver `take_damage`).
var _golpe_fuerza := 0.0
var _alineado := false
var _ik_mods := 0
var on_floor_left: ShapeCast3D = null
var on_floor_right: ShapeCast3D = null
var l_grab_area: Area3D = null
var r_grab_area: Area3D = null
var physical_bone_body: PhysicalBone3D = null
## Constante de calibracion del rumbo (ver `_calibrar_rumbo`).
var _yaw_gamma := 0.0


func _ready() -> void:
	_resolver_refs()
	_crear_componentes()
	_conectar_senales()
	_resolver_agua()
	_inicializar_stats()


## Stats del personaje (salud y stamina). Sin `stats` en la escena, se usan
## defaults de `CharacterStats` (no el del Shiba: hay que asignar la de cada
## personaje).
func _inicializar_stats() -> void:
	if stats == null:
		stats = CharacterStats.new()
	current_stamina = stats.max_stamina
	health = stats.max_health
	# Igual que Iza: el juego es de raton capturado; Esc lo suelta (ver
	# `_input`, accion `exit_camera`).
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


## Dano: baja la salud y, al llegar a 0, suelta el ragdoll.
## El golpe deja `_golpe_fuerza` (0..1) para que la pose reaccione (el torso
## se echa atras y los brazos se abren; decae en `GOLPE_DECAIMIENTO`). :v
func take_damage(amount: float) -> void:
	if health <= 0.0:
		return
	_golpe_fuerza = maxf(_golpe_fuerza, clampf(amount / 15.0, 0.25, 1.0))
	health = maxf(health - amount, 0.0)
	if health == 0.0:
		ragdoll_mode = true
		murio.emit()


## === ALTURAS Y VELOCIDADES (telemetria y pruebas) ======================
func altura_cuerpo() -> float:
	if physical_bone_body != null:
		return RagdollMotor.body_transform(physical_bone_body).origin.y
	return global_position.y


func velocidad_cuerpo() -> Vector3:
	if physical_bone_body != null:
		return RagdollMotor.body_linear_velocity(physical_bone_body)
	return Vector3.ZERO


## === MONTAJE ============================================================

## Altura del SUELO que hay debajo de la pelvis (raycast hacia abajo).
## INF si no hay suelo debajo.
##
## Se usa para anclar la altura objetivo del personaje al SUELO y no al pie:
## anclar al PIE fallaba cuando el personaje caia de espaldas (los pies quedan
## altos y la captura nunca ocurria, medido: el ragdoll se quedaba tumbado
## boca arriba).
func _suelo_bajo_pelvis() -> float:
	if physical_bone_body == null:
		return INF
	var mundo := get_world_3d()
	if mundo == null:
		return INF
	var p := RagdollMotor.body_transform(physical_bone_body).origin
	var q := PhysicsRayQueryParameters3D.create(p, p + Vector3.DOWN * 3.0)
	q.collision_mask = 1  # solo el mundo
	q.collide_with_areas = false
	var hit := mundo.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return INF
	var pos: Vector3 = hit["position"]
	return pos.y


func _resolver_refs() -> void:
	logic = get_node_or_null("Logic") as CharacterBody3D
	if physical_skel == null:
		physical_skel = _buscar_esqueleto("Physical")
	if animated_skel == null:
		animated_skel = _buscar_esqueleto("Animated")
	# SIN nodo "Animated" (escenas sin clips: el Shiba): el esqueleto MAESTRO
	# se sintetiza con los mismos huesos del fisico y sin malla. Asi el modelo
	# (GLB) se instancia UNA sola vez en la escena. :v
	if animated_skel == null and physical_skel != null:
		animated_skel = _crear_maestro_de_pose()
	if camera_pivot == null:
		camera_pivot = get_node_or_null("CameraPivot") as Node3D
	if hand_target_l == null:
		hand_target_l = get_node_or_null("HandTargetL")
	if hand_target_r == null:
		hand_target_r = get_node_or_null("HandTargetR")
	if jump_timer == null:
		jump_timer = get_node_or_null("JumpTimer") as Timer
	if rig_config == null:
		push_warning("[RagdollCharacter] sin rig_config: el personaje no se puede montar")


## Crea los componentes de la libreria y los monta.
func _crear_componentes() -> void:
	# --- Componentes ------------------------------------------------------
	# OJO: se instancian aqui (y no con ClassDB.instantiate, que no puede
	# crear scripts GDScript) para que el TIPO se conserve: si se crearan
	# como Node generico, las variables tipadas de abajo no los aceptarian.
	skeleton = RagdollSkeleton.new()
	skeleton.name = "RagdollSkeleton"
	add_child(skeleton)
	motor = RagdollMotor.new()
	motor.name = "RagdollMotor"
	add_child(motor)
	mirror = PoseMirror.new()
	mirror.name = "PoseMirror"
	add_child(mirror)
	pose_source = _crear_pose_source()
	head_look = HeadLook.new()
	head_look.name = "HeadLook"
	add_child(head_look)
	fp_clip = FpClip.new()
	fp_clip.name = "FpClip"
	add_child(fp_clip)

	# --- Motor ---------------------------------------------------------
	# La ley, la rigidez y los topes los gobierna el MOTOR (una sola fuente).

	# --- Mirada --------------------------------------------------------
	head_look.enabled = head_look_enabled
	head_look.yaw_max_degrees = head_yaw_max_degrees
	head_look.pitch_max_degrees = head_pitch_max_degrees
	head_look.smoothing = head_look_smoothing

	# --- IK ------------------------------------------------------------
	# El IK de brazos y piernas lo resuelve `PoseSourceProcedural` con los
	# huesos IK del modelo (`ResolverIK`); no hay `TwoBoneIK3D`.

	# --- Recorte -------------------------------------------------------
	fp_clip.radius = fp_clip_radius

	# --- Esqueleto fisico ----------------------------------------------
	skeleton.setup(rig_config, physical_skel)
	physical_bone_body = skeleton.body_bone()
	if physical_bone_body == null and rig_config != null:
		physical_bone_body = skeleton.find_in_skeleton(rig_config.body_bone_name)
	if physical_bone_body != null:
		_id_pelvis = physical_bone_body.get_bone_id()
	_resolver_colisiones_de_suelo()

	# --- Pose (procedural: sin clips) -----------------------------------
	if pose_source != null:
		add_child(pose_source)
		pose_source.setup(rig_config, animated_skel, self)
	# --- Micro-red morfologica (P4): con pesos entrenados ajusta las 6
	# escalas al cuerpo (descriptor del esqueleto + rig). SIN json: todo 1.0
	# (los defaults del Shiba) y sin aviso. Va DESPUES de `pose_source.setup`
	# (que deja ver el largo de pierna para recalcular `_paso`). :v
	if pose_source != null and rig_config != null and animated_skel != null \
			and ResourceLoader.exists(MicroRedMorfologica.RUTA_PESOS):
		var red := MicroRedMorfologica.new()
		if red.cargar():
			aplicar_escalas_morfo(red.predecir(
				MicroRedMorfologica.descriptor(animated_skel, rig_config)))
	head_look.setup(rig_config, animated_skel, camera_pivot)

	# --- Recorte de 1a persona ------------------------------------------
	fp_clip.collect_meshes(physical_skel)
	fp_clip.setup()
	fp_clip.set_active(true)

	# --- Camara ---------------------------------------------------------
	_resolver_camara()
	_calibrar_rumbo()
	print("[RagdollCharacter] READY | huesos=%d | cuerpo=%s | config=%s" % [
		skeleton.bones.size(),
		str(rig_config.body_bone_name if rig_config != null else "-"),
		str(rig_config.resource_path if rig_config != null else "-")])


## Escala morfologica i (clampada a ESCALA_MIN..ESCALA_MAX). :v
func _em(i: int) -> float:
	if i < 0 or i >= escalas_morfo.size():
		return 1.0
	return clampf(escalas_morfo[i], ESCALA_MIN, ESCALA_MAX)


## Aplica las 6 escalas que predice `MicroRedMorfologica`: las 4 de
## locomocion se usan aqui (`_em`), las 2 de pose ([4] paso, [5] duty) se
## reenvian a la fuente procedural. Clampa a 0.6..1.5. :v
func aplicar_escalas_morfo(e: PackedFloat32Array) -> void:
	if e.size() < 6:
		return
	var out := PackedFloat32Array()
	out.resize(6)
	for i in 6:
		out[i] = clampf(e[i], ESCALA_MIN, ESCALA_MAX)
	escalas_morfo = out
	if pose_source != null and pose_source.has_method("aplicar_escalas"):
		pose_source.call("aplicar_escalas",
			PackedFloat32Array([out[4], out[5]]))


func _crear_componente(clase: String) -> Node:
	var n := Node.new()
	n.name = clase
	add_child(n)
	return n


## Construye la fuente de pose: SIEMPRE la procedural (P3: los clips se
## retiraron; ya no hay `modo_pose` ni `POSE_MODE`). :v
func _crear_pose_source() -> PoseSource:
	var p := PoseSourceProcedural.new()
	p.name = "PoseSourceProcedural"
	return p


## Ultima posicion de `Logic` para medir la rapidez REAL de marcha (m/s).
var _logic_anterior := Vector3.ZERO
var _logic_anterior_ok := false


## Rellena el `PoseIntent` del tick (se reutiliza: no se aloca). :v
func _actualizar_intent(dir: Vector3, delta: float) -> void:
	intent.limpiar()
	intent.delta = delta
	intent.dir_movimiento = dir
	var v := Vector3.ZERO
	var en_agua := agua != null and agua.sumergido
	if logic != null and not en_agua:
		# La autoridad es `Logic`: la rapidez REAL es su desplazamiento.
		if _logic_anterior_ok:
			var d := logic.global_position - _logic_anterior
			v = Vector3(d.x / maxf(delta, 0.0001), 0.0, d.z / maxf(delta, 0.0001))
		_logic_anterior = logic.global_position
		_logic_anterior_ok = true
	elif physical_bone_body != null:
		v = RagdollMotor.body_linear_velocity(physical_bone_body)
		_logic_anterior_ok = false
	intent.velocidad = v
	intent.rapidez = Vector2(v.x, v.z).length()
	if animated_skel != null:
		var v_loc := animated_skel.global_transform.basis.inverse() * v
		intent.velocidad_local = Vector2(v_loc.x, v_loc.z)
	intent.velocidad_deseada = _velocidad_deseada()
	intent.caminando = walking
	intent.esprintando = is_sprinting
	var en_aire := _salto_v != 0.0
	intent.agachado = Input.is_action_pressed("crouch")
	# `is_on_floor` incluye la capsula `Logic` (que NO salta): en pleno salto
	# sigue en true. El estado "en el suelo" es el de verdad: no estar volando.
	intent.en_suelo = is_on_floor and not en_aire
	intent.en_agua = en_agua
	intent.cabeza_en_agua = agua != null and agua.cabeza_sumergida
	intent.velocidad_vertical = _salto_vz if en_aire else v.y
	intent.en_salto = en_aire
	if camera_pivot != null:
		intent.pitch_camara = camera_pivot.rotation.x
		intent.yaw_camara = camera_pivot.global_rotation.y
	intent.pitch_norm = clampf(intent.pitch_camara
		/ deg_to_rad(LEAN_PITCH_REFERENCIA), -1.0, 1.0)
	intent.agarre_izq = active_arm_left
	intent.agarre_der = active_arm_right
	intent.punto_puntero = _puntero_punto
	intent.agachar_bajada = _agachar_bajada
	# Caida DESEADA de la pelvis (la que manda el control: bajada de marcha +
	# agacharse + amortiguacion de aterrizaje). La pose sube los pies lo mismo
	# para que el IK doble la rodilla. NO se mide la pelvis REAL: es un lazo
	# positivo (pelvis baja -> pie objetivo sube -> rodilla mas doblada -> la
	# pelvis cae mas; medido 2026-12-30: oscilaba y se hundia a 0.32 m). :v
	intent.caida_pelvis = _bajada_marcha + _agachar_bajada \
		+ ATERRIZAJE_BAJADA * _aterrizaje
	intent.aterrizaje = _aterrizaje
	intent.golpe_fuerza = _golpe_fuerza
	# Direccion al puntero en el marco del ESQUELETO (ver `_dir_puntero`).
	if active_arm_left:
		intent.puntero_dir_izq = _dir_puntero("L")
	if active_arm_right:
		intent.puntero_dir_der = _dir_puntero("R")
	if stats != null:
		intent.stamina_ratio = current_stamina / maxf(stats.max_stamina, 0.001)
		intent.salud_ratio = health / maxf(stats.max_health, 0.001)
	intent.modo_ragdoll = ragdoll_mode




## Conexiones de senales. Se hacen en CODIGO, no en la escena: asi todos los
## rigs funcionan igual y no dependemos de que la escena haya guardado las
## conexiones (las que van desde un nodo DENTRO de una instancia editable no
## siempre se serializan, y sin `skeleton_updated` el PD no corre).
func _conectar_senales() -> void:
	# OJO: NO se conecta a `skeleton_updated` del esqueleto fisico. Esa senal
	# solo se emite cuando las poses del esqueleto CAMBIAN: como las escribe
	# el propio mirror, la cadena se rompe (si el esqueleto no cambia, la
	# senal no vuelve a dispararse y el PD se congela). El PD corre en
	# `_physics_process` (ver `_actualizar_pd`).
	if l_grab_area != null and not l_grab_area.body_entered.is_connected(_on_l_grab_area_body_entered):
		l_grab_area.body_entered.connect(_on_l_grab_area_body_entered)
	if r_grab_area != null and not r_grab_area.body_entered.is_connected(_on_r_grab_area_body_entered):
		r_grab_area.body_entered.connect(_on_r_grab_area_body_entered)
	if jump_timer != null and not jump_timer.timeout.is_connected(_on_jump_timer_timeout):
		jump_timer.timeout.connect(_on_jump_timer_timeout)


func _resolver_agua() -> void:
	# El WaterBody es HIJO, asi que su _ready ya corrio y no encontro cuerpo
	# (la raiz es Node3D, no un PhysicsBody3D). El cuerpo real es el hueso
	# "cuerpo", recien resuelto: se le entrega aqui.
	agua = WaterBody.buscar_en(self)
	if agua != null and physical_bone_body != null:
		agua.fijar_cuerpo(physical_bone_body)
		# TODOS los huesos flotan, no solo el Body: con 21 kg repartidos en
		# 10 cuerpos, dejar 11 kg sin empuje hunde al personaje entero.
		agua.fijar_cuerpos_extra(skeleton.bones)
	oxigeno = Oxygen.buscar_en(self)
	if physical_skel != null and rig_config != null:
		_cabeza_fisica = skeleton.find_in_skeleton(rig_config.head_bone_name)


## === BUCLE ==============================================================
func _input(event: InputEvent) -> void:
	# Esc suelta/captura el raton (accion `exit_camera`).
	if event.is_action_pressed("exit_camera"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		return
	# Captura del pulso de salto por DOS caminos: el evento real (fiable en
	# gameplay) y is_action_just_pressed (para input sintetizado).
	if event.is_action_pressed("jump") and not event.is_echo():
		_salto_evento = true
	if Input.is_action_just_pressed("jump"):
		_salto_evento = true
	if Input.is_action_just_pressed("ragdoll"):
		ragdoll_mode = not ragdoll_mode
		print("[RagdollCharacter] MODO RAGDOLL = %s" % ragdoll_mode)
	active_arm_left = Input.is_action_pressed("grab_left")
	active_arm_right = Input.is_action_pressed("grab_right")
	if (not active_arm_left and grabbing_arm_left) or ragdoll_mode:
		_soltar_mano("L")
	if (not active_arm_right and grabbing_arm_right) or ragdoll_mode:
		_soltar_mano("R")
	if not grabbing_arm_left and not grabbing_arm_right:
		grabbed_object = null


func _physics_process(delta: float) -> void:
	if ragdoll_mode:
		return
	# El estado de los botones tambien se sondea aqui (y no solo en
	# _input): el input sintetico (Input.action_press) no dispara
	# eventos, asi que con el solo _input los brazos no se estiraban
	# nunca (medido).
	active_arm_left = Input.is_action_pressed("grab_left")
	active_arm_right = Input.is_action_pressed("grab_right")
	# Soltar: tambien aqui (y no solo en `_input`), por el input sintetico de
	# las pruebas y por si el boton se suelta sin evento. :v
	if not active_arm_left and grabbing_arm_left:
		_soltar_mano("L")
	if not active_arm_right and grabbing_arm_right:
		_soltar_mano("R")
	if not grabbing_arm_left and not grabbing_arm_right:
		grabbed_object = null
	# AGARRE al PULSAR: `body_entered` no dispara si el cuerpo ya estaba dentro
	# del area cuando se pulsa (p.ej. la mano ya descansando sobre la caja) ->
	# al pulsar se BARREN los cuerpos que solapan el area; si no hay, se busca
	# en una esfera alrededor de la MANO y, por ultimo, el objetivo del PUNTERO
	# (medido 2026-12-30: con el area de 0.11 y el puntero a 0.9 la caja tipica
	# no se podia agarrar). :v
	if active_arm_left and not grabbing_arm_left:
		_intentar_agarre_al_pulsar("L")
	if active_arm_right and not grabbing_arm_right:
		_intentar_agarre_al_pulsar("R")
	# El muelle del agarre corre CADA tick de fisica mientras se sostiene. :v
	_actualizar_agarre(delta)
	walking = false
	var dir := _direccion_de_movimiento()
	# Sprint: gasta stamina; si se acaba, vuelve a paso de tortuga. Agachado
	# no se corre (y se anda mas despacio, ver `_velocidad_*`). :v
	is_sprinting = Input.is_action_pressed("sprint") and current_stamina > 0.0 \
		and dir.length_squared() > 0.0 and not Input.is_action_pressed("crouch")
	if is_sprinting:
		current_stamina = maxf(current_stamina - stats.sprint_stamina_cost * delta, 0.0)
	else:
		current_stamina = minf(current_stamina + stats.stamina_regen_rate * delta,
			stats.max_stamina)
	# SALTO: se dispara ANTES de mover (el teleport del mismo tick ya sube).
	# Pulso por EDGE (`_jump_apretado`): un pulso = un salto; mantener el boton
	# no repite al aterrizar. Antes lo gateaba `can_jump` + `JumpTimer` (1 s):
	# no podias volver a saltar al caer. :v
	var pulso_salto := Input.is_action_pressed("jump") or _salto_evento
	if physical_bone_body != null and is_on_floor and _salto_v == 0.0:
		if pulso_salto and not _jump_apretado:
			_salto_v = JUMP_SPEED
			_salto_t = 0.0
			_salto_vz = JUMP_SPEED
			_salto_nuevo = true
			_aterrizaje = 0.0
			# VERTICAL a cero al despegar: caminando, el teleport de la pelvis
			# deja a la fisica una `v_y` muy negativa acumulada (-2 m/s). El
			# vertical del salto lo lleva la parabola del teleport
			# (`_salto_y + altura`), asi que esa velocidad sobra y solo resta. :v
			for b in skeleton.bones:
				var v := RagdollMotor.body_linear_velocity(b)
				PhysicsServer3D.body_set_state(b.get_rid(),
					PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY,
					Vector3(v.x, 0.0, v.z))
			current_stamina = maxf(current_stamina - stats.jump_stamina_cost, 0.0)
			if jump_timer:
				jump_timer.start()
			can_jump = false
		_salto_evento = false
	_jump_apretado = pulso_salto
	if physical_bone_body != null:
		_actualizar_logic(dir, delta)
		_mover_cuerpo(dir, delta)
	_golpe_fuerza = maxf(0.0, _golpe_fuerza - GOLPE_DECAIMIENTO * delta)
	_calcular_suelo()
	_actualizar_agua()
	# La pose la escribe la FUENTE DE POSE (procedural) con el estado del
	# tick: `PoseIntent`. El lean por pitch va en el intent (`pitch_norm`) y
	# lo aplica la pose en la inclinacion del pecho (`TORSO_LEAN_MIRAR`).
	_actualizar_intent(dir, delta)
	if pose_source != null:
		pose_source.update(delta, intent)
	_actualizar_rumbo_del_cuerpo(dir, delta)
	head_look.update(delta)
	# El PD (y el espejo de las poses) van en el tick de FISICA: es donde
	# se aplican los torques y donde se lee el estado de los cuerpos.
	_actualizar_pd()
	# Primera vez: los cuerpos se colocan en la pose de la ANIMACION.
	#
	# Si nacen en la pose de reposo (T), el spring tiene que girarlos 90
	# grados de golpe: con el tope de torque tarda una eternidad y sin tope
	# los dispara por los aires (medido: caia 3 m en 6 frames). Colocarlos
	# ya en la pose del clip deja al spring solo MANTENERLA.
	if not _alineado and pose_source != null and pose_source.is_ready():
		_alineado = true
		_alinear_con_la_animacion()
		# La regla de colision por POSE (la que excluye los pares de
		# huesos que se solapan en la pose de JUEGO): se aplica ahora que
		# la animacion ya esta escribiendo la pose. Antes, el solver
		# expandia los brazos contra el torso y el personaje salia
		# disparado 2,4 m hacia arriba (medido).
		skeleton.aplicar_excepciones_por_pose(animated_skel)
		# Y se pone DE PIE sobre el suelo: sin esto el personaje nace
		# flotando medio metro (la pose del clip lo deja por encima de su
		# origen) y el golpe contra el suelo lo tumba (medido).
		_colocar_en_el_suelo()


## La velocidad horizontal que el personaje DEBERIA llevar (m/s).
##
## El ciclo de paso se escala con la velocidad DESEADA, no con la real: si
## se escala con la real, el ciclo se frena a si mismo (el cuerpo no
## avanza -> el ciclo va lento -> las piernas no giran al ritmo del
## cuerpo -> los joints se tensan -> el cuerpo no avanza). Medido: con la
## real el Shiba se quedaba en 0,9 m/s.
func _velocidad_deseada() -> float:
	var vel := stats.sprint_speed if is_sprinting else stats.walk_speed
	if agua != null and agua.sumergido:
		vel *= NADO_ESCALA
	elif Input.is_action_pressed("crouch"):
		vel *= AGACHAR_VELOCIDAD
	return vel


## La velocidad horizontal REAL del cuerpo (m/s).
##
## El ciclo de paso se escala con la REAL, no con la objetivo: si el ciclo
## va mas rapido que el cuerpo, los pies patinan (el pie se planta en el
## suelo y el cuerpo se queda atras) y el rozamiento frena al personaje.
## (Con la velocidad REAL no hay circulo vicioso: el avance del cuerpo lo
## pone el EMPUJE a la pelvis, no el ciclo de paso.)
func _velocidad_horizontal() -> float:
	if physical_bone_body == null:
		return 0.0
	var v := RagdollMotor.body_linear_velocity(physical_bone_body)
	return Vector2(v.x, v.z).length()


## Direccion de movimiento en el espacio de la CAMARA (lo que espera un
## jugador de FPS: el input no se descuadra si el cuerpo mira a otro lado).
## Direccion de marcha en el plano XZ, tomada del YAW de la camara.
##
## OJO (medido 2026-11-05): usar la base de la camara tal cual metia el PITCH
## en la direccion. En 3a persona la camara mira hacia abajo ~20-45 grados, asi
## que `dir` llegaba con componente Y y el empuje se iba contra el suelo: el
## personaje "se perdia" al girar y parecia tener una direccion fija. El yaw
## del pivote es puro plano horizontal y no depende del pitch.
func _direccion_de_movimiento() -> Vector3:
	var yaw := 0.0
	if camera_pivot:
		yaw = camera_pivot.global_rotation.y
	var cam_fwd := Basis(Vector3.UP, yaw) * Vector3(0.0, 0.0, -1.0)
	var cam_right := Basis(Vector3.UP, yaw) * Vector3(1.0, 0.0, 0.0)
	var dir := Vector3.ZERO
	if Input.is_action_pressed("move_forward"):
		dir += cam_fwd
		walking = true
	if Input.is_action_pressed("move_left"):
		dir -= cam_right
		walking = true
	if Input.is_action_pressed("move_right"):
		dir += cam_right
		walking = true
	if Input.is_action_pressed("move_backward"):
		dir -= cam_fwd
		walking = true
	return dir.normalized()


## Mueve la AUTORIDAD (`CharacterBody3D`) en HORIZONTAL con `move_and_slide`.
##
## OJO (medido): la capsula NO lleva gravedad propia. La altura la fija un
## RAYCAST al suelo (`_suelo_logic`) 5 cm por encima: asi la capsula no
## penetra el `Floor` (1 cm dentro trababa `move_and_slide`: 6 contactos con
## normal UP, velocidad conservada y posicion quieta).
##
## OJO â€” STEP ASSIST (medido 2026-11-04): con `velocity.y = 0` la capsula NO
## sube escalones; se queda pegada a la cara del peldano (el personaje se
## paraba a 0.25 m del escalon de 20 cm y ya no avanzaba). El fondo redondeado
## solo trepa si algo la empuja hacia abajo. Por eso la altura se decide con
## DOS rayos: el del centro y el de DELANTE en la direccion de marcha. Si el de
## delante esta mas alto y la diferencia cabe en `MAX_PASO`, se sube.
func _actualizar_logic(dir: Vector3, delta: float) -> void:
	if logic == null:
		return
	# En el agua manda el ragdoll (nado); la capsula no empuja.
	if agua != null and agua.sumergido:
		return
	var vel := stats.sprint_speed if is_sprinting else stats.walk_speed
	if Input.is_action_pressed("crouch"):
		vel *= AGACHAR_VELOCIDAD
	logic.velocity.x = dir.x * vel
	logic.velocity.z = dir.z * vel
	logic.velocity.y = 0.0
	var suelo := _suelo_logic(logic.global_position)
	if dir.length_squared() > 1e-4 and not is_inf(suelo):
		var sonda := logic.global_position + dir.normalized() * (STEP_SONDA * _em(2))
		var delante := _suelo_logic(sonda)
		if not is_inf(delante) and delante > suelo \
				and delante - suelo <= MAX_PASO * _em(3):
			suelo = delante
	if not is_inf(suelo):
		# OJO (2026-12-30): la capsula NO baja al agacharse. Antes se le restaba
		# `ALTURA_AGACHADO` y quedaba 0.16 m por DEBAJO del suelo; la bajada de
		# verdad la hace el ragdoll en `_seguir_logic` (objetivo de pelvis), asi
		# la capsula conserva su altura de paso y no pelea con el suelo. :v
		var objetivo_y := suelo + ALTURA_SOBRE_SUELO
		if objetivo_y > logic.global_position.y:
			# Subir un peldano: de golpe (es un plano, no hay rampa).
			logic.global_position.y = objetivo_y
		else:
			# Bajar: suave, para que un borde no sea un tiron.
			logic.global_position.y = lerpf(logic.global_position.y, objetivo_y,
				1.0 - exp(-BAJADA_TAU * delta))
	logic.move_and_slide()


## Altura del suelo debajo de un punto (INF si no hay). Mascara 1 (mundo):
## los huesos (capa 2) y los props (capa 3) no cuentan como suelo.
func _suelo_logic(punto: Vector3 = Vector3.INF) -> float:
	if logic == null:
		return INF
	if punto == Vector3.INF:
		punto = logic.global_position
	var mundo := get_world_3d()
	if mundo == null:
		return INF
	var p := punto + Vector3.UP * 1.0
	var q := PhysicsRayQueryParameters3D.create(p, p + Vector3.DOWN * 2.0)
	q.collision_mask = 1
	q.collide_with_areas = false
	var hit := mundo.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return INF
	return float(hit["position"].y)


## El ragdoll SIGUE a la capsula en POSICION (es VISUAL): se traslada el
## mismo delta a TODOS los cuerpos menos los PIES EN APOYO.
##
## OJO (medido 2026-11-05) - el pie volaba el 93% del tiempo: solo 0.32 m de
## sus 4.54 m de recorrido ocurrian con el pie en el suelo. El teleport movia
## el pie con el cuerpo, asi que la gravedad nunca lo asentaba y el paso se
## veia como pasitos en el aire. Excluir de la traslacion el pie que el CLIP
## tiene en apoyo le da tiempo a tocar y a quedarse quieto mientras el cuerpo
## pasa por encima.
func _seguir_logic(delta: float, dir: Vector3) -> void:
	if logic == null or physical_bone_body == null:
		return
	var p := RagdollMotor.body_transform(physical_bone_body).origin
	var d := Vector3(logic.global_position.x - p.x, 0.0,
		logic.global_position.z - p.z)
	# OFFSET PELVIS-CAPSULA: se calibra UNA vez, con la pose ya asentada
	# (`_alineado` + `_colocar_en_el_suelo`), y despues SE CONGELA.
	# OJO (medido 2026-12-30): recalibrarlo cada tick era una realimentacion
	# inestable: si la pelvis cedia (rodillas dobladas) el `p.y - logic.y`
	# bajaba -> el offset bajaba -> el objetivo bajaba -> la pelvis se hundia
	# hasta el suelo (medido: 0.22 m). Y calibrar a los N ticks del arranque
	# congela el valor de una pelvis aun cayendo (medido: 0.45 m).
	if not _offset_listo and _alineado and is_on_floor:
		var off := p.y - logic.global_position.y
		if off > 0.5:
			_offset_pelvis = off
			_offset_listo = true
	# En el aire (`_salto_v != 0`) no hay bajada de marcha ni agachado.
	var en_aire := _salto_v != 0.0
	# BAJADA DE MARCHA: el paso largo exige la cadera mas baja (ver
	# `BAJADA_MARCHA`); suavizada con `BAJADA_TAU` para no dar tiron.
	var bajada_obj := 0.0
	if is_on_floor and not en_aire and dir.length_squared() > 1e-4:
		bajada_obj = (BAJADA_SPRINT if is_sprinting else BAJADA_MARCHA) * _em(0)
	_bajada_marcha = lerpf(_bajada_marcha, bajada_obj,
		1.0 - exp(-BAJADA_MARCHA_TAU * delta))
	# AGACHADO: bajada suavizada de la pelvis (0 cuando se suelta). Se suma a
	# `_bajada_marcha` en el objetivo de altura Y se le pasa a la pose
	# (`intent.caida_pelvis`) para que suba los pies lo mismo (rodilla doblada).
	var agachar_obj := 0.0
	if Input.is_action_pressed("crouch") and is_on_floor and not en_aire:
		agachar_obj = ALTURA_AGACHADO * _em(1)
	_agachar_bajada = lerpf(_agachar_bajada, agachar_obj,
		1.0 - exp(-delta / maxf(AGACHAR_TAU, 0.001)))
	# ATERRIZAJE: la amortiguacion decae (tau).
	_aterrizaje = lerpf(_aterrizaje, 0.0,
		1.0 - exp(-delta / maxf(ATERRIZAJE_TAU, 0.001)))
	if _aterrizaje < 0.002:
		_aterrizaje = 0.0
	var objetivo_y := logic.global_position.y + _offset_pelvis - _bajada_marcha \
		- _agachar_bajada - ATERRIZAJE_BAJADA * _aterrizaje
	var delta_y := objetivo_y - p.y
	if en_aire:
		# SALTO: se integra aqui, con la misma autoridad que el teleport. En
		# este rig la fisica NO conserva la velocidad lineal entre ticks (el
		# espejo de poses la anula), asi que un impulso no levanta al
		# personaje: v_y pedia 5 m/s y en un tick caia a 0.08.
		#
		# OJO (medido 2026-12-30): la gravedad del MOTOR sigue actuando sobre
		# los cuerpos durante el vuelo (~9.8 m/s2; anular `LINEAR_VELOCITY`
		# cada tick NO la quita en este ragdoll). Por eso `GRAVEDAD_SALTO` es
		# solo la parte que le toca a esta integracion (1.4) y la suma final
		# (~11.2) da el apex de ~1 m. Antes (G=12 + el motor) habia gravedad
		# DOBLE y el apex era 0.57 m; y `is_on_floor` seguia en true todo el
		# vuelo (la capsula `Logic` no salta) -> cortaba el salto en el apex.
		# El ATERRIZAJE se detecta por la ALTURA de la pelvis contra el
		# objetivo, no por `is_on_floor`.
		# OJO (medido 2026-12-30, 2a vez): con `d.y = _salto_v*delta` la altura
		# dependia del estado que la fisica tuviera al despegar. Caminando la
		# pelvis va 8-20 cm por DEBAJO de su objetivo y con v_y ~-2: al saltar
		# desde ahi el salto subia 0.35-0.55 m (y dependia de la FASE de la
		# zancada: 1.44 tras andar 2 s, 1.11 tras 3 s) en vez de ~1 m.
		# Ahora la trayectoria es ABSOLUTA: pelvis = `_salto_y` + parabola, y
		# el teleport la impone en cada tick (la gravedad del motor no puede
		# moverla). `_salto_y` se toma del `objetivo_y` del tick de despegue.
		if _salto_nuevo:
			_salto_nuevo = false
			_salto_y = objetivo_y
		_salto_t += delta
		_salto_vz = JUMP_SPEED - JUMP_G * _salto_t
		# OJO: `_salto_v` NO se toca aqui: es el "estoy en el aire" (`!= 0`).
		# Copiarle `_salto_vz` lo dejaba a 0 EXACTAMENTE en el apice y ese
		# tick `en_aire` daba false -> rama de suelo y la pelvis caia. :v
		var altura := JUMP_SPEED * _salto_t - 0.5 * JUMP_G * _salto_t * _salto_t
		if _salto_vz < 0.0 and altura <= 0.0:
			# ATERRIZA: se clava en el suelo y se deja una amortiguacion.
			d.y = objetivo_y - p.y
			_aterrizaje = clampf(-_salto_vz / JUMP_SPEED, 0.3, 1.0)
			_salto_v = 0.0
			_salto_t = 0.0
			_salto_vz = 0.0
			en_aire = false
		else:
			d.y = (_salto_y + altura) - p.y
	elif delta_y > ALTURA_ESCALON_MIN:
		# Peldano arriba: sube hasta el tope por tick.
		d.y = minf(delta_y, MAX_PASO * _em(3))
	elif delta_y < -UMBRAL_BAJADA and is_on_floor:
		# Peldano abajo y bajada de marcha: se baja SUAVE y solo apoyado (si
		# va por el aire, la gravedad ya lo trae y forzarlo seria un tiron).
		d.y = maxf(delta_y, -MAX_PASO * _em(3)) * 0.25
	elif is_on_floor:
		# MARCHA: seguir la altura objetivo SUAVE. Antes aqui quedaba d.y = 0
		# y la pelvis se quedaba a merced del solver: cabeceaba +-6.5 cm
		# (medido 2026-12-30) y la camara en 1a persona subia y bajaba. :v
		d.y = delta_y * 0.35
	if d.length_squared() < 1e-10:
		return
	for b in skeleton.bones:
		var id := b.get_bone_id()
		# El pie que el CLIP tiene en apoyo se RE-ANCLA cada tick al punto
		# donde piso: se queda quieto y el cuerpo pasa por encima.
		#
		# OJO (medido 2026-11-05): solo EXCLUIRLO del teleport no basta: el
		# servo de orientacion lo arrastraba y acumulaba desfase con el
		# cuerpo, asi que los pies se veian trabados. Re-anclar es
		# determinista: su posicion la fija el ancla, no el servo.
		# OJO (medido 2026-12-30): `pose_source.stance_of()` es la del tick
		# ANTERIOR (la pose se actualiza despues de este movimiento). En el
		# tick en que arranca el SALTO el pie todavia figura en apoyo: se
		# quedaba clavado en el suelo mientras la pelvis subia y el solver
		# le metia -1.8 m/s de velocidad vertical a la pelvis en UN tick ->
		# el salto subia 0.35 m en vez de ~1 m, y DEPENDIA DE LA FASE de la
		# zancada (tras andar 2 s subia 1.44, tras 3 s 1.11). En el aire no
		# hay apoyo que re-anclar: `en_aire` lo corta desde el primer tick. :v
		if rig_config != null and rig_config.is_foot(b.bone_name) \
				and pose_source != null and pose_source.stance_of(id) and not en_aire:
			var xf_pie := RagdollMotor.body_transform(b)
			if not _ancla_pie.has(id):
				_ancla_pie[id] = xf_pie.origin
			var ancla: Vector3 = _ancla_pie[id]
			xf_pie.origin = Vector3(ancla.x, xf_pie.origin.y, ancla.z)
			PhysicsServer3D.body_set_state(b.get_rid(),
				PhysicsServer3D.BODY_STATE_TRANSFORM, xf_pie)
			continue
		_ancla_pie.erase(id)
		var xf := RagdollMotor.body_transform(b)
		# PIE EN VUELO: se lleva a su objetivo del CLIP, pero TRASLADADO al
		# cuerpo actual. Sin esto el pie solo acompaña al cuerpo y nunca
		# recupera hacia DELANTE, asi que el ciclo no se cierra y el pie se
		# queda atras arrastrandose (medido: la zancada no avanzaba nunca).
		# EN EL AIRE (salto) NO: ahi el pie va con `d` como todo el cuerpo y
		# la POSE lo recoge con el servo. Teleportar el pie a un objetivo que
		# aun es el de la zancada (la marcha se apaga en ~0,18 s) estiraba la
		# pierna 0.39 m de lado y el solver tiraba de la pelvis -1.8 m/s en un
		# tick: el salto despues de andar subia 0.35 m en vez de ~1 m. :v
		if rig_config != null and rig_config.is_foot(b.bone_name) and not en_aire:
			var obj := _objetivo_de_pie_en_cuerpo(id)
			if obj != Vector3.INF:
				# TOPE por tick SOLO en el plano XZ: sin el, un objetivo
				# lejano mueve el pie 0.35 x la distancia de golpe (medido:
				# 21 m/s de catapulta y el pie arrastraba el cuerpo entero a
				# 6.85 m/s).
				#
				# La Y va DIRECTA al objetivo (el arco de vuelo es suave):
				# con el tope sobre el vector 3D, el avance en Z se comia el
				# presupuesto y el pie solo subia 2 cm (medido 2026-12-29:
				# objetivo y=0.249, pie y=0.165). :v
				var dif := obj - xf.origin
				var tope_pie := maxf(PIE_VUELO_MAX,
					_velocidad_horizontal() * delta * PIE_VUELO_FACTOR)
				var plano := Vector3(dif.x, 0.0, dif.z).limit_length(tope_pie)
				xf.origin += Vector3(plano.x, dif.y, plano.z)
				PhysicsServer3D.body_set_state(b.get_rid(),
					PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
				continue
		xf.origin += d
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_TRANSFORM, xf)

## Objetivo del pie de la FUENTE DE POSE trasladado al cuerpo actual.
##
## El maestro de animacion esta FIJO en el mundo (no sigue al personaje), asi
## que su pose no sirve como destino absoluto. Lo que se usa es el
## DESPLAZAMIENTO: la diferencia entre la pelvis fisica y la pelvis de la
## fuente se suma al pie de la fuente.
##
## OJO (medido 2026-12-29): se lee de `pose_source.pose_of()` y NO de
## `_objetivos_actuales`, porque ahi el foot-lock de `_calcular_objetivos`
## puede haber sobrescrito el pie con su propia pose fisica (cuando toca el
## suelo) -> el vuelo perseguia su propia posicion y el pie no se levantaba
## nunca (arco de vuelo inexistente). :v
func _objetivo_de_pie_en_cuerpo(id: int) -> Vector3:
	if pose_source == null or animated_skel == null or _id_pelvis < 0:
		return Vector3.INF
	var w := animated_skel.global_transform
	var pie_clip: Vector3 = (w * pose_source.pose_of(id)).origin
	var pelvis_clip: Vector3 = (w * pose_source.pose_of(_id_pelvis)).origin
	var pelvis_fisica := _posicion_fisica(physical_bone_body)
	return pie_clip + (pelvis_fisica - pelvis_clip)


func _mover_cuerpo(dir: Vector3, delta: float) -> void:
	# En el agua se nada: mas lento, y el arrastre del WaterBody (hijo,
	# corre DESPUES de este script) se encarga del resto.
	var en_agua := agua != null and agua.sumergido
	# En tierra, si hay `Logic` (CharacterBody3D), la autoridad es el: el
	# ragdoll solo lo sigue. Sin `Logic` (escenas viejas) se usa el empuje.
	if not en_agua and logic != null:
		_seguir_logic(delta, dir)
		return
	# La velocidad sale de las STATS del personaje (3 m/s andando, 5,5
	# esprintando).
	var vel := stats.sprint_speed if is_sprinting else stats.walk_speed
	if en_agua:
		vel *= NADO_ESCALA
	#
	# EL EMPUJE ES ACUMULATIVO, como en la REFERENCIA: `v += dir*SPEED*dt`
	# y luego amortiguacion 0,9. Es ACUMULATIVO por una razon medida: el
	# solver de joints frena la pelvis cada tick (el cono de la columna
	# la inmoviliza), y con un `move_toward` (idempotente) el empuje se
	# pierde en cada frame: el personaje se quedaba en 0,4 m/s con un
	# objetivo de 1,7 (medido). Acumulando, la velocidad crece hasta el
	# equilibrio aunque el solver frene parte.
	#
	# El equilibrio es `v_obj * dt / (1 - amortiguacion)`: con la
	# amortiguacion 0,9 el factor es 10, asi que se empuja con
	# `v_obj * dt * 10` para que el equilibrio sea exactamente `v_obj`
	# (igual a 30 que a 144 fps).
	# El equilibrio es `v = a*D/(1-D)`: para que el equilibrio sea
	# exactamente `vel`, el paso que se suma tiene que ser
	# `a = vel*(1-D)/D` (un valor CONSTANTE, no depende del framerate).
	#
	# MEDIDO (2026-11-04): con `a = vel*delta/(1-D)` el equilibrio salia
	# 1,5 veces la velocidad pedida (medido: 1,54 m/s con un objetivo de
	# 1,1) y ademas dependia de los fps.
	var v := RagdollMotor.body_linear_velocity(physical_bone_body)
	var paso := vel * (1.0 - AMORTIGUACION) / AMORTIGUACION
	var vx := (v.x + dir.x * paso) * AMORTIGUACION
	var vz := (v.z + dir.z * paso) * AMORTIGUACION
	PhysicsServer3D.body_set_state(physical_bone_body.get_rid(),
		PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY,
		Vector3(vx, v.y, vz))
	if not en_agua:
		return
	# Salida del agua: `jump` con la cabeza FUERA da un impulso UNICO hacia
	# arriba. Sin esto solo flotarias (el empuje sostenido topa en ~3 m/s
	# por el arrastre y nunca sales del agua).
	var pulso := _salto_evento or Input.is_action_just_pressed("jump")
	if pulso and not agua.cabeza_sumergida:
		# A TODOS los huesos, no solo al Body: las articulaciones se comen
		# el impulso si los otros se quedan quietos.
		agua.impulso_vertical(SALIDA_AGUA)
	if Input.is_action_pressed("jump"):
		physical_bone_body.linear_velocity.y += NADO_EMPUJE * delta
	elif Input.is_action_pressed("crouch"):
		physical_bone_body.linear_velocity.y -= NADO_EMPUJE * delta
	# El pulso NO se borra a ciegas: si un tick cae con la cabeza hundida
	# (ola a la baja) se lo comia y el salto no hacia nada. Vive hasta
	# usarse, hasta soltar la tecla, o hasta un tick FUERA del agua.
	if _salto_evento:
		if en_agua and not agua.cabeza_sumergida:
			_salto_evento = false
		elif not en_agua or not Input.is_action_pressed("jump"):
			_salto_evento = false
	# Ctrl = BUCEAR de verdad: anula el empuje.
	agua.empuje_suprimido = en_agua and Input.is_action_pressed("crouch")


func _calcular_suelo() -> void:
	is_on_floor = false
	if on_floor_left and on_floor_left.is_colliding():
		for i in on_floor_left.get_collision_count():
			if on_floor_left.get_collision_normal(i).y > 0.5:
				is_on_floor = true
				break
	if not is_on_floor and on_floor_right and on_floor_right.is_colliding():
		for i in on_floor_right.get_collision_count():
			if on_floor_right.get_collision_normal(i).y > 0.5:
				is_on_floor = true
				break
	# La capsula (`Logic`) es la autoridad del suelo: si ella pisa, el
	# personaje esta en el suelo aunque los ShapeCast de las espinillas no
	# vean nada (escalones, bordes).
	if logic != null and logic.is_on_floor():
		is_on_floor = true
	# OJO (medido 2026-12-30): en cuclillas profundas las espinillas van muy
	# giradas y los ShapeCast de los pies FALLAN un 15% de los ticks (la pose
	# de agachado se quedaba a 0.85 de peso y `is_on_floor` parpadeaba). Si el
	# RAYCAST de suelo de la capsula existe y ella esta a su altura, hay suelo.
	# (En el salto esto da true porque la capsula no salta: los que miran el
	# salto lo gatean con `_salto_v` / `en_aire`.) :v
	if logic != null and not is_on_floor:
		var suelo_capsula := _suelo_logic(logic.global_position)
		if not is_inf(suelo_capsula) \
				and logic.global_position.y <= suelo_capsula + ALTURA_SOBRE_SUELO + 0.05:
			is_on_floor = true


func _actualizar_agua() -> void:
	if agua == null:
		return
	# El WaterBody (hijo, corre despues) necesita saberlo: sin esto, el
	# ragdoll apoyado en el fondo del mar flotaria hacia arriba.
	agua.apoyado = is_on_floor and _salto_v == 0.0
	# El punto de respiracion sigue al hueso de cabeza en cada pose, MEDIO
	# METRO por encima de su origen: el origen del hueso es el centro de su
	# capsula y en flotacion ese centro cae bajo el agua.
	if _cabeza_fisica != null and physical_bone_body != null:
		var cabeza_pos := _cabeza_fisica.global_position + Vector3.UP * 0.45
		agua.fijar_cabeza(physical_bone_body.global_transform.affine_inverse() * cabeza_pos)


## Rumbo del cuerpo.
##
## Modelo viejo (body_follows_camera): el cuerpo va pegado a la camara.
## Modelo natural (false): el cuerpo mira a donde camina y la CABEZA es la
## que sigue al raton (ver HeadLook).
func _actualizar_rumbo_del_cuerpo(dir: Vector3, delta: float) -> void:
	if camera_pivot == null or animated_skel == null:
		return
	if body_follows_camera:
		animated_skel.rotation.y = camera_pivot.rotation.y
		return
	animated_skel.rotation.y = _calcular_yaw_del_cuerpo(dir, walking, delta)


## Yaw objetivo del cuerpo: el de la direccion de marcha, con inercia.
##
## OJO â€” el yaw del esqueleto ANIMADO va AL REVES (medido: el personaje
## caminaba de espaldas, `dot(frente_del_modelo, camara) = -1`).
##
## El nodo `Animated` lleva un giro de 180 grados en Y (el modelo se
## importa con el frente en +Z y el juego mira hacia -Z), asi que el yaw
## GLOBAL del esqueleto es `gamma - rotation.y`, no `rotation.y`. La
## constante `gamma` se mide de la escena al montar (`_calibrar_rumbo`),
## para que elrumbo sea correcto en CUALQUIER rig, tenga el giro que tenga.
func _calcular_yaw_del_cuerpo(dir: Vector3, moving: bool, delta: float) -> float:
	var actual := animated_skel.rotation.y
	if not moving or dir.is_zero_approx():
		return actual
	# El frente del modelo es su +Z local: el yaw global que lo apunta a
	# `dir` es `atan2(dir.x, dir.z)`.
	var objetivo := _yaw_gamma - atan2(dir.x, dir.z)
	var d := wrapf(objetivo - actual, -PI, PI)
	return actual + clampf(d, -body_turn_speed * delta, body_turn_speed * delta)


## Mide la constante de rumbo del esqueleto animado.
##
## La relacion entre el yaw LOCAL (`rotation.y`) y el yaw GLOBAL es
## `global = gamma - local` (el signo lo pone el giro de 180 grados del
## nodo padre). Se mide con el esqueleto como esta y se aplica a todos los
## rigs.
func _calibrar_rumbo() -> void:
	if animated_skel == null:
		return
	var b := animated_skel.global_transform.basis
	# El yaw global se lee del eje Z de la base (una rotacion pura en Y).
	var yaw_global := atan2(b.z.x, b.z.z)
	_yaw_gamma = yaw_global + animated_skel.rotation.y


## === EL PD ==============================================================
##
## Corre en `_physics_process` (NO en la senal `skeleton_updated` del
## esqueleto): esa senal solo se emite cuando las poses del esqueleto
## CAMBIAN, asi que si nadie las escribe no vuelve a dispararse y el PD se
## queda congelado (medido: la malla se quedaba en la pose de reposo del
## modelo y el personaje no andaba). Ademas, aplicar torque en el frame y no
## en el tick de fisica descuadra el PD de la simulacion.
func _actualizar_pd() -> void:
	if ragdoll_mode or skeleton == null or pose_source == null:
		return
	var objetivos := _calcular_objetivos()
	# ANCLA DEL TRONCO antes del servo: asi el servo ve al padre ya en su pose
	# y no manda velocidad angular de mas (ver `_anclar_tronco`). :v
	_anclar_tronco(objetivos)
	# El balance (upright + centro de masas + muelle de altura) esta
	# DESACTIVADO por defecto: la ley del servo ya mantiene al personaje
	# de pie y el balance le devolvia a la pelvis el par de todos los
	# hijos (medido: la pelvis giraba a 40 rad/s y el personaje se
	# volcaba). El PD pone la pose; el balance solo estorba.
	# NO hay balance (upright + centro de masas + muelle de altura): la ley
	# del servo con objetivo absoluto ya mantiene al personaje de pie y el
	# balance le devolvia a la pelvis el par de todos los hijos (medido: la
	# pelvis giraba a 40 rad/s y el personaje se volcaba).
	motor.drive(skeleton.bones, objetivos, _grupos(), get_physics_process_delta_time(),
		physical_skel)
	_anclar_pies_en_apoyo()
	_objetivos_actuales = objetivos
	mirror.mirror(physical_skel, animated_skel, skeleton.bones, physical_bone_body)


## ANCLA EL TRONCO A LA POSE (los cuerpos del grupo "column": pelvis, pecho,
## cabeza): se les escribe la ORIENTACION objetivo, velocidad angular 0, y
## -para el pecho y la cabeza- la POSICION relativa a la pelvis segun la pose
## (igual que se hace con los pies en apoyo en `_anclar_pies_en_apoyo`).
##
## MEDIDO (2026-12-30): caminando, el servo SOLO se quedaba 20-41 grados por
## detras en el pecho y la cabeza se movia +-0.15 m de lado: el teleport del
## cuerpo contra el pie anclado le mete par a la cadena, y como el joint de
## cada hueso del tronco esta en su propio origen (body_offset = identidad),
## al girar la pelvis el ancla del pecho describe un arco y lo arrastra de
## lado (0.5 m de palanca). Con el tronco anclado la camara en 1a persona no
## se menea y el unico balanceo es el de la POSE. Los hijos (brazos, piernas)
## siguen siendo fisicos y leen al padre ya anclado dentro de `motor.drive`. :v
func _anclar_tronco(objetivos: Dictionary) -> void:
	if rig_config == null or pose_source == null or physical_bone_body == null:
		return
	var id_pelvis := physical_bone_body.get_bone_id()
	if id_pelvis < 0 or not objetivos.has(id_pelvis):
		return
	# La PELVIS manda: su origen lo lleva la fisica/el teleport del `Logic`.
	# El resto del tronco se coloca respecto a su origen con la POSE.
	var boff_p: Transform3D = physical_bone_body.get("body_offset")
	var pelvis_xf: Transform3D = RagdollMotor.body_transform(physical_bone_body)
	var pelvis_o: Vector3 = (pelvis_xf * boff_p.affine_inverse()).origin
	var w: Transform3D = animated_skel.global_transform
	var pose_pelvis: Transform3D = w * pose_source.pose_of(id_pelvis)
	for b in skeleton.bones:
		# OJO (2026-12-30): NO anclar las claviculas (grupo "clavicle") aqui:
		# se probo y el brazo se caia 0.5 m (el joint clavicula->brazo no
		# sigue un teleport del padre en Box3D). La clavicula va por servo. :v
		if rig_config.group_of(b.bone_name) != "column":
			continue
		var id := b.get_bone_id()
		if id < 0 or not objetivos.has(id):
			continue
		var objetivo: Transform3D = objetivos[id]
		var boff: Transform3D = b.get("body_offset")
		var origen: Vector3 = pelvis_o
		if id != id_pelvis:
			var pose_hijo: Transform3D = w * pose_source.pose_of(id)
			origen += pose_hijo.origin - pose_pelvis.origin
		var nuevo := Transform3D(objetivo.basis.orthonormalized(), origen) * boff
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_TRANSFORM, nuevo)
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


## PIE EN APOYO = CINEMATICO: planta PLANA y sin giro.
##
## OJO (medido 2026-12-30): el servo calcula el error de un HIJO relativo al
## padre, y el pie plantado no puede seguir al shin (el suelo lo sujeta). El
## resultado era que el pie se volteaba hasta 110 grados (punta arriba) en
## mitad del apoyo y el playground marcaba `error max 112 grados en foot.L`.
## Se hace lo mismo que con la POSICION (que ya se ancla en `_seguir_logic`):
## se le escribe la planta de la POSE (plana, pitch 0 en apoyo) y se le pone
## velocidad angular 0. Va DESPUES del `drive`: el servo acababa de mandarle
## un omega que era el del shin. Al despegar arranca PLANO (el objetivo de
## vuelo tambien empieza en 0 grados), asi que no hay salto. :v
func _anclar_pies_en_apoyo() -> void:
	# La pose procedural trae la planta explicita (plana). :v
	if pose_source == null or animated_skel == null or rig_config == null:
		return
	for b in skeleton.bones:
		if not rig_config.is_foot(b.bone_name):
			continue
		var id := b.get_bone_id()
		if id < 0:
			continue
		# POR CONTACTO, no por la fase: la fase y el suelo no coinciden (en el
		# arranque del vuelo el pie sigue en el suelo; medido 2026-12-30: en
		# ese hueco el servo lo giraba 58 grados). :v
		if not _pie_en_suelo(b):
			continue
		var boff: Transform3D = b.get("body_offset")
		var xf := RagdollMotor.body_transform(b)
		var obj := animated_skel.global_transform * pose_source.pose_of(id)
		xf.basis = obj.basis.orthonormalized() * boff.basis
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


## Pose objetivo de cada cuerpo: la de la ANIMACION (con el IK si esta
## activo) mas el lean y la mirada de cabeza.
func _calcular_objetivos() -> Dictionary:
	var out := {}
	for b in skeleton.bones:
		var id := b.get_bone_id()
		if id < 0:
			continue
		# La pose objetivo es la de la fuente de pose (esqueleto ANIMADO).
		var pose := pose_source.pose_of(id)
		# OJO â€” DOS REGLAS DE MARCO (medidas y documentadas por Godot):
		#   * `get_bone_global_pose()` es RELATIVA AL ESQUELETO, no al
		#     mundo ("it is not the actual global/world transform of the
		#     bone", class_skeleton3d).
		#   * El servidor de fisica devuelve transformaciones en MUNDO.
		# El marco es el del esqueleto maestro (ver `PoseMirror.follow_pelvis`:
		# el maestro SIGUE al cuerpo, no se coloca sobre el, asi que no hay
		# lazo y el objetivo es ABSOLUTO: la pose del clip en el mundo).
		var objetivo: Transform3D = animated_skel.global_transform * pose
		objetivo = head_look.apply(b, objetivo)
		# PIE PLANTADO: si el pie toca el suelo, el objetivo es su PROPIA pose
		# fisica. Asi el servo no pelea con el suelo (medido: 96 grados de
		# error en foot.R y omega desperdiciada). En el aire vuelve a la pose
		# de la fuente.
		#
		# OJO (medido 2026-12-29): este lock es de ORIENTACION y se mantiene
		# SIEMPRE que el pie toque (el servo no pelea con el suelo ni fuerza
		# la rotacion del pie en el aire). Para que el arco de vuelo funcione,
		# `_objetivo_de_pie_en_cuerpo()` lee la POSICION de la fuente de pose
		# y NO de este diccionario (que puede estar lockeado).
		if rig_config != null and rig_config.is_foot(b.bone_name) \
				and _pie_en_suelo(b):
			var boff: Transform3D = b.get("body_offset")
			objetivo = RagdollMotor.body_transform(b) * boff.affine_inverse()
		out[id] = objetivo
	return out


## POR QUE EL MAESTRO (el esqueleto animado) NO SE MUEVE (medido 2026-11-04)
##
## La ley del servo corrige ORIENTACION: el error es el eje*angulo del
## quaternion de `objetivo * actual^-1`, y la POSICION del objetivo no entra
## en la ecuacion. Por eso el maestro puede quedarse fijo en su sitio: de el
## se copia la ROTACION de cada hueso, no su traslacion.
##
## Si el maestro SIGUIERA al cuerpo, el ciclo de paso viajaria con el y el pie
## nunca se plantaria (medido: el pie barria junto al cuerpo, el personaje no
## avanzaba y se veia como pasitos). El esqueleto FISICO si sigue al cuerpo
## (ver `PoseMirror.follow_pelvis`), para que la malla quede pegada.
##
## Las UNICAS posiciones que se usan son las de los PIES, y van trasladadas al
## cuerpo por la diferencia de pelvis (`_objetivo_de_pie_en_cuerpo`).

## El cuerpo fisico cuyo bone_id coincide (mismo id que el animado).
func _cuerpo_de(id: int) -> PhysicalBone3D:
	for b in skeleton.bones:
		if b.get_bone_id() == id:
			return b
	return null


## La pose del HUESO en mundo a partir del cuerpo (deshace `body_offset`).
func _posicion_fisica(b: PhysicalBone3D) -> Vector3:
	var boff: Transform3D = b.get("body_offset")
	return (RagdollMotor.body_transform(b) * boff.affine_inverse()).origin


## Â¿El pie apoya en el suelo? Raycast desde el hueso del pie hacia abajo.
## La mascara 1 (mundo) ignora los propios huesos (capa 2). :v
func _pie_en_suelo(b: PhysicalBone3D) -> bool:
	if b == null:
		return false
	var mundo := get_world_3d()
	if mundo == null:
		return false
	var boff: Transform3D = b.get("body_offset")
	var p := (RagdollMotor.body_transform(b) * boff.affine_inverse()).origin
	var q := PhysicsRayQueryParameters3D.create(p, p + Vector3.DOWN * 0.18)
	q.collision_mask = 1
	q.collide_with_areas = false
	return not mundo.direct_space_state.intersect_ray(q).is_empty()


## Los grupos de cada hueso (para el motor: los brazos se relajan).
func _grupos() -> Dictionary:
	var out := {}
	for b in skeleton.bones:
		out[b.get_bone_id()] = rig_config.group_of(b.bone_name) if rig_config != null else ""
	return out


## Coloca los cuerpos fisicos en la pose global del esqueleto ANIMADO.
func _alinear_con_la_animacion() -> void:
	if physical_skel == null or animated_skel == null:
		return
	for b in skeleton.bones:
		var id := b.get_bone_id()
		if id < 0:
			continue
		# OJO (medido) â€” el cuerpo NO esta en el origen del hueso: esta a
		# MEDIA HUESO, y ese desplazamiento es el `body_offset` (en espacio
		# de hueso). Godot coloca el cuerpo como
		# `esqueleto * pose_del_hueso * body_offset`.
		#
		# Si se colocara en el origen del hueso, la cadena entera naceria
		# COMPRIMIDA (media hueso menos por eslabon) y los cuerpos se
		# solaparian: el solver los separaba a tiros y la pelvis saltaba
		# de 0,83 a 1,36 m en un frame (medido: el personaje se aplastaba
		# contra el suelo y el muelle de altura lo deformaba).
		var off: Transform3D = b.get("body_offset")
		var xf := animated_skel.global_transform \
			* animated_skel.get_bone_global_pose(id) * off
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


## Direccion al puntero en el marco del ESQUELETO ANIMADO, medida desde el
## hombro FISICO. ZERO si no hay direccion util. :v
##
## OJO (medido 2026-12-29): el maestro NO sigue al cuerpo. Restar el hombro
## del maestro a un punto del mundo da basura tras caminar (3,27 m de
## desfase). Por eso el vector se mide en MUNDO y solo se le aplica la
## ROTACION del maestro. :v
func _dir_puntero(lado: String) -> Vector3:
	if rig_config == null or animated_skel == null:
		return Vector3.ZERO
	var punto := _puntero_punto
	if Time.get_ticks_msec() / 1000.0 - _puntero_momento > 0.5:
		punto = _punto_de_mano_por_defecto()
	var cadena: Dictionary = rig_config.ik_arm_left if lado == "L" \
		else rig_config.ik_arm_right
	var raiz := animated_skel.find_bone(StringName(cadena.get("root", &"")))
	var hombro := global_position
	if raiz >= 0:
		hombro = animated_skel.global_transform \
			* animated_skel.get_bone_global_pose(raiz).origin
		var cuerpo := _cuerpo_de(raiz)
		if cuerpo != null:
			hombro = _posicion_fisica(cuerpo)
	var d := punto - hombro
	if d.length() < 0.05:
		return Vector3.ZERO
	return (animated_skel.global_transform.basis.inverse() * d).normalized()


## El PUNTERO avisa aqui (duck typing: `root.has_method("update_hand_targets")`).
##
## El punto es el que decide: con el raton pulsado el brazo se estira hacia
## el puntero; sin el, los brazos siguen el clip (la pose del IDLE).
## `body` = lo que golpeo el rayo (null si nada): el agarre puede ir a por el
## aunque la mano no llegue (ver `_intentar_agarre_al_pulsar`). :v
func update_hand_targets(world_point: Vector3, has_target: bool,
		body: Node3D = null) -> void:
	_puntero_punto = world_point
	_puntero_momento = Time.get_ticks_msec() / 1000.0
	_puntero_cuerpo = body if has_target else null


## El punto al que apuntan las manos cuando NO hay puntero: por delante
## de la camara, a la altura de los hombros.
func _punto_de_mano_por_defecto() -> Vector3:
	if camera_pivot == null:
		return global_position
	var cam := camera_pivot.global_position
	var fwd := -camera_pivot.global_transform.basis.z
	return cam + fwd * 0.35


## === AGARRE ============================================================
## Solo se agarra un RIGIDO (`RigidBody3D`, p.ej. las cajas). Antes valia
## cualquier `PhysicsBody3D`: el SUELO (StaticBody3D, capa 1 que entra en la
## mascara del area) pasaba el filtro y se podia pinear el escenario. :v
func _es_agarrable(body: Node3D) -> bool:
	if body == null or not (body is RigidBody3D):
		return false
	if physical_skel != null and body.get_parent() == physical_skel:
		return false
	return true


## Suelta el agarre de la mano `lado` (si lo habia): olvida el agarre, quita
## las excepciones de colision y LANZA la caja. (Con el muelle no hay joint
## que vaciar: al dejar de llamar a `_actualizar_agarre` la caja queda libre.) :v
func _soltar_mano(lado: String) -> void:
	if lado == "L":
		if not grabbing_arm_left:
			return
		grabbing_arm_left = false
		var caja_l := _agarrado_izq
		_agarrado_izq = null
		_agarre_manos["L"]["ok"] = false
		_soltar_caja(caja_l)
		return
	if not grabbing_arm_right:
		return
	grabbing_arm_right = false
	var caja_r := _agarrado_der
	_agarrado_der = null
	_agarre_manos["R"]["ok"] = false
	_soltar_caja(caja_r)


## Al SOLTAR: quita las exclusiones con el ragdoll y lanza el objeto hacia
## donde mira la camara (`THROW_SPEED`). Antes solo se soltaba (caia a los
## pies): no se podia aventar. :v
func _soltar_caja(caja: RigidBody3D) -> void:
	if caja == null or not is_instance_valid(caja) or not caja.is_inside_tree():
		return
	_excluir_colision(caja, false)
	if camera_pivot != null:
		var dir := (-camera_pivot.global_transform.basis.z).normalized()
		caja.linear_velocity = dir * THROW_SPEED
		caja.angular_velocity = Vector3.ZERO
		caja.sleeping = false


## Mientras se sostiene una caja, sus huesos y la caja NO chocan entre si: si
## no, al traerla a la mano empuja al propio ragdoll y la sujeta a tirones. :v
func _excluir_colision(caja: RigidBody3D, activar: bool) -> void:
	if caja == null or skeleton == null or not is_instance_valid(caja):
		return
	if not caja.is_inside_tree():
		return
	var cid := caja.get_rid()
	for b in skeleton.bones:
		var bid := b.get_rid()
		if activar:
			PhysicsServer3D.body_add_collision_exception(cid, bid)
			PhysicsServer3D.body_add_collision_exception(bid, cid)
		else:
			PhysicsServer3D.body_remove_collision_exception(cid, bid)
			PhysicsServer3D.body_remove_collision_exception(bid, cid)


## Agarre al PULSAR: se prueba por tres vias (en este orden):
##   1) lo que solapa el Area de la escena (radio 0.11, lo de siempre);
##   2) una esfera de rastreo en la MANO (`GRAB_RADIO_MANO`): el area de la
##      escena se quedaba corta (medido 2026-12-30: el area no tocaba la caja
##      tipica delante del personaje);
##   3) el objetivo del PUNTERO si es agarrable y esta a `AGARRE_ALCANCE` del
##      pecho. OJO (2026-12-30): ANTES se hacia `_acercar_caja` (teletransport
##      de la caja a la pinza); ahora se agarra DONDE ESTA y el muelle de
##      `_actualizar_agarre` la trae a la mano ("la mano jala el objeto"). :v
func _intentar_agarre_al_pulsar(lado: String) -> void:
	var area := l_grab_area if lado == "L" else r_grab_area
	if area != null:
		for cuerpo in area.get_overlapping_bodies():
			if _intentar_agarre(lado, cuerpo):
				return
	for cuerpo in _cuerpos_cerca_de_la_mano(lado):
		if _intentar_agarre(lado, cuerpo):
			return
	var objetivo := _puntero_cuerpo
	if _es_agarrable(objetivo) and _al_alcance_de_agarre(objetivo):
		_intentar_agarre(lado, objetivo)


## Punto del cuerpo (en su espacio LOCAL) mas cercano a `local`, por las
## cajas envolventes de sus CollisionShape3D. `local` si no hay formas. :v
func _punto_mas_cercano(caja: Node3D, local: Vector3) -> Vector3:
	var mejor := local
	var mejor_d := INF
	for c in caja.find_children("*", "CollisionShape3D", true, false):
		var cs := c as CollisionShape3D
		if cs == null or cs.shape == null:
			continue
		var aabb: AABB = WaterShapeTest.aabb_de(cs.shape)
		var p := cs.transform.affine_inverse() * local
		var q := p.clamp(aabb.position, aabb.end)
		var w := cs.transform * q
		var dist := w.distance_to(local)
		if dist < mejor_d:
			mejor_d = dist
			mejor = w
	return mejor


## Cuerpos agarrables dentro de `GRAB_RADIO_MANO` de la MANO del lado dado. :v
func _cuerpos_cerca_de_la_mano(lado: String) -> Array:
	var out: Array = []
	if physical_skel == null or skeleton == null:
		return out
	var mundo := get_world_3d()
	var hueso := skeleton.find_in_skeleton("hand.L" if lado == "L" else "hand.R")
	if mundo == null or hueso == null:
		return out
	var id := hueso.get_bone_id()
	if id < 0:
		return out
	var centro := (physical_skel.global_transform
		* physical_skel.get_bone_global_pose(id)).origin
	var forma := SphereShape3D.new()
	forma.radius = GRAB_RADIO_MANO
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = forma
	q.transform = Transform3D(Basis.IDENTITY, centro)
	q.collision_mask = 5
	q.collide_with_bodies = true
	q.collide_with_areas = false
	for r in mundo.direct_space_state.intersect_shape(q, 8):
		var c: Variant = r.get("collider")
		if c is Node3D and _es_agarrable(c as Node3D):
			out.append(c)
	return out


## El cuerpo esta a `AGARRE_ALCANCE` del pecho (distancia de centro a centro). :v
func _al_alcance_de_agarre(body: Node3D) -> bool:
	var origen := global_position
	if skeleton != null and rig_config != null:
		var pecho := skeleton.find_in_skeleton(rig_config.body_bone_name)
		if pecho != null:
			var boff: Transform3D = pecho.get("body_offset")
			origen = (RagdollMotor.body_transform(pecho) * boff.affine_inverse()).origin
	return origen.distance_to(body.global_position) <= AGARRE_ALCANCE


## Intenta agarrar `body` con la mano `lado` ("L"/"R"). Devuelve true si lo
## consiguio (ya habia click pulsado y el muelle no estaba ocupado).
##
## NO mueve la caja: se guarda el punto de la CAJA mas cercano a la palma (en
## el espacio local de la caja), la orientacion relativa caja/mano, y a partir
## de ahi `_actualizar_agarre` la lleva a la mano con un muelle. :v
func _intentar_agarre(lado: String, body: Node3D) -> bool:
	if not _es_agarrable(body) or rig_config == null or skeleton == null:
		return false
	var caja := body as RigidBody3D
	if lado == "L":
		if grabbing_arm_left or not active_arm_left or caja == _agarrado_der:
			return false
	else:
		if grabbing_arm_right or not active_arm_right or caja == _agarrado_izq:
			return false
	var hueso := _cuerpo_de_mano(lado)
	if hueso == null:
		return false
	var pose := _pose_de_cuerpo(hueso)
	var palma := pose * Vector3(0.0, AGARRE_PALMA, 0.0)
	var local := _punto_mas_cercano(caja, caja.global_transform.affine_inverse() * palma)
	var qrel := pose.basis.get_rotation_quaternion().inverse() \
		* caja.global_transform.basis.get_rotation_quaternion()
	var dat: Dictionary = _agarre_manos[lado]
	dat["local"] = local
	dat["qrel"] = qrel
	dat["palma_ant"] = palma
	dat["ok"] = false
	if lado == "L":
		grabbing_arm_left = true
		_agarrado_izq = caja
	else:
		grabbing_arm_right = true
		_agarrado_der = caja
	grabbed_object = body
	_excluir_colision(caja, true)
	return true


## Cuerpo fisico del hueso de la MANO (`hand.L` / `hand.R`), el que tira. :v
func _cuerpo_de_mano(lado: String) -> PhysicalBone3D:
	if skeleton == null:
		return null
	return skeleton.find_in_skeleton("hand.L" if lado == "L" else "hand.R")


## Pose (mundo) del HUESO a partir de su cuerpo fisico (deshace `body_offset`:
## el cuerpo esta a media hueso). :v
func _pose_de_cuerpo(b: PhysicalBone3D) -> Transform3D:
	var boff: Transform3D = b.get("body_offset")
	return RagdollMotor.body_transform(b) * boff.affine_inverse()


## Cada tick de fisica, para cada mano que sostiene algo: MUELLE del punto
## agarrado a la palma + PD de orientacion (ver la cabecera de === AGARRE).
##
##   F = m * (K*e - C*(v_punto - v_mano))          (tope: AGARRE_ACEL_MAX)
##   + gravedad compensada en el centro de masa    (la caja no pesa en la mano)
##   tau = m * (ROT_K*eje*ang - ROT_C*omega)
##
## Se aplica la fuerza EN EL PUNTO agarrado (`apply_force(F, r)`): si agarras
## una esquina, el par `r x F` la hace girar sola al levantarla. :v
func _actualizar_agarre(delta: float) -> void:
	if delta <= 0.0 or skeleton == null:
		return
	for lado in ["L", "R"]:
		var caja: RigidBody3D = _agarrado_izq if lado == "L" else _agarrado_der
		if caja == null:
			continue
		if not is_instance_valid(caja) or not caja.is_inside_tree():
			if lado == "L":
				_agarrado_izq = null
				grabbing_arm_left = false
			else:
				_agarrado_der = null
				grabbing_arm_right = false
			continue
		var hueso := _cuerpo_de_mano(lado)
		if hueso == null:
			continue
		var pose := _pose_de_cuerpo(hueso)
		var dat: Dictionary = _agarre_manos[lado]
		var palma := pose * Vector3(0.0, AGARRE_PALMA, 0.0)
		var v_mano := Vector3.ZERO
		if bool(dat["ok"]):
			v_mano = (palma - (dat["palma_ant"] as Vector3)) / delta
		dat["ok"] = true
		dat["palma_ant"] = palma
		var p := caja.global_transform * (dat["local"] as Vector3)
		var r := p - caja.global_position
		var v_p := caja.linear_velocity + caja.angular_velocity.cross(r)
		var m := caja.mass
		var F := m * (AGARRE_K * (palma - p) - AGARRE_C * (v_p - v_mano))
		F = F.limit_length(AGARRE_ACEL_MAX * m)
		caja.apply_force(F, r)
		caja.apply_central_force(Vector3.UP * (GRAVEDAD_MUNDO * m))
		# orientacion: la caja sigue a la mano como se agarro
		var q_des: Quaternion = pose.basis.get_rotation_quaternion() * (dat["qrel"] as Quaternion)
		var q_act := caja.global_transform.basis.get_rotation_quaternion()
		var qe := q_des * q_act.inverse()
		if qe.w < 0.0:
			qe = -qe
		var rot := Vector3(qe.x, qe.y, qe.z) * 2.0
		caja.apply_torque(m * (AGARRE_ROT_K * rot - AGARRE_ROT_C * caja.angular_velocity))


func _on_l_grab_area_body_entered(body: Node3D) -> void:
	_intentar_agarre("L", body)


func _on_r_grab_area_body_entered(body: Node3D) -> void:
	_intentar_agarre("R", body)


func _on_jump_timer_timeout() -> void:
	can_jump = true


## === UTILIDADES ========================================================
## Teletransporta el personaje: raiz + TODOS los cuerpos fisicos.
##
## Mover solo la raiz no sirve: los cuerpos se mueven desde el servidor de
## fisica, asi que lo que no se mueva ahi se queda donde estaba. El ancla
## es el HUESO "cuerpo", no la raiz (la raiz no sigue al ragdoll).
func teletransportar(destino: Vector3) -> void:
	var ancla := global_position
	if physical_bone_body != null:
		ancla = RagdollMotor.body_transform(physical_bone_body).origin
	var d := destino - ancla
	if d.length_squared() < 1e-10:
		return
	global_position += d
	for b in skeleton.bones:
		var xf := RagdollMotor.body_transform(b)
		xf.origin += d
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


## Corta toda la velocidad (para pruebas y para frenar al aterrizar).
func parar() -> void:
	if physical_bone_body == null:
		return
	physical_bone_body.linear_velocity = Vector3.ZERO
	physical_bone_body.angular_velocity = Vector3.ZERO


## Coloca al personaje DE PIE sobre el suelo.
##
## MEDIDO: la pose de la ANIMACION deja al personaje 0,5 m por encima de
## su propio origen (el clip del modelo mueve el hueso raiz), asi que al
## nacer queda flotando medio metro: el muelle de altura lo tira contra el
## suelo a 5,7 m/s y el golpe lo tumba (medido: el tronco acababa
## INVERTIDO, con la cabeza 0,5 m por debajo de la pelvis).
##
## Se baja el personaje (raiz + TODOS los cuerpos) hasta que el pie de la
## pose de animacion apoya en el suelo real. Es la misma referencia que
## usa el muelle de altura para calcular su objetivo, asi que despues de
## colocarse el muelle queda en equilibrio y no golpea al personaje.
func _colocar_en_el_suelo() -> void:
	if skeleton == null or rig_config == null:
		return
	var pelvis := skeleton.bone_of(rig_config.body_bone_name)
	if pelvis == null:
		return
	var suelo_y := _suelo_bajo_pelvis()
	if is_inf(suelo_y):
		return
	# El punto MAS BAJO de los COLLIDERS (no de los huesos).
	#
	# MEDIDO: el collider va a MEDIA HUESO (ody_offset), asi que su
	# fondo queda centimetros por DEBAJO del origen del hueso. Si se
	# calcula el apoyo con los origenes de los huesos, el collider del
	# pie nace DENTRO del suelo y el solver lo expulsa de una patada: el
	# pie gira 50 grados y se pone a girar a 13 rad/s (medido en el frame
	# 3) y de ahi viene que el personaje se vea "aguado".
	var min_y := _fondo_de_los_colliders()
	if is_inf(min_y):
		return
	var d := suelo_y - min_y
	print("[RagdollCharacter] colocar en el suelo: suelo_y=%.3f fondo_colliders=%.3f delta=%.3f" % [
		suelo_y, min_y, d])
	if absf(d) < 0.002:
		return
	_desplazar(Vector3(0.0, d, 0.0))


## El punto mas BAJO de todos los colliders del ragdoll (en mundo).
##
## Se lee del SERVIDOR de fisica (la transform del cuerpo) y de la forma
## de cada colision (el AABB local de la forma y su transform respecto al
## cuerpo, que es dato de la ESCENA y no cambia).
func _fondo_de_los_colliders() -> float:
	var min_y := INF
	for b in skeleton.bones:
		var xf := RagdollMotor.body_transform(b)
		if xf == Transform3D.IDENTITY:
			continue
		var local_min := INF
		for c in b.find_children("*", "CollisionShape3D", true, false):
			var cs := c as CollisionShape3D
			if cs == null or cs.shape == null:
				continue
			var local := cs.transform
			var aabb: AABB = WaterShapeTest.aabb_de(cs.shape)
			for i in 8:
				var esquina: Vector3 = aabb.get_endpoint(i)
				var mundo: float = (xf * local * esquina).y
				local_min = minf(local_min, mundo)
		print("[RagdollCharacter] collider %s: cuerpo.y=%.3f fondo=%.3f" % [
			String(b.bone_name), xf.origin.y, local_min])
		min_y = minf(min_y, local_min)
	return min_y


## Desplaza la raiz y TODOS los cuerpos fisicos (la raiz sola no mueve el
## ragdoll: los cuerpos viven en el servidor de fisica).
func _desplazar(d: Vector3) -> void:
	if d.length_squared() < 1e-10:
		return
	global_position += d
	for b in skeleton.bones:
		var xf := RagdollMotor.body_transform(b)
		xf.origin += d
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(b.get_rid(),
			PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


## === RESOLUCION DE NODOS ===============================================
## MAESTRO DE POSE sintetico: un `Skeleton3D` con los MISMOS huesos que el
## esqueleto fisico (nombres, padres, rest y ORDEN) pero SIN malla ni segunda
## instancia del GLB.
##
## Sustituye al nodo `Animated` cuando la escena ya no reproduce clips: la
## fuente de pose escribe la pose OBJETIVO aqui y el servo lleva los cuerpos
## fisicos a ella. El contrato se conserva tal cual:
##   * mismo orden de huesos -> los `bone_id` del fisico valen en el maestro;
##   * el nodo padre `MaestroPose` lleva el transform de la instancia del
##     modelo (el giro de 180 en Y), y el `Skeleton3D` queda con local
##     identidad -> `rotation.y` sigue siendo el yaw LOCAL (ver
##     `_actualizar_rumbo_del_cuerpo` y `_calibrar_rumbo`). :v
func _crear_maestro_de_pose() -> Skeleton3D:
	if physical_skel == null:
		return null
	var pose_padre := Node3D.new()
	pose_padre.name = "MaestroPose"
	add_child(pose_padre)
	pose_padre.global_transform = physical_skel.global_transform
	var sk := Skeleton3D.new()
	sk.name = "Skeleton3D"
	pose_padre.add_child(sk)
	var n := physical_skel.get_bone_count()
	# 1) todos los huesos (el nombre lo lee `find_bone` y el indice lo usan los
	#    `bone_id` de los `PhysicalBone3D`, que se copian en el mismo orden).
	for i in n:
		sk.add_bone(physical_skel.get_bone_name(i))
	# 2) jerarquia y rest (despues: un padre puede tener indice mayor).
	for i in n:
		sk.set_bone_parent(i, physical_skel.get_bone_parent(i))
		sk.set_bone_rest(i, physical_skel.get_bone_rest(i))
	sk.reset_bone_poses()
	return sk


func _buscar_esqueleto(prefijo: String) -> Skeleton3D:
	var n := get_node_or_null(prefijo)
	if n == null:
		return null
	return n.find_child("Skeleton3D", true, false) as Skeleton3D


func _buscar_de_clase(n: Node, clase: String) -> Node:
	for c in n.get_children():
		if c.is_class(clase):
			return c
		var r := _buscar_de_clase(c, clase)
		if r != null:
			return r
	return null


## Le pasa a la camara el hueso fisico de la CABEZA.
##
## El hueso se crea en runtime (o se authora en la escena), asi que la
## camara no puede encontrarlo sola por su nombre: sin esto se queda en el
## origen de la escena.
func _resolver_camara() -> void:
	if camera_pivot == null or rig_config == null or physical_skel == null:
		return
	var cabeza := skeleton.find_in_skeleton(rig_config.head_bone_name)
	if cabeza:
		camera_pivot.set("target_node", cabeza)
		camera_pivot.set("physical_skel", physical_skel)


## Busca los ShapeCast3D de suelo y las Area3D de agarre en los cuerpos.
func _resolver_colisiones_de_suelo() -> void:
	if rig_config == null:
		return
	var pie_l := skeleton.find_in_skeleton(rig_config.on_floor_left_bone_name)
	var pie_r := skeleton.find_in_skeleton(rig_config.on_floor_right_bone_name)
	if pie_l:
		on_floor_left = pie_l.find_child("OnFloorL", true, false) as ShapeCast3D
	if pie_r:
		on_floor_right = pie_r.find_child("OnFloorR", true, false) as ShapeCast3D
	var g_l := skeleton.find_in_skeleton(rig_config.grab_bone_left_name)
	var g_r := skeleton.find_in_skeleton(rig_config.grab_bone_right_name)
	if g_l:
		l_grab_area = g_l.find_child("LGrabArea", true, false) as Area3D
	if g_r:
		r_grab_area = g_r.find_child("RGrabArea", true, false) as Area3D
