extends Node3D
## Tracked hands: the game's own skeleton arms on the controllers, controls,
## hand-aimed weapons, and climbing by grabbing ledges.
## Left arm = hook (grapple, bombs, climbing), right arm = fireballs.
## Created by explosiovania_vr.gd as a child of the XROrigin3D.
##
## Climbing: hold grip near a ledge to hang from it, pull down to climb up.
## While hanging, the game's own movement is paused with its "frozen" flag.
## The game's auto-climb is off while controllers are tracked; without them
## (gamepad / keyboard) it still triggers, but we do the move ourselves because
## the original turns the camera to face the wall.

const HALF_HEIGHT := 0.875          ## player body origin to feet
const BODY_RADIUS := 0.44
const GRIP_ON := 0.55
const GRIP_OFF := 0.35
const TAP := 0.25                   ## right stick click: shorter = pause menu, longer = map
const LEVER_REACH := 0.6            ## metres from the hand to the lever
const REACH_UP := 0.45              ## how far a ledge may be above / below / past the hand
const REACH_DOWN := 0.35
const REACH_OUT := [0.0, 0.2, 0.4]
const PULL_TO_CLIMB := 0.3          ## metres you pull down before you go over the top
const MIN_LEDGE := 0.7              ## lower than this is just a step
const MAX_RELEASE_UP := 4.5
const ARM_SCALE := 0.62             ## the game's arms are oversized for a flat screen
const HOOK_SCALE := 0.45
const LEFT_REST := Vector3(7.2, -72.8, 0.0)         ## the game's rest pose, degrees
const FOREARM_DIR := Vector3(0.1, 0.25, -1.0)      ## elbow to wrist, seen from the hand's aim
const GLOW := Color(1.0, 0.5, 0.1, 0.45)

var mod
var sim = null                      ## self-test: [left, right] state dictionaries
var tracked := false                ## at least one controller is live
var ctrl: Array[XRController3D] = []
var aim_ctrl: Array[XRController3D] = []
var arms := [null, null]            ## the game's LeftArm / RightArm nodes
var palm := [Vector3.ZERO, Vector3.ZERO]   ## where the palm is inside each arm node
var arm_rot := [Basis.IDENTITY, Basis.IDENTITY]   ## arm node relative to the hand's aim
var arm_meshes := [[], []]
var forearms := []                  ## hidden while the hands are tracked
var left_hand: MeshInstance3D       ## mirrored copy of the right hand, shown while the hook is not there
var left_rel := Transform3D.IDENTITY  ## its place relative to the left hand's aim
var glowing := [false, false]
var glow_mat: StandardMaterial3D
var attached := false               ## arms currently follow the controllers
var held_basis := Basis.IDENTITY
var eyes: Array[Camera3D] = []      ## never rendered: weapons read these instead of the camera
var dots: Array[MeshInstance3D] = []
var aim_dist := [40.0, 40.0]
var aim_hit := [false, false]
var reach := [1.0, 1.0]             ## below 1 when a wall is between head and hand
var fireball_mask := 1
var st := [{}, {}]                  ## this frame's controller state
var gripping := [false, false]
var grip_age := [9.0, 9.0]          ## seconds since the grip was squeezed
var lever := [null, null]            ## lever each hand could pull now
var levers := []                    ## everything in this level you can pull or touch
var turning := false
var click_time := -1.0              ## how long the right stick has been clicked, or -1
var click_ok := false               ## it was clicked while not tilted
var esc_left := 0.0                 ## seconds to keep the pause button pressed
var snap_ready := true
var must_open := [false, false]     ## grip has to be let go before it can grab again
var candidate := [{}, {}]           ## ledge each hand could grab now
var down := {}                      ## buttons currently sent to the game
var moving := false

var hold := -1                      ## hand we hang from, or -1
var anchor := {}                    ## collider, local point, normal
var anchor_start := Vector3.ZERO
var hand_start := Vector3.ZERO
var body_start := Vector3.ZERO
var hang_velocity := Vector3.ZERO

var hoisting := false
var hoist_to := Vector3.ZERO
var hoist_dir := Vector3.ZERO
var hoist_time := 0.0
var hoist_base := Vector3.ZERO      ## anchor position the target was computed from
var hooked_player: Node = null


## Runs just before or after a weapon, so only that weapon sees the hand's aim.
class Swap extends Node:
	var todo: Callable
	var physics := false
	func _process(_d: float) -> void:
		if not physics: todo.call()
	func _physics_process(_d: float) -> void:
		if physics: todo.call()


func _ready() -> void:
	glow_mat = StandardMaterial3D.new()
	glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow_mat.albedo_color = GLOW
	glow_mat.no_depth_test = false
	for i in 2:
		var side: StringName = &"left_hand" if i == 0 else &"right_hand"
		ctrl.append(_controller(side, &"grip"))
		aim_ctrl.append(_controller(side, &"aim"))
		var e := Camera3D.new()
		e.current = false
		add_child(e)
		eyes.append(e)
		dots.append(_make_dot(Color(0.35, 0.9, 1.0) if i == 0 else Color(1.0, 0.55, 0.15)))
	_swap(4, false, func(): if _aiming(1): mod.player.camera = eyes[1])
	_swap(6, false, func(): if _alive(): mod.player.camera = mod.main_cam)
	_swap(4, true, func(): if _aiming(0): _events().camera = eyes[0])
	_swap(6, true, func(): if _alive(): _events().camera = mod.main_cam)


func _controller(side: StringName, pose: StringName) -> XRController3D:
	var c := XRController3D.new()
	c.tracker = side
	c.pose = pose
	add_child(c)
	return c


func _swap(priority: int, physics: bool, todo: Callable) -> void:
	var s := Swap.new()
	s.todo = todo
	s.physics = physics
	s.process_priority = priority
	s.process_physics_priority = priority
	add_child(s)


func _make_dot(c: Color) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.5
	s.height = 1.0
	s.radial_segments = 12
	s.rings = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = c
	mat.disable_fog = true
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.render_priority = 50
	s.material = mat
	m.mesh = s
	m.layers = mod.PANEL_LAYER                   # headset only, not the flat window
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visible = false
	add_child(m)
	return m


func _events() -> Node:
	return get_node("/root/Events")


func _alive() -> bool:
	return mod.player != null and is_instance_valid(mod.player)


func _aiming(i: int) -> bool:
	return attached and _alive() and not st[i].is_empty() and st[i].on


# ---------------------------------------------------------------- the game's arms

func _hook_arms(p) -> void:
	attached = false
	arms = [p.grappler.get_parent().get_node("LeftArm"), p.grappler.get_parent().get_node("RightArm")]
	palm[0] = arms[0].get_node("HandPoint").position
	# On a flat screen the left arm reaches in from the side; line it up instead.
	var fm: MeshInstance3D = arms[0].get_node("LeftArm/right_arm/arm")
	var elbow: Vector3 = arms[0].global_transform.affine_inverse() * (fm.global_transform * fm.get_aabb().get_center())
	var rest := Basis.from_euler(LEFT_REST * PI / 180.0)
	arm_rot[0] = Basis(Quaternion((rest * (palm[0] - elbow)).normalized(), FOREARM_DIR.normalized())) * rest
	var pm: MeshInstance3D = arms[1].get_node("right_arm/palm")
	palm[1] = arms[1].global_transform.affine_inverse() * (pm.global_transform * pm.get_aabb().get_center())
	var bones: Node = arms[0].get_node("LeftArm/right_arm/HandBones")
	forearms = [fm, bones.get_node("arm3"), bones.get_node("arm4"), arms[1].get_node("right_arm/arm")]
	# The game has no left hand to show before you own the hook, only a stump.
	if left_hand and is_instance_valid(left_hand):
		left_hand.queue_free()
	left_hand = pm.duplicate(0)
	left_hand.get_node("EyeOfTimeRing").free()
	left_hand.visible = false
	add_child(left_hand)
	var rel: Transform3D = arms[1].global_transform.affine_inverse() * pm.global_transform
	var fit: Basis = arm_rot[1].scaled(Vector3.ONE * ARM_SCALE)
	left_rel = Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3.ZERO) * Transform3D(fit, -(fit * palm[1])) * rel
	arm_meshes = [[], []]
	glowing = [false, false]
	for i in 2:
		for m in arms[i].find_children("*", "MeshInstance3D", true, false):
			if m.layers == mod.ARMS_LAYER and not p.rocket_launcher.is_ancestor_of(m):
				arm_meshes[i].append(m)
	arm_meshes[0].append(left_hand)
	arm_meshes[0].append_array(left_hand.find_children("*", "MeshInstance3D", true, false))
	for m in p.grappler.hook.find_children("*", "MeshInstance3D", true, false):
		arm_meshes[0].append(m)
	# Give both weapons a fixed place in the frame, between the swaps above.
	p.rocket_launcher.process_priority = 5
	p.bomb_thrower.process_physics_priority = 5
	var ball = p.rocket_launcher.get_script().get_script_constant_map()["Fireball"].instantiate()
	fireball_mask = ball.collision_mask
	ball.free()


## Hand the arms to the controllers, or back to the game.
func _attach(p, on: bool) -> void:
	attached = on
	# Layers rather than visibility, which the game changes itself.
	for f in forearms:
		f.layers = 0 if on else mod.ARMS_LAYER
	left_hand.visible = false
	for i in 2:
		arms[i].top_level = on
		if not on:
			var anim: AnimationPlayer = p.arms_anim.left if i == 0 else p.arms_anim.right
			anim.play("RESET")
			anim.advance(0)
			anim.play("idle")
			arms[i].scale = Vector3.ONE
			_glow(i, false)
			dots[i].visible = false
	p.grappler.camera = eyes[0] if on else mod.main_cam
	p.ranged_extinguish.top_level = on
	if not on:
		p.ranged_extinguish.transform = Transform3D.IDENTITY


func _glow(i: int, on: bool) -> void:
	if glowing[i] == on:
		return
	glowing[i] = on
	for m in arm_meshes[i]:
		if is_instance_valid(m):
			m.material_overlay = glow_mat if on else null


func aim_basis(i: int) -> Basis:
	return mod.origin.global_basis * st[i].aim


## Where each hand points, for the weapons. Kept on the near side of walls.
func _place_eyes() -> void:
	for i in 2:
		if not _aiming(i):
			continue
		var b := aim_basis(i)
		var from: Vector3 = mod.head.global_position.lerp(hand_world(i), reach[i])
		if i == 1:
			from += b.z * 0.3                    # the game starts fireballs 0.35 m ahead
		eyes[i].global_transform = Transform3D(b, from)


func _aim_rays(p) -> void:
	var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
	for i in 2:
		if not _aiming(i):
			continue
		var eye: Vector3 = p.head.global_position
		var h := hand_world(i)
		var wall := _ray(space, p, eye, h + (h - eye).normalized() * 0.1)
		reach[i] = 1.0 if wall.is_empty() else clampf((eye.distance_to(wall.position) - 0.12) / maxf(eye.distance_to(h), 0.01), 0.0, 1.0)
	var from: Vector3 = p.head.global_position.lerp(hand_world(1), reach[1])
	var q := PhysicsRayQueryParameters3D.create(from, from - aim_basis(1).z * 70.0, fireball_mask, [p.get_rid()])
	var hit := space.intersect_ray(q)
	aim_hit[1] = not hit.is_empty()
	aim_dist[1] = from.distance_to(hit.position) if aim_hit[1] else 40.0
	var cast: ShapeCast3D = p.grappler.shape_cast
	aim_hit[0] = cast.is_colliding()
	if aim_hit[0]:
		aim_dist[0] = hand_world(0).distance_to(cast.get_collision_point(0))
		aim_hit[0] = _hookable(p, cast)


## The game's own rule: floors and soft surfaces hold the hook, plain walls do not.
func _hookable(p, cast: ShapeCast3D) -> bool:
	var c: Node = cast.get_collider(0)
	if c == null:
		return false
	var zone = p.grappler.zone_detector_area
	if c.is_in_group("release_hook") or zone.in_zone("zone_soft"):
		return true
	var hard: bool = c.is_in_group("surface_shiny") or (not c.is_in_group("surface_soft") and cast.get_collision_normal(0).y < 0.705)
	return not hard and not zone.in_zone("zone_shiny")

# ---------------------------------------------------------------- controllers

func _read(i: int) -> Dictionary:
	if sim != null:
		var d := {"on": true, "pose": Transform3D.IDENTITY, "grip": 0.0, "trigger": 0.0, "stick": Vector2.ZERO, "ax": false, "by": false, "click": false, "menu": false}
		d.merge(sim[i], true)
		if not d.has("aim"):
			d.aim = d.pose.basis
		return d
	var c := ctrl[i]
	return {
		"on": c.get_is_active() and c.get_has_tracking_data(),
		"pose": c.transform,
		"aim": aim_ctrl[i].transform.basis.orthonormalized(),
		"grip": maxf(c.get_float("grip"), 1.0 if c.is_button_pressed("grip_click") else 0.0),
		"trigger": c.get_float("trigger"),
		"stick": c.get_vector2("primary"),
		"ax": c.is_button_pressed("ax_button"),
		"by": c.is_button_pressed("by_button"),
		"click": c.is_button_pressed("primary_click"),
		"menu": c.is_button_pressed("menu_button"),
	}


## Called by the mod early in each frame.
func early_update(delta: float) -> void:
	var was := tracked
	tracked = false
	for i in 2:
		st[i] = _read(i)
		if st[i].on:
			tracked = true
		var g: float = st[i].grip if st[i].on else 0.0
		gripping[i] = g > (GRIP_OFF if gripping[i] else GRIP_ON)
		grip_age[i] += delta
		if not gripping[i]:
			must_open[i] = false
			grip_age[i] = 0.0
	if tracked != was:
		mod.log_vr("controllers %s" % ("tracked" if tracked else "lost"))

	if _alive() and arms[0] != null and is_instance_valid(arms[0]) and hooked_player == mod.player:
		if attached != tracked:
			_attach(mod.player, tracked)
	_place_eyes()

	var show_map := _stick_click(delta)
	_button("esc", tracked and (st[0].menu or st[1].menu or esc_left > 0.0))
	var play: bool = tracked and mod.player != null and not get_tree().paused
	var stick: Vector2 = st[0].stick if play and st[0].on else Vector2.ZERO
	_move(stick)
	if play and hold < 0 and not hoisting and st[1].on and mod.player.allow_inputs:
		_turn(st[1].stick.x, delta)
	else:
		turning = false
	var r_free: bool = not (mod.ui.on_panel and mod.ui.pointer == 1)
	var l_free: bool = not (mod.ui.on_panel and mod.ui.pointer == 0)
	var rdown: bool = play and st[1].on and st[1].stick.y < -0.7
	_button("jump", play and st[1].ax)
	_button("interact", play and st[1].by)
	_button("action_1", play and r_free and st[1].trigger > (0.35 if down.get("action_1", false) else 0.5))
	_button("action_2", play and l_free and st[0].trigger > (0.35 if down.get("action_2", false) else 0.5))
	_button("action_3", play and st[0].ax)
	_button("rewind", play and st[0].by)
	_button("slide", play and (st[0].click or rdown))
	_button("quick_map", play and show_map)


## SteamVR does not pass on the PSVR2's Options button, so a quick click of the
## right stick opens and closes the pause menu. Holding it shows the map.
func _stick_click(delta: float) -> bool:
	esc_left = maxf(esc_left - delta, 0.0)
	if not st[1].on:
		click_time = -1.0
		return false
	if st[1].click:
		if click_time < 0.0:
			click_time = 0.0
			click_ok = st[1].stick.length() < 0.5
		else:
			click_time += delta
		return click_time >= TAP
	if click_time >= 0.0 and click_time < TAP and click_ok:
		esc_left = 0.1
		mod.log_vr("pause button")
	click_time = -1.0
	return false


func _turn(x: float, delta: float) -> void:
	turning = false
	var step: int = mod.ui.opt.turn
	if step > 0:
		if absf(x) < 0.4:
			snap_ready = true
		elif absf(x) > 0.7 and snap_ready:
			snap_ready = false
			mod.origin_yaw -= signf(x) * deg_to_rad(step)
	elif absf(x) > 0.2:
		turning = absf(x) > 0.5
		mod.origin_yaw -= signf(x) * (absf(x) - 0.2) / 0.8 * mod.ui.opt.turn_speed * delta


func _button(action: String, on: bool) -> void:
	if down.get(action, false) == on:
		return
	down[action] = on
	var e := InputEventAction.new()
	e.action = action
	e.pressed = on
	e.strength = 1.0 if on else 0.0
	Input.parse_input_event(e)


## The game's move actions have a large dead zone, so stretch the stick over it.
func _move(v: Vector2) -> void:
	var l := v.length()
	if l < 0.15:
		if moving:
			for a in ["move_left", "move_right", "move_up", "move_down"]:
				Input.action_release(a)
			moving = false
		return
	moving = true
	v = v / l * remap(minf(l, 1.0), 0.15, 1.0, 0.5, 1.0)
	_axis("move_left", -v.x)
	_axis("move_right", v.x)
	_axis("move_up", v.y)
	_axis("move_down", -v.y)


func _axis(a: String, s: float) -> void:
	if s > 0.0:
		Input.action_press(a, s)
	else:
		Input.action_release(a)


func buzz(i: int, strength: float, secs: float) -> void:
	if sim == null:
		ctrl[i].trigger_haptic_pulse("haptic", 0.0, strength, secs, 0.0)


# ---------------------------------------------------------------- climbing

func hand_world(i: int) -> Vector3:
	return mod.origin.global_transform * st[i].pose.origin


func anchor_point() -> Vector3:
	if is_instance_valid(anchor.get("collider")):
		return anchor.collider.global_transform * anchor.local
	return anchor.point


func _physics_process(delta: float) -> void:
	var p = mod.player
	if p == null or not is_instance_valid(p):
		hold = -1
		hoisting = false
		return
	if hooked_player != p:
		hooked_player = p
		hold = -1
		hoisting = false
		# Deferred: after the game's state change, before its camera turn starts.
		p.state_machine.states.LedgeClimb.entered.connect(_on_auto_climb, CONNECT_DEFERRED)
		_hook_arms(p)
		_find_levers()
	if st[0].is_empty() or get_tree().paused:
		return
	var ray: ShapeCast3D = p.state_machine.states.LedgeClimb.ledge_ray
	if ray.enabled == tracked:
		ray.enabled = not tracked
	if attached:
		_aim_rays(p)

	if (hold >= 0 or hoisting) and _interrupted(p):
		_let_go(p, Vector3.ZERO, false)
		return
	if hoisting:
		_hoist_step(p, delta)
		return

	var can: bool = tracked and _allowed(p)
	_levers(p, can)
	for i in 2:
		candidate[i] = find_ledge(p, i) if can and st[i].on and i != hold else {}
	for i in 2:
		if gripping[i] and not must_open[i] and i != hold and not candidate[i].is_empty():
			_grab(p, i, candidate[i])
			must_open[i] = true
	if hold >= 0:
		_hang_step(p, delta)


## Reach for a lever and squeeze grip to pull it.
func _levers(p, can: bool) -> void:
	var near: Node3D = null
	var near_d := 2.5
	var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
	if can:
		var eye: Vector3 = p.head.global_position
		for c in levers:
			if not is_instance_valid(c) or not c.is_inside_tree():
				continue
			var at: Vector3 = c.global_position + _lever_offset(c)
			if eye.distance_to(at) < near_d and _pullable(p, c):
				# Not through walls: the way there is clear, or blocked only by the lever itself.
				var wall := _ray(space, p, eye, at)
				if wall.is_empty() or wall.position.distance_to(at) < 0.5:
					near = c
					near_d = eye.distance_to(at)
	for i in 2:
		lever[i] = null
		if near and st[i].on and i != hold and hand_world(i).distance_to(near.global_position + _lever_offset(near)) < LEVER_REACH:
			lever[i] = near
	for i in 2:
		if lever[i] and gripping[i] and not must_open[i] and grip_age[i] < 0.4:
			must_open[i] = true
			buzz(i, 0.9, 0.15)
			mod.log_vr("pulled %s" % lever[i].name)
			if lever[i].has_method("interact"):
				lever[i].interact()
			else:
				lever[i].toggle()
			lever = [null, null]
			near = null
			break
	mod.ui.hint.visible = near != null and lever[0] == null and lever[1] == null
	if near:
		mod.ui.hint.global_position = near.global_position + _lever_offset(near) + Vector3.UP * 0.65


func _lever_offset(n: Node3D) -> Vector3:
	return Vector3.ZERO if n.has_method("interact") else Vector3.UP * 0.6


func _find_levers() -> void:
	levers = []
	for n in get_tree().current_scene.find_children("*", "CollisionObject3D", true, false):
		if n is InteractArea or (n.has_method("toggle") and "_active_glow" in n):
			levers.append(n)


func _pullable(p, c: Node) -> bool:
	if c is InteractArea:
		if c.collision_layer & 512 == 0:       # switched off by the game
			return false
		# One-time levers that have already been pulled stay down.
		return not (c.owner and c.owner is LeverPermanent and c.owner.active)
	# Plain levers need the hook in the original game, so wait until you own it.
	return p.grappler.max_grapples > 0


func _allowed(p) -> bool:
	return p.allow_inputs and not p.queued and p.health.is_alive and not p.rewinder.is_rewinding \
		and not p.grappler.is_grabbing and not p.movement.noclip


func _interrupted(p) -> bool:
	return not _allowed(p) or p.state_machine.state == p.state_machine.states.Knockback


## A ledge is a fairly flat top, clearly above the feet, that the hand could
## reach by going up and over, so not through a wall or ceiling.
func find_ledge(p, i: int) -> Dictionary:
	var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
	var h := hand_world(i)
	var body: Vector3 = p.global_position
	var eye: Vector3 = p.head.global_position
	var out := Vector3(h.x - body.x, 0, h.z - body.z)
	out = out.normalized() if out.length() > 0.05 else Vector3.ZERO
	for reach in REACH_OUT:
		var at: Vector3 = h + out * reach
		var hit := _ray(space, p, at + Vector3.UP * REACH_UP, at + Vector3.DOWN * REACH_DOWN)
		if hit.is_empty() or hit.normal.y < 0.766:
			continue
		if hit.position.y < body.y - HALF_HEIGHT + MIN_LEDGE:
			continue
		if hit.collider.is_in_group("lava") or hit.collider.is_in_group("surface_spikes"):
			continue
		var over := Vector3(eye.x, maxf(eye.y, hit.position.y + 0.12), eye.z)
		var above: Vector3 = hit.position + Vector3.UP * 0.12
		if not _ray(space, p, eye, over).is_empty() or not _ray(space, p, over, Vector3(above.x, over.y, above.z)).is_empty():
			continue
		return {"collider": hit.collider, "local": hit.collider.global_transform.affine_inverse() * hit.position, "point": hit.position}
	return {}


func _ray(space: PhysicsDirectSpaceState3D, p, from: Vector3, to: Vector3) -> Dictionary:
	if from.is_equal_approx(to):
		return {}
	var q := PhysicsRayQueryParameters3D.create(from, to, 129, [p.get_rid()])
	q.hit_back_faces = false
	return space.intersect_ray(q)


func _grab(p, i: int, ledge: Dictionary) -> void:
	hold = i
	anchor = ledge
	anchor_start = anchor_point()
	hand_start = st[i].pose.origin
	body_start = p.global_position
	hang_velocity = Vector3.ZERO
	held_basis = aim_basis(i)
	if p.state_machine.state != p.state_machine.states.Fall:
		p.state_machine.state = p.state_machine.states.Fall
	p.velocity = Vector3.ZERO
	_freeze(p)
	buzz(i, 0.7, 0.06)
	mod.log_vr("grabbed ledge with %s hand" % ["left", "right"][i])


func _freeze(p) -> void:
	p.movement.frozen = true
	p.movement.freeze_time = 0.1


func _hang_step(p, delta: float) -> void:
	if not gripping[hold] or not st[hold].on or not is_instance_valid(anchor.collider):
		var other := 1 - hold
		if gripping[other] and not candidate[other].is_empty():
			_grab(p, other, candidate[other])   # hand over hand
			return
		_let_go(p, hang_velocity, true)
		return
	_freeze(p)
	var b := Basis(Vector3.UP, mod.origin_yaw)
	var pulled: Vector3 = hand_start - st[hold].pose.origin
	var want: Vector3 = body_start + (anchor_point() - anchor_start) + b * pulled
	var before: Vector3 = p.global_position
	p.velocity = ((want - before) / delta).limit_length(8.0)
	p.move_and_slide()
	hang_velocity = hang_velocity.lerp((p.global_position - before) / delta, 0.35)
	p.state_machine.states.Fall.fall_time = 0

	var top := anchor_point().y
	var low: bool = top - (p.global_position.y - HALF_HEIGHT) < 0.95
	if pulled.y > PULL_TO_CLIMB or (low and pulled.y > 0.12):
		var spot := standing_spot(p, anchor_point())
		if spot != Vector3.INF:
			_start_hoist(p, spot)


## Body position standing on the ledge near `point`, or INF if there is no room.
func standing_spot(p, point: Vector3) -> Vector3:
	var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
	var dir := Vector3(point.x - p.global_position.x, 0, point.z - p.global_position.z).normalized()
	var shape := CylinderShape3D.new()
	shape.radius = BODY_RADIUS
	shape.height = HALF_HEIGHT * 2.0
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = p.collision_mask
	q.exclude = [p.get_rid()]
	for s in [0.2, 0.35, 0.05, 0.5]:
		var at: Vector3 = point + dir * s
		var hit := _ray(space, p, at + Vector3.UP * 0.4, at + Vector3.DOWN * 0.3)
		if hit.is_empty() or hit.normal.y < 0.766:
			continue
		# Slopes need a little more clearance under the flat base.
		var lift: float = 0.04 + BODY_RADIUS * tan(acos(clampf(hit.normal.y, 0.0, 1.0)))
		var centre: Vector3 = hit.position + Vector3.UP * (HALF_HEIGHT + lift)
		q.transform = Transform3D(Basis.IDENTITY, centre)
		if space.intersect_shape(q, 1).is_empty():
			return centre
	return Vector3.INF


func _start_hoist(p, spot: Vector3) -> void:
	hoisting = true
	hoist_to = spot
	hoist_base = anchor_point()
	hoist_dir = Vector3(spot.x - p.global_position.x, 0, spot.z - p.global_position.z).normalized()
	hoist_time = 0.0
	_freeze(p)
	var fast: bool = p.state_machine.states.LedgeClimb.has_ability
	var audio = p.get_node_or_null("Audio/AudioLedgeClimb")
	if audio:
		audio.pitch_scale = 1.41 if fast else 0.77
		audio.play()


## Straight up, then forward onto the ledge. The view is never turned.
func _hoist_step(p, delta: float) -> void:
	_freeze(p)
	hoist_time += delta
	var fast: bool = p.state_machine.states.LedgeClimb.has_ability
	var speed := 9.0 if fast else 4.5
	var to := hoist_to + (anchor_point() - hoist_base)
	var left: Vector3 = to - p.global_position
	var v := Vector3.ZERO
	if left.y > 0.02:
		v.y = minf(speed, left.y / delta)
	else:
		v = Vector3(left.x, 0, left.z)
		v = v / delta if v.length() < speed * delta else v.normalized() * speed
	p.velocity = v
	p.move_and_slide()
	left = to - p.global_position
	if left.y < 0.03 and Vector2(left.x, left.z).length() < 0.05:
		_let_go(p, hoist_dir * 1.5, false, "Move")
		mod.log_vr("climbed up")
	elif hoist_time > 1.2:
		_let_go(p, Vector3.ZERO, false)
		mod.log_vr("climb blocked, let go")


func _let_go(p, vel: Vector3, thrown: bool, next_state := "") -> void:
	hold = -1
	hoisting = false
	p.movement.freeze_time = 0
	p.movement.frozen = false
	if _interrupted(p):
		return                     # the game is already doing something with the player
	p.state_machine.is_active = true
	if thrown:
		vel = vel.limit_length(6.0)
		vel.y = minf(vel.y, MAX_RELEASE_UP)
	if next_state != "":
		p.state_machine.set_state(next_state)
	p.velocity = vel


## Gamepad / keyboard: the game decided to climb; do it without the camera turn.
func _on_auto_climb() -> void:
	var p = mod.player
	if p == null or hoisting or hold >= 0:
		return
	var climb = p.state_machine.states.LedgeClimb
	if p.state_machine.state != climb or not is_instance_valid(climb._grab_object):
		return
	var pos: Vector3 = p.global_position
	var point: Vector3 = climb._grab_point
	anchor = {"collider": climb._grab_object, "local": climb._grab_object.global_transform.affine_inverse() * point, "point": point}
	var spot := standing_spot(p, point)
	if spot == Vector3.INF:        # nothing roomy found: aim just over the edge
		var dir := Vector3(point.x - pos.x, 0, point.z - pos.z).normalized()
		spot = point + dir * 0.2 + Vector3.UP * (HALF_HEIGHT + 0.04)
	p.state_machine.set_state("Fall")   # also stops the game's camera turn
	p.global_position = pos             # leaving its state nudges the player
	_start_hoist(p, spot)


# ---------------------------------------------------------------- visuals

## Called by the mod after the origin has been placed for this frame, and after
## the game has animated its arms.
func late_update() -> void:
	if not attached or not _alive():
		if left_hand and is_instance_valid(left_hand):
			left_hand.visible = false
		dots[0].visible = false
		dots[1].visible = false
		return
	_place_eyes()
	var p = mod.player
	for i in 2:
		arms[i].visible = st[i].on
		if not st[i].on:
			dots[i].visible = false
			continue
		var held: bool = i == hold and not anchor.is_empty()
		var b := held_basis if held else aim_basis(i)
		var at := anchor_point() + Vector3.UP * 0.03 if held else hand_world(i)
		var ab: Basis = (b * arm_rot[i]).scaled(Vector3.ONE * ARM_SCALE)
		arms[i].global_transform = Transform3D(ab, at - ab * palm[i])
		_glow(i, held or lever[i] != null or not candidate[i].is_empty())
	p.rocket_launcher.arm.visible = true         # the game hides it when it cannot shoot

	var g = p.grappler
	if g.hook._hook_to_target_ratio == 0 and st[0].on:
		g.hook.global_basis = (held_basis if hold == 0 else aim_basis(0)).scaled(Vector3(0.8, 0.7, 0.7) * HOOK_SCALE)
	left_hand.visible = st[0].on and not (g.hook.is_visible_in_tree() and g.hook._hook_to_target_ratio == 0)
	if left_hand.visible:
		var on_ledge: bool = hold == 0 and not anchor.is_empty()
		left_hand.global_transform = Transform3D(held_basis if on_ledge else aim_basis(0), anchor_point() + Vector3.UP * 0.03 if on_ledge else hand_world(0)) * left_rel
	if g.grapple_fail_sprite.modulate.a > 0.0 and st[0].on:
		g.grapple_fail_sprite.global_position = eyes[0].global_position - eyes[0].global_basis.z * g.HOOK_RANGE_MAX
	p.ranged_extinguish.global_transform = eyes[0].global_transform

	var play: bool = p.allow_inputs and not get_tree().paused
	_dot(0, play and hold != 0 and g.active and not g.is_grabbing and g.remaining_grapples > 0 and aim_hit[0])
	_dot(1, play and hold != 1 and p.rocket_launcher.active)


func _dot(i: int, on: bool) -> void:
	dots[i].visible = on and st[i].on
	if dots[i].visible:
		var from: Vector3 = mod.head.global_position.lerp(hand_world(i), reach[i])
		var d := maxf(aim_dist[i] - 0.05, 0.1)
		dots[i].global_position = from - aim_basis(i).z * d
		var seen: float = dots[i].global_position.distance_to(mod.head.global_position)
		dots[i].global_basis = Basis.from_scale(Vector3.ONE * clampf(seen * 0.016, 0.012, 0.8))
