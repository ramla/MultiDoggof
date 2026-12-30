extends Node2D

const MatchPhaseFlow = preload("res://match_phase_flow.gd")
const MatchLifecycle = preload("res://match_lifecycle.gd")
const GameCommandProtocol = preload("res://game_command_protocol.gd")
const ClientState = MatchPhaseFlow.ClientState
const MatchPhase = MatchPhaseFlow.MatchPhase

signal game_over
signal basic_init_ready
signal game_command_received(peer_id, sequence, kind, payload)
signal game_command_result_received(sequence, accepted, reason)
signal authoritative_state_received(revision, kind, payload)

const MOVEMENT_STATE_INTERVAL := 0.1

var admirals = {}

var t1_color
var t2_color

var game_settings

var playerbase = {}
var objectives = {}

var admiral_scene = preload("res://admiral.tscn")
var objective_scene = preload("res://objective.tscn")
var local_id
var local_team
var local_objective_priorities
var objectives_received = false
@onready var hosting = false		#ALERT: why on earth is this @onready
var running = false
var client_state_checklist = {}
var client_state_queue = {}
var client_state_checklist_initialized = false
var checklist_queue = { "1" = true }
var clients_ready = false
var ready_to_receive = false
var status_successfully_sent = false
@export var tick: int = 0


var local_state = ClientState.Lobby
var expected_state = ClientState.Lobby
var match_phase = MatchPhase.Lobby
var match_session_id: int = 0
var next_command_sequence: int = 0
var last_command_sequence_by_peer: Dictionary = {}
var authoritative_state_revision: int = 0
var last_received_state_revision: int = 0
var last_received_combat_revision: int = 0
var movement_state_accumulator: float = 0.0
var last_received_movement_revision: Dictionary = {}
var last_movement_command_msec: Dictionary = {}
var replicated_visible_admirals: Dictionary = {}

var pre_round_timer = Timer.new()
var round_timer = Timer.new()
var post_round_timer = Timer.new()
var fail_timer = Timer.new()
var client_state_check_timer = Timer.new()
var ticktimer = Timer.new()

var codename_worker = Codename.new()
var codename_set_t1
var codename_set_t2
var codename_set

func _ready():
	add_child(pre_round_timer)
	add_child(round_timer)
	add_child(post_round_timer)
	add_child(fail_timer)
	add_child(client_state_check_timer)
	add_child(ticktimer)
	
	pre_round_timer.connect("timeout", _on_pre_round_timer_timeout)
	round_timer.connect("timeout", _on_round_timer_timeout)
	post_round_timer.connect("timeout", _on_post_round_timer_timeout)
	
	fail_timer.connect("timeout", _on_fail_timer_timeout)
	fail_timer.wait_time = .2
	fail_timer.one_shot = true

	client_state_check_timer.connect("timeout", _on_client_state_check_timer_timeout)
	client_state_check_timer.wait_time = .2
	
	ticktimer.wait_time = .1
	ticktimer.connect("timeout", _on_tick)
	
	codename_worker.init()


func _physics_process(delta: float) -> void:
	if not hosting or not running:
		return
	movement_state_accumulator += delta
	if movement_state_accumulator < MOVEMENT_STATE_INTERVAL:
		return
	movement_state_accumulator = 0.0
	_publish_movement_snapshot()

func _process(_delta):
	pass

func randomize_objectives():
	#only host runs this
		
	#randomise 1 priority objective for each side
	#west,east; base,island,outpost 
	var obj_set_1 = randomize_objective_set()
	var obj_set_2 = randomize_objective_set()
	obj_set_1.append_array(obj_set_2)
	obj_set_1.append_array(obj_set_1)
	
	#print(local_id, " objective priorities randomized: ", obj_set_1)
	return obj_set_1

func randomize_codenames():
	codename_set_t1 = codename_worker.get_codename_set(6)
	codename_set_t2 = codename_worker.get_codename_set(6)
	#print(local_id, "codename set 1: ", codename_set_t1)
	#print(local_id, "codename set 2: ", codename_set_t2)

func randomize_objective_set():
	return GameRules.objective_priority_set(randi() % 3)

@rpc("reliable")
func distribute_objectives(in_objectives):
	if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.ObjectivesDistributed):
		return
	local_objective_priorities = in_objectives
	#print(local_id, " received objectives ", in_objectives)
	objectives_received = true
	load_objectives()
	local_state = ClientState.Waiting4Round2Start
	update_client_state.rpc_id(1, match_session_id, local_id, local_state)
	fail_timer.start()
	print(local_id, " WAITING for round 2 start")

@rpc("reliable", "call_local")
func distribute_codenames(in_codename_set):
	codename_set = in_codename_set
	#print("codenames received @ ", local_id)

func load_objectives():
	var i = 0
	MatchLifecycle.clear_registered_entities($Level, objectives)
	for spawnpoint in game_settings["objective"]["spawns"]:
		var objective_priority_t1 = local_objective_priorities[i]
		var objective_priority_t2 = local_objective_priorities[i+6]
		#print("loaded objective priorities ", i, "=", local_objective_priorities[i], " & ", i+6, "=", local_objective_priorities[i+6])
		var obj_team
		if spawnpoint.contains("east"):
			obj_team = -1
		else:
			obj_team = 1
		var objective_instance = objective_scene.instantiate()
		objective_instance.init(i, codename_set[i], game_settings["objective"]["spawns"][spawnpoint], game_settings["objective"]["hitpoints"], obj_team, game_settings["objective"]["value"], local_team, objective_priority_t1, objective_priority_t2)
		#print("objective init: ", i, codename_set[i], game_settings["objective"]["spawns"][spawnpoint], game_settings["objective"]["hitpoints"], obj_team, game_settings["objective"]["value"], local_team, objective_priority_t1, objective_priority_t2)
		#print(local_id, " objspawn ", spawnpoint, " obj_team ", obj_team, " local_team ", local_team)
		$Level.add_child(objective_instance)
		objectives[i] = objective_instance
		i += 1
	print(local_id, " loaded objectives")

func reset(new_admirals,new_local_team, new_session_id: int = 0):
	begin_match(new_admirals, new_local_team, new_session_id)


func begin_match(new_admirals, new_local_team, new_session_id: int = 0):
	if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.ResetToLobby):
		return
	self.local_id = get_tree().get_multiplayer().get_unique_id()
	self.hosting = get_tree().get_multiplayer().is_server()
	match_session_id = new_session_id if new_session_id > 0 else (randi_range(1, 2147483647) if hosting else 0)
	next_command_sequence = 0
	last_command_sequence_by_peer.clear()
	last_movement_command_msec.clear()
	authoritative_state_revision = 0
	last_received_state_revision = 0
	last_received_combat_revision = 0
	last_received_movement_revision.clear()
	replicated_visible_admirals.clear()
	
	MatchLifecycle.clear_match_entities($Admirals, $Level, admirals, objectives)
	MatchLifecycle.clear_transient_nodes($Ghosts)
	$EventTracker.reset_events()
	running = false
	clients_ready = false
	ready_to_receive = false
	status_successfully_sent = false
	objectives_received = false
	client_state_checklist.clear()
	client_state_queue.clear()
	client_state_checklist_initialized = false
	local_state = ClientState.Lobby
	expected_state = ClientState.Lobby
	tick = 0
	local_objective_priorities = null
	codename_set_t1 = null
	codename_set_t2 = null
	codename_set = null
	pre_round_timer.stop()
	round_timer.stop()
	post_round_timer.stop()
	fail_timer.stop()
	client_state_check_timer.stop()
	ticktimer.stop()
	fail_timer.one_shot = true
	fail_timer.wait_time = .2
	if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.MatchLaunched):
		return
	
	playerbase = new_admirals
	game_settings = Overseer.game_settings
	local_team = new_local_team
	
	if local_team == -1:
		t1_color = game_settings["blue"]
		t2_color = game_settings["red"]
	else:
		t1_color = game_settings["red"]
		t2_color = game_settings["blue"]
	
	if hosting:
		fail_timer.wait_time = 5
		init_client_state_checklist(new_admirals)
		basic_init_ready.emit()
		expected_state = ClientState.Waiting4Spawn
		wait_for_clients_ready()
		print("HOST WAITING for clients ready to spawn, expected state: ", str(expected_state))
	else:
		local_state = ClientState.Waiting4Spawn
		fail_timer.one_shot = false
		fail_timer.start()
		update_client_state.rpc_id(1, match_session_id, local_id, local_state)
		print(local_id, " called update_client_state ", str(local_state), " (waiting 4 spawn)")

	# Configure timer durations on the host as well as clients. The pre-round
	# timer itself starts only after every peer reaches the final readiness barrier.
	begin_pre_round()


func request_game_command(kind: String, payload: Dictionary) -> int:
	if match_session_id <= 0 or not playerbase.has(local_id):
		return 0
	next_command_sequence += 1
	var command = {
		"protocol_version": GameCommandProtocol.PROTOCOL_VERSION,
		"session_id": match_session_id,
		"sequence": next_command_sequence,
		"kind": kind,
		"payload": payload,
	}
	if hosting:
		_process_game_command(command, local_id)
	elif kind == GameCommandProtocol.COMMAND_MOVEMENT_INPUT:
		submit_movement_command.rpc_id(1, command)
	else:
		submit_game_command.rpc_id(1, command)
	return next_command_sequence


@rpc("any_peer", "call_remote", "reliable")
func submit_game_command(command: Variant) -> void:
	if not hosting:
		return
	_process_game_command(command, multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "unreliable_ordered")
func submit_movement_command(command: Variant) -> void:
	if not hosting:
		return
	_process_game_command(command, multiplayer.get_remote_sender_id())


func _process_game_command(command: Variant, sender_id: int) -> void:
	var sequence_key = sender_id
	if typeof(command) == TYPE_DICTIONARY and typeof(command.get("kind")) == TYPE_STRING:
		sequence_key = "%d:%s" % [sender_id, command["kind"]]
	var validation = GameCommandProtocol.validate_envelope(
		command,
		sender_id,
		multiplayer.get_peers(),
		playerbase,
		match_session_id,
		match_phase,
		[MatchPhase.ActiveRound],
		last_command_sequence_by_peer.get(sequence_key, 0),
		GameCommandProtocol.GAMEPLAY_COMMANDS
	)
	if validation["sequence_consumed"]:
		last_command_sequence_by_peer[sequence_key] = validation["sequence"]
	if validation["accepted"]:
		var rejection_reason = _dispatch_gameplay_command(sender_id, validation["kind"], validation["payload"])
		if rejection_reason == "":
			game_command_received.emit(sender_id, validation["sequence"], validation["kind"], validation["payload"])
		else:
			validation["accepted"] = false
			validation["reason"] = rejection_reason
	if sender_id == local_id:
		if not (validation["accepted"] and validation["kind"] == GameCommandProtocol.COMMAND_MOVEMENT_INPUT):
			game_command_result_received.emit(validation["sequence"], validation["accepted"], validation["reason"])
	elif multiplayer.get_peers().has(sender_id):
		if not (validation["accepted"] and validation["kind"] == GameCommandProtocol.COMMAND_MOVEMENT_INPUT):
			game_command_result.rpc_id(sender_id, match_session_id, validation["sequence"], validation["accepted"], validation["reason"])


func _validate_gameplay_command(sender_id: int, kind: String, payload: Dictionary) -> String:
	if kind not in [GameCommandProtocol.COMMAND_MOVEMENT_INPUT, GameCommandProtocol.COMMAND_RECON_ORDER, GameCommandProtocol.COMMAND_ATTACK_ORDER]:
		return "unsupported_command"
	var admiral = admirals.get(sender_id)
	if not is_instance_valid(admiral):
		return "missing_admiral"
	if admiral.is_destroyed:
		return "admiral_destroyed"
	if admiral.is_disconnected:
		return "admiral_disconnected"
	if kind == GameCommandProtocol.COMMAND_MOVEMENT_INPUT:
		if admiral.fuel_oil <= 0.0:
			return "no_fuel"
		var now_msec = Time.get_ticks_msec()
		var previous_msec = last_movement_command_msec.get(sender_id, 0)
		if now_msec - previous_msec < 50:
			return "rate_limited"
		last_movement_command_msec[sender_id] = now_msec
		return ""
	var is_attack = kind == GameCommandProtocol.COMMAND_ATTACK_ORDER
	var mission = admiral.attack_mission if is_attack else admiral.recon_mission
	return GameRules.mission_order_rejection(
		mission.cooldown_ready,
		not mission.mission_timer.is_stopped(),
		admiral.is_destroyed,
		admiral.is_disconnected,
		admiral.aviation_fuel,
		mission.aviation_fuel_consumption,
		admiral.munitions,
		is_attack
	)
	return ""


func _dispatch_gameplay_command(sender_id: int, kind: String, payload: Dictionary) -> String:
	if not hosting or match_phase != MatchPhase.ActiveRound:
		return "wrong_phase"
	var admiral = admirals.get(sender_id)
	if not is_instance_valid(admiral) or admiral.is_destroyed or admiral.is_disconnected:
		return "invalid_admiral"
	var rejection = _validate_gameplay_command(sender_id, kind, payload)
	if rejection != "":
		return rejection
	match kind:
		GameCommandProtocol.COMMAND_MOVEMENT_INPUT:
			admiral.set_movement_intent(payload["destination"], float(payload["throttle"]), payload["stopped"])
			return ""
		GameCommandProtocol.COMMAND_RECON_ORDER, GameCommandProtocol.COMMAND_ATTACK_ORDER:
			if not _start_authoritative_mission(admiral, kind, payload["destination"]):
				return "mission_start_failed"
			return ""
	return "unsupported_command"


func _start_authoritative_mission(admiral: Admiral, kind: String, destination: Vector2) -> bool:
	var is_attack = kind == GameCommandProtocol.COMMAND_ATTACK_ORDER
	var mission = admiral.attack_mission if is_attack else admiral.recon_mission
	if not mission.begin_authoritative_order(destination, true):
		return false
	admiral.aviation_fuel -= mission.aviation_fuel_consumption
	if is_instance_valid(admiral.sfx):
		admiral.sfx.play_takeoff()
	if admiral.is_player:
		admiral.get_node("HUD").sync_mission_resources(admiral.aviation_fuel, admiral.munitions)
	elif multiplayer.get_peers().has(admiral.entity_id):
		mission_order_accepted.rpc_id(admiral.entity_id, match_session_id, kind, destination, admiral.aviation_fuel, admiral.munitions)
	return true


@rpc("authority", "reliable")
func mission_order_accepted(session_id: int, kind: String, destination: Vector2, aviation_fuel: float, munitions: int) -> void:
	if hosting or session_id != match_session_id or not is_finite(destination.x) or not is_finite(destination.y):
		return
	var admiral = admirals.get(local_id)
	if not is_instance_valid(admiral) or not GameRules.movement_destination_is_finite(destination):
		return
	if kind == GameCommandProtocol.COMMAND_ATTACK_ORDER:
		admiral.attack_mission.begin_authoritative_order(destination, true)
	elif kind == GameCommandProtocol.COMMAND_RECON_ORDER:
		admiral.recon_mission.begin_authoritative_order(destination, true)
	else:
		return
	admiral.aviation_fuel = aviation_fuel
	admiral.munitions = munitions
	admiral.get_node("HUD").sync_mission_resources(aviation_fuel, munitions)
	if is_instance_valid(admiral.sfx):
		admiral.sfx.play_takeoff()


func resolve_host_attack(attacker: Admiral, target: Node) -> void:
	if not hosting or match_phase != MatchPhase.ActiveRound or not is_instance_valid(attacker) or not is_instance_valid(target):
		return
	if not (target is Admiral or target is Objective) or admirals.get(attacker.entity_id) != attacker:
		return
	if target is Admiral and admirals.get(target.entity_id) != target:
		return
	if target is Objective and objectives.get(target.objective_id) != target:
		return
	var target_team = target.team
	var target_destroyed = target.is_destroyed if target is Admiral else target.destroyed
	var rejection = GameRules.host_hit_rejection(
		hosting,
		match_phase == MatchPhase.ActiveRound,
		attacker.team,
		target_team,
		attacker.is_destroyed,
		attacker.is_disconnected,
		not attacker.attack_mission.mission_over,
		attacker.attack_mission.munitions_onboard,
		attacker.munitions,
		target_destroyed
	)
	if rejection != "":
		return
	# Candidate collision comes from the host-simulated attack area; no
	# client-supplied target/range or damage value participates in the hit.
	var score_source: int
	var target_entity_id: int
	var target_health: int
	var score_team = attacker.team
	var priority = false
	if target is Admiral:
		target_entity_id = target.entity_id
		target.health -= 1
		target_health = target.health
		var destroyed = target.health <= 0
		target.apply_host_combat_state(target_health, destroyed)
		score_source = ScoredEvent.ScoreSource.AdmiralDestroyed if destroyed else ScoredEvent.ScoreSource.AdmiralDamaged
		if destroyed:
			attacker.cprint(target.entity_playername, " has been incapacitated!")
			target.cprint("You have been incapacitated!")
		if is_instance_valid(target.sfx):
			target.sfx.play_bombhit()
		score_team = attacker.team
	elif target is Objective:
		target_entity_id = target.objective_id
		var result = target.apply_host_damage(1, attacker.entity_id)
		target_health = result["health"]
		score_source = result["score_source"]
		priority = target.priority_t1 if attacker.team == -1 else target.priority_t2
		if result["destroyed"]:
			attacker.cprint("Objective ", target.codename, " destroyed!")
		else:
			attacker.cprint("Objective ", target.codename, " struck!")
		for peer_id in playerbase:
			if playerbase[peer_id]["team"] != attacker.team and multiplayer.get_peers().has(peer_id):
				objective_attack_alert.rpc_id(peer_id, match_session_id, target.codename)
	else:
		return
	attacker.attack_mission.area.set_deferred("disabled", true)
	attacker.attack_mission.spend_munitions()
	var points = GameRules.score_value_for_source(game_settings["scoring"], score_source)
	var event = ScoredEvent.new()
	event.init(tick, points, attacker.entity_id, score_team, score_source, priority)
	$EventTracker.store_event(event)
	attacker.attack_mission.munitions_onboard = 0
	if is_instance_valid(attacker.sfx):
		attacker.sfx.play_got_em()
	var update = {
		"target_kind": "admiral" if target is Admiral else "objective",
		"target_id": target_entity_id,
		"health": target_health,
		"destroyed": target.is_destroyed if target is Admiral else target.destroyed,
		"attacker_id": attacker.entity_id,
		"munitions": attacker.munitions,
		"visible_to": [attacker.team] if target is Objective else [attacker.team, target_team],
	}
	var recipients: Array = []
	for peer_id in playerbase:
		if playerbase[peer_id]["team"] == attacker.team or (target is Admiral and playerbase[peer_id]["team"] == target_team):
			recipients.append(peer_id)
	publish_authoritative_state("combat_result", update, recipients)


@rpc("authority", "reliable")
func receive_combat_result(session_id: int, revision: int, update: Dictionary) -> void:
	if hosting or session_id != match_session_id or revision <= last_received_combat_revision:
		return
	if update.size() != 7 or not update.has_all(["target_kind", "target_id", "health", "destroyed", "attacker_id", "munitions", "visible_to"]):
		return
	if typeof(update["target_kind"]) != TYPE_STRING or update["target_kind"] not in ["admiral", "objective"] or typeof(update["target_id"]) != TYPE_INT or typeof(update["health"]) != TYPE_INT or typeof(update["destroyed"]) != TYPE_BOOL or typeof(update["attacker_id"]) != TYPE_INT or typeof(update["munitions"]) != TYPE_INT or typeof(update["visible_to"]) != TYPE_ARRAY:
		return
	for visible_team in update["visible_to"]:
		if typeof(visible_team) != TYPE_INT or visible_team not in [-1, 1]:
			return
	last_received_combat_revision = revision
	var attacker = admirals.get(update["attacker_id"])
	if is_instance_valid(attacker) and attacker.entity_id == local_id:
		attacker.munitions = update["munitions"]
		attacker.get_node("HUD").sync_mission_resources(attacker.aviation_fuel, attacker.munitions)
	if update["target_kind"] == "admiral":
		var target_admiral = admirals.get(update["target_id"])
		if is_instance_valid(target_admiral):
			target_admiral.apply_host_combat_state(update["health"], update["destroyed"])
			if update["destroyed"]:
				target_admiral.cprint("You have been incapacitated!")
	else:
		var local_team_can_see = update["visible_to"].has(local_team)
		if not local_team_can_see:
			return
		var target_objective = objectives.get(update["target_id"])
		if is_instance_valid(target_objective):
			target_objective.apply_host_snapshot(update["health"], update["destroyed"])
			target_objective.show()


@rpc("authority", "reliable")
func objective_attack_alert(session_id: int, codename: String) -> void:
	if hosting or session_id != match_session_id or codename.length() > 32:
		return
	var local_admiral = admirals.get(local_id)
	if not is_instance_valid(local_admiral):
		return
	local_admiral.cprint("Objective ", codename, " has been struck by enemy task force!")
	if is_instance_valid(local_admiral.sfx):
		local_admiral.sfx.play_friendly_objective_struck()


func relay_host_recon_spot(recon_owner_id: int, spotted_id: int) -> void:
	if not hosting or match_phase != MatchPhase.ActiveRound or not playerbase.has(recon_owner_id) or not playerbase.has(spotted_id):
		return
	var recon_team = playerbase[recon_owner_id]["team"]
	if playerbase[spotted_id]["team"] == recon_team:
		return
	var spotted_admiral = admirals.get(spotted_id)
	if not is_instance_valid(spotted_admiral) or spotted_admiral.is_destroyed or spotted_admiral.is_disconnected:
		return
	var detected_position = spotted_admiral.global_position
	var local_admiral = admirals.get(local_id)
	if is_instance_valid(local_admiral) and local_admiral.team == recon_team:
		local_admiral.ghost_last_known_admiral_location(spotted_id, detected_position)
	for peer_id in playerbase:
		if peer_id == local_id or playerbase[peer_id]["team"] != recon_team or not multiplayer.get_peers().has(peer_id):
			continue
		receive_recon_spot.rpc_id(peer_id, match_session_id, recon_owner_id, spotted_id, detected_position)


@rpc("authority", "reliable")
func receive_recon_spot(session_id: int, recon_owner_id: int, spotted_id: int, detected_position: Vector2) -> void:
	if hosting or session_id != match_session_id or match_phase != MatchPhase.ActiveRound:
		return
	if not GameRules.movement_destination_is_finite(detected_position):
		return
	if not playerbase.has(recon_owner_id) or not playerbase.has(spotted_id) or playerbase[recon_owner_id]["team"] != local_team or playerbase[spotted_id]["team"] == local_team:
		return
	var local_admiral = admirals.get(local_id)
	if is_instance_valid(local_admiral):
		local_admiral.ghost_last_known_admiral_location(spotted_id, detected_position)


func _publish_movement_snapshot() -> void:
	for recipient_id in playerbase:
		var recipient = admirals.get(recipient_id)
		if not is_instance_valid(recipient):
			continue
		if recipient_id != local_id and not multiplayer.get_peers().has(recipient_id):
			continue
		var visible_states: Array = []
		var hidden_states: Array = []
		for admiral_id in admirals:
			var admiral = admirals[admiral_id]
			if not is_instance_valid(admiral) or not admiral.on_round_timer:
				continue
			var is_owner = recipient_id == admiral.entity_id
			var is_teammate = recipient.team == admiral.team
			var los_radius = recipient.game_settings["admiral"]["line_of_sight_radius"]
			var is_visible = is_owner or is_teammate or recipient.global_position.distance_to(admiral.global_position) <= los_radius
			if not is_visible:
				hidden_states.append(admiral.entity_id)
				continue
			visible_states.append({
				"entity_id": admiral.entity_id,
				"position": admiral.global_position,
				"rotation": admiral.rotation,
				"speed": admiral.speed,
				"fuel_oil": admiral.fuel_oil if is_owner else -1.0,
				"aviation_fuel": admiral.aviation_fuel if is_owner else -1.0,
				"munitions": admiral.munitions if is_owner else -1,
				"recon_ready": admiral.recon_mission.cooldown_ready if is_owner else false,
				"attack_ready": admiral.attack_mission.cooldown_ready if is_owner else false,
			})
		var snapshot = {"visible": visible_states, "hidden": hidden_states}
		authoritative_state_revision += 1
		if recipient_id == local_id:
			_apply_movement_snapshot(authoritative_state_revision, snapshot)
		else:
			authoritative_movement_state.rpc_id(recipient_id, match_session_id, authoritative_state_revision, snapshot)


@rpc("authority", "call_remote", "unreliable_ordered")
func authoritative_movement_state(session_id: int, revision: int, snapshot: Dictionary) -> void:
	if hosting or session_id != match_session_id:
		return
	if revision <= last_received_state_revision:
		return
	if snapshot.size() != 2 or not snapshot.has_all(["visible", "hidden"]) or typeof(snapshot["visible"]) != TYPE_ARRAY or typeof(snapshot["hidden"]) != TYPE_ARRAY:
		return
	last_received_state_revision = revision
	_apply_movement_snapshot(revision, snapshot)


func _apply_movement_snapshot(revision: int, snapshot: Dictionary) -> void:
	for hidden_id in snapshot["hidden"]:
		if typeof(hidden_id) != TYPE_INT or not admirals.has(hidden_id):
			continue
		var hidden_admiral = admirals[hidden_id]
		if not is_instance_valid(hidden_admiral):
			continue
		if replicated_visible_admirals.get(hidden_id, false):
			var local_admiral = admirals.get(local_id)
			if is_instance_valid(local_admiral):
				local_admiral.ghost_last_known_admiral_location(hidden_id)
			else:
				hidden_admiral.apply_fog_of_war()
		replicated_visible_admirals[hidden_id] = false
	for state in snapshot["visible"]:
		if typeof(state) != TYPE_DICTIONARY or state.size() != 9 or not state.has_all(["entity_id", "position", "rotation", "speed", "fuel_oil", "aviation_fuel", "munitions", "recon_ready", "attack_ready"]):
			continue
		var entity_id = state["entity_id"]
		var position = state["position"]
		var rotation = state["rotation"]
		var speed = state["speed"]
		var fuel_oil = state["fuel_oil"]
		var aviation_fuel = state["aviation_fuel"]
		var munitions = state["munitions"]
		if typeof(entity_id) != TYPE_INT or not playerbase.has(entity_id):
			continue
		if typeof(position) != TYPE_VECTOR2 or not is_finite(position.x) or not is_finite(position.y):
			continue
		if not GameRules.movement_destination_is_finite(position):
			continue
		if typeof(rotation) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(rotation):
			continue
		if typeof(speed) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(speed):
			continue
		if typeof(fuel_oil) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(fuel_oil):
			continue
		if typeof(aviation_fuel) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(aviation_fuel):
			continue
		if typeof(munitions) != TYPE_INT or typeof(state["recon_ready"]) != TYPE_BOOL or typeof(state["attack_ready"]) != TYPE_BOOL:
			continue
		var admiral = admirals.get(entity_id)
		if not is_instance_valid(admiral):
			continue
		admiral.show()
		replicated_visible_admirals[entity_id] = true
		admiral.global_position = position
		admiral.rotation = rotation
		admiral.speed = speed
		if entity_id == local_id:
			if fuel_oil >= 0.0:
				admiral.fuel_oil = fuel_oil
			admiral.aviation_fuel = aviation_fuel
			admiral.munitions = munitions
			admiral.recon_mission.cooldown_ready = state["recon_ready"]
			admiral.attack_mission.cooldown_ready = state["attack_ready"]
			admiral.get_node("HUD").sync_mission_resources(aviation_fuel, munitions)
			admiral.get_node("HUD")._on_tick()


@rpc("authority", "reliable")
func game_command_result(session_id: int, sequence: int, accepted: bool, reason: String) -> void:
	if session_id != match_session_id:
		return
	game_command_result_received.emit(sequence, accepted, reason)


func publish_authoritative_state(kind: String, payload: Dictionary, recipient_ids: Array) -> int:
	if not hosting or match_session_id <= 0 or not GameCommandProtocol.validate_state_update(kind, payload):
		return 0
	authoritative_state_revision += 1
	var revision = authoritative_state_revision
	authoritative_state_received.emit(revision, kind, payload)
	for recipient_id in recipient_ids:
		if typeof(recipient_id) == TYPE_INT and recipient_id != local_id and multiplayer.get_peers().has(recipient_id):
			if kind == "combat_result":
				receive_combat_result.rpc_id(recipient_id, match_session_id, revision, payload)
			else:
				receive_authoritative_state.rpc_id(recipient_id, match_session_id, revision, kind, payload)
	return revision


@rpc("authority", "reliable")
func receive_authoritative_state(session_id: int, revision: int, kind: String, payload: Dictionary) -> void:
	if hosting or session_id != match_session_id or revision <= last_received_state_revision:
		return
	if not GameCommandProtocol.validate_state_update(kind, payload):
		return
	last_received_state_revision = revision
	authoritative_state_received.emit(revision, kind, payload)

@rpc("reliable", "call_local")
func spawn(in_playerbase):
	if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.AdmiralsSpawned):
		return
	playerbase = in_playerbase
	for id in playerbase:
		var admiral = playerbase[id]
		var admiral_instance = admiral_scene.instantiate()
		admiral_instance.name = MatchLifecycle.admiral_node_name(id)
		admiral_instance.init(id, admiral["playername"], admiral["team"], local_team, local_id, hosting)
		# Transform replication was removed from the player's sync config; leave
		# their remaining mission-presentation properties on the existing authority.
		admiral_instance.get_node("MultiplayerSynchronizer").set_multiplayer_authority(id)
		$Admirals.add_child(admiral_instance)
		admirals[id] = admiral_instance
	print(local_id, " spawned admirals")
	if !hosting:
		local_state = ClientState.Waiting4Objectives
		fail_timer.start()
		update_client_state.rpc_id(1, match_session_id, local_id, local_state)
		print(local_id, " called update_client_state ", local_state, " (w/4objectives), fail timer started")

func init_client_state_checklist(in_admirals):
	client_state_checklist = {}
	for i in in_admirals:
		if i != 1:
			client_state_checklist[i] = null
	client_state_checklist_initialized = true
	print(local_id, " ClientState checklist initialized w/ false for each client id.")

func begin_pre_round() -> void:
	pre_round_timer.wait_time = game_settings["pre_round_length"]
	round_timer.wait_time = game_settings["round_length"]
	post_round_timer.wait_time = game_settings["post_round_length"]

	pre_round_timer.one_shot = true
	round_timer.one_shot = true
	post_round_timer.one_shot = true


@rpc("authority", "call_local", "reliable")
func start_pre_round_timer() -> void:
	# The RPC's authority mode limits initiation to the host. Its call-local copy
	# must also start the client timer, where `hosting` and `clients_ready` are false.
	if match_phase != MatchPhase.WaitingForRoundStart or running or not pre_round_timer.is_stopped():
		return
	pre_round_timer.start(game_settings["pre_round_length"])
	print(local_id, " started pre_round_timer: wait_time=", pre_round_timer.wait_time, " time_left=", pre_round_timer.time_left)

func handle_disconnected_player(id):
	var disconnected_admiral = admirals.get(id)
	if running and is_instance_valid(disconnected_admiral):
		disconnected_admiral.disconnect_admiral()
	if client_state_checklist.has(id):
		client_state_checklist.erase(id)
		if hosting and client_state_checklist_initialized:
			is_all_clients_state(expected_state)
	get_owner().playerbase.erase(id)

func _on_pre_round_timer_timeout():
	if hosting:
		if not _try_start_round_if_ready():
			fail_timer.start()
			print("HOST: PRE ROUND over. clients NOT READY, fail timer is our last chance!")

@rpc("call_local", "reliable")
func start_round_timer():
	if !running:
		begin_round()


func _try_start_round_if_ready() -> bool:
	if not MatchPhaseFlow.should_start_round(hosting, clients_ready, pre_round_timer.is_stopped(), running):
		return false
	fail_timer.stop()
	print("HOST: clients and pre-round ready, starting round timer")
	start_round_timer.rpc()
	return true


func begin_round() -> void:
	if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.RoundStarted):
		return
	ready_to_receive = true
	pre_round_timer.stop()
	running = true
	# Do not inherit a stale/expired timer state from an earlier lifecycle. The
	# host's reliable round-start RPC makes every peer reset from the same setting.
	round_timer.stop()
	round_timer.wait_time = game_settings["round_length"]
	round_timer.start(game_settings["round_length"])
	clients_ready = false
	for admiral in admirals.values():
		if is_instance_valid(admiral):
			admiral.start_round()
	tick = 0
	ticktimer.start()
	print(local_id, " started round timer: wait_time=", round_timer.wait_time, " time_left=", round_timer.time_left)

func _on_round_timer_timeout():
	if hosting:
		start_post_round_timer.rpc()

@rpc("call_local","reliable")
func start_post_round_timer():
	begin_post_round()


func begin_post_round() -> void:
	if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.RoundEnded):
		return
	ticktimer.stop()
	$EventTracker.transmit_events()
	post_round_timer.start()
	for admiral in admirals.values():
		if is_instance_valid(admiral):
			admiral.start_post_round()

func _on_post_round_timer_timeout():
	end_match()


func end_match() -> void:
	if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.MatchEnded):
		return
	running = false
	clients_ready = false
	ready_to_receive = false
	client_state_checklist.clear()
	client_state_checklist_initialized = false
	expected_state = ClientState.Lobby
	pre_round_timer.stop()
	round_timer.stop()
	post_round_timer.stop()
	fail_timer.stop()
	client_state_check_timer.stop()
	ticktimer.stop()
	var local_admiral = admirals.get(local_id)
	if is_instance_valid(local_admiral):
		local_admiral.get_node("HUD").visible = false
	local_state = ClientState.Lobby
	# The host is already local to the authority and must not RPC to itself.
	if not hosting:
		update_client_state.rpc_id(1, match_session_id, local_id, local_state)

	game_over.emit()


func _advance_match_phase(event: int) -> bool:
	if not MatchPhaseFlow.can_transition_match_phase(match_phase, event):
		return false
	match_phase = MatchPhaseFlow.next_match_phase(match_phase, event)
	return true


func _on_fail_timer_timeout():
	if hosting:
		if clients_ready:
			if not _try_start_round_if_ready():
				print("FAIL TIMER TIMEOUT w/ clients_ready == true, waiting for pre-round completion")
		else:
			print("LAUNCH FAILED")
			var local_admiral = admirals.get(local_id)
			if is_instance_valid(local_admiral):
				local_admiral.cprint("GAME LAUNCH FAILED")
			else:
				push_error("GAME LAUNCH FAILED: local admiral is not spawned")
	else:
		if !status_successfully_sent:
			update_client_state.rpc_id(1, match_session_id, local_id, local_state)
			print(local_id, " resent client state ", local_state)

func _on_tick():
	tick += 1

func _on_ready_for_round():
	start_round_timer.rpc()

func is_all_clients_state(in_expected_state):
	client_state_check_timer.stop()
	print("HOST checking clients states match? checklist: ", client_state_checklist)
	if GameRules.all_clients_reached_state(client_state_checklist, in_expected_state):
		proceed_to_next_phase(in_expected_state)
#		clients_ready = false
		client_state_checklist_initialized = false
	else: client_state_check_timer.start()

func wait_for_clients_ready():
	client_state_check_timer.start()
	ready_to_receive = true
	print("HOST started client state check timer, ready to receive = true")

func _on_client_state_check_timer_timeout():
	is_all_clients_state(expected_state)
	#print("client_state_check_timer_timeout")

@rpc("any_peer", "reliable")
func update_client_state(session_id: int, in_client_id: int, in_client_state: ClientState):
	var sender_id = multiplayer.get_remote_sender_id()
	if not hosting or session_id != match_session_id or not ready_to_receive:
		return
	if not GameRules.client_state_sender_is_valid(sender_id, in_client_id, multiplayer.get_peers(), playerbase, expected_state, in_client_state):
		push_warning("Rejected client readiness update from peer %s" % sender_id)
		return
	print("HOST received & confirming ", in_client_id, " state ", in_client_state)
	client_state_checklist[in_client_id] = in_client_state
	confirm_received.rpc_id(in_client_id, in_client_state)

func proceed_to_next_phase(in_state):
	print("HOST proceeding to next phase, all states matched expected_state ", expected_state)
	match MatchPhaseFlow.action_for_barrier(in_state):
		MatchPhaseFlow.BarrierAction.None:
			pass
		MatchPhaseFlow.BarrierAction.SpawnAdmirals:
			ready_to_receive = false
			spawn.rpc(playerbase)
			expected_state = MatchPhaseFlow.next_expected_state(in_state)
			print("HOST WAITING for clients to ready for objectives, expected state == ", expected_state)
			init_client_state_checklist(admirals)
			wait_for_clients_ready()
		MatchPhaseFlow.BarrierAction.DistributeObjectives:
			ready_to_receive = false
			if not _advance_match_phase(MatchPhaseFlow.PhaseEvent.ObjectivesDistributed):
				return
			local_objective_priorities = randomize_objectives()
			randomize_codenames()
			#print("local_objective_priorities ", local_objective_priorities)
			for id in playerbase:
				if playerbase[id].team == -1:
					distribute_codenames.rpc_id(id, codename_set_t1)
				else:
					distribute_codenames.rpc_id(id, codename_set_t2)
			distribute_objectives.rpc(local_objective_priorities)
			load_objectives()
			expected_state = MatchPhaseFlow.next_expected_state(in_state)
			print("HOST WAITING for clients to ready for round 2 start, expected state == ", expected_state)
			init_client_state_checklist(admirals)
			wait_for_clients_ready()
		MatchPhaseFlow.BarrierAction.StartRound:
			init_client_state_checklist(admirals)
			print("HOST LAUNCHING ?")
			clients_ready = true
			if MatchPhaseFlow.should_start_pre_round(hosting, match_phase, clients_ready, not pre_round_timer.is_stopped(), running):
				start_pre_round_timer.rpc()

@rpc("reliable")
func confirm_received(received_state):
	if received_state == local_state:
		status_successfully_sent = true
		print(local_id, " got host confirmation for state update: ", received_state, " ==> fail timer stopped") # timer has sth to do with this? anyway it's a succes
	else: print(local_id, " got host confirmation for state update: ", received_state, " ==> received unexpected state confirmation")
