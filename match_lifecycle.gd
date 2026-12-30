extends RefCounted
class_name MatchLifecycle


static func clear_spawned_entities(container: Node, entity_registry: Dictionary) -> void:
	# Mark the complete set before detaching any node. Removing one physics body
	# can emit body_exited on another admiral that is still in the scene tree.
	prepare_spawned_entities(container)
	for entity in container.get_children():
		container.remove_child(entity)
		entity.free()
	entity_registry.clear()


static func prepare_spawned_entities(container: Node) -> void:
	for entity in container.get_children():
		if entity.has_method("prepare_for_match_cleanup"):
			entity.prepare_for_match_cleanup()


static func clear_match_entities(admiral_container: Node, objective_container: Node, admiral_registry: Dictionary, objective_registry: Dictionary) -> void:
	clear_spawned_entities(admiral_container, admiral_registry)
	clear_registered_entities(objective_container, objective_registry)


static func clear_transient_nodes(container: Node) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.free()


static func clear_registered_entities(container: Node, entity_registry: Dictionary) -> void:
	for entity in entity_registry.values():
		if not is_instance_valid(entity):
			continue
		if entity.get_parent() == container:
			container.remove_child(entity)
		entity.free()
	entity_registry.clear()


static func admiral_node_name(peer_id: int) -> String:
	return "Admiral_%d" % peer_id
