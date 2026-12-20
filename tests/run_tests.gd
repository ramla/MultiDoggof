extends Node

const GameRules = preload("res://game_rules.gd")
const MatchPhaseFlow = preload("res://match_phase_flow.gd")
const MatchLifecycle = preload("res://match_lifecycle.gd")
const ScoreSheet = preload("res://score_sheet.gd")
const ScoredEvent = preload("res://scored_event.gd")
const EventTracker = preload("res://event_tracker.gd")
const AdmiralScene = preload("res://admiral.tscn")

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
	_test_hud_timer_selection()
	_test_match_entity_cleanup()
	_test_event_tracker_reset()
	_test_score_rules()
	_test_speed_rules()
	_test_objective_damage_rules()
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
	_check_equal("lobby launch gate reads player readiness records", GameRules.lobby_can_launch(true, false, {
		1: {"is_ready": true, "team": -1},
		2: {"is_ready": false, "team": 1},
	}), false)
	_check_equal("ready opposing teams can launch", GameRules.lobby_can_launch(true, false, {
		1: {"is_ready": true, "team": -1},
		2: {"is_ready": true, "team": 1},
	}), true)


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


func _test_match_entity_cleanup() -> void:
	var admiral_container = Node2D.new()
	var objective_container = Node2D.new()
	var ghost_container = Node2D.new()
	var first_entity = Node2D.new()
	var second_entity = Node2D.new()
	var preserved_level_child = Node2D.new()
	var ghost = Node2D.new()
	admiral_container.add_child(first_entity)
	objective_container.add_child(second_entity)
	objective_container.add_child(preserved_level_child)
	ghost_container.add_child(ghost)
	var registry = {1: first_entity, 2: second_entity}
	var objectives = {3: second_entity}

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


func _test_admiral_sync_authority() -> void:
	var admiral = AdmiralScene.instantiate()
	admiral.set_multiplayer_authority(27)
	var synchronizer = admiral.get_node("MultiplayerSynchronizer")
	_check_equal("admiral synchronizer shares player authority", synchronizer.get_multiplayer_authority(), 27)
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
