extends RefCounted
class_name GameRules


static func count_team_assignments(playerbase: Dictionary) -> Dictionary:
	var counts = {
		"team1": 0,
		"team2": 0,
		"all_in_team": true,
	}
	for player in playerbase.values():
		if player["team"] == -1:
			counts["team1"] += 1
		elif player["team"] == 1:
			counts["team2"] += 1
	if counts["team1"] + counts["team2"] != playerbase.size():
		counts["all_in_team"] = false
	return counts


static func are_all_players_ready(playerbase: Dictionary) -> bool:
	for player in playerbase.values():
		if not player["is_ready"]:
			return false
	return true


static func team_with_fewer_players(playerbase: Dictionary, tie_breaker: int) -> int:
	var team_delta = 0
	for player in playerbase.values():
		team_delta += player["team"]
	if team_delta > 0:
		return -1
	if team_delta < 0:
		return 1
	return -1 if tie_breaker == 0 else 1


static func objective_priority_set(priority_index: int, objective_count: int = 3) -> Array[bool]:
	var priorities: Array[bool] = []
	for index in range(objective_count):
		priorities.append(index == priority_index)
	return priorities


static func all_clients_reached_state(client_states: Dictionary, expected_state: int) -> bool:
	for state in client_states.values():
		if state != expected_state:
			return false
	return true
