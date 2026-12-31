extends Node
## Explosiovania VR: stereo view, head tracking, tracked hands and ledge climbing.
## Loaded as an autoload from override.cfg. Never modifies game files.
##
## Keys: F8 = recentre, F9 = show/hide flat screen panel, F10 = show/hide arms
##
## The game renders its world inside a small SubViewport, so rather than fight
## that, we add our own XR viewport looking at the same World3D. The normal
## window keeps running and is shown on a floating panel for menus.

const TESTED_VERSION := "1.0.18"
const HEAD := "JitterFixer/Head"
const LOOK := "JitterFixer/Head/Transformer/CameraController3D"
const MAIN_CAM := "JitterFixer/Head/SubViewportContainer/SubViewport/MainCam/MainCamera"
const ARMS_LAYER := 1 << 2
const PANEL_LAYER := 1 << 9            ## unused by the game; hidden from its own cameras below
const PANEL_DISTANCE := 2.2

var active := false
var iface: XRInterface
var vp: SubViewport
var origin: XROrigin3D
var cam: XRCamera3D
var panel: MeshInstance3D
var hands: Node3D
var ui: Node3D

var player: Node3D
var head: Node3D
var look: Node3D
var main_cam: Camera3D

var origin_yaw := 0.0
var last_look_yaw := 0.0
var ref_pos := Vector3.ZERO      ## headset position that maps to the game's eye point
var have_ref := false
var show_arms := true
var force_panel := false
var panel_was_visible := false
var blur_shader: Shader            ## kept referenced so our fixed version stays loaded
var sim_pose = null              ## Transform3D set by the self-test, else null
var _locked_time := 0.0         ## how long the game has had player input disabled
var _search := 0
var _housekeeping := 0.0

## Runs after the game has moved the player this frame.
class Late extends Node:
	var mod
	func _process(_d: float) -> void:
		mod.late_update(_d)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -1000     # feed head rotation in before the game uses it
	var version := str(ProjectSettings.get_setting("application/config/version", "?"))
	log_vr("game version %s (mod tested with %s)" % [version, TESTED_VERSION])
	if version != TESTED_VERSION:
		push_warning("[VR] untested game version, things may break")

	var sim := "--vr-sim" in OS.get_cmdline_user_args()
	iface = XRServer.find_interface("Native mobile" if sim else "OpenXR")
	if iface == null or not (iface.is_initialized() or iface.initialize()):
		log_vr("VR did not start - is SteamVR running and the headset on? Continuing flat.")
		get_tree().root.title = "Explosiovania - VR DID NOT START (check SteamVR and headset)"
		set_process(false)
		return
	XRServer.primary_interface = iface
	_fix_shaders()
	if iface is OpenXRInterface:
		iface.session_begun.connect(func(): log_vr("session begun, refresh rate %s, eye size %s" % [iface.display_refresh_rate, iface.get_render_target_size()]))
		iface.session_focussed.connect(func(): log_vr("session focussed"); have_ref = false)
		iface.session_visible.connect(func(): log_vr("session visible"))
		iface.session_stopping.connect(func(): log_vr("session stopping"))
		iface.pose_recentered.connect(func(): have_ref = false)
	_build()
	active = true
	log_vr("started with %s, renderer %s / %s" % [iface.get_name(), RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name()])


func _build() -> void:
	vp = SubViewport.new()
	vp.name = "XRViewport"
	vp.size = Vector2i(1024, 1024)   # OpenXR replaces this with the headset's size
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.handle_input_locally = false
	vp.gui_disable_input = true
	vp.own_world_3d = true
	vp.use_xr = true
	add_child(vp)

	origin = XROrigin3D.new()
	origin.current = true
	vp.add_child(origin)
	cam = XRCamera3D.new()
	cam.near = 0.05
	cam.far = 2000.0
	origin.add_child(cam)
	cam.current = true

	var quad := QuadMesh.new()
	quad.size = Vector2(3.2, 1.8)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.disable_fog = true
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA   # draws after the world
	mat.render_priority = 100
	mat.albedo_texture = get_tree().root.get_texture()
	quad.material = mat
	panel = MeshInstance3D.new()
	panel.mesh = quad
	panel.layers = PANEL_LAYER
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	origin.add_child(panel)

	hands = load(get_script().resource_path.get_base_dir() + "/hands.gd").new()
	hands.mod = self
	hands.process_physics_priority = -1000   # decide on grabs before the game moves the player
	origin.add_child(hands)
	ui = load(get_script().resource_path.get_base_dir() + "/ui.gd").new()
	ui.mod = self
	origin.add_child(ui)
	get_tree().node_added.connect(_hide_marker)
	for n in get_tree().root.find_children("*", "Sprite3D", true, false):
		_hide_marker(n)

	var late := Late.new()
	late.mod = self
	late.process_mode = Node.PROCESS_MODE_ALWAYS
	late.process_priority = 1000
	add_child(late)


## This blur passes the screen texture to a function, which stereo shaders do not
## allow. It only affects the flat window, so swap in a plain pass-through.
func _fix_shaders() -> void:
	blur_shader = load("res://shaders/post_processing/post_process_blur.gdshader")
	if blur_shader:
		blur_shader.code = "shader_type canvas_item;\nuniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;\nuniform vec2 blur_scale;\nuniform float blur_samples;\nuniform float blur_brightness;\nuniform bool enabled;\nvoid fragment() { COLOR.rgb = texture(screen_texture, SCREEN_UV).rgb; }"


func hmd() -> Transform3D:
	return sim_pose if sim_pose != null else cam.transform


## Heading that stays stable even when looking straight up or down.
static func yaw_of(b: Basis) -> float:
	var f := -b.z
	var flat := f + b.y * -f.y
	return atan2(-flat.x, -flat.z)


static func pitch_of(b: Basis) -> float:
	return asin(clampf(-b.z.y, -1.0, 1.0))


func _process(delta: float) -> void:
	_housekeeping -= delta
	if _housekeeping <= 0.0:
		# The headset paces frames; the game's own settings can turn these back on.
		_housekeeping = 1.0
		if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		if Engine.max_fps != 0:
			Engine.max_fps = 0

	_track_player()
	hands.early_update(delta)
	var pose := hmd()
	if not have_ref and (sim_pose != null or pose != Transform3D.IDENTITY):
		_recentre(pose)

	if player and not get_tree().paused:
		# Any change since last frame came from the game (mouse, stick, respawn).
		origin_yaw += wrapf(look.rotation.y - last_look_yaw, -PI, PI)
		origin_yaw = wrapf(origin_yaw, -PI, PI)
		look.rotation = Vector3(pitch_of(pose.basis), origin_yaw + yaw_of(pose.basis), 0.0)
		last_look_yaw = look.rotation.y


func late_update(delta: float) -> void:
	if player and is_instance_valid(head):
		var b := Basis(Vector3.UP, origin_yaw)
		origin.global_transform = Transform3D(b, head.global_position - b * ref_pos)
		main_cam.cull_mask &= ~PANEL_LAYER
		cam.cull_mask = main_cam.cull_mask | PANEL_LAYER
		if show_arms:
			cam.cull_mask |= ARMS_LAYER
	else:
		origin.global_transform = Transform3D.IDENTITY
		cam.cull_mask = 0xFFFFF

	hands.late_update()

	# Story scenes and messages are flat-only and switch player input off.
	var locked: bool = player != null and not player.queued and (player.allow_inputs == false or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED)
	_locked_time = _locked_time + delta if locked else 0.0
	var want: bool = force_panel or player == null or get_tree().paused or _locked_time > 0.3 or get_node("/root/Game").quick_karta_visible
	if want and not panel_was_visible:
		_place_panel()
	panel.visible = want
	panel_was_visible = want
	ui.late_update(delta)


func _track_player() -> void:
	if player and is_instance_valid(player) and player.is_inside_tree():
		return
	if player != null:
		player = null
		vp.own_world_3d = true
		log_vr("left level, showing flat screen")
	_search -= 1
	if _search > 0:
		return
	_search = 10
	var scene := get_tree().current_scene
	if scene == null:
		return
	var p := scene.get_node_or_null("Player")
	if p == null:
		p = scene.find_child("Player", true, false)
	if p == null or not (p.has_node(HEAD) and p.has_node(LOOK) and p.has_node(MAIN_CAM)):
		return
	player = p
	head = p.get_node(HEAD)
	look = p.get_node(LOOK)
	main_cam = p.get_node(MAIN_CAM)
	last_look_yaw = look.rotation.y
	origin_yaw = last_look_yaw - yaw_of(hmd().basis)
	vp.own_world_3d = false      # share the game's world
	log_vr("entered level %s" % scene.scene_file_path)


func _recentre(pose: Transform3D) -> void:
	have_ref = true
	ref_pos = pose.origin
	if player:
		origin_yaw = last_look_yaw - yaw_of(pose.basis)
	_place_panel()
	log_vr("recentred, headset at %s" % ref_pos)


func _place_panel() -> void:
	var pose := hmd()
	var b := Basis(Vector3.UP, yaw_of(pose.basis))
	panel.transform = Transform3D(b, pose.origin - b.z * PANEL_DISTANCE)


func _input(event: InputEvent) -> void:
	if not active or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match event.physical_keycode:
		KEY_F8:
			_recentre(hmd())
		KEY_F9:
			force_panel = not force_panel
		KEY_F10:
			show_arms = not show_arms


## The game's developer markers (pickups, save points, gates) draw through walls.
func _hide_marker(n: Node) -> void:
	if n is Sprite3D and n.texture and n.texture.resource_path.get_file() in ["debug_icons.png", "arrow.png"]:
		n.layers = 0


func cam_world() -> Transform3D:
	return origin.global_transform * hmd()


func log_vr(msg: String) -> void:
	print("[VR] ", msg)
