extends Control
class_name GameManager

static var instance:GameManager

#signal on_timer_ends

const SERVER_PORT = 8080
const MAX_PLAYERS: int = 6  # Maximum number of players (including bots) allowed in a lobby
const player_list_view_CONTENT_PANEL = preload("res://Scenes/Prefabs/playerListContent_panel.tscn")
const SLIDER_CONFIRMATION_MODAL_PANEL = preload("res://Scenes/Prefabs/HSlider_confirmation_modal_panel.tscn")
const CONFIRMATION_MODAL_PANEL = preload("res://Scenes/Prefabs/confirmation_modal_panel.tscn")

const isServer = false

@export var Panels:Array[Panel]
@export var troop_icon:Texture2D

@onready var player_list_view_panel = $Lobby_Panel/MarginContainer/Body_panel/PlayerList_Panel/ContentList_VBoxContainer
@onready var spectator_panel = $Lobby_Panel/MarginContainer/Body_panel/PlayerList_Panel/ContentList_VBoxContainer
@onready var name_input_line_edit = $MainMenu_Panel/Body_Panel/NameInput_LineEdit as LineEdit
@onready var host_address_input_line_edit = $MainMenu_Panel/Body_Panel/Panel/JoinPanel/Lobby_code_Input_LineEdit
@onready var chat_view = $Lobby_Panel/MarginContainer/Body_panel/ChatBox_VSplitContainer/ChatView_TextEdit as RichTextLabel
@onready var chat_input = $Lobby_Panel/MarginContainer/Body_panel/ChatBox_VSplitContainer/ChatInput_LineEdit as LineEdit
@onready var start_button = $Lobby_Panel/MarginContainer/Body_panel/Start_Button as Button
@onready var kick_toggle_button = $Lobby_Panel/MarginContainer/Body_panel/KickToggle_Button as Button
@onready var lobby_code_line_edit = $Lobby_Panel/MarginContainer/Body_panel/LobbyCode_VBoxContainer/LobbyCodeRow_HBoxContainer/LobbyCode_LineEdit as LineEdit
@onready var lobby_code_title_label = $Lobby_Panel/MarginContainer/Body_panel/LobbyCode_VBoxContainer/LobbyCodeTitle_Label as Label
@onready var lobby_copy_button = $Lobby_Panel/MarginContainer/Body_panel/LobbyCode_VBoxContainer/LobbyCodeRow_HBoxContainer/CopyCode_Button as Button
@onready var ui_audio_player: AudioStreamPlayer2D = $UI_Sound_AudioStreamPlayer2D

@export var available_colors:Array[Color]
@export var selected_Stylebox:StyleBoxFlat
@export var original_stylebox:StyleBoxFlat

var Peers:Dictionary#{uniqueId:PlayerInfoDict}

# --- Computer opponents (bots) ---
const BOT_ID_BASE: int = 1000000
var _next_bot_id: int = BOT_ID_BASE

func _is_bot_peer_id(id: int) -> bool:
	return id >= BOT_ID_BASE

func _is_bot_peer_dict(p: Dictionary) -> bool:
	return p != null and p.has("isBot") and bool(p.isBot)

func _alloc_bot_id() -> int:
	if Peers == null:
		Peers = {}
	var id := _next_bot_id
	while Peers.has(id):
		id += 1
	_next_bot_id = id + 1
	return id

@rpc("any_peer", "reliable", "call_local")
func removePeer(unique_id: int) -> void:
	# Host broadcasts this when a virtual peer (bot) is removed from lobby.
	if Peers != null and Peers.has(unique_id):
		Peers.erase(unique_id)
	remove_player_from_list(unique_id)
	_refresh_start_button_state()
	return
var player_list_view:Dictionary#{id, PlayerPanelHandler}
var Current_Game: Game


var ClientNickName:String = "Unnamed"
var ID

var timer:Timer
var time_lapsed_seconds:int
var RoomCode:String

# UI join anti-spam / indicator
var _joining_in_progress: bool = false
var _join_timeout_timer: Timer

# Host start button anti-spam
var _starting_in_progress: bool = false

# UI language
var _english_enabled: bool = false
var _creating_host_lobby: bool = false

# In-game chat expand-on-focus (HUD chat only)
const _CHAT_EXPANDED_HEIGHT_PX: float = 290.0
var _ingame_chat_default_state: Dictionary = {} # {instance_id: {pos: Vector2, size: Vector2}}
var _ingame_chat_active_tween: Dictionary = {} # {instance_id: Tween}
var _ingame_chat_click_locked: Dictionary = {} # {instance_id: bool} if true, chat stays expanded until clicked again

func _is_host_authority() -> bool:
	# In WebRTC mesh, Godot doesn't always behave like classic ENet server/client.
	# Peer 1 is effectively the host/authority in our star-topology RPC routing.
	if multiplayer.multiplayer_peer == null:
		# While creating a new lobby, the multiplayer peer can be null for a short time.
		# Treat the local instance as host-authority for UI purposes during that window.
		return _creating_host_lobby
	return multiplayer.is_server() or multiplayer.get_unique_id() == 1

func _wait_for_mp_peer_and_init_host_lobby(retries: int = 120) -> void:
	# After leaving a match, WebRTC may need a few frames to assign multiplayer_peer.
	# Don't touch multiplayer.get_unique_id() until it's ready.
	if multiplayer.multiplayer_peer != null:
		_creating_host_lobby = false
		initializeLobbyPanel()
		_register_host_in_lobby()
		return
	if retries <= 0:
		push_warning("[GameManager] Multiplayer peer not assigned after hosting; lobby init deferred.")
		return
	call_deferred("_wait_for_mp_peer_and_init_host_lobby", retries - 1)

func _ensure_lobby_chat_bound() -> void:
	# After leaving a match and creating a new one, onready references can become stale
	# (panel toggles, scene reloads, etc.). Re-bind safely.
	if chat_view == null or not is_instance_valid(chat_view):
		chat_view = get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/ChatBox_VSplitContainer/ChatView_TextEdit") as RichTextLabel
	if chat_input == null or not is_instance_valid(chat_input):
		chat_input = get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/ChatBox_VSplitContainer/ChatInput_LineEdit") as LineEdit
	if lobby_code_line_edit == null or not is_instance_valid(lobby_code_line_edit):
		lobby_code_line_edit = get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/LobbyCode_VBoxContainer/LobbyCodeRow_HBoxContainer/LobbyCode_LineEdit") as LineEdit
	if lobby_code_title_label == null or not is_instance_valid(lobby_code_title_label):
		lobby_code_title_label = get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/LobbyCode_VBoxContainer/LobbyCodeTitle_Label") as Label
	if lobby_copy_button == null or not is_instance_valid(lobby_copy_button):
		lobby_copy_button = get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/LobbyCode_VBoxContainer/LobbyCodeRow_HBoxContainer/CopyCode_Button") as Button
	if chat_view:
		chat_view.selection_enabled = true
		chat_view.context_menu_enabled = true
	return

func _bind_ingame_chat_expand_behavior() -> void:
	# Bind focus handlers for the in-game HUD chat only.
	# We tween the ChatBox_Panel itself (top_level) so the bottom stays fixed and
	# the panel expands upward to a fixed pixel height.
	var input := get_node_or_null("GameBoard_Panel/HUD/ChatBox_Panel/ChatBox_VSplitContainer/ChatInput_LineEdit") as LineEdit
	if input == null or not is_instance_valid(input):
		return
	if not input.focus_entered.is_connected(_on_ingame_chat_focus_entered):
		input.focus_entered.connect(_on_ingame_chat_focus_entered)
	if not input.focus_exited.is_connected(_on_ingame_chat_focus_exited):
		input.focus_exited.connect(_on_ingame_chat_focus_exited)

	# Also allow click/tap on the panel itself (and chat view) to toggle expand/collapse.
	var chat_panel := get_node_or_null("GameBoard_Panel/HUD/ChatBox_Panel") as Control
	if chat_panel != null and is_instance_valid(chat_panel):
		if not chat_panel.gui_input.is_connected(_on_ingame_chat_panel_gui_input):
			chat_panel.gui_input.connect(_on_ingame_chat_panel_gui_input)
	var chat_view_ctrl := get_node_or_null("GameBoard_Panel/HUD/ChatBox_Panel/ChatBox_VSplitContainer/ChatView_TextEdit") as Control
	if chat_view_ctrl != null and is_instance_valid(chat_view_ctrl):
		if not chat_view_ctrl.gui_input.is_connected(_on_ingame_chat_panel_gui_input):
			chat_view_ctrl.gui_input.connect(_on_ingame_chat_panel_gui_input)
	return

func _remember_ingame_chat_defaults(chat_panel: Control) -> void:
	var id := chat_panel.get_instance_id()
	if _ingame_chat_default_state.has(id):
		return
	_ingame_chat_default_state[id] = {
		"pos": chat_panel.global_position,
		"size": chat_panel.size,
	}
	return

func _kill_ingame_chat_tween(chat_panel: Control) -> void:
	var id := chat_panel.get_instance_id()
	if _ingame_chat_active_tween.has(id):
		var old: Variant = _ingame_chat_active_tween[id]
		if old is Tween and is_instance_valid(old):
			(old as Tween).kill()
		_ingame_chat_active_tween.erase(id)
	return

func _tween_ingame_chat_to_height(chat_panel: Control, height_px: float) -> void:
	if chat_panel == null or not is_instance_valid(chat_panel):
		return
	_remember_ingame_chat_defaults(chat_panel)

	# Keep bottom fixed; expand upward by adjusting global_position.y + size.y.
	var bottom_y := chat_panel.global_position.y + chat_panel.size.y
	var new_size := chat_panel.size
	new_size.y = height_px
	var new_pos := chat_panel.global_position
	new_pos.y = bottom_y - height_px

	_kill_ingame_chat_tween(chat_panel)
	var t := chat_panel.create_tween()
	t.tween_property(chat_panel, "global_position", new_pos, 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(chat_panel, "size", new_size, 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_ingame_chat_active_tween[chat_panel.get_instance_id()] = t
	return

func _restore_ingame_chat(chat_panel: Control) -> void:
	if chat_panel == null or not is_instance_valid(chat_panel):
		return
	var id := chat_panel.get_instance_id()
	if not _ingame_chat_default_state.has(id):
		return
	var st: Dictionary = _ingame_chat_default_state[id]
	var pos: Vector2 = st.get("pos", chat_panel.global_position)
	var original_size: Vector2 = st.get("size", chat_panel.size)

	_kill_ingame_chat_tween(chat_panel)
	var t := chat_panel.create_tween()
	t.tween_property(chat_panel, "global_position", pos, 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(chat_panel, "size", original_size, 0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_ingame_chat_active_tween[id] = t
	return

func _on_ingame_chat_focus_entered() -> void:
	var chat_panel := get_node_or_null("GameBoard_Panel/HUD/ChatBox_Panel") as Control
	_tween_ingame_chat_to_height(chat_panel, _CHAT_EXPANDED_HEIGHT_PX)
	return

func _on_ingame_chat_focus_exited() -> void:
	var chat_panel := get_node_or_null("GameBoard_Panel/HUD/ChatBox_Panel") as Control
	if chat_panel == null or not is_instance_valid(chat_panel):
		return
	var id := chat_panel.get_instance_id()
	# If the user clicked the panel to keep it expanded, don't auto-collapse on focus exit.
	if _ingame_chat_click_locked.has(id) and bool(_ingame_chat_click_locked[id]):
		return
	_restore_ingame_chat(chat_panel)
	return

func _on_ingame_chat_panel_gui_input(event: InputEvent) -> void:
	# Toggle expand/collapse when clicking/tapping anywhere on the chat panel.
	# Keeps focus-based behavior, but "locks" expanded state until clicked again.
	if event == null:
		return
	var pressed := false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		pressed = mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		pressed = st.pressed
	if not pressed:
		return
	var chat_panel := get_node_or_null("GameBoard_Panel/HUD/ChatBox_Panel") as Control
	if chat_panel == null or not is_instance_valid(chat_panel):
		return
	_remember_ingame_chat_defaults(chat_panel)
	var id := chat_panel.get_instance_id()
	var locked := _ingame_chat_click_locked.has(id) and bool(_ingame_chat_click_locked[id])
	locked = not locked
	_ingame_chat_click_locked[id] = locked
	if locked:
		_tween_ingame_chat_to_height(chat_panel, _CHAT_EXPANDED_HEIGHT_PX)
	else:
		_restore_ingame_chat(chat_panel)
	return

func _set_lobby_code_ui(code: String) -> void:
	_ensure_lobby_chat_bound()
	if lobby_code_line_edit == null:
		return
	var c := code.strip_edges().to_upper()
	lobby_code_line_edit.text = c if not c.is_empty() else ""
	return

func _try_copy_to_system_clipboard(text: String) -> void:
	# Desktop: DisplayServer clipboard is system-wide.
	# Web: DisplayServer clipboard may be internal-only, so also attempt browser clipboard APIs.
	var t := text.strip_edges()
	if t.is_empty():
		return

	# Always set Godot clipboard (works on desktop and allows in-game paste even if browser blocks).
	DisplayServer.clipboard_set(t)

	if OS.has_feature("web"):
		# Try browser clipboard write in the user-gesture call stack (button press).
		# Use both navigator.clipboard and execCommand fallback for better compatibility (incl. some iframes).
		var payload := JSON.stringify(t) # safely quoted JS string
		var js := "(function(t){try{if(navigator.clipboard&&navigator.clipboard.writeText){navigator.clipboard.writeText(t).catch(function(){});}var ta=document.createElement('textarea');ta.value=t;ta.setAttribute('readonly','');ta.style.position='fixed';ta.style.opacity='0';ta.style.left='-9999px';document.body.appendChild(ta);ta.focus();ta.select();try{document.execCommand('copy');}catch(e){}document.body.removeChild(ta);}catch(e){}})(%s);" % payload
		# JavaScriptBridge exists only on web export.
		JavaScriptBridge.eval(js)

	# UX fallback: auto-select the code so the user can Ctrl+C / right-click copy if the browser blocks.
	_ensure_lobby_chat_bound()
	if lobby_code_line_edit:
		lobby_code_line_edit.grab_focus()
		lobby_code_line_edit.select_all()
	return

func _on_paste_lobby_code_button_pressed() -> void:
	# Browser clipboard reads require a user gesture and are often blocked in iframes.
	# Provide best-effort paste for HTML5, with fallback to Godot clipboard.
	if host_address_input_line_edit == null:
		return

	if OS.has_feature("web"):
		# Ask browser for clipboard text and set the lobby code input.
		# If blocked, we fall back to DisplayServer.clipboard_get().
		var cb := JavaScriptBridge.create_callback(func(args):
			var txt := ""
			if args != null and args.size() > 0:
				txt = str(args[0])
			if txt.strip_edges().is_empty():
				txt = DisplayServer.clipboard_get()
			txt = txt.strip_edges().to_upper()
			if not txt.is_empty():
				host_address_input_line_edit.text = txt
				host_address_input_line_edit.grab_focus()
				host_address_input_line_edit.caret_column = host_address_input_line_edit.text.length()
		)
		var js := "navigator.clipboard&&navigator.clipboard.readText?navigator.clipboard.readText().then(function(t){%s(t);}).catch(function(e){%s('');}):%s('');" % [cb, cb, cb]
		JavaScriptBridge.eval(js)
		return

	# Non-web: just use the system clipboard.
	var t := DisplayServer.clipboard_get().strip_edges().to_upper()
	if not t.is_empty():
		host_address_input_line_edit.text = t
		host_address_input_line_edit.grab_focus()
		host_address_input_line_edit.caret_column = host_address_input_line_edit.text.length()
	return

func _set_language_english(enabled: bool) -> void:
	_english_enabled = enabled
	TranslationServer.set_locale("en" if enabled else "it")
	_apply_ui_translations()
	_sync_language_toggles()
	return

func _sync_language_toggles() -> void:
	# Keep both toggles (main menu + HUD) in sync without re-triggering signals.
	var mm_toggle := _get_main_menu_language_toggle()
	if mm_toggle:
		mm_toggle.set_block_signals(true)
		mm_toggle.button_pressed = _english_enabled
		mm_toggle.set_block_signals(false)
	var hud_toggle := get_node_or_null("GameBoard_Panel/HUD/TranslateToEnglish_CheckButton") as CheckButton
	if hud_toggle:
		hud_toggle.set_block_signals(true)
		hud_toggle.button_pressed = _english_enabled
		hud_toggle.set_block_signals(false)
	return

func _apply_ui_translations() -> void:
	# Main menu
	var name_input := get_node_or_null("MainMenu_Panel/Body_Panel/NameInput_LineEdit") as LineEdit
	if name_input:
		name_input.placeholder_text = tr("UI_ENTER_NAME")
	var create_btn := get_node_or_null("MainMenu_Panel/Body_Panel/Panel/CreateMatch_Button") as Button
	if create_btn:
		create_btn.text = tr("UI_CREATE_MATCH")
	var join_btn := get_node_or_null("MainMenu_Panel/Body_Panel/Panel/JoinPanel/Join_Button") as Button
	if join_btn:
		join_btn.text = tr("UI_JOINING") if _joining_in_progress else tr("UI_JOIN")
	if host_address_input_line_edit:
		host_address_input_line_edit.placeholder_text = tr("UI_LOBBY_CODE")

	# Lobby
	if start_button:
		start_button.text = tr("UI_START")
	if kick_toggle_button:
		kick_toggle_button.text = tr("UI_KICK")
	if lobby_code_title_label:
		# Keep it short since it sits in the bottom button row.
		lobby_code_title_label.text = tr("UI_LOBBY_CODE").to_upper()
	var lobby_exit := get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/Exit_Button") as Button
	if lobby_exit:
		lobby_exit.text = tr("UI_EXIT")
	var players_label := get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/PlayerList_Panel/Label") as Label
	if players_label:
		players_label.text = tr("UI_PLAYERS")
	var spectators_label := get_node_or_null("Lobby_Panel/MarginContainer/Body_panel/Spectator_Panel/Label") as Label
	if spectators_label:
		spectators_label.text = tr("UI_SPECTATORS")
	if chat_input:
		chat_input.placeholder_text = tr("UI_CHAT")

	# End game panel close
	var close_btn := get_node_or_null("GameBoard_Panel/HUD/EndGame_Panel/Close_Button") as Button
	if close_btn:
		close_btn.text = tr("UI_CLOSE")
	var endgame_title := get_node_or_null("GameBoard_Panel/HUD/EndGame_Panel/Title_Label") as Label
	if endgame_title:
		endgame_title.text = tr("UI_GAME_OVER")
	var endgame_decl := get_node_or_null("GameBoard_Panel/HUD/EndGame_Panel/Panel/VSplitContainer/Declaration_Label") as Label
	if endgame_decl:
		endgame_decl.text = tr("UI_WINNER")

	# Dice panel cancel button
	var dice_cancel := get_node_or_null("GameBoard_Panel/HUD/DiceBattle_Panel/ActionBar_HBoxContainer/Cancel_Button") as Button
	if dice_cancel:
		dice_cancel.text = tr("UI_CLOSE")
	var dice_again := get_node_or_null("GameBoard_Panel/HUD/DiceBattle_Panel/ActionBar_HBoxContainer/AttackAgain_Button") as Button
	if dice_again:
		dice_again.text = tr("UI_ATTACK_AGAIN")

	# Cards window
	var cards_redeem := get_node_or_null("GameBoard_Panel/HUD/Cards_window_HBoxContainer/Cards_Panel/VSplitContainer/Footer_panel/Redeem_Button") as Button
	if cards_redeem:
		cards_redeem.text = tr("UI_REDEEM")
	var cards_close := get_node_or_null("GameBoard_Panel/HUD/Cards_window_HBoxContainer/Cards_Panel/Cancel_Button") as Button
	if cards_close:
		cards_close.text = tr("UI_CLOSE")
	var cards_side := get_node_or_null("GameBoard_Panel/HUD/Cards_window_HBoxContainer/Side_Panel/RichTextLabel") as Label
	if cards_side:
		cards_side.text = tr("UI_CARDS_COMBOS").replace("\\n", "\n")

	# Game board HUD
	var leave_btn := get_node_or_null("GameBoard_Panel/HUD/Leave_Button") as Button
	if leave_btn:
		leave_btn.text = tr("UI_LEAVE")
	var end_turn_btn := get_node_or_null("GameBoard_Panel/HUD/End_turn_Button") as Button
	if end_turn_btn:
		end_turn_btn.text = tr("UI_END_TURN")
	var transfer_btn := get_node_or_null("GameBoard_Panel/HUD/Transfer_Mode_Button") as Button
	if transfer_btn:
		transfer_btn.text = tr("UI_TRANSFER")
	var obj_title := get_node_or_null("GameBoard_Panel/HUD/Objective_card_Panel/MarginContainer/VSplitContainer/Title_Label") as Label
	if obj_title:
		obj_title.text = tr("UI_OBJECTIVE_TITLE")
	var hide_btn := get_node_or_null("GameBoard_Panel/HUD/Objective_card_Panel/MarginContainer/Hide_Button") as Button
	if hide_btn:
		# Don't render text on this button (it sits on top of the objective card and looks stuck).
		# Use tooltip instead so it's still clear what it does.
		hide_btn.text = ""
		hide_btn.tooltip_text = tr("UI_SHOW") if hide_btn.button_pressed else tr("UI_HIDE")
	var legend_title := get_node_or_null("GameBoard_Panel/HUD/Legend_Panel/MarginContainer/VSplitContainer/Title_Label") as Label
	if legend_title:
		legend_title.text = tr("UI_LEGEND")
	var legend_reinf := get_node_or_null("GameBoard_Panel/HUD/Legend_Panel/MarginContainer/VSplitContainer/VBoxContainer/Content_HSplitContainer/Label") as Label
	if legend_reinf:
		legend_reinf.text = tr("UI_AVAILABLE_REINFORCEMENTS")
	var legend_troops := get_node_or_null("GameBoard_Panel/HUD/Legend_Panel/MarginContainer/VSplitContainer/VBoxContainer/Content_HSplitContainer2/Label") as Label
	if legend_troops:
		legend_troops.text = tr("UI_ACTIVE_TROOPS")
	var legend_terr := get_node_or_null("GameBoard_Panel/HUD/Legend_Panel/MarginContainer/VSplitContainer/VBoxContainer/Content_HSplitContainer3/Label") as Label
	if legend_terr:
		legend_terr.text = tr("UI_TERRITORIES")
	var in_game_chat_input := get_node_or_null("GameBoard_Panel/HUD/ChatBox_Panel/ChatBox_VSplitContainer/ChatInput_LineEdit") as LineEdit
	if in_game_chat_input:
		in_game_chat_input.placeholder_text = tr("UI_WRITE_MESSAGE")
	return

func _refresh_start_button_state() -> void:
	# Host can start only in lobby (not in-game) and when at least 2 players are present.
	if start_button == null:
		return
	if not multiplayer.is_server():
		start_button.disabled = true
		return
	if Game.instance != null and Game.instance.isActive:
		start_button.disabled = true
		return
	if _starting_in_progress:
		start_button.disabled = true
		return
	var peer_count := 0
	if Peers != null:
		peer_count = int(Peers.size())
	start_button.disabled = peer_count < 2
	return

func _ensure_join_timeout_timer() -> void:
	if _join_timeout_timer != null:
		return
	_join_timeout_timer = Timer.new()
	_join_timeout_timer.one_shot = true
	_join_timeout_timer.wait_time = 10.0
	_join_timeout_timer.timeout.connect(func():
		_set_joining_ui(false)
	)
	add_child(_join_timeout_timer)
	return

func _set_joining_ui(is_joining: bool) -> void:
	_joining_in_progress = is_joining
	var join_btn := get_node_or_null("MainMenu_Panel/Body_Panel/Panel/JoinPanel/Join_Button") as Button
	if join_btn:
		join_btn.disabled = is_joining
		join_btn.text = tr("UI_JOINING") if is_joining else tr("UI_JOIN")
	if host_address_input_line_edit:
		host_address_input_line_edit.editable = not is_joining
	return

static func newModal_slider(parent, message, order, minVal, maxVal)->CModal:
	var modal = instance.SLIDER_CONFIRMATION_MODAL_PANEL.instantiate()
	modal.initialize(message, order)
	modal.setSlider(minVal, maxVal)
	modal.z_index = 2
	if parent != null:
		parent.add_child(modal)
	else:
		instance.add_child(modal)
		
	animate_panel_opening(modal)
	return modal

static func newModal(parent, message, order)->CModal:
	var modal = instance.CONFIRMATION_MODAL_PANEL.instantiate()
	modal.initialize(message, order)
	modal.z_index = 2
	if parent != null:
		parent.add_child(modal)
	else:
		instance.add_child(modal)
	animate_panel_opening(modal)
	return modal

static func show_error_modal(parent, message: String) -> CModal:
	# Show a simple error modal with just a close button.
	var modal = instance.CONFIRMATION_MODAL_PANEL.instantiate()
	modal.initialize(message, func(): pass)  # Empty callable since we only need close
	modal.z_index = 2
	# Hide the left button (Confirm) and change right button (Cancel) to "Close"
	var left_btn := modal.find_child("Left_Button", true, false) as Button
	if left_btn:
		left_btn.visible = false
	var right_btn := modal.find_child("Right_Button", true, false) as Button
	if right_btn:
		# Use TranslationServer directly since this is a static function
		right_btn.text = TranslationServer.translate("UI_CLOSE")
	if parent != null:
		parent.add_child(modal)
	else:
		instance.add_child(modal)
	animate_panel_opening(modal)
	return modal

static func animate_panel_opening(node:Control, parent:Control = null) -> Tween:
	if parent != null:
		parent.add_child(node)
		node.position = parent.size * 0.35
	
	node.modulate.a = 0  # Start fully transparent
	node.scale = Vector2(0.5, 0.5)  # Start smaller
	
	node.pivot_offset = node.size * 0.5
	
	var tween = node.create_tween()
	tween.parallel().tween_property(node, "modulate:a", 1.0, 0.5).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(node, "scale", Vector2(1, 1), 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	HUD.instance.active_tween = tween
	#await tween.finished
	return tween

static func animate_panel_closing(node:Control) -> Tween:	
	node.pivot_offset = node.size * 0.5
	
	var tween = node.create_tween()
	tween.parallel().tween_property(node, "modulate:a", 0, 0.5).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(node, "scale", Vector2(0.2, 0.2), 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	#await tween.finished
	#await GameManager.instance.waitFor(1.6)
	return tween

func _init():
	if instance == null:
		instance = self
	timer = Timer.new()
	timer.wait_time = 1
	timer.autostart = true
	timer.timeout.connect(on_timer_timeout)
	instance.add_child(timer)
	
	return

func _generate_room_code(length:int = 10) -> String:
	var chars := "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
	var code := ""
	randomize()
	for i in length:
		var idx := randi() % chars.length()
		code += chars[idx]
	return code

func _ready():
	# Ensure dictionaries are initialized (Godot doesn't auto-init typed vars).
	if Peers == null:
		Peers = {}
	if player_list_view == null:
		player_list_view = {}
	_ensure_join_timeout_timer()
	_ensure_panels_list()
	openPanel(0)
	_bind_ingame_chat_expand_behavior()
	_bind_mobile_submit_fallbacks()
	# Always provide a Send button next to the lobby chat input.
	_ensure_lobby_chat_send_button()
	# Allow copy/paste in lobby chat.
	if chat_view:
		chat_view.selection_enabled = true
		chat_view.context_menu_enabled = true
	# Wire language toggles (main menu + HUD) and apply initial language.
	var mm_toggle := _get_main_menu_language_toggle()
	var initial_english := false
	if mm_toggle:
		initial_english = mm_toggle.button_pressed
		if not mm_toggle.toggled.is_connected(_on_language_toggle_toggled):
			mm_toggle.toggled.connect(_on_language_toggle_toggled)
	var hud_toggle := get_node_or_null("GameBoard_Panel/HUD/TranslateToEnglish_CheckButton") as CheckButton
	if hud_toggle and not hud_toggle.toggled.is_connected(_on_language_toggle_toggled):
		hud_toggle.toggled.connect(_on_language_toggle_toggled)
	_set_language_english(initial_english)
	multiplayer.peer_connected.connect(on_player_joined)
	multiplayer.peer_disconnected.connect(on_player_leave)
	multiplayer.connected_to_server.connect(on_server_connected)
	multiplayer.server_disconnected.connect(on_server_disconnect)
	# WebRTC mesh doesn't always trigger connected_to_server like ENet did.
	# Treat NetworkManager's WebRTC connection to host as "server connected".
	var net = get_node("/root/NetworkManager")
	if net and net.has_signal("connected_to_host"):
		net.connected_to_host.connect(on_server_connected)
	return

func _is_mobile_runtime() -> bool:
	# Include touchscreen devices (covers mobile web builds where android/ios features may not be set).
	return OS.has_feature("android") or OS.has_feature("ios") or DisplayServer.is_touchscreen_available()

func _sync_client_nickname_from_ui() -> void:
	# Mobile virtual keyboards often don't emit "text_submitted"; ensure we capture
	# whatever the user typed before they press Join/Create.
	if name_input_line_edit == null or not is_instance_valid(name_input_line_edit):
		name_input_line_edit = get_node_or_null("MainMenu_Panel/Body_Panel/NameInput_LineEdit") as LineEdit
	if name_input_line_edit:
		var t: String = name_input_line_edit.text.strip_edges()
		if not t.is_empty():
			ClientNickName = t
	return

func _bind_mobile_submit_fallbacks() -> void:
	# Fallbacks for mobile where the virtual keyboard "enter/done" may not trigger
	# LineEdit.text_submitted, making name/chat feel broken.
	if not _is_mobile_runtime():
		return

	# Name field: sync nickname when focus leaves the input.
	if name_input_line_edit and not name_input_line_edit.focus_exited.is_connected(_on_name_input_focus_exited):
		name_input_line_edit.focus_exited.connect(_on_name_input_focus_exited)
	return

func _on_name_input_focus_exited() -> void:
	_sync_client_nickname_from_ui()
	return


func _style_lobby_send_button(btn: Button) -> void:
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

func _ensure_lobby_chat_send_button() -> void:
	_ensure_lobby_chat_bound()
	if chat_input == null or not is_instance_valid(chat_input):
		return
	# Create once per scene instance.
	if chat_input.get_node_or_null("SendLobbyChat_Button") != null:
		return
	var btn := Button.new()
	btn.name = "SendLobbyChat_Button"
	_style_lobby_send_button(btn)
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
	chat_input.add_theme_constant_override("text_margin_right", 56)
	chat_input.add_child(btn)
	btn.pressed.connect(_on_lobby_chat_send_pressed)
	return


func _on_lobby_chat_send_pressed() -> void:
	_ensure_lobby_chat_bound()
	if chat_input == null or not is_instance_valid(chat_input):
		return
	var txt: String = chat_input.text.strip_edges()
	if txt.is_empty():
		return
	_on_chat_input_line_edit_text_submitted(txt)
	return


func _on_language_toggle_toggled(toggled_on: bool) -> void:
	_set_language_english(toggled_on)


func _get_main_menu_language_toggle() -> CheckButton:
	# The main menu toggle was moved under Body_Panel; support both paths.
	var t := get_node_or_null("MainMenu_Panel/Body_Panel/TranslateToEnglish_CheckButton") as CheckButton
	if t:
		return t
	return get_node_or_null("MainMenu_Panel/TranslateToEnglish_CheckButton") as CheckButton


func _register_host_in_lobby() -> void:
	# When hosting via WebRTC mesh, the host doesn't get a "connected_to_server"
	# event, so we register ourselves locally so the lobby isn't empty.
	if ClientNickName.strip_edges().is_empty():
		ClientNickName = "Host"
	var host_player := {
		"uniqueID": multiplayer.get_unique_id(),
		"nickname": ClientNickName,
		"color": Color.WHITE.to_html(false),
		"turn_order": 0,
		"ip": get_ip()
	}
	uploadPlayerInformation(host_player)

func openPanel(panelNumber):
	_ensure_panels_list()
	for i in Panels.size():
		if i == panelNumber:
			Panels[i].visible = true
		else:
			Panels[i].visible = false
	return

func _ensure_panels_list() -> void:
	# Safety net: if the exported Panels array isn't assigned in the scene,
	# openPanel() becomes a no-op and the UI won't change (e.g. lobby never opens).
	if Panels != null and Panels.size() > 0:
		# Also prune any stale null entries (can happen after scene edits).
		var cleaned: Array[Panel] = []
		for p in Panels:
			if p != null and is_instance_valid(p):
				cleaned.append(p)
		if cleaned.size() == Panels.size():
			return
		Panels = cleaned
		if Panels.size() > 0:
			return

	# Fallback: populate by known node paths (0=main menu, 1=lobby, 2=game board).
	var mm := get_node_or_null("MainMenu_Panel") as Panel
	var lobby := get_node_or_null("Lobby_Panel") as Panel
	var board := get_node_or_null("GameBoard_Panel") as Panel
	var arr: Array[Panel] = []
	if mm: arr.append(mm)
	if lobby: arr.append(lobby)
	if board: arr.append(board)
	Panels = arr
	return

func on_timer_timeout():
	time_lapsed_seconds+=1
	#print(time_lapsed_seconds)
	return

func become_Host():
	# NOTE:
	# Networking backend has been refactored from ENet to WebRTC.
	# Hosting now goes through NetworkManager, which uses:
	# - WebRTCMultiplayerPeer for actual game transport.
	# - WebSocket (signaling) + Google STUN servers for negotiation.
	#
	# The text in host_address_input_line_edit can be interpreted as a
	# room name / lobby code instead of a raw IP address when using
	# WebRTC with a signaling server.
	RoomCode = _generate_room_code(10)
	print("the room code is: "+RoomCode)
	_set_lobby_code_ui(RoomCode)
	var net = get_node("/root/NetworkManager")
	# Ensure we fully detach from any previous match before hosting again.
	if net and net.has_method("disconnect_from_match"):
		net.disconnect_from_match()
	net.become_host(RoomCode)
	_creating_host_lobby = true
	
	return

func join_as_player_only():
	print("joining as ",  ClientNickName)
	# The string entered in host_address_input_line_edit should match
	# whatever the host used as room identifier with NetworkManager.
	var room: String = host_address_input_line_edit.text.strip_edges().to_upper()
	if room.is_empty():
		room = "default_room"
	_set_lobby_code_ui(room)
	var net = get_node("/root/NetworkManager")
	# Ensure we fully detach from any previous match before joining again.
	if net and net.has_method("disconnect_from_match"):
		net.disconnect_from_match()
	net.join_room(room)
	# Multiplayer peer may not be assigned yet; avoid noisy error spam.
	ID = multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 0
	return

@rpc("any_peer","reliable")
func uploadPlayerInformation(player:Dictionary):
	var is_new := not Peers.has(player.uniqueID)
	var is_bot := _is_bot_peer_dict(player)

	# Host-side: allow reconnecting players to reclaim their old slot during an active match.
	# IMPORTANT: This must run BEFORE the MAX_PLAYERS check, otherwise a reconnect would be rejected as "lobby full".
	if multiplayer.is_server() and is_new and (not is_bot) and Game.instance != null and Game.instance.isActive:
		var reclaim_old_id := _find_reconnect_slot_id(player)
		if reclaim_old_id != -1:
			var ok := _reclaim_disconnected_peer(reclaim_old_id, player)
			if ok:
				# Broadcast updated peer info (new ID) after reclaim.
				broadcastPlayerInfos()
			return
	
	# Host-side: enforce player limit before adding new players (not bots updating their info).
	if multiplayer.is_server() and is_new:
		# Count current players (including bots).
		var current_count := Peers.size()
		if current_count >= MAX_PLAYERS:
			# Reject the join attempt.
			if not is_bot:
				# For human players, show an error modal popup.
				var sender_id := multiplayer.get_remote_sender_id()
				if sender_id != 0:
					show_lobby_full_error.rpc_id(sender_id)
			return
	
	if is_new:
		Peers[player.uniqueID] = player
		add_player_to_list_view(player)
		print("player ip:", player.ip)
	else:
		Peers[player.uniqueID] = player
		player_list_view[player.uniqueID].set_player(player)
	
	if multiplayer.is_server():
		# Lobby join announcement (only once, only in lobby).
		if (not is_bot) and is_new and int(player.uniqueID) != multiplayer.get_unique_id() and (Game.instance == null or not Game.instance.isActive):
			insertTextToChat.rpc(str(player.nickname) + " " + tr("UI_JOINED_LOBBY_SUFFIX"), "SERVER", true)
		# Tell the joining client it can now enter the lobby panel.
		# This guarantees the UI only transitions after the host has actually
		# received and registered the player's info.
		if (not is_bot) and int(player.uniqueID) != multiplayer.get_unique_id():
			confirm_joined_lobby.rpc_id(int(player.uniqueID))
		broadcastPlayerInfos()

	_refresh_start_button_state()
		
	"""if Game.instance.isActive:
		for p in Game.instance.active_players:
			if Game.instance.active_players[p].ip == player.ip and Game.instance.active_players[p].onlineID != player.uniqueID:
				Peers[player.uniqueID].oldID = Game.instance.active_players[p].onlineID
				Game.instance.player_rejoined(player.uniqueID)
				if player.uniqueID == multiplayer.get_unique_id():
					openPanel(2)"""
	return


func _find_reconnect_slot_id(new_player: Dictionary) -> int:
	# Find a disconnected (reserved) slot that matches this joining player.
	# We try nickname+ip first, then fallback to ip only.
	if new_player == null:
		return -1
	var new_nick := str(new_player.get("nickname", "")).strip_edges()
	var new_ip := str(new_player.get("ip", "")).strip_edges()
	if new_nick.is_empty() and new_ip.is_empty():
		return -1

	# Pass 1: nickname + ip.
	for pid in Peers.keys():
		var p: Dictionary = Peers[pid]
		if p == null:
			continue
		if bool(p.get("pending_reconnect", false)) and (not bool(p.get("taken_over", false))) and (not _is_bot_peer_dict(p)):
			if str(p.get("nickname", "")).strip_edges() == new_nick and str(p.get("ip", "")).strip_edges() == new_ip:
				return int(pid)

	# Pass 2: ip only.
	if not new_ip.is_empty():
		for pid in Peers.keys():
			var p2: Dictionary = Peers[pid]
			if p2 == null:
				continue
			if bool(p2.get("pending_reconnect", false)) and (not bool(p2.get("taken_over", false))) and (not _is_bot_peer_dict(p2)):
				if str(p2.get("ip", "")).strip_edges() == new_ip:
					return int(pid)

	return -1


func _reclaim_disconnected_peer(old_id: int, new_player: Dictionary) -> bool:
	# Host-side only. Replaces the disconnected peer entry (old_id) with the newly joining peer_id,
	# then asks Game to remap ownership + turn slot to the new peer.
	if not multiplayer.is_server():
		return false
	if Game.instance == null or not Game.instance.isActive:
		return false
	if not Peers.has(old_id):
		return false
	if new_player == null or not new_player.has("uniqueID"):
		return false
	var new_id := int(new_player.uniqueID)
	if new_id == old_id:
		# Same ID reappeared; treat as connected again.
		Peers[old_id].pending_reconnect = false
		Peers[old_id].isConnected = true
		if Game.instance.has_method("host_on_player_reconnected_same_id"):
			Game.instance.host_on_player_reconnected_same_id(old_id)
		return true

	# If this slot already got taken over by a CPU, don't allow reclaim.
	if bool(Peers[old_id].get("taken_over", false)):
		# Still let the joining client enter the game board so they can see the match + popup,
		# but they won't control the slot anymore.
		all_peers_load_board.rpc_id(new_id)
		show_cpu_takeover_popup.rpc_id(new_id, str(Peers[old_id].get("nickname", "Player")))
		return false

	# Snapshot BEFORE broadcasting removal: removePeer() is call_local and would erase it on host too.
	var old_dict: Dictionary = Peers[old_id]
	# Tell everyone to remove the old peer entry (so clients don't keep a stale key around).
	removePeer.rpc(old_id)
	var reclaimed := old_dict.duplicate(true)
	reclaimed.uniqueID = new_id
	reclaimed.ip = new_player.get("ip", reclaimed.get("ip", ""))
	# Keep the old nickname + color + turn order, so it's clearly the same player slot.
	reclaimed.nickname = old_dict.get("nickname", new_player.get("nickname", ""))
	reclaimed.color = old_dict.get("color", new_player.get("color", Color.WHITE.to_html(false)))
	reclaimed.turn_order = old_dict.get("turn_order", 0)
	reclaimed.isConnected = true
	reclaimed.pending_reconnect = false
	reclaimed.oldID = old_id

	Peers.erase(old_id)
	Peers[new_id] = reclaimed

	# Rebuild lobby list entry for the new peer_id (clients will do this via broadcastPlayerInfos).
	add_player_to_list_view(reclaimed)

	# IMPORTANT: Rejoiners might still be in main menu/lobby; force-load the board panel.
	# This will call Game.instance.initialize() + openPanel(2) on that client.
	all_peers_load_board.rpc_id(new_id)

	# Ask Game to remap ownership/state from old_id -> new_id.
	if Game.instance.has_method("player_rejoined"):
		Game.instance.player_rejoined(new_id)
	return true

@rpc("any_peer","reliable", "call_local")
func update_player_property(id:int, property:String, value):
	Peers[id][property] = value
	return

func broadcastPlayerInfos():
	for peer in Peers:
		uploadPlayerInformation.rpc(Peers[peer])
	return

@rpc("authority", "call_local", "reliable")
func show_lobby_full_error() -> void:
	# Show an error modal popup when a client tries to join a full lobby.
	# Find the main menu panel as parent (or use root if not found).
	var parent := get_node_or_null("MainMenu_Panel") as Control
	if parent == null:
		parent = self
	# Translate the message on the client side (each client may have different language settings).
	var message := tr("UI_LOBBY_FULL")
	show_error_modal(parent, message)
	return
 
func add_player_to_list_view(player:Dictionary):
	var player_panel = player_list_view_CONTENT_PANEL.instantiate() as LobbyPlayerPanelHandler
	player_list_view_panel.add_child(player_panel)
	player_list_view[player.uniqueID] = player_panel
	player_panel.set_player(player)
	if player["uniqueID"] == multiplayer.get_unique_id():
		player_panel.highlight_as_own()
	return

func remove_player_from_list(uniqueID):
	if !player_list_view.has(uniqueID):
		return
	var panel = player_list_view[uniqueID] as Node
	player_list_view.erase(uniqueID)
	panel.queue_free()
	print("panel remove from list")
	return

func on_player_joined(id:int):
	print("player joined ", id)
	# NOTE:
	# `peer_connected` can fire before the host receives/registers the player's info via
	# `uploadPlayerInformation()`. During reconnects this is common, and accessing
	# `Peers[id]` will crash with "Out of bounds get index ...".
	if Peers == null or not Peers.has(id):
		_on_player_joined_wait_for_peer_info(id)
		return

	# Reconnect / reclaim logic is handled in `uploadPlayerInformation()` now.
	# Don't force-unpause here; Game will unpause after successful reclaim (or CPU takeover).
	return


func _on_player_joined_wait_for_peer_info(id: int, retries: int = 40) -> void:
	_on_player_joined_wait_for_peer_info_impl.call_deferred(id, retries)


func _on_player_joined_wait_for_peer_info_impl(id: int, retries: int) -> void:
	await _on_player_joined_wait_for_peer_info_coroutine(id, retries)


func _on_player_joined_wait_for_peer_info_coroutine(id: int, retries: int) -> void:
	var remaining := retries
	while remaining > 0 and (Peers == null or not Peers.has(id)):
		remaining -= 1
		await get_tree().create_timer(0.05).timeout
	# If the peer info arrived, we don't need to do anything else here; uploadPlayerInformation()
	# handles both lobby flow and in-game reconnect reclaim.
	return

func on_player_leave(id:int):
	print("player %s left" %id)
	# Safety: peer may not exist if they were rejected before being added (e.g., lobby full).
	if not Peers.has(id):
		# Still try to clean up any UI references.
		remove_player_from_list(id)
		_refresh_start_button_state()
		return
	
	# During an active match, don't delete the peer entry; reserve their slot for a short grace period.
	# This allows the player to rejoin with a new peer_id and reclaim their turn/territories.
	if Game.instance != null and Game.instance.isActive:
		Peers[id].isConnected = false
		Peers[id].pending_reconnect = true
		Peers[id].disconnect_time_ms = Time.get_ticks_msec()
		# Host triggers the pause + 30s grace timer and broadcasts state to all.
		if multiplayer.is_server() and Game.instance.has_method("host_on_player_disconnected"):
			Game.instance.host_on_player_disconnected(id)
		_refresh_start_button_state()
		return
	
	var peer_nickname := "Unknown"
	if Peers.has(id) and Peers[id].has("nickname"):
		peer_nickname = str(Peers[id].nickname)
	insertTextToChat("[DISCONESSO]:" + peer_nickname, "SERVER", false)
	
	if Peers.has(id):
		Peers[id].isConnected = false
	remove_player_from_list(id)
	Peers.erase(id)
	_refresh_start_button_state()
	return


@rpc("authority", "call_local", "reliable")
func show_cpu_takeover_popup(disconnected_player_name: String) -> void:
	# Closable popup shown to all clients when a CPU takes over for a disconnected player.
	var parent := get_node_or_null("GameBoard_Panel/HUD") as Control
	if parent == null:
		parent = self
	var nm := disconnected_player_name.strip_edges()
	if nm.is_empty():
		nm = "Player"
	show_error_modal(parent, "A CPU has taken the place of %s." % nm)
	return

func on_server_connected():
	print(ClientNickName + ": on server connected...")
	if ClientNickName.strip_edges().is_empty():
		ClientNickName = "Pagliaccio"
	if ClientNickName.contains("Sharmean") or ClientNickName.contains("Sharmin"):
		ClientNickName = "Paradise Flower"
	var player = {"uniqueID":multiplayer.get_unique_id(), "nickname":ClientNickName, "color":Color.WHITE.to_html(false),"turn_order":0, "ip":get_ip()}
	# WebRTC mesh can fire "connected" before peer 1 is registered for RPCs.
	# Avoid noisy "unknown peer ID: 1" by waiting until the host peer exists.
	_send_player_info_when_host_ready(player)
	# IMPORTANT:
	# Don't open the lobby panel here; wait until the host confirms it has
	# received our player info. This avoids "faking" a join.
	return


func _send_player_info_when_host_ready(player: Dictionary, retries: int = 40) -> void:
	_call_send_player_info_when_host_ready(player, retries)


@warning_ignore("unused_parameter")
func _call_send_player_info_when_host_ready(player: Dictionary, retries: int) -> void:
	# Wrapper to allow awaiting without turning on_server_connected into a coroutine.
	_send_player_info_when_host_ready_async(player, retries)


func _send_player_info_when_host_ready_async(player: Dictionary, retries: int) -> void:
	_send_player_info_when_host_ready_impl.call_deferred(player, retries)


@warning_ignore("unused_parameter")
func _send_player_info_when_host_ready_impl(player: Dictionary, retries: int) -> void:
	await _send_player_info_when_host_ready_coroutine(player, retries)


func _send_player_info_when_host_ready_coroutine(player: Dictionary, retries: int) -> void:
	var remaining := retries
	while remaining > 0:
		var peers: PackedInt32Array = multiplayer.get_peers()
		if peers.has(1):
			uploadPlayerInformation.rpc_id(1, player)
			return
		remaining -= 1
		await get_tree().create_timer(0.05).timeout
	# If we get here, we never observed peer 1; don't spam errors.
	push_warning("[GameManager] Host peer (1) never became available for RPC; player info not sent.")


@rpc("authority","reliable","call_local")
func confirm_joined_lobby():
	# Host confirms it received our player info and registered us.
	_set_joining_ui(false)
	if _join_timeout_timer:
		_join_timeout_timer.stop()
	if Game.instance.isActive:
		openPanel(2)
		return
	openPanel(1)
	initializeLobbyPanel()
	return
	
func on_server_disconnect():
	#Game.instance.isActive = false
	_set_joining_ui(false)
	if _join_timeout_timer:
		_join_timeout_timer.stop()
	# When host goes away, clients must fully reset networking + UI to allow joining a new lobby.
	var net = get_node_or_null("/root/NetworkManager")
	if net and net.has_method("disconnect_from_match"):
		net.disconnect_from_match()
	_starting_in_progress = false
	exit_game()
	return

@rpc("authority","reliable")
func ask_if_active():
	
	return
	
@rpc("any_peer","reliable")
func set_game_status(isActive:bool):
	Game.instance.isActive = isActive
	return

func initializeLobbyPanel():
	_ensure_lobby_chat_bound()
	for node in player_list_view_panel.get_children():
		node.queue_free()
	player_list_view.clear()
	# Ensure host is present in Peers so lobby isn't empty on the host.
	if _is_host_authority():
		var host_id := multiplayer.get_unique_id()
		if Peers == null:
			Peers = {}
		if not Peers.has(host_id):
			if ClientNickName.strip_edges().is_empty():
				ClientNickName = "Host"
			Peers[host_id] = {
				"uniqueID": host_id,
				"nickname": ClientNickName,
				"color": Color.WHITE.to_html(false),
				"turn_order": 0,
				"ip": get_ip()
			}
	for id in Peers:
		add_player_to_list_view(Peers[id])
	# Only host resets lobby chat on new lobby creation.
	# Clients may have already received lobby messages (room code / join lines)
	# before confirm_joined_lobby opens the panel; don't wipe them.
	if _is_host_authority() and chat_view:
		chat_view.text = ""
	start_button.visible = _is_host_authority()
	kick_toggle_button.visible = _is_host_authority()
	_starting_in_progress = false
	_refresh_start_button_state()
	_apply_ui_translations()
	if _is_host_authority():
		# Show room/lobby code in chat (WebRTC signaling room id), instead of local IP.
		var code: String = ""
		if RoomCode != null and str(RoomCode).strip_edges() != "":
			code = str(RoomCode).strip_edges()
		else:
			code = host_address_input_line_edit.text.strip_edges()
		if code == "":
			code = "default_room"
		_set_lobby_code_ui(code)
		insertTextToChat(tr("UI_ROOM_CODE_PREFIX") + " " + str(code), "SERVER", true)
	return

@rpc("any_peer","reliable")
func StartGame():
	#initiate Dice roll
	# Spam-safe: ignore duplicate start requests.
	if multiplayer.is_server() and _starting_in_progress:
		return
	if multiplayer.is_server():
		_starting_in_progress = true
		# Lobby announcement (aesthetic)
		insertTextToChat.rpc(tr("UI_GAME_STARTING"), "SERVER", true)
	start_button.disabled = true
	if multiplayer.is_server():
		assignTurnNumber()
		assignColors()
		await waitFor(2)
		all_peers_load_board.rpc()
	return

@rpc("any_peer","call_local","reliable")
func all_peers_load_board():
	#Game.instance = Game.new()
	Game.instance.initialize()
	openPanel(2)
	$GameBoard_Panel/HUD/DiceBattle_Panel.visible = false
	$GameBoard_Panel/HUD/Cards_window_HBoxContainer.visible = false
	return

func assignTurnNumber():
	var a:Array
	for i in Peers.size():
		a.append(i+1)
	a.shuffle()
	print(a)
	for id in Peers:
		Peers[id].turn_order = a.pop_front()
		uploadPlayerInformation(Peers[id])
	broadcastPlayerInfos()
	return

func assignColors():
	var colors = available_colors.duplicate()
	colors.shuffle()
	for player in Peers:
		Peers[player].color = colors.pop_back().to_html(false)
		uploadPlayerInformation(Peers[player])
	broadcastPlayerInfos()
	return

func waitFor(seconds):
	await get_tree().create_timer(seconds).timeout
	print("wait for ",seconds," seconds is done")
	return

func _on_name_input_line_edit_text_changed(new_text):
	ClientNickName = new_text
	return

func _on_create_match_button_pressed():
	_sync_client_nickname_from_ui()
	become_Host()
	openPanel(1)
	# Defer lobby initialization until multiplayer peer exists (prevents get_unique_id errors,
	# and ensures chat/room code prints reliably).
	call_deferred("_wait_for_mp_peer_and_init_host_lobby", 120)
	return

func get_ip()->String:
	var addresses = IP.get_local_addresses()
	for addr in addresses:
		if addr.begins_with("192.") or addr.begins_with("10.") or addr.begins_with("172."):
			return addr  # Returns the first local network IP
	return "No network IP found"

func _on_join_button_pressed():
	if _joining_in_progress:
		return
	_sync_client_nickname_from_ui()
	_set_joining_ui(true)
	if _join_timeout_timer:
		_join_timeout_timer.start()
	join_as_player_only()
	return

func _on_copy_code_button_pressed() -> void:
	# Browser clipboard writes require a user gesture; a button press qualifies.
	var code := ""
	var net := get_node_or_null("/root/NetworkManager")
	if net != null:
		# Prefer the canonical room_id actually used for signaling.
		code = str(net.get("room_id"))
	if code.strip_edges().is_empty():
		code = str(RoomCode)
	if code.strip_edges().is_empty() and host_address_input_line_edit:
		code = host_address_input_line_edit.text.strip_edges().to_upper()
	code = code.strip_edges()
	if code.is_empty():
		return
	_try_copy_to_system_clipboard(code)
	# Local-only hint (no RPC): if browser blocks clipboard, selection makes manual copy easy.
	if chat_view:
		insertTextToChat("[color=gray]%s[/color]" % tr("UI_COPIED_TO_CLIPBOARD"), "SERVER", true)
	print("[GameManager] Copied lobby code: %s" % code)
	return

func exit_game():
	toggle_bg_music(false)
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
	Game.instance.isActive = false
	Peers.clear()
	_ensure_lobby_chat_bound()
	if chat_view:
		chat_view.text = ""
	
	openPanel(0)
	return

func _on_exit_button_pressed():
	newModal(self, tr("UI_EXIT_MATCH_CONFIRM"), exit_game)
	return

func _on_chat_input_line_edit_text_submitted(new_text):
	# Host-authoritative chat (star topology):
	# clients send to host, host broadcasts to all.
	_ensure_lobby_chat_bound()
	if new_text.strip_edges() == "":
		return
	if _is_host_authority():
		_submit_chat_host(multiplayer.get_unique_id(), new_text, ClientNickName, true)
	else:
		request_chat_message.rpc_id(1, new_text, ClientNickName, true)
	chat_input.text = ""
	return


@rpc("any_peer", "reliable")
func request_chat_message(new_text: String, nickname: String, isLobbyChat: bool) -> void:
	# Only host should rebroadcast.
	if not _is_host_authority():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id == 0:
		sender_id = multiplayer.get_unique_id()
	_submit_chat_host(sender_id, new_text, nickname, isLobbyChat)

func _submit_chat_host(sender_id: int, new_text: String, nickname: String, isLobbyChat: bool) -> void:
	# Host-only entry point for chat submission.
	# Intercepts debug commands so they don't get broadcast to all players.
	if _try_handle_host_lobby_command(sender_id, new_text, isLobbyChat):
		return
	if _try_handle_debug_command(sender_id, new_text, isLobbyChat):
		return
	# call_local: this will also print for the host immediately.
	insertTextToChat.rpc(new_text, nickname, isLobbyChat)
	return


func _try_handle_host_lobby_command(sender_id: int, new_text: String, isLobbyChat: bool) -> bool:
	# Host-only lobby commands (allowed in release builds).
	if not _is_host_authority():
		return false
	if not isLobbyChat:
		return false
	var raw := str(new_text).strip_edges()
	if raw.is_empty() or not raw.begins_with("/"):
		return false
	var cmdline := raw.substr(1, raw.length()).strip_edges()
	if cmdline.is_empty():
		return true
	var parts := cmdline.split(" ", false)
	var cmd := parts[0].to_lower()

	var reply := ""
	match cmd:
		"addbot", "addcpu", "bot":
			if Game.instance != null and Game.instance.isActive:
				reply = "Bots can only be added before starting the match."
			else:
				# Check player limit before adding bot.
				var current_count := Peers.size() if Peers != null else 0
				if current_count >= MAX_PLAYERS:
					reply = tr("UI_LOBBY_FULL")
				else:
					var bot_name := ""
					if parts.size() >= 2:
						# Keep spaces in bot name.
						bot_name = cmdline.substr(cmd.length(), cmdline.length()).strip_edges()
					if bot_name.is_empty():
						bot_name = "CPU"
					var bot_id := _alloc_bot_id()
					var bot_player := {
						"uniqueID": bot_id,
						"nickname": bot_name,
						"color": Color.WHITE.to_html(false),
						"turn_order": 0,
						"ip": "BOT",
						"isBot": true
					}
					uploadPlayerInformation(bot_player)
					# Let everyone know a CPU was added.
					insertTextToChat.rpc("[color=gray]Added computer player: %s[/color]" % bot_name, "SERVER", true)
					return true
		"rmbot", "removebot", "rmcpu":
			if Game.instance != null and Game.instance.isActive:
				reply = "Bots can only be removed before starting the match."
			else:
				var bots: Array[int] = []
				if Peers != null:
					for id in Peers.keys():
						var p: Dictionary = Peers[id]
						if _is_bot_peer_dict(p):
							bots.append(int(id))
				if bots.is_empty():
					reply = "No bots in lobby."
				else:
					# Remove the most recently allocated (highest id).
					bots.sort()
					var victim_id := int(bots.back())
					var victim_name := str(Peers[victim_id].nickname) if Peers.has(victim_id) else "CPU"
					removePeer(victim_id)
					removePeer.rpc(victim_id)
					insertTextToChat.rpc("[color=gray]Removed computer player: %s[/color]" % victim_name, "SERVER", true)
					return true
		"bots":
			var names: Array[String] = []
			if Peers != null:
				for id in Peers.keys():
					var p: Dictionary = Peers[id]
					if _is_bot_peer_dict(p):
						names.append(str(p.nickname))
			reply = "Bots: %s" % (", ".join(names) if not names.is_empty() else "(none)")
		_:
			return false

	if not reply.is_empty():
		insertTextToChat.rpc_id(sender_id, "[color=gray]%s[/color]" % reply, "SERVER", true)
	return true

func _try_handle_debug_command(sender_id: int, new_text: String, isLobbyChat: bool) -> bool:
	# IMPORTANT:
	# - Only runs on host
	# - Only in debug builds
	# - Commands are NOT broadcast to chat (prevents leaking into public builds)
	if not _is_host_authority():
		return false
	if not OS.is_debug_build():
		return false
	var raw := str(new_text).strip_edges()
	if raw.is_empty() or not raw.begins_with("/"):
		return false
	var cmdline := raw.substr(1, raw.length()).strip_edges()
	if cmdline.is_empty():
		return true
	var parts := cmdline.split(" ", false)
	var cmd := parts[0].to_lower()

	var reply := ""
	var tn_for_sender: int = -1
	if Peers != null and Peers.has(sender_id):
		# Peers values are objects with turn_order.
		tn_for_sender = int(Peers[sender_id].turn_order)
	match cmd:
		"help":
			reply = "Cheats: /finish (set your reinforcements to 0), /autofill (spend all reinforcements), /setreinf N, /addcard N, /eliminate TN"
		"autofill":
			if Game.instance == null or not Game.instance.isActive:
				reply = "No active match."
			elif tn_for_sender == -1:
				reply = "Player not found."
			elif tn_for_sender != int(Game.instance.current_turn_number):
				reply = "You can only /autofill on your own turn."
			else:
				var remaining: int = int(Game.instance.active_players[tn_for_sender].reinforcements)
				if remaining <= 0:
					reply = "No reinforcements to spend."
				else:
					var terrs: Array = Game.instance.active_players[tn_for_sender].territories.duplicate()
					if terrs.is_empty():
						reply = "No territories to reinforce."
					else:
						terrs.shuffle()
						var tcount: int = terrs.size()
						var base_amt: int = int(float(remaining) / float(tcount))
						var extra: int = int(remaining % tcount)
						for i in range(tcount):
							var amt: int = base_amt + (1 if i < extra else 0)
							if amt <= 0:
								continue
							var cp_name: String = str(terrs[i])
							# Bypass host-side reinforce rate limit by applying the local action once per territory
							# and broadcasting the action to all peers (clients will run _reinforce_local).
							Game.instance._reinforce_local(cp_name, amt)
							Game.instance.Reinforce.rpc(cp_name, amt)
						reply = "Autofill placed %d reinforcements." % remaining
		"finish", "skip", "skipreinf", "finishreinf":
			if Game.instance == null or not Game.instance.isActive:
				reply = "No active match."
			elif Game.instance.is_initial_phase:
				reply = "Not available during initial placement."
			else:
				if tn_for_sender == -1:
					reply = "Player not found."
				elif tn_for_sender != int(Game.instance.current_turn_number):
					reply = "You can only /finish on your own turn."
				else:
					Game.instance.update_player_property(tn_for_sender, "reinforcements", 0)
					reply = "Reinforcements set to 0."
		"setreinf":
			if parts.size() < 2:
				reply = "Usage: /setreinf N"
			elif Game.instance == null or not Game.instance.isActive:
				reply = "No active match."
			else:
				var n := int(parts[1])
				n = max(n, 0)
				if tn_for_sender == -1:
					reply = "Player not found."
				else:
					Game.instance.update_player_property(tn_for_sender, "reinforcements", n)
					reply = "Reinforcements set to %d." % n
		"addcard":
			if parts.size() < 2:
				reply = "Usage: /addcard N"
			elif Game.instance == null or not Game.instance.isActive:
				reply = "No active match."
			else:
				var amount: int = int(parts[1])
				if amount < 0:
					amount = 0
				if tn_for_sender == -1:
					reply = "Player not found."
				else:
					for i in amount:
						Game.instance.take_card(tn_for_sender)
					reply = "Added %d card(s)." % amount
		"eliminate":
			if parts.size() < 2:
				reply = "Usage: /eliminate TN"
			elif Game.instance == null or not Game.instance.isActive:
				reply = "No active match."
			else:
				Game.instance.eliminate_player(int(parts[1]))
				reply = "Eliminate executed."
		_:
			reply = "Unknown command. Try /help"

	if not reply.is_empty():
		# Reply only to the sender (avoids spamming everyone).
		insertTextToChat.rpc_id(sender_id, "[color=gray]%s[/color]" % reply, "SERVER", isLobbyChat)
	return true

@rpc("any_peer", "call_local","reliable")
func insertTextToChat(new_text:String, nickname:String, isLobbyChat):
	var chatBox
	var nickColor
	_ensure_lobby_chat_bound()

	match nickname:
		"GIOCO":
			nickColor = Color.ROSY_BROWN.to_html(false)
		"SERVER":
			nickColor = Color.AQUA.to_html(false)
	for peer in Peers.values():
		if peer.nickname == nickname:
			nickColor = peer.color
			
	if not isLobbyChat:
		chatBox = Game.instance.in_game_chat_view
	else:
		chatBox = chat_view
	if chatBox == null or not is_instance_valid(chatBox):
		push_warning("[GameManager] Chat box missing; message dropped: %s" % new_text)
		return

	# Make player-name colors readable on dark chat backgrounds.
	# Special-case "black" players: keep the name black but add a white outline so it remains readable.
	var raw_color_s := str(nickColor).strip_edges()
	if raw_color_s.is_empty():
		raw_color_s = Color.WHITE.to_html(false)
	if not raw_color_s.begins_with("#"):
		raw_color_s = "#" + raw_color_s
	var raw_c := Color.from_string(raw_color_s, Color.WHITE)
	var lum := (0.2126 * raw_c.r) + (0.7152 * raw_c.g) + (0.0722 * raw_c.b)
	var nick_bbcode: String
	if lum <= 0.08:
		# Near-black: outline in white, keep fill black for identity.
		nick_bbcode = "[outline_size=6][outline_color=#ffffff][color=#000000]%s[/color][/outline_color][/outline_size]" % nickname
	else:
		var safe_nick_color := _chat_safe_name_color(raw_color_s)
		nick_bbcode = "[color=%s]%s[/color]" % [safe_nick_color, nickname]

	chatBox.text = str(chatBox.text, "[", Time.get_time_string_from_system(), "]|[", nick_bbcode, "]:  ", new_text, "\n")
	return


func _chat_safe_name_color(html_rgb: String) -> String:
	# Returns an HTML RGB string guaranteed to have a minimum brightness so it
	# doesn't blend into the chat background (e.g., black players).
	var s := html_rgb.strip_edges()
	if s.is_empty():
		return Color.WHITE.to_html(false)
	if not s.begins_with("#"):
		s = "#" + s
	var c := Color.from_string(s, Color.WHITE)
	# Relative luminance (approx, in sRGB space). Good enough for UI contrast.
	var lum := (0.2126 * c.r) + (0.7152 * c.g) + (0.0722 * c.b)
	if lum < 0.35:
		# Lift dark colors toward white but keep the hue identity.
		c = c.lerp(Color.WHITE, 0.70)
	return c.to_html(false)

func get_player_nickname_by_tn(turn_number) -> String:
	# Safe lookup: during reconnect/takeover there may be a short window where
	# active_players points to an ID not yet present in Peers.
	if Game.instance == null or Game.instance.active_players == null:
		return "Player"
	if not Game.instance.active_players.has(turn_number):
		return "Player"
	var pstate: Dictionary = Game.instance.active_players[turn_number]
	var pid := int(pstate.get("onlineID", 0))
	if Peers != null and Peers.has(pid) and Peers[pid].has("nickname"):
		return str(Peers[pid].nickname)
	# Fallback to cached per-turn nickname.
	if pstate.has("nickname"):
		return str(pstate.nickname)
	return "Player"

func get_player_nickname_by_id(uniqueID) -> String:
	if Peers == null:
		return "Player"
	var id := int(uniqueID)
	if Peers.has(id) and Peers[id].has("nickname"):
		return str(Peers[id].nickname)
	return "Player"

func _on_start_button_pressed():
	if not multiplayer.is_server():
		return
	if _starting_in_progress:
		return
	StartGame()

func toggle_bg_music(toggle):
	if toggle:
		$BG_Music_AudioStreamPlayer2D.seek(randf_range(0, 314))
		$BG_Music_AudioStreamPlayer2D.play()
		$BG_Music_AudioStreamPlayer2D.finished.connect(func():$BG_Music_AudioStreamPlayer2D.play())
	else:
		$BG_Music_AudioStreamPlayer2D.stop()
		for c in $BG_Music_AudioStreamPlayer2D.finished.get_connections():
			$BG_Music_AudioStreamPlayer2D.finished.disconnect(c.callable)
	return

func play_ui_sound(stream, instance_audio=false):
	if instance_audio == true:
		var audio_player = AudioStreamPlayer2D.new()
		audio_player.stream = load(stream)
		add_child(audio_player)
		audio_player.play()
		audio_player.finished.connect(func():audio_player.queue_free())
	else:
		ui_audio_player.stream = load(stream)
		ui_audio_player.play()
