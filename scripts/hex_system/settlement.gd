class_name Settlement extends Node3D

const BOUNDARY_EDGE_META := &"settlement_boundary_edge"

@export var spawn_position: Node3D;
@export var is_active_settlement: bool = false;
## Passive world settlements stay hidden until the player explores their tiles.
@export var reveal_on_spawn := true
## Disable for neighbouring settlements that the player does not own.
@export var allows_player_construction := true
@export var level: int = 1;
@export var upgrade_requirements: Array[SettlementUpgradeInfo] = []
@export var boundary_wall_scene: PackedScene = preload("uid://dgx2trjwvt0vn")
@export var structure_invalid_range: int = 3;
@export var settlement_tile_anchors: Array[NodePath] = []
@export_range(0, 8, 1) var initial_footprint_radius: int = 0
## Child paths mapped to cube offsets from the settlement's origin hex.
## Moves the complete building, including collisions, onto the actual grid surface.
## Omit wall-side props such as the quest board to retain their authored placement.
@export var building_hex_offsets: Dictionary[NodePath, Vector3i] = {}
@export_group("Settlement Reveal")
@export_range(1, 32, 1) var reveal_search_range: int = 8;
@export var show_reveal_debug_shape: bool = false;
@export var reveal_debug_color: Color = Color(0.1, 0.7, 1.0, 0.25);
@export var reveal_debug_height: float = 0.08;
@export var reveal_debug_rotation_degrees: float = 30.0;
@export var reveal_debug_hex_scale: float = 1.12;

var collision_shapes: Array[CollisionShape3D] = []
var interactions: Array[Interaction] = []
var interactions_by_type: Dictionary[StringName, Array] = {};
var buildables: Array[Buildable] = []
var expanded_tiles: Array[Vector3i] = []
## Exterior stable and its front approach persist with the settlement.
var transport_stable_tile := Vector3i.MAX
var transport_stable_approach := Vector3i.MAX
var _world_ready := false

signal level_changed(new_level: int)

func _ready() -> void:
	collision_shapes.assign(find_children("*", "CollisionShape3D", true, false))
	Manager.instance.settlements.append(self)
	var grid := _get_active_grid()
	if grid != null:
		grid.invalidate_settlement_structure_exclusion_cache()
		var origin := _get_settlement_origin_hex(grid)
		if origin != null: _align_buildings_to_grid(grid, origin)
	
	interactions.assign(find_children("*", "Interaction", true, false))
	_register_interactions()

	buildables.assign(find_children("*", "Buildable", true, false))
	for buildable in buildables:
		if not buildable.step_changed.is_connected(_on_buildable_step_changed):
			buildable.step_changed.connect(_on_buildable_step_changed)
	refresh_service_states()
	
	if is_active_settlement:
		Manager.instance.set_active_settlement(self);
		Manager.instance.spawn_in_settlement();
	visibility_changed.connect(_toggle_collision)
	ensure_world_ready.call_deferred();

## Generation must see the final footprint/walls before validating routes.
func ensure_world_ready() -> void:
	if _world_ready: return
	_world_ready = true
	_ready_deferred()
	
func _ready_deferred() -> void:
	var grid := _get_active_grid()
	if grid == null:
		return
	_index_boundary_edges(grid)

	var origin_hex := _get_settlement_origin_hex(grid)
	if origin_hex == null:
		return
	_align_buildings_to_grid(grid, origin_hex)

	var settlement_hexes := get_settlement_hexes(grid)
	if reveal_on_spawn:
		for hex in settlement_hexes:
			hex.is_explored = true

	_render_reveal_debug_shape(grid, settlement_hexes)

func _align_buildings_to_grid(grid: HexGrid, origin: HexBase) -> void:
	for path: NodePath in building_hex_offsets:
		var building := get_node_or_null(path) as Node3D
		var tile := grid.get_hex_at_cube_id(origin.cube_id + building_hex_offsets[path])
		if building != null and tile != null:
			building.global_position = tile.global_position

func _exit_tree() -> void:
	if is_instance_valid(Manager.instance):
		Manager.instance.settlements.erase(self)
	var grid := _get_active_grid()
	if is_instance_valid(grid):
		grid.invalidate_settlement_structure_exclusion_cache()

func _get_active_grid() -> HexGrid:
	var active_scene := SceneManager.get_active_scene()
	if active_scene != null:
		var active_grid := active_scene.node as HexGrid
		if active_grid != null:
			return active_grid

	var current := get_parent()
	while current != null:
		if current is HexGrid:
			return current as HexGrid
		current = current.get_parent()
	return null
	
func _toggle_collision() -> void:
	for collision in collision_shapes:
		collision.disabled = not self.is_visible_in_tree();

func _register_interactions() -> void:
	interactions_by_type.clear()
	for interaction: Interaction in interactions:
		register_interaction(interaction)

func register_interaction(interaction: Interaction) -> void:
	if interaction == null:
		return
	if not interactions.has(interaction):
		interactions.append(interaction)
	interaction.settlement = self
	if interaction.has_method("refresh_service_state"):
		interaction.refresh_service_state()
	var type_name: StringName = _get_interaction_type(interaction)
	if not interactions_by_type.has(type_name):
		interactions_by_type[type_name] = []
	var services: Array = interactions_by_type[type_name]
	if not services.has(interaction):
		services.append(interaction)

func register_structure_node(structure_node: Node) -> void:
	if structure_node == null:
		return
	_register_buildable(structure_node as Buildable)
	for interaction: Interaction in structure_node.find_children("*", "Interaction", true, false):
		register_interaction(interaction)
	for buildable: Buildable in structure_node.find_children("*", "Buildable", true, false):
		_register_buildable(buildable)
	refresh_service_states()
	level_changed.emit(level)

func _register_buildable(buildable: Buildable) -> void:
	if buildable == null or buildables.has(buildable):
		return
	buildables.append(buildable)
	if not buildable.step_changed.is_connected(_on_buildable_step_changed):
		buildable.step_changed.connect(_on_buildable_step_changed)
	buildable.refresh_step_state(self)

func contains_interaction(interaction: Interaction) -> bool:
	return interaction != null and interactions.has(interaction)

func contains_hex(grid: HexGrid, hex: HexBase) -> bool:
	if grid == null or hex == null:
		return false
	if not grid.is_ancestor_of(self):
		return false

	for settlement_hex in get_settlement_hexes(grid):
		if settlement_hex != null and settlement_hex.cube_id == hex.cube_id:
			return true
	return false

## Built-in services live beneath the settlement, not hex.structure. They still
## own their plots. Keep both sides of each entrance free for gate interaction.
func is_building_plot_occupied(grid: HexGrid, hex: HexBase, ignore_placed_structure := false) -> bool:
	var buildings := get_node_or_null("structures")
	if buildings != null:
		for building: Node3D in buildings.get_children():
			var occupied := grid.get_hex_at_world_position(building.global_position)
			if occupied == hex: return true
	return not ignore_placed_structure and hex.structure != null and hex.structure.instance != self

func is_gate_approach(grid: HexGrid, hex: HexBase) -> bool:
	var entrances := get_node_or_null("entrances")
	if entrances != null:
		for gate: Node3D in entrances.get_children():
			if grid.get_hex_at_world_position(gate.global_position) == hex: return true
			if grid.get_hex_at_world_position(gate.global_transform * (Vector3.LEFT * 2.0)) == hex: return true
	return false

func is_construction_site_clear(grid: HexGrid, hex: HexBase, ignore_placed_structure := false) -> bool:
	return not is_building_plot_occupied(grid, hex, ignore_placed_structure) and not is_gate_approach(grid, hex)

func get_settlement_hexes(grid: HexGrid) -> Array[HexBase]:
	var result: Array[HexBase] = []
	if grid == null or not grid.is_ancestor_of(self):
		return result

	var origin_hex := _get_settlement_origin_hex(grid)
	if initial_footprint_radius > 0 and origin_hex != null:
		for scene_instance: SceneInstance in grid.get_tiles_in_radius(origin_hex.cube_id, initial_footprint_radius):
			var footprint_hex := scene_instance.node as HexBase
			if footprint_hex != null and not _has_hex(result, footprint_hex):
				result.append(footprint_hex)

	for anchor_path: NodePath in settlement_tile_anchors:
		var anchor := get_node_or_null(anchor_path) as Node3D
		if anchor == null:
			continue
		var anchor_hex := grid.get_hex_at_world_position(anchor.global_position)
		if anchor_hex != null and not _has_hex(result, anchor_hex):
			result.append(anchor_hex)

	if result.is_empty():
		if origin_hex != null:
			result.append_array(_get_settlement_reveal_hexes(grid, origin_hex))

	for cube_id in expanded_tiles:
		var hex := grid.get_hex_at_cube_id(cube_id)
		if hex != null and not _has_hex(result, hex):
			result.append(hex)

	return result

func can_expand_to_hex(grid: HexGrid, hex: HexBase) -> bool:
	if grid == null or hex == null:
		return false
	if contains_hex(grid, hex):
		return false
	if hex.cube_id in [transport_stable_tile, transport_stable_approach]:
		return false
	if not hex.is_traversable(HexInfo.TraversalTag.WALK):
		return false

	var settlement_hexes := get_settlement_hexes(grid)
	var has_adjacent_settlement_hex := false
	var settlement_coords := _get_hex_coord_lookup(settlement_hexes)
	for settlement_hex in settlement_hexes:
		if settlement_hex == null:
			continue
		if GridUtils.cube_distance(settlement_hex.cube_id, hex.cube_id) != 1:
			continue
		has_adjacent_settlement_hex = true
		var entrance := _get_entrance_between(grid, settlement_hex.cube_id, hex.cube_id)
		if entrance == null:
			continue
		var preferred_direction := hex.cube_id - settlement_hex.cube_id
		return _has_walkable_replacement_wall_slot(grid, hex, settlement_coords, preferred_direction)
	return has_adjacent_settlement_hex

func expand_to_hex(grid: HexGrid, hex: HexBase) -> bool:
	if not can_expand_to_hex(grid, hex):
		return false
	var previous_settlement_hexes := get_settlement_hexes(grid)
	if not expanded_tiles.has(hex.cube_id):
		expanded_tiles.append(hex.cube_id)
	grid.invalidate_settlement_structure_exclusion_cache()
	hex.is_explored = true
	var settlement_hexes := get_settlement_hexes(grid)
	_update_boundary_for_expansion(grid, hex, previous_settlement_hexes)
	_replace_generated_wall_with_entrance_for_expansion(grid, hex, previous_settlement_hexes, settlement_hexes)
	if grid.pathfinder != null:
		grid.pathfinder.rebuild()
	_render_reveal_debug_shape(grid, settlement_hexes)
	return true

func has_boundary_between(grid: HexGrid, a: HexBase, b: HexBase) -> bool:
	if grid == null or a == null or b == null:
		return false
	return _get_settlement_boundary_edges(grid).has(_get_boundary_edge_key(a.cube_id, b.cube_id))

func find_exit_towards(grid: HexGrid, from: HexBase, destination: HexBase) -> Node3D:
	if not contains_hex(grid, from):
		return null
	var path := grid.pathfinder.get_hex_path(from.cube_id, destination.cube_id)
	for index in range(1, path.size()):
		var gate := _get_entrance_between(grid, path[index - 1].cube_id, path[index].cube_id)
		if gate != null:
			return gate
	return null

func get_service(type_name: StringName) -> Interaction:
	var services: Array[Interaction] = get_services(type_name)
	return services[0] if not services.is_empty() else null

func get_services(type_name: StringName) -> Array[Interaction]:
	var services: Array[Interaction] = []
	if not interactions_by_type.has(type_name):
		return services
	var stored_services: Array = interactions_by_type[type_name]
	for service in stored_services:
		var interaction: Interaction = service as Interaction
		if interaction != null:
			services.append(interaction)
	return services

func has_service(type_name: StringName) -> bool:
	for service in get_services(type_name):
		if service.has_method("is_service_enabled") and not bool(service.is_service_enabled()):
			continue
		if not service.visible:
			continue
		return true
	return false

func get_next_upgrade() -> SettlementUpgradeInfo:
	return get_upgrade_for_level(level + 1)

func get_upgrade_for_level(target_level: int) -> SettlementUpgradeInfo:
	for upgrade: SettlementUpgradeInfo in upgrade_requirements:
		if upgrade != null and upgrade.target_level == target_level:
			return upgrade
	return null

func can_upgrade(source_inventory: ContentGroup) -> bool:
	var upgrade := get_next_upgrade()
	if upgrade == null:
		return false
	if not _has_required_services(upgrade):
		return false
	return source_inventory != null and source_inventory.has_all(upgrade.item_cost)

func try_upgrade(source_inventory: ContentGroup) -> bool:
	var upgrade := get_next_upgrade()
	if upgrade == null or not can_upgrade(source_inventory):
		return false
	for item: ItemInfo in upgrade.item_cost.keys():
		source_inventory.remove(item, int(upgrade.item_cost[item]))
	level = upgrade.target_level
	refresh_service_states()
	level_changed.emit(level)
	return true

func get_missing_service_requirements(upgrade: SettlementUpgradeInfo) -> Array[StringName]:
	var missing: Array[StringName] = []
	if upgrade == null:
		return missing
	for service_name in upgrade.required_services:
		if not has_service(service_name):
			missing.append(service_name)
	return missing

func _has_required_services(upgrade: SettlementUpgradeInfo) -> bool:
	return get_missing_service_requirements(upgrade).is_empty()

func _has_hex(hexes: Array[HexBase], target_hex: HexBase) -> bool:
	if target_hex == null:
		return false
	for hex in hexes:
		if hex != null and hex.cube_id == target_hex.cube_id:
			return true
	return false

func _get_hex_coord_lookup(hexes: Array[HexBase]) -> Dictionary[Vector3i, bool]:
	var result: Dictionary[Vector3i, bool] = {}
	for hex in hexes:
		if hex != null:
			result[hex.cube_id] = true
	return result

func _has_walkable_replacement_wall_slot(
	grid: HexGrid,
	claimed_hex: HexBase,
	settlement_coords: Dictionary[Vector3i, bool],
	preferred_direction: Vector3i
) -> bool:
	if _get_walkable_boundary_neighbor(grid, claimed_hex, settlement_coords, preferred_direction) != null:
		return true
	for direction: Vector3i in DataManager.instance.CUBE_DIRS:
		if _get_walkable_boundary_neighbor(grid, claimed_hex, settlement_coords, direction) != null:
			return true
	return false

func _replace_generated_wall_with_entrance_for_expansion(
	grid: HexGrid,
	claimed_hex: HexBase,
	previous_settlement_hexes: Array[HexBase],
	settlement_hexes: Array[HexBase]
) -> void:
	if grid == null or claimed_hex == null:
		return
	var entrance: Node3D = null
	var preferred_direction := Vector3i.ZERO
	for settlement_hex in previous_settlement_hexes:
		if settlement_hex == null:
			continue
		if GridUtils.cube_distance(settlement_hex.cube_id, claimed_hex.cube_id) != 1:
			continue
		entrance = _get_entrance_between(grid, settlement_hex.cube_id, claimed_hex.cube_id)
		if entrance != null:
			preferred_direction = claimed_hex.cube_id - settlement_hex.cube_id
			break
	if entrance == null:
		return

	var settlement_coords := _get_hex_coord_lookup(settlement_hexes)
	var replacement_wall := _get_replacement_wall_for_entrance(grid, claimed_hex, settlement_coords, preferred_direction)
	if replacement_wall == null:
		return

	entrance.global_transform = replacement_wall.global_transform
	var replacement_edge_key := _get_boundary_edge_key_for_node(grid, replacement_wall)
	if not replacement_edge_key.is_empty():
		entrance.set_meta(BOUNDARY_EDGE_META, replacement_edge_key)
	_remove_boundary_node(grid, replacement_wall)

func _update_boundary_for_expansion(
	grid: HexGrid,
	claimed_hex: HexBase,
	previous_settlement_hexes: Array[HexBase]
) -> void:
	if grid == null or claimed_hex == null:
		return
	var walls_root := _get_or_create_boundary_root()
	var previous_coords := _get_hex_coord_lookup(previous_settlement_hexes)

	for direction: Vector3i in DataManager.instance.CUBE_DIRS:
		var neighbor_coord := claimed_hex.cube_id + direction
		if previous_coords.has(neighbor_coord):
			var internal_wall := _get_wall_between(grid, claimed_hex.cube_id, neighbor_coord)
			if internal_wall != null:
				_remove_boundary_node(grid, internal_wall)
			continue
		if _get_entrance_between(grid, claimed_hex.cube_id, neighbor_coord) != null:
			continue
		_add_boundary_wall(walls_root, claimed_hex, neighbor_coord, grid)

func _remove_boundary_node(grid: HexGrid, boundary_node: Node3D) -> void:
	if boundary_node == null:
		return
	var obstacle := boundary_node as Obstacle
	if grid != null and grid.pathfinder != null and obstacle != null:
		grid.pathfinder.remove_obstacle(obstacle, false)
	var parent := boundary_node.get_parent()
	if parent != null:
		parent.remove_child(boundary_node)
	boundary_node.queue_free()

func _get_replacement_wall_for_entrance(
	grid: HexGrid,
	claimed_hex: HexBase,
	settlement_coords: Dictionary[Vector3i, bool],
	preferred_direction: Vector3i
) -> Node3D:
	var preferred_neighbor := _get_walkable_boundary_neighbor(grid, claimed_hex, settlement_coords, preferred_direction)
	if preferred_neighbor != null:
		var preferred_wall := _get_wall_between(grid, claimed_hex.cube_id, preferred_neighbor.cube_id)
		if preferred_wall != null:
			return preferred_wall

	for direction: Vector3i in DataManager.instance.CUBE_DIRS:
		var neighbor := _get_walkable_boundary_neighbor(grid, claimed_hex, settlement_coords, direction)
		if neighbor == null:
			continue
		var wall := _get_wall_between(grid, claimed_hex.cube_id, neighbor.cube_id)
		if wall != null:
			return wall
	return null

func _get_walkable_boundary_neighbor(
	grid: HexGrid,
	claimed_hex: HexBase,
	settlement_coords: Dictionary[Vector3i, bool],
	direction: Vector3i
) -> HexBase:
	if grid == null or claimed_hex == null:
		return null
	var neighbor_coord := claimed_hex.cube_id + direction
	if settlement_coords.has(neighbor_coord):
		return null
	var neighbor := grid.get_hex_at_cube_id(neighbor_coord)
	if neighbor == null or not neighbor.is_traversable(HexInfo.TraversalTag.WALK):
		return null
	return neighbor

func _get_or_create_boundary_root() -> Node3D:
	var walls_root := get_node_or_null("walls") as Node3D
	if walls_root != null:
		return walls_root
	walls_root = Node3D.new()
	walls_root.name = "walls"
	add_child(walls_root)
	return walls_root

func _add_boundary_wall(walls_root: Node3D, hex: HexBase, neighbor_coord: Vector3i, grid: HexGrid) -> void:
	if _get_generated_wall_between(hex.cube_id, neighbor_coord) != null:
		return
	var neighbor := grid.get_hex_at_cube_id(neighbor_coord)
	if neighbor == null:
		return
	var wall := boundary_wall_scene.instantiate() as Node3D
	if wall == null:
		return
	wall.name = "generated_wall_%s_%s_%s_to_%s_%s_%s" % [
		hex.cube_id.x, hex.cube_id.y, hex.cube_id.z,
		neighbor_coord.x, neighbor_coord.y, neighbor_coord.z
	]
	walls_root.add_child(wall)
	wall.global_position = hex.global_position
	var direction := neighbor.global_position - hex.global_position
	wall.rotation.y = _get_wall_rotation_y(direction)
	wall.set_meta(BOUNDARY_EDGE_META, _get_boundary_edge_key(hex.cube_id, neighbor_coord))

func _get_wall_rotation_y(direction: Vector3) -> float:
	var direction_2d := Vector2(direction.x, direction.z).normalized()
	if direction_2d.length_squared() <= 0.0:
		return 0.0
	return -Vector2.LEFT.angle_to(direction_2d)

func _has_entrance_boundary_between(grid: HexGrid, a: Vector3i, b: Vector3i) -> bool:
	return _get_entrance_between(grid, a, b) != null

func _get_wall_between(grid: HexGrid, a: Vector3i, b: Vector3i) -> Node3D:
	var walls := get_node_or_null("walls")
	if walls == null:
		return null
	return _get_boundary_node_between(walls, grid, a, b)

func _get_generated_wall_between(a: Vector3i, b: Vector3i) -> Node3D:
	var walls := get_node_or_null("walls")
	if walls == null:
		return null
	var target_key := _get_boundary_edge_key(a, b)
	for child in walls.get_children():
		var wall := child as Node3D
		if wall == null or not wall.name.begins_with("generated_wall_"):
			continue
		if wall.has_meta(BOUNDARY_EDGE_META) and str(wall.get_meta(BOUNDARY_EDGE_META)) == target_key:
			return wall
	return null

func _get_entrance_between(grid: HexGrid, a: Vector3i, b: Vector3i) -> Node3D:
	var entrances := get_node_or_null("entrances")
	if entrances == null:
		return null
	return _get_boundary_node_between(entrances, grid, a, b)

func get_gate_door(grid: HexGrid, a: Vector3i, b: Vector3i) -> Interaction:
	var gate := _get_entrance_between(grid, a, b)
	if gate == null: return null
	for node: Node in gate.find_children("*", "Interaction", true, false):
		var door := node as Interaction
		if door.can_be_triggered_by_npc and door.has_method("open_for_traveller"):
			return door
	return null

func _get_boundary_node_between(root: Node, grid: HexGrid, a: Vector3i, b: Vector3i) -> Node3D:
	var target_key := _get_boundary_edge_key(a, b)
	for child in root.get_children():
		var node_3d := child as Node3D
		if node_3d == null:
			continue
		if _get_boundary_edge_key_for_node(grid, node_3d) == target_key:
			return node_3d
	return null

func _index_boundary_edges(grid: HexGrid) -> void:
	if grid == null:
		return
	for boundary_node in _get_boundary_nodes():
		var node_3d := boundary_node as Node3D
		if node_3d != null:
			_get_boundary_edge_key_for_node(grid, node_3d)

func _get_boundary_edge_key_for_node(grid: HexGrid, node_3d: Node3D) -> String:
	if grid == null or node_3d == null:
		return ""
	if node_3d.has_meta(BOUNDARY_EDGE_META):
		return str(node_3d.get_meta(BOUNDARY_EDGE_META))
	var current_hex := grid.get_hex_at_world_position(node_3d.global_position)
	var adjacent_world := node_3d.global_transform * (Vector3.LEFT * 2.0)
	var adjacent_hex := grid.get_hex_at_world_position(adjacent_world)
	if current_hex == null or adjacent_hex == null:
		return ""
	var edge_key := _get_boundary_edge_key(current_hex.cube_id, adjacent_hex.cube_id)
	node_3d.set_meta(BOUNDARY_EDGE_META, edge_key)
	return edge_key

func refresh_service_states() -> void:
	for interaction: Interaction in interactions:
		if interaction != null and interaction.has_method("refresh_service_state"):
			interaction.refresh_service_state()
	for buildable: Buildable in buildables:
		if buildable != null:
			buildable.refresh_step_state(self)

func _on_buildable_step_changed(_buildable: Buildable) -> void:
	refresh_service_states()
	level_changed.emit(level)

func _get_interaction_type(interaction: Interaction) -> StringName:
	var script: Script = interaction.get_script() as Script
	if script != null:
		var global_name: String = String(script.get_global_name())
		if not global_name.is_empty():
			return StringName(global_name)
	return StringName(interaction.name)

func _get_settlement_origin_hex(grid: HexGrid) -> HexBase:
	var parent_hex := get_parent() as HexBase
	if parent_hex != null:
		return parent_hex
	return grid.get_hex_at_world_position(global_position)

func _get_settlement_reveal_hexes(grid: HexGrid, origin_hex: HexBase) -> Array[HexBase]:
	var blocked_edges := _get_settlement_boundary_edges(grid)
	var result: Array[HexBase] = []
	var frontier: Array[Vector3i] = [origin_hex.cube_id]
	var visited: Dictionary[Vector3i, bool] = {
		origin_hex.cube_id: true
	}

	while not frontier.is_empty():
		var current := frontier.pop_front() as Vector3i
		var current_hex := grid.get_hex_at_cube_id(current)
		if current_hex != null:
			result.append(current_hex)

		for direction: Vector3i in DataManager.instance.CUBE_DIRS:
			var next := current + direction
			if visited.has(next):
				continue
			if GridUtils.cube_distance(origin_hex.cube_id, next) > reveal_search_range:
				continue
			if blocked_edges.has(_get_boundary_edge_key(current, next)):
				continue

			var next_hex := grid.get_hex_at_cube_id(next)
			if next_hex == null:
				continue

			visited[next] = true
			frontier.append(next)

	return result

func _get_settlement_boundary_edges(grid: HexGrid) -> Dictionary[String, bool]:
	var result: Dictionary[String, bool] = {}
	for boundary_node in _get_boundary_nodes():
		var node_3d := boundary_node as Node3D
		if node_3d == null:
			continue
		var edge_key := _get_boundary_edge_key_for_node(grid, node_3d)
		if not edge_key.is_empty():
			result[edge_key] = true
	return result

func _get_boundary_nodes() -> Array[Node]:
	var result: Array[Node] = []
	var boundary_roots: Array[NodePath] = [NodePath("walls"), NodePath("entrances")]
	for root_path in boundary_roots:
		var root := get_node_or_null(root_path)
		if root == null:
			continue
		for child in root.get_children():
			if child is Node3D:
				result.append(child)
	return result

func _get_boundary_edge_key(a: Vector3i, b: Vector3i) -> String:
	var a_key := _get_cube_key(a)
	var b_key := _get_cube_key(b)
	if a_key < b_key:
		return "%s|%s" % [a_key, b_key]
	return "%s|%s" % [b_key, a_key]

func _get_cube_key(cube_id: Vector3i) -> String:
	return "%s,%s,%s" % [cube_id.x, cube_id.y, cube_id.z]

func _render_reveal_debug_shape(grid: HexGrid, reveal_hexes: Array[HexBase]) -> void:
	var existing := get_node_or_null("settlement_reveal_debug")
	if existing != null:
		existing.queue_free()

	if not show_reveal_debug_shape:
		return

	var debug_root := Node3D.new()
	debug_root.name = "settlement_reveal_debug"
	add_child(debug_root)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "reveal_shape"
	debug_root.add_child(mesh_instance)

	var material := StandardMaterial3D.new()
	material.albedo_color = reveal_debug_color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED

	var polygons := _get_merged_debug_polygons(grid, reveal_hexes)
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	for polygon in polygons:
		_append_debug_polygon_mesh(polygon, vertices, indices)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh_instance.mesh = mesh
	mesh_instance.material_override = material

func _get_merged_debug_polygons(grid: HexGrid, reveal_hexes: Array[HexBase]) -> Array[PackedVector2Array]:
	var merged_polygons: Array[PackedVector2Array] = []
	var hex_polygon := _get_debug_hex_polygon(grid)

	for hex in reveal_hexes:
		var polygon := _get_debug_hex_polygon_at(hex, hex_polygon)
		merged_polygons = _merge_debug_polygon(merged_polygons, polygon)

	return merged_polygons

func _merge_debug_polygon(
	merged_polygons: Array[PackedVector2Array],
	polygon: PackedVector2Array
) -> Array[PackedVector2Array]:
	if merged_polygons.is_empty():
		var first_result: Array[PackedVector2Array] = []
		first_result.append(polygon)
		return first_result

	var result: Array[PackedVector2Array] = []
	var pending := polygon
	var merged_pending := false

	for existing in merged_polygons:
		var merged := Geometry2D.merge_polygons(existing, pending)
		if merged.size() == 1:
			pending = merged[0] as PackedVector2Array
			merged_pending = true
		else:
			result.append(existing)

	result.append(pending)
	if merged_pending:
		return result

	var unmerged_result := merged_polygons.duplicate()
	unmerged_result.append(polygon)
	return unmerged_result

func _get_debug_hex_polygon_at(hex: HexBase, polygon: PackedVector2Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	for point in polygon:
		var local_point := to_local(Vector3(
			hex.global_position.x + point.x,
			reveal_debug_height,
			hex.global_position.z + point.y
		))
		result.append(Vector2(local_point.x, local_point.z))
	return result

func _append_debug_polygon_mesh(
	polygon: PackedVector2Array,
	vertices: PackedVector3Array,
	indices: PackedInt32Array
) -> void:
	var base_index := vertices.size()
	for point in polygon:
		vertices.append(Vector3(point.x, reveal_debug_height, point.y))

	var polygon_indices := Geometry2D.triangulate_polygon(polygon)
	for index in polygon_indices:
		indices.append(base_index + index)

func _get_debug_hex_polygon(grid: HexGrid) -> PackedVector2Array:
	var world_polygon := GridUtils.get_hex_polygon(Vector3.ZERO, HexGrid.RADIUS_IN * reveal_debug_hex_scale, grid.pointy_top)
	var local_polygon := PackedVector2Array()
	var debug_rotation := deg_to_rad(reveal_debug_rotation_degrees)
	for point in world_polygon:
		local_polygon.append(point.rotated(debug_rotation))
	return local_polygon
