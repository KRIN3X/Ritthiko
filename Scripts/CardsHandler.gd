extends HBoxContainer
class_name CardsHandler

static var instance:CardsHandler

const BONUS_LABEL = preload("res://Scenes/Prefabs/bonus_label.tscn")
const CARD_SELECTED_STYLEBOX = preload("res://Resources/Themes/card_selected_stylebox.tres") as StyleBoxFlat
const CARD = preload("res://Scenes/Prefabs/card.tscn")
@onready var cards_grids = $Cards_Panel/VSplitContainer/MarginContainer/Cards_Grids
@onready var redeem_button = $Cards_Panel/VSplitContainer/Footer_panel/Redeem_Button as Button

var cards_combo = {
	"Tre_Fanti":["Fante","Fante","Fante"],
	"Tre_Cannoni":["Cannone","Cannone","Cannone"],
	"Tre_Cavalieri":["Cavaliere","Cavaliere","Cavaliere"],
	"Mix":["Fante","Cavaliere","Cannone"],
	"Max_1":["Jolly", "Fante", "Fante"],
	"Max_2":["Jolly", "Cavaliere", "Cavaliere"],
	"Max_3":["Jolly", "Cannone", "Cannone"],
	"Max_4":["Jolly", "Jolly", "Jolly"]
}

var symbol_image:Dictionary={
	"Fante":preload("res://Resources/Icons/Cards/Fante.png"),
	"Cavaliere":preload("res://Resources/Icons/Cards/Cavaliere.png"),
	"Cannone":preload("res://Resources/Icons/Cards/Canone.png"),
	"Jolly":preload("res://Resources/Icons/Cards/Jolly.png")
}

var instanced_cards:Array[Panel]
var selected_cards:Array[String]  # Store card names instead of indices to avoid index shifting issues

func _init():
	instance = self
	return

func add_card(card:String):
	var new_card = CARD.instantiate() as Panel
	instanced_cards.append(new_card)
	cards_grids.add_child(new_card)
	var label = new_card.get_child(0) as Label
	var icon = new_card.get_child(1) as TextureRect
	var button = new_card.get_child(2) as Button
	new_card.name = card
	label.text = card
	icon.texture = symbol_image[Game.instance.Deck[card]]
	button.pressed.connect(on_card_pressed.bind(instanced_cards.size()-1))
	
	if is_conquered(card):
		add_bonus_label(new_card)
		print("bonus terirrory found: ", new_card.name)
	return

func check_for_bonus(card=null):
	# Defensive cleanup: instanced_cards may contain freed nodes (queue_free),
	# especially across rapid UI updates and networked state changes.
	instanced_cards = instanced_cards.filter(func(ic): return is_instance_valid(ic))
	if card != null:
		var i_card: Panel = null
		for ic: Panel in instanced_cards:
			if is_instance_valid(ic) and ic.name == str(card):
				i_card = ic
				break
		if i_card == null:
			return
		add_bonus_label(i_card)
		print("bounus territory found: ", i_card.name)
		return

	for ic:Panel in instanced_cards:
		if not is_instance_valid(ic):
			continue
		if is_conquered(ic.name):
			if ic.get_child_count() <= 3 or ic.get_child(3) == null:
					add_bonus_label(ic)
					print("bounus territory found: ", ic.name)
		else:#remove bonus label if not conquered
			var label = null
			if ic.get_child_count() > 3:
				label = ic.get_child(3)
				if label != null:
					label.queue_free()
		
func is_conquered(territory)->bool:
	return Game.instance.active_players[Game.instance.get_my_turn_number()].territories.has(territory)

func add_bonus_label(card_node):
	var bl = BONUS_LABEL.instantiate()
	card_node.add_child(bl)
	bl.anchor_right = 1.0  
	bl.anchor_bottom = 1.0 
	return

func remove_card(card):
	for panel in instanced_cards:
		if panel.name == card:
			instanced_cards.erase(panel)
			panel.queue_free()
	return

func select_card(card_index:int):
	if selected_cards.size() < 3:
		# Store card name instead of index to avoid index shifting issues
		var card_name := instanced_cards[card_index].name
		if not selected_cards.has(card_name):
			selected_cards.append(card_name)
			instanced_cards[card_index].add_theme_stylebox_override("panel", CARD_SELECTED_STYLEBOX)
		if selected_cards.size() == 3 and Game.instance.canReinforce and Game.instance.canRedeemCards:
			redeem_button.disabled = false
		else:
			redeem_button.disabled = true
	return

func unselect_card(card_index:int):
	if card_index < instanced_cards.size():
		var card_name := instanced_cards[card_index].name
		instanced_cards[card_index].remove_theme_stylebox_override("panel")
		selected_cards.erase(card_name)
		redeem_button.disabled = true
	return

func clear_Grid():
	for card in instanced_cards:
		remove_card(card.name)
	return

func initialize():
	#clear_Grid()
	instanced_cards.clear()
	selected_cards.clear()
	for i in cards_grids.get_children().size():
		cards_grids.get_child(i).queue_free()
	return

func unselect_all():
	# Find cards by name and unselect them
	var card_names = selected_cards.duplicate()
	for card_name in card_names:
		# Find the card panel by name
		for i in range(instanced_cards.size()):
			if is_instance_valid(instanced_cards[i]) and instanced_cards[i].name == card_name:
				unselect_card(i)
				break
	return

func get_symbol(card)->String:
	return Game.instance.Deck[card]

func on_card_pressed(card_index:int):
	if not Game.instance.isMyTurn:
		return
	if instanced_cards[card_index].has_theme_stylebox_override("panel"):
		unselect_card(card_index)
	else:
		select_card(card_index)
	print("card selected: ", instanced_cards[card_index].name)
	return

func _on_cancel_button_pressed():
	visible = false

func get_combo_name()->String:
	var simboli = []  # List of army symbols in the selected cards
	
	# Find cards by name instead of using indices
	for card_name in selected_cards:
		if card_name in Game.instance.Deck:
			simboli.append(get_symbol(card_name))  # Get the symbol for the territory
			
	# Count occurrences of each symbol
	var count = {
		"Fante": 0,
		"Cavaliere": 0,
		"Cannone": 0,
		"Jolly": 0
	}
	
	for simbolo in simboli:
		count[simbolo] += 1

	# Check for valid combinations and return the correct reinforcement tanks
	var combo_name = ""
	if count["Cannone"] == 3:
		return "Tre_Cannoni" 
	elif count["Fante"] == 3:
		return "Tre_Fanti" 
	elif count["Cavaliere"] == 3:
		return "Tre_Cavalieri"  
	elif count["Fante"] == 1 and count["Cannone"] == 1 and count["Cavaliere"] == 1:
		return "Mix"
	elif count["Jolly"] == 1:
		if count["Fante"] == 2 or count["Cannone"] == 2 or count["Cavaliere"] == 2:
			return "Max"  # One Jolly + Two identical cards
	return combo_name

func _on_redeem_button_pressed():
	if not Game.instance.canRedeemCards:
		return
	if selected_cards.size() < 3:
		return
	var combo = get_combo_name()
	if combo.is_empty():
		return
	
	var cards_used:Array
	# Find and remove cards by name instead of using indices
	for card_name in selected_cards:
		cards_used.append(card_name)
		# Find the card panel by name and free it
		for i in range(instanced_cards.size()):
			if is_instance_valid(instanced_cards[i]) and instanced_cards[i].name == card_name:
				instanced_cards[i].queue_free()
				break

	Game.instance.useCards.rpc(Game.instance.current_turn_number, cards_used, get_combo_name())
	selected_cards.clear()
	Game.instance.canRedeemCards = false
	return

func open():
	visible = true
	GameManager.animate_panel_opening(self)
	z_index = 2
	redeem_button.disabled = true
	unselect_all()
	GameManager.instance.play_ui_sound("res://Resources/Sounds/window_opening.mp3")
