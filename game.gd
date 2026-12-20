extends Node2D

const MatchPhaseFlow = preload("res://match_phase_flow.gd")
const MatchLifecycle = preload("res://match_lifecycle.gd")
const ClientState = MatchPhaseFlow.ClientState

signal game_over
signal basic_init_ready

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
	local_objective_priorities = in_objectives
	#print(local_id, " received objectives ", in_objectives)
	objectives_received = true
	load_objectives()
	local_state = ClientState.Waiting4Round2Start
	update_client_state.rpc_id(1, local_id, local_state)
	fail_timer.start()
	print(local_id, " WAITING for round 2 start")

@rpc("reliable", "call_local")
func distribute_codenames(in_codename_set):
	codename_set = in_codename_set
	#print("codenames received @ ", local_id)

func load_objectives():
	var i = 0
	MatchLifecycle.clear_spawned_entities($Level, objectives)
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

func reset(new_admirals,new_local_team):
	self.local_id = get_tree().get_multiplayer().get_unique_id()
	self.hosting = get_tree().get_multiplayer().is_server()
	
	MatchLifecycle.clear_spawned_entities($Admirals, admirals)
	running = false
	clients_ready = false
	pre_round_timer.stop()
	round_timer.stop()
	post_round_timer.stop()
	fail_timer.stop()
	client_state_check_timer.stop()
	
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
		update_client_state.rpc_id(1, local_id, local_state)
		print(local_id, " called update_client_state ", str(local_state), " (waiting 4 spawn)")
		
	start_round_timer_chain()

@rpc("reliable", "call_local")
func spawn(in_playerbase):
	playerbase = in_playerbase
	for id in playerbase:
		var admiral = playerbase[id]
		var admiral_instance = admiral_scene.instantiate()
		admiral_instance.name = MatchLifecycle.admiral_node_name(id)
		admiral_instance.init(id, admiral["playername"], admiral["team"], local_team, local_id)
		admiral_instance.get_node("MultiplayerSynchronizer").set_multiplayer_authority(id)
		$Admirals.add_child(admiral_instance)
		admirals[id] = admiral_instance
	print(local_id, " spawned admirals")
	if !hosting:
		local_state = ClientState.Waiting4Objectives
		fail_timer.start()
		update_client_state.rpc_id(1, local_id, local_state)
		print(local_id, " called update_client_state ", local_state, " (w/4objectives), fail timer started")

func init_client_state_checklist(in_admirals):
	client_state_checklist = {}
	for i in in_admirals:
		if i != 1:
			client_state_checklist[i] = null
	client_state_checklist_initialized = true
	print(local_id, " ClientState checklist initialized w/ false for each client id.")

func start_round_timer_chain():
	pre_round_timer.wait_time = game_settings["pre_round_length"]
	round_timer.wait_time = game_settings["round_length"]
	post_round_timer.wait_time = game_settings["post_round_length"]

	pre_round_timer.one_shot = true
	round_timer.one_shot = true
	post_round_timer.one_shot = true
	pre_round_timer.start()
	print(local_id, " started pre_round_timer")

func handle_disconnected_player(id):
	if running:
		admirals[id].disconnect_admiral()
	get_owner().playerbase.erase(id)

func _on_pre_round_timer_timeout():
	if hosting:
		fail_timer.start()
		if clients_ready:
			print("HOST: PRE ROUND over. clients ready, starting round timer")
			fail_timer.stop()
			start_round_timer.rpc()
		else: print("HOST: PRE ROUND over. clients NOT READY, fail timer is our last chance!")

@rpc("call_local", "reliable")
func start_round_timer():
	if !running:
		ready_to_receive = true
		pre_round_timer.stop()
		running = true
		round_timer.start()
		clients_ready = false
		admirals[local_id].start_round()
		tick = 0
		ticktimer.start()
		print(local_id, " started round timer")

func _on_round_timer_timeout():
	if hosting:
		start_post_round_timer.rpc()

@rpc("call_local","reliable")
func start_post_round_timer():
	$EventTracker.transmit_events()
	post_round_timer.start()
	admirals[local_id].start_post_round()

func _on_post_round_timer_timeout():
	running = false
	var local_admiral = admirals.get(local_id)
	if is_instance_valid(local_admiral):
		local_admiral.get_node("HUD").visible = false
	local_state = ClientState.Lobby
	# The host is already local to the authority and must not RPC to itself.
	if not hosting:
		update_client_state.rpc_id(1, local_id, local_state)

	game_over.emit()

func _on_fail_timer_timeout():
	if hosting:
		#intent is to return to lobby instead, but for now let's just go ahead and start the round
		if clients_ready:
			print("FAIL TIMER TIMEOUT w/ clients_ready == true, starting round")
		else:
			print("LAUNCH FAILED")
			var local_admiral = admirals.get(local_id)
			if is_instance_valid(local_admiral):
				local_admiral.cprint("GAME LAUNCH FAILED")
			else:
				push_error("GAME LAUNCH FAILED: local admiral is not spawned")
	else:
		if !status_successfully_sent:
			update_client_state.rpc_id(1, local_id, local_state)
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
func update_client_state(in_client_id, in_client_state: ClientState):
	if ready_to_receive:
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
			#ready_to_receive = false
			init_client_state_checklist(admirals)
			print("HOST LAUNCHING ?")
			clients_ready = true

@rpc("reliable")
func confirm_received(received_state):
	if received_state == local_state:
		status_successfully_sent = true
		print(local_id, " got host confirmation for state update: ", received_state, " ==> fail timer stopped") # timer has sth to do with this? anyway it's a succes
	else: print(local_id, " got host confirmation for state update: ", received_state, " ==> received unexpected state confirmation")
