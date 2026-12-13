class_name HubState
extends Node

signal changed()
signal currency_changed()
signal inventory_changed()
signal prestige_changed()
signal mapped_changed()
signal faction_activity_changed()
signal activity_log_changed()

@export var starting_currency := 100
@export var starting_items: Dictionary[ItemInfo, int] = {}
@export_group("Testing")
@export var seed_test_inventory := false
@export_range(1, 99, 1) var test_item_stack_size := 10
var currency := 0
var prestige := 0
var recruitment_prestige := 0
var stockpile: ContentGroup
var factions: Dictionary[StringName, FactionState] = {}
var spots: Dictionary[Vector3i, SpotProgress] = {}
var _mapping_update_queued := false
var activity_log: Array[String] = []
var alchemy_trial_completed := false
@export_range(4, 64, 1) var max_activity_entries := 24

func _ready() -> void:
	currency = starting_currency
	var hub_inventory := Inventory.new()
	hub_inventory.stack_size = 99
	hub_inventory.unlocked_slots = 28
	hub_inventory.max_slots = 28
	stockpile = hub_inventory
	stockpile.name = "HubStockpile"
	add_child(stockpile)
	stockpile.changed.connect(_on_inventory_changed)
	if seed_test_inventory:
		_seed_test_inventory.call_deferred()
	else:
		deposit_items.call_deferred(starting_items)
	_initialize_factions.call_deferred()

func _seed_test_inventory() -> void:
	if stockpile == null or DataManager.instance == null:
		return
	for item: ItemInfo in DataManager.instance.items:
		if item == null:
			continue
		var amount := 1 if item is EquipmentInfo else test_item_stack_size
		stockpile.add(item, amount, true)
	changed.emit()

func _initialize_factions() -> void:
	factions.clear()
	var definitions: Array[FactionDefinition] = []
	if DataManager.instance != null:
		definitions.assign(DataManager.instance.faction_definitions)
	for definition: FactionDefinition in definitions:
		if definition == null:
			continue
		var faction := FactionState.new(definition.id, definition.display_name, definition.roles, definition.responsibilities)
		faction.apply_definition(definition)
		factions[definition.id] = faction

func get_required_role_for_quest(quest: Quest) -> String:
	if quest == null:
		return ""
	var profile := quest.get_profile()
	if profile != null and profile.get_required_role() != "":
		return profile.get_required_role()
	var job_key := profile.get_behaviour() if profile != null else quest.quest_key
	match job_key:
		"scout", "survey":
			return "hunter"
		"prospect", "extract", "deepen":
			return "delver"
		"reinforce", "maintain", "reopen":
			return "crafter"
		"forage", "harvest", "plant", "water", "replant", "purify", "clear", "fill", "draw":
			return "tender"
		"delve", "salvage":
			return "delver"
		"secure":
			return "security"
		_:
			return ""

func register_npc(npc: NPC) -> void:
	if npc == null:
		return
	var faction := get_faction_for_npc(npc)
	if faction != null:
		faction.add_member(npc)
		if not npc.activity_changed.is_connected(_on_npc_activity_changed):
			npc.activity_changed.connect(_on_npc_activity_changed)
		if not npc.injuries_changed.is_connected(_on_npc_activity_changed):
			npc.injuries_changed.connect(_on_npc_activity_changed)
		if not npc.rank_progress_changed.is_connected(faction_activity_changed.emit):
			npc.rank_progress_changed.connect(faction_activity_changed.emit)
		if not SaveGames.is_loading and Manager.instance.continuing != null:
			Manager.instance.continuing.chronicle.record(npc, "joined", npc.get_role_label())
		changed.emit()

func unregister_npc(npc: NPC) -> void:
	if npc != null and npc.activity_changed.is_connected(_on_npc_activity_changed):
		npc.activity_changed.disconnect(_on_npc_activity_changed)
	if npc != null and npc.injuries_changed.is_connected(_on_npc_activity_changed):
		npc.injuries_changed.disconnect(_on_npc_activity_changed)
	if npc != null and npc.rank_progress_changed.is_connected(faction_activity_changed.emit):
		npc.rank_progress_changed.disconnect(faction_activity_changed.emit)
	for faction: FactionState in factions.values():
		faction.remove_member(npc)
	changed.emit()

func _on_npc_activity_changed(_npc: NPC) -> void:
	faction_activity_changed.emit()

func record_activity(message: String) -> void:
	if message == "":
		return
	activity_log.push_front(message)
	if activity_log.size() > max_activity_entries:
		activity_log.resize(max_activity_entries)
	activity_log_changed.emit()

func get_activity_log() -> Array[String]:
	return activity_log.duplicate()

func get_faction_for_roles(roles: Array[String]) -> FactionState:
	for faction: FactionState in factions.values():
		for role in roles:
			if faction.supports_role(role):
				return faction
	return factions.get(&"adventurers") as FactionState

func get_faction_for_npc(npc: NPC) -> FactionState:
	if npc == null:
		return factions.get(&"adventurers") as FactionState
	if npc.npc_info != null and npc.npc_info.faction_id != &"":
		var configured_faction := factions.get(npc.npc_info.faction_id) as FactionState
		if configured_faction != null:
			return configured_faction
	return get_faction_for_roles(npc.get_operation_roles())

func get_faction_for_quest(quest: Quest) -> FactionState:
	if quest != null:
		for faction: FactionState in factions.values():
			if faction.definition != null and faction.definition.prefers_quest(quest):
				return faction
	var required_role := get_required_role_for_quest(quest)
	for faction: FactionState in factions.values():
		if faction.supports_role(required_role):
			return faction
	return factions.get(&"adventurers") as FactionState

func get_spot(hex: HexBase) -> SpotProgress:
	if hex == null:
		return null
	if spots.has(hex.cube_id):
		var existing := spots[hex.cube_id] as SpotProgress
		if existing != null and existing.structure_id == "" and hex.structure != null and hex.structure.structure_info != null:
			existing.structure_id = hex.structure.structure_info.id
		return existing
	var structure_id := ""
	if hex.structure != null and hex.structure.structure_info != null:
		structure_id = hex.structure.structure_info.id
	var spot := SpotProgress.new(hex.cube_id, structure_id)
	spots[hex.cube_id] = spot
	return spot

func mark_mapped(hex: HexBase) -> void:
	var spot := get_spot(hex)
	if spot == null:
		return
	spot.mark_mapped()
	# Exploration changes the map, not the inventory or roster. Batch a group of
	# revealed tiles into one update rather than rebuilding every hidden window.
	if not _mapping_update_queued:
		_mapping_update_queued = true
		_emit_mapping_update.call_deferred()

func _emit_mapping_update() -> void:
	_mapping_update_queued = false
	mapped_changed.emit()

func mark_operation(hex: HexBase, operation_type: String) -> void:
	var spot := get_spot(hex)
	if spot == null:
		return
	spot.mark_operation(operation_type)
	changed.emit()

func deposit_items(items: Dictionary[ItemInfo, int]) -> Dictionary[ItemInfo, int]:
	var deposited: Dictionary[ItemInfo, int] = {}
	if stockpile == null:
		return deposited
	for item: ItemInfo in items.keys():
		if item == null:
			continue
		var amount := maxi(0, int(items[item]))
		if amount > 0:
			var added := amount - stockpile.add(item, amount, true)
			if added > 0:
				deposited[item] = added
	changed.emit()
	return deposited

func adopt_inventory(source: ContentGroup) -> void:
	if source == null or stockpile == null or source == stockpile:
		return
	var items: Dictionary[ItemInfo, int] = {}
	for slot: ContentSlotResource in source.data:
		if slot == null or slot.get_content() == null or slot.count <= 0:
			continue
		var item := slot.get_content() as ItemInfo
		if item != null:
			items[item] = items.get(item, 0) + slot.count
	if items.is_empty():
		return
	if source.transfer_all_to(stockpile, items, true):
		changed.emit()

func withdraw_items(items: Dictionary[ItemInfo, int]) -> bool:
	if stockpile == null or not stockpile.has_all(items):
		return false
	for item: ItemInfo in items.keys():
		stockpile.remove(item, int(items[item]))
	changed.emit()
	return true

func add_currency(amount: int) -> void:
	var value := maxi(0, currency + amount)
	if value == currency: return
	currency = value
	currency_changed.emit()
	changed.emit()

func reserve_currency(amount: int) -> bool:
	if amount < 0 or currency < amount:
		return false
	currency -= amount
	currency_changed.emit()
	changed.emit()
	return true

func add_prestige(amount: int) -> void:
	var value := maxi(0, prestige + amount)
	if value == prestige: return
	prestige = value
	recruitment_prestige = maxi(recruitment_prestige, prestige)
	prestige_changed.emit()
	changed.emit()

func record_operation_completed(quest: Quest) -> void:
	var completed_activity := tr("HUB_ACTIVITY_COMPLETED") % _get_operation_label(quest)
	var faction := get_faction_for_quest(quest)
	if faction != null and quest.uses_guild_roster():
		faction.completed_operations += 1
		faction.last_activity = completed_activity
	record_activity(completed_activity)
	changed.emit()

func _get_operation_label(quest: Quest) -> String:
	if quest == null:
		return tr("HUB_UNKNOWN_OPERATION")
	var operation_key := "QUEST_TYPE_%s" % quest.quest_key.to_upper()
	var operation_name := tr(operation_key)
	return quest.quest_key.capitalize() if operation_name == operation_key else operation_name

func get_stockpile_summary() -> String:
	if stockpile == null:
		return tr("HUB_STOCKPILE_EMPTY")
	var entries: Array[String] = []
	for slot: ContentSlotResource in stockpile.data:
		if slot == null or slot.get_content() == null or slot.count <= 0:
			continue
		var content := slot.get_content() as ItemInfo
		if content != null:
			entries.append("%s x%s" % [content.get_display_name(), slot.count])
	if entries.is_empty():
		return tr("HUB_STOCKPILE_EMPTY")
	return tr("HUB_STOCKPILE_SUMMARY") % ", ".join(entries)

func _on_inventory_changed() -> void:
	inventory_changed.emit()
	changed.emit()
