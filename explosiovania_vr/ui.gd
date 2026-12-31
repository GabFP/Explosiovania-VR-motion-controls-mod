extends Node3D
## In-headset interface: pointing at menus, health, dialog text, screen fades,
## the speed wind, and the VR settings panel. Child of the XROrigin3D.

const ROOT_SIZE := Vector2(3.2, 1.8)         ## the game's screen panel, metres
const SET_PX := Vector2i(460, 560)
const SET_SIZE := Vector2(0.92, 1.12)
const HEALTH_PX := Vector2i(330, 180)
const CAPTION_PX := Vector2i(900, 240)
const FILE := "user://vr_settings.cfg"

## name shown, key, choices shown, values
const OPTIONS := [
	["Turning", "turn", ["Smooth", "Snap 30", "Snap 45"], [0, 30, 45]],
	["Turn speed", "turn_speed", ["Slow", "Normal", "Fast"], [1.5, 2.4, 3.6]],
	["Speed wind", "wind", ["Off", "Light", "Strong"], [0.0, 0.6, 1.0]],
	["Head bob", "bob", ["Off", "On"], [false, true]],
	["Health", "health", ["Left arm", "In view", "Off"], [0, 1, 2]],
]
const VR_KEYS := {
	"action_1": "Right trigger", "action_2": "Left trigger", "action_3": "Square",
	"jump": "Cross", "interact": "Circle", "rewind": "Triangle", "slide": "Left stick click",
	"quick_map": "Hold right stick click", "esc": "Right stick click",
}

const OVERLAY := "shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, fog_disabled, shadows_disabled;
uniform vec4 cover = vec4(0.0);
uniform float rim = 0.0;
uniform float open_angle = 1.0;
varying vec3 dir;
void vertex() { dir = VERTEX; }
void fragment() {
	float a = acos(clamp(-normalize(dir).z, -1.0, 1.0));
	float edge = smoothstep(open_angle, open_angle + 0.35, a) * rim;
	ALBEDO = cover.rgb * cover.a;
	ALPHA = max(cover.a, edge);
}"

var mod
var opt := {"turn": 0, "turn_speed": 2.4, "wind": 0.6, "bob": false, "health": 0}
var player: Node = null

var set_vp: SubViewport
var set_quad: MeshInstance3D
var buttons := {}
var beam: MeshInstance3D
var spot: MeshInstance3D
var health_vp: SubViewport
var health_quad: MeshInstance3D
var health_bar: Control
var cap_vp: SubViewport
var cap_quad: MeshInstance3D
var cap_label: Label
var cap_dir := 0.0
var hint: Label3D
var overlay: ShaderMaterial
var wind: MeshInstance3D
var wind_mat: ShaderMaterial
var game_wind: Node3D
var wind_now := 0.0
var hurt := 0.0

var pointer := 1                     ## hand that points at menus
var on_panel := false                ## that hand is pointing at a visible panel
var pressed_on = null                ## viewport that got the last press
var trig := [false, false]
var last_at := Vector2.ZERO
var menu_age := 0.0                  ## seconds since a menu came up
var scroll_wait := 0.0
var dialogs := []
var desc: RichTextLabel
var desc_done := ""


func _ready() -> void:
	_load()
	set_vp = _viewport(SET_PX, false)
	_build_settings()
	set_quad = _quad(SET_SIZE, set_vp.get_texture(), 101)
	health_vp = _viewport(HEALTH_PX, true)
	health_quad = _quad(Vector2(0.36, 0.196), health_vp.get_texture(), 60)
	cap_vp = _viewport(CAPTION_PX, true)
	cap_label = Label.new()
	cap_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	cap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cap_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cap_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cap_label.add_theme_font_size_override("font_size", 38)
	cap_label.add_theme_color_override("font_outline_color", Color.BLACK)
	cap_label.add_theme_constant_override("outline_size", 14)
	cap_vp.add_child(cap_label)
	cap_quad = _quad(Vector2(1.35, 0.36), cap_vp.get_texture(), 70)

	beam = _solid(BoxMesh.new(), Color(1.0, 0.75, 0.4, 0.7), 110)
	beam.mesh.size = Vector3(0.004, 0.004, 1.0)
	spot = _solid(SphereMesh.new(), Color(1.0, 0.85, 0.5), 111)
	spot.mesh.radius = 0.014
	spot.mesh.height = 0.028

	hint = Label3D.new()
	hint.text = "Grab"
	hint.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	hint.font_size = 48
	hint.outline_size = 14
	hint.pixel_size = 0.002
	hint.modulate = Color(1.0, 0.8, 0.35)
	hint.layers = mod.PANEL_LAYER
	hint.top_level = true
	hint.visible = false
	add_child(hint)

	overlay = ShaderMaterial.new()
	overlay.shader = Shader.new()
	overlay.shader.code = OVERLAY
	overlay.render_priority = 90
	var dome := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 4.0
	s.height = 8.0
	s.material = overlay
	dome.mesh = s
	dome.layers = mod.PANEL_LAYER
	dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	dome.extra_cull_margin = 100.0
	mod.cam.add_child(dome)


func _viewport(px: Vector2i, clear: bool) -> SubViewport:
	var v := SubViewport.new()
	v.size = px
	v.transparent_bg = clear
	v.disable_3d = true
	v.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(v)
	return v


func _quad(size: Vector2, tex: Texture2D, priority: int) -> MeshInstance3D:
	var q := QuadMesh.new()
	q.size = size
	var m := _solid(q, Color.WHITE, priority)
	q.material.albedo_texture = tex
	return m


func _solid(mesh: PrimitiveMesh, c: Color, priority: int) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.disable_fog = true
	mat.render_priority = priority
	mat.albedo_color = c
	mesh.material = mat
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.layers = mod.PANEL_LAYER
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visible = false
	add_child(m)
	return m


# ---------------------------------------------------------------- settings

func _build_settings() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.05, 0.07)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	set_vp.add_child(bg)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 18
	box.offset_right = -18
	box.offset_top = 14
	box.offset_bottom = -14
	box.add_theme_constant_override("separation", 10)
	set_vp.add_child(box)
	var title := Label.new()
	title.text = "VR settings"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 34)
	box.add_child(title)
	for o in OPTIONS:
		var b := _button(box)
		b.pressed.connect(_cycle.bind(o))
		buttons[o[1]] = b
	var r := _button(box)
	r.text = "Recentre view"
	r.pressed.connect(func(): mod._recentre(mod.hmd()))
	_refresh()


func _button(box: Control) -> Button:
	var b := Button.new()
	b.size_flags_vertical = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 28)
	for s in [["normal", Color(0.2, 0.11, 0.14)], ["hover", Color(0.5, 0.2, 0.14)], ["pressed", Color(0.75, 0.35, 0.12)]]:
		var f := StyleBoxFlat.new()
		f.bg_color = s[1]
		f.set_corner_radius_all(8)
		b.add_theme_stylebox_override(s[0], f)
	box.add_child(b)
	return b


func _index(o: Array) -> int:
	return maxi(o[3].find(opt[o[1]]), 0)


func _cycle(o: Array) -> void:
	opt[o[1]] = o[3][(_index(o) + 1) % o[3].size()]
	_refresh()
	var f := ConfigFile.new()
	for k in opt:
		f.set_value("vr", k, opt[k])
	f.save(FILE)
	mod.log_vr("setting %s = %s" % [o[1], opt[o[1]]])


func _refresh() -> void:
	for o in OPTIONS:
		buttons[o[1]].text = "%s:  %s" % [o[0], o[2][_index(o)]]


func _load() -> void:
	var f := ConfigFile.new()
	if f.load(FILE) != OK:
		return
	for o in OPTIONS:
		var v = f.get_value("vr", o[1], opt[o[1]])
		if v in o[3]:
			opt[o[1]] = v


# ---------------------------------------------------------------- per level

func _new_player(p) -> void:
	player = p
	dialogs = []
	game_wind = null
	if wind:
		wind.queue_free()
		wind = null
	if health_bar:
		health_bar.queue_free()
		health_bar = null
	if p == null:
		return
	for d in get_tree().current_scene.find_children("*", "Area3D", true, false):
		if d.get_script() and d.get_script().resource_path.ends_with("dialog_area.gd"):
			dialogs.append(d)
	health_bar = load("res://assets/characters/player/health_bar_ui/health_bar_ui.tscn").instantiate()
	health_bar.health = p.health
	health_vp.add_child(health_bar)
	health_bar.set_anchors_preset(Control.PRESET_TOP_LEFT)
	health_bar.size = Vector2(767, 431)
	health_bar.position = Vector2(-20, -251)
	p.health.hurt.connect(func():
		hurt = 1.0
		for i in 2:
			mod.hands.buzz(i, 0.8, 0.12))
	_make_wind(p)


## The game's own speed streaks, but worn by the headset and starting earlier.
func _make_wind(p) -> void:
	game_wind = p.get_node("JitterFixer/Head/WindVFX")
	var src: MeshInstance3D = game_wind.get_node("WindMesh")
	wind_mat = src.material_override.duplicate()
	var sh := Shader.new()
	sh.code = wind_mat.shader.code.replace("unshaded;", "unshaded,depth_test_disabled,fog_disabled;")
	# Clear in the middle, whatever the streak texture does there.
	sh.code = sh.code.replace("void fragment() {", "uniform float strength = 0.0;\nuniform float open_angle = 0.6;\nvoid fragment() {")
	var cut := sh.code.rfind("}")
	sh.code = sh.code.substr(0, cut) + "\tfloat ang = acos(clamp(-normalize(VERTEX).z, -1.0, 1.0));\n\tALPHA = clamp(ALPHA * 1.6 * strength * smoothstep(open_angle, open_angle + 0.3, ang), 0.0, 1.0);\n}"
	wind_mat.shader = sh
	wind_mat.render_priority = 89
	wind = MeshInstance3D.new()
	wind.mesh = src.mesh
	wind.material_override = wind_mat
	wind.transform = src.transform
	wind.layers = mod.PANEL_LAYER
	wind.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mod.cam.add_child(wind)


## Called by the mod every frame, after everything has been placed.
func late_update(delta: float) -> void:
	if player != mod.player:
		_new_player(mod.player)
	_menu_pointer(delta)
	_captions(delta)
	_health()
	_overlay(delta)
	_ability_text()


# ---------------------------------------------------------------- pointing

func _menu_pointer(delta: float) -> void:
	var menu: bool = mod.panel.visible
	set_quad.visible = menu and (mod.player == null or get_tree().paused)
	if set_quad.visible:
		# To the right of the game's screen, turned towards you.
		var t: Transform3D = mod.panel.transform
		set_quad.transform = Transform3D(t.basis * Basis(Vector3.UP, -0.55), t * Vector3(ROOT_SIZE.x / 2 + 0.47, 0, 0.27))
	var h = mod.hands
	for i in 2:
		var down: bool = not h.st[i].is_empty() and h.st[i].on and h.st[i].trigger > (0.35 if trig[i] else 0.5)
		if down and not trig[i] and menu and pressed_on == null:
			pointer = i
		trig[i] = down
	if not h.st[pointer].is_empty() and not h.st[pointer].on and not h.st[1 - pointer].is_empty() and h.st[1 - pointer].on:
		pointer = 1 - pointer
	on_panel = false
	beam.visible = false
	spot.visible = false
	# Any input event in the same frame as the menu button makes the game see that
	# button twice and close the menu again, so stay quiet around it.
	menu_age = menu_age + delta if menu and not Input.is_action_pressed("esc") else 0.0
	if menu_age < 0.2 or h.st[pointer].is_empty() or not h.st[pointer].on:
		_release()
		return
	var from: Vector3 = h.hand_world(pointer)
	var dir: Vector3 = -h.aim_basis(pointer).z
	var best := 100.0
	var target: Viewport = null
	var at := Vector2.ZERO
	for s in [[mod.panel, ROOT_SIZE, get_tree().root, get_tree().root.get_visible_rect().size], [set_quad, SET_SIZE, set_vp, Vector2(SET_PX)]]:
		if not s[0].visible or (pressed_on != null and pressed_on != s[2]):
			continue
		var inv: Transform3D = s[0].global_transform.affine_inverse()
		var o: Vector3 = inv * from
		var d: Vector3 = inv.basis * dir
		if absf(d.z) < 0.001 or -o.z / d.z <= 0.0 or -o.z / d.z > best:
			continue
		var p: Vector3 = o + d * (-o.z / d.z)
		var uv := Vector2(p.x / s[1].x + 0.5, 0.5 - p.y / s[1].y)
		if pressed_on == null and (uv.x < 0 or uv.y < 0 or uv.x > 1 or uv.y > 1):
			continue
		best = -o.z / d.z
		target = s[2]
		at = uv.clamp(Vector2.ZERO, Vector2.ONE) * s[3]
	if target == null:
		return
	on_panel = true
	spot.visible = true
	spot.global_position = from + dir * best
	beam.visible = true
	beam.global_transform = Transform3D(h.aim_basis(pointer) * Basis.from_scale(Vector3(1, 1, best)), from + dir * best * 0.5)

	if at != last_at:
		var m := InputEventMouseMotion.new()
		m.position = at
		m.global_position = at
		m.relative = at - last_at
		m.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed_on != null else 0
		target.push_input(m, true)
		last_at = at
	if trig[pointer] and pressed_on == null:
		pressed_on = target
		_click(target, at, MOUSE_BUTTON_LEFT, true)
		h.buzz(pointer, 0.3, 0.03)
	elif not trig[pointer]:
		_release()
	scroll_wait -= delta
	var y: float = h.st[pointer].stick.y
	if absf(y) > 0.5 and scroll_wait <= 0.0:
		scroll_wait = 0.1
		var b := MOUSE_BUTTON_WHEEL_UP if y > 0 else MOUSE_BUTTON_WHEEL_DOWN
		_click(target, at, b, true)
		_click(target, at, b, false)


func _release() -> void:
	if pressed_on != null and is_instance_valid(pressed_on):
		_click(pressed_on, last_at, MOUSE_BUTTON_LEFT, false)
	pressed_on = null


func _click(target: Viewport, at: Vector2, b: MouseButton, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = b
	e.pressed = down
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if b == MOUSE_BUTTON_LEFT and down else 0
	target.push_input(e, true)


# ---------------------------------------------------------------- text and health

## Swap keyboard names like [M2] for the VR controls.
func vr_text(t: String) -> String:
	var prefs = get_node("/root/UserPrefs")
	var wasd := ""
	for a in ["move_up", "move_left", "move_down", "move_right"]:
		wasd += prefs.get_input_keys_string(a)
	t = t.replace(wasd, "[Left stick]")
	for a in VR_KEYS:
		var k: String = prefs.get_input_keys_string(a)
		if k != "":
			t = t.replace(k, "[%s]" % VR_KEYS[a])
	return t


func _captions(delta: float) -> void:
	var shown := ""
	if not mod.panel.visible:
		for d in dialogs:
			if is_instance_valid(d) and d.is_being_read:
				var full: String = d.message_label.get_parsed_text()
				var t := vr_text(full) if mod.hands.tracked else full
				var part := clampf(float(d.message_label.visible_characters) / maxf(full.length(), 1.0), 0.0, 1.0)
				shown = t.left(ceili(t.length() * part))
				cap_label.text = t
				cap_label.visible_characters = shown.length()
	var on := shown != ""
	var pose: Transform3D = mod.hmd()
	var yaw: float = mod.yaw_of(pose.basis)
	if on and not cap_quad.visible:
		cap_dir = yaw
	cap_quad.visible = on
	if on:
		cap_dir = lerp_angle(cap_dir, yaw, minf(3.0 * delta, 1.0))
		var b := Basis(Vector3.UP, cap_dir) * Basis(Vector3.RIGHT, -0.38)
		cap_quad.transform = Transform3D(b, pose.origin - b.z * 1.7)


func _ability_text() -> void:
	if desc == null:
		var m := get_node_or_null("/root/AbilityUnlockedMessage")
		if m == null:
			return
		desc = m.get_node_or_null("%Description")
		if desc == null:
			return
	if mod.hands.tracked and desc.text != desc_done:
		desc_done = vr_text(desc.text)
		desc.text = desc_done


func _health() -> void:
	var h = mod.hands
	var arm: bool = opt.health == 0 and h.attached and h.st[0].on
	health_quad.visible = opt.health != 2 and mod.player != null and not mod.panel.visible
	if not health_quad.visible:
		return
	var eye: Vector3 = mod.cam_world().origin
	if arm:
		# Floats just above the left forearm and always faces you.
		var b: Basis = h.aim_basis(0)
		var at: Vector3 = h.hand_world(0) + b.z * 0.12 + Vector3.UP * 0.12
		if eye.distance_to(at) > 0.05:
			health_quad.global_transform = Transform3D(Basis.looking_at(at - eye, Vector3.UP), at)
	else:
		var c: Transform3D = mod.cam_world()
		var at := c * Vector3(-0.42, -0.42, -1.1)
		health_quad.global_transform = Transform3D(Basis.looking_at(at - eye, c.basis.y).scaled(Vector3.ONE * 1.2), at)


# ---------------------------------------------------------------- comfort

func _overlay(delta: float) -> void:
	hurt = move_toward(hurt, 0.0, delta * 2.5)
	var cover := Color(0, 0, 0, 0)
	var speed := 0.0
	if mod.player != null and not mod.panel.visible:
		var f = get_node("/root/BlackFilter")
		if f.lightness_alpha > f.darkness_alpha:
			cover = Color(1, 1, 1, f.lightness_alpha)
		else:
			cover = Color(0, 0, 0, f.darkness_alpha)
		if cover.a < 0.05 and hurt > 0.0:
			cover = Color(1.0, 0.05, 0.0, hurt * 0.35)
		if not get_tree().paused and mod.player.allow_inputs:
			speed = smoothstep(10.0, 26.0, mod.player.velocity.length())
			if opt.turn == 0 and mod.hands.turning:
				speed = maxf(speed, 0.45)
	overlay.set_shader_parameter("cover", cover)
	var want: float = speed * opt.wind
	wind_now = lerpf(wind_now, want, minf((7.0 if want > wind_now else 3.0) * delta, 1.0))
	var open := lerpf(0.85, 0.42, wind_now)      # radians from the centre that stay clear
	overlay.set_shader_parameter("rim", wind_now * 0.85)
	overlay.set_shader_parameter("open_angle", open + 0.08)
	if wind:
		wind.visible = wind_now > 0.02
		wind_mat.set_shader_parameter("strength", minf(wind_now * 1.6, 1.0))
		wind_mat.set_shader_parameter("open_angle", open)
	if game_wind and is_instance_valid(game_wind):
		game_wind.visible = opt.wind == 0.0
	if mod.player:
		for n in ["WalkAnim", "LandAndJumpScreenShake", "KnockbackShake", "MoveTilt"]:
			mod.player.head.get_node("Transformer/" + n).visible = opt.bob
