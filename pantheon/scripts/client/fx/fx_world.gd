class_name FxWorld
extends Node3D
## The runtime every effect module is given: the effect root (the Roblox `folder`), and the stand-ins for
## TweenService, Debris, task.delay, RunService.RenderStepped, Instance.new for effect instances, the
## camera, and HighlightController (body glows). Nothing here affects gameplay.
##
##   Roblox                                          here (fx = this FxWorld)
##   template:Clone() (MeshLibrary)                  fx.mesh("VexFx_", "Star")          -> FxPart, parented
##   Instance.new("Part")                            fx.part("Block"|"Ball"|"Cylinder", size) -> FxPart
##   holder(cframe) (invisible carrier part)         fx.holder(cframe, size = 0.2)       -> FxPart
##   Instance.new("Attachment") on a part            part.attachment(local_position)     -> Node3D
##   Instance.new("ParticleEmitter") {props}         fx.emitter(parent, {props})        -> FxEmitter
##   Instance.new("Trail") / ("Beam") {props}        fx.trail(parent, {props}) / fx.beam(parent, {props})
##   Instance.new("PointLight") {props}              fx.light(parent, {props})          -> FxLight
##   TweenService:Create(obj, TweenInfo.new(t, style, dir), goals):Play()
##                                                   fx.tween(obj, t, {"size": .., "transparency": .., "cframe": ..}, "Quad", "Out")
##   Debris:AddItem(obj, t)                          fx.debris(obj, t)
##   task.delay(t, fn)                               fx.later(t, fn)
##   RunService.RenderStepped:Connect(fn(dt))        var conn := fx.on_frame(fn) ... conn.stop()
##   os.clock()                                      Sched.clock()
##   workspace.CurrentCamera                         fx.camera()
##   HighlightController.SetGlow / SetCounter / Flash / SetShrouded
##                                                   fx.set_glow(c, key, fill, fill_transparency, outline) / fx.set_counter(c, color) / fx.flash(c, color) / fx.set_shrouded(c, on)
##   body LocalTransparencyModifier (hide a body)   fx.set_body_hidden(c, amount 0..1)
## Tween goal names are the FxPart / FxLight / FxBeam property names: size, cframe, pos, color, transparency,
## local_transparency_modifier, brightness, range, width0, width1.

var client # the Client (camera, world, local body)
var _frames: Array = [] # [FxConn]
var _shake := {"Strength": 0.0, "Until": 0.0, "Life": 1.0}


class FxConn:
	var fn: Callable
	var connected := true

	func stop() -> void:
		connected = false


func _init(owner_client = null) -> void:
	client = owner_client
	name = "Fx"
	FxPart.prewarm()


## The combatant with this cid (event data names combatants by cid), or null.
func combatant(cid) -> Combatant:
	if client == null or cid == null or int(cid) == 0:
		return null
	return client.world.get_combatant(int(cid))


## Cast previews (the aim lanes, cones, arrows and area outlines a caster sees while winding up) are drawn
## only for our own casts and our teammates' (as the Roblox build showed them to everyone on a team).
## Enemies' previews are never drawn: an opponent reads a wind-up from the cast bar, the closing ring at
## their feet and their body animation, not from where they are aiming. What the ability creates once it
## goes off (zones, strike warnings, leap landings, flask rings) is the effect itself and shows to everyone.
## A bodiless spectator (Spectate AI) sees every fighter's previews, so both sides' aim reads.
func sees_cast_preview(caster) -> bool:
	if client == null or caster == null or not is_instance_valid(caster):
		return false
	if client.has_method("is_spectator") and client.is_spectator():
		return true
	var me = client.local_body()
	if me == null or not is_instance_valid(me):
		return false
	return caster == me or caster.team == me.team


# ------------------------------------------------------------------ instances

func mesh(prefix: String, mesh_name: String) -> FxPart:
	var part := FxPart.from_template(prefix, mesh_name)
	add_child(part)
	part.material = "Neon"
	return part


func part(shape := "Block", size := Vector3.ONE) -> FxPart:
	var p := FxPart.primitive(shape, size)
	add_child(p)
	return p


func holder(frame := Transform3D(), size := 0.2) -> FxPart:
	var p := FxPart.primitive("Block", Vector3.ONE * size)
	p.name = "Holder"
	add_child(p)
	p.transparency = 1.0
	p.cframe = frame
	return p


func emitter(parent: Node3D, props := {}) -> FxEmitter:
	var e := FxEmitter.new(props)
	parent.add_child(e)
	return e


func trail(parent: Node3D, props := {}) -> FxTrail:
	var t := FxTrail.new(props)
	parent.add_child(t)
	return t


func beam(parent: Node3D, props := {}) -> FxBeam:
	var b := FxBeam.new(props)
	parent.add_child(b)
	return b


func light(parent: Node3D, props := {}) -> FxLight:
	var l := FxLight.new(props)
	parent.add_child(l)
	return l


# ------------------------------------------------------------------ time

func later(seconds: float, fn: Callable) -> void:
	get_tree().create_timer(maxf(seconds, 0.0), false).timeout.connect(fn)


func debris(node: Node, seconds: float) -> void:
	if not is_instance_valid(node):
		return
	get_tree().create_timer(maxf(seconds, 0.0), false).timeout.connect(func():
		if is_instance_valid(node):
			node.queue_free())


func on_frame(fn: Callable) -> FxConn:
	var conn := FxConn.new()
	conn.fn = fn
	_frames.append(conn)
	return conn


## TweenService:Create(obj, TweenInfo.new(time, style, direction), goals):Play(). Returns the Tween.
func tween(obj: Object, time: float, goals: Dictionary, style := "Quad", direction := "Out", delay := 0.0) -> Tween:
	if not is_instance_valid(obj):
		return null
	var tw := create_tween()
	tw.set_parallel(true)
	tw.set_trans(FxLib.TRANS.get(style, Tween.TRANS_QUAD))
	tw.set_ease(FxLib.EASES.get(direction, Tween.EASE_OUT))
	for key in goals:
		var step := tw.tween_property(obj, NodePath(key), goals[key], maxf(time, 0.001))
		if delay > 0.0:
			step.set_delay(delay)
	return tw


func _process(dt: float) -> void:
	if not _frames.is_empty():
		var current := _frames
		_frames = []
		for conn in current:
			if not conn.connected:
				continue
			conn.fn.call(dt)
			if conn.connected:
				_frames.append(conn)
	_apply_shake()


# ------------------------------------------------------------------ camera

func camera() -> Camera3D:
	return get_viewport().get_camera_3d()


## A camera shake of `strength` studs fading over `life` seconds (stronger near the local body).
func shake(at: Vector3, strength: float, life: float) -> void:
	var body = client.focus_body() if client else null
	if body != null:
		strength *= clampf(1.0 - Geo.flat(body.global_position - at).length() / 60.0, 0.25, 1.0)
	if strength >= _shake.Strength * maxf(_shake.Until - Sched.clock(), 0.0) / maxf(_shake.Life, 0.01):
		_shake = {"Strength": strength, "Until": Sched.clock() + life, "Life": life}


func _apply_shake() -> void:
	var cam := camera()
	if cam == null:
		return
	var remaining: float = _shake.Until - Sched.clock()
	if remaining <= 0.0:
		cam.h_offset = 0.0
		cam.v_offset = 0.0
		return
	var amount: float = _shake.Strength * remaining / maxf(_shake.Life, 0.01)
	cam.h_offset = randf_range(-1, 1) * amount
	cam.v_offset = randf_range(-1, 1) * amount


# ------------------------------------------------------------------ bodies (HighlightController)

const SHROUD := {"Fill": Color8(8, 4, 16), "FillTransparency": 0.05, "Outline": Color8(130, 90, 210)}
const FLASH_TIME := 0.18
const COUNTER_FILL := 0.25

var _glows: Dictionary = {} # cid -> {Shrouded, Counter, Glows: [{Key, Fill, FillTransparency, Outline}], FlashUntil, FlashColor}
static var _fill_shader: Shader
static var _outline_shader: Shader


func _glow_state(c: Combatant) -> Dictionary:
	if not _glows.has(c.cid):
		_glows[c.cid] = {"Shrouded": false, "Counter": null, "Glows": [], "FlashUntil": 0.0, "FlashColor": Color.WHITE, "Applied": ""}
	return _glows[c.cid]


func set_glow(c: Combatant, key: String, fill = null, fill_transparency := 0.5, outline = null) -> void:
	if not is_instance_valid(c):
		return
	var state := _glow_state(c)
	state.Glows = state.Glows.filter(func(g): return g.Key != key)
	if fill != null:
		state.Glows.append({"Key": key, "Fill": fill, "FillTransparency": fill_transparency, "Outline": outline if outline != null else fill})


func set_counter(c: Combatant, color = null) -> void:
	if is_instance_valid(c):
		_glow_state(c).Counter = color


func set_shrouded(c: Combatant, shrouded: bool) -> void:
	if is_instance_valid(c):
		_glow_state(c).Shrouded = shrouded


func flash(c: Combatant, color: Color) -> void:
	if is_instance_valid(c):
		var state := _glow_state(c)
		state.FlashUntil = Sched.clock() + FLASH_TIME
		state.FlashColor = color


## Hides a body on this client (0 shown .. 1 gone), as LocalTransparencyModifier did.
func set_body_hidden(c: Combatant, amount: float) -> void:
	if is_instance_valid(c):
		c.set_meta("fx_hidden", clampf(amount, 0.0, 1.0))


func body_hidden(c: Combatant) -> float:
	return c.get_meta("fx_hidden", 0.0) if is_instance_valid(c) else 0.0


## The highlight to show on a body now: {Fill, FillAlpha, Outline, OutlineAlpha} or {}.
func current_highlight(c: Combatant) -> Dictionary:
	var state = _glows.get(c.cid)
	if state == null:
		return {}
	var now := Sched.clock()
	if now < state.FlashUntil:
		var f: float = (state.FlashUntil - now) / FLASH_TIME
		return {"Fill": state.FlashColor, "FillAlpha": 0.7 * f, "Outline": state.FlashColor, "OutlineAlpha": 0.0, "Flash": true}
	if state.Counter != null:
		var counter: Color = state.Counter
		return {"Fill": counter.lerp(Color.WHITE, 0.35), "FillAlpha": 1.0 - COUNTER_FILL, "Outline": counter.lerp(Color.WHITE, 0.6), "OutlineAlpha": 1.0}
	if not state.Glows.is_empty():
		var g: Dictionary = state.Glows.back()
		return {"Fill": g.Fill, "FillAlpha": 1.0 - g.FillTransparency, "Outline": g.Outline, "OutlineAlpha": 1.0}
	if state.Shrouded:
		return {"Fill": SHROUD.Fill, "FillAlpha": 1.0 - SHROUD.FillTransparency, "Outline": SHROUD.Outline, "OutlineAlpha": 0.8}
	return {}


## Applies the current highlight to a combatant's body parts (an overlay fill plus an outline shell).
func apply_highlight(c: Combatant) -> void:
	if c.body == null:
		return
	var h := current_highlight(c)
	var key := "" if h.is_empty() else "%s/%.2f/%s/%.2f" % [h.Fill.to_html(), h.FillAlpha, h.Outline.to_html(), h.OutlineAlpha]
	var state = _glows.get(c.cid)
	if state != null and state.Applied == key:
		return
	if state != null:
		state.Applied = key
	var overlay: ShaderMaterial = null
	if not h.is_empty():
		overlay = _highlight_material(h)
	for part in c.body.get_children():
		if part is MeshInstance3D:
			part.material_overlay = overlay
	# a Blender body (Combatant._toon_body) in place of the hidden box parts: its meshes take the status glows
	# (silhouette, not an oval); the hit / heal flashes are left off it (they washed the cel bands out)
	var model := c.body.get_node_or_null("ToonBody")
	if model != null:
		var lasting: ShaderMaterial = null if h.get("Flash", false) else overlay
		for part in model.find_children("*", "MeshInstance3D", true, false):
			part.material_overlay = lasting


func _highlight_material(h: Dictionary) -> ShaderMaterial:
	if _fill_shader == null:
		_fill_shader = Shader.new()
		_fill_shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back;
uniform vec4 fill : source_color;
void fragment() { ALBEDO = fill.rgb; ALPHA = fill.a; }
"""
		_outline_shader = Shader.new()
		_outline_shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, cull_front, depth_draw_never;
uniform vec4 outline : source_color;
uniform float grow = 0.09;
void vertex() { VERTEX += NORMAL * grow; }
void fragment() { ALBEDO = outline.rgb; ALPHA = outline.a; }
"""
	var fill := ShaderMaterial.new()
	fill.shader = _fill_shader
	fill.set_shader_parameter("fill", Color(h.Fill, h.FillAlpha))
	if h.OutlineAlpha > 0.0:
		var edge := ShaderMaterial.new()
		edge.shader = _outline_shader
		edge.set_shader_parameter("outline", Color(h.Outline, h.OutlineAlpha))
		fill.next_pass = edge
	return fill


## A short-lived copy of a body in one colour, left where it stands (dash afterimages).
func afterimage(c: Combatant, color: Color, life: float, transparency := 0.4) -> Node3D:
	if not is_instance_valid(c) or c.body == null:
		return null
	var ghost := Node3D.new()
	add_child(ghost)
	ghost.global_transform = c.body.global_transform
	var parts := []
	for source in c.body.get_children():
		if source is MeshInstance3D:
			var copy := MeshInstance3D.new()
			copy.mesh = source.mesh
			copy.transform = source.transform
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.albedo_color = Color(color, 1.0 - transparency)
			copy.material_override = m
			copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			ghost.add_child(copy)
			parts.append(m)
	var born := Sched.clock()
	var conn := on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var f := (Sched.clock() - born) / maxf(life, 0.01)
		if f >= 1.0 or not is_instance_valid(ghost):
			conn.stop()
			if is_instance_valid(ghost):
				ghost.queue_free()
			return
		for m in parts:
			m.albedo_color.a = (1.0 - transparency) * (1.0 - f)
	return ghost
