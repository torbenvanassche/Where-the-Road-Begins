extends "res://scripts/gameplay/guild_walk.gd"

## Visits use real, idle guild members. Assignment and retirement always take priority.
const Conversation := preload("res://scripts/gameplay/arrival_conversation.gd")
@onready var _conversation: Conversation = $Conversation

var _visitor: NPC
var _waiting_for: Quest
var _check_in := 0.0

func _ready() -> void:
	_campaign = get_parent() as SettlementCampaign
	_conversation.talked.connect(_talk)

func _physics_process(delta: float) -> void:
	if SaveGames.is_loading or _campaign.stage != SettlementCampaign.Stage.COMPLETE: return
	if is_instance_valid(_visitor):
		if not _visitor.arrival_walking or _visitor.arrival_route_blocked: _release()
	elif _conversation.available or _waiting_for != null:
		_release()
	_check_in -= delta
	if _check_in > 0.0: return
	_check_in = 0.5
	var continuing := Manager.instance.continuing
	var author := continuing.mentor_for_visit()
	if not is_instance_valid(author) or not author.is_available_for_quest():
		_release()
		return
	var draft := continuing.active_draft()
	if not is_instance_valid(_visitor) or _visitor != author or _waiting_for != draft:
		_visit(author, draft)
	if is_instance_valid(_visitor) and _visitor.current_path.is_empty() and not _conversation.available:
		_conversation.global_position = _visitor.global_position
		_conversation.prompt_label_key = "GUILD_CHECK_CREW" if draft != null else "GUILD_REVIEW_DRAFT"
		_conversation.available = true
		_conversation.show()

func _visit(author: NPC, draft: Quest) -> void:
	if not is_instance_valid(_visitor) or _visitor != author: _release()
	_grid = Manager.instance.transport.get_grid()
	_player = Manager.instance.player_instance
	_board = _campaign.get_destination("board") as Interaction
	if _grid == null or not _grid.initialized or not is_instance_valid(_player) or _board == null:
		_release()
		return
	var spot := _get_board_waiting_position()
	if draft != null and is_instance_valid(draft.location):
		var gate := _get_waiting_position(_campaign.settlement.spawn_position.global_position, draft.location)
		if gate.is_finite(): spot = gate
	if not spot.is_finite():
		_release()
		return
	var start := _grid.get_hex_at_world_position(author.global_position)
	var target := _grid.get_hex_at_world_position(spot, 0.0)
	var path := _get_walk_path(start, target)
	if path.is_empty():
		_release()
		return
	_conversation.available = false
	_conversation.hide()
	_visitor = author
	_waiting_for = draft
	_visitor.start_arrival_walk(author.global_position, false)
	_visitor.walk_arrival_path(path, spot)

func _talk() -> void:
	var continuing := Manager.instance.continuing
	if not is_instance_valid(_visitor) or _visitor != continuing.mentor_for_visit() or not _visitor.arrival_walking: return
	if _waiting_for != continuing.active_draft(): return
	if _waiting_for == null:
		_campaign.perform_action("story_draft" if continuing.handover.is_empty() else "story_next_draft")
		return
	if _waiting_for.is_state(Quest.QuestState.COMPLETE):
		_campaign.perform_action("board")
		return
	if _waiting_for.is_state(Quest.QuestState.WAITING):
		_campaign.perform_action("commissions")
		return
	_campaign.play_reaction(_campaign.conversations.mentor_at_gate, _visitor.get_display_name(), {
		"job": _waiting_for.get_display_name(), "crew": ", ".join(_waiting_for.get_crew_names()),
	})

func _release() -> void:
	_conversation.available = false
	_conversation.hide()
	if is_instance_valid(_visitor): _visitor.end_arrival_walk()
	_visitor = null
	_waiting_for = null
