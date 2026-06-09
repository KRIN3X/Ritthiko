extends Panel
class_name DiceBattleHandler

static var instance:DiceBattleHandler

enum DICE{one, two, three, four, five, six}

@onready var cancel_button = $ActionBar_HBoxContainer/Cancel_Button as Button
@onready var attack_again_button = $ActionBar_HBoxContainer/AttackAgain_Button as Button
@onready var action_bar = $ActionBar_HBoxContainer as HBoxContainer

# Keep the dice UI stable: when both action buttons are hidden (common while defending),
# the HBoxContainer would otherwise collapse and make the dice area "jump" upward.
const _ACTION_BAR_MIN_HEIGHT_PX := 64.0

#Header
@onready var attacker_center_point_dup = $VSplitContainer/Header_PanelContainer/Attacker_Territory_Panel/HSplitContainer/CenterPoint_placeHolder as CenterPoint
@onready var att_territory_name_label = $VSplitContainer/Header_PanelContainer/Attacker_Territory_Panel/HSplitContainer/Territory_Name_Label as Label

@onready var defender_center_point_dup = $VSplitContainer/Header_PanelContainer/Defender_Territory_Panel/HSplitContainer/CenterPoint_placeHolder as CenterPoint
@onready var def_territory_name_label = $VSplitContainer/Header_PanelContainer/Defender_Territory_Panel/HSplitContainer/Territory_Name_Label as Label

#Dice Ground
@onready var att_pre_roll_panel = $VSplitContainer/Dice_Ground_HSplitContainer/AttackerSide_panel/PreRoll_Panel as Panel
@onready var att_center_point_preview = $VSplitContainer/Dice_Ground_HSplitContainer/AttackerSide_panel/PreRoll_Panel/CenterPoint_placeHolder as CenterPoint
@onready var att_one_radio_button = $VSplitContainer/Dice_Ground_HSplitContainer/AttackerSide_panel/PreRoll_Panel/One_Radio_Button as Button
@onready var att_two_radio_button = $VSplitContainer/Dice_Ground_HSplitContainer/AttackerSide_panel/PreRoll_Panel/Two_Radio_Button2 as Button
@onready var att_three_radio_button = $VSplitContainer/Dice_Ground_HSplitContainer/AttackerSide_panel/PreRoll_Panel/Three_Radio_Button as Button
@onready var roll_dice_attacker_button = $VSplitContainer/Dice_Ground_HSplitContainer/AttackerSide_panel/PreRoll_Panel/Roll_Dice_Attacker_Button as Button

@onready var def_pre_roll_panel = $VSplitContainer/Dice_Ground_HSplitContainer/DefenderSide_panel/PreRoll_Panel as Panel
@onready var def_center_point_preview = $VSplitContainer/Dice_Ground_HSplitContainer/DefenderSide_panel/PreRoll_Panel/CenterPoint_placeHolder as CenterPoint
@onready var def_one_radio_button = $VSplitContainer/Dice_Ground_HSplitContainer/DefenderSide_panel/PreRoll_Panel/One_Radio_Button as Button
@onready var def_two_radio_button = $VSplitContainer/Dice_Ground_HSplitContainer/DefenderSide_panel/PreRoll_Panel/Two_Radio_Button2 as Button
@onready var def_three_radio_button = $VSplitContainer/Dice_Ground_HSplitContainer/DefenderSide_panel/PreRoll_Panel/Three_Radio_Button as Button
@onready var roll_dice_defender_button = $VSplitContainer/Dice_Ground_HSplitContainer/DefenderSide_panel/PreRoll_Panel/Roll_Dice_Attacker_Button as Button

@onready var red_dice_placeholder = $VSplitContainer/Dice_Ground_HSplitContainer/AttackerSide_panel/red_dice_placeholder_VBoxContainer
@onready var blue_dice_placeholder = $VSplitContainer/Dice_Ground_HSplitContainer/DefenderSide_panel/blue_dice_placeholder_VBoxContainer


@export var red_dices:Array[Texture2D]
@export var blue_dices:Array[Texture2D]

var red_dice_buttons:Array[Button]
var blue_dice_buttons:Array[Button]

var attacker_cp_ref:CenterPoint
var defender_cp_ref:CenterPoint

var attacker_dice_count = 1
var defender_dice_count = 1

var attacker_dice_outcome:Array
var defender_dice_outcome:Array

var isDefending = false
var isCompared = false

# Dice winner highlight (per comparison)
var _winner_dice_tweens: Array[Tween] = []

func _init():
	instance = self
	return
	
func _ready():
	visible = false
	# Build button arrays (don't rely on typed-var auto-init).
	red_dice_buttons = [att_one_radio_button, att_two_radio_button, att_three_radio_button]
	blue_dice_buttons = [def_one_radio_button, def_two_radio_button, def_three_radio_button]

	# Wire dice count selection. Use `pressed` (not `toggled`) so programmatic
	# `button_pressed = true` in `set_dice_count()` doesn't spam RPCs / reset choices.
	att_one_radio_button.pressed.connect(func(): on_set_dice_count(1, true))
	att_two_radio_button.pressed.connect(func(): on_set_dice_count(2, true))
	att_three_radio_button.pressed.connect(func(): on_set_dice_count(3, true))
	def_one_radio_button.pressed.connect(func(): on_set_dice_count(1, false))
	def_two_radio_button.pressed.connect(func(): on_set_dice_count(2, false))
	def_three_radio_button.pressed.connect(func(): on_set_dice_count(3, false))

	attacker_center_point_dup.button.disabled = true
	defender_center_point_dup.button.disabled = true
	if attack_again_button:
		attack_again_button.visible = false
		attack_again_button.pressed.connect(_on_attack_again_button_pressed)
	_reserve_action_bar_height()
	_apply_action_bar_button_shapes()
	return

func _reserve_action_bar_height() -> void:
	if action_bar == null:
		return
	var h := float(_ACTION_BAR_MIN_HEIGHT_PX)
	if cancel_button != null:
		h = maxf(h, cancel_button.get_combined_minimum_size().y)
	if attack_again_button != null:
		h = maxf(h, attack_again_button.get_combined_minimum_size().y)
	action_bar.custom_minimum_size = Vector2(action_bar.custom_minimum_size.x, h)
	return

func _apply_action_bar_button_shapes() -> void:
	# Make the bottom action buttons look like a single segmented control:
	# left button rounded on left corners, right button rounded on right corners.
	# We duplicate the existing theme styleboxes so colors stay consistent.
	if attack_again_button == null or cancel_button == null:
		return
	if attack_again_button.visible:
		_apply_segmented_shape(attack_again_button, true, Color(0.22, 0.72, 0.45)) # subtle green
		_apply_segmented_shape(cancel_button, false, Color(0.75, 0.35, 0.22)) # subtle red/orange
	else:
		_apply_fully_rounded_shape(cancel_button, Color(0.62, 0.62, 0.62)) # neutral gray
	return

func _apply_action_bar_layout() -> void:
	# Reduce accidental taps on mobile by shrinking the bar when only "Close" is shown,
	# and slightly shrinking it when both buttons are present.
	if action_bar == null or cancel_button == null or attack_again_button == null:
		return

	if attack_again_button.visible:
		# Two-button mode: slightly narrower than before, buttons share space evenly.
		action_bar.offset_left = -240.0
		action_bar.offset_right = 240.0
		cancel_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		attack_again_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cancel_button.custom_minimum_size = Vector2.ZERO
	else:
		# Single-button mode: make Close a centered pill, not a full-width bar.
		action_bar.offset_left = -130.0
		action_bar.offset_right = 130.0
		cancel_button.size_flags_horizontal = 0
		cancel_button.custom_minimum_size = Vector2(260, 0)

	action_bar.queue_sort()
	_reserve_action_bar_height()
	return

func _apply_segmented_shape(btn: Button, is_left: bool, tint: Color) -> void:
	var states := ["normal", "hover", "pressed", "disabled", "focus"]
	for s in states:
		var base := btn.get_theme_stylebox(s)
		if base == null:
			continue
		if not (base is StyleBoxFlat):
			continue
		var sb := (base as StyleBoxFlat).duplicate() as StyleBoxFlat
		# Round outer corners and keep inner seam tighter.
		var outer := 18
		var inner := 0
		if is_left:
			sb.corner_radius_top_left = outer
			sb.corner_radius_bottom_left = outer
			sb.corner_radius_top_right = inner
			sb.corner_radius_bottom_right = inner
		else:
			sb.corner_radius_top_left = inner
			sb.corner_radius_bottom_left = inner
			sb.corner_radius_top_right = outer
			sb.corner_radius_bottom_right = outer
		var strength := 0.18
		if s == "hover":
			strength = 0.24
		elif s == "pressed":
			strength = 0.30
		elif s == "disabled":
			strength = 0.10
		sb.bg_color = _mix_color(sb.bg_color, tint, strength)
		btn.add_theme_stylebox_override(s, sb)
	return

func _apply_fully_rounded_shape(btn: Button, tint: Color) -> void:
	var states := ["normal", "hover", "pressed", "disabled", "focus"]
	for s in states:
		var base := btn.get_theme_stylebox(s)
		if base == null:
			continue
		if not (base is StyleBoxFlat):
			continue
		var sb := (base as StyleBoxFlat).duplicate() as StyleBoxFlat
		var r := 18
		sb.corner_radius_top_left = r
		sb.corner_radius_bottom_left = r
		sb.corner_radius_top_right = r
		sb.corner_radius_bottom_right = r
		var strength := 0.14
		if s == "hover":
			strength = 0.18
		elif s == "pressed":
			strength = 0.22
		elif s == "disabled":
			strength = 0.08
		sb.bg_color = _mix_color(sb.bg_color, tint, strength)
		btn.add_theme_stylebox_override(s, sb)
	return

func _mix_color(base: Color, tint: Color, amount: float) -> Color:
	# Linear blend preserving the original alpha.
	amount = clampf(amount, 0.0, 1.0)
	return Color(
		lerpf(base.r, tint.r, amount),
		lerpf(base.g, tint.g, amount),
		lerpf(base.b, tint.b, amount),
		base.a
	)

func _can_attack_again() -> bool:
	if Game.instance == null:
		return false
	if not visible:
		return false
	if not Game.instance.isMyTurn:
		return false
	if not isCompared:
		return false
	if attacker_cp_ref == null or defender_cp_ref == null:
		return false
	# Must still be an enemy territory and still connected.
	if attacker_cp_ref.Owner == defender_cp_ref.Owner:
		return false
	if not attacker_cp_ref.get_connected_points().has(defender_cp_ref):
		return false
	# Must be able to attack with at least 2 troops.
	if int(attacker_cp_ref.troop_count) <= 1:
		return false
	# Defender must still exist (not yet annexed/removed).
	if int(defender_cp_ref.troop_count) <= 0:
		return false
	return true

func _refresh_attack_again_button() -> void:
	if attack_again_button == null:
		return
	attack_again_button.visible = _can_attack_again()
	attack_again_button.disabled = not attack_again_button.visible
	_apply_action_bar_layout()
	_apply_action_bar_button_shapes()
	return

func setAttacker(cp:CenterPoint):
	attacker_center_point_dup.setOwner(cp.Owner)
	att_center_point_preview.setOwner(cp.Owner)
	att_territory_name_label.text = cp.name
	attacker_center_point_dup.set_troop_count(cp.troop_count)
	attacker_cp_ref = cp
	attacker_dice_outcome.clear()
	red_dice_placeholder.visible = false
	if Game.instance.isMyTurn:
		cancel_button.visible = true
		att_pre_roll_panel.visible = true
		if attacker_cp_ref.troop_count > 3:
			att_three_radio_button.disabled = false
			att_two_radio_button.disabled = false
			set_dice_count(3, true)
		elif attacker_cp_ref.troop_count == 3:
			att_three_radio_button.disabled = true
			att_two_radio_button.disabled = false
			set_dice_count(2, true)
		else:
			att_two_radio_button.disabled = true
			att_three_radio_button.disabled = true
			set_dice_count(1, true)
	else:
		att_pre_roll_panel.visible = false
		cancel_button.visible = true
		
	isCompared = false
	_refresh_attack_again_button()
	_reserve_action_bar_height()
	return

func setDefender(cp:CenterPoint):
	defender_center_point_dup.setOwner(cp.Owner)
	def_center_point_preview.setOwner(cp.Owner)
	def_territory_name_label.text = cp.name
	defender_center_point_dup.set_troop_count(cp.troop_count)
	defender_cp_ref = cp
	defender_dice_outcome.clear()
	blue_dice_placeholder.visible = false
	#print("[",multiplayer.get_unique_id(),"] setDefender reached! ")
	if cp.is_my_center_point():
		GameManager.instance.play_ui_sound("res://Resources/Sounds/small_alert.mp3")
		roll_dice_defender_button.disabled = true
		cancel_button.visible = false
		def_pre_roll_panel.visible = true
		isDefending = true
		if defender_cp_ref.troop_count > 2:
			def_three_radio_button.disabled = false
			def_two_radio_button.disabled = false
			set_dice_count(3, false)
		elif defender_cp_ref.troop_count == 2:
			def_three_radio_button.disabled = true
			def_two_radio_button.disabled = false
			set_dice_count(2, false)
		else:
			def_two_radio_button.disabled = true
			def_three_radio_button.disabled = true
			set_dice_count(1, false)
	else:
		cancel_button.visible = true
		def_pre_roll_panel.visible = false
		isDefending = false
		
	isCompared = false
	attacker_cp_ref.animate_line_to(cp, true)
	_refresh_attack_again_button()
	_reserve_action_bar_height()
	return

@rpc("any_peer","call_local","reliable")
func set_dice_count(count:int, isAttacker:bool):
	if isAttacker:
		attacker_dice_count = count
		att_center_point_preview.set_troop_count(count)
		if Game.instance.isMyTurn:
			red_dice_buttons[count-1].button_pressed = true
	else:
		defender_dice_count = count
		def_center_point_preview.set_troop_count(count)
		if defender_cp_ref != null and defender_cp_ref.is_my_center_point():
			blue_dice_buttons[count-1].button_pressed = true
	return

func on_set_dice_count(newVal, isAttacker):
	# Star topology: ensure host knows the selected dice count.
	set_dice_count(newVal, isAttacker)
	if multiplayer.is_server():
		set_dice_count.rpc(newVal, isAttacker)
	else:
		request_set_dice_count.rpc_id(1, newVal, isAttacker)
	return
	
func compare_outcome():
	var gm = GameManager.instance
	attacker_dice_outcome.sort()
	defender_dice_outcome.sort()
	
	#show outcome
	var attacker_wins = 0
	var lowest_dice_count
	if attacker_dice_outcome.size() > defender_dice_outcome.size():
		lowest_dice_count = defender_dice_outcome.size()
	elif attacker_dice_outcome.size() < defender_dice_outcome.size():
		lowest_dice_count = attacker_dice_outcome.size()
	else:
		lowest_dice_count = attacker_dice_outcome.size()
		
	for i in range(lowest_dice_count):
		if attacker_dice_outcome[(attacker_dice_outcome.size()-1) - i] > defender_dice_outcome[(defender_dice_outcome.size()-1) - i]:  # Compare highest to highest, etc.
			attacker_wins += 1
	
	var new_val
	#update attacker's status
	var att_loss = lowest_dice_count - attacker_wins
	var updated_count = attacker_center_point_dup.troop_count - att_loss
	if att_loss > 0:
		# Diceboard placeholders: show floating + count highlight.
		attacker_center_point_dup.set_troop_count(updated_count, LabelFx.FLOAT_AND_COUNT)
		attacker_cp_ref.set_troop_count(updated_count, LabelFx.COUNT_HIGHLIGHTED)
		# Always show map loss floaters, even if this client closed the dice panel.
		LabelFx.spawn_floating_number(attacker_cp_ref.troop_count_label, -att_loss, true)
		
	new_val = Game.instance.active_players[gm.Peers[attacker_cp_ref.Owner].turn_order].troops - att_loss
	Game.instance.update_player_property(gm.Peers[attacker_cp_ref.Owner].turn_order,"troops",new_val)
	
	#update defender's status
	var def_loss = attacker_wins
	if def_loss > 0:
		updated_count = defender_center_point_dup.troop_count - def_loss
		# Diceboard placeholders: show floating + count highlight.
		defender_center_point_dup.set_troop_count(updated_count, LabelFx.FLOAT_AND_COUNT)
		defender_cp_ref.set_troop_count(updated_count, LabelFx.COUNT_HIGHLIGHTED)
		# Always show map loss floaters, even if this client closed the dice panel.
		LabelFx.spawn_floating_number(defender_cp_ref.troop_count_label, -def_loss, true)
	
	new_val = Game.instance.active_players[gm.Peers[defender_cp_ref.Owner].turn_order].troops - def_loss
	Game.instance.update_player_property(gm.Peers[defender_cp_ref.Owner].turn_order,"troops",new_val)
	
	# Highlight winning dice (per compared pair).
	_reset_winner_dice_highlights()
	_highlight_winning_dice_pairs(int(lowest_dice_count))
	
	var atk_parts := PackedStringArray()
	var def_parts := PackedStringArray()
	for dice in attacker_dice_outcome:
		atk_parts.append(str(dice))
	for dice in defender_dice_outcome:
		def_parts.append(str(dice))
	var atk_dO := ", ".join(atk_parts)
	var def_dO := ", ".join(def_parts)

	# Localized dice outcome log (board chat).
	var att_color := "ffffff"
	var def_color := "ffffff"
	if GameManager.instance != null and GameManager.instance.Peers != null:
		if GameManager.instance.Peers.has(attacker_cp_ref.Owner):
			att_color = str(GameManager.instance.Peers[attacker_cp_ref.Owner].color)
		if GameManager.instance.Peers.has(defender_cp_ref.Owner):
			def_color = str(GameManager.instance.Peers[defender_cp_ref.Owner].color)
	var dice_msg := tr("GAME_DICE_OUTCOME_LINE") % [att_color, attacker_cp_ref.name, atk_dO, def_color, defender_cp_ref.name, def_dO]
	gm.insertTextToChat(dice_msg, "GIOCO", false)
	
	# Only the host decides whether an annex happens and broadcasts it.
	if multiplayer.is_server() and defender_cp_ref.troop_count == 0:
		if defender_cp_ref.is_my_center_point():
			GameManager.instance.play_ui_sound("res://Resources/Sounds/lost_territory_sound.mp3")
		elif attacker_cp_ref.is_my_center_point():
			GameManager.instance.play_ui_sound("res://Resources/Sounds/won_territory_sound.mp3")
		# Use authoritative rolled dice count (outcome size) instead of attacker_dice_count,
		# which can be stale/desynced early-game in star topology.
		var attacking: int = int(attacker_dice_outcome.size())
		var moving: int = attacking - (int(lowest_dice_count) - int(attacker_wins))
		Game.instance.AnnexTerritory(attacker_cp_ref.name, defender_cp_ref.name, moving)
	if attacker_cp_ref.troop_count == 1:
		attacker_cp_ref.unselect()
		#attacker_cp_ref = null
	
	cancel_button.visible = true
	cancel_button.disabled = false
	isCompared = true
	_refresh_attack_again_button()
	
	#attacker_cp_ref = null
	#defender_cp_ref = null
	return

func _on_attack_again_button_pressed() -> void:
	if not _can_attack_again():
		_refresh_attack_again_button()
		return
	# Prevent double-click spam while the host rebroadcasts the new attack.
	if attack_again_button:
		attack_again_button.disabled = true
	var from_name: String = str(attacker_cp_ref.name)
	var to_name: String = str(defender_cp_ref.name)
	# Host authoritative: clients ask host to start the next attack.
	if multiplayer.is_server():
		Game.instance.Attack(from_name, to_name)
	else:
		Game.instance.Attack.rpc_id(1, from_name, to_name)
	return


@rpc("authority", "call_local", "reliable")
func show_annex_visual(attacker_name: String, defender_name: String, moving_troops: int, attacker_remaining: int, new_owner_id: int) -> void:
	# Diceboard-only visual sync for annex troop transfer.
	# This runs on all peers (including spectators) so the dice panel doesn't get stuck showing 0.
	if not visible:
		return
	if attacker_cp_ref == null or defender_cp_ref == null:
		return
	# Only apply if this dice panel currently represents this battle.
	if att_territory_name_label.text != attacker_name or def_territory_name_label.text != defender_name:
		return

	attacker_center_point_dup.set_troop_count(attacker_remaining, LabelFx.FLOAT_AND_COUNT)
	defender_center_point_dup.setOwner(new_owner_id)
	defender_center_point_dup.set_troop_count(moving_troops, LabelFx.FLOAT_AND_COUNT)
	_spawn_diceboard_lerp(attacker_center_point_dup, defender_center_point_dup, moving_troops)
	return


func _spawn_diceboard_lerp(from: CenterPoint, to: CenterPoint, amount: int) -> void:
	# Local cosmetic lerp between the diceboard CP placeholders.
	var fx_node = from.duplicate() as CenterPoint
	from.get_parent().add_child(fx_node)
	fx_node.global_position = from.global_position
	fx_node.set_troop_count(amount)
	var tween = create_tween()
	tween.tween_property(fx_node, "global_position", to.global_position, 0.6).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.finished.connect(func(): fx_node.queue_free())
	return

@rpc("authority", "call_local", "reliable")
func update_attacker_dice_outcome(outcome):
	attacker_dice_outcome = outcome
	outcome.sort()
	outcome.reverse()
	#set dice animation
	# (was used for debugging)
	# var _s = red_dice_placeholder.get_children()
	
	for child in red_dice_placeholder.get_children():
		child.queue_free()
	
	for i in range(outcome.size()):
		red_dice_placeholder.add_child(create_dice(outcome[i], true))
		
	att_pre_roll_panel.visible = false
	red_dice_placeholder.visible = true
	_center_dice_placeholder_deferred(red_dice_placeholder)
	_reset_winner_dice_highlights()
	
	roll_dice_defender_button.disabled = false
	_bot_maybe_auto_defend_roll()
	# If defender outcome already arrived (RPC reordering / bot timing), resolve immediately.
	if not defender_dice_outcome.is_empty():
		compare_outcome()
	
	if defender_dice_count == 1:
		pass #play one dice sound
	
	GameManager.instance.play_ui_sound("res://Resources/Sounds/dice_roll.mp3")
	return


func _is_bot_owner(owner_id: int) -> bool:
	var gm := GameManager.instance
	if gm == null or gm.Peers == null:
		return false
	if not gm.Peers.has(owner_id):
		return false
	var p: Dictionary = gm.Peers[owner_id]
	return p != null and p.has("isBot") and bool(p.isBot)


func _bot_maybe_auto_defend_roll() -> void:
	# Host-only: if the defender is a bot, auto-roll defense dice after a human-like delay.
	if not multiplayer.is_server():
		return
	if defender_cp_ref == null:
		return
	if not _is_bot_owner(int(defender_cp_ref.Owner)):
		return
	if not defender_dice_outcome.is_empty():
		return
	if isCompared:
		return
	_bot_auto_defend_roll_async.call_deferred()


func _bot_auto_defend_roll_async() -> void:
	# Double-check state after the delay.
	await get_tree().create_timer(randf_range(0.7, 1.25)).timeout
	if not multiplayer.is_server():
		return
	if defender_cp_ref == null:
		return
	if not _is_bot_owner(int(defender_cp_ref.Owner)):
		return
	if not defender_dice_outcome.is_empty():
		return
	if isCompared:
		return
	# Ask for 3; host-side clamp will enforce legality and sync UI.
	_request_roll_dice_impl(3, false)

@rpc("authority", "call_local", "reliable")
func update_defender_dice_outcome(outcome):
	defender_dice_outcome = outcome
	outcome.sort()
	outcome.reverse()
	for child in blue_dice_placeholder.get_children():
		child.queue_free()
		
	for i in range(outcome.size()):
		blue_dice_placeholder.add_child(create_dice(outcome[i], false))
	def_pre_roll_panel.visible = false
	blue_dice_placeholder.visible = true
	_center_dice_placeholder_deferred(blue_dice_placeholder)
	_reset_winner_dice_highlights()
	if not attacker_dice_outcome.is_empty():
		compare_outcome()
	else:
		if Game.instance.isMyTurn:
			cancel_button.disabled = true
	
	if defender_dice_count == 1:
		pass #play one dice sound
	
	GameManager.instance.play_ui_sound("res://Resources/Sounds/dice_roll.mp3", true)
	return

func create_dice(dice_number, isAttacker) -> Control:
	# Wrap dice in a Control so we can attach a persistent outline overlay.
	var root := Control.new()
	root.custom_minimum_size = Vector2(60, 60)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var outline := Panel.new()
	outline.name = "WinOutline"
	outline.visible = false
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outline.set_anchors_preset(Control.PRESET_FULL_RECT)
	outline.offset_left = -4
	outline.offset_top = -4
	outline.offset_right = 4
	outline.offset_bottom = 4

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_width_left = 3
	sb.border_width_top = 3
	sb.border_width_right = 3
	sb.border_width_bottom = 3
	sb.corner_radius_top_left = 10
	sb.corner_radius_top_right = 10
	sb.corner_radius_bottom_left = 10
	sb.corner_radius_bottom_right = 10
	sb.border_color = Color(1, 1, 1, 0.9)
	sb.shadow_size = 8
	sb.shadow_color = Color(1, 1, 1, 0.35)
	outline.add_theme_stylebox_override("panel", sb)
	root.add_child(outline)

	var rect := TextureRect.new()
	rect.name = "Dice"
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	if isAttacker:
		rect.texture = red_dices[dice_number-1]
	else:
		rect.texture = blue_dices[dice_number-1]
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	root.add_child(rect)
	return root

func _reset_winner_dice_highlights() -> void:
	# Clear any previous highlight animations and restore default visuals.
	for tw in _winner_dice_tweens:
		if tw != null and is_instance_valid(tw):
			tw.kill()
	_winner_dice_tweens.clear()

	if red_dice_placeholder:
		for d in red_dice_placeholder.get_children():
			if d is CanvasItem:
				(d as CanvasItem).modulate = Color.WHITE
			if d is Control:
				(d as Control).scale = Vector2.ONE
				var o := (d as Control).get_node_or_null("WinOutline") as Panel
				if o != null:
					o.visible = false
	if blue_dice_placeholder:
		for d in blue_dice_placeholder.get_children():
			if d is CanvasItem:
				(d as CanvasItem).modulate = Color.WHITE
			if d is Control:
				(d as Control).scale = Vector2.ONE
				var o := (d as Control).get_node_or_null("WinOutline") as Panel
				if o != null:
					o.visible = false
	return

func _set_die_outline(die_root: Control, enabled: bool, color: Color) -> void:
	# Dice are spawned as a wrapper Control with a child Panel named WinOutline.
	if die_root == null or not is_instance_valid(die_root):
		return
	var outline := die_root.get_node_or_null("WinOutline") as Panel
	if outline == null:
		return
	outline.visible = enabled
	if not enabled:
		return

	var base_sb := outline.get_theme_stylebox("panel") as StyleBoxFlat
	if base_sb == null:
		return
	var sb := base_sb.duplicate() as StyleBoxFlat
	sb.border_color = Color(color.r, color.g, color.b, 0.95)
	sb.shadow_color = Color(color.r, color.g, color.b, 0.55)
	outline.add_theme_stylebox_override("panel", sb)
	return

func _pulse_winning_die(node: Control, tint: Color) -> void:
	if node == null or not is_instance_valid(node):
		return
	var ci := node as CanvasItem
	# Persistent outline until panel closes.
	_set_die_outline(node, true, tint)
	var t := node.create_tween()
	_winner_dice_tweens.append(t)
	# Slower, more readable pulse.
	t.parallel().tween_property(node, "scale", Vector2(1.18, 1.18), 0.30).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(ci, "modulate", tint, 0.30).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(node, "scale", Vector2.ONE, 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(ci, "modulate", Color.WHITE, 0.32).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	return

func _highlight_winning_dice_pairs(lowest_count: int) -> void:
	# Dice are rendered in sorted-desc order in update_*_dice_outcome.
	# So pair i compares attacker[i] vs defender[i] (highest vs highest).
	if lowest_count <= 0:
		return
	if red_dice_placeholder == null or blue_dice_placeholder == null:
		return
	var reds := red_dice_placeholder.get_children()
	var blues := blue_dice_placeholder.get_children()
	if reds.size() < lowest_count or blues.size() < lowest_count:
		return

	var atk_desc: Array = attacker_dice_outcome.duplicate()
	var def_desc: Array = defender_dice_outcome.duplicate()
	atk_desc.sort()
	atk_desc.reverse()
	def_desc.sort()
	def_desc.reverse()

	var n: int = mini(lowest_count, mini(reds.size(), blues.size()))
	for i in range(n):
		var a: int = int(atk_desc[i])
		var b: int = int(def_desc[i])
		var red_die := reds[i] as Control
		var blue_die := blues[i] as Control
		if red_die == null or blue_die == null:
			continue

		# Risk rules: defender wins ties.
		var winner_color := Color(0.55, 1.0, 0.55, 1.0) # green glow
		var loser_color := Color(1.0, 0.35, 0.35, 1.0)  # red glow
		if a > b:
			# Attacker wins this pair.
			_set_die_outline(red_die, true, winner_color)
			_set_die_outline(blue_die, true, loser_color)
			_pulse_winning_die(red_die, winner_color)
		else:
			# Defender wins (or ties) this pair.
			_set_die_outline(red_die, true, loser_color)
			_set_die_outline(blue_die, true, winner_color)
			_pulse_winning_die(blue_die, winner_color)
	return


func _center_dice_placeholder_deferred(vbox: VBoxContainer) -> void:
	# Defensive UI fix:
	# On some hosts (especially when bot logic is driving the panel), the dice placeholder
	# VBoxContainers can end up with stale offsets and render too high. Recenter based on
	# the actual minimum size after children are added.
	if vbox == null:
		return
	_center_dice_placeholder_impl.call_deferred(vbox)


func _center_dice_placeholder_impl(vbox: VBoxContainer) -> void:
	if vbox == null or not is_instance_valid(vbox):
		return
	# Ensure sizing is updated before measuring.
	vbox.queue_sort()
	var sz := vbox.get_combined_minimum_size()
	# Fallback so size doesn't collapse to 0 in some layouts.
	if sz.x <= 0.0:
		sz.x = 60.0
	if sz.y <= 0.0:
		sz.y = 60.0

	# Center anchors + explicit offsets to match size.
	vbox.anchor_left = 0.5
	vbox.anchor_top = 0.5
	vbox.anchor_right = 0.5
	vbox.anchor_bottom = 0.5
	vbox.offset_left = -sz.x * 0.5
	vbox.offset_right = sz.x * 0.5
	vbox.offset_top = -sz.y * 0.5
	vbox.offset_bottom = sz.y * 0.5
	vbox.grow_horizontal = Control.GROW_DIRECTION_BOTH
	vbox.grow_vertical = Control.GROW_DIRECTION_BOTH
	return

func rollDices():
	# Star topology: only host should broadcast outcomes to everyone.
	cancel_button.disabled = true
	if Game.instance.isMyTurn:
		if multiplayer.is_server():
			_request_roll_dice_impl(attacker_dice_count, true)
		else:
			request_roll_dice.rpc_id(1, attacker_dice_count, true)
	elif isDefending:
		if multiplayer.is_server():
			_request_roll_dice_impl(defender_dice_count, false)
		else:
			request_roll_dice.rpc_id(1, defender_dice_count, false)
	return


@rpc("any_peer", "reliable")
func request_set_dice_count(count: int, isAttacker: bool) -> void:
	# Clients inform host of selection; host rebroadcasts.
	if not multiplayer.is_server():
		return
	set_dice_count(count, isAttacker)
	set_dice_count.rpc(count, isAttacker)


@rpc("any_peer", "reliable")
func request_roll_dice(count: int, isAttacker: bool) -> void:
	# Clients request host to roll dice and broadcast results.
	if not multiplayer.is_server():
		return
	_request_roll_dice_impl(count, isAttacker)


func _request_roll_dice_impl(count: int, isAttacker: bool) -> void:
	# Prevent accidental double-rolls (e.g., bot auto-roll + other callers).
	# New rounds clear outcomes, so this won't block legitimate future rolls.
	if isAttacker:
		if not attacker_dice_outcome.is_empty():
			return
	else:
		if not defender_dice_outcome.is_empty():
			return

	# Always respect the chosen dice count, but clamp to what is legal given current troops.
	var actual_count := int(count)
	if isAttacker:
		if attacker_cp_ref != null:
			var max_allowed := mini(3, maxi(1, int(attacker_cp_ref.troop_count) - 1))
			actual_count = clampi(actual_count, 1, max_allowed)
	else:
		if defender_cp_ref != null:
			var max_allowed := mini(3, maxi(1, int(defender_cp_ref.troop_count)))
			actual_count = clampi(actual_count, 1, max_allowed)

	# Sync UI if we had to clamp (e.g., troop losses reduced availability).
	if multiplayer.is_server() and actual_count != int(count):
		set_dice_count(actual_count, isAttacker)
		set_dice_count.rpc(actual_count, isAttacker)

	var outcome: Array = []
	for i in range(actual_count):
		outcome.append(randi() % 6 + 1)
	if isAttacker:
		update_attacker_dice_outcome.rpc(outcome)
	else:
		update_defender_dice_outcome.rpc(outcome)

@rpc("any_peer", "call_local", "reliable")
func closePanel():
	# If the host closes the panel mid-battle during a CPU interaction, do not
	# break the bot flow by unlocking input early. The battle will still resolve
	# via RPC outcomes, and the bot will close the panel again after compare.
	if Game.instance != null and not bool(isCompared) and (not bool(Game.instance.isMyTurn)):
		var bot_involved := false
		if attacker_cp_ref != null and _is_bot_owner(int(attacker_cp_ref.Owner)):
			bot_involved = true
		if defender_cp_ref != null and _is_bot_owner(int(defender_cp_ref.Owner)):
			bot_involved = true
		if bot_involved:
			visible = false
			_reset_winner_dice_highlights()
			_refresh_attack_again_button()
			# Keep the board locked so the CPU action can finish cleanly.
			Game.instance.set_board_input_locked(true)
			# UX hint: tell host what happened.
			if GameManager.instance != null:
				GameManager.instance.insertTextToChat("[color=gray]CPU battle in progress. The dice panel was closed, but the CPU action will continue.[/color]", "SERVER", false)
			return

	visible = false
	_reset_winner_dice_highlights()
	_refresh_attack_again_button()
	# Re-enable map interactions when dice battle UI closes.
	if Game.instance != null:
		Game.instance.set_board_input_locked(false)
	if Game.instance.selected_center_point == null:
		return

func _on_cancel_button_pressed():
	if Game.instance.isMyTurn and not isCompared:
		closePanel.rpc()
		if Game.instance.selected_center_point:
			Game.instance.selected_center_point.show_connected_center_points_enemy()
	else:
		closePanel()
