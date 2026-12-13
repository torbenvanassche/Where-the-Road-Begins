class_name SettlementCampaign
extends Node

## The opening chapter follows real construction state; it never consumes supplies
## or completes buildings on the player's behalf.
signal changed()
signal destination_changed()
signal arrival_guide_changed()
signal journal_tabs_changed()

# Keep existing stage values for the checkpoint metadata and saved marker state.
enum Stage {
	BLUEPRINT, PLACE_FOUNDATION, MATERIALS, CONSTRUCTION, COMPLETE, MEET_VILLAGE,
	FIRST_SHIPMENT, CRAFT_SHIPMENT, IMPROVE_VILLAGE, FIND_TIMBER, ORDER_TIMBER,
	WAIT_TIMBER, COLLECT_TIMBER, FORGE_AID_BLUEPRINT, FORGE_AID_MATERIALS, OPENING_REQUIREMENTS,
}
@export var chapter: OpeningChapterDefinition = preload("res://resources/campaign/opening_chapter.tres")
const DEFAULT_CONVERSATIONS := preload("res://resources/campaign/story_conversations.tres")
@export var conversations: StoryConversations = DEFAULT_CONVERSATIONS
var _chapter_completion_announced := false

const FORGE := preload("res://resources/structure_info/forge.tres")
const FOREST := preload("res://resources/structure_info/forest.tres")
const BUILD_QUEST := preload("res://tools/quest_system/resources/quests/build_forge.tres")
const IRON := preload("res://resources/item_info/iron_ore.tres")
const RAW_WOOD := preload("res://resources/item_info/wood_raw.tres")
const ARRIVAL_WALK_SCENE := "res://scenes/campaign/arrival_walk.tscn"

# The first four values are already stored in existing saves.
enum Arrival { NONE, OUTBOUND, RETURN, AT_BOARD, WAITING_TO_TALK }

var arrival_phase := Arrival.NONE
var arrival_companion := ""
var arrival_guide: NPC:
	set(value):
		if arrival_guide == value: return
		arrival_guide = value
		arrival_guide_changed.emit()
var _arrival_walk: Node

var settlement: Settlement
var stage: Stage = Stage.FIND_TIMBER
var destination: Node3D
var destination_name := ""
var trade_destination := Vector3i.MAX
var _tracked_opening_stage := -1
var _opening_marker_step := ""
var _introduced_journal_tabs: Array[String] = []
var _completion_announced := false
var _refresh_pending := false
var _presentation_key := ""
var _opening_woods: HexBase
var _forge_aid_blueprint: ContentGroup
var _opening_record: Dictionary[String, String] = {}
var _opening_surveyors: Dictionary[Vector3i, String] = {}

func _ready() -> void:
	if conversations == null: conversations = DEFAULT_CONVERSATIONS
	_connect_managers.call_deferred()

func _connect_managers() -> void:
	Manager.instance.hub.changed.connect(queue_refresh)
	Manager.instance.hub.mapped_changed.connect(queue_refresh)
	Manager.instance.quests.quest_list_changed.connect(queue_refresh)
	Manager.instance.operations.operations_changed.connect(queue_refresh)
	Manager.instance.operations.operation_completed.connect(_record_timber_crew)
	Manager.instance.transport.changed.connect(queue_refresh)
	Manager.instance.regional.changed.connect(queue_refresh)
	Manager.instance.journal.journal_changed.connect(queue_refresh)
	Manager.instance.continuing.changed.connect(queue_refresh)

func watch_settlement(value: Settlement) -> void:
	if is_instance_valid(settlement) and settlement.level_changed.is_connected(_on_settlement_changed):
		settlement.level_changed.disconnect(_on_settlement_changed)
	settlement = value
	if settlement != null:
		settlement.level_changed.connect(_on_settlement_changed)
	queue_refresh()

func _on_settlement_changed(_level: int) -> void:
	queue_refresh()

func queue_refresh() -> void:
	if _refresh_pending:
		return
	_refresh_pending = true
	refresh.call_deferred()

func refresh() -> void:
	_refresh_pending = false
	if SaveGames.is_loading: return
	if not is_instance_valid(settlement):
		return
	_refresh_timber_objective()
	var forge_open := settlement.has_service(&"Blacksmith")
	var timber_done := Manager.instance.journal.is_task_completed(chapter.timber_journal_task)
	var timber := _get_timber_commission() if not forge_open and not timber_done else null
	var coord := get_trade_coord()
	if forge_open:
		if _chapter_completion_announced: stage = Stage.COMPLETE
		elif Manager.instance.regional.completed_project_count() < chapter.required_projects: stage = Stage.IMPROVE_VILLAGE
		elif Manager.instance.transport.is_partner(coord):
			stage = Stage.COMPLETE if get_unmet_requirement() == null else Stage.OPENING_REQUIREMENTS
		elif Manager.instance.transport.has_first_delivery(coord): stage = Stage.CRAFT_SHIPMENT
		elif coord != Vector3i.MAX: stage = Stage.FIRST_SHIPMENT
		else: stage = Stage.MEET_VILLAGE
	elif timber != null and timber.is_state(Quest.QuestState.COMPLETE):
		stage = Stage.COLLECT_TIMBER
	elif _needs_forge_aid():
		stage = Stage.FORGE_AID_BLUEPRINT if get_foundation() == null else Stage.FORGE_AID_MATERIALS
	elif get_foundation() != null:
		stage = Stage.CONSTRUCTION if has_materials() else Stage.MATERIALS
	elif Manager.instance.hub.stockpile.get_count(get_blueprint()) > 0:
		stage = Stage.PLACE_FOUNDATION
	elif timber_done:
		stage = Stage.BLUEPRINT
	elif timber != null:
		stage = Stage.WAIT_TIMBER
	else:
		stage = _get_opening_woods_stage()
	_refresh_objective_marker()
	_refresh_journal_introductions(forge_open, coord != Vector3i.MAX)
	if forge_open and not _completion_announced:
		_completion_announced = true
		_record_opening_entry("FORGE")
		Manager.instance.regional.grant_progression_reward(chapter.forge_reward)
		if conversations.forge_opened != null:
			var details: Dictionary[String, String] = {"coins": str(chapter.forge_reward.coins if chapter.forge_reward != null else 0)}
			var message := conversations.forge_opened.render("", details)
			if not message.is_empty(): Manager.instance.hub.record_activity(message)
			play_reaction(conversations.forge_opened, "", details)
	if stage == Stage.COMPLETE and not _chapter_completion_announced:
		_record_opening_entry("COMPLETE")
		_chapter_completion_announced = true
		_opening_surveyors.clear()
		Manager.instance.regional.chapter_complete = true
		var reward := chapter.completion_reward
		Manager.instance.regional.grant_progression_reward(reward)
		var message := tr("CAMPAIGN_OPENING_COMPLETE_NOTICE") % [reward.coins if reward != null else 0, reward.prestige if reward != null else 0]
		Manager.instance.hub.record_activity(message)
		if Manager.instance.toast != null: Manager.instance.toast.notify_report(message, GameUI.SUCCESS)
	if forge_open and chapter.forge_reward != null:
		for entry: String in chapter.forge_reward.journal_entries:
			Manager.instance.journal.unlock_entry(entry)
	var woodland_route := _opening_woods.cube_id if stage == Stage.FIND_TIMBER and is_instance_valid(_opening_woods) else Vector3i.MAX
	var presentation_key := str([stage, get_objective_key(), get_step_text(), woodland_route, Manager.instance.regional.completed_project_count(), Manager.instance.hub.currency, Manager.instance.hub.prestige, Manager.instance.hub.stockpile.data.map(func(slot: ContentSlotResource) -> Array: return [slot.get_content(), slot.count]), coord, requirements_loaded(), _opening_record, get_requirement_rows()])
	if presentation_key != _presentation_key:
		_presentation_key = presentation_key
		changed.emit()

func is_forge_chapter() -> bool:
	return is_first_commission() or stage in [
		Stage.BLUEPRINT, Stage.PLACE_FOUNDATION, Stage.MATERIALS, Stage.CONSTRUCTION,
		Stage.FORGE_AID_BLUEPRINT, Stage.FORGE_AID_MATERIALS,
	]

func _record_opening_entry(entry: String, crew := "") -> void:
	if SaveGames.is_loading or _chapter_completion_announced or _opening_record.has(entry):
		return
	_opening_record[entry] = crew
	queue_refresh()

func _record_timber_crew(quest: Quest) -> void:
	if SaveGames.is_loading or _chapter_completion_announced or _opening_record.has("TIMBER"):
		return
	if not is_instance_valid(settlement) or settlement.has_service(&"Blacksmith") or not _is_timber_commission(quest):
		return
	_record_opening_entry("TIMBER", ", ".join(quest.get_crew_names()))
	var lead := quest.primary_member
	if not quest.context.get("stockpile_reward_received", false) or not is_instance_valid(lead) or lead.is_queued_for_deletion():
		return
	var speaker := lead.get_display_name()
	Manager.instance.continuing.chronicle.record_timber(lead)
	_record_opening_entry("TIMBER_OBSERVATION", speaker)
	play_reaction(conversations.timber_collected, speaker, {"crew": ", ".join(quest.get_crew_names())})

func play_reaction(line: StoryLine, participant: String, details: Dictionary[String, String] = {}) -> void:
	if line == null or SaveGames.is_loading or Manager.instance.toast == null: return
	Manager.instance.toast.notify_report(line.render(participant, details, true))

func record_opening_project(project_id: String, crew: String) -> void:
	_record_opening_entry("PROJECT_" + project_id.to_upper(), crew)

func record_opening_promotion(adventurer_name: String) -> void:
	_record_opening_entry("PROMOTION", adventurer_name)

func can_work_on_trade_alongside_requests() -> bool:
	if stage != Stage.IMPROVE_VILLAGE:
		return false
	var coord := get_trade_coord()
	return coord != Vector3i.MAX and not Manager.instance.transport.is_partner(coord)

func record_opening_survey(revealed: Array[Vector3i], crew: String) -> void:
	if SaveGames.is_loading or _chapter_completion_announced or crew.is_empty():
		return
	for coord: Vector3i in revealed:
		_opening_surveyors[coord] = crew

func record_opening_delivery(shipment: ShipmentJourney) -> void:
	if _chapter_completion_announced: return
	var transport := Manager.instance.transport
	var last := transport.trade_catalog.final_partnership_order()
	var partnership := last != null and shipment.request_id == last.id and transport.is_partner(shipment.destination)
	var first := transport.trade_catalog.first_partnership_order()
	if not partnership and (first == null or shipment.request_id != first.id): return
	var crews: Array[String] = []
	for coord: Vector3i in shipment.route:
		var crew: String = _opening_surveyors.get(coord, "")
		if not crew.is_empty() and not crews.has(crew):
			crews.append(crew)
	if not crews.is_empty():
		_record_opening_entry("ROUTE", ", ".join(crews))
	_record_opening_entry("PARTNERSHIP" if partnership else "REPAIRS")

func get_opening_record() -> String:
	var lines: Array[String] = []
	for entry: String in _opening_record:
		var crew: String = _opening_record[entry]
		if entry == "TIMBER_OBSERVATION":
			if conversations.timber_collected != null:
				var observation := conversations.timber_collected.render(crew, {"crew": _opening_record.get("TIMBER", crew)})
				if not observation.is_empty(): lines.append(observation)
			continue
		var key := "OPENING_RECORD_" + entry
		lines.append(tr(key) if crew.is_empty() else tr(key + "_CREW") % crew)
	return "\n\n".join(lines)

func get_recorded_timber_lead() -> String:
	var shared_credit := str(_opening_record.get("TIMBER", ""))
	return str(_opening_record.get("TIMBER_OBSERVATION", shared_credit.get_slice(", ", 0)))

func get_veteran_note() -> String:
	if is_first_commission():
		return tr(chapter.arrival_note)
	if is_forge_chapter():
		return tr(chapter.forge_note)
	var transport := Manager.instance.transport
	var coord := get_trade_coord()
	if transport.is_partner(coord):
		return tr(chapter.partnership_note) if stage in [Stage.COMPLETE, Stage.OPENING_REQUIREMENTS] else tr(chapter.requests_note)
	if transport.has_first_delivery(coord):
		return tr(chapter.equipment_note)
	if stage == Stage.IMPROVE_VILLAGE:
		return tr(chapter.requests_note)
	return tr(chapter.road_note)

func is_first_commission() -> bool:
	return stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER, Stage.WAIT_TIMBER, Stage.COLLECT_TIMBER]

func start_arrival_walk() -> void:
	if not stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER] or is_instance_valid(_arrival_walk): return
	if arrival_phase == Arrival.NONE: return
	var scene := load(ARRIVAL_WALK_SCENE) as PackedScene
	_arrival_walk = scene.instantiate()
	add_child(_arrival_walk)

func set_arrival_phase(value: Arrival) -> void:
	if value == arrival_phase: return
	arrival_phase = value
	queue_refresh()

func get_arrival_woods() -> HexBase:
	return _opening_woods if _can_harvest_wood(_opening_woods) else null

func get_arrival_harvester(location: HexBase, job: String) -> String:
	if not stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER]: return ""
	return arrival_companion if job == chapter.preferred_timber_job and location == _opening_woods else ""

func get_objective_key() -> String:
	if not is_instance_valid(settlement): return ""
	if stage == Stage.COMPLETE:
		var continuing := Manager.instance.continuing
		var objective := continuing.next_objective()
		if objective.is_empty(): return ""
		return "%s:%d:%s:%s" % [continuing.chapter().id, objective.index, objective.action, objective.ready]
	var action := get_primary_action()
	var woods := ":%s" % _opening_woods.cube_id if action == "woods" and is_instance_valid(_opening_woods) else ""
	return "%d:%s%s:%d" % [stage, action, woods, arrival_phase]

func _refresh_objective_marker() -> void:
	var automatic := _tracked_opening_stage >= 0
	if not automatic and is_instance_valid(destination) and not HexBase.is_location_mapped(destination):
		clear_destination()
	var step := get_objective_key()
	if step.is_empty():
		if automatic: clear_destination()
		return

	var marker_action := get_primary_action()
	var target: Node3D
	var label := ""
	match marker_action:
		"requests":
			var regional := Manager.instance.regional
			var project_id := regional.get_next_project_id()
			var building := regional.get_project_buildable(project_id)
			if building != null and building.current_step is BuildRequest:
				target = building.current_step
				label = tr("CAMPAIGN_DESTINATION_PROJECT_FOUNDATION") % regional.get_definition(project_id).get_title()
			else:
				marker_action = "board"
		"shipments", "stockpile", "commissions", "place_forge", "forge_aid", "expedition_plans", "story_incident", "story_draft":
			marker_action = ""
	if target == null and not marker_action.is_empty():
		target = get_destination(marker_action)
		label = tr("CAMPAIGN_DESTINATION_%s" % marker_action.to_upper())
	if not HexBase.is_location_mapped(target): target = null

	if step == _opening_marker_step and (not automatic or (target != null and destination == target)):
		return
	# Older saves may already have a player-selected destination.
	if _opening_marker_step.is_empty() and not automatic and is_instance_valid(destination):
		_opening_marker_step = step
		return

	if target != null:
		_opening_marker_step = step
		track_destination(target, label, int(stage))
	elif marker_action.is_empty():
		_opening_marker_step = step
		if automatic: clear_destination()
	elif automatic:
		# Retry the same objective if its physical target is not ready yet.
		_opening_marker_step = ""
		clear_destination()

func is_journal_tab_introduced(tab: String) -> bool:
	return tab == "projects" or _introduced_journal_tabs.has(tab)

func introduce_journal_tabs(tabs: Array[String]) -> void:
	var previous_count := _introduced_journal_tabs.size()
	for tab: String in tabs:
		if not is_journal_tab_introduced(tab):
			_introduced_journal_tabs.append(tab)
	if _introduced_journal_tabs.size() != previous_count:
		journal_tabs_changed.emit()

func _refresh_journal_introductions(forge_open: bool, trade_contact_known: bool) -> void:
	var relevant_tabs: Array[String] = []
	if not is_first_commission() and stage != Stage.BLUEPRINT:
		relevant_tabs.append("inventory")
	if (not is_first_commission() and not stage in [Stage.BLUEPRINT, Stage.PLACE_FOUNDATION]) or not Manager.instance.quests.get_commissions().is_empty():
		relevant_tabs.append_array(["operations", "people"])
	if Manager.instance.journal.is_task_completed(chapter.timber_journal_task):
		relevant_tabs.append_array(["inventory", "notes"])
	if forge_open:
		relevant_tabs.append("notes")
	if trade_contact_known or stage in [Stage.MEET_VILLAGE, Stage.FIRST_SHIPMENT, Stage.CRAFT_SHIPMENT, Stage.COMPLETE]:
		relevant_tabs.append("trade")
	introduce_journal_tabs(relevant_tabs)

func get_quest_board_tab() -> String:
	if stage == Stage.COMPLETE and Manager.instance.continuing.next_action() == "board": return "guild"
	return "guild" if is_forge_chapter() or stage == Stage.MEET_VILLAGE else "village"

func get_trade_coord() -> Vector3i:
	var transport := Manager.instance.transport
	var contacts: Array[Vector3i] = []
	contacts.assign(transport.villages.keys())
	contacts.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return str(a) < str(b))
	for coord: Vector3i in contacts:
		if transport.is_village_discovered(coord) and transport.is_partner(coord):
			trade_destination = coord
			return coord
	if transport.villages.has(trade_destination) and transport.is_village_discovered(trade_destination): return trade_destination
	for coord: Vector3i in contacts:
		if transport.is_village_discovered(coord):
			trade_destination = coord
			return coord
	var discovered := transport.destinations()
	return discovered[0].get_parent().cube_id if not discovered.is_empty() else Vector3i.MAX

func get_title() -> String:
	return tr(chapter.title)

func get_purpose() -> String:
	var purpose := tr(chapter.purpose)
	return purpose.replace("%d", str(chapter.required_projects))

func get_unmet_requirement() -> StoryObjective:
	for requirement: StoryObjective in chapter.completion_requirements:
		if requirement != null and not Manager.instance.continuing.objective_met(requirement): return requirement
	return null

func get_requirement_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for requirement: StoryObjective in chapter.completion_requirements:
		if requirement == null: continue
		rows.append({"text": tr(requirement.text), "done": Manager.instance.continuing.objective_met(requirement)})
	return rows

func get_current_requirements() -> Dictionary[ItemInfo, int]:
	if is_forge_chapter(): return get_materials()
	var order := _opening_trade_order()
	if order != null: return order.cargo
	return {}

func _opening_trade_order() -> ShipmentRequest:
	if not stage in [Stage.CRAFT_SHIPMENT, Stage.FIRST_SHIPMENT]: return null
	return Manager.instance.transport.get_pending_partnership_order(get_trade_coord())

func requirements_loaded() -> bool:
	var shipment := Manager.instance.transport.active_shipment
	if shipment.is_empty() or shipment.destination != get_trade_coord() or shipment.phase != "outbound": return false
	var order := _opening_trade_order()
	return order != null and shipment.request_id == order.id

func get_requirement_count(item: ItemInfo) -> int:
	if requirements_loaded(): return int(Manager.instance.transport.active_shipment.cargo.get(item, 0))
	return Manager.instance.hub.stockpile.get_count(item)

func _refresh_timber_objective() -> void:
	if Manager.instance.journal.is_task_completed(chapter.timber_journal_task):
		return
	for operation: HubOperation in Manager.instance.operations.operations:
		var quest := operation.quest
		if _is_timber_commission(quest) and quest.context.get("reward_claimed", false):
			Manager.instance.journal.complete_task(chapter.timber_journal_task)
			return

func _is_timber_commission(quest: Quest) -> bool:
	if quest == null or not is_instance_valid(quest.location) or quest.location.structure == null:
		return false
	var profile := quest.get_profile()
	return quest.location.structure.structure_info == FOREST and profile != null and profile.get_behaviour() == chapter.timber_behaviour

func _get_opening_woods_stage() -> Stage:
	var grid := Manager.instance.transport.get_grid()
	if grid == null or not grid.initialized:
		return Stage.FIND_TIMBER
	if not _can_harvest_wood(_opening_woods):
		_opening_woods = _find_opening_woods(grid)
	if _opening_woods == null:
		return Stage.BLUEPRINT
	return Stage.ORDER_TIMBER if _opening_woods.is_explored else Stage.FIND_TIMBER

func _get_timber_commission() -> Quest:
	var timber: Quest = null
	for quest: Quest in Manager.instance.quests.get_commissions():
		if not _is_timber_commission(quest) or quest.is_state(Quest.QuestState.FAILED) or quest.is_state(Quest.QuestState.CANCELLED):
			continue
		if quest.is_state(Quest.QuestState.COMPLETE):
			return quest
		if timber == null or timber.is_state(Quest.QuestState.WAITING):
			timber = quest
	return timber

func get_opening_timber_target() -> HexBase:
	if stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER] and _can_harvest_wood(_opening_woods) and _opening_woods.is_explored:
		return _opening_woods
	return null

func get_opening_gate(from: HexBase) -> Node3D:
	if stage != Stage.FIND_TIMBER or from == null or not is_instance_valid(_opening_woods) or not is_instance_valid(settlement):
		return null
	var grid := Manager.instance.transport.get_grid()
	return settlement.find_exit_towards(grid, from, _opening_woods) if grid != null and grid.initialized else null

func _find_opening_woods(grid: MainGrid) -> HexBase:
	var starting_woods := grid.get_required_starting_structure(FOREST)
	if _can_harvest_wood(starting_woods) and Manager.instance.quests.is_quest_location_reachable(starting_woods, grid):
		return starting_woods
	var origin := Manager.instance.quests.get_active_quest_origin_hex(grid)
	if origin == null:
		return null
	var nearest: HexBase
	var distance := grid.required_structure_max_walk_distance + 1
	for hex: HexBase in grid.get_structured_hexes():
		if not hex.is_explored or not _can_harvest_wood(hex):
			continue
		var steps := GridUtils.cube_distance(origin.cube_id, hex.cube_id)
		if steps < distance and Manager.instance.quests.is_quest_location_reachable(hex, grid):
			nearest = hex
			distance = steps
	return nearest

func _can_harvest_wood(hex: HexBase) -> bool:
	if not is_instance_valid(hex) or hex.structure == null or hex.structure.structure_info != FOREST:
		return false
	var site := hex.structure.instance as QuestObjective
	return is_instance_valid(site) and site.get_filtered_quest_types().has(chapter.preferred_timber_job)

func get_blueprint() -> ItemInfo:
	return FORGE.build_cost.keys()[0] as ItemInfo

func get_foundation() -> BuildRequest:
	if not is_instance_valid(settlement):
		return null
	for buildable: Buildable in settlement.buildables:
		if not is_instance_valid(buildable):
			continue
		var request := buildable.current_step as BuildRequest
		if request != null and request.quest != null and request.recipe_path == BUILD_QUEST.resource_path:
			return request
	return null

func get_materials() -> Dictionary[ItemInfo, int]:
	var result: Dictionary[ItemInfo, int] = {}
	var foundation := get_foundation()
	var quest := foundation.quest if foundation != null else BUILD_QUEST
	for item: ItemInfo in quest.requested_items:
		var delivered := quest.progress_tracker.get_count(item) if quest.progress_tracker != null else 0
		result[item] = maxi(0, quest.requested_items[item] - delivered)
	return result

func has_materials() -> bool:
	return Manager.instance.hub.stockpile.has_all(get_materials())

func _needs_forge_aid() -> bool:
	var hub := Manager.instance.hub
	if hub.currency > 0:
		return false
	if get_foundation() != null:
		return not has_materials()
	return not hub.stockpile.has_all(FORGE.build_cost)

func _use_forge_aid() -> void:
	var foundation := get_foundation()
	if foundation == null:
		if FORGE.is_queued:
			return
		# Only placement can spend this blueprint. It never enters the stockpile.
		if not is_instance_valid(_forge_aid_blueprint):
			_forge_aid_blueprint = ContentGroup.new()
			add_child(_forge_aid_blueprint)
			_forge_aid_blueprint.add_slot(ContentSlotResource.new(0, get_blueprint(), 1, true, false))
		if not _forge_aid_blueprint.has_all(FORGE.build_cost):
			_forge_aid_blueprint.add(get_blueprint())
		WorldPlacement.begin(FORGE, _forge_aid_blueprint)
		return

	var stockpile := Manager.instance.hub.stockpile
	var requirements := get_materials()
	foundation.quest.initialize()
	var delivery := foundation.quest.progress_tracker
	var contribution: Dictionary[ItemInfo, int] = {}
	for item: ItemInfo in requirements:
		contribution[item] = mini(requirements[item], stockpile.get_count(item))
	if not stockpile.transfer_all_to(delivery, contribution):
		return
	for item: ItemInfo in requirements:
		# Keep donated materials in the delivery tracker so they cannot be resold.
		delivery.add(item, requirements[item] - contribution[item])
	foundation.complete_delivery()

func _get_materials_action() -> String:
	var timber := _get_timber_commission()
	var only_timber_missing := true
	var materials := get_materials()
	var stockpile := Manager.instance.hub.stockpile
	for item: ItemInfo in materials:
		var missing := int(materials[item]) - stockpile.get_count(item)
		if missing <= 0 or (item == RAW_WOOD and timber != null and not timber.is_state(Quest.QuestState.WAITING)):
			continue
		only_timber_missing = false
		if _can_buy_supplies(item, missing):
			return "market"
	if only_timber_missing and timber != null:
		return "board" if timber.is_state(Quest.QuestState.COMPLETE) else "commissions"
	return "board"

func _get_missing_amount(item: ItemInfo) -> int:
	return maxi(0, get_materials().get(item, 0) - Manager.instance.hub.stockpile.get_count(item))

func _can_buy_supplies(item: ItemInfo, amount: int) -> bool:
	var market := get_destination("market") as Market
	return market != null and market.buy_inventory.get_count(item) >= amount and Manager.instance.hub.currency >= item.get_buy_value() * amount

func get_step_text() -> String:
	if stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER]:
		match arrival_phase:
			Arrival.WAITING_TO_TALK: return tr("ARRIVAL_STEP_TALK")
			Arrival.OUTBOUND: return tr("ARRIVAL_STEP_WALK")
			Arrival.RETURN: return tr("ARRIVAL_STEP_RETURN")
			Arrival.AT_BOARD: return tr("ARRIVAL_STEP_POST")
	if stage in [Stage.FORGE_AID_BLUEPRINT, Stage.FORGE_AID_MATERIALS]:
		return tr("CAMPAIGN_FORGE_AID_STEP")
	if stage == Stage.WAIT_TIMBER and get_primary_action() == "market":
		return tr("CAMPAIGN_FORGE_STEP_PREPARE")
	if stage == Stage.MATERIALS:
		var action := _get_materials_action()
		if action == "commissions":
			return tr("CAMPAIGN_FORGE_STEP_WAIT_FOR_WOOD")
		var timber := _get_timber_commission()
		if timber != null and timber.is_state(Quest.QuestState.COMPLETE) and _get_missing_amount(IRON) == 0:
			return tr("CAMPAIGN_TIMBER_STEP_COLLECT_TIMBER")
		if action == "market":
			return tr("CAMPAIGN_FORGE_STEP_BUY_SUPPLIES")
	if is_first_commission():
		return tr("CAMPAIGN_TIMBER_STEP_%s" % Stage.keys()[stage])
	if stage == Stage.IMPROVE_VILLAGE:
		return tr("CAMPAIGN_OPENING_PROJECT_STEP") % [Manager.instance.regional.completed_project_count(), chapter.required_projects]
	if stage == Stage.OPENING_REQUIREMENTS:
		var requirement := get_unmet_requirement()
		return tr(requirement.text) if requirement != null else ""
	if stage == Stage.COMPLETE: return Manager.instance.continuing.next_objective().get("text", "")
	var order := _opening_trade_order()
	if order != null: return tr(order.campaign_step if not order.campaign_step.is_empty() else order.title_key)
	if not is_forge_chapter(): return tr("CAMPAIGN_TRADE_STEP_%s" % Stage.keys()[stage])
	return tr("CAMPAIGN_FORGE_STEP_%s" % Stage.keys()[stage])

func get_guidance() -> String:
	if stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER]:
		match arrival_phase:
			Arrival.WAITING_TO_TALK: return tr("ARRIVAL_GUIDANCE_TALK")
			Arrival.OUTBOUND: return tr("ARRIVAL_GUIDANCE_WALK")
			Arrival.RETURN, Arrival.AT_BOARD: return tr("ARRIVAL_GUIDANCE_POST")
	if stage in [Stage.FORGE_AID_BLUEPRINT, Stage.FORGE_AID_MATERIALS]:
		return tr("CAMPAIGN_FORGE_AID_BLUEPRINT" if stage == Stage.FORGE_AID_BLUEPRINT else "CAMPAIGN_FORGE_AID_MATERIALS")
	if stage == Stage.WAIT_TIMBER and get_primary_action() == "market":
		var missing_iron := _get_missing_amount(IRON)
		return tr("CAMPAIGN_FORGE_GUIDANCE_PREPARE") % missing_iron if missing_iron > 0 else tr("CAMPAIGN_FORGE_GUIDANCE_PREPARE_BLUEPRINT")
	if stage == Stage.MATERIALS:
		match _get_materials_action():
			"market": return tr("CAMPAIGN_FORGE_GUIDANCE_BUY_SUPPLIES")
			"commissions": return tr("CAMPAIGN_FORGE_GUIDANCE_WAIT_FOR_WOOD")
		var timber := _get_timber_commission()
		if timber != null and timber.is_state(Quest.QuestState.COMPLETE) and _get_missing_amount(IRON) == 0:
			return tr("CAMPAIGN_TIMBER_GUIDANCE_COLLECT_TIMBER")
	if is_first_commission():
		return tr("CAMPAIGN_TIMBER_GUIDANCE_%s" % Stage.keys()[stage])
	if stage == Stage.IMPROVE_VILLAGE: return tr("CAMPAIGN_OPENING_PROJECT_GUIDANCE")
	if stage == Stage.OPENING_REQUIREMENTS: return ""
	if stage == Stage.COMPLETE: return tr("NETWORK_GUIDANCE")
	if not is_forge_chapter():
		if requirements_loaded(): return tr("CAMPAIGN_TRADE_GUIDANCE_DELIVERING")
		var order := _opening_trade_order()
		if order != null: return tr(order.campaign_guidance if not order.campaign_guidance.is_empty() else order.description_key)
		return tr("CAMPAIGN_TRADE_GUIDANCE_%s" % Stage.keys()[stage])
	return tr("CAMPAIGN_FORGE_GUIDANCE_%s" % Stage.keys()[stage])

func get_primary_action() -> String:
	if stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER] and arrival_phase == Arrival.WAITING_TO_TALK:
		return ""
	if stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER] and arrival_phase in [Arrival.RETURN, Arrival.AT_BOARD]:
		return "board"
	match stage:
		Stage.FORGE_AID_BLUEPRINT, Stage.FORGE_AID_MATERIALS:
			return "forge_aid"
		Stage.FIND_TIMBER:
			return ""
		Stage.ORDER_TIMBER:
			return "woods"
		Stage.WAIT_TIMBER:
			var timber := _get_timber_commission()
			if timber != null and not timber.is_state(Quest.QuestState.WAITING) and _can_buy_supplies(get_blueprint(), 1):
				return "market"
			return "commissions"
		Stage.COLLECT_TIMBER:
			return "board"
		Stage.IMPROVE_VILLAGE:
			return "requests"
		Stage.OPENING_REQUIREMENTS:
			var requirement := get_unmet_requirement()
			return requirement.action if requirement != null else ""
		Stage.COMPLETE:
			return Manager.instance.continuing.next_action()
		Stage.BLUEPRINT:
			return "market"
		Stage.PLACE_FOUNDATION:
			return "place_forge"
		Stage.MATERIALS:
			return _get_materials_action()
		Stage.CONSTRUCTION:
			return "foundation"
		Stage.MEET_VILLAGE:
			return "board"
		Stage.FIRST_SHIPMENT, Stage.CRAFT_SHIPMENT:
			var order := _opening_trade_order()
			if order != null and not order.missing_cargo_action.is_empty() and not requirements_loaded() and not Manager.instance.hub.stockpile.has_all(order.cargo):
				return order.missing_cargo_action
			return "shipments"
		_:
			return "village"

func get_destination(action: String) -> Node3D:
	if not is_instance_valid(settlement):
		return null
	match action:
		"woods":
			return get_opening_timber_target()
		"market":
			return settlement.get_service(&"Market")
		"board":
			return settlement.get_service(&"QuestBoard")
		"foundation":
			return get_foundation()
		"home":
			return settlement.get_service(&"SettlementHome")
		"blacksmith":
			return settlement.get_service(&"Blacksmith")
		"village":
			return Manager.instance.transport.get_discovered_market(get_trade_coord())
	return null

func can_perform_action(action: String) -> bool:
	if action == "expedition_plans":
		return stage == Stage.COMPLETE and Manager.instance.continuing.next_action() == action
	if action.begins_with("story_"):
		return stage == Stage.COMPLETE and Manager.instance.continuing.has_action(action)
	if action == "forge_aid":
		return stage in [Stage.FORGE_AID_BLUEPRINT, Stage.FORGE_AID_MATERIALS] \
			and not SaveGames.is_loading and is_instance_valid(settlement) \
			and not settlement.has_service(&"Blacksmith") and _needs_forge_aid()
	if action == "requests": return true
	if action == "shipments": return get_trade_coord() != Vector3i.MAX
	if action == "place_forge": return Manager.instance.hub.stockpile.has_all(FORGE.build_cost)
	return action in ["stockpile", "commissions"] or HexBase.is_location_mapped(get_destination(action))

func perform_action(action: String, dismiss_window_on_mark := true) -> void:
	if action.begins_with("story_"):
		if can_perform_action(action): Manager.instance.continuing.perform_action(action)
		return
	if action == "forge_aid":
		if can_perform_action(action):
			_use_forge_aid()
		return
	if action == "place_forge":
		WorldPlacement.begin(FORGE, Manager.instance.hub.stockpile)
		return
	if action == "requests":
		Manager.instance.regional.open_request(Manager.instance.regional.get_next_project_id())
		return
	if action == "shipments":
		Manager.instance.transport.open_window(get_trade_coord())
		return
	if action == "expedition_plans":
		if Manager.instance.player_instance != null: Manager.instance.player_instance.open_hub_tab("projects")
		return
	if action in ["stockpile", "commissions"]:
		if Manager.instance.player_instance != null:
			Manager.instance.player_instance.open_hub_tab("inventory" if action == "stockpile" else "operations")
		return
	var target := get_destination(action)
	if target == null:
		return
	var tracked_stage := int(stage) if not get_objective_key().is_empty() and action == get_primary_action() else -1
	if track_destination(target, tr("CAMPAIGN_DESTINATION_%s" % action.to_upper()), tracked_stage) and dismiss_window_on_mark:
		SceneManager.remove_current_ui_scene()

func track_destination(target: Node3D, label: String, opening_stage := -1) -> bool:
	if target != null and not HexBase.is_location_mapped(target):
		return false
	destination = target
	destination_name = label
	_tracked_opening_stage = opening_stage
	destination_changed.emit()
	return true

func clear_destination() -> void:
	track_destination(null, "")

func arrive_at(target: Node3D) -> void:
	if destination == target and _tracked_opening_stage < 0:
		clear_destination()
