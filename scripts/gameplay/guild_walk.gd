extends Node3D

# Shared by the guided arrival and idle guild members visiting the board.
const COMPANION_OFFSET := 0.8

var _campaign: SettlementCampaign
var _grid: MainGrid
var _player: PlayerController
var _board: Interaction

func _get_waiting_position(spawn_position: Vector3, destination: HexBase) -> Vector3:
	var spawn_hex := _grid.get_hex_at_world_position(spawn_position)
	if spawn_hex == null: return Vector3.INF
	var path := _get_walk_path(spawn_hex, destination)
	for index in range(1, path.size()):
		var inside := path[index - 1]
		var outside := path[index]
		var settlement := _campaign.settlement
		if settlement._get_entrance_between(_grid, inside.cube_id, outside.cube_id) == null: continue
		if not settlement.contains_hex(_grid, inside): continue
		# Stand on the inside shoulder, clear of the doorway and its approach.
		var outward := outside.global_position - inside.global_position
		outward.y = 0.0
		outward = outward.normalized()
		var shoulder := outward.cross(Vector3.UP) * 0.5
		var approach := inside.global_position + outward * 0.42
		for candidate: Vector3 in [approach + shoulder, approach - shoulder]:
			var spot := _stand_position(candidate, inside)
			if spot.is_finite(): return spot
	return _offset_position(spawn_position, spawn_hex, _board.global_position)

func _get_board_waiting_position() -> Vector3:
	if not is_instance_valid(_board): return Vector3.INF
	return _get_meeting_spot(_board.get_prompt_position(), COMPANION_OFFSET)

func _get_meeting_spot(origin: Vector3, distance: float, taken: Array[Vector3] = [], inside_only := false) -> Vector3:
	var board_hex := _grid.get_hex_at_world_position(origin)
	if board_hex == null: return Vector3.INF
	var player_spawn := _campaign.settlement.spawn_position.global_position
	var direction := player_spawn - origin
	direction.y = 0.0
	direction = direction.normalized() if not direction.is_zero_approx() else Vector3.FORWARD
	for angle: float in [0.0, PI / 4.0, -PI / 4.0, PI / 2.0, -PI / 2.0, 3.0 * PI / 4.0, -3.0 * PI / 4.0, PI]:
		var candidate := origin + direction.rotated(Vector3.UP, angle) * distance
		var hex := _grid.get_hex_at_world_position(candidate, 0.0)
		if hex == null or (hex != board_hex and not _grid.can_traverse_between(board_hex, hex)): continue
		if inside_only and not _campaign.settlement.contains_hex(_grid, hex): continue
		if taken.any(func(other: Vector3) -> bool: return other.distance_squared_to(candidate) < 0.64): continue
		var spot := _stand_position(candidate, hex)
		if spot.is_finite(): return spot
	return Vector3.INF

func _offset_position(origin: Vector3, hex: HexBase, toward: Vector3) -> Vector3:
	var direction := toward - origin
	direction.y = 0.0
	direction = direction.normalized() if not direction.is_zero_approx() else Vector3.FORWARD
	for angle: float in [0.0, PI / 2.0, -PI / 2.0, PI]:
		var candidate := origin + direction.rotated(Vector3.UP, angle) * COMPANION_OFFSET
		var spot := _stand_position(candidate, hex)
		if spot.is_finite(): return spot
	return _stand_position(hex.global_position, hex) if origin.distance_to(hex.global_position) >= COMPANION_OFFSET else Vector3.INF

func _stand_position(candidate: Vector3, hex: HexBase) -> Vector3:
	if _grid.get_hex_at_world_position(candidate, 0.0) != hex or not hex.can_stand_at_for_method(candidate, HexInfo.TraversalTag.WALK):
		return Vector3.INF
	candidate.y = hex.get_surface_height_at_for_method(candidate, HexInfo.TraversalTag.WALK)
	if candidate.distance_squared_to(_player.global_position) < 0.36:
		return Vector3.INF
	var probe := SphereShape3D.new()
	probe.radius = 0.18
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = Transform3D(Basis.IDENTITY, candidate + Vector3.UP * 0.28)
	query.collision_mask = _player.collision_mask
	return candidate if get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty() else Vector3.INF

func _get_walk_path(from: HexBase, target: HexBase) -> Array[HexBase]:
	if from == null or target == null: return []
	if from == target: return [from]
	# Guild navigation allows NPCs through building plots. The player has to walk around them.
	var occupied_plots: Array[Vector3i] = []
	for settlement: Settlement in Manager.instance.settlements:
		if not is_instance_valid(settlement) or not _grid.is_ancestor_of(settlement): continue
		for hex: HexBase in settlement.get_settlement_hexes(_grid):
			if settlement.is_building_plot_occupied(_grid, hex, true):
				occupied_plots.append(hex.cube_id)
		if settlement.transport_stable_tile != Vector3i.MAX:
			occupied_plots.append(settlement.transport_stable_tile)
	return _grid.pathfinder.get_hex_path(from.cube_id, target.cube_id, occupied_plots)
