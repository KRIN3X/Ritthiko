extends Node
class_name ComputerOpponent

# Host-only AI controller for a single bot player.
# This node should only exist on the host.

const DEBUG_LOGS := false

var peer_id: int = -1
var turn_number: int = -1
var nickname: String = "CPU"

var _game: Game
var _gm: GameManager
var _busy: bool = false
var _pending_turn: bool = false

# Human-like pacing (seconds)
var think_turn_min := 1.2
var think_turn_max := 2.3
var think_step_min := 0.35
var think_step_max := 0.85
var think_dice_min := 0.6
var think_dice_max := 1.15
var think_initial_step_min := 0.25
var think_initial_step_max := 0.55
var think_after_attack_min := 0.9
var think_after_attack_max := 1.7
var think_after_compare_min := 1.75
var think_after_compare_max := 2.25
var think_relocate_min := 1.5  # Increased thinking time for relocation decisions
var think_relocate_max := 2.5

# Behavior tuning
var max_attacks_per_turn := 5
var max_rounds_per_attack := 4
var cautious_mode := true # prefers good-odds attacks; set false for more aggression.

func _dlog(msg: String) -> void:
	if DEBUG_LOGS:
		print(msg)

func configure(game: Game, gm: GameManager, bot_peer_id: int, bot_turn_number: int) -> void:
	_game = game
	_gm = gm
	peer_id = bot_peer_id
	turn_number = bot_turn_number
	if _gm != null and _gm.Peers != null and _gm.Peers.has(peer_id):
		nickname = str(_gm.Peers[peer_id].nickname)
	return

func is_ready() -> bool:
	return _game != null and _gm != null and peer_id != -1 and turn_number != -1

func _think(min_s: float, max_s: float) -> void:
	await get_tree().create_timer(randf_range(min_s, max_s)).timeout

func _is_bot_owner(owner_id: int) -> bool:
	var gm := GameManager.instance
	if gm == null or gm.Peers == null:
		return false
	if not gm.Peers.has(owner_id):
		return false
	var p: Dictionary = gm.Peers[owner_id]
	return p != null and p.has("isBot") and bool(p.isBot)

func start_initial_placement() -> void:
	# Fire-and-forget: bot will place all remaining reinforcements on owned territories,
	# then mark itself as ready with host bookkeeping.
	if _busy:
		return
	_busy = true
	_run_initial_placement.call_deferred()

func on_turn_started() -> void:
	# Host calls this when current_turn_number matches this bot.
	if _busy:
		# If the bot is still finishing some other work (e.g., initial placement),
		# remember that its turn started and run it as soon as it becomes idle.
		_pending_turn = true
		return
	_busy = true
	_run_turn.call_deferred()

func _run_initial_placement() -> void:
	await _run_initial_placement_async()
	_busy = false
	if _pending_turn:
		_pending_turn = false
		on_turn_started.call_deferred()

func _run_turn() -> void:
	await _run_turn_async()
	_busy = false
	if _pending_turn:
		_pending_turn = false
		on_turn_started.call_deferred()

func _run_initial_placement_async() -> void:
	if not is_ready():
		return
	if not _game.multiplayer.is_server():
		return
	# Wait until territories are assigned.
	var tries := 300
	while tries > 0 and (_game.active_players == null or not _game.active_players.has(turn_number) or _game.active_players[turn_number].territories.is_empty()):
		tries -= 1
		await get_tree().create_timer(0.05).timeout
	if tries <= 0:
		_dlog("[Bot] Initial placement: territories not ready for %s" % nickname)
		return

	_dlog("[Bot] Initial placement start: %s" % nickname)
	await _think(think_turn_min, think_turn_max)
	while _game.is_initial_phase and int(_game.active_players[turn_number].reinforcements) > 0:
		if _game.isPaused:
			await get_tree().create_timer(0.2).timeout
			continue
		var terrs: Array = _game.active_players[turn_number].territories
		if terrs.is_empty():
			break
		# Smarter placement: prioritize borders + continent completion.
		var cp_name: String = _choose_reinforce_target(true)
		if cp_name.is_empty():
			cp_name = str(terrs[randi() % terrs.size()])
		_game.bot_reinforce(cp_name, 1, turn_number, peer_id)
		await _think(think_initial_step_min, think_initial_step_max)

	# Mark ready once for this bot (host-only bookkeeping).
	if _game.is_initial_phase:
		if not _game._initial_ready_sent.has(peer_id):
			_game._initial_ready_sent[peer_id] = true
			_game._is_ready_local()
	_dlog("[Bot] Initial placement done: %s" % nickname)
	return

func _run_turn_async() -> void:
	if not is_ready():
		return
	if not _game.multiplayer.is_server():
		return
	if _game.isPaused:
		_busy = false
		return
	if _game.is_initial_phase:
		# In initial placement, bots should be handled by start_initial_placement().
		_busy = false
		return
	if int(_game.current_turn_number) != int(turn_number):
		_busy = false
		return

	_dlog("[Bot] Turn start: %s" % nickname)
	await _think(think_turn_min, think_turn_max)

	# 0) Use cards for extra reinforcements (host authoritative via RPC).
	# Mirror the human flow (CardsHandler -> Game.useCards.rpc).
	await _maybe_redeem_cards_for_reinforcements()
	await _think(think_step_min, think_step_max)

	# 1) Spend reinforcements
	await _spend_reinforcements()
	await _think(think_step_min, think_step_max)

	# 2) Attacks: prefer good-odds + continent-completing attacks.
	await _do_attacks(max_attacks_per_turn)
	await _think(think_step_min, think_step_max)

	# 3) Transfer to defend borders (once), then end turn.
	await _do_defensive_transfer()
	await _think(think_step_min, think_step_max)

	# 4) End turn (host authoritative).
	_game._server_advance_turn()
	_dlog("[Bot] Turn end: %s" % nickname)
	return


func _maybe_redeem_cards_for_reinforcements() -> void:
	# Redeem at most one set unless we're holding 5+ cards (then keep redeeming
	# until we drop below 5, like standard rules).
	if _game == null:
		return
	if int(_game.current_turn_number) != int(turn_number):
		return
	if _game.isPaused:
		return

	var cards: Array = _game.active_players[turn_number].cards
	if cards == null or cards.size() < 3:
		return

	var loop_guard := 8 # safety against unexpected states
	while loop_guard > 0 and cards.size() >= 3:
		loop_guard -= 1
		# If we're not forced (5+), only redeem once per turn.
		var forced := cards.size() >= 5
		var pick := _pick_best_card_set(cards)
		if pick.is_empty():
			return

		var used_cards: Array = pick.get("cards", [])
		var combo: String = str(pick.get("combo", ""))
		if used_cards.size() != 3 or combo.is_empty():
			return

		await _think(think_step_min, think_step_max)
		_game.useCards.rpc(turn_number, used_cards, combo)
		await _think(think_step_min, think_step_max)

		# Refresh after RPC application.
		cards = _game.active_players[turn_number].cards
		if not forced:
			return
	return


func _pick_best_card_set(cards: Array) -> Dictionary:
	# Evaluate all 3-card combinations and pick the best (base reward + territory bonus).
	var best: Dictionary = {}
	var best_value := -999999
	if cards == null or cards.size() < 3:
		return best
	var territories: Array = _game.active_players[turn_number].territories

	for i in range(cards.size() - 2):
		for j in range(i + 1, cards.size() - 1):
			for k in range(j + 1, cards.size()):
				var set_cards := [str(cards[i]), str(cards[j]), str(cards[k])]
				var combo := _combo_name_for_cards(set_cards)
				if combo.is_empty():
					continue
				var base := int(_game.Cards_Combo_rewards.get(combo, 0))
				var bonus := 0
				for c in set_cards:
					if territories != null and territories.has(c):
						bonus += 2
				var value := base + bonus
				if value > best_value:
					best_value = value
					best = {"cards": set_cards, "combo": combo, "value": value}
	return best


func _combo_name_for_cards(three_cards: Array) -> String:
	# Keep behavior consistent with CardsHandler.get_combo_name().
	if three_cards == null or three_cards.size() != 3:
		return ""
	var count := {
		"Fante": 0,
		"Cavaliere": 0,
		"Cannone": 0,
		"Jolly": 0
	}
	for card in three_cards:
		var key := str(card)
		if not _game.Deck.has(key):
			return ""
		var sym := str(_game.Deck[key])
		if not count.has(sym):
			return ""
		count[sym] = int(count[sym]) + 1

	if int(count["Cannone"]) == 3:
		return "Tre_Cannoni"
	elif int(count["Fante"]) == 3:
		return "Tre_Fanti"
	elif int(count["Cavaliere"]) == 3:
		return "Tre_Cavalieri"
	elif int(count["Fante"]) == 1 and int(count["Cannone"]) == 1 and int(count["Cavaliere"]) == 1:
		return "Mix"
	elif int(count["Jolly"]) == 1:
		if int(count["Fante"]) == 2 or int(count["Cannone"]) == 2 or int(count["Cavaliere"]) == 2:
			return "Max"
	return ""

func _spend_reinforcements() -> void:
	var remaining := int(_game.active_players[turn_number].reinforcements)
	if remaining <= 0:
		return
	for i in range(remaining):
		if _game.isPaused or int(_game.current_turn_number) != int(turn_number):
			return
		var cp_name := _choose_reinforce_target(false)
		if cp_name.is_empty():
			# fallback
			var terrs: Array = _game.active_players[turn_number].territories
			if terrs.is_empty():
				return
			cp_name = str(terrs[randi() % terrs.size()])
		_game.bot_reinforce(cp_name, 1, turn_number, peer_id)
		await _think(think_step_min, think_step_max)
	return

func _do_attacks(max_attacks: int) -> void:
	if _game.dice_battle_handler == null:
		return
	var attacks_done := 0
	while attacks_done < max_attacks:
		if int(_game.current_turn_number) != int(turn_number):
			return
		if _game.isPaused:
			return
		var pair := _pick_attack_pair_smart()
		if pair.is_empty():
			return
		var from_cp: String = str(pair[0])
		var to_cp: String = str(pair[1])

		# Keep attacking this same border a few rounds, like a human would.
		var rounds := 0
		while rounds < max_rounds_per_attack:
			if int(_game.current_turn_number) != int(turn_number) or _game.isPaused:
				return
			var att_cp: CenterPoint = _game.center_points.get(from_cp)
			var def_cp: CenterPoint = _game.center_points.get(to_cp)
			if att_cp == null or def_cp == null:
				return
			if int(att_cp.Owner) != int(peer_id):
				break
			if int(def_cp.Owner) == int(peer_id):
				break
			if int(att_cp.troop_count) <= 1:
				break
			if not _should_attack(att_cp, def_cp):
				break

			# Start attack (opens dice UI and locks board input).
			await _think(think_step_min, think_step_max)
			_game.Attack(from_cp, to_cp)
			await _think(0.45, 0.9)

			# Roll attacker then defender with deliberate delay.
			var att_dice := _choose_attacker_dice(att_cp, def_cp)
			_game.dice_battle_handler._request_roll_dice_impl(att_dice, true)
			# IMPORTANT:
			# - If defender is a human, do NOT roll their dice (they should click it).
			# - If defender is a bot, DiceBattleHandler will auto-roll defense (single authority).

			# Wait until comparison completes.
			# If the defender is a human, wait indefinitely for them to roll.
			# (Requested behavior: bots should not "timeout" the player's response.)
			if not _is_bot_owner(int(def_cp.Owner)):
				while true:
					if _game == null or _game.isPaused:
						return
					if int(_game.current_turn_number) != int(turn_number):
						return
					if _game.dice_battle_handler == null:
						return
					if bool(_game.dice_battle_handler.isCompared):
						break
					await get_tree().create_timer(0.08).timeout
			else:
				# When both sides are bots, keep a reasonable wait bound.
				var wait_ms := 0
				while wait_ms < 3500 and not bool(_game.dice_battle_handler.isCompared):
					await get_tree().create_timer(0.05).timeout
					wait_ms += 50

			# Let humans see outcomes before we close the board.
			await _think(think_after_compare_min, think_after_compare_max)
			_game.dice_battle_handler.closePanel.rpc()
			# Extra pause after an attack resolves so it doesn't feel instant.
			await _think(think_after_attack_min, think_after_attack_max)

			rounds += 1

		attacks_done += 1
		await _think(think_step_min, think_step_max)
	return

func _norm(s: String) -> String:
	return s.replace(" ", "").to_lower()

func _build_norm_cp_lookup() -> Dictionary:
	var m := {}
	for k in _game.center_points.keys():
		m[_norm(str(k))] = str(k)
	return m

func _cp_in_region(cp_name: String, region: int, norm_lookup: Dictionary) -> bool:
	for t in Game.regions[region]:
		var terr_name := str(Game.Territory.keys()[t])
		var key := _norm(terr_name)
		if norm_lookup.has(key) and str(norm_lookup[key]) == str(cp_name):
			return true
	return false

func _get_focus_region(norm_lookup: Dictionary) -> int:
	# Prefer regions close to completion, weighted by reinforcement bonus.
	var best_region := -1
	var best_score := -999999.0
	for region in Game.regions.keys():
		var total := int(Game.regions[region].size())
		var owned := 0
		for t in Game.regions[region]:
			var terr_name := str(Game.Territory.keys()[t])
			var key := _norm(terr_name)
			if not norm_lookup.has(key):
				continue
			var cp_name := str(norm_lookup[key])
			var cp: CenterPoint = _game.center_points.get(cp_name)
			if cp != null and int(cp.Owner) == int(peer_id):
				owned += 1
		if owned >= total:
			continue
		var missing := total - owned
		# Only "focus" if reasonably close.
		if missing > 3:
			continue
		var bonus := float(_game.region_reinforcement_bonus.get(region, 0))
		var completion := float(owned) / float(total)
		var score := completion * 10.0 + bonus * 1.2 - float(missing) * 2.0
		if score > best_score:
			best_score = score
			best_region = int(region)
	return best_region

func _border_threat(cp: CenterPoint) -> float:
	# Higher = more threatened.
	if cp == null:
		return 0.0
	var my := float(cp.troop_count)
	var threat := 0.0
	for nb: CenterPoint in cp.get_connected_points():
		if nb == null:
			continue
		if int(nb.Owner) == int(peer_id):
			continue
		var e := float(nb.troop_count)
		threat += 1.0
		threat += maxf(0.0, (e + 1.0) - my) * 0.9
	return threat

func _choose_reinforce_target(is_initial: bool) -> String:
	var terrs: Array = _game.active_players[turn_number].territories
	if terrs.is_empty():
		return ""
	var norm_lookup := _build_norm_cp_lookup()
	var focus_region := _get_focus_region(norm_lookup)

	var best_name := ""
	var best_score := -999999.0
	for t in terrs:
		var cp: CenterPoint = _game.center_points.get(str(t))
		if cp == null:
			continue
		if int(cp.Owner) != int(peer_id):
			continue
		var score := 0.0
		var threat := _border_threat(cp)
		# Defend borders.
		score += threat * (2.4 if not is_initial else 2.0)
		# Prefer continent completion when close.
		if focus_region != -1 and _cp_in_region(str(cp.name), focus_region, norm_lookup):
			score += 2.2
		# Slightly prefer already-strong borders to create attacking stacks.
		score += float(cp.troop_count) * 0.08
		if score > best_score:
			best_score = score
			best_name = str(cp.name)
	return best_name

func _choose_attacker_dice(att_cp: CenterPoint, def_cp: CenterPoint) -> int:
	var max_allowed := mini(3, maxi(1, int(att_cp.troop_count) - 1))
	if int(att_cp.troop_count) >= int(def_cp.troop_count) + 3:
		return max_allowed
	return clampi(max_allowed - 1, 1, max_allowed)

func _choose_defender_dice(def_cp: CenterPoint) -> int:
	return mini(3, maxi(1, int(def_cp.troop_count)))

func _should_attack(att_cp: CenterPoint, def_cp: CenterPoint) -> bool:
	# Basic odds evaluation.
	var a := int(att_cp.troop_count)
	var d := int(def_cp.troop_count)
	if d <= 0:
		return false
	if a <= 1:
		return false
	if cautious_mode:
		# Prefer advantage and easy picks.
		if d == 1:
			return a >= 3
		return a >= d + 2
	# Aggressive: still avoid obvious bad attacks.
	return a >= d + 1

func _pick_attack_pair_smart() -> Array:
	var terrs: Array = _game.active_players[turn_number].territories
	if terrs.is_empty():
		return []
	var norm_lookup := _build_norm_cp_lookup()
	var focus_region := _get_focus_region(norm_lookup)

	var best_from: CenterPoint = null
	var best_to: CenterPoint = null
	var best_score := -999999.0
	for t in terrs:
		var from_cp: CenterPoint = _game.center_points.get(str(t))
		if from_cp == null:
			continue
		if int(from_cp.Owner) != int(peer_id) or int(from_cp.troop_count) <= 1:
			continue
		for to_cp: CenterPoint in from_cp.get_connected_points():
			if to_cp == null:
				continue
			if int(to_cp.Owner) == int(peer_id):
				continue
			if not _should_attack(from_cp, to_cp):
				continue
			var advantage := float(from_cp.troop_count - to_cp.troop_count)
			var score := advantage * 3.0
			# Prefer capturing in focus region when close to continent completion.
			if focus_region != -1 and _cp_in_region(str(to_cp.name), focus_region, norm_lookup):
				score += 5.0
			# Prefer weak targets.
			score += (3.0 - minf(3.0, float(to_cp.troop_count))) * 1.1
			# Avoid creating too many fronts: penalize attacking into areas with many enemy neighbors.
			var new_fronts := 0
			for nb2: CenterPoint in to_cp.get_connected_points():
				if nb2 != null and int(nb2.Owner) != int(peer_id):
					new_fronts += 1
			score -= float(new_fronts) * 0.4
			if score > best_score:
				best_score = score
				best_from = from_cp
				best_to = to_cp
	if best_from == null or best_to == null:
		return []
	return [str(best_from.name), str(best_to.name)]

func _do_defensive_transfer() -> void:
	# One transfer per turn: move troops from safe interior to the most threatened border.
	if int(_game.current_turn_number) != int(turn_number) or _game.isPaused:
		return
	var terrs: Array = _game.active_players[turn_number].territories
	if terrs.is_empty():
		return

	var border_targets: Array[CenterPoint] = []
	var interior: Array[CenterPoint] = []
	for t in terrs:
		var cp: CenterPoint = _game.center_points.get(str(t))
		if cp == null or int(cp.Owner) != int(peer_id):
			continue
		var has_enemy := false
		for nb: CenterPoint in cp.get_connected_points():
			if nb != null and int(nb.Owner) != int(peer_id):
				has_enemy = true
				break
		if has_enemy:
			border_targets.append(cp)
		else:
			interior.append(cp)

	if border_targets.is_empty():
		return
	border_targets.sort_custom(func(a, b): return _border_threat(a) > _border_threat(b))
	var target := border_targets[0]

	# Prefer moving from a friendly neighbor (legal transfer).
	var best_from: CenterPoint = null
	var best_amt := 0
	for nb: CenterPoint in target.get_connected_points():
		if nb == null or int(nb.Owner) != int(peer_id):
			continue
		var spare := int(nb.troop_count) - 1
		if spare <= 0:
			continue
		# Prefer taking from safer neighbors.
		var amt := maxi(1, int(float(spare) * 0.5))
		var score := float(amt) - _border_threat(nb) * 0.6
		if best_from == null or score > float(best_amt):
			best_from = nb
			best_amt = amt

	if best_from == null or best_amt <= 0:
		return

	# Show blue transfer lines by selecting the source CP and enabling transfer mode
	await _think(think_relocate_min, think_relocate_max)
	_game.toggle_transfer_mode.rpc(true)
	await _think(0.2, 0.4)
	_game.broadcast_select_center_point.rpc(str(best_from.name))
	await _think(0.3, 0.6)
	# Animate the line to the target
	var best_from_cp: CenterPoint = _game.center_points.get(str(best_from.name))
	if best_from_cp != null:
		best_from_cp.animate_line_to.rpc(str(target.name), true)
	await _think(0.4, 0.8)
	_game.TransferTroops(str(best_from.name), str(target.name), best_amt)
	await _think(0.3, 0.6)
	# Clear selection and transfer mode
	_game.clear_ui_selection.rpc()
	_game.toggle_transfer_mode.rpc(false)
	return
