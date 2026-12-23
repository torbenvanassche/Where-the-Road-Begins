class_name VillageVisit
extends "res://scripts/gameplay/guild_walk.gd"

signal finished(member: NPC)

const Conversation := preload("res://scripts/gameplay/arrival_conversation.gd")
@onready var _conversation: Conversation = $Conversation

enum Phase { OUTBOUND, VISITING, HOME }
var activity: VillageActivity
var visitors: Array[NPC] = []
var spots: Array[Vector3] = []
var _phase := Phase.OUTBOUND
var _remaining := 0.0
var _line: StoryLine
var _origin: Vector3
var _companion_delay := 0.0
var _companion_route: Array[HexBase] = []

func begin(campaign: SettlementCampaign, plan: VillageActivity, speaker: NPC, partner: NPC, taken: Array[Vector3], rules: VillageLifeRules, rng: RandomNumberGenerator) -> bool:
	_campaign = campaign
	_grid = Manager.instance.transport.get_grid()
	_player = Manager.instance.player_instance
	if _grid == null or not _grid.initialized or not is_instance_valid(_player): return false
	activity = plan
	_origin = _destination()
	if not _origin.is_finite(): return false
	visitors.append(speaker)
	if partner != null: visitors.append(partner)
	# Reserve the entire meeting before moving either participant.
	var routes: Array[Array] = []
	for member: NPC in visitors:
		var spot := _get_meeting_spot(_origin, activity.standing_distance, taken, true)
		if not spot.is_finite(): return false
		var route := _route(member, spot)
		if route.is_empty(): return false
		routes.append(route)
		spots.append(spot)
		taken.append(spot)
	_line = activity.greeting
	if partner == null:
		var remarks: Array[StoryLine] = []
		for entry: AdventurerTraitDefinition in speaker.get_traits():
			if entry != null and entry.village_remark != null: remarks.append(entry.village_remark)
		if not remarks.is_empty() and (_line == null or rng.randf() < rules.personality_remark_chance):
			_line = remarks[rng.randi_range(0, remarks.size() - 1)]
	_conversation.talked.connect(_talk)
	if partner != null:
		_companion_route = routes[1]
		_companion_delay = rules.companion_delay
	_depart(speaker, routes[0], spots[0])
	return true

func _depart(member: NPC, route: Array[HexBase], spot: Vector3) -> void:
	member.start_arrival_walk(member.global_position, false, activity)
	member.walk_arrival_path(route, spot)
	member.activity_changed.emit(member)

func _destination() -> Vector3:
	var town := _campaign.settlement
	if activity.project_id.is_empty():
		var service := town.get_service(activity.service)
		return service.get_prompt_position() if service != null else Vector3.INF
	var regional := Manager.instance.regional
	var project := regional.get_definition(activity.project_id)
	if project == null: return Vector3.INF
	if project.construction == null: return town.to_global(project.improvement_position)
	var building := regional.get_project_buildable(project.id)
	return building.global_position if is_instance_valid(building) else Vector3.INF

func _route(member: NPC, point: Vector3) -> Array[HexBase]:
	var start := _grid.get_hex_at_world_position(member.global_position)
	var path := _get_walk_path(start, _grid.get_hex_at_world_position(point, 0.0))
	for tile: HexBase in path:
		if not _campaign.settlement.contains_hex(_grid, tile): return []
	return path

func _owns(member: NPC) -> bool:
	return is_instance_valid(member) and not member.is_queued_for_deletion() and member.village_activity == activity

func _physics_process(delta: float) -> void:
	if SaveGames.is_loading or is_queued_for_deletion(): return
	if not is_instance_valid(_grid) or not is_instance_valid(_campaign.settlement) or _campaign.stage in [
		SettlementCampaign.Stage.FIND_TIMBER, SettlementCampaign.Stage.ORDER_TIMBER
	]:
		_finish()
		return
	if not _companion_route.is_empty():
		var partner := visitors[1]
		if not _owns(visitors[0]) or not is_instance_valid(partner) or partner.is_queued_for_deletion() or partner.arrival_walking or not partner.is_available_for_quest():
			_companion_route = []
			_go_home()
			return
		_companion_delay -= delta
		if _companion_delay > 0.0: return
		_depart(partner, _companion_route, spots[1])
		_companion_route = []
	var moving := false
	for member: NPC in visitors:
		if not _owns(member):
			if _phase != Phase.HOME:
				_go_home()
				return
			continue
		if member.arrival_route_blocked:
			_finish()
			return
		if not member.current_path.is_empty(): moving = true
	if moving: return
	match _phase:
		Phase.OUTBOUND:
			_phase = Phase.VISITING
			_remaining = activity.stay_seconds
			for index in visitors.size():
				var member := visitors[index]
				var target := _origin if visitors.size() == 1 else visitors[1 - index].global_position
				target.y = member.global_position.y
				if not target.is_equal_approx(member.global_position): member.look_at(target, Vector3.UP)
			if _line != null:
				_conversation.global_position = visitors[0].global_position
				_conversation.available = true
				_conversation.show()
		Phase.VISITING:
			_remaining -= delta
			if _remaining <= 0.0: _go_home()
		Phase.HOME:
			_finish()

func _talk() -> void:
	for member: NPC in visitors:
		if not _owns(member): return
	var partner := visitors[1].get_display_name() if visitors.size() > 1 else ""
	_campaign.play_reaction(_line, visitors[0].get_display_name(), {"partner": partner})
	_conversation.available = false
	_conversation.hide()

func _go_home() -> void:
	_phase = Phase.HOME
	_conversation.available = false
	_conversation.hide()
	for member: NPC in visitors:
		if not _owns(member): continue
		var home := member.get_operation_home_position()
		var route := _route(member, home)
		if route.is_empty():
			_release(member)
		else:
			member.walk_arrival_path(route, home)

func _release(member: NPC) -> void:
	if not _owns(member): return
	member.end_arrival_walk()
	member.activity_changed.emit(member)
	finished.emit(member)

func _finish() -> void:
	for member: NPC in visitors: _release(member)
	queue_free()
