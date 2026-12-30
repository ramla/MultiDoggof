extends Node
class_name EventTracker

var scored_events = {}
var n = 0


func _ready():
	pass

func store_event(new_event: ScoredEvent):
	scored_events[n] = new_event
	n += 1


func reset_events() -> void:
	scored_events.clear()
	n = 0


func transmit_events():
	if not get_parent().hosting:
		return
	var dict_scored_events = {}
	for i in scored_events:
		var event = scored_events[i]
		dict_scored_events[i] = {
			"tick": event.tick,
			"score": event.score,
			"player_id": event.player_id,
			"team": event.team,
			"source": event.source,
		}
	receive_events.rpc(get_parent().match_session_id, dict_scored_events)
	print("sent ", dict_scored_events)

@rpc("authority", "reliable")
func receive_events(session_id: int, dict_scored_events: Dictionary) -> void:
	if get_parent().hosting or session_id != get_parent().match_session_id:
		return
	# This is a host-produced snapshot, not a client event submission. Replacing
	# the replica makes repeated reliable deliveries idempotent.
	reset_events()
	for i in dict_scored_events:
		var dict_event = dict_scored_events[i]
		if typeof(i) != TYPE_INT or typeof(dict_event) != TYPE_DICTIONARY or dict_event.size() != 5 or not dict_event.has_all(["tick", "score", "player_id", "team", "source"]):
			continue
		if typeof(dict_event["tick"]) != TYPE_INT or typeof(dict_event["score"]) != TYPE_INT or typeof(dict_event["player_id"]) != TYPE_INT or typeof(dict_event["team"]) != TYPE_INT or typeof(dict_event["source"]) != TYPE_INT:
			continue
		var event = ScoredEvent.new()
		event.init(dict_event["tick"], dict_event["score"], dict_event["player_id"], dict_event["team"], dict_event["source"])
		scored_events[i] = event
		n = maxi(n, i + 1)
		print("stored event ", event)

func get_scores(playerbase):
	return ScoreSheet.from_events(playerbase, scored_events.values())
