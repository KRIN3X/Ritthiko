extends Node
class_name GamePlayerInfoPanelHandler

# NOTE: Use get_node_or_null so prefab edits don't hard-crash @implicit_ready().
@onready var player_name_label: Label = get_node_or_null("VBoxContainer/Nickname_Label") as Label
@onready var reinforcements_label: Label = get_node_or_null("VBoxContainer/TopRow/StatsVBox/ReinforcementsRow/Value") as Label
@onready var troops_label: Label = get_node_or_null("VBoxContainer/TopRow/StatsVBox/TroopsRow/Value") as Label
@onready var territories_label: Label = get_node_or_null("VBoxContainer/TopRow/StatsVBox/TerritoriesRow/Value") as Label
@onready var _turn_icon_container: Control = get_node_or_null("VBoxContainer/TopRow/ColorDot") as Control
@onready var _turn_glow: Panel = get_node_or_null("VBoxContainer/TopRow/ColorDot/TurnGlow") as Panel
@onready var _color_dot_icon: TextureRect = get_node_or_null("VBoxContainer/TopRow/ColorDot/Icon") as TextureRect

var _turn_tween: Tween
var _turn_active: bool = false

var _player:Dictionary

func setPlayer(player):
	_player = player
	# Apply player color to the CenterPoint icon.
	if _color_dot_icon == null or not is_instance_valid(_color_dot_icon):
		# Prefab may have been edited; avoid crashing the game.
		return

	var c := Color.WHITE
	if GameManager.instance != null and GameManager.instance.Peers != null and GameManager.instance.Peers.has(player.onlineID):
		var peer = GameManager.instance.Peers[player.onlineID]
		var raw = null
		# Peer is stored as a Dictionary (uploaded player info), but be defensive.
		if peer is Dictionary:
			if (peer as Dictionary).has("color"):
				raw = (peer as Dictionary)["color"]
		else:
			# Fallback if something is stored as an object with a `color` property.
			raw = peer.color if ("color" in peer) else null
		if raw is Color:
			c = raw
		elif raw != null:
			var s := str(raw).strip_edges()
			if not s.is_empty():
				if not s.begins_with("#"):
					s = "#" + s
				c = Color.from_string(s, Color.WHITE)

	# Apply tint (set both to avoid edge cases with inherited modulation).
	_color_dot_icon.modulate = c
	_color_dot_icon.self_modulate = c
	#turn_number_label.get_theme_stylebox("normal", "Label").bg_color = Color(GameManager.instance.Peers[player.onlineID].color)
	#player_name_label.add_theme_color_override("font_color", Color(GameManager.instance.Peers[player.onlineID].color))
	updateWhole()
	return

func set_turn_active(active: bool) -> void:
	if _turn_active == active:
		return
	_turn_active = active
	if _turn_icon_container == null or not is_instance_valid(_turn_icon_container):
		return
	if _turn_glow == null or not is_instance_valid(_turn_glow):
		return

	# Stop any previous animation.
	if _turn_tween != null and is_instance_valid(_turn_tween):
		_turn_tween.kill()
		_turn_tween = null
	_turn_icon_container.scale = Vector2.ONE

	if not active:
		_turn_glow.visible = false
		return

	_turn_glow.visible = true
	# Gentle pulse to attract attention without adding layout noise.
	_turn_tween = _turn_icon_container.create_tween()
	_turn_tween.set_loops() # infinite
	_turn_tween.tween_property(_turn_icon_container, "scale", Vector2(1.08, 1.08), 0.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_turn_tween.tween_property(_turn_icon_container, "scale", Vector2(1.0, 1.0), 0.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return

func highlight_as_own():
	# Keep highlight subtle in compact layout.
	if player_name_label == null or not is_instance_valid(player_name_label):
		return
	player_name_label.add_theme_constant_override("shadow_outline_size", 6)
	player_name_label.add_theme_color_override("font_shadow_color", Color.BLACK)
	return

func updateWhole():
	if _player == null:
		return
	if player_name_label == null or reinforcements_label == null or troops_label == null or territories_label == null:
		return
	player_name_label.text = _player.nickname
	#LabelFx.spawn_floating_number(reinforcements_label, difference, true)
	reinforcements_label.text = str(_player.reinforcements)
	troops_label.text = str(_player.troops)
	territories_label.text = str(_player.territories.size())
	return

func update_reinforcements(oldVal, newVal):
	var diff: int = int(newVal) - int(oldVal)
	LabelFx.set_text_count_and_highlight_fx(reinforcements_label, int(oldVal), int(newVal), 1.25, true, diff)
	return
	
func update_troops(_oldVal, newVal):
	var old_i: int = int(_oldVal)
	var new_i: int = int(newVal)
	var diff: int = new_i - old_i
	LabelFx.set_text_count_and_highlight_fx(troops_label, old_i, new_i, 1.25, true, diff)
	return
	
func update_territory_count(oldVal, newVal):
	var old_i: int = int(oldVal)
	var new_i: int = int(newVal)
	var diff: int = new_i - old_i
	LabelFx.set_text_count_and_highlight_fx(territories_label, old_i, new_i, 1.25, true, diff)
	return
