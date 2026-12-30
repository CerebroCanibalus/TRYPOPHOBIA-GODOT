extends Node3D

## CAPTURA DE UNA SOLA FOTO del Shiba (diagnostico visual).
##
## NUNCA hace una rafaga: una foto por ejecucion. El nombre y la vista se
## pasan por entorno:
##   SHOT_NOMBRE=pasos1   -> tests/ragdoll/shots/pasos1.png
##   SHOT_VISTA=fp        -> la vista de PRIMERA PERSONA del propio personaje
##   SHOT_VISTA=derecha   -> frente | derecha | atras | izquierda (3a persona)
##   VISTAS DE CERCA (siguen al hueso en el mundo):
##     mano        -> la mano izquierda desde delante-izquierda (fov 32)
##     mano_lado   -> la mano izquierda desde el lado EXTERIOR (-X)
##     mano_in     -> la mano izquierda desde el lado del CUERPO (+X)
##     mano_atras  -> la mano izquierda desde atras
##     manos       -> las dos manos de frente
##     torso       -> el pecho de frente
##   SHOT_T=1.5           -> momento de la foto (s)
##   SHOT_ANDAR=1         -> camina hasta la foto
##   SHOT_AGARRE=1        -> mantiene pulsados los dos botones de agarre
##                           (los brazos apuntan al puntero, como al hacer click)
##
## Uso: Godot --path <proj> res://tests/ragdoll/shiba_shot.tscn
##      (sin --headless para que renderice de verdad)

@onready var shiba: Node3D = $Shiba

var _t := 0.0
var _cam: Camera3D = null
var _nombre := "shiba"
var _vista := "frente"
var _momento := 1.5
var _andar := false
var _agarre := false
var _hecha := false


func _ready() -> void:
	_nombre = OS.get_environment("SHOT_NOMBRE")
	if _nombre == "":
		_nombre = "shiba"
	_vista = OS.get_environment("SHOT_VISTA")
	if _vista == "":
		_vista = "frente"
	var t := OS.get_environment("SHOT_T")
	if t != "":
		_momento = float(t)
	_andar = OS.get_environment("SHOT_ANDAR") == "1"
	_agarre = OS.get_environment("SHOT_AGARRE") == "1"
	# El rig del Shiba tiene el pie en el suelo con el nodo en y=0.
	shiba.global_position = Vector3(0.0, 0.05, 0.0)
	_cam = Camera3D.new()
	_cam.fov = 50.0
	add_child(_cam)
	_cam.make_current()
	# SIN capturar el raton: el personaje lo captura en su `_ready` (juego), pero
	# esta herramienta se lanza muchas veces seguidas y no debe secuestrarle el
	# cursor al usuario en cada foto. :v
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_colocar_camara()
	if _andar:
		Input.action_press("move_forward")
	if _agarre:
		Input.action_press("grab_left")
		Input.action_press("grab_right")
	print("[shot] %s | vista=%s | t=%.2f | andar=%s | agarre=%s" % [
		_nombre, _vista, _momento, str(_andar), str(_agarre)])


func _process(delta: float) -> void:
	_t += delta
	# SIEMPRE: las vistas de cerca cuelgan de un hueso y en `_ready` el
	# esqueleto aun esta en reposo (T-pose): si solo se colocara al arrancar,
	# la camara se quedaria mirando al sitio de la mano en T. :v
	_colocar_camara()
	if not _hecha and _t >= _momento:
		_hecha = true
		_capturar()


## Posicion (mundo) del origen de un hueso del esqueleto FISICO (el que lleva
## la malla: `PoseMirror` lo mantiene en la pose real). El maestro NO sigue al
## cuerpo (se queda en el sitio de nacimiento), asi que no vale para encuadrar. :v
func _hueso(nombre: String) -> Vector3:
	var sk: Skeleton3D = shiba.get("physical_skel")
	if sk == null:
		return shiba.global_position + Vector3(0.0, 1.0, 0.0)
	var i := sk.find_bone(nombre)
	if i < 0:
		return shiba.global_position + Vector3(0.0, 1.0, 0.0)
	return sk.global_transform * sk.get_bone_global_pose(i).origin


func _colocar_camara() -> void:
	var p := shiba.global_position
	var off := Vector3.ZERO
	match _vista:
		"frente":
			off = Vector3(0.0, 0.55, -2.4)
		"derecha":
			off = Vector3(2.4, 0.55, 0.0)
		"atras":
			off = Vector3(0.0, 0.55, 2.4)
		"izquierda":
			off = Vector3(-2.4, 0.55, 0.0)
		"fp":
			# Primera persona: la MISMA transformada que usa el personaje (es la
			# vista del jugador, la que hay que juzgar). :v
			var piv: Node3D = shiba.get("camera_pivot")
			if piv != null:
				var c3 := piv.get_node_or_null("SpringArm3D/Camera3D") as Camera3D
				if c3 != null:
					_cam.global_transform = c3.global_transform
					_cam.fov = c3.fov
					return
		"mano", "mano_lado", "mano_in", "mano_atras", "manos", "torso":
			return _colocar_cercana()
	_cam.fov = 50.0
	_cam.global_position = p + off
	_cam.look_at(p + Vector3(0.0, 0.45, 0.0), Vector3.UP)


## Vistas de cerca: la camara se cuelga del hueso (sigue al personaje).
## OJO con el lado: el modelo mira a -Z, asi que su IZQUIERDA esta en -X
## (medido: hand.L en x=-0,34). "afuera" para hand.L es -X. :v
func _colocar_cercana() -> void:
	_cam.fov = 32.0
	var objetivo := _hueso("hand.L")
	var despl := Vector3(-0.45, 0.10, -0.50)
	match _vista:
		"mano_lado":
			despl = Vector3(-0.75, 0.05, 0.0)
		"mano_in":
			# desde el lado del CUERPO (+X) de la mano izquierda: aqui se ve la
			# PALMA si el roll es correcto (mira a la linea media). :v
			despl = Vector3(0.75, 0.05, 0.0)
		"mano_atras":
			despl = Vector3(-0.30, 0.12, 0.65)
		"manos":
			objetivo = (_hueso("hand.L") + _hueso("hand.R")) * 0.5
			despl = Vector3(0.0, 0.15, -1.15)
			_cam.fov = 36.0
		"torso":
			objetivo = _hueso("spine.003")
			despl = Vector3(0.0, 0.15, -1.55)
			_cam.fov = 42.0
	_cam.global_position = objetivo + despl
	_cam.look_at(objetivo, Vector3.UP)


func _capturar() -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var ruta := "res://tests/ragdoll/shots/%s.png" % _nombre
	DirAccess.make_dir_recursive_absolute("res://tests/ragdoll/shots")
	var err := img.save_png(ruta)
	print("[shot] ", ruta, " err=", err)
	if _andar:
		Input.action_release("move_forward")
	if _agarre:
		Input.action_release("grab_left")
		Input.action_release("grab_right")
	get_tree().quit()
