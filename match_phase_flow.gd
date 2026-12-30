extends RefCounted
class_name MatchPhaseFlow


# Keep these integer values stable: they are sent in the existing
# update_client_state/confirm_received RPC exchange.
enum ClientState { Lobby, Waiting4Spawn, Waiting4Objectives, Waiting4Round2Start }


enum BarrierAction { None, SpawnAdmirals, DistributeObjectives, StartRound }


# This is the local match lifecycle model. ClientState below remains the
# separate readiness/barrier protocol and its integer values must stay stable.
enum MatchPhase { Lobby, WaitingForSpawn, WaitingForObjectives, WaitingForRoundStart, ActiveRound, PostRound }


enum PhaseEvent { ResetToLobby, MatchLaunched, AdmiralsSpawned, ObjectivesDistributed, RoundStarted, RoundEnded, MatchEnded }


static func can_transition_match_phase(phase: int, event: int) -> bool:
	if event == PhaseEvent.ResetToLobby:
		return true
	match phase:
		MatchPhase.Lobby:
			return event == PhaseEvent.MatchLaunched
		MatchPhase.WaitingForSpawn:
			return event == PhaseEvent.AdmiralsSpawned
		MatchPhase.WaitingForObjectives:
			return event == PhaseEvent.ObjectivesDistributed
		MatchPhase.WaitingForRoundStart:
			return event == PhaseEvent.RoundStarted
		MatchPhase.ActiveRound:
			return event == PhaseEvent.RoundEnded
		MatchPhase.PostRound:
			return event == PhaseEvent.MatchEnded
	return false


static func next_match_phase(phase: int, event: int) -> int:
	if not can_transition_match_phase(phase, event):
		return phase
	if event == PhaseEvent.ResetToLobby or event == PhaseEvent.MatchEnded:
		return MatchPhase.Lobby
	match event:
		PhaseEvent.MatchLaunched:
			return MatchPhase.WaitingForSpawn
		PhaseEvent.AdmiralsSpawned:
			return MatchPhase.WaitingForObjectives
		PhaseEvent.ObjectivesDistributed:
			return MatchPhase.WaitingForRoundStart
		PhaseEvent.RoundStarted:
			return MatchPhase.ActiveRound
		PhaseEvent.RoundEnded:
			return MatchPhase.PostRound
	return phase


static func action_for_barrier(state: int) -> BarrierAction:
	match state:
		ClientState.Waiting4Spawn:
			return BarrierAction.SpawnAdmirals
		ClientState.Waiting4Objectives:
			return BarrierAction.DistributeObjectives
		ClientState.Waiting4Round2Start:
			return BarrierAction.StartRound
	return BarrierAction.None


static func next_expected_state(state: int) -> int:
	match state:
		ClientState.Waiting4Spawn:
			return ClientState.Waiting4Objectives
		ClientState.Waiting4Objectives:
			return ClientState.Waiting4Round2Start
	return state


static func should_start_round(is_host: bool, clients_ready: bool, pre_round_complete: bool, round_running: bool) -> bool:
	return is_host and clients_ready and pre_round_complete and not round_running


static func should_start_pre_round(is_host: bool, phase: int, clients_ready: bool, pre_round_running: bool, round_running: bool) -> bool:
	return is_host and phase == MatchPhase.WaitingForRoundStart and clients_ready and not pre_round_running and not round_running
