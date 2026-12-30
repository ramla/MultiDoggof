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


static func movement_fuel_consumption(speed: float, delta: float, min_speed: float, idle_consumption: float, base_consumption: float, inefficiency: float, divider: float) -> float:
	if speed < min_speed - 1.0:
		return idle_consumption * delta
	return ((base_consumption * speed + inefficiency * (speed - min_speed)) * delta) / divider


static func movement_destination_is_finite(destination: Vector2) -> bool:
	return is_finite(destination.x) and is_finite(destination.y)


static func mission_order_rejection(is_ready: bool, mission_active: bool, is_destroyed: bool, is_disconnected: bool, aviation_fuel: float, aviation_fuel_cost: float, munitions: int, requires_munitions: bool) -> String:
	if is_destroyed:
		return "admiral_destroyed"
	if is_disconnected:
		return "admiral_disconnected"
	if mission_active or not is_ready:
		return "mission_cooldown"
	if aviation_fuel < aviation_fuel_cost:
		return "no_aviation_fuel"
	if requires_munitions and munitions <= 0:
		return "no_munitions"
	return ""


static func host_hit_rejection(is_host: bool, active_round: bool, attacker_team: int, target_team: int, attacker_destroyed: bool, attacker_disconnected: bool, mission_active: bool, munitions_onboard: int, munitions: int, target_destroyed: bool) -> String:
	if not is_host or not active_round:
		return "wrong_authority_or_phase"
	if attacker_destroyed or attacker_disconnected:
		return "invalid_attacker"
	if attacker_team == target_team:
		return "friendly_target"
	if target_destroyed:
		return "target_destroyed"
	if not mission_active or munitions_onboard <= 0 or munitions <= 0:
		return "inactive_attack"
	return ""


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


static func client_state_sender_is_valid(sender_id: int, claimed_player_id: int, connected_peer_ids: Variant, playerbase: Dictionary, expected_phase: int, current_phase: int) -> bool:
	if sender_id <= 1 or sender_id != claimed_player_id or not connected_peer_ids.has(sender_id) or not playerbase.has(sender_id):
		return false
	return current_phase == expected_phase


static func lobby_can_launch(is_host: bool, already_launched: bool, playerbase: Dictionary, lobby_rebuild_complete: bool = true) -> bool:
	if not is_host or already_launched or not lobby_rebuild_complete or not are_all_players_ready(playerbase):
		return false
	var counts = count_team_assignments(playerbase)
	return counts["all_in_team"] and counts["team1"] >= 1 and counts["team2"] >= 1


static func lobby_reannounce_complete(expected_peer_ids: Array, seen_peer_ids: Dictionary) -> bool:
	for peer_id in expected_peer_ids:
		if not seen_peer_ids.get(peer_id, false):
			return false
	return true


static func lobby_announcement_readiness(is_ready: bool, quick_launch: bool, is_postgame_reannounce: bool) -> bool:
	if is_postgame_reannounce:
		return false
	return true if quick_launch else is_ready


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
