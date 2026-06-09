extends Node

## NetworkManager
## --------------
## Central place for all networking concerns.
## This refactors the project away from ENet and towards WebRTC for the
## actual game transport, and WebSocket for out-of-band signaling.
##
## IMPORTANT:
## - WebRTC itself does NOT define how signaling works. You must run a
##   compatible WebSocket signaling server that forwards JSON messages
##   between peers (typically grouped by a room / match ID).
## - This script implements the WebRTC peer and the typical Godot-side
##   signaling handlers (offers / answers / ICE candidates).
## - You will need to adapt the exact JSON protocol to the signaling
##   server you decide to use. The current code uses simple, explicit
##   fields and is heavily commented.
##
## STUN / TURN:
## - Google offers free public STUN servers, commonly used with WebRTC.
## - Google does NOT provide free public TURN (relay) servers; for TURN
##   you must configure your own or use a third‑party service.

const DEFAULT_SIGNALING_URL := "wss://YOUR_SIGNALING_SERVER_URL_HERE" # Legacy, kept for reference

## Firebase Realtime Database base URL used as a simple signaling bus.
## Messages are pushed under:  SIGNALING_BASE_URL/rooms/<room_id>/messages.json
const SIGNALING_BASE_URL := "https://ritthiko-signaling-default-rtdb.europe-west1.firebasedatabase.app/"

## Firebase Anonymous Auth (required when RTDB rules use auth != null).
## NOTE: Firebase Web API key is not a secret.
const FIREBASE_WEB_API_KEY := "AIzaSyD3s9aVFWKKdxjv1mf9xLaT_B5Be7pSMC8"

## Native WebRTC backend (desktop/mobile) is provided via GDExtension.
## If this file is missing / not loaded, WebRTCPeerConnection may appear
## to work (create_offer returns OK) but never emits SDP/ICE signals.
const WEBRTC_GDEXT_PATH := "res://addons/webrtc/webrtc.gdextension"

## Logging
## -------
## Keep browser console clean in release exports. By default, only debug builds
## log verbose/internal details (tokens, signaling JSON, HTTP bodies/headers).
var DEBUG_LOGS: bool = OS.is_debug_build()

func _dlog(msg) -> void:
	if DEBUG_LOGS:
		print(msg)

func _dwarn(msg) -> void:
	if DEBUG_LOGS:
		push_warning(msg)

signal connected_to_host

## WebRTC ICE configuration.
## Uses Google's public STUN servers for NAT traversal.
##
## TURN:
## - Some networks (CGNAT / UDP blocked) require TURN relay to connect reliably.
## - Hardcoding TURN creds here is the simplest approach, but it means anyone can
##   reuse your TURN server if they extract the credentials from the build.
## - If you want to avoid shipping the password in the repo/build, set the env var:
##     RITTHIKO_TURN_PASSWORD
##   (in exports, you can also inject env vars via your launcher/host.)
##
## You can still override the full ICE config via env var JSON:
##   RITTHIKO_ICE_CONFIG_JSON
const DEFAULT_ICE_CONFIG := {
	"iceServers": [
		{
			"urls": [
				"stun:stun.l.google.com:19302",
				"stun:stun1.l.google.com:19302",
				"stun:stun2.l.google.com:19302",
				"stun:stun3.l.google.com:19302",
				"stun:stun4.l.google.com:19302"
			]
		}
	]
}

var _ice_config: Dictionary = {}

# Default TURN settings (edit if your server changes).
const _TURN_USERNAME := "ritthiko"
const _TURN_URLS := [
	"turn:2.233.91.41:3478?transport=udp",
	"turn:2.233.91.41:3478?transport=tcp",
]
const _TURN_PASSWORD := "veryStrongPassword"

@export var websocket_url = "wss://echo.websocket.org"

## Public state
var signaling_url: String = DEFAULT_SIGNALING_URL
var is_host: bool = false
var room_id: String = ""
var my_id: int = 0
var my_token: String = "" # temporary identity for signaling before numeric ID is assigned

## Internal
var _http_send: HTTPRequest
var _http_poll: HTTPRequest
var _http_auth: HTTPRequest
var _http_room_meta: HTTPRequest
var _poll_timer: Timer
var _is_polling: bool = false
var _seen_message_ids: Dictionary = {} # firebase_key: true

var _webrtc_mp: WebRTCMultiplayerPeer
var _peer_connections: Dictionary = {} # peer_id: WebRTCPeerConnection
var _webrtc_poll_timer: Timer
var _webrtc_poll_tick_count: int = 0
var _webrtc_poll_via_process: bool = true # fallback: poll in _process while connections exist
var _webrtc_gdext: GDExtension
var _connected_to_host_emitted: bool = false
var _added_peers_to_mp: Dictionary = {} # peer_id: true

# Optional keepalive so NAT mappings don't expire during low-traffic gameplay.
# This uses regular Godot multiplayer RPC (over WebRTCMultiplayerPeer) and does NOT touch
# raw WebRTC data channels (which are used internally by WebRTCMultiplayerPeer).
@export var enable_keepalive: bool = true
@export var keepalive_interval_s: float = 2.5
@export var keepalive_stale_warn_s: float = 15.0
var _keepalive_timer: Timer
var _last_keepalive_seen_ms: Dictionary = {} # peer_id -> int(ms)

# Host-side peer ID assignment
var _next_peer_id: int = 2
var _token_to_peer_id: Dictionary = {} # token: peer_id
var _warned_missing_conn_state_changed: bool = false
var _warned_missing_create_answer: bool = false

# Signaling send queue (HTTPRequests cannot overlap).
var _signaling_send_queue: Array[Dictionary] = []
var _signaling_send_in_flight: bool = false

# Room meta send queue (separate from signaling to avoid contention).
var _room_meta_queue: Array[Dictionary] = [] # { "room": String, "patch": Dictionary }
var _room_meta_in_flight: bool = false

# Firebase auth state
var _firebase_id_token: String = ""
var _firebase_refresh_token: String = ""
var _firebase_token_expiry_unix: float = 0.0
var _firebase_auth_in_flight: bool = false
var _firebase_auth_waiters: Array[Callable] = []
var _firebase_next_auth_retry_unix: float = 0.0
var _firebase_auth_backoff_sec: float = 1.0
var _firebase_last_auth_error: String = ""

# Quit handling: allow a brief grace period to flush room meta close on host.
var _quit_close_in_progress: bool = false

func _firebase_extract_error_message(body_text: String) -> String:
	# Firebase errors look like: {"error":{"message":"OPERATION_NOT_ALLOWED", ...}}
	var parsed: Variant = JSON.parse_string(body_text)
	if typeof(parsed) == TYPE_DICTIONARY:
		var err_obj: Variant = parsed.get("error", null)
		if typeof(err_obj) == TYPE_DICTIONARY:
			var msg: String = str(err_obj.get("message", "")).strip_edges()
			if not msg.is_empty():
				return msg
	return ""

func _disable_http_gzip(req: HTTPRequest) -> void:
	# HTML5 exports can hit gzip decode issues depending on host/CDN.
	# Prefer uncompressed responses for Firebase REST calls.
	if req == null:
		return
	for p in req.get_property_list():
		if typeof(p) == TYPE_DICTIONARY and str(p.get("name", "")) == "accept_gzip":
			req.accept_gzip = false
			return

func _init() -> void:
	# HTTP nodes and polling timer are created in _ready() when the node
	# is in the scene tree (required for HTTPRequest).
	return

func _ready() -> void:
	# Ensure native WebRTC backend is available on desktop by loading the
	# webrtc-native GDExtension (installed under addons/webrtc).
	# On Web exports, browsers provide WebRTC; webrtc-native is not used.
	if OS.has_feature("web"):
		pass
	elif ResourceLoader.exists(WEBRTC_GDEXT_PATH):
		_webrtc_gdext = load(WEBRTC_GDEXT_PATH)
		if _webrtc_gdext == null:
			push_error("[NetworkManager] Failed to load WebRTC GDExtension: %s" % WEBRTC_GDEXT_PATH)
		else:
			_dlog("[NetworkManager] Loaded WebRTC GDExtension: %s" % WEBRTC_GDEXT_PATH)
	else:
		push_warning("[NetworkManager] Missing WebRTC GDExtension at %s. Native WebRTC will not work without webrtc-native." % WEBRTC_GDEXT_PATH)

	# HTTPRequest for sending signaling messages (POST).
	_http_send = HTTPRequest.new()
	add_child(_http_send)
	_disable_http_gzip(_http_send)
	_http_send.request_completed.connect(_on_http_send_completed)

	# HTTPRequest for polling signaling messages (GET).
	_http_poll = HTTPRequest.new()
	add_child(_http_poll)
	_disable_http_gzip(_http_poll)
	_http_poll.request_completed.connect(_on_http_poll_completed)

	# HTTPRequest for Firebase auth (POST). Separate from signaling requests.
	_http_auth = HTTPRequest.new()
	add_child(_http_auth)
	_disable_http_gzip(_http_auth)

	# HTTPRequest for room meta updates (PATCH).
	_http_room_meta = HTTPRequest.new()
	add_child(_http_room_meta)
	_disable_http_gzip(_http_room_meta)
	_http_room_meta.request_completed.connect(_on_http_room_meta_completed)

	# Timer that periodically polls the Firebase RTDB room path.
	_poll_timer = Timer.new()
	_poll_timer.wait_time = 1.0
	_poll_timer.one_shot = false
	_poll_timer.autostart = false
	_poll_timer.timeout.connect(_on_poll_timer_timeout)
	add_child(_poll_timer)

	# Dedicated fast timer for WebRTC peer connection polling.
	# WebRTCPeerConnection requires frequent poll() calls to emit signals
	# like session_description_created / ice_candidate_created.
	# This runs independently of HTTP polling to avoid blocking.
	_webrtc_poll_timer = Timer.new()
	_webrtc_poll_timer.wait_time = 0.05  # 50ms - fast enough for negotiation
	_webrtc_poll_timer.one_shot = false
	_webrtc_poll_timer.autostart = false
	_webrtc_poll_timer.timeout.connect(_on_webrtc_poll_timer_timeout)
	add_child(_webrtc_poll_timer)

	_keepalive_timer = Timer.new()
	_keepalive_timer.wait_time = keepalive_interval_s
	_keepalive_timer.one_shot = false
	_keepalive_timer.autostart = false
	_keepalive_timer.timeout.connect(_on_keepalive_timer_timeout)
	add_child(_keepalive_timer)

	# Per-instance signaling token.
	if my_token.is_empty():
		my_token = "%s_%s" % [str(Time.get_unix_time_from_system()), str(randi())]

	_load_ice_config()

	# Kick off Firebase anonymous auth early (non-blocking).
	_kickoff_firebase_auth()

func _notification(what: int) -> void:
	# When the host closes the game window (Alt+F4 / window X), try to mark the room as
	# closed and give the HTTP PATCH a brief moment to flush before quitting.
	#
	# NOTE: On Web exports, the browser may terminate execution quickly; this is still
	# best-effort, but the guaranteed cleanup path is server-side (Cloud Function/TTL).
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if is_host and not room_id.is_empty():
			if _quit_close_in_progress:
				return
			_quit_close_in_progress = true
			# Intercept quit so we can flush room meta close first.
			get_tree().set_auto_accept_quit(false)
			_quit_after_marking_room_closed.call_deferred(room_id)
			return
		# Non-host: allow normal quit.
		return
	if what == NOTIFICATION_PREDELETE:
		# Last-chance best-effort.
		if is_host and not room_id.is_empty():
			_mark_room_closed(room_id)
			_try_flush_room_meta_queue()
		return

func _quit_after_marking_room_closed(target_room: String) -> void:
	_mark_room_closed(target_room)
	_try_flush_room_meta_queue()
	# Give the PATCH a moment to hit Firebase before the process exits.
	await get_tree().create_timer(0.75).timeout
	get_tree().quit()

func _load_ice_config() -> void:
	# Defaults.
	_ice_config = DEFAULT_ICE_CONFIG.duplicate(true)

	# If a full ICE config override is provided via env JSON, use it.
	# This is useful for local testing / different deployments.
	var raw := str(OS.get_environment("RITTHIKO_ICE_CONFIG_JSON")).strip_edges()

	if not raw.is_empty():
		var parsed: Variant = JSON.parse_string(raw)
		if typeof(parsed) == TYPE_DICTIONARY and parsed.has("iceServers"):
			_ice_config = parsed
		elif typeof(parsed) == TYPE_ARRAY:
			_ice_config = {"iceServers": parsed}
		else:
			push_warning("[NetworkManager] Invalid RITTHIKO_ICE_CONFIG_JSON (expected dict with iceServers or array). Falling back to defaults.")
			_ice_config = DEFAULT_ICE_CONFIG.duplicate(true)
			return
	else:
		# Otherwise, append our TURN server (hardcoded, with optional env override).
		# NOTE: This means the TURN credential is shipped in the build (web exports
		# are always inspectable). If you want to avoid that later, switch to
		# short-lived TURN REST credentials fetched from your backend.
		var pw := _TURN_PASSWORD
		var env_pw := str(OS.get_environment("RITTHIKO_TURN_PASSWORD")).strip_edges()
		if not env_pw.is_empty():
			pw = env_pw
		var servers: Array = []
		if typeof(_ice_config.get("iceServers", null)) == TYPE_ARRAY:
			servers = _ice_config["iceServers"]
		servers.append({
			"urls": _TURN_URLS,
			"username": _TURN_USERNAME,
			"credential": pw,
		})
		_ice_config["iceServers"] = servers

	# Log urls only (avoid leaking credentials).
	if DEBUG_LOGS:
		var urls_preview := PackedStringArray()
		if typeof(_ice_config.get("iceServers", null)) == TYPE_ARRAY:
			for s in _ice_config["iceServers"]:
				if typeof(s) == TYPE_DICTIONARY:
					# Don't use := with a null default; Godot can't infer the type.
					var u: Variant = s.get("urls", null)
					if typeof(u) == TYPE_STRING:
						urls_preview.append(str(u))
					elif typeof(u) == TYPE_ARRAY:
						for item in u:
							urls_preview.append(str(item))
		if not urls_preview.is_empty():
			_dlog("[NetworkManager] ICE config loaded. urls=%s" % str(urls_preview))

func _process(_delta: float) -> void:
	# HTTP signaling polling is handled by _poll_timer.
	#
	# IMPORTANT: WebRTCPeerConnection requires frequent poll() calls to emit
	# signals like session_description_created / ice_candidate_created.
	# We *also* poll here (only while connections exist) as a reliable fallback,
	# because timers can be blocked/paused depending on pause mode or load.
	if _webrtc_poll_via_process and not _peer_connections.is_empty():
		_webrtc_poll_tick_count += 1
		for pc in _peer_connections.values():
			if pc:
				pc.poll()

		# Debug: confirm polling is actually happening.
		if _webrtc_poll_tick_count == 1:
			_dlog("[NetworkManager] WebRTC polling active via _process()")
		elif _webrtc_poll_tick_count % 120 == 0:
			_dlog("[NetworkManager] WebRTC _process() poll ticks: %s" % str(_webrtc_poll_tick_count))
	return


## ------------------------------------------------------------------
## Firebase Anonymous Auth helpers
## ------------------------------------------------------------------

func _kickoff_firebase_auth() -> void:
	var now := Time.get_unix_time_from_system()
	if now < _firebase_next_auth_retry_unix:
		return
	if _firebase_id_token.is_empty() and not _firebase_auth_in_flight:
		_call_firebase_auth_if_needed(func(): pass)
	return

func _is_firebase_token_valid() -> bool:
	if _firebase_id_token.is_empty():
		return false
	# Refresh a bit before expiry.
	return Time.get_unix_time_from_system() < (_firebase_token_expiry_unix - 120.0)

func _call_firebase_auth_if_needed(cb: Callable) -> void:
	_firebase_auth_waiters.append(cb)
	if _firebase_auth_in_flight:
		return
	_firebase_auth_in_flight = true
	_firebase_auth_coroutine.call_deferred()

func _firebase_auth_coroutine() -> void:
	await _ensure_firebase_auth()
	_firebase_auth_in_flight = false
	var waiters := _firebase_auth_waiters.duplicate()
	_firebase_auth_waiters.clear()
	for w in waiters:
		if w:
			w.call()

func _ensure_firebase_auth() -> void:
	if _is_firebase_token_valid():
		return
	# Prefer refresh if we have one.
	if not _firebase_refresh_token.is_empty():
		var ok := await _firebase_refresh_id_token()
		if ok:
			return
	await _firebase_sign_in_anonymous()

func _firebase_sign_in_anonymous() -> bool:
	var url := "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=%s" % FIREBASE_WEB_API_KEY
	# Firebase expects returnSecureToken=true for anonymous sign-in.
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
	])
	var body_obj := {"returnSecureToken": true}
	var body_str := JSON.stringify(body_obj)
	var err := _http_auth.request(url, headers, HTTPClient.METHOD_POST, body_str)
	if err != OK:
		push_error("[NetworkManager] Firebase auth request failed: %s" % str(err))
		_firebase_next_auth_retry_unix = Time.get_unix_time_from_system() + _firebase_auth_backoff_sec
		_firebase_auth_backoff_sec = min(_firebase_auth_backoff_sec * 2.0, 60.0)
		return false
	var res: Array = await _http_auth.request_completed
	var result: int = int(res[0])
	var response_code: int = int(res[1])
	var resp_headers: PackedStringArray = res[2]
	var body: PackedByteArray = res[3]
	if result != HTTPRequest.RESULT_SUCCESS:
		var msg := "transport_failed"
		if _firebase_last_auth_error != msg:
			_firebase_last_auth_error = msg
			push_error("[NetworkManager] Firebase anonymous auth transport failed: result=%d code=%d" % [result, response_code])
		_firebase_next_auth_retry_unix = Time.get_unix_time_from_system() + _firebase_auth_backoff_sec
		_firebase_auth_backoff_sec = min(_firebase_auth_backoff_sec * 2.0, 60.0)
		return false
	if response_code != 200:
		var body_text_fail := body.get_string_from_utf8()
		var err_msg := _firebase_extract_error_message(body_text_fail)
		var pretty := (" (%s)" % err_msg) if not err_msg.is_empty() else ""
		var key := "http_%d_%s" % [response_code, err_msg]
		if _firebase_last_auth_error != key:
			_firebase_last_auth_error = key
			push_error("[NetworkManager] Firebase anonymous auth failed: HTTP %d%s" % [response_code, pretty])
		_dlog("[NetworkManager] Firebase anonymous auth failed body=%s" % body_text_fail)
		# Helpful on Web: some hosts return HTML error pages or proxy blocks.
		if not resp_headers.is_empty():
			_dlog("[NetworkManager] Firebase auth response headers: %s" % str(resp_headers))
		_firebase_next_auth_retry_unix = Time.get_unix_time_from_system() + _firebase_auth_backoff_sec
		_firebase_auth_backoff_sec = min(_firebase_auth_backoff_sec * 2.0, 60.0)
		return false
	var body_text := body.get_string_from_utf8()
	var json = JSON.parse_string(body_text)
	if typeof(json) != TYPE_DICTIONARY:
		var prefix := body_text.substr(0, min(240, body_text.length()))
		push_error("[NetworkManager] Firebase auth: invalid JSON. code=%d bytes=%d" % [response_code, body.size()])
		_dlog("[NetworkManager] Firebase auth: invalid JSON prefix=%s" % prefix)
		if not resp_headers.is_empty():
			_dlog("[NetworkManager] Firebase auth response headers: %s" % str(resp_headers))
		return false
	_firebase_id_token = str(json.get("idToken", ""))
	_firebase_refresh_token = str(json.get("refreshToken", ""))
	var expires_in := int(str(json.get("expiresIn", "3600")))
	_firebase_token_expiry_unix = Time.get_unix_time_from_system() + float(expires_in)
	if _firebase_id_token.is_empty():
		push_error("[NetworkManager] Firebase auth: missing idToken")
		return false
	# Reset backoff on success.
	_firebase_next_auth_retry_unix = 0.0
	_firebase_auth_backoff_sec = 1.0
	_firebase_last_auth_error = ""
	_dlog("[NetworkManager] Firebase anonymous auth OK (expires in %ds)" % expires_in)
	return true

func _firebase_refresh_id_token() -> bool:
	var url := "https://securetoken.googleapis.com/v1/token?key=%s" % FIREBASE_WEB_API_KEY
	var headers := PackedStringArray([
		"Content-Type: application/x-www-form-urlencoded",
		"Accept: application/json",
	])
	var body := "grant_type=refresh_token&refresh_token=%s" % _firebase_refresh_token.uri_encode()
	var err := _http_auth.request(url, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		return false
	var res: Array = await _http_auth.request_completed
	var response_code: int = int(res[1])
	var data: PackedByteArray = res[3]
	if response_code != 200:
		push_error("[NetworkManager] Firebase token refresh failed: HTTP %d" % response_code)
		_dlog("[NetworkManager] Firebase token refresh failed body=%s" % data.get_string_from_utf8())
		return false
	var json = JSON.parse_string(data.get_string_from_utf8())
	if typeof(json) != TYPE_DICTIONARY:
		return false
	_firebase_id_token = str(json.get("id_token", ""))
	_firebase_refresh_token = str(json.get("refresh_token", _firebase_refresh_token))
	var expires_in := int(str(json.get("expires_in", "3600")))
	_firebase_token_expiry_unix = Time.get_unix_time_from_system() + float(expires_in)
	return not _firebase_id_token.is_empty()

func _with_firebase_auth(url: String) -> String:
	if _firebase_id_token.is_empty():
		return url
	if url.contains("?"):
		return url + "&auth=" + _firebase_id_token
	return url + "?auth=" + _firebase_id_token


## ------------------------------------------------------------------
## High level API – used by gameplay / UI scripts (e.g. GameManager)
## ------------------------------------------------------------------

func _canonical_room_id(room: String) -> String:
	# Make lobby codes / room ids case-insensitive by normalizing to uppercase.
	# Firebase RTDB keys are case-sensitive, so we must canonicalize everywhere.
	var r := room.strip_edges()
	if r.is_empty():
		return ""
	return r.to_upper()

func become_host(room: String, _signaling_override: String = "") -> void:
	## Initialize as host for a given room.
	## - room: arbitrary string used to identify the match / lobby.
	## - signaling_override: optional custom signaling URL; if empty,
	##   DEFAULT_SIGNALING_URL / signaling_url is used.
	# Always start from a clean state (allows re-hosting after a disconnect).
	disconnect_from_match()
	is_host = true
	room_id = _canonical_room_id(room)
	my_id = 1 # convention: host / authority has ID 1
	_next_peer_id = 2
	_token_to_peer_id.clear()
	# Fresh signaling token per session to avoid stale welcome/hello from old rooms.
	my_token = "%s_%s" % [str(Time.get_unix_time_from_system()), str(randi())]

	# Start WebRTC + polling immediately. Firebase auth is only needed for RTDB reads/writes;
	# don't block local hosting on it (helps "Create room" feel instant even if auth is slow).
	_init_webrtc_multiplayer()
	_connect_signaling()

	# Room meta patch will queue and flush once auth is available.
	_mark_room_open(room_id)


func join_room(room: String, _signaling_override: String = "") -> void:
	## Initialize as a joining client for a given room.
	## The actual numeric my_id will usually be assigned by the host
	## via signaling messages (see handle_signaling_message stub).
	# Always start from a clean state (allows re-joining after host resets).
	disconnect_from_match()
	is_host = false
	room_id = _canonical_room_id(room)
	# Wait for host to assign our numeric peer ID via "welcome" before initializing WebRTC.
	my_id = 0
	# Fresh signaling token per session to avoid stale welcome/hello from old rooms.
	my_token = "%s_%s" % [str(Time.get_unix_time_from_system()), str(randi())]
	# Announce our presence to the host; include token so host can address us.
	# Start polling immediately; auth + send queue will resolve themselves asynchronously.
	_connect_signaling()
	_send_signaling({"type": "hello", "token": my_token})


func disconnect_from_match() -> void:
	## Gracefully disconnect from both signaling and WebRTC.
	# If we are the host, mark the room as closed (so cleanup can delete it later).
	var was_host := is_host
	var old_room := room_id
	if was_host and not old_room.is_empty():
		_mark_room_closed(old_room)

	if _poll_timer:
		_poll_timer.stop()
	if _webrtc_poll_timer:
		_webrtc_poll_timer.stop()
	if _keepalive_timer:
		_keepalive_timer.stop()
	_is_polling = false
	_seen_message_ids.clear()
	_signaling_send_queue.clear()
	_signaling_send_in_flight = false

	_connected_to_host_emitted = false
	_added_peers_to_mp.clear()
	_last_keepalive_seen_ms.clear()

	if _webrtc_mp:
		_webrtc_mp.close()
		_webrtc_mp = null
		multiplayer.multiplayer_peer = null

	for pc in _peer_connections.values():
		if pc is WebRTCPeerConnection:
			pc.close()
	_peer_connections.clear()

	is_host = false
	room_id = ""
	my_id = 0
	# Reset host-side assignment state (safe for both host and clients).
	_next_peer_id = 2
	_token_to_peer_id.clear()
	_warned_missing_conn_state_changed = false
	_warned_missing_create_answer = false


## ------------------------------------------------------------------
## Room meta (closed/open) helpers
## ------------------------------------------------------------------

func _mark_room_open(target_room: String) -> void:
	# Host (re)opened the room. This cancels any pending deletion.
	if target_room.is_empty():
		return
	var patch := {
		"closed": false,
		"closing_at": null,
		"host_token": my_token,
		"host_id": 1,
		"opened_at": {".sv": "timestamp"},
		"last_active": {".sv": "timestamp"},
	}
	_queue_room_meta_patch(target_room, patch)

func _mark_room_closed(target_room: String) -> void:
	# Host left the lobby / ended hosting. Start 5-minute grace timer via Cloud Function.
	if target_room.is_empty():
		return
	var patch := {
		"closed": true,
		"closing_at": {".sv": "timestamp"},
		"last_active": {".sv": "timestamp"},
	}
	_queue_room_meta_patch(target_room, patch)

func _queue_room_meta_patch(target_room: String, patch: Dictionary) -> void:
	_room_meta_queue.append({"room": _canonical_room_id(target_room), "patch": patch})
	_try_flush_room_meta_queue()

func _try_flush_room_meta_queue() -> void:
	if _room_meta_in_flight:
		return
	if _http_room_meta == null:
		return
	if _room_meta_queue.is_empty():
		return
	if _firebase_id_token.is_empty():
		# Ensure auth; we’ll retry when token exists.
		_call_firebase_auth_if_needed(func(): _try_flush_room_meta_queue())
		return

	var item: Dictionary = _room_meta_queue.pop_front()
	var target_room: String = str(item.get("room", ""))
	var patch: Dictionary = item.get("patch", {})
	if target_room.is_empty():
		_room_meta_in_flight = false
		return

	var url := _with_firebase_auth("%srooms/%s/meta.json" % [SIGNALING_BASE_URL, target_room])
	var headers := PackedStringArray(["Content-Type: application/json"])
	var body_str := JSON.stringify(patch)
	_room_meta_in_flight = true
	var err := _http_room_meta.request(url, headers, HTTPClient.METHOD_PATCH, body_str)
	if err != OK:
		_room_meta_in_flight = false
		# Re-queue and retry later.
		_room_meta_queue.push_front(item)

func _on_http_room_meta_completed(_result: int, _response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	_room_meta_in_flight = false
	_try_flush_room_meta_queue()

## ------------------------------------------------------------------
## Signaling helpers (Firebase HTTP polling)
## ------------------------------------------------------------------

func _connect_signaling() -> void:
	## Reset state and start polling the Firebase room path.
	_seen_message_ids.clear()
	_is_polling = false
	if _poll_timer:
		_poll_timer.start()


func _on_poll_timer_timeout() -> void:
	if _is_polling:
		return
	if room_id == "":
		return
	# RTDB rules require auth; wait until we have a token.
	if _firebase_id_token.is_empty():
		_kickoff_firebase_auth()
		return
	if _http_poll == null:
		return

	var url := _with_firebase_auth("%srooms/%s/messages.json" % [SIGNALING_BASE_URL, room_id])
	_is_polling = true
	var err := _http_poll.request(url)
	if err != OK:
		_is_polling = false
		push_error("[NetworkManager] Failed to poll signaling messages: %s" % str(err))
	# Note: WebRTC polling is handled by _webrtc_poll_timer, not here.


func _on_webrtc_poll_timer_timeout() -> void:
	## Dedicated timer callback for WebRTC peer connection polling.
	## This runs every 50ms to ensure signals like session_description_created
	## and ice_candidate_created are processed promptly.
	##
	## If no peer connections exist, stop the timer to save CPU.
	if _peer_connections.is_empty():
		if _webrtc_poll_timer:
			_webrtc_poll_timer.stop()
		return

	# Poll all active peer connections to drive their state machines.
	var poll_count := 0
	for peer_id in _peer_connections.keys():
		var pc = _peer_connections[peer_id]
		if pc:
			pc.poll()
			poll_count += 1
	
	# Debug: log polling activity occasionally (every 20 ticks = ~1 second)
	if Engine.get_process_frames() % 20 == 0 and poll_count > 0:
		_dlog("[NetworkManager] Polling %d peer connection(s)" % poll_count)


func _on_http_poll_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_dlog("%s: http poll recieved..." % str(my_id))
	_is_polling = false
	if result != HTTPRequest.RESULT_SUCCESS:
		return
	if response_code != 200:
		return

	var text: String = body.get_string_from_utf8()
	if text == "null" or text.is_empty():
		return

	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		return

	for key in data.keys():
		if _seen_message_ids.has(key):
			continue
		_seen_message_ids[key] = true
		var msg: Variant = data[key]
		if typeof(msg) != TYPE_DICTIONARY:
			continue
		# Optionally skip our own messages.
		var from_id := int(msg.get("from", 0))
		if from_id == my_id:
			continue
		_dlog("%s: http poll message=%s" % [str(my_id), str(msg)])
		handle_signaling_message(msg)


func _send_signaling(obj: Dictionary) -> void:
	## Utility: push a signaling message into Firebase under /rooms/<room_id>/messages.
	## IMPORTANT: HTTPRequest can only process one request at a time.
	## WebRTC can generate many ICE candidates quickly, so we queue messages.
	if room_id == "":
		return

	if room_id != "":
		obj["room"] = room_id
	if not obj.has("from_token"):
		obj["from_token"] = my_token
	if my_id != 0 and not obj.has("from"):
		obj["from"] = my_id
	obj["timestamp"] = Time.get_unix_time_from_system()

	_signaling_send_queue.append(obj)
	# RTDB rules require auth; if we don't have a token yet, auth first.
	if _firebase_id_token.is_empty():
		_call_firebase_auth_if_needed(func(): _try_flush_signaling_send_queue())
		return
	_try_flush_signaling_send_queue()


func _try_flush_signaling_send_queue() -> void:
	if _signaling_send_in_flight:
		return
	if _http_send == null:
		return
	if _signaling_send_queue.is_empty():
		return
	if _firebase_id_token.is_empty():
		return
	if room_id == "":
		_signaling_send_queue.clear()
		return

	var obj: Dictionary = _signaling_send_queue.pop_front()
	var url := _with_firebase_auth("%srooms/%s/messages.json" % [SIGNALING_BASE_URL, room_id])
	var headers := PackedStringArray(["Content-Type: application/json"])
	var body_str := JSON.stringify(obj)
	_signaling_send_in_flight = true
	var err := _http_send.request(url, headers, HTTPClient.METHOD_POST, body_str)
	if err != OK:
		_signaling_send_in_flight = false
		push_error("[NetworkManager] Failed to send signaling message: %s" % str(err))
		# If the request failed because the HTTPRequest is busy, re-queue and retry later.
		_signaling_send_queue.push_front(obj)


func _on_http_send_completed(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	_dlog("%s: http send complete result=%s code=%s" % [str(my_id), str(result), str(response_code)])
	if result != HTTPRequest.RESULT_SUCCESS or response_code >= 400:
		push_warning("[NetworkManager] HTTP send signaling failed: result=%s code=%s" % [str(result), str(response_code)])
	_signaling_send_in_flight = false
	_try_flush_signaling_send_queue()


func handle_signaling_message(msg: Dictionary) -> void:
	## ENTRY POINT for your signaling protocol.
	## This function is intentionally generic and well-commented, so
	## that you can adapt it to however your WebSocket signaling
	## server chooses to route / format messages.
	##
	## Expected fields (recommended, but up to you):
	## - msg["type"]: "welcome", "offer", "answer", "ice", etc.
	## - msg["room"]: room ID (string)
	## - msg["from"]: numeric sender ID
	## - msg["to"]: optional numeric target ID (for direct messages)
	##
	## Below is a reference implementation that you can extend.

	# Some messages (e.g. early "hello") may not have a numeric "from" yet.
	var from_id := int(msg.get("from", 0))
	var from_token := str(msg.get("from_token", ""))
	if from_id != 0:
		_dlog("%s: handling signaling message from id=%s" % [str(my_id), str(from_id)])
	elif not from_token.is_empty():
		_dlog("%s: handling signaling message from token=<redacted>" % str(my_id))
	else:
		_dlog("%s: handling signaling message from <unknown>" % str(my_id))
	if msg.get("room", "") != room_id and room_id != "":
		# Ignore messages for other rooms.
		return

	# Targeting rules:
	# - If "to_token" exists, only that token should process it (used before my_id is assigned).
	# - Else if "to" exists, only that numeric peer should process it.
	if msg.has("to_token") and str(msg.get("to_token", "")) != my_token:
		return
	if msg.has("to") and int(msg.get("to", 0)) != 0 and int(msg.get("to", 0)) != my_id:
		return

	var mtype: String = str(msg.get("type", ""))

	match mtype:
		"hello":
			# A client announced itself via Firebase; as the host (id 1),
			# start the WebRTC offer towards that peer.
			if is_host:
				var token := str(msg.get("token", msg.get("from_token", "")))
				if token.is_empty():
					push_warning("[NetworkManager] hello missing token; ignoring keeps room safe for multi-peer")
					return
				if not _token_to_peer_id.has(token):
					_token_to_peer_id[token] = _next_peer_id
					_next_peer_id += 1
				var assigned_id: int = int(_token_to_peer_id[token])
				# Tell the client its assigned numeric ID.
				_send_signaling({
					"type": "welcome",
					"id": assigned_id,
					"to_token": token
				})

		"welcome":
			# Example: signaling server / host tells us our assigned ID.
			# { "type": "welcome", "id": <int> }
			if not is_host:
				my_id = int(msg.get("id", 0))
				_dlog("[NetworkManager] Assigned client id: %s" % str(my_id))
				_init_webrtc_multiplayer()
				# Let host know we are ready to receive the offer (prevents race with welcome/offer).
				_send_signaling({"type": "ready", "to": 1})

		"ready":
			# Client indicates it initialized WebRTC and is ready to receive offer.
			if is_host:
				var peer_id := int(msg.get("from", 0))
				if peer_id != 0 and peer_id != my_id:
					_start_webRTC_as_offer(peer_id)

		"offer":
			# A remote peer wants to connect to us via WebRTC.
			_handle_remote_offer(msg)

		"answer":
			# Response to an offer we previously sent.
			_handle_remote_answer(msg)

		"ice":
			# Remote ICE candidate; feed it into the matching peer connection.
			_handle_remote_ice_candidate(msg)

		"new_peer":
			# Host broadcasts that a new peer with id peer_id joined.
			# Typically, the host will initiate offers towards the new peer.
			if is_host:
				var target_id := int(msg.get("peer_id", 0))
				if target_id != 0 and target_id != my_id:
					_start_webRTC_as_offer(target_id)

		_:
			# Anything else is application-specific; log it so you can debug.
			_dlog("[NetworkManager] Unhandled signaling message: %s" % str(msg))


## ------------------------------------------------------------------
## WebRTC peer connection helpers
## ------------------------------------------------------------------

func _init_webrtc_multiplayer() -> void:
	## Ensure the WebRTCMultiplayerPeer exists and is set on the tree.
	if _webrtc_mp:
		return

	_webrtc_mp = WebRTCMultiplayerPeer.new()
	# Mesh topology with our local ID (0 is not allowed).
	var id_for_mesh := my_id if my_id != 0 else 1
	var err := _webrtc_mp.create_mesh(id_for_mesh)
	if err != OK:
		push_error("[NetworkManager] Failed to create WebRTCMultiplayerPeer mesh: %s" % str(err))
		return

	multiplayer.multiplayer_peer = _webrtc_mp
	_dlog("[NetworkManager] WebRTCMultiplayerPeer initialized with id %s" % str(id_for_mesh))


func _ensure_peer_connection(peer_id: int) -> WebRTCPeerConnection:
	if _peer_connections.has(peer_id):
		return _peer_connections[peer_id]

	var pc := WebRTCPeerConnection.new()
	var err := pc.initialize(_ice_config if not _ice_config.is_empty() else DEFAULT_ICE_CONFIG)
	if err != OK:
		push_error("[NetworkManager] Failed to initialize WebRTCPeerConnection for peer %d: %s" % [peer_id, str(err)])
		return pc


	# Some WebRTCPeerConnectionExtension implementations (e.g. custom HTML5
	# bridges) may not expose the base-class signals as properties, so we use
	# generic connect() calls guarded by has_signal() to avoid runtime errors.
	if pc.has_signal("session_description_created"):
		var connect_result := pc.connect("session_description_created", _on_local_sdp_created.bind(peer_id))
		if connect_result != OK:
			push_error("[NetworkManager] Failed to connect 'session_description_created' signal for peer %d: error %d" % [peer_id, connect_result])
		else:
			_dlog("[NetworkManager] Connected 'session_description_created' for peer %d" % peer_id)
	else:
		push_warning("[NetworkManager] WebRTCPeerConnection for peer %d missing 'session_description_created' signal" % peer_id)
	if pc.has_signal("ice_candidate_created"):
		pc.connect("ice_candidate_created", _on_local_ice_candidate.bind(peer_id))
	else:
		push_warning("[NetworkManager] WebRTCPeerConnection for peer %d missing 'ice_candidate_created' signal" % peer_id)
	if pc.has_signal("connection_state_changed"):
		pc.connect("connection_state_changed", _on_peer_connection_state_changed.bind(peer_id))
	else:
		if not _warned_missing_conn_state_changed:
			_warned_missing_conn_state_changed = true
			push_warning("[NetworkManager] WebRTCPeerConnection missing 'connection_state_changed' signal (expected on webrtc-native); continuing")
	# IMPORTANT:
	# Do NOT connect data_channel_received or read from WebRTCDataChannel manually here.
	# WebRTCMultiplayerPeer creates/uses its own data channel for the multiplayer transport.
	# Draining packets or changing channel write mode can corrupt the transport and cause
	# seemingly "random disconnects" mid-game.

	_peer_connections[peer_id] = pc
	
	# Start WebRTC polling timer if it's not already running.
	# This ensures signals like session_description_created are processed.
	if _webrtc_poll_timer and _webrtc_poll_timer.is_stopped():
		_webrtc_poll_timer.start()
		_dlog("[NetworkManager] Started WebRTC polling timer for peer %d" % peer_id)
	
	return pc


func _start_webRTC_as_offer(peer_id: int) -> void:
	## Host or peer starts WebRTC handshake by creating an offer to peer_id.
	_dlog("[NetworkManager] Starting WebRTC offer to peer %d" % peer_id)
	var pc := _ensure_peer_connection(peer_id)
	if pc == null:
		push_error("[NetworkManager] Failed to get peer connection for peer %d" % peer_id)
		return

	# IMPORTANT (webrtc-native):
	# add_peer() must be called while the peer connection is still STATE_NEW.
	# Do it as early as possible on both sides so RPC transport can attach.
	_try_add_peer_to_multiplayer(peer_id)

	_dlog("[NetworkManager] Calling create_offer() for peer %d" % peer_id)
	var err := pc.create_offer()
	if err != OK:
		push_error("[NetworkManager] Failed to create WebRTC offer for peer %d: error code %d" % [peer_id, err])
		return

	_dlog("[NetworkManager] create_offer() OK for peer %d; waiting for SDP signal..." % peer_id)


func _handle_remote_offer(msg: Dictionary) -> void:
	var peer_id := int(msg.get("from", 0))
	if peer_id == 0:
		return

	var sdp := str(msg.get("sdp", ""))
	if sdp == "":
		return

	var pc := _ensure_peer_connection(peer_id)
	# IMPORTANT (webrtc-native): attach to multiplayer while STATE_NEW (before remote desc).
	_try_add_peer_to_multiplayer(peer_id)

	var err := pc.set_remote_description("offer", sdp)
	if err != OK:
		push_error("[NetworkManager] Failed to set remote offer for peer %d: %s" % [peer_id, str(err)])
		return

	# Send answer back.
	# NOTE:
	# In some webrtc-native builds, the underlying implementation is `WebRTCLibPeerConnection`
	# and `create_answer()` is NOT exposed to GDScript (calling it will crash with
	# "Nonexistent function 'create_answer' in base 'WebRTCLibPeerConnection'").
	#
	# In those cases, setting the remote offer is enough for it to generate an answer
	# and emit `session_description_created("answer", sdp)`. We just wait for that signal.
	var pc_class := pc.get_class()
	if pc_class == "WebRTCLibPeerConnection":
		if not _warned_missing_create_answer:
			_warned_missing_create_answer = true
			_dwarn("[NetworkManager] webrtc-native (%s): create_answer() not available; waiting for session_description_created('answer') for peer %d" % [pc_class, peer_id])
		return

	# Default path (web / built-in implementations): explicitly create an answer.
	if pc.has_method("create_answer"):
		_dlog("[NetworkManager] Creating answer for peer %d (%s)" % [peer_id, pc_class])
	err = pc.create_answer()
	if err != OK:
		push_error("[NetworkManager] Failed to create answer for peer %d: %s" % [peer_id, str(err)])
	else:
		# Fallback: behave like the webrtc-native path and wait for the signal.
		if not _warned_missing_create_answer:
			_warned_missing_create_answer = true
			_dwarn("[NetworkManager] %s missing create_answer(); waiting for session_description_created('answer') for peer %d" % [pc_class, peer_id])


func _handle_remote_answer(msg: Dictionary) -> void:
	var peer_id := int(msg.get("from", 0))
	if peer_id == 0:
		return

	var sdp := str(msg.get("sdp", ""))
	if sdp == "":
		return

	if not _peer_connections.has(peer_id):
		push_warning("[NetworkManager] Received answer for unknown peer %d" % peer_id)
		return

	var pc: WebRTCPeerConnection = _peer_connections[peer_id]
	var err := pc.set_remote_description("answer", sdp)
	if err != OK:
		push_error("[NetworkManager] Failed to set remote answer for peer %d: %s" % [peer_id, str(err)])


func _handle_remote_ice_candidate(msg: Dictionary) -> void:
	var peer_id := int(msg.get("from", 0))
	if peer_id == 0:
		return

	if not _peer_connections.has(peer_id):
		push_warning("[NetworkManager] Received ICE candidate for unknown peer %d" % peer_id)
		return

	var mid := str(msg.get("mid", ""))
	var index := int(msg.get("index", 0))
	var sdp := str(msg.get("sdp", ""))
	if DEBUG_LOGS and not sdp.is_empty():
		var typ := "unknown"
		if sdp.find(" typ ") != -1:
			typ = sdp.get_slice(" typ ", 1).split(" ", false)[0]
		_dlog("[NetworkManager] Remote ICE candidate from peer %d typ=%s" % [peer_id, typ])

	var pc: WebRTCPeerConnection = _peer_connections[peer_id]
	var err := pc.add_ice_candidate(mid, index, sdp)
	if err != OK:
		push_error("[NetworkManager] Failed to add ICE candidate for peer %d: %s" % [peer_id, str(err)])


func _on_local_sdp_created(type: String, sdp: String, peer_id: int) -> void:
	_dlog("[NetworkManager] session_description_created type=%s peer_id=%d sdp_length=%d" % [type, peer_id, sdp.length()])
	## Called when we create a local offer / answer.
	var pc: WebRTCPeerConnection = _peer_connections.get(peer_id, null)
	if pc == null:
		push_error("[NetworkManager] Received SDP for unknown peer %d" % peer_id)
		return
	
	_dlog("[NetworkManager] Setting local description: type=%s, peer_id=%d" % [type, peer_id])
	var err := pc.set_local_description(type, sdp)
	if err != OK:
		push_error("[NetworkManager] Failed to set local description for peer %d: error %d" % [peer_id, err])
		return

	_dlog("[NetworkManager] Sending %s signaling message to peer %d" % [type, peer_id])
	_send_signaling({
		"type": type, # "offer" or "answer"
		"sdp": sdp,
		"to": peer_id
	})


func _on_local_ice_candidate(mid_name: String, index_name: int, sdp_name: String, peer_id: int) -> void:
	## Called whenever a new ICE candidate is generated locally.
	if DEBUG_LOGS:
		# Candidate strings include "typ host|srflx|relay".
		var typ := "unknown"
		if sdp_name.find(" typ ") != -1:
			typ = sdp_name.get_slice(" typ ", 1).split(" ", false)[0]
		_dlog("[NetworkManager] Local ICE candidate for peer %d typ=%s mid=%s idx=%d" % [peer_id, typ, str(mid_name), int(index_name)])
	_send_signaling({
		"type": "ice",
		"mid": mid_name,
		"index": index_name,
		"sdp": sdp_name,
		"to": peer_id
	})


func _on_peer_connection_state_changed(state: int, peer_id: int) -> void:
	match state:
		WebRTCPeerConnection.STATE_CONNECTED:
			_dlog("[NetworkManager] WebRTC connected with peer %d" % peer_id)
			# We rely on add_peer() being called earlier (while STATE_NEW).
			# Only emit connected_to_host if multiplayer transport is ready.
			if not is_host and peer_id == 1 and _added_peers_to_mp.has(1) and not _connected_to_host_emitted:
				_connected_to_host_emitted = true
				connected_to_host.emit()
			# Kick keepalive once we have at least one active connection.
			if enable_keepalive and _keepalive_timer and _keepalive_timer.is_stopped():
				_keepalive_timer.wait_time = max(0.5, keepalive_interval_s)
				_keepalive_timer.start()
		WebRTCPeerConnection.STATE_DISCONNECTED, WebRTCPeerConnection.STATE_FAILED, WebRTCPeerConnection.STATE_CLOSED:
			_dlog("[NetworkManager] WebRTC disconnected from peer %d" % peer_id)
			if _webrtc_mp:
				_webrtc_mp.remove_peer(peer_id)
			if _peer_connections.has(peer_id):
				_peer_connections.erase(peer_id)
			if _last_keepalive_seen_ms.has(peer_id):
				_last_keepalive_seen_ms.erase(peer_id)
			# Stop polling timer if no connections remain.
			if _peer_connections.is_empty() and _webrtc_poll_timer:
				_webrtc_poll_timer.stop()
			if _peer_connections.is_empty() and _keepalive_timer:
				_keepalive_timer.stop()

func _try_add_peer_to_multiplayer(peer_id: int) -> void:
	if _webrtc_mp == null:
		return
	if _added_peers_to_mp.has(peer_id):
		return
	if not _peer_connections.has(peer_id):
		return
	var pc: WebRTCPeerConnection = _peer_connections[peer_id]
	var err := _webrtc_mp.add_peer(pc, peer_id)
	if err != OK:
		# Don't mark as added; caller may retry only while state is still NEW.
		push_warning("[NetworkManager] add_peer(%d) failed with error %d" % [peer_id, err])
		return
	_added_peers_to_mp[peer_id] = true
	_dlog("[NetworkManager] Added peer %d to WebRTCMultiplayerPeer (RPCs enabled)" % peer_id)
	# Ensure keepalive starts as soon as multiplayer transport is ready.
	if enable_keepalive and _keepalive_timer and _keepalive_timer.is_stopped():
		_keepalive_timer.wait_time = max(0.5, keepalive_interval_s)
		_keepalive_timer.start()

@rpc("any_peer", "unreliable")
func _keepalive_ping(sent_ms: int) -> void:
	# Receiver updates last-seen for the sender. No response needed (unreliable).
	var from_id := multiplayer.get_remote_sender_id()
	if from_id == 0:
		return
	_last_keepalive_seen_ms[int(from_id)] = int(Time.get_ticks_msec())
	# Optional: log only if debugging to avoid spam.
	if DEBUG_LOGS and (Engine.get_process_frames() % 240 == 0):
		_dlog("[NetworkManager] keepalive ping from %d" % int(from_id))
	return


func _on_keepalive_timer_timeout() -> void:
	if not enable_keepalive:
		return
	if multiplayer.multiplayer_peer == null:
		return
	# Only start sending once we have at least one peer registered for RPC.
	if _added_peers_to_mp.is_empty():
		return

	var now_ms := int(Time.get_ticks_msec())

	# Send ping(s).
	if is_host:
		for peer_id_v in _added_peers_to_mp.keys():
			var pid := int(peer_id_v)
			if pid == my_id:
				continue
			_keepalive_ping.rpc_id(pid, now_ms)
	else:
		# Client: at least ping the host (peer 1).
		if _added_peers_to_mp.has(1):
			_keepalive_ping.rpc_id(1, now_ms)

	# Staleness warnings (debug aid; doesn't forcibly disconnect).
	for peer_id_v in _added_peers_to_mp.keys():
		var pid := int(peer_id_v)
		if pid == my_id:
			continue
		var last_seen := int(_last_keepalive_seen_ms.get(pid, 0))
		if last_seen != 0 and float(now_ms - last_seen) > (keepalive_stale_warn_s * 1000.0):
			_dwarn("[NetworkManager] keepalive stale for peer %d (%.1fs)" % [pid, float(now_ms - last_seen) / 1000.0])
	return
