extends PoseSource
class_name PoseSourceProcedural
## GENERADOR DE POSE PROCEDURAL: la pose sale del CODIGO.
##
## No hay clips: cada tick se parte del REPOSO del esqueleto, se colocan los
## huesos IK del modelo (`IK_Foot`, `IK_Knee`, `IK_Hand`, `IK_Elbow`) segun
## el estado del jugador y el `ResolverIK` escribe las rotaciones de las
## cadenas (piernas y brazos). Ver `docs/ragdoll/animacion_procedural.md`.
##
## CAPAS:
##   * Postura base  â€” respiracion, claviculas y brazos por ANGULOS (no por un
##                     punto al limite del alcance: medido 2026-12-29).
##   * Marcha        â€” fase por DESPLAZAMIENTO, apoyo explicito (`stance_of`),
##                     arco de vuelo, balanceo frontal + sway lateral de brazos,
##                     contragiro y balanceo lateral del pecho.
##   * Aire          â€” piernas recogidas al subir, brazos mas abiertos.
##   * Agacharse     â€” la cadera fisica baja (`intent.agachar_bajada`): la pose
##                     sube los objetivos de pie (rodillas dobladas) e inclina
##                     el pecho.
##   * Nado          â€” el cuerpo se tumba (`giro`), brazada y pataleo alternos.
##   * Sprint        â€” zancada/balanceo mayores e inclinacion adelante.
##   * Golpe         â€” offset de torso/brazos que decae.
##   * Agarre        â€” `IK_Hand` al puntero (direccion ya en espacio esqueleto,
##                     `intent.puntero_dir_*`), sustituye al estiron por servo.
##   * ResolverIK    â€” piernas y brazos con objetivo + polo.
##
## LO QUE NO HACE: la micro-red morfologica. La carga `RagdollCharacter`
## (que compone los 6 multiplicadores) y aqui solo llegan los 2 de la pose
## (`escalas[0]` = paso, `escalas[1]` = duty; ver `aplicar_escalas`). :v
##
## Contrato: escribe SOLO `set_bone_pose_*` del esqueleto ANIMADO; no toca
## cuerpos fisicos, joints, `body_offset` ni `RagdollMotor`. :v

## Zancada (paso) como fraccion del largo de pierna del rig.
##
## OJO (medido 2026-12-29): con 0.35 el paso era de 0.275 m y a 0.96 m/s salian
## 3.5 pasos/s ("pasitos"). 0.60 da 0.472 m y ~2.0 pasos/s (cadencia humana).
## 2026-12-30: la caminata pasa a 1.8 m/s (era 1.1) y el sprint a 4.0 (era 1.9).
## La pierna mide 0.786 y en reposo esta TIESA (`rest_len` 0.782): el alcance
## util sale de bajar la pelvis (`BAJADA_MARCHA`/`BAJADA_SPRINT`). Con 0.99 y
## 0.14 de bajada la pelvis bajaba 0.16 m y la rodilla iba doblada como en
## cuclillas (medido en foto 2026-12-30). 0.92 con 0.10 de bajada da paso
## 0.72 m, cadencia 2.5 pasos/s y ratio de pierna 0.99. :v
const PASO_FACTOR := 0.92
## Fraccion del ciclo en que el pie esta APOYADO (duty factor).
## 0.52 = doble apoyo chico (andar). Al correr baja a
## `DUTY * (1 - SPRINT_DUTY)` = 0.36: aparece fase de vuelo (correr).
const DUTY := 0.52
## Al SPRINTAR el paso se alarga y el apoyo se acorta:
##   paso_actual = _paso * lerp(1, SPRINT_PASO, _w_sprint)
##   duty        = DUTY * (1 - SPRINT_DUTY * _w_sprint)
## MEDIDO: con duty 0.36 y paso 1.20 m el pie recorre +-0.44 m desde la cadera
## (la pelvis baja 0.14 m -> ratio de pierna 0.99) y a 4.0 m/s la cadencia es
## 3.0 pasos/s. Bajar duty es lo que deja alargar la zancada sin forzar la
## rodilla: el cuerpo avanza en el vuelo. :v
const SPRINT_PASO := 1.66
const SPRINT_DUTY := 0.30
## Altura del arco de vuelo como fraccion del largo de pierna.
const ALTURA_PASO_FACTOR := 0.13
## Al CORRER el arco de vuelo se duplica (0.10 -> 0.20 m): zancada larga con
## arco bajo se ve como patinaje; con el pie alto se ven las piernas. :v
const ALTURA_SPRINT := 1.0
## Suavizado del peso de marcha (s): arrancar/parar no da tiron.
const TAU_MARCHA := 0.18
## Al SALTAR la marcha se apaga casi de golpe (s): seguir con la zancada
## 0.18 s en el aire deja la pierna estirada a media zancada y el salto sale
## aplastado (medido 2026-12-30: subia 0.35 m en vez de ~1). :v
const TAU_MARCHA_SALTO := 0.03
## Por debajo de esta rapidez horizontal no se camina (m/s).
const UMBRAL_VELOCIDAD := 0.12
## Peso de marcha a partir del cual el apoyo es por FASE (si no, los dos pies).
const UMBRAL_APOYO := 0.5
## Frecuencia de la respiracion en reposo (Hz).
const RESP_HZ := 0.25
## Grados de respiracion (pecho) en reposo.
const RESP_GRADOS := 0.8

## --- PIE (orientacion de la PLANTA; grados, + = puntera abajo) -------------
## El `ResolverIK` solo orienta thigh y shin: el hueso del pie (`foot.L/R`,
## el extremo de la cadena) se quedaba con la rotacion de REPOSO respecto a
## la espinilla. Al doblarse la rodilla en el vuelo el pie apuntaba para
## atras y el servo tenia que girarlo hasta 148,9 grados (medido en el
## playground 2026-12-30). Ahora se le da una orientacion GLOBAL en el marco
## del esqueleto: planta plana en apoyo, puntera abajo al despegar y
## dorsiflexion justo antes de apoyar. :v
## Puntera abajo en la MITAD del vuelo (el maximo del balanceo del pie).
## El pitch ARRANCA en 0 al despegar y TERMINA en `PIE_PITCH_ANTES` al apoyar:
## empezar en 26 hacia un SALTO de 26 grados en el objetivo justo al levantar
## el pie (medido 2026-12-30). :v
const PIE_PITCH_VUELO := 26.0
## Al CORRER la puntera baja mas en el vuelo (26 -> 39 grados): el pie
## despega con la planta mirando atras, como en una carrera. :v
const PIE_PITCH_SPRINT := 0.5
## Puntera arriba justo antes de apoyar (s = 1 del vuelo).
const PIE_PITCH_ANTES := -6.0
## Puntera abajo en el aire (salto/caida).
const PIE_PITCH_AIRE := 14.0

## --- MICRO-RED (P4): ESCALAS que le tocan a la POSE -------------------------
## `RagdollCharacter` compone las 6 escalas de la micro-red
## (`MicroRedMorfologica`: 4 en metros de la locomocion + estas 2 de la pose)
## y le pasa solo las suyas. `1.0` = los valores de siempre (los defaults).
## Orden y rangos en `docs/ragdoll/micro_red_bolsillo.md` (§8): [paso, duty]. :v
var escalas := PackedFloat32Array([1.0, 1.0])
## Limites de cada multiplicador (0.6..1.5 = los del plan).
const ESCALA_MIN := 0.6
const ESCALA_MAX := 1.5

## --- SECUNDARIOS: DEDOS (huesos SIN cuerpo) --------------------------------
## `PoseMirror` copia la pose LOCAL de los huesos sin cuerpo del maestro: si
## no se escriben, los dedos se quedan en REPOSO (mano abierta y tiesa
## siempre). Aqui se les da:
##   * DOBLADO: relajado (nunca rectos) y cerrados al AGARRAR.
##   * RETARDO (spring-lag): el dedo se queda atras cuando la mano gira.
## Eje de doblado: sale de la GEOMETRIA de la mano, no de un eje fijo.
## MEDIDO en shiba_V2.glb (2026-12-30):
##   * la PALMA mira ABAJO en la T-pose (los dedos se doblan hacia -Y en el
##     nudillo) -> en el hueso de la mano es +X local (L) / -X local (R);
##   * en los dedos la flexion es sobre el X local (no el Z: el Z de la
##     falange es la normal de la palma, girar ahi los abre/cierra de LADO);
##   * en el PULGAR el eje no coincide con el de los dedos (su cadena va
##     diagonal).
## Por eso el eje se calcula POR HUESO: `(Y local = direccion) x (normal de
## la palma en el marco local del hueso)`; girar +grados mueve la punta hacia
## la palma. Vale igual para dedos y pulgar. :v
## Angulo de cada falange con la mano relajada (grados).
const DEDO_RELAJADO := 8.0
## Angulo de cada falange con la mano CERRADA (agarre).
const DEDO_AGARRE := 55.0
## Los metacarpianos (`palm.*`) y el pulgar NO se doblan como una falange:
## con 55 grados los metacarpianos plegaban la PALMA entera (la mano parecia
## una bola de papel). Se escala el cierre por familia. :v
const CIERRE_PALM := 0.18
const CIERRE_THUMB := 0.75
## Rapidez con la que se abre/cierra la mano (1/s).
const DEDO_TAU_CIERRE := 0.06
## Retardo: segundos de "inercia" (angulo = omega_del_padre * esto).
const SEC_LAG_ESCALA := 0.06
## Suavizado del retardo (s) y tope (grados).
const SEC_LAG_TAU := 0.09
const SEC_LAG_MAX := 25.0
## Prefijos de hueso que son dedos de la MANO (cierran con el agarre).
## `palm` = metacarpianos.
const DEDO_TOKENS := ["palm", "f_index", "f_middle", "f_ring", "f_pinky", "thumb"]
## Prefijos de hueso que solo llevan RETARDO (sin cierre): dedos del PIE y,
## si el modelo los trae, cola/orejas (el Shiba no trae ni cola ni orejas:
## medido en shiba_V2.glb, 77 huesos). El eje del retardo sale del movimiento
## del padre, asi que no hace falta adivinar el eje de doblado. :v
const SEC_LAG_TOKENS := ["toe", "tail", "cola", "ear", "oreja"]

## --- BRAZOS: postura por ANGULOS (grados, marco del personaje) -----------
## 2026-12-30: los 4 numeros de la postura de REPOSO se tomaron de la pose
## `idle` del AUTOR del modelo (`shiba.bbmodel`, animacion `idle`). Convencion
## medida: el bbmodel compone euler **ZYX** y la keyframe se SUMA a la base del
## hueso -> upper_armL = base(-163.5, 83.4, 166.9) + kf(68.0, -48.1, 64.9)
## deja el brazo a **35.6 grados de la vertical** en el plano LATERAL (sin
## antepulsion) y el codo a **13.5** (22.1 de cierre). Antes: 24 / 5 / 15 / 15
## -> brazo mas pegado y antebrazo 20 grados ADELANTE (en perfil la mano iba
## por delante del muslo y el usuario veia los hombros caidos y "los brazos
## rotos"). :v
const BRAZO_ABD := 35.6
## Antepulsion del hombro: 0, el brazo cuelga en el plano lateral (pose idle).
const BRAZO_FLEX := 0.0
## Flexion extra del antebrazo (grados). 0: la del autor va en `BRAZO_CIERRE`.
const BRAZO_CODO := 0.0
## Cuanto CIERRA el antebrazo hacia la vertical respecto del brazo (grados):
## 35.6 - 22.1 = 13.5 grados de vertical, como el `idle` del autor.
const BRAZO_CIERRE := 22.1
## Amplitud del balanceo frontal al andar (grados de hombro).
const BRAZO_SWING := 13.0
## Extra de balanceo al CORRER (grados): el hombro va de ~-27 a +40. Antes
## corria con los brazos casi quietos (13 grados) y se veia patetico. :v
const BRAZO_SWING_SPRINT := 24.0
## Antepulsion extra del hombro al correr (el brazo va algo adelante).
const BRAZO_FLEX_SPRINT := 8.0
## Flexion del CODO al correr (grados, se suma a BRAZO_CODO): el antebrazo
## va recogido (~70 de codo) y acompana el balanceo del hombro. :v
const CODO_SPRINT := 55.0
## Balanceo LATERAL (grados de abduccion) al andar.
const BRAZO_SWAY := 3.0
## Separacion lateral (m) de cada mano respecto al puntero cuando agarra:
## las dos apuntando al MISMO punto se solapaban en un bulto. :v
const MANO_SEPARACION := 0.08
## Elevacion de la clavicula (grados, negativa = depresion).
## 2026-12-30: se probo ELEVARLA 12 y 40 grados para levantar el hombro
## ("hombros caidos, parece que tuviera los brazos rotos") y NO CAMBIA NADA:
## la hombrera (manga) esta pesada al `upper_arm`, no a `shoulder.L`, y la
## clavicula no tiene cuerpo fisico -> su pose solo mueve el hueso en el
## esqueleto. Se queda en 0 (rest, como en el `idle` del autor). La palanca
## REAL del hombro es `BRAZO_ABD`. :v
const CLAVICULA_ELEVACION := 0.0
## Proyeccion de la clavicula hacia adelante (grados). Con 5 el hombro iba
## hacia delante (postura encorvada); 2 lo deja al costado. :v
const CLAVICULA_PROTRACCION := 2.0

## OJO: ya NO hay "twist" fijo del brazo. Existia un giro interno 40/20/20 que
## hacia mirar al cuerpo la palma IZQUIERDA, pero estaba calibrado sobre un
## supuesto equivocado (se creia que su palma miraba a -Z local). Ahora el roll
## de la mano lo resuelve `_orientar_manos` desde la geometria. :v

## --- TORSO ----------------------------------------------------------------
## Contragiro del pecho al andar (grados).
## MEDIDO (2026-12-30): con 3 y roll 2 el tronco (que ahora va anclado a la
## pose) se notaba moverse; el usuario pidio "mucha mas estabilidad" -> 1 y
## 0.6 (apenas visible, solo para que no este rigido). :v
const TORSO_YAW := 1.0
## Balanceo lateral del pecho al andar (grados).
const TORSO_ROLL := 0.6
## Inclinacion adelante al sprintar (grados). Con 5 no se leia como correr;
## 10 es lo que se inclina un corredor (la camara en 1a persona solo se
## adelanta ~9 cm, y el peso `_w_sprint` lo suaviza). :v
const TORSO_SPRINT := 10.0
## Contragiro / balanceo extra del pecho al CORRER (grados): el hombro
## acompania el braceo. De andar se queda en los de siempre (estabilidad). :v
const TORSO_YAW_SPRINT := 2.5
const TORSO_ROLL_SPRINT := 1.2
## Inclinacion adelante agachado (grados). MEDIDO 2026-12-30: con 16 el
## agachado "apenas se notaba"; 32 da la postura de agacharse de verdad.
const TORSO_AGACHAR := 32.0
## Inclinacion adelante en el AIRE (al subir) y en el ATERRIZAJE (grados).
const TORSO_AIRE := 8.0
const TORSO_ATERRIZAJE := 10.0
## Inclinacion ATRAS al recibir un golpe (grados).
const TORSO_GOLPE := 18.0
## LEAN POR MIRADA (grados al pitch de referencia, `intent.pitch_norm` +-1 =
## +-30 grados de camara): mirar ABAJO inclina el torso hacia delante y mirar
## ARRIBA lo echa atras. El pedido (2026-12-30): *"debe inclinarse ligeramente
## hacia delante desde el torso si mira hacia abajo y atras si mira hacia
## arriba"*. 12 grados mueven la cabeza (0.28 m sobre el pecho) 5.8 cm: se ve
## sin marear en 1a persona. Va en la POSE (y no en `_aplicar_lean`, que solo
## tocaba pelvis y cabeza y con 2 grados era invisible). :v
const TORSO_LEAN_MIRAR := 12.0

## --- AIRE / NADO / GOLPE --------------------------------------------------
## Recogida de piernas al SUBIR en el salto (fraccion del largo de pierna).
## Antes 0.12 (0.09 m): con el salto de 1 m se veia tieso.
const AIRE_RECOGER := 0.20
## Ligera flexion de piernas al CAER (preparadas para amortiguar).
const AIRE_RECOGER_CAIDA := 0.06
## Abduccion extra de brazos en el AIRE (grados). Con la base de 35.6 (pose
## del autor) 10 ya abre bastante; 16 la dejaba en A-pose.
const AIRE_BRAZO_ABD := 10.0
const AIRE_BRAZO_FLEX := 10.0
## Antepulsion extra de brazos al SUBIR (grados; se suma con el impulso).
const AIRE_BRAZO_SUBE := 12.0
## Flexion extra del codo en el aire (grados).
const AIRE_CODO := 8.0
## Suavizado del peso de AGACHARSE (s).
const AGACHAR_TAU_POSE := 0.10
## Tumbado del cuerpo al nadar (grados desde la vertical).
const NADO_TUMBO := 70.0
## Frecuencia de la brazada (Hz).
const NADO_BRAZADA_HZ := 0.7
## Frecuencia del pataleo (Hz).
const NADO_PATALEO_HZ := 1.4
## Amplitud del pataleo (fraccion del largo de pierna).
const NADO_PATALEO := 0.07

var _resolver: ResolverIK
var _rest_local: Array[Transform3D] = []
var _id_pecho := -1
var _id_pelvis := -1
var _pivote_pelvis := Vector3.ZERO

## Lado ("L"/"R") -> datos de la pierna.
var _piernas := {}
## Lado ("L"/"R") -> datos del brazo.
var _brazos := {}
## Dedos (huesos sin cuerpo de la mano): lista de dicts con id/rest/lag.
var _secundarios: Array = []
## id de hueso IK -> inversa de la transformada GLOBAL de reposo de su padre.
var _inv_padre_ik := {}

var _largo_pierna := 0.786
var _largo_brazo := 0.589
var _paso := 0.275
var _altura_paso := 0.086
## Caida de pelvis y media zancada del ultimo tick (para `alcance_pierna`).
var _caida_ultima := 0.0
var _media_ultima := 0.0

var _phi := 0.0
## Duty del tick (apoyado/ciclo): `_duty_v()` escalado por la micro-red y
## acortado al correr (`SPRINT_DUTY`). Lo leen el apoyo, los pies y `_orientar_pies`. :v
var _duty_actual := 0.5
var _w_marcha := 0.0
var _w_aire := 0.0
## 0..1 del peso de aire: cuanto se esta CAYENDO (para los pies en `_orientar_pies`).
var _aire_baj := 0.0
var _w_agachar := 0.0
var _w_sprint := 0.0
var _w_nado := 0.0
var _golpe := 0.0
var _apoyo := {"L": true, "R": true}
var _t := 0.0
var _listo := false
var _avisado_ik := false


func setup(p_rig: RagdollRig, p_animated_skel: Skeleton3D, p_root_node: Node) -> void:
	rig = p_rig
	animated_skel = p_animated_skel
	root_node = p_root_node
	_listo = false
	_phi = 0.0
	_duty_actual = 0.5
	_w_marcha = 0.0
	_w_aire = 0.0
	_w_agachar = 0.0
	_w_sprint = 0.0
	_w_nado = 0.0
	_golpe = 0.0
	_t = 0.0
	_piernas.clear()
	_brazos.clear()
	_secundarios.clear()
	_inv_padre_ik.clear()
	_rest_local.clear()
	if rig == null or animated_skel == null:
		return
	var n := animated_skel.get_bone_count()
	for i in n:
		_rest_local.append(animated_skel.get_bone_rest(i))
	_id_pelvis = animated_skel.find_bone(rig.body_bone_name)
	if _id_pelvis >= 0:
		_pivote_pelvis = animated_skel.get_bone_global_rest(_id_pelvis).origin
	_id_pecho = _hueso_pecho()
	_resolver = ResolverIK.new()
	_resolver.setup(animated_skel, rig)
	if _resolver.cadenas.is_empty() and not _avisado_ik:
		_avisado_ik = true
		push_warning("[PoseSourceProcedural] el rig no trae huesos IK: la pose saldra en reposo (T-pose)")
	for lado in ["L", "R"]:
		var lc := String(lado).to_lower()
		# --- pierna ------------------------------------------------------
		var dp: Dictionary = rig.ik_leg_left if lado == "L" else rig.ik_leg_right
		var pierna := {
			"raiz": animated_skel.find_bone(StringName(dp.get("root", &""))),
			"medio": animated_skel.find_bone(StringName(dp.get("mid", &""))),
			"extremo": animated_skel.find_bone(StringName(dp.get("end", &""))),
			"ik_foot": animated_skel.find_bone(rig.ik_bone("foot_" + lc)),
			"ik_knee": animated_skel.find_bone(rig.ik_bone("knee_" + lc)),
		}
		if int(pierna["raiz"]) >= 0 and int(pierna["medio"]) >= 0 \
				and int(pierna["extremo"]) >= 0:
			var r := animated_skel.get_bone_global_rest(int(pierna["raiz"])).origin
			var m := animated_skel.get_bone_global_rest(int(pierna["medio"])).origin
			var e := animated_skel.get_bone_global_rest(int(pierna["extremo"])).origin
			pierna["rest_cadera"] = r
			pierna["rest_pie"] = e
			pierna["l1"] = r.distance_to(m)
			pierna["l2"] = m.distance_to(e)
			pierna["largo"] = r.distance_to(m) + m.distance_to(e)
			_largo_pierna = float(pierna["largo"])
			_piernas[lado] = pierna
			_registrar_ik(int(pierna["ik_foot"]))
			_registrar_ik(int(pierna["ik_knee"]))
		# --- brazo -------------------------------------------------------
		var db: Dictionary = rig.ik_arm_left if lado == "L" else rig.ik_arm_right
		var brazo := {
			"raiz": animated_skel.find_bone(StringName(db.get("root", &""))),
			"medio": animated_skel.find_bone(StringName(db.get("mid", &""))),
			"extremo": animated_skel.find_bone(StringName(db.get("end", &""))),
			"ik_hand": animated_skel.find_bone(rig.ik_bone("hand_" + lc)),
			"ik_elbow": animated_skel.find_bone(rig.ik_bone("elbow_" + lc)),
		}
		if int(brazo["raiz"]) >= 0 and int(brazo["medio"]) >= 0 \
				and int(brazo["extremo"]) >= 0:
			var hr := animated_skel.get_bone_global_rest(int(brazo["raiz"])).origin
			var hm := animated_skel.get_bone_global_rest(int(brazo["medio"])).origin
			var he := animated_skel.get_bone_global_rest(int(brazo["extremo"])).origin
			brazo["rest_hombro"] = hr
			brazo["l1"] = hr.distance_to(hm)
			brazo["l2"] = hm.distance_to(he)
			brazo["largo"] = hr.distance_to(hm) + hm.distance_to(he)
			brazo["signo"] = 1.0 if hr.x >= 0.0 else -1.0
			# La clavicula es el padre del hombro SI no es ya un hueso de la
			# columna (si el modelo no tiene clavicula, el padre es el pecho y
			# rotarlo ahi seria doblar el torso entero).
			var clav := animated_skel.get_bone_parent(int(brazo["raiz"]))
			if clav >= 0 and rig.group_of(animated_skel.get_bone_name(clav)) == "column":
				clav = -1
			brazo["clavicula"] = clav
			_largo_brazo = float(brazo["largo"])
			_brazos[lado] = brazo
			_registrar_ik(int(brazo["ik_hand"]))
			_registrar_ik(int(brazo["ik_elbow"]))
	# --- secundarios: dedos (mano) y dedos del pie / otros (solo retardo) ---
	# Normal de la palma en REPOSO (mundo). MEDIDO en shiba_V2.glb:
	# la cadena de dedos se dobla hacia ABAJO (-Y) en la T-pose (flexion de
	# nudillo: metacarpiano (0.98,-0.08,0.19) -> falange (0.94,-0.32,0.16)) ->
	# en la T-pose la palma mira ABAJO. En el hueso de la mano eso es su
	# +X local en la IZQUIERDA (X = (0,-1,0.07)) y su -X en la DERECHA
	# (X = (0,+1,-0.07)). (Antes se tomo el +Z local, que en la T-pose mira
	# ADELANTE: los dedos cerraban de lado y el puno salia retorcido.) :v
	var palma_mundo := {}
	for lado_p in ["L", "R"]:
		var h := animated_skel.find_bone("hand." + String(lado_p))
		if h < 0:
			continue
		var s_p: float = 1.0 if lado_p == "L" else -1.0
		palma_mundo[lado_p] = animated_skel.get_bone_global_rest(h).basis.x.normalized() * s_p
	for i in n:
		var bn := animated_skel.get_bone_name(i)
		var es_dedo := false
		var cierra := false
		for tok in DEDO_TOKENS:
			if bn.begins_with(String(tok)):
				es_dedo = true
				cierra = true
				break
		if not es_dedo:
			for tok in SEC_LAG_TOKENS:
				if bn.begins_with(String(tok)):
					es_dedo = true
					break
		if not es_dedo:
			continue
		var lado_d := ""
		if bn.ends_with(".L"):
			lado_d = "L"
		elif bn.ends_with(".R"):
			lado_d = "R"
		if lado_d == "":
			continue
		# Eje de cierre LOCAL: (Y local = direccion del hueso) x (normal de la
		# palma en el marco del hueso). Girar +grados sobre ese eje mueve la
		# punta hacia la palma; vale igual para dedos y PULGAR. :v
		var eje_c := Vector3(0.0, 0.0, -1.0)
		var factor_c := 1.0
		if cierra:
			if palma_mundo.has(lado_d):
				var g_rest := animated_skel.get_bone_global_rest(i)
				var pn_loc: Vector3 = (g_rest.basis.inverse()
					* (palma_mundo[lado_d] as Vector3)).normalized()
				var a := Vector3.UP.cross(pn_loc)
				if a.length_squared() > 0.0001:
					eje_c = a.normalized()
			if bn.begins_with("palm"):
				factor_c = CIERRE_PALM
			elif bn.begins_with("thumb"):
				factor_c = CIERRE_THUMB
		_secundarios.append({
			"id": i,
			"lado": lado_d,
			"cierra": cierra,
			"eje": eje_c,
			"factor": factor_c,
			"padre": animated_skel.get_bone_parent(i),
			"rest": animated_skel.get_bone_rest(i).basis.get_rotation_quaternion(),
			"cierre": 0.0,
			"lag": Vector3.ZERO,
			"prev_padre": Quaternion.IDENTITY,
			"prev_ok": false,
		})
	_paso = PASO_FACTOR * _esc(0) * _largo_pierna
	_altura_paso = ALTURA_PASO_FACTOR * _largo_pierna


## El pecho es el primer ANCESTRO del hombro que es de la columna (`group_of`
## "column"). Antes se tomaba el padre directo del hombro, que en el Shiba es
## la CLAVICULA `shoulder.L`: la respiracion iba a la clavicula y el pecho no
## se movia (medido 2026-12-29). :v
func _hueso_pecho() -> int:
	if rig == null or animated_skel == null:
		return -1
	var db: Dictionary = rig.ik_arm_left
	var hr := animated_skel.find_bone(StringName(db.get("root", &"")))
	if hr < 0:
		return -1
	var p := animated_skel.get_bone_parent(hr)
	while p >= 0:
		if rig.group_of(animated_skel.get_bone_name(p)) == "column":
			return p
		p = animated_skel.get_bone_parent(p)
	return -1


func _registrar_ik(bone_id: int) -> void:
	if bone_id < 0 or _inv_padre_ik.has(bone_id):
		return
	var padre := animated_skel.get_bone_parent(bone_id)
	var g := Transform3D.IDENTITY
	if padre >= 0:
		g = animated_skel.get_bone_global_rest(padre)
	_inv_padre_ik[bone_id] = g.affine_inverse()


## escribe la posicion (en espacio del esqueleto) de un hueso IK. :v
func _poner_ik(bone_id: int, pos_skel: Vector3) -> void:
	if bone_id < 0 or animated_skel == null:
		return
	var inv: Transform3D = _inv_padre_ik.get(bone_id, Transform3D.IDENTITY)
	animated_skel.set_bone_pose_position(bone_id, inv * pos_skel)


## Aplica una rotacion `R` (en el marco de REPOSO del esqueleto: X lateral,
## Y arriba, Z adelante) al hueso `id`, escribiendo la rotacion local. :v
func _rotar_en_global(id: int, R: Basis) -> void:
	if id < 0 or animated_skel == null:
		return
	var g_hijo := animated_skel.get_bone_global_rest(id).basis
	var padre := animated_skel.get_bone_parent(id)
	var g_padre := Basis.IDENTITY
	if padre >= 0:
		g_padre = animated_skel.get_bone_global_rest(padre).basis
	var local := g_padre.inverse() * R * g_hijo
	animated_skel.set_bone_pose_rotation(id, local.get_rotation_quaternion())


## Direccion de un segmento de brazo a partir de dos angulos (grados):
## `abd` = abduccion respecto a la vertical (hacia el lado `signo`),
## `flex` = antepulsion (hacia +Z delante). Devuelve el vector unitario. :v
func _dir_brazo(signo: float, abd: float, flex: float) -> Vector3:
	var b_abd := Basis(Vector3(0.0, 0.0, 1.0), signo * deg_to_rad(abd))
	var b_flex := Basis(Vector3(1.0, 0.0, 0.0), -deg_to_rad(flex))
	return (b_flex * b_abd * Vector3.DOWN).normalized()


## Gira un punto de reposo respecto a la pelvis (tumbado del nado). :v
func _girar(p: Vector3, giro: Basis, pivote: Vector3) -> Vector3:
	if giro == Basis.IDENTITY:
		return p
	return pivote + giro * (p - pivote)


## Devuelve TODO el esqueleto a su reposo (para no arrastrar rotaciones del
## tick anterior). :v
func _reset_pose() -> void:
	var n := mini(_rest_local.size(), animated_skel.get_bone_count())
	for i in n:
		var t := _rest_local[i]
		animated_skel.set_bone_pose_position(i, t.origin)
		animated_skel.set_bone_pose_rotation(i, t.basis.get_rotation_quaternion())


func _ciclo_dist() -> float:
	return 2.0 * _paso


## Multiplicador i (clampado a ESCALA_MIN..ESCALA_MAX). :v
func _esc(i: int) -> float:
	if i < 0 or i >= escalas.size():
		return 1.0
	return clampf(escalas[i], ESCALA_MIN, ESCALA_MAX)


## Aplica las 2 escalas de la POSE que salen de la micro-red
## (`RagdollCharacter.aplicar_escalas_morfo`): [paso, duty]. Recalcula
## `_paso`; `_altura_paso` NO se escala (ya es fraccion del largo de pierna).
## Sin red, `escalas` = todo 1.0. :v
func aplicar_escalas(e: PackedFloat32Array) -> void:
	if e.size() < 2:
		return
	escalas = PackedFloat32Array([
		clampf(e[0], ESCALA_MIN, ESCALA_MAX), clampf(e[1], ESCALA_MIN, ESCALA_MAX)])
	_paso = PASO_FACTOR * _esc(0) * _largo_pierna
	_altura_paso = ALTURA_PASO_FACTOR * _largo_pierna


func _duty_v() -> float:
	return clampf(DUTY * _esc(1), 0.35, 0.80)


## ALCANCE DE LA PIERNA que MANDA el ciclo actual (analitico, SIN depender del
## muestreo): ratio = distancia(cadera, pie en su punto mas lejano) / (l1+l2).
## El punto mas estirado es el extremo del APOYO (desplazamiento = media
## zancada, arco de vuelo 0).
##   * 1.0    = pierna recta del todo
##   * >0.999 = el `ResolverIK` RECORTA el objetivo (no llega)
## Es la metrica con la que el banco de la micro-red mide si la caida de la
## pelvis (`caida_pelvis` = bajada de marcha + agachado) esta bien
## proporcionada al cuerpo: se pide conservar el ratio de la referencia. :v
func alcance_pierna() -> float:
	if animated_skel == null:
		return 0.0
	var max_r := 0.0
	for lado in ["L", "R"]:
		var dat: Dictionary = _piernas.get(lado, {})
		if dat.is_empty():
			continue
		var largo := float(dat.get("largo", 0.0))
		if largo <= 0.0001:
			continue
		var rest_len: float = (dat["rest_pie"] as Vector3).distance_to(dat["rest_cadera"])
		var d := maxf(0.0, rest_len - _caida_ultima)
		max_r = maxf(max_r, sqrt(d * d + _media_ultima * _media_ultima) / largo)
	return max_r


func update(delta: float, intent: PoseIntent) -> void:
	if animated_skel == null or rig == null or intent == null:
		return
	_t += delta
	_reset_pose()

	# --- pesos de estado (suavizados) --------------------------------------
	var a := 1.0 - exp(-delta / maxf(TAU_MARCHA, 0.001))
	_w_aire = lerpf(_w_aire, 1.0 if (not intent.en_suelo and not intent.en_agua) else 0.0, a)
	_w_nado = lerpf(_w_nado, 1.0 if intent.en_agua else 0.0, a)
	_w_agachar = lerpf(_w_agachar,
		1.0 if (intent.agachado and intent.en_suelo) else 0.0,
		1.0 - exp(-delta / maxf(AGACHAR_TAU_POSE, 0.001)))
	_w_sprint = lerpf(_w_sprint,
		1.0 if (intent.esprintando and intent.en_suelo) else 0.0, a)
	# duty del tick: al correr el apoyo se ACORTA (fase de vuelo) y por eso
	# el paso se puede alargar sin sacar la pierna de su alcance. :v
	_duty_actual = clampf(_duty_v() * (1.0 - SPRINT_DUTY * _w_sprint), 0.25, 0.80)
	_golpe = maxf(0.0, _golpe - delta * 2.5)
	if intent.golpe_fuerza > _golpe:
		_golpe = clampf(intent.golpe_fuerza, 0.0, 1.0)

	# --- velocidad de marcha (en el marco del esqueleto) -----------------
	var vel_esq: Vector3 = animated_skel.global_transform.basis.inverse() * intent.velocidad
	vel_esq.y = 0.0
	var rapidez := maxf(vel_esq.length(), intent.rapidez)
	var dir_marcha := Vector3.ZERO
	if vel_esq.length() > 0.05:
		dir_marcha = vel_esq.normalized()
	elif intent.dir_movimiento.length_squared() > 0.001:
		var d2: Vector3 = animated_skel.global_transform.basis.inverse() * intent.dir_movimiento
		d2.y = 0.0
		if d2.length() > 0.05:
			dir_marcha = d2.normalized()

	# --- fase: AVANZA CON EL DESPLAZAMIENTO, no con el tiempo -----------
	var quiere_marchar := intent.en_suelo and not intent.en_agua \
		and rapidez > UMBRAL_VELOCIDAD
	# En SALTO la zancada se CORTA de golpe: la marcha se apagaba con su TAU
	# (0.18 s) y la pose seguia "andando" en el aire. :v
	var a_marcha := 1.0 - exp(-delta / (TAU_MARCHA_SALTO if intent.en_salto else TAU_MARCHA))
	_w_marcha = lerpf(_w_marcha, 1.0 if quiere_marchar else 0.0, a_marcha)
	var paso_actual := _paso * lerpf(1.0, SPRINT_PASO, _w_sprint)
	if quiere_marchar:
		_phi = fposmod(_phi + rapidez * delta / maxf(2.0 * paso_actual, 0.01), 1.0)

	# --- apoyo explicito de cada pie --------------------------------------
	for lado in ["L", "R"]:
		var p := fposmod(_phi + (0.5 if lado == "R" else 0.0), 1.0)
		var en_apoyo := true
		if quiere_marchar and _w_marcha > UMBRAL_APOYO:
			en_apoyo = p < _duty_actual
		# En SALTO no hay apoyo: si se anclara el pie al suelo, el teleport del
		# salto subiria el cuerpo con los pies clavados (medido 2026-12-29:
		# la pelvis solo subia 0,03 m a los 20 frames). :v
		_apoyo[lado] = en_apoyo and intent.en_suelo and not intent.en_agua \
			and not intent.en_salto

	# --- alcance de la pierna (metrica de la micro-red; ver `alcance_pierna`)
	_caida_ultima = clampf(intent.caida_pelvis, -0.10, 0.65) if not intent.en_agua else 0.0
	_media_ultima = _duty_actual * paso_actual * _w_marcha
	# Aire: 0..1 segun se SUBE o se CAE (para la pose de salto/aterrizaje).
	var aire_sub := clampf(intent.velocidad_vertical / 4.0, 0.0, 1.0) * _w_aire
	var aire_baj := clampf(-intent.velocidad_vertical / 4.0, 0.0, 1.0) * _w_aire
	_aire_baj = aire_baj

	# --- giro del cuerpo (nado): la pelvis tumba todo el esqueleto --------
	var giro := Basis.IDENTITY
	if _w_nado > 0.001:
		giro = Basis(Vector3.RIGHT, deg_to_rad(NADO_TUMBO * _w_nado))
		_rotar_en_global(_id_pelvis, giro)

	# --- claviculas: acompanan al brazo caido (no T-pose) ------------------
	for lado in ["L", "R"]:
		var dat_c: Dictionary = _brazos.get(lado, {})
		if dat_c.is_empty():
			continue
		var clav: int = int(dat_c.get("clavicula", -1))
		if clav < 0:
			continue
		var signo_c: float = dat_c["signo"]
		var dep := deg_to_rad(-CLAVICULA_ELEVACION - 4.0 * _w_agachar)
		var prot := deg_to_rad(CLAVICULA_PROTRACCION)
		var r_clav := Basis(Vector3.UP, -signo_c * prot) \
			* Basis(Vector3(0.0, 0.0, 1.0), -signo_c * dep)
		_rotar_en_global(clav, r_clav)
	animated_skel.force_update_all_bone_transforms()

	# --- piernas: IK_Foot (objetivo) e IK_Knee (polo) ---------------------
	for lado in ["L", "R"]:
		var dat: Dictionary = _piernas.get(lado, {})
		if dat.is_empty() or int(dat.get("ik_foot", -1)) < 0:
			continue
		var cadera: Vector3 = _girar(dat["rest_cadera"], giro, _pivote_pelvis)
		var rest_pie: Vector3 = _girar(dat["rest_pie"], giro, _pivote_pelvis)
		var p := fposmod(_phi + (0.5 if lado == "R" else 0.0), 1.0)
		var despl := Vector3.ZERO
		var altura := 0.0
		if _w_marcha > 0.0 and dir_marcha != Vector3.ZERO:
			var duty := _duty_actual
			var media := duty * paso_actual
			if p < duty:
				var u := p / duty
				despl = dir_marcha * (media * (1.0 - 2.0 * u))
			else:
				var s := (p - duty) / (1.0 - duty)
				# CORRER: el pie se queda ATRAS el primer tramo del vuelo
				# (el talon sube detras del cuerpo) y luego barre adelante
				# de golpe (`s^1.6`). La curva lineal del andar, con zancada
				# larga, se ve como un pedaleo. :v
				var s_desp := lerpf(s, pow(s, 1.6), _w_sprint)
				despl = dir_marcha * (media * (2.0 * s_desp - 1.0))
				altura = _altura_paso \
					* (1.0 + ALTURA_SPRINT * _w_sprint) * sin(PI * s)
			despl = giro * (despl * _w_marcha)
			altura *= _w_marcha
		var objetivo := rest_pie + despl + giro * Vector3.UP * altura
		# AIRE: piernas recogidas al SUBIR y un poco flexionadas al CAER
		# (listas para amortiguar el aterrizaje). El pie no apoya.
		if _w_aire > 0.001:
			objetivo += giro * Vector3.UP \
				* ((AIRE_RECOGER * aire_sub + AIRE_RECOGER_CAIDA * aire_baj) * _largo_pierna)
		# CAIDA DE LA PELVIS (marcha, agacharse, aterrizar): el objetivo del
		# pie SUBE en la pose lo mismo que la pelvis fisica ha bajado
		# respecto al rest. El IK resuelve con la cadera en su rest (0.922):
		# subir el pie equivale a bajar la cadera -> la rodilla dobla lo
		# justo y el pie objetivo queda a su altura real (el maestro NO se
		# mueve; `_objetivo_de_pie_en_cuerpo` compensa la pelvis). Sin esto,
		# caminando la pelvis baja ~0.07-0.09 m y la pierna queda bloqueada
		# estirada: el pie se arrastra por el suelo (medido 2026-12-30). :v
		if not intent.en_agua:
			objetivo += Vector3.UP * clampf(intent.caida_pelvis, -0.10, 0.65)
		# NADO: pataleo alterno.
		if _w_nado > 0.001:
			var pata := sin(TAU * _t * NADO_PATALEO_HZ + (PI if lado == "R" else 0.0))
			objetivo += giro * Vector3(0.0, 0.0, -1.0) \
				* (NADO_PATALEO * _largo_pierna * pata * _w_nado)
		_poner_ik(int(dat["ik_foot"]), objetivo)
		# polo de rodilla: delante (+Z del modelo) de la rodilla nominal
		var rodilla := cadera + (objetivo - cadera) * 0.5
		var polo := rodilla + giro * Vector3(0.0, 0.0, 0.9 * float(dat["l1"]))
		_poner_ik(int(dat["ik_knee"]), polo)

	# --- pecho: respiracion + inclinacion + contragiro/balanceo ----------
	# VA ANTES DE LOS BRAZOS: el hombro se lee ya con el pecho girado, asi los
	# brazos acompanan al tronco. Antes se resolvian con el pecho en reposo y
	# la rotacion se aplicaba despues -> los brazos no iban con el torso. :v
	if _id_pecho >= 0:
		var resp := deg_to_rad(RESP_GRADOS) * sin(TAU * RESP_HZ * _t)
		var incl := deg_to_rad(TORSO_AGACHAR * _w_agachar + TORSO_SPRINT * _w_sprint
			- TORSO_GOLPE * _golpe + TORSO_AIRE * aire_sub
			+ TORSO_ATERRIZAJE * intent.aterrizaje
			- TORSO_LEAN_MIRAR * intent.pitch_norm)
		var yaw := deg_to_rad(TORSO_YAW + TORSO_YAW_SPRINT * _w_sprint) \
			* sin(TAU * _phi) * _w_marcha
		var roll := deg_to_rad(TORSO_ROLL + TORSO_ROLL_SPRINT * _w_sprint) \
			* sin(TAU * _phi) * _w_marcha
		var r_pecho := Basis(Vector3.RIGHT, incl) * Basis(Vector3.UP, yaw) \
			* Basis(Vector3(0.0, 0.0, 1.0), roll) * Basis(Vector3.RIGHT, resp)
		_rotar_en_global(_id_pecho, r_pecho)
		animated_skel.force_update_all_bone_transforms()

	# --- brazos: postura por ANGULOS + IK_Hand/IK_Elbow -------------------
	var cos_fase := cos(TAU * _phi)
	for lado in ["L", "R"]:
		var dat: Dictionary = _brazos.get(lado, {})
		if dat.is_empty() or int(dat.get("ik_hand", -1)) < 0:
			continue
		var signo: float = dat["signo"]
		var l1: float = dat["l1"]
		var l2: float = dat["l2"]
		var largo: float = dat["largo"]
		var hombro: Vector3 = animated_skel.get_bone_global_pose(int(dat["raiz"])).origin
		var sway := sin(TAU * _phi + (0.0 if lado == "L" else PI)) * BRAZO_SWAY * _w_marcha
		var abd := BRAZO_ABD + sway + AIRE_BRAZO_ABD * _w_aire
		# CORRER: el brazo contrario a la pierna va de ~-27 a +40 grados y el
		# antebrazo recogido (~70 de codo). El signo ya es el correcto para
		# el andar (mano izquierda atras cuando el pie izquierdo va delante).
		var balanceo := BRAZO_SWING + BRAZO_SWING_SPRINT * _w_sprint
		var flex := BRAZO_FLEX + BRAZO_FLEX_SPRINT * _w_sprint \
			+ (-cos_fase if lado == "L" else cos_fase) * balanceo * _w_marcha
		var codo := BRAZO_CODO + CODO_SPRINT * _w_sprint * _w_marcha
		if _w_aire > 0.001:
			# Brazos al aire: mas abiertos, algo adelante y (al SUBIR) hacia
			# arriba; el codo se dobla un poco.
			flex += (AIRE_BRAZO_FLEX + AIRE_BRAZO_SUBE * aire_sub) * _w_aire
			codo += AIRE_CODO * _w_aire
		if _w_agachar > 0.001:
			flex += 12.0 * _w_agachar
			codo += 10.0 * _w_agachar
		if _w_nado > 0.001:
			var brazada := sin(TAU * _t * NADO_BRAZADA_HZ + (PI if lado == "R" else 0.0))
			flex += (30.0 + 25.0 * brazada) * _w_nado
			codo += (25.0 + 20.0 * brazada) * _w_nado
		if _golpe > 0.001:
			abd += 18.0 * _golpe
			flex -= 20.0 * _golpe
		var dir_sup: Vector3 = giro * _dir_brazo(signo, abd, flex)
		var dir_ant: Vector3 = giro \
			* _dir_brazo(signo, abd - BRAZO_CIERRE, flex + codo)
		var punto_codo := hombro + dir_sup * l1
		var mano := punto_codo + dir_ant * l2
		# AGARRE: el brazo que agarra apunta al PUNTERO. La direccion llega ya
		# en el marco del esqueleto (`intent.puntero_dir_*`): el maestro no
		# sigue al cuerpo, asi que la direccion se mide en MUNDO desde el
		# hombro FISICO y solo se le aplica la ROTACION del maestro.
		var agarra := intent.agarre_izq if lado == "L" else intent.agarre_der
		var dir_p: Vector3 = intent.puntero_dir_izq if lado == "L" else intent.puntero_dir_der
		if agarra and dir_p.length_squared() > 0.01:
			# Cada mano va al puntero separada hacia SU lado: si las dos van
			# al mismo punto se solapan en un solo bulto delante del pecho. :v
			var sep := giro * Vector3(signo * MANO_SEPARACION, 0.0, 0.0)
			mano = hombro + dir_p.normalized() * (0.95 * largo) + sep
		_poner_ik(int(dat["ik_hand"]), mano)
		var polo := punto_codo + giro \
			* Vector3(signo * 0.30, 0.0, -0.90).normalized() * l1
		_poner_ik(int(dat["ik_elbow"]), polo)

	# --- resolver cadenas --------------------------------------------------
	animated_skel.force_update_all_bone_transforms()
	_resolver.resolver_todo()
	# Roll de la MANO: la palma mira al cuerpo sea cual sea la direccion del
	# brazo (ver `_orientar_manos`). Va antes de los secundarios porque los
	# dedos cuelgan de la cadena de la mano. :v
	_orientar_manos()
	# OJO: el pie va DESPUES de resolver (necesita el basis ya movido de la
	# espinilla, que es su padre). :v
	_orientar_pies(giro)
	# Dedos: van al final (necesitan el basis de la mano ya resuelto por IK).
	_actualizar_secundarios(delta, intent)
	_listo = true


## DEDOS: doblado (relajado / agarre) + retardo por inercia de la mano.
## Escribe la rotacion LOCAL del hueso = rest * retardo * cierre (sobre su
## Z local; ver `DEDO_RELAJADO`). :v
func _actualizar_secundarios(delta: float, intent: PoseIntent) -> void:
	if _secundarios.is_empty():
		return
	var k_cierre := 1.0 - exp(-delta / maxf(DEDO_TAU_CIERRE, 0.001))
	var k_lag := 1.0 - exp(-delta / maxf(SEC_LAG_TAU, 0.001))
	var tope := deg_to_rad(SEC_LAG_MAX)
	for d in _secundarios:
		var lado: String = d["lado"]
		var agarra: bool = intent.agarre_izq if lado == "L" else intent.agarre_der
		d["cierre"] = lerpf(float(d["cierre"]), 1.0 if agarra else 0.0, k_cierre)
		# Los de SOLO retardo (dedos del pie, cola, orejas) no cierran. :v
		var grados := 0.0
		if bool(d["cierra"]):
			grados = lerpf(DEDO_RELAJADO, DEDO_AGARRE, float(d["cierre"])) \
				* float(d["factor"])
		# --- retardo: la mano gira y el dedo se queda atras --------------
		var padre := int(d["padre"])
		var q_padre := Quaternion.IDENTITY
		if padre >= 0:
			# MUNDO, no solo esqueleto: el cuerpo gira rotando el NODO maestro
			# (yaw de camara), que no aparece en `get_bone_global_pose`. :v
			var b_padre: Basis = animated_skel.global_transform.basis \
				* animated_skel.get_bone_global_pose(padre).basis
			q_padre = b_padre.orthonormalized().get_rotation_quaternion()
		var lag: Vector3 = d["lag"]
		if bool(d["prev_ok"]) and delta > 0.0001:
			var dq := q_padre * (d["prev_padre"] as Quaternion).inverse()
			if dq.w < 0.0:
				dq = -dq
			var ang := dq.get_angle()
			if ang > 0.00001:
				# omega del padre pasada a su espacio LOCAL (el eje del
				# retardo vive en el espacio del padre, como la pose local).
				var w_local: Vector3 = Basis(q_padre).inverse() * (dq.get_axis() * (ang / delta))
				lag = lag.lerp((-w_local * SEC_LAG_ESCALA).limit_length(tope), k_lag)
			else:
				lag = lag.lerp(Vector3.ZERO, k_lag)
		d["lag"] = lag
		d["prev_padre"] = q_padre
		d["prev_ok"] = true
		if lag.length_squared() > 1e-8:
			lag = lag.limit_length(tope)
		var q_cierre := Quaternion(d["eje"] as Vector3, deg_to_rad(grados))
		var q_lag := Quaternion.IDENTITY
		if lag.length() > 0.00001:
			q_lag = Quaternion(lag.normalized(), lag.length())
		# OJO: `q_lag` esta en el marco del PADRE (omega del padre pasada a su
		# espacio local) -> se PRE-multiplica; `q_cierre` esta en el Z local
		# del hueso -> post-multiplica. Antes iba al reves y el retardo giraba
		# los dedos en un eje equivocado (se veian TORCIDOS al andar). :v
		animated_skel.set_bone_pose_rotation(int(d["id"]),
			q_lag * (d["rest"] as Quaternion) * q_cierre)
	animated_skel.force_update_all_bone_transforms()


## ROLL DE LA MANO: el eje de la mano sigue al antebrazo (lo que ya dejo el
## `ResolverIK`) y aqui solo se le da el GIRO para que la PALMA MIRE AL CUERPO
## (hacia la linea media, perpendicular al brazo) sea cual sea la direccion de
## este: colgando, al frente (apuntar al puntero), en el aire...
##
## POR QUE: con un twist fijo (40/20/20) la palma miraba al cuerpo con el
## brazo COLGANDO (palma L R=+0.92, R R=-0.98), pero al APUNTAR AL FRENTE
## (click) la rotacion minima del IK la dejaba mirando ABAJO (medido
## 2026-12-30: palma L F=+0.64 U=-0.77) -> el puno se veia del reves y el
## pulgar colgaba por debajo de la mano.
##
## En el hueso de la mano la palma es +X local en la IZQUIERDA y -X en la
## DERECHA (medido: en la T-pose la palma mira ABAJO y el X local de hand.L
## es (0,-1,0) mientras el de hand.R es (0,+1,0)). Se pone ese eje hacia la
## linea media (`p`) y la Y sigue al brazo. :v
func _orientar_manos() -> void:
	if animated_skel == null:
		return
	for lado in ["L", "R"]:
		var dat: Dictionary = _brazos.get(lado, {})
		if dat.is_empty():
			continue
		var id := int(dat.get("extremo", -1))
		if id < 0:
			continue
		var signo: float = dat["signo"]
		var g := animated_skel.get_bone_global_pose(id)
		var y := g.basis.y.normalized()
		# "hacia dentro" = al lado contrario del brazo en el marco del esqueleto
		var dentro := Vector3(-signo, 0.0, 0.0)
		var p := dentro - y * dentro.dot(y)
		if p.length() < 0.2:
			# brazo apuntando de lado: se elige abajo (agarre/relajado en el aire)
			var alt := Vector3(0.0, -1.0, 0.0)
			p = alt - y * alt.dot(y)
			if p.length() < 0.2:
				alt = Vector3(0.0, 0.0, 1.0)
				p = alt - y * alt.dot(y)
		if p.length() < 0.01:
			continue
		p = p.normalized()
		# La palma es el +X local (L) / -X local (R): ese eje va a `p`; la Z
		# sale de X x Y para que la base siga siendo dextrogira. :v
		var s_palma: float = 1.0 if lado == "L" else -1.0
		var xt := p * s_palma
		var zt := xt.cross(y).normalized()
		var m := Basis(xt, y, zt)
		var padre := animated_skel.get_bone_parent(id)
		var base_padre := Basis.IDENTITY
		if padre >= 0:
			base_padre = animated_skel.get_bone_global_pose(padre).basis
		animated_skel.set_bone_pose_rotation(id,
			(base_padre.inverse() * m).get_rotation_quaternion())
	# Necesario para que los dedos (que leen el basis del padre) y el espejo
	# vean el roll ya aplicado. :v
	animated_skel.force_update_all_bone_transforms()


## Orientacion de la PLANTA de cada pie en el marco del esqueleto.
##
## En APOYO la planta va plana (el `basis` de reposo del hueso). En el VUELO
## va girada segun la fase: puntera abajo al despegar (`PIE_PITCH_ATRAS`) y
## dorsiflexion antes de apoyar (`PIE_PITCH_ANTES`). En el aire puro, un
## poco de puntera (`PIE_PITCH_AIRE`). `giro` es el tumbado del nado. :v
func _orientar_pies(giro: Basis) -> void:
	animated_skel.force_update_all_bone_transforms()
	for lado in ["L", "R"]:
		var dat: Dictionary = _piernas.get(lado, {})
		if dat.is_empty():
			continue
		var pie := int(dat.get("extremo", -1))
		if pie < 0:
			continue
		var pitch: float = PIE_PITCH_AIRE * _w_aire + 10.0 * _aire_baj
		if _w_marcha > 0.001:
			var p := fposmod(_phi + (0.5 if lado == "R" else 0.0), 1.0)
			var pitch_m := 0.0
			var duty_v := _duty_actual
			if p >= duty_v:
				# s = 0 al despegar, 1 al apoyar. Curve CONTINUA en los dos
				# extremos: 0 -> PIE_PITCH_VUELO (s=0.5) -> PIE_PITCH_ANTES.
				var tope_v := PIE_PITCH_VUELO * (1.0 + PIE_PITCH_SPRINT * _w_sprint)
				var s := (p - duty_v) / (1.0 - duty_v)
				if s < 0.5:
					pitch_m = lerpf(0.0, tope_v, s / 0.5)
				else:
					pitch_m = lerpf(tope_v, PIE_PITCH_ANTES, (s - 0.5) / 0.5)
			pitch += pitch_m * _w_marcha
		var g_rest := animated_skel.get_bone_global_rest(pie).basis
		var deseada := giro * Basis(Vector3.RIGHT, deg_to_rad(pitch)) * g_rest
		var padre := animated_skel.get_bone_parent(pie)
		var base_padre := Basis.IDENTITY
		if padre >= 0:
			base_padre = animated_skel.get_bone_global_pose(padre).basis
		animated_skel.set_bone_pose_rotation(pie,
			(base_padre.inverse() * deseada).get_rotation_quaternion())
	animated_skel.force_update_all_bone_transforms()


func pose_of(bone_id: int) -> Transform3D:
	if animated_skel == null:
		return Transform3D.IDENTITY
	return animated_skel.get_bone_global_pose(bone_id)


func is_ready() -> bool:
	return _listo


func stance_of(bone_id: int) -> bool:
	if not _listo:
		return false
	for lado in ["L", "R"]:
		var dat: Dictionary = _piernas.get(lado, {})
		if dat.is_empty():
			continue
		if int(dat.get("extremo", -1)) == bone_id or int(dat.get("ik_foot", -1)) == bone_id:
			return bool(_apoyo.get(lado, true))
	return false
