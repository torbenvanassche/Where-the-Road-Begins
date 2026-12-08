class_name SettlementCampaign
extends Node

## The opening chapter follows real construction state; it never consumes supplies
## or completes buildings on the player's behalf.
signal changed()
signal destination_changed()
signal journal_tabs_changed()

# Keep existing stage values for the checkpoint metadata and saved marker state.
enum Stage {
	BLUEPRINT, PLACE_FOUNDATION, MATERIALS, CONSTRUCTION, COMPLETE, MEET_VILLAGE,
	FIRST_SHIPMENT, CRAFT_SHIPMENT, IMPROVE_VILLAGE, FIND_TIMBER, ORDER_TIMBER,
	WAIT_TIMBER, COLLECT_TIMBER, FORGE_AID_BLUEPRINT, FORGE_AID_MATERIALS,
}
@export var chapter: OpeningChapterDefinition = preload("res://resources/campaign/opening_chapter.tres")
var _chapter_completion_announced := false

const FORGE := preload("res://resources/structure_info/forge.tres")
const FOREST := preload("res://resources/structure_info/forest.tres")
const BUILD_QUEST := preload("res://tools/quest_system/resources/quests/build_forge.tres")
const IRON := preload("res://resources/item_info/iron_ore.tres")
const RAW_WOOD := preload("res://resources/item_info/wood_raw.tres")
const TIMBER_TASK := "complete_timber_commission"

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

func _ready() -> void:
	_connect_managers.call_deferred()

func _connect_managers() -> void:
	Manager.instance.hub.changed.connect(queue_refresh)
	Manager.instance.hub.mapped_changed.connect(queue_refresh)
	Manager.instance.quests.quest_list_changed.connect(queue_refresh)
	Manager.instance.operations.operations_changed.connect(queue_refresh)
	Manager.instance.transport.changed.connect(queue_refresh)
	Manager.instance.regional.changed.connect(queue_refresh)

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
	var coord := get_trade_coord()
	if forge_open:
		if Manager.instance.regional.completed_project_count() < chapter.required_projects: stage = Stage.IMPROVE_VILLAGE
		elif Manager.instance.transport.is_partner(coord): stage = Stage.COMPLETE
		elif Manager.instance.transport.has_first_delivery(coord): stage = Stage.CRAFT_SHIPMENT
		elif coord != Vector3i.MAX: stage = Stage.FIRST_SHIPMENT
		else: stage = Stage.MEET_VILLAGE
	elif _needs_forge_aid():
		stage = Stage.FORGE_AID_BLUEPRINT if get_foundation() == null else Stage.FORGE_AID_MATERIALS
	elif get_foundation() != null:
		stage = Stage.CONSTRUCTION if has_materials() else Stage.MATERIALS
	elif Manager.instance.hub.stockpile.get_count(get_blueprint()) > 0:
		stage = Stage.PLACE_FOUNDATION
	else:
		stage = _get_first_commission_stage()
	_refresh_opening_marker()
	_refresh_journal_introductions(forge_open, coord != Vector3i.MAX)
	if forge_open and not _completion_announced:
		_completion_announced = true
		Manager.instance.hub.add_currency(chapter.forge_grant)
		Manager.instance.journal.complete_task("open_blacksmith")
		var message := tr("CAMPAIGN_FORGE_COMPLETE_NOTICE") % chapter.forge_grant
		Manager.instance.hub.record_activity(message)
		if Manager.instance.toast != null:
			Manager.instance.toast.notify_report(message)
	if stage == Stage.COMPLETE and not _chapter_completion_announced:
		_chapter_completion_announced = true
		Manager.instance.regional.chapter_complete = true
		Manager.instance.journal.complete_task("community_foothold")
		Manager.instance.hub.add_currency(chapter.completion_grant)
		Manager.instance.hub.add_prestige(chapter.completion_prestige)
		var message := tr("CAMPAIGN_OPENING_COMPLETE_NOTICE") % [chapter.completion_grant, chapter.completion_prestige]
		Manager.instance.hub.record_activity(message)
		Manager.instance.toast.notify_report(message, GameUI.SUCCESS)
	if forge_open: Manager.instance.journal.unlock_entry("regional_trade")
	var woodland_route := _opening_woods.cube_id if stage == Stage.FIND_TIMBER and is_instance_valid(_opening_woods) else Vector3i.MAX
	var presentation_key := str([stage, get_opening_objective_key(), woodland_route, Manager.instance.regional.completed_project_count(), Manager.instance.hub.currency, Manager.instance.hub.prestige, Manager.instance.hub.stockpile.data.map(func(slot: ContentSlotResource) -> Array: return [slot.get_content(), slot.count]), coord, requirements_loaded()])
	if presentation_key != _presentation_key:
		_presentation_key = presentation_key
		changed.emit()

func is_forge_chapter() -> bool:
	return is_first_commission() or stage in [
		Stage.BLUEPRINT, Stage.PLACE_FOUNDATION, Stage.MATERIALS, Stage.CONSTRUCTION,
		Stage.FORGE_AID_BLUEPRINT, Stage.FORGE_AID_MATERIALS,
	]

func is_first_commission() -> bool:
	return stage in [Stage.FIND_TIMBER, Stage.ORDER_TIMBER, Stage.WAIT_TIMBER, Stage.COLLECT_TIMBER]

func has_opening_objective() -> bool:
	return is_instance_valid(settlement) and stage != Stage.COMPLETE

func get_opening_objective_key() -> String:
	if not has_opening_objective():
		return ""
	var action := get_primary_action()
	var woods := ":%s" % _opening_woods.cube_id if action == "woods" and is_instance_valid(_opening_woods) else ""
	return "%d:%s%s" % [stage, action, woods]

func _refresh_opening_marker() -> void:
	if is_instance_valid(destination) and not HexBase.is_location_mapped(destination):
		clear_destination()
	if not has_opening_objective():
		if _tracked_opening_stage >= 0:
			clear_destination()
		return

	var step := get_opening_objective_key()
	if step == _opening_marker_step:
		return
	# Older saves may already have a player-selected destination.
	if _opening_marker_step.is_empty() and _tracked_opening_stage < 0 and is_instance_valid(destination):
		_opening_marker_step = step
		return

	var marker_action := get_primary_action()
	match marker_action:
		"requests": marker_action = "board"
		"shipments": marker_action = "village"
		"stockpile", "commissions", "place_forge", "forge_aid": marker_action = ""
	var target := get_destination(marker_action)
	if HexBase.is_location_mapped(target):
		_opening_marker_step = step
		track_destination(target, tr("CAMPAIGN_DESTINATION_%s" % marker_action.to_upper()), int(stage))
	elif marker_action.is_empty():
		_opening_marker_step = step
		if _tracked_opening_stage >= 0:
			clear_destination()
	elif _tracked_opening_stage >= 0:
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
	if Manager.instance.journal.is_task_completed(TIMBER_TASK):
		relevant_tabs.append_array(["inventory", "notes"])
	if forge_open:
		relevant_tabs.append("notes")
	if trade_contact_known or stage in [Stage.MEET_VILLAGE, Stage.FIRST_SHIPMENT, Stage.CRAFT_SHIPMENT, Stage.COMPLETE]:
		relevant_tabs.append("trade")
	introduce_journal_tabs(relevant_tabs)

func get_quest_board_tab() -> String:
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
	return tr("COMMUNITY_CHAPTER_TITLE")

func get_purpose() -> String:
	return tr("CAMPAIGN_OPENING_PURPOSE") % chapter.required_projects

func get_current_requirements() -> Dictionary[ItemInfo, int]:
	if is_forge_chapter(): return get_materials()
	if stage == Stage.CRAFT_SHIPMENT: return TransportManager.PARTNERSHIP_REQUEST.cargo
	if stage == Stage.FIRST_SHIPMENT: return Manager.instance.transport.get_request(get_trade_coord()).cargo
	return {}

func requirements_loaded() -> bool:
	var shipment := Manager.instance.transport.active_shipment
	if shipment.is_empty() or shipment.destination != get_trade_coord() or shipment.phase != "outbound": return false
	var wanted := TransportManager.PARTNERSHIP_REQUEST.id if stage == Stage.CRAFT_SHIPMENT else TransportManager.REQUESTS[0].id
	return shipment.request_id == wanted

func get_requirement_count(item: ItemInfo) -> int:
	if requirements_loaded(): return int(Manager.instance.transport.active_shipment.cargo.get(item, 0))
	return Manager.instance.hub.stockpile.get_count(item)

func _refresh_timber_objective() -> void:
	if Manager.instance.journal.is_task_completed(TIMBER_TASK):
		return
	for operation: HubOperation in Manager.instance.operations.operations:
		var quest := operation.quest
		if _is_timber_commission(quest) and quest.context.get("reward_claimed", false):
			Manager.instance.journal.complete_task(TIMBER_TASK)
			return

func _is_timber_commission(quest: Quest) -> bool:
	if quest == null or not is_instance_valid(quest.location) or quest.location.structure == null:
		return false
	var profile := quest.get_profile()
	return quest.location.structure.structure_info == FOREST and profile != null and profile.behaviour == "harvest"

func _get_first_commission_stage() -> Stage:
	if Manager.instance.journal.is_task_completed(TIMBER_TASK):
		return Stage.BLUEPRINT
	var timber := _get_timber_commission()
	if timber != null:
		return Stage.COLLECT_TIMBER if timber.is_state(Quest.QuestState.COMPLETE) else Stage.WAIT_TIMBER
	var grid := Manager.instance.transport.get_grid()
	if grid == null or not grid.initialized:
		return Stage.FIND_TIMBER
	if not _can_harvest_wood(_opening_woods):
		_opening_woods = _find_opening_woods(grid)
	if _opening_woods == null:
		return Stage.BLUEPRINT
	return Stage.ORDER_TIMBER if _opening_woods.is_explored else Stage.FIND_TIMBER

func _get_timber_commission() -> Quest:
	var timber: Quest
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
	return is_instance_valid(site) and site.get_filtered_quest_types().has("harvest")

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
	if stage == Stage.COMPLETE: return tr("NETWORK_TITLE")
	if not is_forge_chapter(): return tr("CAMPAIGN_TRADE_STEP_%s" % Stage.keys()[stage])
	return tr("CAMPAIGN_FORGE_STEP_%s" % Stage.keys()[stage])

func get_guidance() -> String:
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
	if stage == Stage.COMPLETE: return tr("NETWORK_GUIDANCE")
	if not is_forge_chapter():
		if requirements_loaded(): return tr("CAMPAIGN_TRADE_GUIDANCE_DELIVERING")
		return tr("CAMPAIGN_TRADE_GUIDANCE_%s" % Stage.keys()[stage])
	return tr("CAMPAIGN_FORGE_GUIDANCE_%s" % Stage.keys()[stage])

func get_primary_action() -> String:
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
			return ""
		Stage.FIRST_SHIPMENT:
			return "shipments"
		Stage.CRAFT_SHIPMENT:
			return "shipments" if requirements_loaded() or Manager.instance.hub.stockpile.has_all(get_current_requirements()) else "blacksmith"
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
	if action == "forge_aid":
		return stage in [Stage.FORGE_AID_BLUEPRINT, Stage.FORGE_AID_MATERIALS] \
			and not SaveGames.is_loading and is_instance_valid(settlement) \
			and not settlement.has_service(&"Blacksmith") and _needs_forge_aid()
	if action == "requests": return true
	if action == "shipments": return get_trade_coord() != Vector3i.MAX
	if action == "place_forge": return Manager.instance.hub.stockpile.has_all(FORGE.build_cost)
	return action in ["stockpile", "commissions"] or HexBase.is_location_mapped(get_destination(action))

func perform_action(action: String, dismiss_window_on_mark := true) -> void:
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
	if action in ["stockpile", "commissions"]:
		if Manager.instance.player_instance != null:
			Manager.instance.player_instance.open_hub_tab("inventory" if action == "stockpile" else "operations")
		return
	var target := get_destination(action)
	if target == null:
		return
	var tracked_stage := int(stage) if has_opening_objective() and action == get_primary_action() else -1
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
