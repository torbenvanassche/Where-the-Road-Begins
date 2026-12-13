extends Node3D

const MEETING_RANGE_SQUARED := 9.0
const COMPANION_OFFSET := 0.8
const Conversation := preload("res://scripts/gameplay/arrival_conversation.gd")

var _campaign: SettlementCampaign
var _grid: MainGrid
var _player: PlayerController
var _companion: NPC
var _board: Interaction
var _trail_seen := false
var _caption_remaining := 0.0
var _caption_queue: Array[StoryLine] = []

@onready var _conversation: Conversation = $Conversation
@onready var _caption: PanelContainer = $Captions/Backdrop
@onready var _line: Label = $Captions/Backdrop/Line
@onready var _trail_mark: Label3D = $TrailMark

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_campaign = get_parent() as SettlementCampaign
	_grid = Manager.instance.transport.get_grid()
	_player = Manager.instance.player_instance
	_board = _campaign.get_destination("board") as Interaction
	var woods := _campaign.get_arrival_woods()
	if woods == null or _board == null or not is_instance_valid(_player) or _grid == null:
		_finish(SettlementCampaign.Arrival.NONE)
		return
	var objective := woods.structure.instance as QuestObjective
	_companion = _find_companion(objective.get_profile(_campaign.chapter.preferred_timber_job))
	if _companion == null:
		_finish(SettlementCampaign.Arrival.NONE)
		return
	_campaign.arrival_companion = _companion.get_display_name()
	if _campaign.arrival_phase == SettlementCampaign.Arrival.WAITING_TO_TALK:
		var spawn_position := _campaign.settlement.spawn_position.global_position
		var waiting_position := _get_waiting_position(spawn_position, woods)
		if not waiting_position.is_finite():
			_finish(SettlementCampaign.Arrival.NONE)
			return
		_companion.start_arrival_walk(waiting_position)
		_conversation.global_position = _companion.global_position
		_conversation.available = true
		_conversation.talked.connect(_begin_walk)
		_campaign.arrival_guide = _companion
		return
	if _campaign.arrival_phase == SettlementCampaign.Arrival.AT_BOARD:
		var board_position := _get_board_waiting_position()
		if not board_position.is_finite():
			_finish(SettlementCampaign.Arrival.NONE)
			return
		_companion.start_arrival_walk(board_position)
		_say(_campaign.conversations.at_board)
		return
	var start := _player.get_hex()
	if start == null:
		_finish(SettlementCampaign.Arrival.NONE)
		return
	var returning := _campaign.arrival_phase == SettlementCampaign.Arrival.RETURN
	var board_position := _get_board_waiting_position() if returning else Vector3.INF
	var target := _grid.get_hex_at_world_position(board_position) if returning and board_position.is_finite() else woods
	if returning and not board_position.is_finite():
		_finish(SettlementCampaign.Arrival.NONE)
		return
	if target == null:
		_finish(SettlementCampaign.Arrival.NONE)
		return
	var resumed_position := _offset_position(_player.global_position, start, target.global_position)
	if not resumed_position.is_finite():
		_finish(SettlementCampaign.Arrival.NONE)
		return
	_companion.start_arrival_walk(resumed_position)
	if not _walk_to(target, not returning, board_position):
		_finish(SettlementCampaign.Arrival.NONE)
		return
	_campaign.arrival_guide = _companion
	_say(_campaign.conversations.return_to_village if returning else _campaign.conversations.meet)

func _begin_walk() -> void:
	var woods := _campaign.get_arrival_woods()
	if not _walk_to(woods, true):
		_finish(SettlementCampaign.Arrival.NONE)
		return
	_conversation.available = false
	_conversation.hide()
	_campaign.set_arrival_phase(SettlementCampaign.Arrival.OUTBOUND)
	_say(_campaign.conversations.meet)

func _find_companion(harvest: QuestProfile) -> NPC:
	if harvest == null: return null
	var best: NPC
	for home: FactionHome in Manager.instance.quests._get_active_roster_homes():
		for member: SceneInstance in home.get_available_npcs():
			var npc := member.node as NPC
			if not npc.can_perform_role(harvest.get_required_role()): continue
			if npc.get_display_name() == _campaign.arrival_companion: return npc
			if best == null or npc.rank_experience < best.rank_experience: best = npc
	return best

func _walk_to(target: HexBase, stop_on_approach := false, final_position := Vector3.INF) -> bool:
	var current := _grid.get_hex_at_world_position(_companion.global_position)
	var path := _get_walk_path(current, target)
	if path.is_empty(): return false
	if stop_on_approach and path.size() > 2 and path[-2].structure == null:
		path.pop_back()
	_companion.walk_arrival_path(path, final_position)
	return true

func _get_waiting_position(spawn_position: Vector3, woods: HexBase) -> Vector3:
	var spawn_hex := _grid.get_hex_at_world_position(spawn_position)
	if spawn_hex == null: return Vector3.INF
	var path := _get_walk_path(spawn_hex, woods)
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
			var position := _stand_position(candidate, inside)
			if position.is_finite(): return position
	return _offset_position(spawn_position, spawn_hex, _board.global_position)

func _get_board_waiting_position() -> Vector3:
	if not is_instance_valid(_board): return Vector3.INF
	var origin := _board.get_prompt_position()
	var board_hex := _grid.get_hex_at_world_position(origin)
	if board_hex == null: return Vector3.INF
	var player_spawn := _campaign.settlement.spawn_position.global_position
	var direction := player_spawn - origin
	direction.y = 0.0
	direction = direction.normalized() if not direction.is_zero_approx() else Vector3.FORWARD
	for angle: float in [0.0, PI / 4.0, -PI / 4.0, PI / 2.0, -PI / 2.0, 3.0 * PI / 4.0, -3.0 * PI / 4.0, PI]:
		var candidate := origin + direction.rotated(Vector3.UP, angle) * COMPANION_OFFSET
		var hex := _grid.get_hex_at_world_position(candidate, 0.0)
		if hex == null or (hex != board_hex and not _grid.can_traverse_between(board_hex, hex)): continue
		var position := _stand_position(candidate, hex)
		if position.is_finite(): return position
	return Vector3.INF

func _offset_position(origin: Vector3, hex: HexBase, toward: Vector3) -> Vector3:
	var direction := toward - origin
	direction.y = 0.0
	direction = direction.normalized() if not direction.is_zero_approx() else Vector3.FORWARD
	for angle: float in [0.0, PI / 2.0, -PI / 2.0, PI]:
		var candidate := origin + direction.rotated(Vector3.UP, angle) * COMPANION_OFFSET
		var position := _stand_position(candidate, hex)
		if position.is_finite(): return position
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

func _physics_process(delta: float) -> void:
	if is_queued_for_deletion(): return
	if not _campaign.stage in [SettlementCampaign.Stage.FIND_TIMBER, SettlementCampaign.Stage.ORDER_TIMBER] or not is_instance_valid(_companion) or not _companion.arrival_walking or _companion.arrival_route_blocked:
		_finish(SettlementCampaign.Arrival.NONE)
		return
	_caption_remaining = maxf(0.0, _caption_remaining - delta)
	if _caption_remaining <= 0.0 and not _caption_queue.is_empty(): _next_caption()
	_caption.visible = _caption_remaining > 0.0 and SceneManager.get_front_ui() == null
	if _campaign.arrival_phase in [SettlementCampaign.Arrival.WAITING_TO_TALK, SettlementCampaign.Arrival.AT_BOARD]: return
	if not _companion.current_path.is_empty(): return
	var offset := _player.global_position - _companion.global_position
	offset.y = 0.0
	var distance_squared := offset.length_squared()
	if distance_squared > NPC.ARRIVAL_FOLLOW_RANGE_SQUARED: return
	if _campaign.arrival_phase == SettlementCampaign.Arrival.RETURN:
		_campaign.arrival_guide = null
		_campaign.set_arrival_phase(SettlementCampaign.Arrival.AT_BOARD)
		_say(_campaign.conversations.at_board)
		return
	if not _trail_seen:
		if distance_squared > MEETING_RANGE_SQUARED: return
		_trail_seen = true
		_trail_mark.global_position = _companion.global_position + Vector3.UP * 0.75
		_trail_mark.show()
		_say(_campaign.conversations.woods)
	if _caption_remaining > 0.0: return
	_campaign.set_arrival_phase(SettlementCampaign.Arrival.RETURN)
	_say(_campaign.conversations.return_to_village)
	var board_position := _get_board_waiting_position()
	if not board_position.is_finite() or not _walk_to(_grid.get_hex_at_world_position(board_position), false, board_position):
		_finish(SettlementCampaign.Arrival.NONE)

func _say(lines: Array[StoryLine]) -> void:
	_caption_queue = lines.duplicate()
	_next_caption()

func _next_caption() -> void:
	_caption_remaining = 0.0
	while not _caption_queue.is_empty():
		var line := _caption_queue.pop_front() as StoryLine
		if line == null: continue
		var caption := line.render(_companion.get_display_name())
		if caption.strip_edges().is_empty(): continue
		_line.text = caption
		_caption_remaining = line.caption_seconds
		return

func _finish(phase: SettlementCampaign.Arrival) -> void:
	if is_instance_valid(_companion): _companion.end_arrival_walk()
	_campaign.arrival_guide = null
	_campaign.set_arrival_phase(phase)
	queue_free()
