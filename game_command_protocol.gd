extends RefCounted
class_name GameCommandProtocol

const PROTOCOL_VERSION := 1
const MAX_COMMAND_KIND_LENGTH := 32
const MAX_PAYLOAD_FIELDS := 16
const MAX_NESTED_ITEMS := 32
const MAX_STRING_LENGTH := 2048
const COMMAND_MOVEMENT_INPUT := "movement_input"
const COMMAND_RECON_ORDER := "recon_order"
const COMMAND_ATTACK_ORDER := "attack_order"
const GAMEPLAY_COMMANDS := [COMMAND_MOVEMENT_INPUT, COMMAND_RECON_ORDER, COMMAND_ATTACK_ORDER]


static func validate_envelope(
	command: Variant,
	sender_id: int,
	connected_peer_ids: Variant,
	playerbase: Dictionary,
	active_session_id: int,
	current_phase: int,
	allowed_phases: Array,
	last_sequence: int,
	allowed_kinds: Array
) -> Dictionary:
	if typeof(command) != TYPE_DICTIONARY:
		return _rejected("malformed_command", false)
	if sender_id <= 0 or not playerbase.has(sender_id):
		return _rejected("unknown_sender", false)
	if sender_id != 1 and not connected_peer_ids.has(sender_id):
		return _rejected("disconnected_sender", false)
	if command.size() != 5 or not command.has_all(["protocol_version", "session_id", "sequence", "kind", "payload"]):
		return _rejected("malformed_envelope", false)
	if typeof(command["protocol_version"]) != TYPE_INT or command["protocol_version"] != PROTOCOL_VERSION:
		return _rejected("protocol_mismatch", false)
	if typeof(command["session_id"]) != TYPE_INT or command["session_id"] != active_session_id or active_session_id <= 0:
		return _rejected("stale_session", false)
	if typeof(command["sequence"]) != TYPE_INT or command["sequence"] <= 0:
		return _rejected("invalid_sequence", false)
	var sequence: int = command["sequence"]
	if sequence <= last_sequence:
		return _rejected("duplicate_sequence", false)
	if typeof(command["kind"]) != TYPE_STRING or command["kind"].is_empty() or command["kind"].length() > MAX_COMMAND_KIND_LENGTH:
		return _rejected("invalid_kind", true, sequence)
	if typeof(command["payload"]) != TYPE_DICTIONARY or command["payload"].size() > MAX_PAYLOAD_FIELDS or not _is_safe_payload(command["payload"], 0) or _contains_claimed_identity(command["payload"]):
		return _rejected("invalid_payload", true, sequence)
	if command["kind"] == COMMAND_MOVEMENT_INPUT and not validate_movement_payload(command["payload"]):
		return _rejected("invalid_movement", true, sequence)
	if command["kind"] in [COMMAND_RECON_ORDER, COMMAND_ATTACK_ORDER] and not validate_mission_payload(command["kind"], command["payload"]):
		return _rejected("invalid_mission_order", true, sequence)
	if not allowed_phases.has(current_phase):
		return _rejected("wrong_phase", true, sequence)
	if not allowed_kinds.has(command["kind"]):
		return _rejected("unsupported_command", true, sequence)
	return {
		"accepted": true,
		"reason": "accepted",
		"sequence_consumed": true,
		"sequence": sequence,
		"kind": command["kind"],
		"payload": command["payload"],
	}


static func _is_safe_payload(value: Variant, depth: int) -> bool:
	if depth > 4:
		return false
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT:
			return true
		TYPE_FLOAT:
			return is_finite(value)
		TYPE_STRING:
			return value.length() <= MAX_STRING_LENGTH
		TYPE_VECTOR2:
			return is_finite(value.x) and is_finite(value.y)
		TYPE_ARRAY:
			if value.size() > MAX_NESTED_ITEMS:
				return false
			for item in value:
				if not _is_safe_payload(item, depth + 1):
					return false
			return true
		TYPE_DICTIONARY:
			if value.size() > MAX_PAYLOAD_FIELDS:
				return false
			for key in value:
				if typeof(key) != TYPE_STRING or key.length() > 64 or not _is_safe_payload(value[key], depth + 1):
					return false
			return true
	return false


static func _contains_claimed_identity(value: Variant) -> bool:
	if typeof(value) == TYPE_DICTIONARY:
		for key in value:
			if key in ["peer_id", "sender_id", "player_id", "team"] or _contains_claimed_identity(value[key]):
				return true
	elif typeof(value) == TYPE_ARRAY:
		for item in value:
			if _contains_claimed_identity(item):
				return true
	return false


static func validate_state_update(kind: Variant, payload: Variant) -> bool:
	return typeof(kind) == TYPE_STRING and not kind.is_empty() and kind.length() <= MAX_COMMAND_KIND_LENGTH and typeof(payload) == TYPE_DICTIONARY and payload.size() <= MAX_PAYLOAD_FIELDS and _is_safe_payload(payload, 0)


static func validate_movement_payload(payload: Dictionary) -> bool:
	if payload.size() != 3 or not payload.has_all(["destination", "throttle", "stopped"]):
		return false
	if typeof(payload["destination"]) != TYPE_VECTOR2 or typeof(payload["throttle"]) not in [TYPE_INT, TYPE_FLOAT] or typeof(payload["stopped"]) != TYPE_BOOL:
		return false
	return absf(payload["throttle"]) <= 1.0 and GameRules.movement_destination_is_finite(payload["destination"])


static func validate_mission_payload(kind: String, payload: Dictionary) -> bool:
	if kind not in [COMMAND_RECON_ORDER, COMMAND_ATTACK_ORDER]:
		return false
	if payload.size() != 1 or not payload.has("destination") or typeof(payload["destination"]) != TYPE_VECTOR2:
		return false
	return GameRules.movement_destination_is_finite(payload["destination"])


static func _rejected(reason: String, sequence_consumed: bool, sequence: int = 0) -> Dictionary:
	return {
		"accepted": false,
		"reason": reason,
		"sequence_consumed": sequence_consumed,
		"sequence": sequence,
	}
