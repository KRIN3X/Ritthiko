extends Node
class_name Objective

static var instance:Objective

static var OBJECTIVE_KEYS := [
	"OBJ_0",
	"OBJ_1",
	"OBJ_2",
	"OBJ_3",
	"OBJ_4",
	"OBJ_5",
	"OBJ_6",
	"OBJ_7",
	"OBJ_8",
	"OBJ_9",
	"OBJ_10",
	"OBJ_11",
	"OBJ_12",
	"OBJ_13",
]

static func get_objective_text(objective_index: int) -> String:
	if objective_index < 0 or objective_index >= OBJECTIVE_KEYS.size():
		return ""
	return TranslationServer.translate(OBJECTIVE_KEYS[objective_index])

func _init():
	instance = self
	

func check_if_met(player_turn_number, objective_index:int)->bool:
	var stat:Dictionary = Game.instance.active_players[player_turn_number]
	var game = Game.instance
	var player_regions = game.get_player_regions(player_turn_number)
	match objective_index:
		0:
			if stat.territories.size() >= 18:
				var filter_territories = stat.territories.filter(func(t):return Game.instance.center_points[t].troop_count>=2)
				if filter_territories.size() >= 18:
					print("objective met: ", get_objective_text(objective_index))
					return true
		1:
			if stat.territories.size() == 24:
				print("objective met: ", get_objective_text(objective_index))
				return true
		2:
			if player_regions.has(game.Region.NordAmerica) and player_regions.has(game.Region.Africa):
				print("objective met: ", get_objective_text(objective_index))
				return true
		3:
			if player_regions.has(game.Region.NordAmerica) and player_regions.has(game.Region.Oceania):
				print("objective met: ", get_objective_text(objective_index))
				return true
		4:
			if player_regions.has(game.Region.Asia) and player_regions.has(game.Region.SudAmerica):
				print("objective met: ", get_objective_text(objective_index))
				return true
		5:
			if player_regions.has(game.Region.Asia) and player_regions.has(game.Region.Africa):
				print("objective met: ", get_objective_text(objective_index))
				return true
		6:
			if player_regions.size() >= 3 and player_regions.has(game.Region.Europa) and player_regions.has(game.Region.SudAmerica):
				print("objective met: ", get_objective_text(objective_index))
				return true
		7:
			if player_regions.size() >= 3 and player_regions.has(game.Region.Europa) and player_regions.has(game.Region.Oceania):
				print("objective met: ", get_objective_text(objective_index))
				return true
		8:
			if stat.color == GameManager.instance.available_colors[0].to_html(false) or not Game.instance.active_players.values().any(func(p):return p.color == GameManager.instance.available_colors[0].to_html(false)):
				print("objective met: ", get_objective_text(objective_index))
				if stat.territories.size() == 24:
					return true
			else:
				if game.eliminated_players.has(game.get_playerId_by_color(GameManager.instance.available_colors[0].to_html(false))):
					print("objective met: ", get_objective_text(objective_index))
					return true
		9:
			if stat.color == GameManager.instance.available_colors[1].to_html(false) or not Game.instance.active_players.values().any(func(p):return p.color == GameManager.instance.available_colors[1].to_html(false)):
				if stat.territories.size() == 24:
					print("objective met: ", get_objective_text(objective_index))
					return true
			else:
				if game.eliminated_players.has(game.get_playerId_by_color(GameManager.instance.available_colors[1].to_html(false))):
					print("objective met: ", get_objective_text(objective_index))
					return true
		10:
			if stat.color == GameManager.instance.available_colors[2].to_html(false) or not Game.instance.active_players.values().any(func(p):return p.color == GameManager.instance.available_colors[2].to_html(false)):
				if stat.territories.size() == 24:
					print("objective met: ", get_objective_text(objective_index))
					return true
			else:
				if game.eliminated_players.has(game.get_playerId_by_color(GameManager.instance.available_colors[2].to_html(false))):
					print("objective met: ", get_objective_text(objective_index))
					return true
		11:
			if stat.color == GameManager.instance.available_colors[3].to_html(false) or not Game.instance.active_players.values().any(func(p):return p.color == GameManager.instance.available_colors[3].to_html(false)):
				if stat.territories.size() == 24:
					print("objective met: ", get_objective_text(objective_index))
					return true
			else:
				if game.eliminated_players.has(game.get_playerId_by_color(GameManager.instance.available_colors[3].to_html(false))):
					print("objective met: ", get_objective_text(objective_index))
					return true
		12:
			if stat.color == GameManager.instance.available_colors[4].to_html(false) or not Game.instance.active_players.values().any(func(p):return p.color == GameManager.instance.available_colors[4].to_html(false)):
				if stat.territories.size() == 24:
					print("objective met: ", get_objective_text(objective_index))
					return true
			else:
				if game.eliminated_players.has(game.get_playerId_by_color(GameManager.instance.available_colors[4].to_html(false))):
					print("objective met: ", get_objective_text(objective_index))
					return true
		13:
			if stat.color == GameManager.instance.available_colors[4].to_html(false) or not Game.instance.active_players.values().any(func(p):return p.color == GameManager.instance.available_colors[5].to_html(false)):
				if stat.territories.size() == 24:
					print("objective met: ", get_objective_text(objective_index))
					return true
			else:
				if game.eliminated_players.has(game.get_playerId_by_color(GameManager.instance.available_colors[5].to_html(false))):
					print("objective met: ", get_objective_text(objective_index))
					return true
	return false
