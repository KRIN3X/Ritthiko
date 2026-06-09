extends Label
class_name LabelFx

enum {FLOAT, FLOAT_IN, FLOAT_OUT, COUNT, COUNT_HIGHLIGHTED, FLOAT_AND_COUNT}

var float_distance: int = 50  # How far the number moves
var duration: float = 1.3  # How long the effect lasts

var effect = -1

var current_tween:Tween
var label_ref:Label

static var floaters:Dictionary#{label, floater_labelFX}

# Spawns floating labels into a dedicated overlay Control so we don't add children
# into Containers (HBox/VBox/etc.) which causes layout shifting.
static func _find_ancestor_by_name(from: Node, ancestor_name: String) -> Node:
	var p: Node = from
	while p != null:
		if str(p.name) == ancestor_name:
			return p
		p = p.get_parent()
	return null

static func _get_floating_fx_layer(from: Node) -> Control:
	if from == null:
		return null

	# If we're inside the dice battle panel, spawn floaters *inside* it so they
	# draw above the panel background (the panel uses high z_index).
	var dice_panel := _find_ancestor_by_name(from, "DiceBattle_Panel")
	if dice_panel != null and dice_panel is Control:
		var dice_layer := (dice_panel as Control).get_node_or_null("DiceFloatingFxLayer") as Control
		if dice_layer != null and is_instance_valid(dice_layer):
			return dice_layer
		dice_layer = Control.new()
		dice_layer.name = "DiceFloatingFxLayer"
		dice_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dice_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
		dice_layer.offset_left = 0
		dice_layer.offset_top = 0
		dice_layer.offset_right = 0
		dice_layer.offset_bottom = 0
		# Keep it above all dice panel content.
		dice_layer.z_as_relative = true
		dice_layer.z_index = 200
		(dice_panel as Control).add_child(dice_layer)
		return dice_layer

	var tree := from.get_tree()
	if tree == null:
		return null
	var scene := tree.current_scene
	if scene == null:
		scene = tree.root
	if scene == null:
		return null

	var layer := scene.get_node_or_null("FloatingFxLayer") as Control
	if layer != null and is_instance_valid(layer):
		return layer

	layer = Control.new()
	layer.name = "FloatingFxLayer"
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Try to size it to the viewport. Anchors work when parent is Control.
	if scene is Control:
		layer.set_anchors_preset(Control.PRESET_FULL_RECT)
		layer.offset_left = 0
		layer.offset_top = 0
		layer.offset_right = 0
		layer.offset_bottom = 0
	layer.z_as_relative = false
	# Render above map CenterPoints (selected CP z_index=2), but below top HUD panels (dice panel z_index=100).
	layer.z_index = 3
	scene.add_child(layer)
	return layer

#static effects presets that can be used directly.
static func set_text_highlightedFx(label: Label, value, maxScale = 1.5, isColored := false, delta_hint: int = 0) -> void:
	var oldVal = label.text.to_int()
	var diff := int(value) - int(oldVal)
	var delta_sign := delta_hint
	if delta_sign == 0:
		delta_sign = diff
	var tween = label.create_tween() as Tween
	var fx_duration = 1.3
	var original_color = Color.WHITE_SMOKE # Save original color
	var color
	label.pivot_offset = label.size*0.5

	# If the text is already updated (diff==0), still do the highlight pulse
	# (this is the common case for CenterPoint troop labels where we set text first).
	if diff != 0:
		tween.tween_method((func(val):label.text = str(val)),oldVal,value, fx_duration * 0.5)

	tween.parallel().tween_property(label,"scale",Vector2(maxScale,maxScale), fx_duration*0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if isColored and delta_sign != 0:
		color = Color.GREEN if delta_sign > 0 else Color.RED
		tween.parallel().tween_property(label, "modulate", color, fx_duration * 0.5)
	tween.tween_property(label,"scale",Vector2(1.0,1.0), fx_duration*0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if isColored and delta_sign != 0:
		tween.parallel().tween_property(label, "modulate", original_color, fx_duration * 0.5)
		
	return

static func spawn_floating_number(label:Label, value, isColored=false)->LabelFx:
	if floaters.has(label):
		var existing: Variant = floaters[label]
		# If the stored node was already freed, clean up the map entry.
		if existing == null or not is_instance_valid(existing):
			floaters.erase(label)
		else:
			var active_floater := existing as Label
			value += int(active_floater.text)
			active_floater.queue_free()
		
	var floating_number = label.duplicate()
	var script = preload("res://Scripts/LabelFx.gd")
	floating_number.set_script(script)
	# Add into overlay layer to avoid shifting any Container layouts.
	var fx_layer := _get_floating_fx_layer(label)
	if fx_layer != null:
		fx_layer.add_child(floating_number)
	else:
		# Fallback: if no scene yet, keep old behavior.
		label.get_parent().add_child(floating_number)
		label.get_parent().move_child(floating_number, maxi(0, label.get_index() - 1))
	# After parenting, force absolute anchoring so the duplicated Control doesn't
	# re-layout itself based on its original anchors (common on CenterPoint labels).
	if floating_number is Control:
		(floating_number as Control).set_anchors_preset(Control.PRESET_TOP_LEFT)
		(floating_number as Control).offset_right = (floating_number as Control).offset_left + (label as Control).size.x
		(floating_number as Control).offset_bottom = (floating_number as Control).offset_top + (label as Control).size.y
	# Place it at the same on-screen position as the source label (canvas-space correct).
	if fx_layer != null and fx_layer is CanvasItem:
		var canvas_pos: Vector2 = (label as CanvasItem).get_global_transform_with_canvas().origin
		var local_pos: Vector2 = (fx_layer as CanvasItem).get_global_transform_with_canvas().affine_inverse() * canvas_pos
		(floating_number as Control).position = local_pos
	else:
		floating_number.global_position = label.global_position
	floating_number.remove_theme_stylebox_override("normal")
	floating_number.text = str(value)
	if isColored:
		if value > 0:
			floating_number.add_theme_color_override("font_color", Color.WEB_GREEN)  # Green for positive
			floating_number.add_theme_color_override("font_outline_color", Color.BLACK)
			floating_number.add_theme_color_override("outline_size", 3)
			floating_number.text = str("+", value)
			floating_number.set_effect(LabelFx.FLOAT_IN)
			floating_number.duration = 1.0
		else:
			floating_number.set_effect(LabelFx.FLOAT_OUT)
			floating_number.add_theme_color_override("font_color", Color(1, 0, 0))  # Red for negative
			floating_number.duration = 1.0
	floaters[label] = floating_number
	floating_number.label_ref = label
	floating_number.start_effect()
	return floating_number

static func clear_floater_for(label: Label) -> void:
	# Removes the currently active floater (if any) tied to a given source label.
	if label == null or not is_instance_valid(label):
		return
	if not floaters.has(label):
		return
	var f: Variant = floaters[label]
	floaters.erase(label)
	# Avoid casting freed objects; always validate first.
	if f != null and is_instance_valid(f):
		(f as Node).queue_free()
	return

static func set_text_count_and_highlight_fx(label: Label, from_value: int, to_value: int, maxScale := 1.5, isColored := false, delta_hint: int = 0) -> Tween:
	# Combined effect: count (old -> new) while doing the highlight pulse.
	# Designed for CenterPoint troop labels: run this after the floating +/− finishes.
	if label == null or not is_instance_valid(label):
		return null

	var diff := int(to_value) - int(from_value)
	var delta_sign := delta_hint
	if delta_sign == 0:
		delta_sign = diff

	var tween := label.create_tween() as Tween
	var fx_duration := 1.0
	var original_color := label.modulate
	label.pivot_offset = label.size * 0.5

	# Count only if it actually changed.
	if diff != 0:
		tween.tween_method((func(val): label.text = str(int(round(val)))), float(from_value), float(to_value), fx_duration * 0.5)
	else:
		label.text = str(to_value)

	tween.parallel().tween_property(label, "scale", Vector2(maxScale, maxScale), fx_duration * 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if isColored and delta_sign != 0:
		var c := Color.GREEN if delta_sign > 0 else Color.RED
		tween.parallel().tween_property(label, "modulate", c, fx_duration * 0.5)

	tween.tween_property(label, "scale", Vector2(1.0, 1.0), fx_duration * 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if isColored and delta_sign != 0:
		tween.parallel().tween_property(label, "modulate", original_color, fx_duration * 0.5)
	return tween

func _ready():
	modulate.a = 1.0  # Ensure full opacity
	start_effect()

func start_effect():
	match effect:
		FLOAT_IN:
			_do_float_fx_inward()
		FLOAT_OUT:
			_do_float_fx_outward()
		COUNT_HIGHLIGHTED:
			_do_count_fx_highlighted()
	return
	
func set_effect(fxIndex:int):
	effect = fxIndex
	return

func _do_count_fx_highlighted():
	var tween = create_tween() as Tween
	tween.tween_property(self,"scale",1.5, duration).set_trans(Tween.TRANS_CUBIC)
	tween.tween_property(self,"scale",1.0, duration - 0.3)
	await tween.finished
	queue_free()

func _do_float_fx_outward():
	var tween = create_tween()
	
	# Move the label upwards
	tween.tween_property(self, "position", position + Vector2(0, -float_distance), duration)
	
	#resize font
	scale = Vector2(1.5,1.5)
	tween.parallel().tween_property(self, "scale", Vector2(2, 2), duration)
	
	# Fade out the text
	#tween.parallel().tween_property(self, "modulate:a", 0.2, duration).set_ease(Tween.EASE_OUT)
	
	current_tween = tween
	
	# Destroy the node after animation
	await tween.finished
	queue_free()
	return

func _do_float_fx_inward():
	var tween = create_tween()
	
	#move label inwards
	var oPosition = position
	self.position = position + Vector2(0, -float_distance)
	tween.tween_property(self, "position", oPosition, duration).set_trans(Tween.TRANS_CUBIC)
	
	#resize font
	scale = Vector2(1.5,1.5)
	tween.parallel().tween_property(self, "scale", Vector2(1, 1), duration)
	
	# Fade out the text
	tween.parallel().tween_property(self, "modulate:a", 0.5, duration)
	
	current_tween = tween
	
	# Destroy the node after animation
	await tween.finished
	queue_free()
	return
	
func _do_count_fx():
	#delete it
	
	return

func add_float_outward_fx():
	
	return
