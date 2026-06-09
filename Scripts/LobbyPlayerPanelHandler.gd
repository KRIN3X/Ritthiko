extends Panel
class_name LobbyPlayerPanelHandler

@onready var player_id_label = $HBoxContainer/PlayerID_Label as Label
@onready var player_color_rect = $HBoxContainer/PlayerColor_ColorRect as ColorRect
@onready var turn_order_number_label = $HBoxContainer/TurnOrderNumber_Label as Label

func set_player(player:Dictionary):
	player_id_label.text = player.nickname
	player_color_rect.color = player.color
	turn_order_number_label.text = str(player.turn_order)
	#player_id_label.add_theme_color_override("font_color", Color(player.color))
	return

func highlight_as_own():
	player_id_label.add_theme_constant_override("shadow_outline_size", 12)
	player_id_label.add_theme_color_override("font_shadosw_color", Color.BLACK)
	return
