extends RefCounted
class_name GameRules


static func lobby_player_record(os_id, playername: String, is_ready: bool, team: int) -> Dictionary:
	return {
		"os_id": os_id,
		"playername": playername,
		"is_ready": is_ready,
		"team": team,
	}


static func upsert_lobby_player(playerbase: Dictionary, peer_id: int, player: Dictionary) -> Dictionary:
	var updated_playerbase = lobby_roster_snapshot(playerbase)
	updated_playerbase[peer_id] = lobby_player_record(
		player.get("os_id", ""),
		player.get("playername", ""),
		player.get("is_ready", false),
		player.get("team", 0)
	)
	return updated_playerbase


static func remove_lobby_player(playerbase: Dictionary, peer_id: int) -> Dictionary:
	var updated_playerbase = lobby_roster_snapshot(playerbase)
	updated_playerbase.erase(peer_id)
	return updated_playerbase


static func lobby_roster_snapshot(playerbase: Dictionary) -> Dictionary:
	var snapshot = {}
	for peer_id in playerbase:
		var player = playerbase[peer_id]
		snapshot[peer_id] = lobby_player_record(
			player.get("os_id", ""),
			player.get("playername", ""),
			player.get("is_ready", false),
			player.get("team", 0)
		)
	return snapshot


static func score_value_for_source(scoring_settings: Dictionary, source: int) -> int:
	match source:
		ScoredEvent.ScoreSource.AdmiralDamaged:
			return scoring_settings.get("admiral_damaged", 0)
		ScoredEvent.ScoreSource.AdmiralDestroyed:
			return scoring_settings.get("admiral_destroyed", 0)
		ScoredEvent.ScoreSource.ObjectiveDamaged:
			return scoring_settings.get("objective_damaged", 0)
		ScoredEvent.ScoreSource.ObjectiveDestroyed:
			return scoring_settings.get("objective_destroyed", 0)
	return 0


static func apply_priority_multiplier(base_score: int, is_priority: bool, priority_multiplier: int) -> int:
	if is_priority:
		return base_score * priority_multiplier
	return base_score


static func speed_after_input(current_speed: float, speed_input: float, delta: float, min_speed: float, max_speed: float, max_accel: float, max_decel: float) -> float:
	if speed_input == 0.0:
		return current_speed
	var rate = max_accel if speed_input > 0.0 else max_decel
	return clampf(current_speed + delta * speed_input * rate, min_speed, max_speed)


static func objective_damage_result(current_health: int, damage: int) -> Dictionary:
	var resulting_health = current_health - damage
	var destroyed = resulting_health <= 0
	return {
		"health": resulting_health,
		"destroyed": destroyed,
		"score_source": ScoredEvent.ScoreSource.ObjectiveDestroyed if destroyed else ScoredEvent.ScoreSource.ObjectiveDamaged,
	}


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
