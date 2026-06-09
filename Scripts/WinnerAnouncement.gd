extends Panel
class_name WinnerAnnouncement

static var instance:WinnerAnnouncement

@onready var winner_label = $Winner_Label as Label
@onready var flag_texture_rect_l: TextureRect = $Flag_TextureRect2 as TextureRect
@onready var flag_texture_rect_r: TextureRect = $Flag_TextureRect3 as TextureRect
@onready var objective_description_label = $Objective/objective_description_label as Label

func _init() -> void:
	instance = self
	return

func show_winner(winner_tn):
	visible = true
	winner_label.text = GameManager.instance.get_player_nickname_by_tn(winner_tn)
	GameManager.animate_panel_opening(self)
	z_index = 2
	#set flag color
	flag_texture_rect_l.modulate = Game.instance.active_players[winner_tn].color
	flag_texture_rect_r.modulate = Game.instance.active_players[winner_tn].color
	# Set the winner's objective description
	if objective_description_label != null:
		var winner_objective_id: int = int(Game.instance.active_players[winner_tn].objectiveID)
		var objective_text: String = Objective.get_objective_text(winner_objective_id)
		objective_description_label.text = objective_text
	return
