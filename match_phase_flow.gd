extends RefCounted
class_name MatchPhaseFlow


# Keep these integer values stable: they are sent in the existing
# update_client_state/confirm_received RPC exchange.
enum ClientState { Lobby, Waiting4Spawn, Waiting4Objectives, Waiting4Round2Start }


enum BarrierAction { None, SpawnAdmirals, DistributeObjectives, StartRound }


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
