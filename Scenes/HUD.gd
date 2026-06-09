@tool
extends Control
class_name HUD

static var instance:HUD
const CARD_BLANK = preload("res://Scenes/Prefabs/card_blank.tscn")
const TURN_ANNOUNCEMENT_PANEL = preload("res://Scenes/Prefabs/turn_announcement_panel.tscn")
const MAP_CONNECTIONS = preload("res://Scripts/MapConnections.gd")

@onready var cards_button_label = $Cards_Button/Label as Label
@onready var cards_handler = $Cards_window_HBoxContainer

var start_node:Control
var end_nodes:Array[Control]
var active_tween:Tween

func draw_animated_line(_start:Control, _end:Control, _line_width=10.0):
	return

func _draw():
	if Engine.is_editor_hint():
		# Editor-only: draw connection debug lines without calling CenterPoint script methods.
		# (CenterPoint is not @tool, so editor instances can be placeholders.)
		var countries := get_node_or_null("../Countries_centerPoints") as Node
		if countries == null:
			return
		var cps: Dictionary = {} # name -> Control
		for n in countries.get_children():
			if n is Control:
				cps[str(n.name)] = n

		if MAP_CONNECTIONS == null:
			return
		var adj: Dictionary = MAP_CONNECTIONS.ADJ
		if typeof(adj) != TYPE_DICTIONARY:
			return
		for cp_name in adj.keys():
			if not cps.has(cp_name):
				continue
			var cp := cps[cp_name] as Control
			for nb_name in adj[cp_name]:
				if not cps.has(nb_name):
					continue
				# Avoid drawing each edge twice.
				if str(cp_name) > str(nb_name):
					continue
				var nb := cps[nb_name] as Control
				var start_pos := cp.global_position + cp.size * 0.5
				var end_pos := nb.global_position + nb.size * 0.5
				var symmetric: bool = adj.has(nb_name) and adj[nb_name].has(cp_name)
				draw_line(start_pos, end_pos, Color.GREEN if symmetric else Color(1, 0, 0), 2)
	return

func _notification(what):
	if what == NOTIFICATION_EDITOR_POST_SAVE:
		queue_redraw()
		print("Scene saved in the editor!")

func _init() -> void:
	instance = self

func change_button_style(button):
		button.text = "+"
		button.add_theme_font_size_override("font_size", 30)
		button.modulate.a = 0.5
		button.flat = false
		
		# Normal state (Bright Blue)
		var normal_style = StyleBoxFlat.new()
		normal_style.bg_color = Color("00aaff")  # Bright blue color
		normal_style.corner_radius_top_left = 50
		normal_style.corner_radius_top_right = 50
		normal_style.corner_radius_bottom_left = 50
		normal_style.corner_radius_bottom_right = 50
		normal_style.border_width_top = 2
		normal_style.border_width_bottom = 2
		normal_style.border_width_left = 2
		normal_style.border_width_right = 2
		normal_style.border_color = Color("0088cc")  # Slightly darker blue border
		normal_style.shadow_size = 8
		normal_style.shadow_color = Color(0, 0, 0, 0.3)  # Black shadow with transparency
		
		# Pressed state (Darker Blue)
		var pressed_style = normal_style.duplicate()
		pressed_style.bg_color = Color("0088cc")  # Slightly darker blue for press effect
		pressed_style.shadow_size = 4  # Smaller shadow for "pressed down" effect
		
		# Hover state (Lighter Blue)
		var hover_style = normal_style.duplicate()
		hover_style.bg_color = Color("33bbff")  # Lighter blue when hovering
		
		# Apply styles to the button
		button.add_theme_stylebox_override("normal", normal_style)
		button.add_theme_stylebox_override("pressed", pressed_style)
		button.add_theme_stylebox_override("hover", hover_style)

func _on_hide_button_toggled(toggled_on: bool) -> void:
	$Objective_card_Panel/MarginContainer/VSplitContainer/Desctription_Label.visible = toggled_on

func animate_take_card():
	var card = CARD_BLANK.instantiate() as Control
	get_parent().add_child(card)
	var label = cards_button_label
	var tween = create_tween()
	var duration = 1
	var parent_ref_point = $"../Countries_centerPoints/Map_TextureRect" as Control
	card.global_position = parent_ref_point.global_position + parent_ref_point.size*0.5
	tween.tween_property(card, "global_position", label.global_position+label.size*0.5, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(card,"scale", Vector2(0.1,0.1), duration)
	active_tween = tween
	await tween.finished
	card.queue_free()
	return

func show_turn_announcement(player_tn):
	var node = TURN_ANNOUNCEMENT_PANEL.instantiate() as Panel
	node.z_index = 2
	var title_label := node.get_node_or_null("Title_Panel/Title_Label") as Label
	if title_label:
		title_label.text = tr("GAME_TURN_TITLE")
	var label = node.get_child(1) as Label
	#var center_ref_point = $"../Countries_centerPoints/Map_TextureRect" as Control
	label.text = Game.instance.active_players[player_tn].nickname
	label.add_theme_color_override("font_color",Game.instance.active_players[player_tn].color)
	active_tween = GameManager.animate_panel_opening(node, self)
	await active_tween.finished
	await GameManager.instance.waitFor(1.5)
	active_tween = GameManager.animate_panel_closing(node)
	await active_tween.finished
	node.queue_free()
	return

func _on_cards_button_toggled(toggled_on: bool) -> void:
	if toggled_on:
		cards_handler.open()
	else:
		cards_handler.visible = false
