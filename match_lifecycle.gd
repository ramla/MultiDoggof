extends RefCounted
class_name MatchLifecycle


static func clear_spawned_entities(container: Node, entity_registry: Dictionary) -> void:
	for entity in container.get_children():
		container.remove_child(entity)
		entity.free()
	entity_registry.clear()


static func admiral_node_name(peer_id: int) -> String:
	return "Admiral_%d" % peer_id
