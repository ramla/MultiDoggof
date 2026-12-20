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


static func readiness_from_hesitation(is_hesitating: bool) -> bool:
	return not is_hesitating


static func lobby_update_matches_sender(sender_id: int, claimed_player_id: int) -> bool:
	return sender_id == claimed_player_id


static func lobby_can_launch(is_host: bool, already_launched: bool, playerbase: Dictionary) -> bool:
	if not is_host or already_launched or not are_all_players_ready(playerbase):
		return false
	var counts = count_team_assignments(playerbase)
	return counts["all_in_team"] and counts["team1"] >= 1 and counts["team2"] >= 1


static func team_with_fewer_players(playerbase: Dictionary, tie_breaker: int) -> int:
	var team_delta = 0
	for player in playerbase.values():
		team_delta += player["team"]
	if team_delta > 0:
		return -1
	if team_delta < 0:
		return 1
	return -1 if tie_breaker == 0 else 1


static func should_start_launch_countdown(is_host: bool, already_launched: bool, all_ready: bool, all_in_team: bool, team1_count: int, team2_count: int) -> bool:
	return is_host and not already_launched and all_ready and all_in_team and team1_count >= 1 and team2_count >= 1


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


static func format_countdown(time_left: float) -> String:
	var total_seconds = maxi(0, int(time_left))
	var minutes = total_seconds / 60
	var seconds = total_seconds % 60
	return "%d:%02d" % [minutes, seconds]


static func prepost_timer_remaining(is_post_round: bool, pre_round_remaining: float, post_round_remaining: float) -> float:
	return post_round_remaining if is_post_round else pre_round_remaining


static func round_timer_remaining(round_is_running: bool, configured_duration: float, remaining_time: float) -> float:
	return remaining_time if round_is_running else configured_duration
