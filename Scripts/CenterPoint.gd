extends Panel
class_name CenterPoint

@onready var icon = $OwnerIcon_TextureRect
@onready var troop_count_label = $TroopCount_Label
# Territory-name label (map only).
const _TERRITORY_NAME_LABEL_NAME := "TerritoryName_Label"
@export var show_territory_name_on_map: bool = true
# Render-order control so selection arrows always appear on top.
const _SELECTED_Z_INDEX: int = 2
var _base_z_index: int = 0
#points that are bordered with this country
@export var ConnectedPoints: Array[NodePath] = []
var _connected_points_cache: Array[CenterPoint] = []

func get_connected_points() -> Array[CenterPoint]:
	# Resolve exported NodePaths into actual CenterPoint references.
	# This keeps the property editable in the inspector and stable in @tool scripts.
	_connected_points_cache.clear()
	for p in ConnectedPoints:
		if p == NodePath("") or str(p).is_empty():
			continue
		var n := get_node_or_null(p)
		if n is CenterPoint:
			_connected_points_cache.append(n)
	return _connected_points_cache

# Avoid circular class-resolution issues in the editor/linter (CenterPoint <-> Game).
var game
var button:Button
var Owner:int#player Id
var troop_count:int
var toReinforce:int

var lines:Dictionary
var floating_number:LabelFx
var active_line_tweens:Array[Tween]

# Debounced troop-count FX for spammy reinforce clicks:
# - show floating +N immediately (can merge)
# - delay the count+highlight until the player stops spamming briefly
var _reinforce_fx_timer: Timer
var _reinforce_burst_base: int = -1
var _reinforce_burst_target: int = -1
var _reinforce_burst_seq: int = 0
var _reinforce_last_floater: LabelFx
var _reinforce_count_tween: Tween

func _ready():
	_base_z_index = z_index
	game = Game.instance
	for child in get_children():
		if child is Button:
			button = child
			break
	button.pressed.connect(on_button_pressed)
	_ensure_territory_name_label()
	# Debounce timer for reinforce FX.
	_reinforce_fx_timer = Timer.new()
	_reinforce_fx_timer.one_shot = true
	_reinforce_fx_timer.wait_time = 0.25
	_reinforce_fx_timer.timeout.connect(_on_reinforce_fx_debounced_timeout)
	add_child(_reinforce_fx_timer)
	return

func _is_map_center_point() -> bool:
	# Only show territory names for the CenterPoints on the main map.
	# Dice battle board CenterPoints reuse this script but should not show names.
	var p: Node = get_parent()
	while p != null:
		if p.name == "Countries_centerPoints":
			return true
		p = p.get_parent()
	return false

func _format_territory_name_for_label(n: String) -> String:
	# Force long multi-word names onto a second line for readability.
	var s := n.strip_edges()
	if s.is_empty():
		return ""
	var words: PackedStringArray = s.split(" ", false)
	if words.size() <= 1:
		return s
	# Only force-wrap when it's "long enough" to benefit from two lines.
	if s.length() <= 12:
		return s
	if words.size() == 2:
		return "%s\n%s" % [words[0], words[1]]

	# 3+ words: split near the middle by total character count.
	var best_i := 1
	var best_diff := 999999
	for i in range(1, words.size()):
		var left: String = " ".join(words.slice(0, i))
		var right: String = " ".join(words.slice(i, words.size()))
		var diff: int = abs(int(left.length() - right.length()))
		if diff < best_diff:
			best_diff = diff
			best_i = i
	var left_best: String = " ".join(words.slice(0, best_i))
	var right_best: String = " ".join(words.slice(best_i, words.size()))
	return "%s\n%s" % [left_best, right_best]

func _ensure_territory_name_label() -> void:
	if not show_territory_name_on_map:
		return
	if not _is_map_center_point():
		return
	if get_node_or_null(_TERRITORY_NAME_LABEL_NAME) != null:
		return

	var lbl := Label.new()
	lbl.name = _TERRITORY_NAME_LABEL_NAME
	lbl.text = _format_territory_name_for_label(name)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Above the map texture.
	lbl.z_index = 0

	# Layout: centered under the 50x50 circle, wider for long names.
	var w := clampi(int(name.length() * 12), 170, 320)
	var h := 64
	lbl.anchor_left = 0.5
	lbl.anchor_right = 0.5
	lbl.anchor_top = 1.0
	lbl.anchor_bottom = 1.0
	lbl.offset_left = -int(w * 0.5)
	lbl.offset_right = int(w * 0.5)
	# Keep it just below the CP (nearly tangent) without overlapping the troop label.
	lbl.offset_top = 2
	lbl.offset_bottom = h

	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Important: keep text pinned to the top of the label box so it doesn't look "too low".
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.max_lines_visible = 3
	# Don't clip/ellipsis long names; let them wrap.
	lbl.clip_text = false
	lbl.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING

	## Styling: clear on top of the map texture.
	lbl.add_theme_font_size_override("font_size", 20)
	lbl.add_theme_color_override("font_color", Color.WHITE)
	#lbl.add_theme_color_override("font_outline_color", Color.BLACK)
	lbl.add_theme_constant_override("line_spacing", -5)

	## Thicker outline + subtle shadow to read as "bolder" on busy backgrounds.
	#lbl.add_theme_constant_override("outline_size", 8)
	lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.95))
	#lbl.add_theme_color_override("font_shadow_color", Color.BLACK)
	#lbl.add_theme_constant_override("shadow_offset_x", 1)
	#lbl.add_theme_constant_override("shadow_offset_y", 1)
	lbl.add_theme_constant_override("shadow_outline_size", 7)

	add_child(lbl)
	return

func _draw() -> void:
	if game.selected_center_point == self:
		var start_pos
		var _end_pos
		var end_node
		
		for line in lines:
			end_node = line
			var color = Color.WHITE
			if game.isTransferMode:
				if Owner == end_node.Owner:
					color = Color.DODGER_BLUE
			elif not game.isTransferMode:
				color = Color.ORANGE_RED
				"""if end_node.Owner == Owner:
					color = Color.WEB_GRAY
				else:
					color = Color.ORANGE_RED"""
			
			start_pos = get_rect().size *0.5  # Center of the current node
			var direction = (end_node.global_position - global_position).normalized()  # Direction of the line
			
			_end_pos = end_node.global_position - global_position + size*0.5  # Convert to local space
			start_pos += direction * 25  # Push start position outwards
			_end_pos -= direction * 25  # Push end position inwards
			#draw_line(start_pos, end_pos, Color.WHITE, 7)
			#draw_multiline([start_pos, end_pos],Color.WHITE, 7)
			
			#var direction = (points[1] - points[0]).normalized()
			var arrow_size = 20
			var perpendicular = Vector2(-direction.y, direction.x)
			var arrow_tip = lines[line]
			var arrow_left = arrow_tip - direction * arrow_size + perpendicular * arrow_size * 0.5
			var arrow_right = arrow_tip - direction * arrow_size - perpendicular * arrow_size * 0.5
			draw_polygon([arrow_tip, arrow_left, arrow_right], [color])
			draw_line(start_pos, arrow_tip-direction*Vector2(arrow_size*0.5,arrow_size*0.5), color, 4, true)
			#print("drawing line...")
	return

func update_line(new_end_point, end_node):
	lines[end_node] = new_end_point
	queue_redraw()
	#print("line animating")
	return

func on_button_pressed():
	if game.isPaused:
		return
	# Block board clicks during dice battle to prevent re-roll exploit.
	if game.board_input_locked:
		return
	if game.is_initial_phase:
		if game.canReinforce and is_my_center_point():
			game.request_reinforce(name, 1)
		return
	if not game.isMyTurn:
		return
	
	if game.isTransferMode:
		if game.selected_center_point == null and troop_count > 1 and is_my_center_point():
			GameManager.instance.play_ui_sound("res://Resources/Sounds/select_sound_a.mp3")
			if multiplayer.is_server():
				game.broadcast_select_center_point.rpc(name)
			else:
				game.request_select_center_point.rpc_id(1, name)
		elif game.selected_center_point != null and game.selected_center_point != self and is_my_center_point():
			if game.selected_center_point.get_connected_points().has(self):
				var transfer_modal = GameManager.newModal_slider(game.hud, tr("UI_MOVE_TROOPS"), transfer_troops, 1, game.selected_center_point.troop_count - 1) as CModal
				transfer_modal.set_cp(game.selected_center_point, self)
				game.selected_center_point.animate_line_to.rpc(name,true)
			elif troop_count > 1:
				if multiplayer.is_server():
					game.broadcast_select_center_point.rpc(name)
				else:
					game.request_select_center_point.rpc_id(1, name)
		elif game.selected_center_point == self:
			if multiplayer.is_server():
				game.clear_ui_selection.rpc()
			else:
				game.request_clear_selection.rpc_id(1)
	elif game.canReinforce and is_my_center_point():
		game.request_reinforce(name, 1)
	elif is_owned_by_current_turn_player() and troop_count > 1:
		if game.selected_center_point == null:
			if multiplayer.is_server():
				game.broadcast_select_center_point.rpc(name)
			else:
				game.request_select_center_point.rpc_id(1, name)
			GameManager.instance.play_ui_sound("res://Resources/Sounds/select_sound_a.mp3")
		elif game.selected_center_point != self:
			if multiplayer.is_server():
				game.broadcast_select_center_point.rpc(name)
			else:
				game.request_select_center_point.rpc_id(1, name)
			GameManager.instance.play_ui_sound("res://Resources/Sounds/select_sound_a.mp3")
		elif game.selected_center_point == self:
			if multiplayer.is_server():
				game.clear_ui_selection.rpc()
			else:
				game.request_clear_selection.rpc_id(1)
	else:
		if game.selected_center_point == null or not game.selected_center_point.get_connected_points().has(self):
			return
		# Safety: a CP can remain selected after dice losses reduce it to 1 troop.
		# Prevent attacking from a 1-troop territory (must leave at least 1 behind).
		if game.selected_center_point.troop_count <= 1:
			if multiplayer.is_server():
				game.clear_ui_selection.rpc()
			else:
				game.request_clear_selection.rpc_id(1)
			return
		if game.active_players[game.current_turn_number].onlineID == Owner:
			return
		if not GameManager.instance.Peers.has(Owner):
			return
		if multiplayer.is_server():
			game.Attack(game.selected_center_point.name, self.name)
		else:
			game.Attack.rpc_id(1, game.selected_center_point.name, self.name)
	return

func setOwner(playerId):
	# Robust against late RPCs / leaving match:
	# - GameManager.Peers can be cleared on exit_game()
	# - playerId might refer to a bot/human that no longer exists in Peers
	var gm := GameManager.instance
	var canvasItem := icon as CanvasItem
	Owner = int(playerId)
	if gm == null or gm.Peers == null:
		if canvasItem != null:
			canvasItem.self_modulate = Color.WHITE
		return
	if not gm.Peers.has(Owner):
		# Fallback: try to use active_players color (if we can resolve turn_number), else white.
		var fallback := Color.WHITE
		var game_inst = Game.instance
		if game_inst != null and game_inst.active_players != null:
			for tn in game_inst.active_players.keys():
				var ps: Dictionary = game_inst.active_players[tn]
				if int(ps.get("onlineID", -999)) == Owner and ps.has("color"):
					fallback = Color.from_string(str(ps.color), Color.WHITE)
					break
		if canvasItem != null:
			canvasItem.self_modulate = fallback
		return
	var peer: Dictionary = gm.Peers[Owner]
	if canvasItem != null:
		canvasItem.self_modulate = Color.from_string(str(peer.get("color", Color.WHITE.to_html(false))), Color.WHITE)
	return

func set_troop_count(amount:int, fx=null):
	var old_count := troop_count
	var difference = amount-troop_count
	troop_count = amount
	if fx == null:
		troop_count_label.text = str(troop_count)
		return
	if fx == LabelFx.FLOAT:
		# Debounced "spam-friendly" reinforce FX:
		# - keep the visible label at the burst start value
		# - show floating deltas immediately (merged by LabelFx)
		# - after spam stops, run one count+highlight to the final value
		_reinforce_burst_seq += 1
		_reinforce_burst_target = troop_count
		# If a count tween is currently running, keep it animating; don't snap the label
		# back to the burst base. We'll override only after the next floater burst finishes.
		var counting := _reinforce_count_tween != null and is_instance_valid(_reinforce_count_tween) and _reinforce_count_tween.is_running()
		if not counting:
			if _reinforce_burst_base < 0:
				_reinforce_burst_base = old_count
			troop_count_label.text = str(_reinforce_burst_base)
		_reinforce_last_floater = LabelFx.spawn_floating_number(troop_count_label, difference, true)
		if _reinforce_fx_timer:
			_reinforce_fx_timer.stop()
			_reinforce_fx_timer.start()
	elif fx == LabelFx.FLOAT_AND_COUNT:
		# Immediate (non-debounced) sequence used for diceboard CenterPoint placeholders:
		# floating +/−, then count+highlight to the new value.
		var base_count: int = old_count
		var target_count: int = troop_count
		var delta: int = difference
		troop_count_label.text = str(base_count)

		var start_count_fx := func() -> void:
			# If another update superseded this one, don't run stale FX.
			if troop_count != target_count:
				return
			troop_count_label.text = str(base_count)
			LabelFx.set_text_count_and_highlight_fx(troop_count_label, base_count, target_count, 1.25, true, delta)

		var floater := LabelFx.spawn_floating_number(troop_count_label, delta, true)
		if floater != null and is_instance_valid(floater) and floater.current_tween != null:
			floater.current_tween.finished.connect(start_count_fx)
		else:
			start_count_fx.call()
	elif fx == LabelFx.COUNT_HIGHLIGHTED:
		troop_count_label.text = str(old_count)
		var t2 := LabelFx.set_text_count_and_highlight_fx(troop_count_label, old_count, troop_count, 1.25, true, difference)
		if t2 != null:
			await t2.finished
		
	return

func _on_reinforce_fx_debounced_timeout() -> void:
	# Kick the async runner without blocking the timer callback.
	call_deferred("_run_reinforce_burst_fx_async", _reinforce_burst_seq)
	return

func _run_reinforce_burst_fx_async(seq: int) -> void:
	# If another reinforce happened after we scheduled, skip.
	if seq != _reinforce_burst_seq:
		return
	if _reinforce_burst_base < 0 or _reinforce_burst_target < 0:
		return

	# Wait for the *latest* floater (if any) to finish.
	var floater := _reinforce_last_floater
	if floater != null and is_instance_valid(floater) and floater.current_tween != null:
		await floater.current_tween.finished
	# If another reinforce happened while we awaited, abort; the next timeout will handle it.
	if seq != _reinforce_burst_seq:
		return

	# If a count tween is running, only override it *now* (after the floater burst).
	if _reinforce_count_tween != null and is_instance_valid(_reinforce_count_tween) and _reinforce_count_tween.is_running():
		_reinforce_count_tween.kill()

	# Start value is whatever is currently visible (may be mid-count).
	var start_val: int = troop_count_label.text.to_int()
	_reinforce_burst_base = start_val
	troop_count_label.text = str(start_val)
	_reinforce_count_tween = LabelFx.set_text_count_and_highlight_fx(
		troop_count_label,
		start_val,
		_reinforce_burst_target,
		1.25,
		true,
		_reinforce_burst_target - start_val
	)
	var t := _reinforce_count_tween
	if t != null:
		await t.finished
	# If another reinforce happened while we awaited, let the newer burst win.
	if seq != _reinforce_burst_seq:
		return

	# Commit displayed value and clear burst state.
	troop_count_label.text = str(_reinforce_burst_target)
	_reinforce_burst_base = -1
	_reinforce_burst_target = -1
	_reinforce_last_floater = null
	_reinforce_count_tween = null
	return

@rpc("any_peer","call_local","reliable")
func set_as_selected():
	game.selected_center_point = self
	# Ensure arrows drawn in _draw() are above other CPs + labels.
	z_index = maxi(_base_z_index, _SELECTED_Z_INDEX)
	var sb = GameManager.instance.selected_Stylebox as StyleBoxFlat
	if game.isTransferMode:
		sb.bg_color = Color.DODGER_BLUE
	else:
		sb.bg_color = Color.ORANGE_RED
	add_theme_stylebox_override("panel", GameManager.instance.selected_Stylebox)
	
	if game.isTransferMode:
		show_connected_center_points_friendly()
	else:
		show_connected_center_points_enemy()
	return

@rpc("any_peer","call_local","reliable")
func unselect():
	game.selected_center_point = null
	# Restore base render order.
	z_index = _base_z_index
	# Stop any in-flight line tweens so they don't keep writing into `lines` after we clear it.
	lines.clear()
	if active_line_tweens.size() > 0:
		for tween in active_line_tweens:
			if tween != null and is_instance_valid(tween):
				tween.kill()
	active_line_tweens.clear()
	queue_redraw()
	remove_theme_stylebox_override("panel")
	add_theme_stylebox_override("panel", GameManager.instance.original_stylebox)
	return

@rpc("any_peer","call_local","reliable")
func animate_line_to(end_node, clear_lines=false):
	# Convert string/string_name to CenterPoint if needed
	if typeof(end_node) == TYPE_STRING_NAME or typeof(end_node) == TYPE_STRING:
		var cp_name := str(end_node)
		if Game.instance != null and Game.instance.center_points.has(cp_name):
			end_node = Game.instance.center_points[cp_name] as CenterPoint
		else:
			push_warning("[CenterPoint] animate_line_to: CenterPoint '%s' not found" % cp_name)
			return
	
	# Ensure end_node is a valid CenterPoint before proceeding
	if not (end_node is CenterPoint):
		push_warning("[CenterPoint] animate_line_to: end_node is not a CenterPoint")
		return
	
	var target_cp: CenterPoint = end_node as CenterPoint
	if target_cp == null or not is_instance_valid(target_cp):
		push_warning("[CenterPoint] animate_line_to: invalid target CenterPoint")
		return
	
	#print("animating line from: ", self.name, " To ", target_cp.name)
	if clear_lines:
		lines.clear()
		if active_line_tweens.size() > 0:
			for tween in active_line_tweens:
				if tween != null and is_instance_valid(tween):
					tween.kill()
		active_line_tweens.clear()
	else:
		# Even if not clearing all lines, prevent double animations by stopping
		# any existing animation for this specific end_node before starting a new one.
		# This prevents re-animation glitches when RPCs arrive out of order or
		# when a client rapidly selects different CPs.
		if lines.has(target_cp):
			# Stop all active tweens (we can't easily map tweens to specific nodes,
			# but this is safe since show_connected_center_points_* already clears everything).
			# Then remove this node's line entry so we can start fresh.
			if active_line_tweens.size() > 0:
				for tween in active_line_tweens:
					if tween != null and is_instance_valid(tween):
						tween.kill()
				active_line_tweens.clear()
			lines.erase(target_cp)
			
	var start_pos = get_rect().size *0.5  # Center of the current node
	var direction = (target_cp.global_position - global_position).normalized()  # Direction of the line
	var end_pos = target_cp.global_position - global_position + size*0.5  # Convert to local space
	start_pos += direction * 25  # Push start position outwards
	end_pos -= direction * 25  # Push end position inwards
	lines[target_cp] = start_pos
	
	var new_tween = create_tween()
	new_tween.tween_method(update_line.bind(target_cp),start_pos,end_pos, 0.5).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	active_line_tweens.append(new_tween)

func show_connected_center_points():
	# Kill any previous line animations to avoid "double animation" glitches.
	lines.clear()
	if active_line_tweens.size() > 0:
		for tween in active_line_tweens:
			if tween != null and is_instance_valid(tween):
				tween.kill()
	active_line_tweens.clear()
	for end_node:CenterPoint in get_connected_points():
		animate_line_to(end_node)
		#print("Creating animated Lines..")

func show_connected_center_points_enemy():
	# Kill any previous line animations to avoid "double animation" glitches.
	lines.clear()
	if active_line_tweens.size() > 0:
		for tween in active_line_tweens:
			if tween != null and is_instance_valid(tween):
				tween.kill()
	active_line_tweens.clear()
	for end_node:CenterPoint in get_connected_points():
		if not end_node.Owner == game.selected_center_point.Owner:
			animate_line_to(end_node)

func show_connected_center_points_friendly():
	# Kill any previous line animations to avoid "double animation" glitches.
	lines.clear()
	if active_line_tweens.size() > 0:
		for tween in active_line_tweens:
			if tween != null and is_instance_valid(tween):
				tween.kill()
	active_line_tweens.clear()
	for end_node:CenterPoint in get_connected_points():
		if end_node.Owner == game.selected_center_point.Owner:
			animate_line_to(end_node)

func transfer_troops(amount):
	# Important: end-turn ordering must be host-authoritative, otherwise the host can
	# advance the turn before the transfer is applied/broadcast, causing desync
	# (stuck arrows, -1 troops on other clients).
	var from_cp: String = str(game.selected_center_point.name)
	var to_cp: String = str(name)
	if multiplayer.is_server():
		game.request_transfer_and_end_turn(from_cp, to_cp, amount)
	else:
		game.request_transfer_and_end_turn.rpc_id(1, from_cp, to_cp, amount)
	return
	
func is_owned_by_current_turn_player()->bool:
	return game.active_players[game.current_turn_number].onlineID == Owner

func is_my_center_point()->bool:
	return Owner == multiplayer.get_unique_id()

func apply_reinforce_vfx():
	
	return

func toggleReinforceIcon(toggle:bool):
	if toggle:
		#troop_count_label.position.x = size.x*0.3
		#troop_count_label.position.y = size.y
		troop_count_label.z_index = 1
		"button.modulate.a = 0.5"
		"button.icon = REINFORCE_ICON"
		"button.expand_icon = true"
		
		"var cp_name_label = Label.new() as Label
		add_child(cp_name_label)
		cp_name_label.text = name
		cp_name_label.position.y = -cp_name_label.size.y"
		
		#broadcast toggle reinforcement
		
		button.flat = false
		GameManager.animate_panel_opening(button)
	else:
		troop_count_label.position = size*0.6
		var tween = create_tween()
		tween.tween_property(button, "modulate:a", 0.0, 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tween.parallel().tween_property(button, "scale", Vector2.ZERO, 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		await tween.finished
		button.scale = Vector2.ONE # this is important to detect pressed for other purpose
		#button.icon = null
	return
