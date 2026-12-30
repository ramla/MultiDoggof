extends Node
class_name MainScene

var server = preload("res://server.tscn")
var serverinstance = server.instantiate()
var lobby_player = preload("res://lobby_player.tscn")
var lobby_players = {}

var local_id = 0
var local_osid = OS.get_unique_id()
var local_playername: String
var local_ready = false
var local_team = 0
var start_timer = Timer.new()
var ticktimer = Timer.new()
var orientation_timer = Timer.new()

var playerbase = {}
var last_round_playerbase = {}

var game_settings = Overseer.game_settings
var settingsmanager = SettingsManager.new()

var port = game_settings["port"]
var default_team = 0
var upnp = false
var hosting = false
var launched = false
var all_ready = false
var all_in_team = false
var team1_count = 0
var team2_count = 0
var countdown: int
var match_session_counter: int = 0
var awaiting_lobby_reannounce: bool = false
var lobby_reannounce_expected: Array = []
var lobby_reannounce_seen: Dictionary = {}
var postgame_launch_locked: bool = false

@onready var addressbox = %AddressTextBox
@onready var infobox = %Infobox
@onready var namebox = %NameTextBox

var peer = ENetMultiplayerPeer.new()
# A MultiplayerPeer implementation that should be passed to MultiplayerAPI.multiplayer_peer after being initialized as either a client, server, or mesh. Events can then be handled by connecting to MultiplayerAPI signals.
# ENet's purpose is to provide a relatively thin, simple and robust network communication layer on top of UDP (User Datagram Protocol).

func _ready():
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	serverinstance.connect("player_disconnected", _on_player_disconnected)
	serverinstance.connect("put_infoboxline", _on_put_infoboxline)
	
	$Game.connect("game_over", _on_game_over)
	#print(OS.get_unique_id())
	
	%UPnPButton.connect("toggled", _on_upnp_button_toggled)
	%ProgressButton.connect("button_down", _on_team_select_progress)
	%FurtherButton.connect("button_down", _on_team_select_further)
	%ScoreButton.connect("pressed", _on_score_button_pressed)
	
	add_child(start_timer)
	start_timer.one_shot = true
	start_timer.wait_time = game_settings["launch_timer"]
	start_timer.connect("timeout", _on_start_timer_timeout)
	add_child(ticktimer)
	ticktimer.wait_time = .5
	ticktimer.connect("timeout", _on_tick)
	ticktimer.start()
	add_child(orientation_timer)
	orientation_timer.one_shot = true
	orientation_timer.wait_time = 5
	orientation_timer.connect("timeout", _on_orientation_timer_timeout)
	
	namebox.text = settingsmanager.get_setting("user", "name", "")
	addressbox.text = settingsmanager.get_setting("user", "last_server", "127.0.0.1")
	
func _process(_delta):
	if start_timer.is_stopped():
		%MotivationalLabel["text"] = "Do not hesitate"
	else:
		countdown = start_timer.time_left
		%MotivationalLabel["text"] = "Starting in " + str(countdown+1)

func are_we_there_yet():
	all_ready = GameRules.are_all_players_ready(playerbase)

func team_count():
	var counts = GameRules.count_team_assignments(playerbase)
	team1_count = counts["team1"]
	team2_count = counts["team2"]
	all_in_team = counts["all_in_team"]
	%PlayerCount1.text = str(team1_count)
	%PlayerCount2.text = str(team2_count)
	if local_team == -1:
		%ProgressButton["theme_override_colors/font_color"] = game_settings["blue"]
		%FurtherButton["theme_override_colors/font_color"] = game_settings["red"]
	elif local_team == 1:
		%ProgressButton["theme_override_colors/font_color"] = game_settings["red"]
		%FurtherButton["theme_override_colors/font_color"] = game_settings["blue"]

func _on_put_infoboxline(blurt):
	infobox.text += blurt

func _on_connection_failed():
	print("Connection failed")
	infobox.text += infobox.text + "\nConnection failed"

func _on_connected_to_server():
	# The ENet peer ID is authoritative only after the connection completes.
	local_id = multiplayer.get_unique_id()
	if not multiplayer.peer_disconnected.is_connected(_on_player_disconnected):
		multiplayer.peer_disconnected.connect(_on_player_disconnected)
	if Overseer.debug["quick_launch"]:
		#commenting all team autoselect code
		#local_team = get_team_least_players()
		local_ready = true
	announce_player.rpc_id(1, local_id, local_osid, namebox["text"], local_ready, local_team)
	infobox.text += "\nJoined lobby"

func _on_server_disconnected():
	print("Disconnected from server")
	infobox.text += "Disconnected from server"
	
func _on_player_disconnected(id):
	infobox.text += "Player id " + str(id) + "disconnected from server"
	playerbase = GameRules.remove_lobby_player(playerbase, id)
	if hosting and awaiting_lobby_reannounce:
		lobby_reannounce_expected.erase(id)
		lobby_reannounce_seen.erase(id)
		if GameRules.lobby_reannounce_complete(lobby_reannounce_expected, lobby_reannounce_seen):
			awaiting_lobby_reannounce = false
	if lobby_players.has(id):
		lobby_players[id].queue_free()
		lobby_players.erase(id)
	$Game.handle_disconnected_player(id)
	if hosting:
		_refresh_launch_countdown()
	else:
		team_count()

func _on_host_buttonpress():
	if not hosting:
		if Overseer.debug["quick_launch"]:
			local_ready = true
		add_child(serverinstance)
		addressbox.text = "Lobby started!"
		infobox.text += "Server bound to all interfaces: " + str(IP.get_local_addresses())
		hosting = true
		local_playername = namebox["text"]
		if local_playername == null:
			local_playername = "Hostcuck"
		local_id = multiplayer.get_unique_id()
		update_player(local_id, local_osid, local_playername, local_ready, local_team)
	else:
		serverinstance.terminate()
		remove_child(serverinstance)
		addressbox.text = "127.0.0.1"
		infobox.text += "Lobby closed"
		hosting = false
		local_id = 0

func _on_join_buttonpress():
	if addressbox.text == "":
		infobox.text += "Address field empty!"
		return
	elif hosting == true:
		infobox.text += "\nStill hosting! Click \"Host\" to close lobby"
		return
	infobox.text += "Connecting to " + (addressbox.text) + ":" + str(port)
	peer.create_client(addressbox.text, port)
	multiplayer.multiplayer_peer = peer
	local_id = multiplayer.get_unique_id()
	settingsmanager.set_setting("user", "last_server", addressbox.text)

func launch(new_playerbase, session_id):
	$Game.begin_match(new_playerbase, local_team, session_id)
	$ScoreTable.update_players(new_playerbase)
	$Menu.hide()
	$Game.show()

@rpc("authority", "reliable")
func begin_match(new_playerbase, session_id: int):
	orientation_timer.stop()
	$ScoreTable.hide()
	%ScoreButton.hide()
	launch(new_playerbase, session_id)
	launched = true
	ticktimer.stop()

func _on_game_over():
	$ScoreTable.show()
	$ScoreTable.draw_scores()
	if hosting:
		unready.rpc()
	$Game.hide()
	$Menu.show()
	%ScoreButton.show()

@rpc("any_peer", "reliable")
#commenting all team autoselect code
func announce_player(in_multi_id, in_os_id, in_playername, in_is_ready: bool = false, in_team: int = 0, is_user_update: bool = true): #get_team_least_players()):
	var sender_id = multiplayer.get_remote_sender_id()
	if sender_id != 0:
		if hosting and not GameRules.lobby_update_matches_sender(sender_id, in_multi_id):
			push_warning("Rejected lobby update: peer %s claimed player %s" % [sender_id, in_multi_id])
			return
		if not hosting and sender_id != 1:
			return
	var playername
	var is_postgame_reannounce = hosting and awaiting_lobby_reannounce and lobby_reannounce_expected.has(in_multi_id) and not is_user_update
	# Returning peers must be recorded as hesitating even if their old ready
	# value arrives before their lobby controls have refreshed. Debug quick-launch
	# must not override this postgame reset.
	in_is_ready = GameRules.lobby_announcement_readiness(in_is_ready, Overseer.debug["quick_launch"], is_postgame_reannounce)
	if in_playername == "":
		if in_multi_id != 1: playername = "Landcuck " + str(in_multi_id)
		else: playername = "Hostcuck"
	else: playername = in_playername
	playername = playername.left(16)
	if in_multi_id == local_id:
		local_team = in_team
	update_player(in_multi_id,in_os_id,playername,in_is_ready,in_team)
	#print(local_id, " updated player ", in_multi_id, " ", playername.left(16), " ", in_team)
	
	if hosting:
		if is_user_update and (sender_id == 0 or sender_id == in_multi_id):
			postgame_launch_locked = false
		if awaiting_lobby_reannounce and lobby_reannounce_expected.has(in_multi_id):
			lobby_reannounce_seen[in_multi_id] = true
			if GameRules.lobby_reannounce_complete(lobby_reannounce_expected, lobby_reannounce_seen):
				awaiting_lobby_reannounce = false
				print("Lobby roster rebuilt after match; launch remains gated on fresh readiness")
		for id in playerbase:
			var player = playerbase[id]
			announce_player.rpc(id, player["os_id"], player["playername"], player["is_ready"], player["team"], false)
			#print("announced multi_id: ", in_multi_id, " == ", pl_id, " ", player["playername"], " ", player["os_id"], " ", player["is_ready"], " ", player["team"])
		_refresh_launch_countdown()

#commenting all team autoselect code
func update_player(in_multi_id, in_os_id, in_playername, in_is_ready = false, in_team = 0): #get_team_least_players()):
	if in_playername == "" && hosting:
		in_playername = "Hostcuck"
	
	#commenting all team autoselect code
	#if hosting && in_team == 0: 
		#in_team = get_team_least_players()
		#local_team = in_team
	
	if not in_multi_id in playerbase:
		var new_lobby_player = lobby_player.instantiate()
		%PlayerList.add_child(new_lobby_player)
		lobby_players[in_multi_id] = new_lobby_player
	lobby_players[in_multi_id].update(in_playername, in_is_ready, in_team, local_team)
	for id in lobby_players:
		lobby_players[id].refresh_team_color(local_team)

	playerbase = GameRules.upsert_lobby_player(playerbase, in_multi_id, GameRules.lobby_player_record(in_os_id, in_playername, in_is_ready, in_team))

@rpc("reliable")
func announce_game_settings():
	#TODO: pass host's game settings to clients
	pass

@rpc("call_local")
func announce_message(multi_id, message):
	infobox.text += playerbase[multi_id]["playername"] + ": " + str(message)

func get_team_least_players():
	var tie_breaker = randi() % 2
	default_team = GameRules.team_with_fewer_players(playerbase, tie_breaker)
	print("random team tie-breaker: ", tie_breaker)
	return default_team

func _on_upnp_button_toggled(toggle_position):
	upnp = toggle_position

func _on_ready_button_toggled(toggle_position):
	local_ready = GameRules.readiness_from_hesitation(toggle_position)
	_submit_local_lobby_update()
	settingsmanager.set_setting("user", "name", namebox.text)

func _submit_local_lobby_update():
	var playername = namebox.text
	if playername == "" and local_playername != null:
		playername = local_playername
	update_player(local_id, local_osid, playername, local_ready, local_team)
	if hosting:
		announce_player(local_id, local_osid, playername, local_ready, local_team)
	else:
		announce_player.rpc_id(1, local_id, local_osid, playername, local_ready, local_team)

func _on_score_button_pressed():
	$ScoreTable.show()

func _on_team_select_progress():
	if local_team == 1:
		_set_local_hesitating(true)
	local_team = -1
	local_playername = namebox.text
	_submit_local_lobby_update()
		
func _on_team_select_further():
	if local_team == -1:
		_set_local_hesitating(true)
	local_team = 1
	local_playername = namebox.text
	_submit_local_lobby_update()

func _set_local_hesitating(is_hesitating: bool):
	local_ready = GameRules.readiness_from_hesitation(is_hesitating)
	%ReadyButton.set_pressed_no_signal(is_hesitating)

func _on_start_timer_timeout():
	if not hosting:
		return
	# Revalidate the authoritative lobby snapshot after the countdown. A client
	# readiness/team change may have arrived near the timeout boundary.
	are_we_there_yet()
	team_count()
	if not GameRules.lobby_can_launch(hosting, launched, playerbase, not awaiting_lobby_reannounce and not postgame_launch_locked):
		return
	var roster_snapshot = GameRules.lobby_roster_snapshot(playerbase)
	match_session_counter = maxi(match_session_counter + 1, int(Time.get_ticks_usec() & 0x7fffffff))
	var session_id = match_session_counter
	begin_match(roster_snapshot, session_id)
	begin_match.rpc(roster_snapshot, session_id)

func _on_tick():
	_refresh_launch_countdown()

func _refresh_launch_countdown():
	are_we_there_yet()
	team_count()
	var launch_conditions_met = GameRules.lobby_can_launch(hosting, launched, playerbase, not awaiting_lobby_reannounce and not postgame_launch_locked)
	if launch_conditions_met:
		if start_timer.is_stopped():
			start_timer.start()
	else:
		start_timer.stop()

@rpc("call_local", "reliable")
func unready():
	# Do not depend on CheckButton.set_pressed() emitting `toggled`: readiness
	# must be reset explicitly on every peer before any reannouncement is sent.
	%ReadyButton.set_pressed_no_signal(true)
	local_ready = false
	all_ready = false
	all_in_team = false
	launched = false
	postgame_launch_locked = true
	start_timer.stop()
	last_round_playerbase = GameRules.lobby_roster_snapshot(playerbase)
	if hosting:
		lobby_reannounce_expected = playerbase.keys()
		lobby_reannounce_seen.clear()
		lobby_reannounce_seen[local_id] = true
		awaiting_lobby_reannounce = not GameRules.lobby_reannounce_complete(lobby_reannounce_expected, lobby_reannounce_seen)
	playerbase.clear()
	lobby_players.clear()
	for lobbyist in %PlayerList.get_children():
		%PlayerList.remove_child(lobbyist)
	update_player(local_id, local_osid, local_playername, local_ready, local_team)
	if hosting:
		if awaiting_lobby_reannounce and GameRules.lobby_reannounce_complete(lobby_reannounce_expected, lobby_reannounce_seen):
			awaiting_lobby_reannounce = false
		request_announce_player.rpc()
	orientation_timer.start()

@rpc("authority", "reliable")
func request_announce_player():
	announce_player.rpc_id(1, local_id, local_osid, namebox["text"], local_ready, local_team, false)

func _on_orientation_timer_timeout():
	#print("ticktimer starting")
	ticktimer.start()
	if hosting and not launched:
		$Game.ready_to_receive = false
