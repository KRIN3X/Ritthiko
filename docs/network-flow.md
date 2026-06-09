## Ritthiko! Networking Flow (WebRTC + Firebase Signaling)

This document describes the runtime sequence when a player **hosts** a room and when another player **joins** it, using:

- `GameManager.gd` for UI and game flow.
- `NetworkManager.gd` for networking (WebRTC transport + Firebase signaling).
- Firebase Realtime Database at  
  `https://ritthiko-signaling-default-rtdb.europe-west1.firebasedatabase.app/`.

---

## 1. High-Level Architecture

- **Transport**: `WebRTCMultiplayerPeer`
  - All Godot `@rpc` calls, `multiplayer.is_server()`, etc. use this once connected.

- **Signaling**: Firebase Realtime Database
  - Messages are posted to and polled from:
    - `rooms/<room_id>/messages.json`
  - Each message is a JSON dictionary with fields like:
    - `type`: `"hello"`, `"offer"`, `"answer"`, `"ice"`, etc.
    - `room`: room ID (string)
    - `from`: sender peer ID (int)
    - `to`: target peer ID (int, optional)
    - plus SDP / ICE specifics.

- **IDs and Roles (current 2-player assumption)**:
  - Host: `my_id = 1`
  - Client: `my_id = 2`

---

## 2. Hosting a Room (Create Match)

### 2.1 Sequence Diagram (Host)

```text
Player clicks "Create match" (host)
  ↓
GameManager.become_Host()
  ↓
Generate RoomCode (10-char string)
  ↓
NetworkManager.become_host(RoomCode)
  ↓
NetworkManager._init_webrtc_multiplayer()
  ↓
Create WebRTCMultiplayerPeer (mesh, id = 1)
  ↓
multiplayer.multiplayer_peer = WebRTCMultiplayerPeer
  ↓
NetworkManager._connect_signaling()
  ↓
Start Firebase polling timer for /rooms/<RoomCode>/messages
  ↓
Host waits for incoming signaling messages (e.g. "hello")
```

### 2.2 Detailed Steps

1. **User clicks “Create match”**  
   - UI button calls `GameManager._on_create_match_button_pressed()`  
   - This calls `GameManager.become_Host()`.

2. **`GameManager.become_Host()`**
   - Generates a room code:
     - `RoomCode = _generate_room_code(10)` (A–Z, 0–9).
   - Calls `NetworkManager.become_host(RoomCode)`.
   - Logs the room code so you can share it (and you can also show it in UI if desired).

3. **`NetworkManager.become_host(room)`**
   - `is_host = true`
   - `room_id = room`
   - `my_id = 1` (host ID)
   - Calls `_init_webrtc_multiplayer()`.

4. **`NetworkManager._init_webrtc_multiplayer()`**
   - Creates `WebRTCMultiplayerPeer`.
   - Calls `create_mesh(id_for_mesh = 1)`.
   - Sets `multiplayer.multiplayer_peer = _webrtc_mp`.
   - Logs: `WebRTCMultiplayerPeer initialized with id 1`.

5. **Connect signaling / polling Firebase**
   - `NetworkManager._connect_signaling()`:
     - Clears seen message IDs.
     - Starts `_poll_timer`.
   - Every second, `_on_poll_timer_timeout()` calls:
     - `HTTPRequest` GET:
       - `SIGNALING_BASE_URL + "rooms/<room_id>/messages.json"`
     - On success, `_on_http_poll_completed()`:
       - Parses all messages.
       - Ignores those we’ve already seen.
       - For each *new* message not from `my_id`, calls:
         - `handle_signaling_message(msg)`.

6. **Host idle state**
   - At this point, host is waiting for:
     - A client to join the same `room_id`.
     - A `"hello"` message from that client to begin the WebRTC offer.

---

## 3. Joining a Room (Join Match)

### 3.1 Sequence Diagram (Client)

```text
Player enters RoomCode and clicks "Join"
  ↓
GameManager.join_as_player_only()
  ↓
NetworkManager.join_room(RoomCode)
  ↓
NetworkManager._init_webrtc_multiplayer()
  ↓
Create WebRTCMultiplayerPeer (mesh, id = 2)
  ↓
multiplayer.multiplayer_peer = WebRTCMultiplayerPeer
  ↓
NetworkManager._connect_signaling()
  ↓
NetworkManager._send_signaling({ type: "hello" }) to Firebase
  ↓
Host sees "hello" in polling callback
  ↓
Host NetworkManager._start_webRTC_as_offer(peer_id = 2)
  ↓
Host creates offer SDP, sends it via Firebase
  ↓
Client receives "offer" in polling callback
  ↓
Client sets remote offer, creates answer, sends "answer"
  ↓
Both sides exchange "ice" candidates until WebRTC connects
  ↓
WebRTCMultiplayerPeer links peers, multiplayer RPCs begin to work
```

### 3.2 Detailed Steps

1. **User enters room code and clicks “Join”**
   - UI join button calls `GameManager._on_join_button_pressed()`.
   - This calls `GameManager.join_as_player_only()`.

2. **`GameManager.join_as_player_only()`**
   - Reads:
     - `room = host_address_input_line_edit.text.strip_edges()`
   - If empty, falls back to `"default_room"` (but for real use, you want the host’s code).
   - Calls:
     - `var net = get_node("/root/NetworkManager")`
     - `net.join_room(room)`
   - Logs: `joining as [ClientNickName]`.

3. **`NetworkManager.join_room(room)`**
   - `is_host = false`
   - `room_id = room`
   - `my_id = 2` (client ID, under the 2-player assumption).
   - Calls `_init_webrtc_multiplayer()`:
     - Creates WebRTCMultiplayerPeer, mesh with ID 2.
     - Sets `multiplayer.multiplayer_peer = _webrtc_mp`.

4. **Connect signaling / announce presence**
   - Calls `_connect_signaling()`:
     - Starts polling `/rooms/<room_id>/messages.json` (just like host).
   - Immediately calls:
     - `_send_signaling({"type": "hello"})`:
       - HTTP POST to:
         - `SIGNALING_BASE_URL + "rooms/<room_id>/messages.json"`

5. **Host reacts to `"hello"`**
   - Host’s `_on_http_poll_completed()` sees new message:
     - `msg.type == "hello"`
     - `msg.from == 2` (client’s `my_id`).
   - `handle_signaling_message(msg)` on host:
     - For `"hello"`:
       - If `is_host`:
         - `peer_id = int(msg["from"])` → 2.
         - `_start_webRTC_as_offer(peer_id)`.

6. **Host creates offer**
   - `_start_webRTC_as_offer(peer_id)`:
     - Calls `_ensure_peer_connection(peer_id)`:
       - Creates `WebRTCPeerConnection`, initializes with `ICE_CONFIG` (STUN servers).
       - Connects signals (if available):
         - `"session_description_created"` → `_on_local_sdp_created(peer_id)`
         - `"ice_candidate_created"` → `_on_local_ice_candidate(peer_id)`
         - `"connection_state_changed"` → `_on_peer_connection_state_changed(peer_id)`
     - Calls `pc.create_offer()`.

   - When the offer is ready:
     - `_on_local_sdp_created("offer", sdp, peer_id)`:
       - Calls `pc.set_local_description(...)`.
       - Calls `_send_signaling({ "type": "offer", "sdp": sdp, "to": peer_id })`.

7. **Client receives `"offer"`**
   - Client’s polling callback `_on_http_poll_completed()` sees:
     - `msg.type == "offer"`, `msg.to == 2`.
   - `handle_signaling_message(msg)` on client:
     - `"offer"`:
       - `_handle_remote_offer(msg)`:
         - `_ensure_peer_connection(peer_id)` (client side).
         - `pc.set_remote_description("offer", sdp)`.
         - `pc.create_answer()`.

   - When the answer is ready:
     - `_on_local_sdp_created("answer", sdp, peer_id)`:
       - `pc.set_local_description("answer", sdp)`.
       - `_send_signaling({ "type": "answer", "sdp": sdp, "to": peer_id })`.

8. **Host receives `"answer"`**
   - Host sees `"answer"` in polling.
   - `handle_signaling_message(msg)`:
     - `"answer"`:
       - `_handle_remote_answer(msg)`:
         - `pc.set_remote_description("answer", sdp)`.

9. **ICE candidates exchange**
   - On both sides, whenever WebRTC stack generates a local ICE candidate:
     - `_on_local_ice_candidate(mid, index, sdp, peer_id)`:
       - `_send_signaling({ "type": "ice", "mid": mid, "index": index, "sdp": sdp, "to": peer_id })`.

   - Each side receives remote ICE via polling:
     - `"ice"`:
       - `_handle_remote_ice_candidate(msg)`:
         - `pc.add_ice_candidate(...)`.

10. **Connection established**
    - When the WebRTC connection is established:
      - Extension may emit `"connection_state_changed"` with `STATE_CONNECTED`.
      - `_on_peer_connection_state_changed(STATE_CONNECTED, peer_id)`:
        - Prints: `WebRTC connected with peer X`.
        - Calls:
          - `_webrtc_mp.add_peer(_peer_connections[peer_id], peer_id)`.
    - At this point:
      - `multiplayer` sees the remote peer.
      - Your existing **Godot multiplayer logic** kicks in:
        - `multiplayer.peer_connected` → `GameManager.on_player_joined`.
        - RPCs like `uploadPlayerInformation.rpc_id(1, player)` begin to work.
        - The player list updates, and the second player appears in the lobby.

---

## 4. Where GameManager and Game Tie In

Once WebRTC is connected and `WebRTCMultiplayerPeer` has the peers added:

- `GameManager._ready()` has already connected:
  - `multiplayer.peer_connected` → `on_player_joined`
  - `multiplayer.peer_disconnected` → `on_player_leave`
  - `multiplayer.connected_to_server` → `on_server_connected`
  - `multiplayer.server_disconnected` → `on_server_disconnect`

- When the client connects:
  - `on_server_connected()` on client:
    - Builds its `player` dictionary.
    - Calls:
      - `uploadPlayerInformation.rpc_id(1, player)` — sends to host.
- The host’s `uploadPlayerInformation()`:
  - Updates `Peers` dictionary, adds player to lobby list, etc.
- `broadcastPlayerInfos()` and other RPCs keep everyone’s player list in sync.

From this point onward, the rest of your game (turn handling, dice battles, cards, objectives) operates exactly as before, just with WebRTC as the underlying transport.

---


