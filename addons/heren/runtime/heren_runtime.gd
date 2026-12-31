extends Node
## Heren runtime bridge (Fase 4): peer WS con rol "runtime" contra el MISMO
## server que el EditorPlugin. Autoload opt-in: el juego en curso se vuelve
## inspeccionable/ejecutable por el agente (inspect/run_script target=runtime).
## Standalone a proposito: NO depende de clases del editor (EditorInterface
## no existe en builds exportadas). (o(###o))

const ROLE := "runtime"
const RECONNECT_DELAY := 2.0
const MAX_RECONNECT_DELAY := 5.0
const POLL_INTERVAL := 0.1
const PING_INTERVAL := 15.0
const CAPTURE_DIR := "user://heren_captures"

var socket := WebSocketPeer.new()
var _is_connected: bool = false
var _should_reconnect: bool = true
var _current_reconnect_delay: float = RECONNECT_DELAY
var _last_known_port: int = 0
var _project_path: String = ""
var _poll_timer: Timer
var _ping_timer: Timer
var _reconnect_timer: Timer
var _discovery_timer: Timer
var _baselines: Dictionary = {}  # ancla -> Image RGB8 (diff entre llamadas) (o(###o))


class RuntimeCtx extends RefCounted:
	var _runtime: Node = null
	var _root: Node = null
	var _failed: bool = false
	var _error: String = ""
	var _logs: Array = []
	var _outputs: Dictionary = {}
	var _last_visual: Dictionary = {}

	func _init(runtime: Node = null, root: Node = null) -> void:
		_runtime = runtime
		_root = root

	func setup(runtime: Node, root: Node) -> void:
		_runtime = runtime
		_root = root

	func get_scene_root() -> Node:
		return _root

	func get_node_or_null(path: String) -> Node:
		if _root == null or not is_instance_valid(_root):
			return null
		return _root.get_node_or_null(NodePath(path))

	func log(message: String) -> void:
		if _logs.size() < 64:
			_logs.append(str(message))

	func error(message: String) -> void:
		_failed = true
		_error = str(message)

	func output(key: String, value: Variant) -> void:
		if _outputs.size() < 32:
			_outputs[key] = value

	## Runtime: las mutaciones son efimeras (no hay save ni undo en el juego).
	func mark_modified() -> void:
		pass

	func is_read_only() -> bool:
		return false

	func press_action(action: StringName, pressed: bool = true) -> void:
		if pressed:
			Input.action_press(action)
		else:
			Input.action_release(action)

	func call_method(path: String, method: StringName, args: Array = []) -> Variant:
		var n: Node = get_node_or_null(path)
		if n == null:
			self.log("call_method: nodo no existe '%s'" % path)
			return null
		return n.callv(method, args)

	## Misma captura anclada que en el editor, contra el viewport del juego.
	func capture(spec: Dictionary = {}) -> Dictionary:
		if _runtime == null:
			return {"ok": false, "error": "capture_unavailable: ctx runtime sin runtime (detached/test)"}
		var r: Dictionary = _runtime._capture_runtime_visual(self, spec)
		if bool(r.get("ok", false)):
			_last_visual = r
			var lite: Dictionary = r.duplicate()
			lite.erase("__image_base64")
			return lite
		return r


func _ready() -> void:
	_project_path = _detect_project_path()
	# Buffer WS amplio: la respuesta de run_script puede llevar una captura
	# anclada JPEG (base64); con 64 KiB por defecto wslay falla en silencio
	# y el server acaba en tool timeout. (o(###o))
	socket.inbound_buffer_size = 4 * 1024 * 1024
	socket.outbound_buffer_size = 4 * 1024 * 1024
	_poll_timer = Timer.new()
	_poll_timer.wait_time = POLL_INTERVAL
	_poll_timer.timeout.connect(_poll_socket)
	add_child(_poll_timer)
	_poll_timer.start()
	_ping_timer = Timer.new()
	_ping_timer.wait_time = PING_INTERVAL
	_ping_timer.timeout.connect(_send_ping)
	add_child(_ping_timer)
	_reconnect_timer = Timer.new()
	_reconnect_timer.one_shot = true
	_reconnect_timer.timeout.connect(_attempt_connection)
	add_child(_reconnect_timer)
	_discovery_timer = Timer.new()
	_discovery_timer.wait_time = 1.0
	_discovery_timer.timeout.connect(_check_discovery)
	add_child(_discovery_timer)
	_discovery_timer.start()
	_last_known_port = _read_discovery_port()
	_attempt_connection()


func _detect_project_path() -> String:
	var proj: String = str(ProjectSettings.get_setting("heren/project_path", ""))
	if proj == "":
		proj = ProjectSettings.globalize_path("res://")
	proj = proj.trim_suffix("/")
	proj = proj.trim_suffix("\\")
	return proj


## Puerto WS: override heren/ws_port (export) > discovery file (dev desde editor).
func _read_discovery_port() -> int:
	var override_port: int = int(ProjectSettings.get_setting("heren/ws_port", 0))
	if override_port > 0:
		return override_port
	var path := ProjectSettings.globalize_path("res://.heren/server_port.json")
	if not FileAccess.file_exists(path):
		return 0
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return 0
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Dictionary:
		return int(parsed.get("port", 0))
	return 0


func _poll_socket() -> void:
	if socket.get_ready_state() == WebSocketPeer.STATE_CONNECTING:
		socket.poll()
	var state: int = socket.get_ready_state()
	if state == WebSocketPeer.STATE_CONNECTING:
		socket.poll()
		state = socket.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _is_connected:
			_handle_connect()
		socket.poll()
		while socket.get_available_packet_count() > 0:
			var pkt: PackedByteArray = socket.get_packet()
			_handle_message(pkt.get_string_from_utf8())
	elif state == WebSocketPeer.STATE_CLOSED:
		if _is_connected or _should_reconnect:
			_is_connected = false
			if _ping_timer:
				_ping_timer.stop()
			if _should_reconnect:
				_schedule_reconnect()


func _handle_connect() -> void:
	_is_connected = true
	_current_reconnect_delay = RECONNECT_DELAY
	if _ping_timer:
		_ping_timer.start()
	_send_message({
		"jsonrpc": "2.0",
		"method": "notifications/godot_ready",
		"params": {
			"project_path": _project_path,
			"plugin_version": _read_plugin_version(),
			"role": ROLE,
		},
	})


func _read_plugin_version() -> String:
	var cfg := ConfigFile.new()
	var err: int = cfg.load("res://addons/heren/plugin.cfg")
	if err != OK:
		return "runtime"
	return str(cfg.get_value("plugin", "version", "runtime"))


func _attempt_connection() -> void:
	var port: int = _read_discovery_port()
	if port <= 0:
		_schedule_reconnect()
		return
	_last_known_port = port
	if socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		socket.close()
	var err: int = socket.connect_to_url("ws://127.0.0.1:%d" % port)
	if err != OK:
		_schedule_reconnect()


func _schedule_reconnect() -> void:
	if _reconnect_timer == null:
		return
	_reconnect_timer.start(_current_reconnect_delay)
	_current_reconnect_delay = min(_current_reconnect_delay * 2.0, MAX_RECONNECT_DELAY)


func _check_discovery() -> void:
	if not _should_reconnect:
		return
	var new_port: int = _read_discovery_port()
	if new_port <= 0:
		return
	if new_port != _last_known_port:
		_last_known_port = new_port
		_current_reconnect_delay = RECONNECT_DELAY
		_attempt_connection()
	elif socket.get_ready_state() == WebSocketPeer.STATE_CLOSED and _current_reconnect_delay >= MAX_RECONNECT_DELAY:
		_current_reconnect_delay = RECONNECT_DELAY
		_attempt_connection()


func _send_ping() -> void:
	_send_message({"jsonrpc": "2.0", "method": "notifications/ping", "params": {}})


func _send_message(message: Dictionary) -> void:
	if socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		socket.send_text(JSON.stringify(message))


func _handle_message(json_string: String) -> void:
	var message: Variant = JSON.parse_string(json_string)
	if not message is Dictionary:
		return
	var method: String = str(message.get("method", ""))
	match method:
		"tools/call":
			var request_id: String = str(message.get("id", ""))
			var params: Dictionary = message.get("params", {})
			var tool_name: String = str(params.get("name", ""))
			var args: Dictionary = params.get("arguments", {})
			_dispatch(request_id, tool_name, args)
		"ping":
			_send_message({"jsonrpc": "2.0", "id": message.get("id", null), "result": {}})


func _dispatch(request_id: String, tool_name: String, args: Dictionary) -> void:
	var result: Dictionary = {}
	var success: bool = true
	match tool_name:
		"runtime/inspect":
			result = _runtime_inspect(args)
		"runtime/run":
			result = _exec_worker(args)
		_:
			success = false
			result = {"error": "unknown runtime tool: " + tool_name}
	var response: Dictionary = {"jsonrpc": "2.0", "id": request_id}
	if success:
		response["result"] = {"content": [{"type": "text", "text": JSON.stringify(result)}]}
	else:
		response["error"] = {"code": -32000, "message": str(result.get("error", "runtime_error"))}
	_send_message(response)


func _runtime_inspect(args: Dictionary) -> Dictionary:
	var root: Node = get_tree().current_scene
	if root == null:
		return {"ok": false, "error": "sin escena actual: el juego no cargo ninguna escena todavia"}
	var tier: int = int(args.get("tier", 1))
	var depth: int = int(args.get("depth", -1))
	return {
		"ok": true,
		"target": "runtime",
		"root": _walk_runtime(root, ".", "", tier, depth, 0),
		"scene_node_count": _count_runtime(root),
	}


func _walk_runtime(node: Node, relpath: String, parent_rel: String, tier: int, depth: int, cur: int) -> Dictionary:
	var out: Dictionary = HerenCoords.coords_of_node(node, parent_rel, tier)
	out["name"] = str(node.name)
	out["path"] = relpath
	if depth < 0 or cur < depth:
		var children: Array = []
		for child in node.get_children():
			if child is Node:
				var cname: String = str(child.name)
				var crel: String = ("./" + cname) if relpath == "." else (relpath + "/" + cname)
				children.append(_walk_runtime(child, crel, relpath, tier, depth, cur + 1))
		out["children"] = children
	return out


func _count_runtime(node: Node) -> int:
	var n: int = 1
	for child in node.get_children():
		if child is Node:
			n += _count_runtime(child)
	return n


func _exec_worker(args: Dictionary) -> Dictionary:
	var root: Node = get_tree().current_scene
	if root == null:
		return {"ok": false, "error": "sin escena actual: nada que ejecutar contra"}
	var code: String = str(args.get("code", ""))
	var script_path: String = str(args.get("script_path", ""))
	if code == "" and script_path != "":
		if not FileAccess.file_exists(script_path):
			return {"ok": true, "ran": false, "error": "not_found: " + script_path, "script_path": script_path}
		code = FileAccess.get_file_as_string(script_path)
	if code == "":
		return {"ok": false, "error": "code o script_path requerido"}
	var gd := GDScript.new()
	gd.source_code = code
	var reload_err: int = gd.reload()
	if reload_err != OK:
		return {"ok": true, "ran": false, "error": "worker_has_errors reload_err=%d" % reload_err, "script_path": script_path}
	if gd.get_instance_base_type() != "RefCounted":
		return {"ok": true, "ran": false, "error": "worker_contract: el worker debe ser 'extends RefCounted'", "script_path": script_path}
	var worker: Object = gd.new()
	var ctx := RuntimeCtx.new(self, root)
	worker.call("run", ctx)
	var receipt: Dictionary = {
		"ok": true,
		"ran": not ctx._failed,
		"target": "runtime",
		"logs": ctx._logs,
		"outputs": ctx._outputs,
	}
	if ctx._failed:
		receipt["error"] = ctx._error
	_attach_runtime_visual(receipt, ctx)
	return receipt


func _attach_runtime_visual(receipt: Dictionary, ctx: RuntimeCtx) -> void:
	if ctx._last_visual.is_empty() or receipt.has("__image_base64"):
		return
	receipt["visual"] = ctx._last_visual.get("visual", {})
	if ctx._last_visual.has("__image_base64"):
		receipt["__image_base64"] = ctx._last_visual["__image_base64"]
		receipt["__image_format"] = ctx._last_visual.get("__image_format", "image/jpeg")


func _capture_runtime_visual(ctx: RuntimeCtx, spec: Dictionary) -> Dictionary:
	var root: Node = ctx._root
	if root == null or not is_instance_valid(root):
		return {"ok": false, "error": "capture_failed: sin root vivo en el ctx"}
	var node_path: String = str(spec.get("node", ""))
	var anchor: Node = null
	if node_path != "":
		anchor = root.get_node_or_null(NodePath(node_path))
		if anchor == null:
			return {"ok": false, "error": "capture_failed: nodo no existe '%s'" % node_path}
	var dim3d: bool = (root is Node3D) or (anchor is Node3D)
	var vp: Viewport = get_viewport()
	var tex: Texture2D = vp.get_texture()
	if tex == null:
		return {"ok": false, "error": "capture_failed: textura del viewport vacia"}
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
		return {"ok": false, "error": "capture_failed: imagen del viewport vacia (headless sin render?)"}
	var vw: int = img.get_width()
	var vh: int = img.get_height()
	var projected: bool = false
	var rect := Rect2(0, 0, vw, vh)
	var cam_name: String = ""
	if anchor != null and dim3d:
		var cam: Camera3D = vp.get_camera_3d()
		if cam != null:
			cam_name = str(cam.name)
			var found: Array = _anchor_world_aabb_rt(anchor)
			var aabb: AABB = found[0]
			if bool(found[1]):
				var minp := Vector2(INF, INF)
				var maxp := Vector2(-INF, -INF)
				var behind: bool = false
				for cx in [aabb.position.x, aabb.position.x + aabb.size.x]:
					for cy in [aabb.position.y, aabb.position.y + aabb.size.y]:
						for cz in [aabb.position.z, aabb.position.z + aabb.size.z]:
							var corner := Vector3(cx, cy, cz)
							if cam.is_position_behind(corner):
								behind = true
							var sp: Vector2 = cam.unproject_position(corner)
							minp = minp.min(sp)
							maxp = maxp.max(sp)
				if not behind:
					rect = Rect2(minp - Vector2(4, 4), (maxp - minp) + Vector2(8, 8))
					projected = true
	elif anchor != null:
		var wrect := Rect2()
		var has_rect: bool = false
		if anchor is Control:
			wrect = (anchor as Control).get_global_rect()
			has_rect = true
		else:
			var bb: Dictionary = HerenCoords._bbox_of_2d(anchor)
			if not bb.is_empty():
				wrect = Rect2(float(bb.get("x", 0.0)), float(bb.get("y", 0.0)), float(bb.get("w", 0.0)), float(bb.get("h", 0.0)))
				has_rect = true
		if has_rect:
			var xf: Transform2D = vp.get_canvas_transform()
			var c1: Vector2 = xf * wrect.position
			var c2: Vector2 = xf * (wrect.position + wrect.size)
			rect = Rect2(c1.min(c2) - Vector2(4, 4), (c2 - c1).abs() + Vector2(8, 8))
			projected = true
	rect = rect.intersection(Rect2(0, 0, vw, vh))
	if rect.size.x < 1.0 or rect.size.y < 1.0:
		rect = Rect2(0, 0, vw, vh)
		projected = false
	var cropped: Image = img.get_region(Rect2i(int(rect.position.x), int(rect.position.y), int(rect.size.x), int(rect.size.y)))
	var max_size: int = int(spec.get("max_size", 512))
	if max_size > 0 and (cropped.get_width() > max_size or cropped.get_height() > max_size):
		var s: float = float(max_size) / float(maxi(cropped.get_width(), cropped.get_height()))
		cropped.resize(maxi(1, int(round(cropped.get_width() * s))), maxi(1, int(round(cropped.get_height() * s))), Image.INTERPOLATE_LANCZOS)
	var key: String = (node_path if node_path != "" else ("viewport3d" if dim3d else "viewport2d"))
	var diff_pct: float = -1.0
	if bool(spec.get("baseline", false)) or not _baselines.has(key):
		var stored: Image = cropped.duplicate() as Image
		stored.convert(Image.FORMAT_RGB8)
		_baselines[key] = stored
		if bool(spec.get("baseline", false)):
			diff_pct = 0.0
	else:
		diff_pct = _image_diff_pct_rt(_baselines[key] as Image, cropped)
	if bool(spec.get("annotate", false)):
		_draw_border_rt(cropped)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CAPTURE_DIR))
	var fname: String = "capture_%d.jpg" % int(Time.get_unix_time_from_system())
	var rel: String = CAPTURE_DIR + "/" + fname
	var save_err: int = cropped.save_jpg(ProjectSettings.globalize_path(rel), 0.82)
	var jpg: PackedByteArray = cropped.save_jpg_to_buffer(0.82)
	var mime: String = "image/jpeg"
	if jpg.is_empty():
		jpg = cropped.save_png_to_buffer()
		mime = "image/png"
		rel = rel.replace(".jpg", ".png")
		save_err = cropped.save_png(ProjectSettings.globalize_path(rel))
	var visual: Dictionary = {
		"anchor": {
			"node_path": node_path,
			"projected": projected,
			"screen_rect": [int(rect.position.x), int(rect.position.y), int(rect.size.x), int(rect.size.y)],
			"camera": cam_name if cam_name != "" else null,
			"viewport": [vw, vh],
		},
		"path": rel,
		"saved": save_err == OK,
		"width": cropped.get_width(),
		"height": cropped.get_height(),
		"target": "runtime",
	}
	if diff_pct >= 0.0:
		visual["diff_vs_before_pct"] = diff_pct
	return {"ok": true, "visual": visual, "__image_base64": Marshalls.raw_to_base64(jpg), "__image_format": mime}


func _anchor_world_aabb_rt(node: Node) -> Array:
	# Union de TODA la geometria visible del subarbol (mismo contrato que
	# el editor): un CharacterBody3D con varias mallas se recorta entero,
	# no solo a la primera. (o(###o))
	var boxes: Array = []
	_collect_world_aabbs_rt(node, boxes)
	if boxes.is_empty():
		return [AABB(), false]
	var aabb: AABB = boxes[0]
	for i in range(1, boxes.size()):
		aabb = aabb.merge(boxes[i] as AABB)
	return [aabb, true]


func _collect_world_aabbs_rt(node: Node, out: Array) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		var shown: bool = gi.is_visible_in_tree() if gi.is_inside_tree() else gi.visible
		if shown:
			gi.force_update_transform()
			var xf: Transform3D = gi.global_transform if gi.is_inside_tree() else gi.transform
			out.append(xf * gi.get_aabb())
	for child in node.get_children():
		if child is Node:
			_collect_world_aabbs_rt(child as Node, out)


func _draw_border_rt(img: Image) -> void:
	var c := Color(1.0, 0.15, 0.15)
	var w: int = img.get_width()
	var h: int = img.get_height()
	var t: int = mini(3, mini(w, h))
	if t <= 0:
		return
	img.fill_rect(Rect2i(0, 0, w, t), c)
	img.fill_rect(Rect2i(0, h - t, w, t), c)
	img.fill_rect(Rect2i(0, 0, t, h), c)
	img.fill_rect(Rect2i(w - t, 0, t, h), c)


func _image_diff_pct_rt(a_img: Image, b_img: Image) -> float:
	var a: Image = a_img.duplicate() as Image
	var b: Image = b_img.duplicate() as Image
	if a.get_width() != b.get_width() or a.get_height() != b.get_height():
		b.resize(a.get_width(), a.get_height(), Image.INTERPOLATE_BILINEAR)
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	var da: PackedByteArray = a.get_data()
	var db: PackedByteArray = b.get_data()
	var n: int = mini(da.size(), db.size())
	if n == 0:
		return 0.0
	var sampled: int = 0
	var changed: int = 0
	var i: int = 0
	while i < n:
		sampled += 1
		if da[i] != db[i]:
			changed += 1
		i += 48
	if sampled == 0:
		return 0.0
	return round(float(changed) * 1000.0 / float(sampled)) / 10.0
