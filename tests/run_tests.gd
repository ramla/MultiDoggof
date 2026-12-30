extends Node

const GameRules = preload("res://game_rules.gd")
const MatchPhaseFlow = preload("res://match_phase_flow.gd")
const MatchLifecycle = preload("res://match_lifecycle.gd")
const ScoreSheet = preload("res://score_sheet.gd")
const ScoredEvent = preload("res://scored_event.gd")
const EventTracker = preload("res://event_tracker.gd")
const AdmiralScene = preload("res://admiral.tscn")
const GameCommandProtocol = preload("res://game_command_protocol.gd")

var passed = 0
var failed = 0


func _ready() -> void:
	_test_team_counts()
	_test_readiness()
	_test_lobby_records()
	_test_team_selection()
	_test_launch_countdown_authority()
	_test_objective_priorities()
	_test_client_phase_barrier()
	_test_match_phase_flow()
	_test_game_command_protocol()
	_test_movement_command_rules()
	_test_mission_order_rules()
	_test_hud_timer_selection()
	_test_round_timer_start()
	_test_match_entity_cleanup()
	_test_detached_admiral_visibility_callback()
	_test_event_tracker_reset()
	_test_score_rules()
	_test_speed_rules()
	_test_objective_damage_rules()
	_test_host_hit_validation()
	_test_admiral_sync_authority()
	_test_stable_admiral_node_paths()
	_test_score_calculation()
	print("\nTests: %d passed, %d failed" % [passed, failed])
	get_tree().quit(1 if failed > 0 else 0)


func _check_equal(test_name: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		passed += 1
		print("PASS: ", test_name)
	else:
		failed += 1
		printerr("FAIL: %s (expected %s, got %s)" % [test_name, expected, actual])


func _test_team_counts() -> void:
	var players = {
		1: {"team": -1},
		2: {"team": 1},
		3: {"team": 0},
	}
	var counts = GameRules.count_team_assignments(players)
	_check_equal("team counts: progress", counts["team1"], 1)
	_check_equal("team counts: further", counts["team2"], 1)
	_check_equal("team counts: unassigned player prevents all-in-team", counts["all_in_team"], false)
	_check_equal("empty lobby is all in team", GameRules.count_team_assignments({})["all_in_team"], true)


func _test_lobby_records() -> void:
	var record = GameRules.lobby_player_record("os-1", "Admiral", true, -1)
	_check_equal("lobby record contains expected fields", record, {
		"os_id": "os-1",
		"playername": "Admiral",
		"is_ready": true,
		"team": -1,
	})
	var source = {1: record}
	var snapshot = GameRules.lobby_roster_snapshot(source)
	_check_equal("roster snapshot preserves player records", snapshot, source)
	snapshot[1]["team"] = 1
	_check_equal("roster snapshot does not mutate source record", source[1]["team"], -1)
	_check_equal("roster snapshot has independent outer dictionary", snapshot == source, false)
	var joined = GameRules.upsert_lobby_player(source, 2, GameRules.lobby_player_record("os-2", "New", false, 0))
	_check_equal("joining player is added to updated roster", joined.has(2), true)
	_check_equal("join leaves source roster unchanged", source.has(2), false)
	var updated = GameRules.upsert_lobby_player(joined, 2, GameRules.lobby_player_record("os-2", "New", true, 1))
	_check_equal("duplicate update replaces the player record", updated[2], GameRules.lobby_player_record("os-2", "New", true, 1))
	var removed = GameRules.remove_lobby_player(updated, 2)
	_check_equal("leaving player is removed from updated roster", removed.has(2), false)
	_check_equal("remove leaves source roster unchanged", updated.has(2), true)
	_check_equal("removing unknown player is a no-op", GameRules.remove_lobby_player(source, 999), source)


func _test_readiness() -> void:
	_check_equal("all players ready", GameRules.are_all_players_ready({
		1: {"is_ready": true},
		2: {"is_ready": true},
	}), true)
	_check_equal("one unready player blocks readiness", GameRules.are_all_players_ready({
		1: {"is_ready": true},
		2: {"is_ready": false},
	}), false)
	_check_equal("hesitating button means player is not ready", GameRules.readiness_from_hesitation(true), false)
	_check_equal("cleared hesitation means player is ready", GameRules.readiness_from_hesitation(false), true)
	_check_equal("host accepts lobby update claiming actual sender ID", GameRules.lobby_update_matches_sender(12001, 12001), true)
	_check_equal("host rejects lobby update claiming stale peer ID", GameRules.lobby_update_matches_sender(12001, 0), false)
	_check_equal("readiness accepts connected peer reporting own ID in expected phase", GameRules.client_state_sender_is_valid(12001, 12001, [12001], {12001: {}}, 2, 2), true)
	_check_equal("readiness rejects peer ID spoofing", GameRules.client_state_sender_is_valid(12001, 12002, [12001, 12002], {12001: {}, 12002: {}}, 2, 2), false)
	_check_equal("readiness rejects disconnected peer", GameRules.client_state_sender_is_valid(12001, 12001, [], {12001: {}}, 2, 2), false)
	_check_equal("readiness rejects out-of-order phase update", GameRules.client_state_sender_is_valid(12001, 12001, [12001], {12001: {}}, 2, 1), false)
	_check_equal("lobby launch gate reads player readiness records", GameRules.lobby_can_launch(true, false, {
		1: {"is_ready": true, "team": -1},
		2: {"is_ready": false, "team": 1},
	}), false)
	_check_equal("ready opposing teams can launch", GameRules.lobby_can_launch(true, false, {
		1: {"is_ready": true, "team": -1},
		2: {"is_ready": true, "team": 1},
	}), true)
	_check_equal("return-to-lobby roster rebuild blocks auto-launch", GameRules.lobby_can_launch(true, false, {
		1: {"is_ready": true, "team": -1},
		2: {"is_ready": true, "team": 1},
	}, false), false)
	_check_equal("incomplete return roster reannouncement is detected", GameRules.lobby_reannounce_complete([1, 2], {1: true}), false)
	_check_equal("all peers must reannounce before lobby rebuild completes", GameRules.lobby_reannounce_complete([1, 2], {1: true, 2: true}), true)
	_check_equal("postgame reannouncement is forced unready", GameRules.lobby_announcement_readiness(true, false, true), false)
	_check_equal("quick launch cannot ready postgame reannouncement", GameRules.lobby_announcement_readiness(false, true, true), false)
	_check_equal("quick launch still readies normal announcement", GameRules.lobby_announcement_readiness(false, true, false), true)


func _test_team_selection() -> void:
	_check_equal("choose smaller progress team", GameRules.team_with_fewer_players({
		1: {"team": 1},
		2: {"team": 1},
	}, 0), -1)
	_check_equal("choose smaller further team", GameRules.team_with_fewer_players({
		1: {"team": -1},
	}, 0), 1)
	_check_equal("balanced teams use negative tie-break", GameRules.team_with_fewer_players({
		1: {"team": -1},
		2: {"team": 1},
	}, 0), -1)
	_check_equal("balanced teams use positive tie-break", GameRules.team_with_fewer_players({}, 1), 1)


func _test_launch_countdown_authority() -> void:
	_check_equal("host starts countdown when lobby is launch-ready", GameRules.should_start_launch_countdown(true, false, true, true, 1, 1), true)
	_check_equal("client never independently starts countdown", GameRules.should_start_launch_countdown(false, false, true, true, 1, 1), false)
	_check_equal("already launched lobby does not start countdown", GameRules.should_start_launch_countdown(true, true, true, true, 1, 1), false)
	_check_equal("unready player blocks countdown", GameRules.should_start_launch_countdown(true, false, false, true, 1, 1), false)
	_check_equal("timeout recheck blocks a stale countdown after hesitation", GameRules.should_start_launch_countdown(true, false, false, true, 1, 1), false)
	_check_equal("unassigned player blocks countdown", GameRules.should_start_launch_countdown(true, false, true, false, 1, 1), false)
	_check_equal("both teams must be represented", GameRules.should_start_launch_countdown(true, false, true, true, 0, 1), false)


func _test_objective_priorities() -> void:
	for priority_index in range(3):
		var priorities = GameRules.objective_priority_set(priority_index)
		_check_equal("priority set has three entries (%d)" % priority_index, priorities.size(), 3)
		_check_equal("priority set selects correct objective (%d)" % priority_index, priorities[priority_index], true)
		_check_equal("priority set selects exactly one objective (%d)" % priority_index, priorities.count(true), 1)


func _test_client_phase_barrier() -> void:
	_check_equal("all clients at expected phase", GameRules.all_clients_reached_state({10: 2, 11: 2}, 2), true)
	_check_equal("client behind expected phase blocks barrier", GameRules.all_clients_reached_state({10: 2, 11: 1}, 2), false)
	_check_equal("unreported client blocks barrier", GameRules.all_clients_reached_state({10: 2, 11: null}, 2), false)
	_check_equal("empty client barrier is immediately satisfied", GameRules.all_clients_reached_state({}, 2), true)


func _test_match_phase_flow() -> void:
	_check_equal("waiting for spawn barrier spawns admirals", MatchPhaseFlow.action_for_barrier(MatchPhaseFlow.ClientState.Waiting4Spawn), MatchPhaseFlow.BarrierAction.SpawnAdmirals)
	_check_equal("waiting for objectives barrier distributes objectives", MatchPhaseFlow.action_for_barrier(MatchPhaseFlow.ClientState.Waiting4Objectives), MatchPhaseFlow.BarrierAction.DistributeObjectives)
	_check_equal("ready-for-round barrier releases round", MatchPhaseFlow.action_for_barrier(MatchPhaseFlow.ClientState.Waiting4Round2Start), MatchPhaseFlow.BarrierAction.StartRound)
	_check_equal("lobby barrier has no match action", MatchPhaseFlow.action_for_barrier(MatchPhaseFlow.ClientState.Lobby), MatchPhaseFlow.BarrierAction.None)
	_check_equal("spawn barrier advances to objectives", MatchPhaseFlow.next_expected_state(MatchPhaseFlow.ClientState.Waiting4Spawn), MatchPhaseFlow.ClientState.Waiting4Objectives)
	_check_equal("objectives barrier advances to round start", MatchPhaseFlow.next_expected_state(MatchPhaseFlow.ClientState.Waiting4Objectives), MatchPhaseFlow.ClientState.Waiting4Round2Start)
	_check_equal("round-start barrier remains at round-start", MatchPhaseFlow.next_expected_state(MatchPhaseFlow.ClientState.Waiting4Round2Start), MatchPhaseFlow.ClientState.Waiting4Round2Start)
	_check_equal("lobby state remains stable", MatchPhaseFlow.next_expected_state(MatchPhaseFlow.ClientState.Lobby), MatchPhaseFlow.ClientState.Lobby)
	_check_equal("RPC phase values remain stable", [MatchPhaseFlow.ClientState.Lobby, MatchPhaseFlow.ClientState.Waiting4Spawn, MatchPhaseFlow.ClientState.Waiting4Objectives, MatchPhaseFlow.ClientState.Waiting4Round2Start], [0, 1, 2, 3])
	_check_equal("host starts round when readiness arrives after pre-round timer", MatchPhaseFlow.should_start_round(true, true, true, false), true)
	_check_equal("host waits for pre-round timer when clients ready early", MatchPhaseFlow.should_start_round(true, true, false, false), false)
	_check_equal("pre-round timeout waits while clients are not ready", MatchPhaseFlow.should_start_round(true, false, true, false), false)
	_check_equal("clients never authoritatively start round", MatchPhaseFlow.should_start_round(false, true, true, false), false)
	_check_equal("already running round is not started twice", MatchPhaseFlow.should_start_round(true, true, true, true), false)
	_check_equal("host starts pre-round after final readiness barrier", MatchPhaseFlow.should_start_pre_round(true, MatchPhaseFlow.MatchPhase.WaitingForRoundStart, true, false, false), true)
	_check_equal("pre-round does not start before all clients are ready", MatchPhaseFlow.should_start_pre_round(true, MatchPhaseFlow.MatchPhase.WaitingForRoundStart, false, false, false), false)
	_check_equal("pre-round does not start in earlier match phases", MatchPhaseFlow.should_start_pre_round(true, MatchPhaseFlow.MatchPhase.WaitingForObjectives, true, false, false), false)
	_check_equal("client cannot start authoritative pre-round", MatchPhaseFlow.should_start_pre_round(false, MatchPhaseFlow.MatchPhase.WaitingForRoundStart, true, false, false), false)
	_check_equal("pre-round does not restart while timer is active", MatchPhaseFlow.should_start_pre_round(true, MatchPhaseFlow.MatchPhase.WaitingForRoundStart, true, true, false), false)
	_test_match_phase_transitions()


func _test_match_phase_transitions() -> void:
	var phase = MatchPhaseFlow.MatchPhase.Lobby
	_check_equal("lobby accepts match launch", MatchPhaseFlow.can_transition_match_phase(phase, MatchPhaseFlow.PhaseEvent.MatchLaunched), true)
	phase = MatchPhaseFlow.next_match_phase(phase, MatchPhaseFlow.PhaseEvent.MatchLaunched)
	_check_equal("match launch enters spawn phase", phase, MatchPhaseFlow.MatchPhase.WaitingForSpawn)
	_check_equal("spawn phase rejects duplicate launch", MatchPhaseFlow.can_transition_match_phase(phase, MatchPhaseFlow.PhaseEvent.MatchLaunched), false)
	phase = MatchPhaseFlow.next_match_phase(phase, MatchPhaseFlow.PhaseEvent.AdmiralsSpawned)
	_check_equal("admiral spawn enters objectives phase", phase, MatchPhaseFlow.MatchPhase.WaitingForObjectives)
	phase = MatchPhaseFlow.next_match_phase(phase, MatchPhaseFlow.PhaseEvent.ObjectivesDistributed)
	_check_equal("objective distribution enters round-start phase", phase, MatchPhaseFlow.MatchPhase.WaitingForRoundStart)
	phase = MatchPhaseFlow.next_match_phase(phase, MatchPhaseFlow.PhaseEvent.RoundStarted)
	_check_equal("round start enters active phase", phase, MatchPhaseFlow.MatchPhase.ActiveRound)
	phase = MatchPhaseFlow.next_match_phase(phase, MatchPhaseFlow.PhaseEvent.RoundEnded)
	_check_equal("round end enters post-round phase", phase, MatchPhaseFlow.MatchPhase.PostRound)
	phase = MatchPhaseFlow.next_match_phase(phase, MatchPhaseFlow.PhaseEvent.MatchEnded)
	_check_equal("match end returns to lobby", phase, MatchPhaseFlow.MatchPhase.Lobby)
	_check_equal("reset is idempotent from lobby", MatchPhaseFlow.next_match_phase(phase, MatchPhaseFlow.PhaseEvent.ResetToLobby), MatchPhaseFlow.MatchPhase.Lobby)
	_check_equal("reset returns post-round to lobby", MatchPhaseFlow.next_match_phase(MatchPhaseFlow.MatchPhase.PostRound, MatchPhaseFlow.PhaseEvent.ResetToLobby), MatchPhaseFlow.MatchPhase.Lobby)
	_check_equal("duplicate match launch is a no-op", MatchPhaseFlow.next_match_phase(MatchPhaseFlow.MatchPhase.WaitingForSpawn, MatchPhaseFlow.PhaseEvent.MatchLaunched), MatchPhaseFlow.MatchPhase.WaitingForSpawn)
	_check_equal("unexpected round start is a no-op", MatchPhaseFlow.next_match_phase(MatchPhaseFlow.MatchPhase.WaitingForObjectives, MatchPhaseFlow.PhaseEvent.RoundStarted), MatchPhaseFlow.MatchPhase.WaitingForObjectives)
	_check_equal("unexpected match end is a no-op", MatchPhaseFlow.next_match_phase(MatchPhaseFlow.MatchPhase.ActiveRound, MatchPhaseFlow.PhaseEvent.MatchEnded), MatchPhaseFlow.MatchPhase.ActiveRound)
	_check_equal("unknown phase remains unchanged", MatchPhaseFlow.next_match_phase(99, MatchPhaseFlow.PhaseEvent.RoundStarted), 99)
	_check_equal("unknown event leaves phase unchanged", MatchPhaseFlow.next_match_phase(MatchPhaseFlow.MatchPhase.ActiveRound, 99), MatchPhaseFlow.MatchPhase.ActiveRound)
	_check_equal("unknown phase rejects transitions", MatchPhaseFlow.can_transition_match_phase(99, MatchPhaseFlow.PhaseEvent.RoundStarted), false)


func _test_hud_timer_selection() -> void:
	_check_equal("pre-round HUD uses pre-round timer", GameRules.prepost_timer_remaining(false, 2.5, 0.0), 2.5)
	_check_equal("post-round HUD uses post-round timer", GameRules.prepost_timer_remaining(true, 0.0, 1.5), 1.5)
	_check_equal("inactive round HUD shows configured duration", GameRules.round_timer_remaining(false, 180.0, 0.0), 180.0)
	_check_equal("active round HUD shows remaining time", GameRules.round_timer_remaining(true, 180.0, 42.0), 42.0)
	_check_equal("countdown format preserves whole-second display", GameRules.format_countdown(9.8), "0:09")
	_check_equal("countdown format clamps expired timer", GameRules.format_countdown(-0.2), "0:00")


func _test_round_timer_start() -> void:
	var timer = Timer.new()
	add_child(timer)
	timer.one_shot = true
	timer.wait_time = 10.0
	timer.start(10.0)
	_check_equal("round timer starts with configured duration", timer.wait_time, 10.0)
	_check_equal("round timer is running after explicit start", timer.is_stopped(), false)
	_check_equal("round timer starts with near-full remaining time", timer.time_left > 9.0 and timer.time_left <= 10.0, true)
	timer.stop()
	timer.queue_free()


func _test_game_command_protocol() -> void:
	var roster = {1: {"team": -1}, 22: {"team": 1}}
	var peers = [22]
	var valid_command = {
		"protocol_version": GameCommandProtocol.PROTOCOL_VERSION,
		"session_id": 9001,
		"sequence": 1,
		"kind": GameCommandProtocol.COMMAND_MOVEMENT_INPUT,
		"payload": {"throttle": 1.0, "destination": Vector2(10, 20), "stopped": false},
	}
	var valid = GameCommandProtocol.validate_envelope(valid_command, 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, [MatchPhaseFlow.MatchPhase.ActiveRound], 0, GameCommandProtocol.GAMEPLAY_COMMANDS)
	_check_equal("valid connected sender command is accepted", valid["accepted"], true)
	_check_equal("valid command preserves intent payload", valid["payload"], valid_command["payload"])
	_check_equal("valid command consumes its sequence", valid["sequence_consumed"], true)

	var spoofed = valid_command.duplicate(true)
	spoofed["payload"]["player_id"] = 1
	var spoofed_result = GameCommandProtocol.validate_envelope(spoofed, 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, [MatchPhaseFlow.MatchPhase.ActiveRound], 0, GameCommandProtocol.GAMEPLAY_COMMANDS)
	_check_equal("client-supplied player identity is rejected", spoofed_result["accepted"], false)
	_check_equal("client-supplied identity rejection is explicit", spoofed_result["reason"], "invalid_payload")

	_check_command_rejected("unknown sender is rejected", valid_command, 99, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, 0, "unknown_sender")
	_check_command_rejected("disconnected roster peer is rejected", valid_command, 22, [], roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, 0, "disconnected_sender")
	_check_command_rejected("stale session is rejected", valid_command, 22, peers, roster, 9002, MatchPhaseFlow.MatchPhase.ActiveRound, 0, "stale_session")
	_check_command_rejected("protocol mismatch is rejected", _command_with(valid_command, "protocol_version", 2), 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, 0, "protocol_mismatch")
	_check_command_rejected("duplicate command sequence is rejected", valid_command, 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, 1, "duplicate_sequence")
	_check_command_rejected("wrong phase command is rejected", valid_command, 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.PostRound, 0, "wrong_phase")
	_check_command_rejected("unsupported command kind is rejected", _command_with(valid_command, "kind", "set_health"), 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, 0, "unsupported_command")
	_check_command_rejected("malformed command is rejected", ["not", "a", "dictionary"], 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, 0, "malformed_command")
	_check_command_rejected("non-finite payload values are rejected", _command_with(valid_command, "payload", {"throttle": INF}), 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, 0, "invalid_payload")
	var next_after_rejected := GameCommandProtocol.validate_envelope(_command_with(valid_command, "sequence", 2), 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.ActiveRound, [MatchPhaseFlow.MatchPhase.ActiveRound], 1, GameCommandProtocol.GAMEPLAY_COMMANDS)
	_check_equal("new sequence after prior command is accepted", next_after_rejected["accepted"], true)
	var invalid_phase_next := GameCommandProtocol.validate_envelope(_command_with(valid_command, "sequence", 3), 22, peers, roster, 9001, MatchPhaseFlow.MatchPhase.PostRound, [MatchPhaseFlow.MatchPhase.ActiveRound], 1, GameCommandProtocol.GAMEPLAY_COMMANDS)
	_check_equal("wrong phase rejection consumes fresh sequence", invalid_phase_next["sequence_consumed"], true)


func _check_command_rejected(test_name: String, command: Variant, sender_id: int, peers: Array, roster: Dictionary, session_id: int, phase: int, last_sequence: int, expected_reason: String) -> void:
	var result = GameCommandProtocol.validate_envelope(command, sender_id, peers, roster, session_id, phase, [MatchPhaseFlow.MatchPhase.ActiveRound], last_sequence, GameCommandProtocol.GAMEPLAY_COMMANDS)
	_check_equal(test_name, result["accepted"], false)
	_check_equal(test_name + " reason", result["reason"], expected_reason)


func _command_with(command: Dictionary, key: String, value: Variant) -> Dictionary:
	var updated = command.duplicate(true)
	updated[key] = value
	return updated


func _test_match_entity_cleanup() -> void:
	var admiral_container = Node2D.new()
	var objective_container = Node2D.new()
	var ghost_container = Node2D.new()
	var first_entity = Node2D.new()
	var second_entity = Node2D.new()
	var preserved_level_child = Node2D.new()
	var ghost = Node2D.new()
	var admiral_for_cleanup = AdmiralScene.instantiate()
	admiral_container.add_child(first_entity)
	admiral_container.add_child(admiral_for_cleanup)
	objective_container.add_child(second_entity)
	objective_container.add_child(preserved_level_child)
	ghost_container.add_child(ghost)
	var registry = {1: first_entity, 2: second_entity}
	var objectives = {3: second_entity}

	MatchLifecycle.prepare_spawned_entities(admiral_container)
	_check_equal("match cleanup marks admirals before detaching them", admiral_for_cleanup.is_tearing_down, true)
	MatchLifecycle.clear_match_entities(admiral_container, objective_container, registry, objectives)
	_check_equal("match reset removes old admirals", admiral_container.get_child_count(), 0)
	_check_equal("match reset removes old objectives", objective_container.get_child_count(), 1)
	_check_equal("match reset preserves non-objective level children", objective_container.get_child(0), preserved_level_child)
	_check_equal("match reset clears admiral references", registry.size(), 0)
	_check_equal("match reset clears objective references", objectives.size(), 0)
	_check_equal("match reset frees removed entity", is_instance_valid(first_entity), false)
	_check_equal("match reset frees removed objective", is_instance_valid(second_entity), false)
	MatchLifecycle.clear_match_entities(admiral_container, objective_container, registry, objectives)
	_check_equal("repeated match cleanup remains stable", admiral_container.get_child_count() + registry.size() + objectives.size(), 0)
	MatchLifecycle.clear_transient_nodes(ghost_container)
	_check_equal("match reset clears transient ghosts", ghost_container.get_child_count(), 0)
	_check_equal("match reset frees transient ghosts", is_instance_valid(ghost), false)
	admiral_container.free()
	objective_container.free()
	ghost_container.free()


func _test_event_tracker_reset() -> void:
	var event_tracker = EventTracker.new()
	var event = ScoredEvent.new()
	event.init(1, 10, 1, -1, ScoredEvent.ScoreSource.AdmiralDamaged)
	event_tracker.store_event(event)
	event_tracker.reset_events()
	_check_equal("match reset clears score events", event_tracker.scored_events.size(), 0)
	_check_equal("match reset resets score event sequence", event_tracker.n, 0)
	event_tracker.free()


func _test_detached_admiral_visibility_callback() -> void:
	var admiral = AdmiralScene.instantiate()
	admiral.ghost_last_known_admiral_location(27)
	_check_equal("detached admiral visibility callback does not create fog timers", admiral.fog_of_war_timers.size(), 0)
	admiral.free()


func _test_score_rules() -> void:
	var scoring = {
		"admiral_damaged": 10,
		"admiral_destroyed": 30,
		"objective_damaged": 20,
		"objective_destroyed": 40,
	}
	_check_equal("admiral damage score source", GameRules.score_value_for_source(scoring, ScoredEvent.ScoreSource.AdmiralDamaged), 10)
	_check_equal("admiral destroyed score source", GameRules.score_value_for_source(scoring, ScoredEvent.ScoreSource.AdmiralDestroyed), 30)
	_check_equal("objective damage score source", GameRules.score_value_for_source(scoring, ScoredEvent.ScoreSource.ObjectiveDamaged), 20)
	_check_equal("objective destroyed score source", GameRules.score_value_for_source(scoring, ScoredEvent.ScoreSource.ObjectiveDestroyed), 40)
	_check_equal("unknown score source contributes zero", GameRules.score_value_for_source(scoring, 99), 0)
	_check_equal("non-priority score is unchanged", GameRules.apply_priority_multiplier(20, false, 4), 20)
	_check_equal("priority score applies multiplier", GameRules.apply_priority_multiplier(20, true, 4), 80)


func _test_speed_rules() -> void:
	_check_equal("no speed input preserves current speed", GameRules.speed_after_input(15.0, 0.0, 0.5, 10.0, 25.0, 100.0, 50.0), 15.0)
	_check_equal("positive input accelerates", GameRules.speed_after_input(15.0, 1.0, 0.1, 10.0, 25.0, 100.0, 50.0), 25.0)
	_check_equal("negative input decelerates", GameRules.speed_after_input(20.0, -1.0, 0.1, 10.0, 25.0, 100.0, 50.0), 15.0)
	_check_equal("acceleration clamps at maximum speed", GameRules.speed_after_input(24.0, 1.0, 0.1, 10.0, 25.0, 100.0, 50.0), 25.0)
	_check_equal("deceleration clamps at minimum speed", GameRules.speed_after_input(11.0, -1.0, 0.1, 10.0, 25.0, 100.0, 50.0), 10.0)
	_check_equal("idle fuel use matches configured rate", GameRules.movement_fuel_consumption(0.0, 0.5, 10.0, 10.0, 100.0, 55.0, 10.0), 5.0)
	_check_equal("moving fuel use matches configured formula", GameRules.movement_fuel_consumption(20.0, 0.5, 10.0, 10.0, 100.0, 55.0, 10.0), 127.5)
	_check_equal("finite destination accepted without guessed map bounds", GameRules.movement_destination_is_finite(Vector2(500, 300)), true)
	_check_equal("non-finite movement destination rejected", GameRules.movement_destination_is_finite(Vector2(INF, 300)), false)


func _test_movement_command_rules() -> void:
	var valid_payload = {"destination": Vector2(100, 200), "throttle": 0.5, "stopped": false}
	_check_equal("well-formed movement payload is valid", GameCommandProtocol.validate_movement_payload(valid_payload), true)
	_check_equal("movement payload rejects throttle above one", GameCommandProtocol.validate_movement_payload({"destination": Vector2(100, 200), "throttle": 1.1, "stopped": false}), false)
	_check_equal("movement payload allows large finite destination pending bounds design", GameCommandProtocol.validate_movement_payload({"destination": Vector2(20000, 200), "throttle": 0.5, "stopped": false}), true)
	_check_equal("movement payload rejects non-finite destination", GameCommandProtocol.validate_movement_payload({"destination": Vector2(INF, 200), "throttle": 0.5, "stopped": false}), false)
	_check_equal("movement payload rejects missing intent fields", GameCommandProtocol.validate_movement_payload({"destination": Vector2(100, 200)}), false)
	_check_equal("recon order payload accepts finite destination", GameCommandProtocol.validate_mission_payload(GameCommandProtocol.COMMAND_RECON_ORDER, {"destination": Vector2(100, 200)}), true)
	_check_equal("attack order payload accepts finite destination pending bounds design", GameCommandProtocol.validate_mission_payload(GameCommandProtocol.COMMAND_ATTACK_ORDER, {"destination": Vector2(20000, 200)}), true)
	_check_equal("attack order rejects non-finite destination", GameCommandProtocol.validate_mission_payload(GameCommandProtocol.COMMAND_ATTACK_ORDER, {"destination": Vector2(INF, 200)}), false)
	_check_equal("mission order payload rejects client-supplied resource claim", GameCommandProtocol.validate_mission_payload(GameCommandProtocol.COMMAND_ATTACK_ORDER, {"destination": Vector2(100, 200), "munitions": 999}), false)


func _test_mission_order_rules() -> void:
	_check_equal("eligible recon order is accepted", GameRules.mission_order_rejection(true, false, false, false, 100.0, 25.0, 4, false), "")
	_check_equal("active mission order is rejected", GameRules.mission_order_rejection(true, true, false, false, 100.0, 25.0, 4, false), "mission_cooldown")
	_check_equal("mission during cooldown is rejected", GameRules.mission_order_rejection(false, false, false, false, 100.0, 25.0, 4, false), "mission_cooldown")
	_check_equal("mission without avgas is rejected", GameRules.mission_order_rejection(true, false, false, false, 24.0, 25.0, 4, false), "no_aviation_fuel")
	_check_equal("attack without munitions is rejected", GameRules.mission_order_rejection(true, false, false, false, 100.0, 25.0, 0, true), "no_munitions")
	_check_equal("destroyed admiral cannot order a mission", GameRules.mission_order_rejection(true, false, true, false, 100.0, 25.0, 4, false), "admiral_destroyed")
	_check_equal("disconnected admiral cannot order a mission", GameRules.mission_order_rejection(true, false, false, true, 100.0, 25.0, 4, false), "admiral_disconnected")
	_check_equal("host accepts valid enemy hit", GameRules.host_hit_rejection(true, true, -1, 1, false, false, true, 1, 4, false), "")
	_check_equal("non-host cannot resolve a hit", GameRules.host_hit_rejection(false, true, -1, 1, false, false, true, 1, 4, false), "wrong_authority_or_phase")
	_check_equal("friendly target hit is rejected", GameRules.host_hit_rejection(true, true, -1, -1, false, false, true, 1, 4, false), "friendly_target")
	_check_equal("inactive attack is rejected", GameRules.host_hit_rejection(true, true, -1, 1, false, false, false, 1, 4, false), "inactive_attack")
	_check_equal("hit without onboard attack is rejected", GameRules.host_hit_rejection(true, true, -1, 1, false, false, true, 0, 4, false), "inactive_attack")
	_check_equal("destroyed target cannot receive another hit", GameRules.host_hit_rejection(true, true, -1, 1, false, false, true, 1, 4, true), "target_destroyed")


func _test_objective_damage_rules() -> void:
	var damaged = GameRules.objective_damage_result(5, 2)
	_check_equal("non-lethal objective damage reduces health", damaged["health"], 3)
	_check_equal("non-lethal objective remains alive", damaged["destroyed"], false)
	_check_equal("non-lethal objective selects damage score", damaged["score_source"], ScoredEvent.ScoreSource.ObjectiveDamaged)
	var destroyed = GameRules.objective_damage_result(2, 2)
	_check_equal("lethal objective damage reaches zero health", destroyed["health"], 0)
	_check_equal("lethal objective damage destroys objective", destroyed["destroyed"], true)
	_check_equal("lethal objective selects destruction score", destroyed["score_source"], ScoredEvent.ScoreSource.ObjectiveDestroyed)
	var overkilled = GameRules.objective_damage_result(1, 3)
	_check_equal("overkill preserves negative resulting health", overkilled["health"], -2)


func _test_host_hit_validation() -> void:
	_check_equal("host accepts eligible attack hit", GameRules.host_hit_rejection(true, true, -1, 1, false, false, true, 1, 4, false), "")
	_check_equal("client cannot apply attack hit", GameRules.host_hit_rejection(false, true, -1, 1, false, false, true, 1, 4, false), "wrong_authority_or_phase")
	_check_equal("hit is rejected outside active round", GameRules.host_hit_rejection(true, false, -1, 1, false, false, true, 1, 4, false), "wrong_authority_or_phase")
	_check_equal("friendly fire hit is rejected", GameRules.host_hit_rejection(true, true, -1, -1, false, false, true, 1, 4, false), "friendly_target")
	_check_equal("hit without attack mission is rejected", GameRules.host_hit_rejection(true, true, -1, 1, false, false, false, 1, 4, false), "inactive_attack")
	_check_equal("hit without ammunition is rejected", GameRules.host_hit_rejection(true, true, -1, 1, false, false, true, 1, 0, false), "inactive_attack")
	_check_equal("already destroyed target cannot be hit", GameRules.host_hit_rejection(true, true, -1, 1, false, false, true, 1, 4, true), "target_destroyed")


func _test_admiral_sync_authority() -> void:
	var admiral = AdmiralScene.instantiate()
	admiral.set_multiplayer_authority(27)
	var synchronizer = admiral.get_node("MultiplayerSynchronizer")
	_check_equal("remaining admiral sync properties preserve owner authority", synchronizer.get_multiplayer_authority(), 27)
	var replication = synchronizer.replication_config
	_check_equal("admiral position is no longer player-authority replicated", replication.get_properties().has(NodePath(".:position")), false)
	_check_equal("admiral rotation is no longer player-authority replicated", replication.get_properties().has(NodePath(".:rotation")), false)
	admiral.free()


func _test_stable_admiral_node_paths() -> void:
	var host_order = [1, 27, 42]
	var client_order = [42, 1, 27]
	var host_paths = {}
	var client_paths = {}
	for peer_id in host_order:
		host_paths[peer_id] = MatchLifecycle.admiral_node_name(peer_id)
	for peer_id in client_order:
		client_paths[peer_id] = MatchLifecycle.admiral_node_name(peer_id)
	_check_equal("admiral node paths do not depend on dictionary order", host_paths, client_paths)
	_check_equal("admiral node names are peer-specific", host_paths[27] != host_paths[42], true)


func _test_score_calculation() -> void:
	var objective_event = ScoredEvent.new()
	objective_event.init(1, 20, 1, -1, ScoredEvent.ScoreSource.ObjectiveDamaged)
	var pvp_event = ScoredEvent.new()
	pvp_event.init(2, 30, 2, 1, ScoredEvent.ScoreSource.AdmiralDestroyed)
	var second_objective_event = ScoredEvent.new()
	second_objective_event.init(3, 5, 1, -1, ScoredEvent.ScoreSource.ObjectiveDestroyed)
	var disconnected_event = ScoredEvent.new()
	disconnected_event.init(4, 7, 99, 1, ScoredEvent.ScoreSource.AdmiralDamaged)
	var tied_event = ScoredEvent.new()
	tied_event.init(5, 30, 3, 1, ScoredEvent.ScoreSource.AdmiralDestroyed)
	var players = {1: {"team": -1}, 2: {"team": 1}, 3: {"team": 1}}
	var events = [objective_event, pvp_event, second_objective_event, disconnected_event, tied_event]
	var scores = ScoreSheet.from_events(players, events)

	_check_equal("team one score", scores.team_scores["t1"], 25)
	_check_equal("team two score includes disconnected player event", scores.team_scores["t2"], 67)
	_check_equal("individual total score", scores.individual_scores[1], 25)
	_check_equal("objective score category", scores.individual_scores_objective[1], 25)
	_check_equal("player-versus-player score category", scores.individual_scores_pvp[2], 30)
	_check_equal("disconnected player has no individual row", scores.individual_scores.has(99), false)
	_check_equal("score order sorts highest total first", scores.individual_scores_array[0][0], 2)
	_check_equal("equal scores use ascending peer ID", scores.individual_scores_array[1][0], 3)
	var first_projection = scores.individual_scores_array.duplicate(true)
	scores.process_scores()
	_check_equal("repeated score projection has no duplicate rows", scores.individual_scores_array, first_projection)
	var independent_projection = ScoreSheet.from_events(players, events)
	_check_equal("fresh event aggregation matches projection", independent_projection.individual_scores_array, first_projection)
