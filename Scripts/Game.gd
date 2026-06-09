extends Control
class_name Game

static var instance: Game

enum MoveType{PASS, REINFORCE, ATTACK, TRANSFER, USE_CARDS}
enum Card{Fante, Cannone, Cavaliere, Jolly}
enum Territory{
TerritorioDelNordOvest, Alberta, StatiUnitiOccidentali, AmericaCentrale, 
Venezuela, Brasile, AfricaDelNord,Egitto,
MedioOriente, India, Cina, Afghanistan,Islanda,
EuropaSettentrionale, Scandinavia, GranBretagna,
EuropaOccidentale, EuropaMeridionale, Urali,
Siberia, Jacuzia, Kamchatka, Cita,
Mongolia, Giappone, Siam, Indonesia,Ucraina, 
NuovaGuinea, AustraliaOccidentale,AustraliaOrientale, AfricaOrientale, Congo,
AfricaDelSud, Madagascar, Peru, Argentina, 
StatiUnitiOrientali, Alaska, Ontario, Groenlandia, Quebec
}
enum Region{SudAmerica, NordAmerica, Asia, Europa, Africa, Oceania}

const regions = {
Region.SudAmerica:[
	Territory.Venezuela, Territory.Brasile, Territory.Peru, Territory.Argentina],
Region.NordAmerica:[
	Territory.AmericaCentrale,Territory.Alaska,
	Territory.Alberta,Territory.Ontario,
	Territory.TerritorioDelNordOvest, Territory.StatiUnitiOccidentali, 
	Territory.StatiUnitiOrientali, Territory.Quebec, Territory.Groenlandia],
Region.Europa:[
	Territory.Islanda, Territory.Scandinavia, Territory.GranBretagna,
	Territory.EuropaMeridionale, Territory.EuropaOccidentale, Territory.EuropaSettentrionale,
	Territory.Ucraina],
Region.Asia:[
	Territory.India,Territory.Cina,Territory.Siam,Territory.Mongolia,
	Territory.Jacuzia, Territory.Kamchatka, Territory.Siberia,Territory.Afghanistan,
	Territory.Urali, Territory.Cita, Territory.MedioOriente, Territory.Giappone],
Region.Africa:[
	Territory.Egitto, Territory.AfricaDelNord, Territory.AfricaDelSud, Territory.AfricaOrientale,
	Territory.Congo, Territory.Madagascar],
Region.Oceania:[
	Territory.Indonesia,Territory.AustraliaOccidentale, Territory.AustraliaOrientale, Territory.NuovaGuinea],
}

const PLAYER_INFO_PANEL = preload("res://Scenes/Prefabs/player_info_panel.tscn")
const MAP_CONNECTIONS = preload("res://Scripts/MapConnections.gd")

@onready var country_center_points = $Countries_centerPoints as Node
@onready var player_info_board = $HUD/Player_info_board/MarginContainer/VFlowContainer
@onready var hud = $HUD as Panel
@onready var dice_battle_panel = $HUD/DiceBattle_Panel as Panel
@onready var cards_handler = $HUD/Cards_window_HBoxContainer
@onready var end_turn_button = $HUD/End_turn_Button as Button
@onready var transfer_mode_button = $HUD/Transfer_Mode_Button as Button
@onready var in_game_chat_view = $HUD/ChatBox_Panel/ChatBox_VSplitContainer/ChatView_TextEdit as RichTextLabel
@onready var chat_input_line_edit = $HUD/ChatBox_Panel/ChatBox_VSplitContainer/ChatInput_LineEdit as LineEdit
@onready var end_game_panel = $HUD/EndGame_Panel as Panel

var _end_turn_confirm_open: bool = false


@onready var header_label = $HUD/Event_announcer_Panel/VSplitContainer/Header_Label as Label
@onready var body_label = $HUD/Event_announcer_Panel/VSplitContainer/Body_Label as RichTextLabel
@onready var my_objective_label = $HUD/Objective_card_Panel/MarginContainer/VSplitContainer/Desctription_Label

var region_reinforcement_bonus = {
	Region.SudAmerica:2,
	Region.Oceania:2,
	Region.Africa:3,
	Region.NordAmerica:5,
	Region.Europa:5,
	Region.Asia:7
}

var Deck = {
	"Alaska": "Fante",
	"Territorio Del NordOvest": "Cavaliere",
	"Groenlandia": "Cannone",
	"Alberta": "Fante",
	"Ontario": "Cavaliere",
	"Quebec": "Cannone",
	"Stati Uniti Occidentali": "Fante",
	"Stati Uniti Orientali": "Cavaliere",
	"America Centrale": "Cannone",
	"Venezuela": "Fante",
	"Peru": "Cavaliere",
	"Brasile": "Cannone",
	"Argentina": "Fante",
	"Islanda": "Cavaliere",
	"Gran Bretagna": "Cannone",
	"Scandinavia": "Fante",
	"Europa Occidentale": "Cavaliere",
	"Europa Settentrionale": "Cannone",
	"Europa Meridionale": "Fante",
	"Ucraina": "Cavaliere",
	"Afghanistan": "Cannone",
	"Africa del Nord": "Cannone",
	"Egitto": "Fante",
	"Africa Orientale": "Cavaliere",
	"Congo": "Cannone",
	"Africa del Sud": "Fante",
	"Madagascar": "Cavaliere",
	"Urali": "Cannone",
	"Siberia": "Fante",
	"Jacuzia": "Cavaliere",
	"Cita": "Cannone",
	"Kamchatka": "Fante",
	"Mongolia": "Cavaliere",
	"Giappone": "Cannone",
	"Medio Oriente": "Fante",
	"India": "Cavaliere",
	"Cina": "Cannone",
	"Siam": "Fante",
	"Indonesia": "Cavaliere",
	"Nuova Guinea": "Cannone",
	"Australia Occidentale": "Fante",
	"Australia Orientale": "Cavaliere",
	"Jolly 1": "Jolly",
	"Jolly 2": "Jolly"
}

var Cards_Combo_rewards = {
	"Tre_Cannoni":4,
	"Tre_Fanti":6,
	"Tre_Cavalieri":8,
	"Mix":10,
	"Max":12,
}

var center_points:Dictionary#{territoryName, CenterPoint}
var active_players:Dictionary#{turnNumber, data}
var EventLog:Dictionary #{timeStamp, Move}
#Move = {src:Player, MoveType:enum, target:Player, result:String}
var current_turn_number:int#index
var selected_center_point:CenterPoint

var dice_battle_handler
# NOTE: Avoid typing this as GameManager to prevent circular class-resolution
# issues in the editor/linter (GameManager references `Game`, and `Game` typed
# this field as GameManager).
var GM
var isTransferMode:bool = false

# Prevent map interactions while the dice battle UI is active (blocks re-roll exploit).
var board_input_locked: bool = false

func set_board_input_locked(v: bool) -> void:
	board_input_locked = v
	return

var is_initial_phase:bool
var initial_phase_done:int = 0
var _initial_ready_sent: Dictionary = {} # peer_id: true (host-side)

# Reinforce anti-spam (helps avoid RPC races / fast-click issues)
const _REINFORCE_CLIENT_COOLDOWN_MS := 120
const _REINFORCE_HOST_COOLDOWN_MS := 60
var _client_next_reinforce_allowed_at_ms: int = 0
var _host_next_reinforce_allowed_at_ms: Dictionary = {} # peer_id -> int(ms)

func _get_turn_number_by_peer_id(peer_id: int) -> int:
	# More reliable than GM.Peers[peer_id].turn_order during reconnects / ordering bugs.
	for tn in active_players.keys():
		if int(active_players[tn].onlineID) == int(peer_id):
			return int(tn)
	return -1

func request_reinforce(center_point_name: String, amount: int = 1) -> void:
	# Client-side debounce + correct routing to host in star topology.
	var now := Time.get_ticks_msec()
	if now < _client_next_reinforce_allowed_at_ms:
		return
	_client_next_reinforce_allowed_at_ms = now + _REINFORCE_CLIENT_COOLDOWN_MS

	if multiplayer.is_server():
		Reinforce(center_point_name, amount)
	else:
		Reinforce.rpc_id(1, center_point_name, amount)
	return

var player_panels:Dictionary#{turnId:GameplayerInfoPanel}
var _turn_highlighted_tn: int = -1

var isActive = false
var isPaused = false
var isMyTurn = false
var canReinforce = false
var canRedeemCards = false
var canTakeCard = false

# --- Disconnect grace + CPU takeover ---
const DISCONNECT_GRACE_S: float = 30.0
# turn_number -> {old_id:int, seq:int}
var _pending_disconnect: Dictionary = {}
var _pending_disconnect_seq: Dictionary = {} # turn_number -> int

@rpc("authority", "call_local", "reliable")
func _set_disconnect_pause(paused: bool, header: String, body: String) -> void:
	# Pause/unpause is host-broadcast so all clients stay in sync.
	isPaused = paused
	# Also lock board input while paused (prevents click races).
	set_board_input_locked(paused)
	if paused:
		# Hide combat UI while paused, so it can't block rejoin/takeover actions.
		if dice_battle_panel:
			dice_battle_panel.visible = false
		if cards_handler:
			cards_handler.visible = false
	announce(header, body)
	return


func host_on_player_disconnected(peer_id: int) -> void:
	# Host-only: called by GameManager when a peer disconnects during an active match.
	if not multiplayer.is_server():
		return
	if not isActive:
		return
	var tn := _get_turn_number_by_peer_id(peer_id)
	if tn == -1:
		return
	# Don't pause for eliminated players.
	if active_players.has(tn) and bool(active_players[tn].get("isEliminated", false)):
		return
	# If this turn already has a pending disconnect, don't stack.
	if _pending_disconnect.has(tn):
		return

	var seq := int(_pending_disconnect_seq.get(tn, 0)) + 1
	_pending_disconnect_seq[tn] = seq
	_pending_disconnect[tn] = {"old_id": int(peer_id), "seq": seq}

	var nm: String = ""
	if GM != null and GM.Peers != null and GM.Peers.has(peer_id) and GM.Peers[peer_id].has("nickname"):
		nm = str(GM.Peers[peer_id].nickname)
	_set_disconnect_pause.rpc(true, "GIOCO IN PAUSA", "Giocatore disconnesso: %s (attendo %ss)" % [nm, int(DISCONNECT_GRACE_S)])
	GM.insertTextToChat("[DISCONESSO]:" + (nm if not nm.is_empty() else "Player"), "SERVER", false)

	_disconnect_grace_coroutine(tn, seq)
	return


func _disconnect_grace_coroutine(turn_number: int, seq: int) -> void:
	_disconnect_grace_coroutine_impl.call_deferred(turn_number, seq)


func _disconnect_grace_coroutine_impl(turn_number: int, seq: int) -> void:
	await get_tree().create_timer(DISCONNECT_GRACE_S).timeout
	if not _pending_disconnect.has(turn_number):
		return
	var st: Dictionary = _pending_disconnect[turn_number]
	if int(st.get("seq", -1)) != int(seq):
		return
	_replace_disconnected_with_cpu(turn_number)
	return


func _replace_disconnected_with_cpu(turn_number: int) -> void:
	# Host-only: after grace expires, spawn a bot controller to play this turn slot.
	if not multiplayer.is_server():
		return
	if not active_players.has(turn_number):
		return
	var old_id := int(active_players[turn_number].onlineID)

	_pending_disconnect.erase(turn_number)

	# Mark the peer entry as taken over, so late rejoin attempts are rejected.
	if GM != null and GM.Peers != null and GM.Peers.has(old_id):
		GM.Peers[old_id].taken_over = true
		GM.Peers[old_id].pending_reconnect = false
		# Keep the old ID (so territory ownership doesn't need remap), but mark it as bot-controlled.
		GM.Peers[old_id].isBot = true

	# Spawn a host-only bot controller for this turn slot (using the same owner ID).
	var bot_ctrl: ComputerOpponent = null
	if _bot_controllers.has(int(turn_number)):
		var existing: Variant = _bot_controllers[int(turn_number)]
		if existing is ComputerOpponent and is_instance_valid(existing):
			bot_ctrl = existing as ComputerOpponent
	if bot_ctrl == null:
		var bot := ComputerOpponent.new()
		add_child(bot)
		bot.configure(self, GM, old_id, int(turn_number))
		_bot_controllers[int(turn_number)] = bot
		bot_ctrl = bot

	var nm: String = GM.get_player_nickname_by_tn(turn_number) if GM != null else "Player"
	GM.show_cpu_takeover_popup.rpc(str(nm))
	GM.insertTextToChat("[CPU]:" + str(nm) + " ora è controllato da CPU", "SERVER", false)

	# If we're still in initial placement, the bot must begin spending its reinforcements,
	# otherwise the game will never advance to main phase.
	if is_initial_phase and bot_ctrl != null:
		bot_ctrl.start_initial_placement()

	# Resume if no other players are pending reconnect.
	if _pending_disconnect.is_empty():
		_set_disconnect_pause.rpc(false, tr("GAME_TURN_TITLE"), GM.get_player_nickname_by_tn(current_turn_number))
	return


func host_on_player_reconnected_same_id(peer_id: int) -> void:
	# Host-only: same peer_id came back (rare), just cancel pause/grace if it was pending.
	if not multiplayer.is_server():
		return
	var tn := _get_turn_number_by_peer_id(peer_id)
	if tn != -1 and _pending_disconnect.has(tn):
		_pending_disconnect.erase(tn)
	if _pending_disconnect.is_empty():
		_set_disconnect_pause.rpc(false, tr("GAME_TURN_TITLE"), GM.get_player_nickname_by_tn(current_turn_number))
	return

var Deck_shuffled:Array
var my_cards:Array

var eliminated_players:Dictionary#{eliminated player id, killer ID}
var turn_cycle_number:int = 1

# Host-only bot controllers (turn_number -> ComputerOpponent)
var _bot_controllers: Dictionary = {}

# Small UX pause so players can visually register the attack source before dice UI opens.
const ATTACK_PREVIEW_DELAY_HUMAN_S: float = 0.22
const ATTACK_PREVIEW_DELAY_BOT_S: float = 0.38


func _init():
	instance = self
	GM = GameManager.instance
	return
	
func _ready():
	# Avoid relying on global class resolution for editor/lint stability.
	# The DiceBattleHandler script is attached to the dice panel itself.
	dice_battle_handler = dice_battle_panel
	# Allow web/mobile users to select + copy chat text (e.g., lobby code).
	if in_game_chat_view:
		in_game_chat_view.selection_enabled = true
		in_game_chat_view.context_menu_enabled = true
	_bind_chat_send_button()
	return

func _is_mobile_runtime() -> bool:
	# Include touchscreen devices (covers mobile web builds where android/ios features may not be set).
	return OS.has_feature("android") or OS.has_feature("ios") or DisplayServer.is_touchscreen_available()

func _bind_chat_send_button() -> void:
	# Always provide a Send button next to the in-game chat input.
	# Mobile: avoids relying on virtual keyboard submit.
	# Desktop: convenience / accessibility.
	if chat_input_line_edit == null or not is_instance_valid(chat_input_line_edit):
		return
	_ensure_chat_send_button()
	return

func _style_chat_send_button(btn: Button) -> void:
	if btn == null:
		return
	btn.flat = false
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.tooltip_text = tr("UI_SEND")
	# Slightly wider for easier tapping/clicking.
	btn.custom_minimum_size = Vector2(48, 40)
	# Project ships a left-arrow; flip it so it points "send/right".
	var base_icon := load("res://Resources/Icons/left-arrow.png") as Texture2D
	if base_icon != null:
		var img := base_icon.get_image()
		if img != null:
			img.flip_x()
			btn.icon = ImageTexture.create_from_image(img)
	btn.expand_icon = true
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER

	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0, 0, 0, 0.35)
	normal.border_width_left = 1
	normal.border_width_top = 1
	normal.border_width_right = 1
	normal.border_width_bottom = 1
	normal.border_color = Color(1, 1, 1, 0.18)
	normal.corner_radius_top_left = 10
	normal.corner_radius_top_right = 10
	normal.corner_radius_bottom_left = 10
	normal.corner_radius_bottom_right = 10
	btn.add_theme_stylebox_override("normal", normal)

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(1, 1, 1, 0.10)
	btn.add_theme_stylebox_override("hover", hover)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(1, 1, 1, 0.16)
	btn.add_theme_stylebox_override("pressed", pressed)
	return

func _ensure_chat_send_button() -> void:
	# Create once per scene instance.
	if chat_input_line_edit.get_node_or_null("SendChat_Button") != null:
		return
	var btn := Button.new()
	btn.name = "SendChat_Button"
	_style_chat_send_button(btn)
	# Place inside the LineEdit on the right.
	btn.anchor_left = 1.0
	btn.anchor_top = 0.0
	btn.anchor_right = 1.0
	btn.anchor_bottom = 1.0
	btn.offset_left = -52
	btn.offset_top = 2
	btn.offset_right = -2
	btn.offset_bottom = -2
	# Ensure text doesn't go under the button.
	chat_input_line_edit.add_theme_constant_override("text_margin_right", 56)
	chat_input_line_edit.add_child(btn)
	btn.pressed.connect(_on_chat_send_pressed)
	return

func _on_chat_send_pressed() -> void:
	if chat_input_line_edit == null or not is_instance_valid(chat_input_line_edit):
		return
	var txt: String = chat_input_line_edit.text.strip_edges()
	if txt.is_empty():
		return
	_on_chat_input_line_edit_text_submitted(txt)
	return
	
func initialize(retries: int = 120):
	# Reconnect safety:
	# A rejoining client may be forced to load the board (all_peers_load_board) before it has
	# received Peers data / turn_order assignments from the host. In that case, active_players
	# would be empty and later code would crash (e.g., active_players[1]).
	if GM == null:
		GM = GameManager.instance
	if GM == null or GM.Peers == null or GM.Peers.size() == 0:
		if retries > 0:
			await get_tree().create_timer(0.05).timeout
			initialize.call_deferred(retries - 1)
		return
	# Wait until turn_order is assigned (non-zero) for at least one peer.
	var has_turn_order := false
	for p in GM.Peers.values():
		if p != null and int(p.get("turn_order", 0)) > 0:
			has_turn_order = true
			break
	if not has_turn_order:
		if retries > 0:
			await get_tree().create_timer(0.05).timeout
			initialize.call_deferred(retries - 1)
		return

	for p in player_panels.values():
		if not p == null:
			p.queue_free()
	player_panels.clear()
	active_players.clear()
	in_game_chat_view.text = ""
	cards_handler.initialize()
	# Reset interaction gates/state from any previous match (e.g. after game_end).
	set_board_input_locked(false)
	selected_center_point = null
	isTransferMode = false
	_client_next_reinforce_allowed_at_ms = 0
	_host_next_reinforce_allowed_at_ms.clear()
	_initial_ready_sent.clear()
	_end_turn_confirm_open = false
	# Ensure panels from previous match don't block input.
	if dice_battle_panel:
		dice_battle_panel.visible = false
	if end_game_panel:
		end_game_panel.visible = false
	if cards_handler:
		cards_handler.visible = false
	
	var sorted_peers = GM.Peers.values()
	sorted_peers.sort_custom(func(a,b):return a.turn_order < b.turn_order)
	for peerDict in sorted_peers:
		active_players[peerDict.turn_order] = {
			"onlineID":peerDict.uniqueID,
			"nickname":peerDict.nickname,
			"troops":0,
			"reinforcements":35-5*(GM.Peers.size()-3),
			"territories":[],#centerPoints names,
			"regions":[],
			"cards":[],
			"objectiveID":0,
			"color":peerDict.color,
			"ip":peerDict.ip,
			"isEliminated":false
		}
		add_player_panel(peerDict.uniqueID)
		
	for child in country_center_points.get_children():
		if child is CenterPoint:
			var t = child.get_child(0) as TextureRect
			t.texture = GM.troop_icon
			#child.get_child(0).texure = GM.troop_icon
			child.set_troop_count(0)
			child.lines.clear()
			if selected_center_point == child:
				child.unselect()
			center_points[child.name] = child

	# Auto-wire map adjacency (ConnectedPoints) for every peer.
	# This avoids manually setting 42 inspector lists and keeps HUD/bot/attack validation consistent.
	MAP_CONNECTIONS.apply(center_points)
			
	is_initial_phase = true
	initial_phase_done = 0
	untoggle_reinforce_cp_all()
	
	if multiplayer.is_server():
		assign_player_territories()
		shuffle_Deck()
		assign_player_objective()
		_init_bot_controllers()
		# Let bots handle initial placement automatically on the host.
		call_deferred("_start_bot_initial_placement")
	
	HUD.instance.cards_button_label.text = "0"
	transfer_mode_button.disabled = true
	end_turn_button.disabled = true
	
	canReinforce = true
	isActive = true
	isPaused = false
	isMyTurn = false
	canRedeemCards = false
	canTakeCard = false
	
	# Turn numbers are 1-based, but on reconnect/edge cases active_players may not contain 1 yet.
	if active_players.has(1):
		current_turn_number = 1
	elif active_players.size() > 0:
		var ks := active_players.keys()
		ks.sort()
		current_turn_number = int(ks[0])
	else:
		# Still not ready; retry briefly (should be rare).
		if retries > 0:
			await get_tree().create_timer(0.05).timeout
			initialize.call_deferred(retries - 1)
		return

	_update_turn_highlight(current_turn_number)
	if active_players.has(current_turn_number) and int(active_players[current_turn_number].onlineID) == int(multiplayer.get_unique_id()):
		toggleMyTurn()
	
	announce(tr("GAME_PHASE_TITLE"), tr("GAME_INITIAL_PLACEMENT"))
	GM.toggle_bg_music(true)
	return


func _is_bot_peer_id(peer_id: int) -> bool:
	return GM != null and GM.Peers != null and GM.Peers.has(peer_id) and GM.Peers[peer_id].has("isBot") and bool(GM.Peers[peer_id].isBot)


func _init_bot_controllers() -> void:
	_bot_controllers.clear()
	if not multiplayer.is_server():
		return
	for tn in active_players.keys():
		var pid := int(active_players[tn].onlineID)
		if not _is_bot_peer_id(pid):
			continue
		var bot := ComputerOpponent.new()
		add_child(bot)
		bot.configure(self, GM, pid, int(tn))
		_bot_controllers[int(tn)] = bot
	return


func _start_bot_initial_placement() -> void:
	if not multiplayer.is_server():
		return
	for tn in _bot_controllers.keys():
		var bot: ComputerOpponent = _bot_controllers[tn]
		if bot != null:
			bot.start_initial_placement()
	return


func _maybe_run_bot_turn() -> void:
	if not multiplayer.is_server():
		return
	var tn := int(current_turn_number)
	if _bot_controllers.has(tn):
		var bot: ComputerOpponent = _bot_controllers[tn]
		if bot != null:
			bot.on_turn_started()
	return


func bot_reinforce(cp_name: String, amount: int, tn: int, bot_peer_id: int) -> void:
	# Host-only helper for bot reinforcement (bypasses remote_sender_id validation).
	if not multiplayer.is_server():
		return
	if not center_points.has(cp_name):
		return
	var cp: CenterPoint = center_points[cp_name]
	if int(cp.Owner) != int(bot_peer_id):
		return
	if int(active_players[tn].reinforcements) < int(amount) or int(amount) <= 0:
		return
	_reinforce_local(cp_name, amount)
	Reinforce.rpc(cp_name, amount)
	return

func player_rejoined(peerID:int):
	# Host-only: called when a reconnecting player reclaimed a slot.
	# Note: `GM.Peers[peerID].oldID` is set by GameManager during reclaim.
	var turn_number := -1
	if GM != null and GM.Peers != null and GM.Peers.has(peerID) and int(GM.Peers[peerID].get("turn_order", 0)) > 0:
		turn_number = int(GM.Peers[peerID].turn_order)
	else:
		# Can't resolve without GM peer info.
		if GM == null or GM.Peers == null or not GM.Peers.has(peerID):
			return
		var rejoin_ip: String = str(GM.Peers[peerID].get("ip", ""))
		if rejoin_ip.is_empty():
			return
		for player_turn_num in active_players:
			if str(active_players[player_turn_num].get("ip", "")) == rejoin_ip:
				turn_number = player_turn_num
				break
	if turn_number == -1:
		return
	
	active_players[turn_number].onlineID = peerID
	GM.Peers[peerID].turn_order = turn_number
	GM.Peers[peerID].color = active_players[turn_number].color
	GM.Peers[peerID].nickname = active_players[turn_number].nickname
	GM.ClientNickName = active_players[turn_number].nickname
	
	add_player_panel(peerID)

	# Remap territory ownership from old peer id -> new peer id.
	var old_owner_id: int = -1
	if GM != null and GM.Peers != null and GM.Peers.has(peerID):
		old_owner_id = int(GM.Peers[peerID].get("oldID", -1))
	if old_owner_id != -1:
		for cp in center_points.values():
			if int(cp.Owner) == old_owner_id:
				cp.setOwner(peerID)
	
	# Cancel pending disconnect pause/grace for this turn slot (if any).
	if multiplayer.is_server() and _pending_disconnect.has(int(turn_number)):
		_pending_disconnect.erase(int(turn_number))

	if _pending_disconnect.is_empty():
		_set_disconnect_pause.rpc(false, tr("GAME_TURN_TITLE"), GM.get_player_nickname_by_tn(current_turn_number))
	GM.insertTextToChat("[RICONESSO]:" + GM.get_player_nickname_by_tn(turn_number), "SERVER", false)
	
	if multiplayer.is_server():
		var center_points_state:Dictionary = {}
		var actualID
		for cp in center_points.values():
			actualID = cp.Owner
			if old_owner_id != -1 and int(cp.Owner) == old_owner_id:
				actualID = peerID
			center_points_state[cp.name] = {"troop_count":cp.troop_count, "Owner":actualID}
		# Small delay so the reconnecting client has time to load the board UI (all_peers_load_board),
		# then broadcast state to everyone (idempotent on existing clients).
		_broadcast_rejoin_state_delayed(peerID, active_players, center_points_state)
	return


func _broadcast_rejoin_state_delayed(peer_id: int, players_state: Dictionary, cp_state: Dictionary) -> void:
	_broadcast_rejoin_state_delayed_impl.call_deferred(peer_id, players_state, cp_state)


func _broadcast_rejoin_state_delayed_impl(peer_id: int, players_state: Dictionary, cp_state: Dictionary) -> void:
	await get_tree().create_timer(0.25).timeout
	# Broadcast remapped ownership + active_players to everyone (not just the rejoiner),
	# otherwise other clients keep a stale owner id.
	reinstate_player_board.rpc(players_state, cp_state)
	return

@rpc("any_peer","reliable")
func reinstate_player_board(players_state, cp_states):
	active_players = players_state
	# Rebuild UI panels from scratch. Important: clear the dictionary too,
	# otherwise it may still contain references to freed panels (causes crashes on reinforce updates).
	if player_panels != null:
		player_panels.clear()
	_turn_highlighted_tn = -1
	for panel in player_info_board.get_children():
		panel.queue_free()
	for tn in players_state.keys():
		_add_player_panel_for_turn(int(tn))

	for cp_name in cp_states:
		center_points[cp_name].setOwner(cp_states[cp_name].Owner)
		center_points[cp_name].set_troop_count(cp_states[cp_name].troop_count)
	return


func _add_player_panel_for_turn(turn_number: int) -> void:
	# Create a player info panel for a given turn slot without relying on GM.Peers.
	# This is important during reconnects where Peers updates may arrive slightly later than game-state RPCs.
	if player_info_board == null or not is_instance_valid(player_info_board):
		return
	if active_players == null or not active_players.has(turn_number):
		return
	if player_panels == null:
		player_panels = {}
	if player_panels.has(turn_number):
		return
	var p_panel := PLAYER_INFO_PANEL.instantiate() as GamePlayerInfoPanelHandler
	player_info_board.add_child(p_panel)
	p_panel.setPlayer(active_players[turn_number])
	player_panels[turn_number] = p_panel
	# turn_number is 1-based; child indices are 0-based.
	player_info_board.move_child(p_panel, maxi(0, int(turn_number) - 1))
	# Highlight local player's slot.
	if int(active_players[turn_number].onlineID) == int(multiplayer.get_unique_id()):
		p_panel.highlight_as_own()
	return

func add_player_panel(peerID):
	# Backwards-compatible wrapper: resolve peer -> turn_number and add panel.
	var pid := int(peerID)
	var tn := _get_turn_number_by_peer_id(pid)
	if tn == -1 and GM != null and GM.Peers != null and GM.Peers.has(pid):
		tn = int(GM.Peers[pid].get("turn_order", -1))
	if tn == -1:
		return
	_add_player_panel_for_turn(int(tn))
	return

func assign_player_territories():
	var available_territories:Array[String]
	randomize()#randomize internal seed
	for cp in center_points:
		available_territories.append(cp)
		
	available_territories.shuffle()
	
	# Distribute all territories evenly, with remainder going to first players
	var total_territories := available_territories.size()
	var players_count := int(active_players.size())
	var base_per_player := total_territories / players_count
	var remainder := total_territories % players_count
	
	var player_index := 0
	for playerId in GM.Peers:
		var t:Array[String]
		var territories_for_this_player := base_per_player
		# Distribute remainder to first players
		if player_index < remainder:
			territories_for_this_player += 1
		for i in territories_for_this_player:
			if available_territories.is_empty():
				break
			t.append(available_territories.pop_front())
		update_player_territories.rpc(GM.Peers[playerId].turn_order, t)
		player_index += 1
	return

func assign_player_objective():
	var available_objectives:Array
	for i in range(Objective.OBJECTIVE_KEYS.size()):
		available_objectives.append(i)
	available_objectives.shuffle()
	for playerId in GM.Peers:
		upload_player_objective.rpc(GM.Peers[playerId].turn_order, available_objectives.pop_back())
	return

func annex_territory(attacker_territory:CenterPoint, target_territory:CenterPoint, attacking_troops:int):
	var attacker_turn_number = GM.Peers[attacker_territory.Owner].turn_order
	var defender_turn_number = GM.Peers[target_territory.Owner].turn_order
	await doCpLerpEffect(attacker_territory,target_territory,attacking_troops)
	attacker_territory.set_troop_count(attacker_territory.troop_count-attacking_troops, LabelFx.COUNT_HIGHLIGHTED)
	target_territory.setOwner(attacker_territory.Owner)
	target_territory.set_troop_count(attacking_troops, LabelFx.COUNT_HIGHLIGHTED)
	
	add_player_territory(attacker_turn_number, target_territory.name)
	remove_player_territory(defender_turn_number, str(target_territory.name))
	
	canTakeCard = true
	
	#update_player_property(attacker_territory.Owner].turn_order, "")
	if active_players[defender_turn_number].territories.size() == 0:
		eliminate_player(defender_turn_number)
		
	#if Objective.instance.check_if_met(current_turn_number,active_players[current_turn_number].objectiveID):
		#game_end(current_turn_number)
		#show on chat the objective
	check_all_players_objective()
	
	if active_players[current_turn_number].cards.size() > 0:
		cards_handler.check_for_bonus(target_territory.name)
		
	#selected_center_point.queue_redraw()
	#selected_center_point.animate_line_to(target_territory, true)
	var inv_msg := tr("GAME_INVASION_SUCCESS") % [GM.get_player_nickname_by_id(attacker_territory.Owner), target_territory.name, attacker_territory.name]
	GM.insertTextToChat(inv_msg, "GIOCO", false)
	return


func _annex_territory_local(attacker_name: String, target_name: String, moving_troops: int) -> void:
	var attacker_territory: CenterPoint = center_points[attacker_name]
	var target_territory: CenterPoint = center_points[target_name]
	var attacker_turn_number := _get_turn_number_by_peer_id(attacker_territory.Owner)
	var defender_turn_number := _get_turn_number_by_peer_id(target_territory.Owner)
	# Apply state immediately; animation is cosmetic and shouldn't gate state.
	attacker_territory.set_troop_count(attacker_territory.troop_count - moving_troops, LabelFx.COUNT_HIGHLIGHTED)
	target_territory.setOwner(attacker_territory.Owner)
	target_territory.set_troop_count(moving_troops, LabelFx.COUNT_HIGHLIGHTED)
	_spawn_cp_lerp_effect(attacker_territory, target_territory, moving_troops)

	if attacker_turn_number != -1:
		add_player_territory(attacker_turn_number, target_territory.name)
	if defender_turn_number != -1:
		remove_player_territory(defender_turn_number, str(target_territory.name))

	canTakeCard = true
	if defender_turn_number != -1 and active_players[defender_turn_number].territories.size() == 0:
		eliminate_player(defender_turn_number)

	check_all_players_objective()
	if active_players[current_turn_number].cards.size() > 0:
		cards_handler.check_for_bonus(target_territory.name)
	var inv_msg := tr("GAME_INVASION_SUCCESS") % [GM.get_player_nickname_by_id(attacker_territory.Owner), target_territory.name, attacker_territory.name]
	GM.insertTextToChat(inv_msg, "GIOCO", false)
	return


@rpc("any_peer", "reliable")
func AnnexTerritory(attacker_name: String, target_name: String, moving_troops: int) -> void:
	# Star topology: only host decides annex outcomes and broadcasts to everyone.
	if multiplayer.is_server():
		_annex_territory_local(attacker_name, target_name, moving_troops)
		# Also broadcast diceboard visuals so all peers see the troop-move animation.
		if dice_battle_handler != null:
			var remaining: int = int(center_points[attacker_name].troop_count)
			var owner_id: int = int(center_points[target_name].Owner)
			dice_battle_handler.show_annex_visual.rpc(attacker_name, target_name, moving_troops, remaining, owner_id)
		AnnexTerritory.rpc(attacker_name, target_name, moving_troops)
		return
	_annex_territory_local(attacker_name, target_name, moving_troops)


@rpc("any_peer", "reliable")
func request_select_center_point(cp_name: String) -> void:
	# Clients request the host to broadcast selection (clients can't broadcast to other clients in star topology).
	if not multiplayer.is_server():
		return
	broadcast_select_center_point.rpc(cp_name)


@rpc("any_peer", "reliable")
func request_clear_selection() -> void:
	if not multiplayer.is_server():
		return
	clear_ui_selection.rpc()


@rpc("authority", "call_local", "reliable")
func broadcast_select_center_point(cp_name: String) -> void:
	clear_ui_selection()
	if center_points.has(cp_name):
		center_points[cp_name].set_as_selected()
	return

func add_player_territory(playerTn,territory_name):
	var oldVal = active_players[playerTn].territories.size()
	active_players[playerTn].territories.append(territory_name)
	player_panels[playerTn].update_territory_count(oldVal, active_players[playerTn].territories.size())
	return

func remove_player_territory(playerTn,territory_name):
	var oldVal = active_players[playerTn].territories.size()
	active_players[playerTn].territories.erase(territory_name)
	player_panels[playerTn].update_territory_count(oldVal, active_players[playerTn].territories.size())
	if active_players[playerTn].cards.size() > 0:
		cards_handler.check_for_bonus()
	return

func game_end(winner:int):
	WinnerAnnouncement.instance.show_winner(winner)
	isPaused = true
	dice_battle_panel.visible = false
	cards_handler.visible = false
	end_turn_button.disabled = true
	transfer_mode_button.disabled = true
	GM.play_ui_sound("res://Resources/Sounds/victory_sound.mp3")
	GM.insertTextToChat(tr("GAME_WINNER_OBJECTIVE") % [Objective.get_objective_text(int(active_players[winner].objectiveID))], "END GAME", false)
	return

func eliminate_player(turn_number):
	active_players[turn_number].isEliminated = true
	eliminated_players[active_players[turn_number].onlineID] = active_players[current_turn_number].onlineID
	GM.insertTextToChat(tr("GAME_PLAYER_ELIMINATED") % [GM.get_player_nickname_by_tn(turn_number)], "GIOCO", false)
	announce(tr("GAME_ELIMINATED_TITLE"), GM.get_player_nickname_by_tn(turn_number))
	
	return

func check_all_players_objective():
	for player_tn in active_players:
		if Objective.instance.check_if_met(player_tn, active_players[player_tn].objectiveID):
			game_end(player_tn)
			break
	return

func take_card(player_turn_number):
	var popped_card = Deck_shuffled.pop_back()
	active_players[player_turn_number].cards.append(popped_card)
	# Card is awarded at turn transition, so isMyTurn may already be false.
	# Show it if this is *our* player.
	if is_my_turn_number(player_turn_number):
		cards_handler.add_card(popped_card)
	
	if Deck_shuffled.size() == 0:
		shuffle_Deck.rpc_id(1)
	
	#add animation
	if player_turn_number == GM.Peers[multiplayer.get_unique_id()].turn_order:
		dice_battle_panel.visible = false
		await HUD.instance.animate_take_card()
		LabelFx.set_text_highlightedFx(HUD.instance.cards_button_label, active_players[player_turn_number].cards.size(), 2,true)
	return
	
@rpc("reliable", "any_peer")
func shuffle_Deck():
	Deck_shuffled = Deck.keys()
	Deck_shuffled.shuffle()
	upload_shuffled_deck.rpc(Deck_shuffled)
	print("deck is shuffled!")
	return

func get_playerId_by_color(color_Html:String)->int:
	for player in active_players.values():
		if player.color == color_Html:
			print("Player with color, ", color_Html, "found: ", player.onlineID)
			return player.onlineID
	return -1

@rpc("any_peer","reliable")
func upload_shuffled_deck(shuffled_cards:Array):
	Deck_shuffled = shuffled_cards
	return

@rpc("any_peer","reliable", "call_local")
func update_player_territories(player_turn_order, territories):
	var oldVal = active_players[player_turn_order].territories.size()
	active_players[player_turn_order].territories = territories
	player_panels[player_turn_order].update_territory_count(oldVal,active_players[player_turn_order].territories.size())
	#player_panels[player_turn_order].updateWhole()
	for territoryName in territories:
		center_points[territoryName].setOwner(active_players[player_turn_order].onlineID)
		# IMPORTANT (star topology):
		# update_player_territories runs on every peer (call_local), so calling Reinforce()
		# here can apply troop/reinforcement updates multiple times and desync host/clients.
		# Instead, apply the initial +1 troop locally and update counters once.
		var cp: CenterPoint = center_points[territoryName]
		cp.set_troop_count(cp.troop_count + 1)

	# Apply initial troop placement bookkeeping once (per peer, locally).
	var placed: int = territories.size()
	if placed > 0:
		_update_player_property_local(player_turn_order, "troops", active_players[player_turn_order].troops + placed)
		_update_player_property_local(player_turn_order, "reinforcements", active_players[player_turn_order].reinforcements - placed)
	# Only update reinforce icons for *this* local player.
	# (In star topology, icons must reflect local canReinforce/isMyTurn state.)
	if multiplayer.get_unique_id() == int(active_players[player_turn_order].onlineID):
		if is_initial_phase:
			self_toggle_reinforce_cp(true)
		else:
			_refresh_reinforce_state_for_me()
	return

@rpc("any_peer","reliable", "call_local")
func upload_player_objective(player_turn_order, obj_id):
	active_players[player_turn_order].objectiveID = obj_id
	if player_turn_order == GM.Peers[multiplayer.get_unique_id()].turn_order:
		my_objective_label.text = Objective.get_objective_text(int(obj_id))
	return

func _attack_local(attacker:String, target:String) -> void:#centerPoint name
	var attackerCp = center_points[attacker]
	var targetCp = center_points[target]
	#print("[",multiplayer.get_unique_id(),"] Attack function reached! ")
	set_board_input_locked(true)
	dice_battle_handler.setAttacker(attackerCp)
	dice_battle_handler.setDefender(targetCp)
	
	#if attackerCp.is_my_center_point() or targetCp.is_my_center_point():
	dice_battle_panel.visible = true
	GameManager.animate_panel_opening(dice_battle_panel)
	# Ensure dice UI always draws above map CenterPoint name labels.
	dice_battle_panel.z_index = 100
	#GM.play_ui_sound("res://Resources/Sounds/small_alert.mp3")
	
	dice_battle_handler.isCompared = false
	#print("[",multiplayer.get_unique_id(),"] Attack function completed! ")
	#print("[",multiplayer.get_unique_id(),"]" ,"player [", attackerCp.Owner, "] Attacks player [", targetCp.Owner,"]")
	return


@rpc("authority", "call_local", "reliable")
func start_attack_with_preview(attacker: String, target: String, delay_s: float) -> void:
	# Visual pre-roll: select the attacker CP (same FX as a player selection), wait briefly, then open dice UI.
	if not center_points.has(attacker) or not center_points.has(target):
		return
	# NOTE:
	# "Attack Again" reuses the already-open dice panel. Don't early-return just because it's visible.
	# We still want to reinitialize attacker/defender, reset dice UI, and re-run the preview delay.

	# Lock input immediately so nobody can click around during the preview gap.
	set_board_input_locked(true)

	# Ensure the attacker CP is visually selected (CPU attacks won't have any selection otherwise).
	var attacker_cp: CenterPoint = center_points[attacker]
	if attacker_cp != null:
		if selected_center_point == null or str(selected_center_point.name) != str(attacker):
			clear_ui_selection()
			attacker_cp.set_as_selected()
		else:
			# Refresh lines/highlight to match current mode.
			selected_center_point.set_as_selected()

	delay_s = clampf(delay_s, 0.0, 1.5)
	if delay_s > 0.0:
		await get_tree().create_timer(delay_s).timeout

	_attack_local(attacker, target)
	return


@rpc("any_peer","reliable")
func Attack(attacker:String, target:String):#centerPoint name
	# Star topology (host authoritative):
	# - clients call Attack.rpc_id(1, ...)
	# - host applies locally then broadcasts to everyone
	if multiplayer.is_server():
		# Authoritative guard: never allow attack from a 1-troop territory.
		if center_points.has(attacker) and int(center_points[attacker].troop_count) <= 1:
			return
		var delay_s: float = ATTACK_PREVIEW_DELAY_HUMAN_S
		if center_points.has(attacker):
			var owner_id: int = int(center_points[attacker].Owner)
			if _is_bot_peer_id(owner_id):
				delay_s = ATTACK_PREVIEW_DELAY_BOT_S
		start_attack_with_preview.rpc(attacker, target, delay_s)
		return
	# Non-host peers should not execute attacks directly (host will broadcast start_attack_with_preview).
	return

@rpc("any_peer","reliable","call_local")
func useCards(player_turn_number, used_cards:Array, combo_name):
	#print("player cards:", active_players[player_turn_number].cards)
	var bonus:int = 0
	for card in used_cards:
		active_players[player_turn_number].cards.erase(str(card))
		if active_players[player_turn_number].territories.has(card):
			bonus += 2
	update_player_property(player_turn_number,"reinforcements",active_players[player_turn_number].reinforcements + Cards_Combo_rewards[combo_name] + bonus)
	if is_my_turn_number(player_turn_number):
		LabelFx.set_text_highlightedFx(HUD.instance.cards_button_label, active_players[player_turn_number].cards.size())
		
	cards_handler.redeem_button.disabled = true
	var bonusSuffix:String
	if bonus > 0:
		bonusSuffix = str(" con BONUS di: ", bonus," rinforzi")
	var card_msg := tr("GAME_CARD_PLAYED") % [active_players[player_turn_number].nickname, combo_name, str(Cards_Combo_rewards[combo_name]), bonusSuffix]
	GM.insertTextToChat(card_msg, "GIOCO", false)
	print("combo used: ", combo_name, " with cards: ", used_cards, "with reward: ",Cards_Combo_rewards[combo_name])
	return

func _transfer_troops_local(from_cp:String, to_cp:String, amount:int) -> void:
	# Apply state immediately (avoids races with turn-advance/UI resets).
	center_points[from_cp].set_troop_count(center_points[from_cp].troop_count - amount, LabelFx.COUNT_HIGHLIGHTED)
	center_points[to_cp].set_troop_count(center_points[to_cp].troop_count + amount, LabelFx.COUNT_HIGHLIGHTED)
	GameManager.instance.play_ui_sound("res://Resources/Sounds/double_march.mp3")
	_spawn_cp_lerp_effect(center_points[from_cp], center_points[to_cp], amount)
	check_all_players_objective()
	return


func _spawn_cp_lerp_effect(from: CenterPoint, to: CenterPoint, amount: int) -> void:
	# Non-awaiting version of doCpLerpEffect (safe to call from anywhere).
	var fx_node = from.duplicate() as CenterPoint
	from.get_parent().add_child(fx_node)
	fx_node.global_position = from.global_position
	fx_node.set_troop_count(amount)
	var tween = create_tween()
	tween.tween_property(fx_node, "global_position", to.global_position, 1).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.finished.connect(func(): fx_node.queue_free())
	return


@rpc("any_peer","reliable")
func TransferTroops(from_cp:String, to_cp:String, amount:int):
	if multiplayer.is_server():
		_transfer_troops_local(from_cp, to_cp, amount)
		TransferTroops.rpc(from_cp, to_cp, amount)
		return
	_transfer_troops_local(from_cp, to_cp, amount)

func _reinforce_local(centerPoint_name:String, amount:int) -> void:
	var cp = center_points[centerPoint_name] as CenterPoint
	cp.set_troop_count(cp.troop_count + amount, LabelFx.FLOAT)
	#cp.apply_reinforce_vfx()#not yet implemented
	
	# IMPORTANT (star topology):
	# Reinforce is broadcast as an action (Reinforce.rpc), so we must not also
	# broadcast property updates here (would double-apply on clients).
	var tn: int = _get_turn_number_by_peer_id(cp.Owner)
	if tn == -1:
		tn = int(GM.Peers[cp.Owner].turn_order)
	_update_player_property_local(tn, "troops", active_players[tn].troops + amount)
	_update_player_property_local(tn, "reinforcements", active_players[tn].reinforcements - amount)
	
	if cp.Owner == multiplayer.get_unique_id() and active_players[tn].reinforcements <= 0:
		canReinforce = false
		self_toggle_reinforce_cp(canReinforce)
		if is_initial_phase:
			# Host-authoritative initial phase completion.
			if multiplayer.is_server():
				request_initial_ready()
			else:
				request_initial_ready.rpc_id(1)
		else:
			transfer_mode_button.disabled = false
			end_turn_button.disabled = false
		#is_initial_phase = false
		
	if not is_initial_phase:
		check_all_players_objective()
	return


@rpc("any_peer","reliable")
func Reinforce(centerPoint_name:String, amount:int):
	# Clients send to host; host applies then broadcasts.
	if multiplayer.is_server():
		# Validate on host to avoid negative reinforcements / double clicks.
		var sender_id := multiplayer.get_remote_sender_id()
		if sender_id == 0:
			sender_id = multiplayer.get_unique_id()

		# Host-side per-player rate limit (fast click / packet burst protection).
		var now := Time.get_ticks_msec()
		var next_ok: int = int(_host_next_reinforce_allowed_at_ms.get(sender_id, 0))
		if now < next_ok:
			return
		_host_next_reinforce_allowed_at_ms[sender_id] = now + _REINFORCE_HOST_COOLDOWN_MS

		if not center_points.has(centerPoint_name):
			return
		var cp: CenterPoint = center_points[centerPoint_name]
		if cp.Owner != sender_id:
			return
		var tn: int = _get_turn_number_by_peer_id(sender_id)
		if tn == -1:
			tn = int(GM.Peers[sender_id].turn_order)
		# Only allow reinforcing if player has available reinforcements.
		if int(active_players[tn].reinforcements) < int(amount) or int(amount) <= 0:
			return
		_reinforce_local(centerPoint_name, amount)
		Reinforce.rpc(centerPoint_name, amount)
		return
	_reinforce_local(centerPoint_name, amount)

func _update_player_property_local(player_turn_number, prop_name, val) -> void:
	# Reconnect safety: panel references can be stale (freed) after reinstate_player_board().
	# Ensure a valid panel exists before calling methods on it.
	var panel = null
	if player_panels != null and player_panels.has(player_turn_number):
			panel = player_panels[player_turn_number]
	if panel == null or not is_instance_valid(panel):
		_add_player_panel_for_turn(int(player_turn_number))
		if player_panels != null and player_panels.has(player_turn_number):
			panel = player_panels[player_turn_number]
	if panel == null or not is_instance_valid(panel):
		# Can't update UI right now; still update state below.
		panel = null

	match prop_name:
		"reinforcements":
			if val < 0:
				val = 0
			var oldVal = active_players[player_turn_number].reinforcements 
			if panel != null:
				panel.update_reinforcements(oldVal, val)
		"troops":
			var oldVal = active_players[player_turn_number].troops 
			if panel != null:
				panel.update_troops(oldVal, val)
			
	active_players[player_turn_number][prop_name] = val
	if prop_name == "reinforcements":
		# If this update affects the current turn player, refresh reinforce UI.
		# This is crucial because income updates may arrive after toggleMyTurn().
		if not is_initial_phase and player_turn_number == current_turn_number:
			if multiplayer.get_unique_id() == active_players[current_turn_number].onlineID:
				_refresh_reinforce_state_for_me()
	#player_panels[player_turn_number].updateWhole()
	return


@rpc("any_peer", "reliable")
func update_player_property(player_turn_number, prop_name, val):
	# Only host should broadcast authoritative state updates.
	if multiplayer.is_server():
		_update_player_property_local(player_turn_number, prop_name, val)
		update_player_property.rpc(player_turn_number, prop_name, val)
		return
	_update_player_property_local(player_turn_number, prop_name, val)

func _is_ready_local() -> void:
	initial_phase_done += 1
	if initial_phase_done == active_players.size():
		begin_main_phase.rpc()
	return


@rpc("any_peer", "reliable")
func request_initial_ready():
	# Clients notify host they finished initial placement.
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id == 0:
		sender_id = multiplayer.get_unique_id()
	if _initial_ready_sent.has(sender_id):
		return
	_initial_ready_sent[sender_id] = true
	_is_ready_local()


@rpc("authority", "call_local", "reliable")
func begin_main_phase():
	# Host broadcasts the transition from initial placement to normal turns.
	is_initial_phase = false
	# Turn highlighting should start only after initial placement is complete.
	_update_turn_highlight(current_turn_number)
	HUD.instance.show_turn_announcement(current_turn_number)
	announce(tr("GAME_TURN_TITLE"), GM.get_player_nickname_by_tn(current_turn_number))
	GM.insertTextToChat(tr("GAME_CYCLE_LINE") % [turn_cycle_number], "GIOCO", false)
	# Reset local turn state; nextTurn will enable for the correct player.
	isMyTurn = false
	canReinforce = false
	untoggle_reinforce_cp_all()
	end_turn_button.disabled = true
	transfer_mode_button.disabled = true
	# If it's our turn, enable via toggleMyTurn().
	if multiplayer.get_unique_id() == active_players[current_turn_number].onlineID:
		toggleMyTurn()
	# Host authoritative: host updates and broadcasts income for current turn.
	if multiplayer.is_server():
		var income = int(active_players[current_turn_number].territories.size() / 3)
		for region in get_player_regions(current_turn_number):
			income += region_reinforcement_bonus[region]
		update_player_property(current_turn_number, "reinforcements", active_players[current_turn_number].reinforcements + income)
		# If the current player is a bot, let it start its main-phase turn.
		_maybe_run_bot_turn()

func self_toggle_reinforce_cp(toggle):
	for territory in active_players[get_my_turn_number()].territories:
		center_points[territory].toggleReinforceIcon(toggle)
	return

func untoggle_reinforce_cp_all():
	for cp in center_points.values():
		cp.toggleReinforceIcon(false)
	return

func toggleMyTurn():
	isMyTurn = true
	canRedeemCards = true
	# During initial placement, reinforcing is not "turn-gated" the same way.
	# Keep canReinforce controlled by initial-phase logic instead of disabling it here.
	if not is_initial_phase:
		_refresh_reinforce_state_for_me()
	
	if HUD.instance.active_tween:
		await HUD.instance.active_tween.finished
		
	print("ci ", cards_handler.instanced_cards.size())
	if cards_handler.instanced_cards.size() > 2:
		cards_handler.open()
	return


func _refresh_reinforce_state_for_me() -> void:
	# Keeps reinforce UI in sync with authoritative reinforcement counters.
	# Called when it's our turn and whenever our reinforcements change.
	if is_initial_phase:
		return
	if not isMyTurn:
		canReinforce = false
		untoggle_reinforce_cp_all()
		return
	if active_players[current_turn_number].reinforcements > 0:
		canReinforce = true
		self_toggle_reinforce_cp(true)
		end_turn_button.disabled = true
		transfer_mode_button.disabled = true
	else:
		canReinforce = false
		untoggle_reinforce_cp_all()
		end_turn_button.disabled = false
		transfer_mode_button.disabled = false
	return

func _next_turn_local(new_turn_number) -> void:
	# Reset per-turn local state for everyone; only the current player will re-enable.
	isMyTurn = false
	canReinforce = false
	untoggle_reinforce_cp_all()
	end_turn_button.disabled = true
	transfer_mode_button.disabled = true

	if canTakeCard:
		take_card(current_turn_number)
	canTakeCard = false
	current_turn_number = new_turn_number
	_update_turn_highlight(current_turn_number)
	if current_turn_number == 1:
		turn_cycle_number += 1
		GM.insertTextToChat(tr("GAME_CYCLE_LINE") % [turn_cycle_number], "GIOCO", false)
		
	#reinforcement income
	var income_from_territories:int = int(active_players[new_turn_number].territories.size()/3)
	var income_from_regions = 0
	
	for region in get_player_regions(new_turn_number):
		income_from_regions += region_reinforcement_bonus[region]
		
	var total_income = income_from_territories+income_from_regions
	# IMPORTANT (star topology):
	# Only the host should apply + broadcast income. Clients will receive the host's
	# update_player_property RPC and must not apply income locally (prevents desync
	# like "stops reinforcing with 6 left").
	if multiplayer.is_server():
		update_player_property(new_turn_number, "reinforcements", active_players[new_turn_number].reinforcements + total_income)
	var income_msg := tr("GAME_INCOME_LINE") % [active_players[new_turn_number].nickname, total_income, income_from_territories, income_from_regions]
	GM.insertTextToChat(income_msg, "GIOCO", false)
	HUD.instance.show_turn_announcement(current_turn_number)
	var color_prefix = "[color="+active_players[new_turn_number].color+"]"
	announce(tr("GAME_TURN_TITLE"), color_prefix+active_players[new_turn_number].nickname+"[/color]")
	
	# Don't rely on GameManager.ID (it was only set for joiners); use the real network id.
	if multiplayer.get_unique_id() == active_players[new_turn_number].onlineID:
		toggleMyTurn()
	# Host-only: trigger bot decision-making if this is a bot turn.
	if multiplayer.is_server():
		_maybe_run_bot_turn()
		
	return

func _update_turn_highlight(new_turn_number: int) -> void:
	# Highlight only the active player's panel icon.
	if is_initial_phase:
		# During initial placement we don't show turn highlighting in the player info board.
		if player_panels != null and player_panels.has(_turn_highlighted_tn):
			var old_panel = player_panels[_turn_highlighted_tn]
			if old_panel != null and is_instance_valid(old_panel) and old_panel.has_method("set_turn_active"):
				old_panel.set_turn_active(false)
		_turn_highlighted_tn = -1
		return
	if _turn_highlighted_tn == int(new_turn_number):
		return
	if player_panels != null and player_panels.has(_turn_highlighted_tn):
		var old_panel = player_panels[_turn_highlighted_tn]
		if old_panel != null and is_instance_valid(old_panel) and old_panel.has_method("set_turn_active"):
			old_panel.set_turn_active(false)
	if player_panels != null and player_panels.has(int(new_turn_number)):
		var new_panel = player_panels[int(new_turn_number)]
		if new_panel != null and is_instance_valid(new_panel) and new_panel.has_method("set_turn_active"):
			new_panel.set_turn_active(true)
	_turn_highlighted_tn = int(new_turn_number)
	return


@rpc("any_peer","reliable")
func nextTurn(new_turn_number):
	# Only host decides turn changes and broadcasts.
	if multiplayer.is_server():
		_next_turn_local(new_turn_number)
		nextTurn.rpc(new_turn_number)
		return
	_next_turn_local(new_turn_number)

func is_my_turn_number(tn)->bool:
	return active_players[tn].onlineID == multiplayer.get_unique_id()

#returns the client's turn order if participating in game
func get_my_turn_number()->int:
	return GM.Peers[multiplayer.get_unique_id()].turn_order

func doCpLerpEffect(from, to, amount):
	var fx_node = from.duplicate() as CenterPoint
	from.get_parent().add_child(fx_node)
	fx_node.global_position = from.global_position
	fx_node.set_troop_count(amount)
	var tween = create_tween()
	tween.tween_property(fx_node,"global_position", to.global_position, 1).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	await tween.finished
	fx_node.queue_free()
	return

func announce(header_text, body_text):
	header_label.text = header_text
	body_label.text = str("[center]",body_text,"[/center]")
	var tween = create_tween()
	header_label.visible_ratio = 0
	body_label.visible_ratio = 0
	tween.tween_property(header_label, "visible_ratio", 1, 0.8)
	tween.tween_property(body_label, "visible_ratio", 1, 0.8)
	return

func get_player_regions(turn_number)->Array[Region]:
	var player = active_players[turn_number]
	var regions_owned:Array[Region]
	var trimmed_territories = player.territories.duplicate()
	trimmed_territories = trimmed_territories.map(func(s):return s.replace(" ",""))
		
	for region in regions:
		if regions[region].all(func(t):return trimmed_territories.has(Territory.keys()[t].replace(" ",""))):
			#print("player ",player.nickname ," has region ", Region.keys()[region])
			regions_owned.append(region)
	return regions_owned

func get_player_regions_as_strings(turn_number)->Array[String]:
	var player = active_players[turn_number]
	var regions_owned:Array[String]
	var trimmed_territories = player.territories.duplicate()
	trimmed_territories = trimmed_territories.map(func(s):return s.replace(" ",""))
		
	for region in regions:
		print("checking for ", region, " |||", regions[region])
		for territory in regions[region]:
			print("-----------------")
			print(Territory.keys()[territory])
			
		if regions[region].all(func(t):return trimmed_territories.has(Territory.keys()[t].replace(" ",""))):
			print("player ",player.nickname ," has region ", Region.keys()[region])
			regions_owned.append(Region.keys()[region])
	return regions_owned

func endTurn():
	if not isMyTurn:
		return
	end_turn_button.disabled = true
	transfer_mode_button.disabled = true
	
	# Host authoritative: clients ask host to end turn.
	if not multiplayer.is_server():
		# Immediately disable local turn controls to avoid acting during latency.
		isMyTurn = false
		canReinforce = false
		untoggle_reinforce_cp_all()
		request_end_turn.rpc_id(1)
		return

	_server_advance_turn()
	return


func _server_advance_turn() -> void:
	var next_turn := 0
	var i := current_turn_number
	if active_players.size() >= i + 1:
		i = i + 1
	else:
		i = 1
	while next_turn == 0:
		if active_players[i].isEliminated == true:
			if active_players.size() >= i + 1:
				i = i + 1
			else:
				i = 1
		else:
			next_turn = i
			
	nextTurn(next_turn) # will broadcast (and sets isMyTurn appropriately via _next_turn_local/toggleMyTurn)
	# Reset transfer mode for everyone (matches previous behavior).
	toggle_transfer_mode(false) # local on host
	toggle_transfer_mode.rpc(false)
	# Clear any local selection/lines on every peer to avoid stuck arrows.
	clear_ui_selection.rpc()
	return


@rpc("authority", "call_local", "reliable")
func clear_ui_selection() -> void:
	if selected_center_point:
		selected_center_point.unselect()
	return
	

@rpc("any_peer", "reliable")
func request_transfer_and_end_turn(from_cp: String, to_cp: String, amount: int) -> void:
	# Client requests a transfer and immediate end-turn.
	# Host executes transfer, broadcasts it, then advances turn.
	if not multiplayer.is_server():
		return
	_transfer_troops_local(from_cp, to_cp, amount)
	TransferTroops.rpc(from_cp, to_cp, amount)
	_server_advance_turn()


@rpc("any_peer","reliable")
func request_end_turn():
	if not multiplayer.is_server():
		return
	_server_advance_turn()
	
func get_centerPoint_by_id(cp_name)->CenterPoint:
	for cp:CenterPoint in center_points:
		if cp.name == cp_name:
			return cp
	return
	
@rpc("authority","call_local","reliable")
func toggle_transfer_mode(toggle):
	isTransferMode = toggle
	if selected_center_point != null:
		selected_center_point.set_as_selected()
	return


@rpc("any_peer","reliable")
func request_toggle_transfer_mode(toggle: bool) -> void:
	# Client -> host request; host broadcasts transfer mode to everyone.
	if not multiplayer.is_server():
		return
	toggle_transfer_mode.rpc(toggle)
	return

func _on_end_turn_button_pressed():
	if not isMyTurn:
		return
	if _end_turn_confirm_open:
		return
	_end_turn_confirm_open = true
	var modal := GameManager.newModal(hud, tr("UI_END_TURN_CONFIRM"), func(): endTurn()) as CModal
	if modal:
		modal.tree_exited.connect(func(): _end_turn_confirm_open = false)
	else:
		_end_turn_confirm_open = false
	# IMPORTANT: only end turn after confirmation callback fires.
	# (Calling endTurn() here would bypass the confirmation.)

func _on_transfer_mode_button_toggled(toggled_on):
	if $HUD/Transfer_Mode_Button/ProgressBar.value == 0:
		$HUD/Transfer_Mode_Button/ProgressBar.mouse_filter = MouseFilter.MOUSE_FILTER_STOP
		var _t = create_tween().tween_property($HUD/Transfer_Mode_Button/ProgressBar,"value", 100, 0.6)
		_t.finished.connect(func():$HUD/Transfer_Mode_Button/ProgressBar.value = 0)
		_t.finished.connect(func():$HUD/Transfer_Mode_Button/ProgressBar.mouse_filter = MouseFilter.MOUSE_FILTER_IGNORE)
		if multiplayer.is_server():
			toggle_transfer_mode.rpc(toggled_on)
		else:
			request_toggle_transfer_mode.rpc_id(1, toggled_on)
		GM.play_ui_sound("res://Resources/Sounds/toggle_switch.mp3")
	#isTransferMode = toggled_on
	#print("transfer Mode: ", toggled_on)

func _on_chat_input_line_edit_text_submitted(new_text):
	# Host-authoritative chat (star topology):
	# clients send to host, host broadcasts to all.
	var nick: String = str(GM.Peers[multiplayer.get_unique_id()].nickname)
	if multiplayer.is_server():
		GameManager.instance._submit_chat_host(multiplayer.get_unique_id(), new_text, nick, false)
	else:
		GameManager.instance.request_chat_message.rpc_id(1, new_text, nick, false)
	chat_input_line_edit.text = ""

func _on_close_button_pressed():
	end_game_panel.visible = false
