extends Node
class_name GameState

enum State { Lobby, Waiting4Spawn, Waiting4Objectives, Waiting4Round2Start, Active, PostRound }

var current_state: State = State.Lobby
var previous_state: State = State.Lobby
var state_history: Array = []
var state_transitions: Array = []

signal state_changed(from_state, to_state)

func _ready():
	pass

func init():
	state_history = []
	state_transitions = []
	current_state = State.Lobby
	previous_state = State.Lobby
	return current_state

func transition(new_state: State) -> State:
	if new_state == current_state:
		return current_state
	
	previous_state = current_state
	current_state = new_state
	
	if not state_history.has(new_state):
		state_history.append(new_state)
	
	state_transitions.append({
		"from": previous_state,
		"to": current_state,
		"tick": get_tick()
	})
	
	state_changed.emit(previous_state, current_state)
	return current_state

func get_current_state():
	return current_state

func get_previous_state():
	return previous_state

func get_state_history():
	return state_history

func get_state_transitions():
	return state_transitions

func is_in_state(state: State):
	return current_state == state

func is_transitioning_to(state: State):
	return previous_state != state && current_state == state

func get_time_in_state(state: State, delta: float) -> float:
	if current_state == state:
		return get_time_in_state_delta()
	return 0.0

func get_time_in_state_delta() -> float:
	# This will be implemented when we have access to the game tick
	return 0.0

func get_tick() -> int:
	# This will be implemented when we have access to the game tick
	return 0
