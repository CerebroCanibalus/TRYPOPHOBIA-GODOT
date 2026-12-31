extends RefCounted
class_name PoseIntent
## LO QUE EL JUEGO SABE DEL PERSONAJE EN ESTE TICK, ya calculado.
##
## Es la entrada de `PoseSource`: el personaje lo rellena en su
## `_physics_process` y se lo pasa a `pose_source.update(delta, intent)`.
## Es un objeto REUTILIZADO (se escribe encima cada tick): no se aloca.
## Ver `docs/ragdoll/animacion_procedural.md` §3.1. :v

## Delta del tick de fisica (segundos).
var delta := 0.0
## Direccion deseada de marcha en MUNDO (normalizada; ZERO si no hay input).
var dir_movimiento := Vector3.ZERO
## Velocidad REAL del cuerpo en MUNDO (m/s).
var velocidad := Vector3.ZERO
## Velocidad en el marco del personaje: x = lateral (derecha +), y = adelante.
var velocidad_local := Vector2.ZERO
## Velocidad horizontal deseada (m/s) segun stats y agua.
var velocidad_deseada := 0.0
## Velocidad horizontal real (m/s).
var rapidez := 0.0
var caminando := false
var esprintando := false
var agachado := false
var en_suelo := false
var en_agua := false
var cabeza_en_agua := false
var velocidad_vertical := 0.0
var en_salto := false
var pitch_camara := 0.0
var yaw_camara := 0.0
## Pitch de camara normalizado a [-1, 1] (para el lean del torso).
var pitch_norm := 0.0
var agarre_izq := false
var agarre_der := false
## Ultimo punto que dio el puntero (mundo).
var punto_puntero := Vector3.ZERO
## Direccion al puntero en el marco del ESQUELETO ANIMADO (solo rotacion),
## medida desde el hombro FISICO: el maestro no sigue al cuerpo (medido
## 2026-12-29: tras caminar 3 m el pivote fisico y los objetivos del maestro
## estaban a 3,27 m). ZERO si el brazo no agarra. :v
var puntero_dir_izq := Vector3.ZERO
var puntero_dir_der := Vector3.ZERO
## Cuanto baja la cadera al agacharse (m); la pose sube los pies lo mismo.
var agachar_bajada := 0.0
## ATERRIZAJE: 0..1 (amortiguacion tras caer de un salto; el personaje baja la
## pelvis `ATERRIZAJE_BAJADA` y la pose dobla rodillas/torso). Decae en el
## personaje. :v
var aterrizaje := 0.0
## Cuanto ha bajado la PELVIS fisica respecto a su rest (m; positivo = mas
## baja). La pose sube los objetivos de pie lo mismo para que el IK doble la
## rodilla lo necesario: la cadera fisica (pelvis + offset) esta mas baja que
## la del esqueleto en rest (medido 2026-12-30: caminando baja ~0.07-0.09 m y
## sin esto la pierna queda bloqueada estirada y el pie se arrastra). :v
var caida_pelvis := 0.0
## Fuerza del ultimo golpe recibido 0..1 (decae en el personaje).
var golpe_fuerza := 0.0
var stamina_ratio := 1.0
var salud_ratio := 1.0
var modo_ragdoll := false
## Descriptor morfologico del cuerpo (8 floats) para la micro-red (fase P4).
var descriptor_cuerpo := PackedFloat32Array()


## Deja el intent en neutro antes de rellenarlo (evita arrastrar estado). :v
func limpiar() -> void:
	delta = 0.0
	dir_movimiento = Vector3.ZERO
	velocidad = Vector3.ZERO
	velocidad_local = Vector2.ZERO
	velocidad_deseada = 0.0
	rapidez = 0.0
	caminando = false
	esprintando = false
	agachado = false
	en_suelo = false
	en_agua = false
	cabeza_en_agua = false
	velocidad_vertical = 0.0
	en_salto = false
	pitch_camara = 0.0
	yaw_camara = 0.0
	pitch_norm = 0.0
	agarre_izq = false
	agarre_der = false
	punto_puntero = Vector3.ZERO
	puntero_dir_izq = Vector3.ZERO
	puntero_dir_der = Vector3.ZERO
	agachar_bajada = 0.0
	aterrizaje = 0.0
	caida_pelvis = 0.0
	golpe_fuerza = 0.0
	stamina_ratio = 1.0
	salud_ratio = 1.0
	modo_ragdoll = false
	descriptor_cuerpo = PackedFloat32Array()
