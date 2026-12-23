extends "res://scripts/gameplay/guild_walk.gd"

const MEETING_RANGE_SQUARED := 9.0
const Conversation := preload("res://scripts/gameplay/arrival_conversation.gd")

var _companion: NPC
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
	var returning := _campaign.arrival_phase == SettlementCampaign.Arrival.RETURN
	var at_board := _campaign.arrival_phase == SettlementCampaign.Arrival.AT_BOARD
	var board_position := Vector3.INF
	if returning or at_board:
		board_position = _get_board_waiting_position()
		if not board_position.is_finite():
			_finish(SettlementCampaign.Arrival.NONE)
			return
	if at_board:
		_companion.start_arrival_walk(board_position)
		_say(_campaign.conversations.at_board)
		return
	var start := _player.get_hex()
	if start == null:
		_finish(SettlementCampaign.Arrival.NONE)
		return
	var target := _grid.get_hex_at_world_position(board_position) if returning else woods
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
	var best: NPC = null;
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
