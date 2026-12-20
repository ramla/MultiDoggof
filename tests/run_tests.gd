extends Node

const GameRules = preload("res://game_rules.gd")
const ScoreSheet = preload("res://score_sheet.gd")
const ScoredEvent = preload("res://scored_event.gd")

var passed = 0
var failed = 0


func _ready() -> void:
	_test_team_counts()
	_test_readiness()
	_test_team_selection()
	_test_objective_priorities()
	_test_client_phase_barrier()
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


func _test_readiness() -> void:
	_check_equal("all players ready", GameRules.are_all_players_ready({
		1: {"is_ready": true},
		2: {"is_ready": true},
	}), true)
	_check_equal("one unready player blocks readiness", GameRules.are_all_players_ready({
		1: {"is_ready": true},
		2: {"is_ready": false},
	}), false)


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


func _test_score_calculation() -> void:
	var players = {1: {"team": -1}, 2: {"team": 1}}
	var scores = ScoreSheet.new()
	scores.init(players)

	var objective_event = ScoredEvent.new()
	objective_event.init(1, 20, 1, -1, ScoredEvent.ScoreSource.ObjectiveDamaged)
	scores.process_event(objective_event)
	var pvp_event = ScoredEvent.new()
	pvp_event.init(2, 30, 2, 1, ScoredEvent.ScoreSource.AdmiralDestroyed)
	scores.process_event(pvp_event)
	var second_objective_event = ScoredEvent.new()
	second_objective_event.init(3, 5, 1, -1, ScoredEvent.ScoreSource.ObjectiveDestroyed)
	scores.process_event(second_objective_event)
	scores.process_scores()

	_check_equal("team one score", scores.team_scores["t1"], 25)
	_check_equal("team two score", scores.team_scores["t2"], 30)
	_check_equal("individual total score", scores.individual_scores[1], 25)
	_check_equal("objective score category", scores.individual_scores_objective[1], 25)
	_check_equal("player-versus-player score category", scores.individual_scores_pvp[2], 30)
	_check_equal("score order sorts highest total first", scores.individual_scores_array[0][0], 2)
