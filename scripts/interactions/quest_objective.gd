@abstract class_name QuestObjective extends Interaction

const RECOVER_EQUIPMENT_QUEST_KEY := "recover_equipment"
const RECOVERY_PROFILE := preload("res://resources/quest_profiles/quest_profile_recover_equipment.tres")

@abstract func execute_quest(q: Quest) -> void;
var state_machine: StateMachine = StateMachine.new():
	set(value):
		if is_instance_valid(state_machine) and state_machine != value:
			state_machine.free()
		state_machine = value

func _exit_tree() -> void:
	if is_instance_valid(state_machine): state_machine.free()

## Bitmap Columns
@export var quest_types: Array[String] = []
@export var bitmap: BitMap;
@export var quest_supply_requirements: Array[QuestSupplyRequirement] = []
@export var quest_profiles: Array[QuestProfile] = []

var lost_equipment: Dictionary[ItemInfo, int] = {}
var lost_adventurer_names: Array[String] = []
var discovery_id := ""
var discovery_resolved := false
var protection_crew := ""

func protection_remaining() -> int:
	return 0

func protection_credit() -> String:
	return protection_crew if not protection_crew.is_empty() else tr("PREVENTION_LOCAL_CREW")

func _ready() -> void:
	super()
	_register_discovery.call_deferred()

func _register_discovery() -> void:
	if Manager.instance != null and Manager.instance.regional != null:
		Manager.instance.regional.register_site(self)

## State changes use the same visual/collision paths as ordinary commissions.
func apply_site_state(state: String) -> bool:
	if state_machine == null or not state_machine.states.has(state): return false
	var index := state_machine.states.find(state)
	for method: String in ["_set_forest_state", "_set_crop_state", "_set_mine_state", "_set_ruins_state", "_set_water_state"]:
		if has_method(method):
			call(method, index)
			if method == "_set_forest_state" and state == "DEPLETED": call("_start_regrow")
			return true
	return false

@export_group("Occupation")
@export_range(0.0, 1.0, 0.01) var occupation_chance := 0.0
@export var occupation_pool: Array[MonsterOccupationDefinition] = []

func _on_visibility_changed() -> void:
	super._on_visibility_changed();
	if can_interact() && is_visible_in_tree():
		Manager.instance.quests.quest_availability_changed.emit();

func has_visible_quest_activity() -> bool:
	return Manager.instance != null and Manager.instance.quests != null and Manager.instance.quests.has_quests_for_location(hex)

func on_interact() -> void:
	super.on_interact();
	if can_interact():
		DataManager.instance.get_scene_by_name("quest_creation_ui").queue(_on_create_quest_window_loaded);
		
func get_filtered_quest_types(active_state: int = state_machine.get_current_state_index()) -> Array[String]:
	var available_types := _get_configured_quest_types()
	var active_state_name := state_machine.get_current_state()
	if not quest_profiles.is_empty():
		return _filter_profile_states(available_types, active_state_name)
	if not bitmap or bitmap.get_size() == Vector2i.ZERO:
		return _filter_profile_states(available_types, active_state_name);
	
	var valid_types: Array[String] = []
	var bitmap_types := available_types
	for b in bitmap.get_size().x:
		if b >= bitmap_types.size():
			continue
		if bitmap.get_bit(b, active_state):
			valid_types.append(bitmap_types[b]);
	return _filter_profile_states(valid_types, active_state_name);

func get_profile(quest_type_key: String) -> QuestProfile:
	if quest_type_key == RECOVER_EQUIPMENT_QUEST_KEY and not lost_equipment.is_empty():
		return RECOVERY_PROFILE
	for profile in quest_profiles:
		if profile != null and profile.matches(quest_type_key):
			return profile
	return null

func get_supply_requirement(quest_type_key: String) -> QuestSupplyRequirement:
	for requirement in quest_supply_requirements:
		if requirement != null and requirement.matches(quest_type_key):
			return requirement
	return null

func get_required_supplies(quest_type_key: String) -> Dictionary[ItemInfo, int]:
	var profile := get_profile(quest_type_key)
	if profile != null:
		return profile.get_required_supplies()
	var requirement := get_supply_requirement(quest_type_key)
	if requirement != null:
		return requirement.supplies
	return {}

func has_required_supplies(quest_type_key: String, inventory: ContentGroup) -> bool:
	var profile := get_profile(quest_type_key)
	if profile != null:
		return profile.has_available_supplies(inventory)
	var requirement := get_supply_requirement(quest_type_key)
	return requirement == null or requirement.has_available_supplies(inventory)

func assign_required_supplies(quest: Quest, inventory: ContentGroup) -> bool:
	if quest == null:
		return false

	var profile := get_profile(quest.quest_key)
	if profile != null:
		return profile.assign_required_supplies(quest, inventory)
	var requirement := get_supply_requirement(quest.quest_key)
	return requirement == null or requirement.assign_to_quest(quest, inventory)

func quest_has_required_supplies(quest: Quest) -> bool:
	if quest == null:
		return false
	var profile := get_profile(quest.quest_key)
	if profile != null:
		return profile.quest_has_supplies(quest)
	var requirement := get_supply_requirement(quest.quest_key)
	return requirement == null or requirement.quest_has_supplies(quest)

func get_quest_duration(quest_type_key: String, fallback: float) -> float:
	var profile := get_profile(quest_type_key)
	if profile == null:
		return fallback
	return maxf(0.0, profile.duration_seconds)

func get_effective_quest_duration(quest: Quest, fallback: float) -> float:
	if quest == null:
		return fallback
	return get_quest_duration(quest.quest_key, fallback) * quest.get_duration_multiplier() * Manager.instance.regional.duration_multiplier(DiscoveryRandomizer.get_kind(self), get_quest_behaviour(quest.quest_key))

func get_quest_behaviour(quest_type_key: String, fallback: String = "") -> String:
	var profile := get_profile(quest_type_key)
	if profile == null:
		return fallback if fallback != "" else quest_type_key
	return profile.get_behaviour()

func roll_quest_outcome(quest_or_type: Variant, danger_multiplier: float = 1.0) -> QuestOutcome:
	var quest: Quest = null
	if quest_or_type is Quest:
		quest = quest_or_type as Quest
	var quest_type_key := quest.quest_key if quest != null else str(quest_or_type)
	var profile := get_profile(quest_type_key)
	if profile == null:
		return null

	var resolved_danger_multiplier := maxf(0.0, danger_multiplier)
	var resolved_success_multiplier := 1.0
	if quest != null:
		if quest.has_method("get_danger_weight_multiplier"):
			resolved_danger_multiplier *= maxf(0.0, float(quest.call("get_danger_weight_multiplier")))
		else:
			resolved_danger_multiplier *= maxf(0.0, float(quest.context.get("danger_weight_multiplier", 1.0)))
		if quest.has_method("get_success_weight_multiplier"):
			resolved_success_multiplier *= maxf(0.0, float(quest.call("get_success_weight_multiplier")))
	if has_occupation():
		resolved_danger_multiplier *= maxf(0.0, profile.occupation_danger_weight_multiplier)
		var occupation := get_occupation()
		if occupation != null:
			resolved_danger_multiplier *= maxf(0.0, occupation.danger_weight_multiplier)

	var regional := Manager.instance.regional
	var follows_route := quest != null and resolved_danger_multiplier > 0.0 and regional.route_available(profile)
	if follows_route: resolved_danger_multiplier *= profile.route_danger_multiplier
	var outcome_definition := profile.roll_outcome(resolved_danger_multiplier, resolved_success_multiplier)
	if outcome_definition == null:
		return null
	var resolved_outcome := outcome_definition.create_runtime_copy()
	if follows_route and profile.route_report != null:
		var crew := quest.get_crew_names()
		resolved_outcome.append_summary(profile.route_report.render(crew[0] if not crew.is_empty() else tr("PREVENTION_LOCAL_CREW"), {
			"crew": ", ".join(crew), "trailblazers": regional.route_crew(profile.follows_route),
		}))
	if quest != null:
		quest.outcome = resolved_outcome
	return resolved_outcome

func get_quest_profile_description(quest_type_key: String) -> String:
	var profile := get_profile(quest_type_key)
	if profile == null:
		return ""
	return profile.get_description()

func get_quest_profile_risk(quest_type_key: String) -> String:
	var profile := get_profile(quest_type_key)
	if profile == null:
		return ""
	if has_occupation() and is_occupation_revealed():
		return tr("QUEST_RISK_DANGEROUS")
	return profile.get_risk_label()

func get_quest_profile_expected_reward(quest_type_key: String) -> String:
	var profile := get_profile(quest_type_key)
	if profile == null:
		return ""
	return profile.get_expected_reward_label()

func get_quest_context_label(_quest_type_key: String) -> String:
	var lines: Array[String] = []
	if Manager.instance.regional != null:
		var definition := Manager.instance.regional.discoveries.get_definition(discovery_id)
		if definition != null and definition.initial_state == state_machine.get_current_state(): lines.append(definition.get_text())
	var threat := _get_threat_context(_quest_type_key)
	if not threat.is_empty(): lines.append(threat)
	var profile := get_profile(_quest_type_key)
	if profile != null and not profile.result_description_key.is_empty(): lines.append(tr(profile.result_description_key))
	if profile != null and profile.protection_uses > 0:
		lines.append(tr("PREVENTION_USES") % profile.protection_uses)
	if profile != null and not profile.route_hint_key.is_empty() and Manager.instance.regional.route_available(profile) and state_machine.get_current_state() != "SECURED":
		lines.append(tr(profile.route_hint_key).format({"trailblazers": Manager.instance.regional.route_crew(profile.follows_route)}))
	if profile != null and profile.guild_currency_reward > 0: lines.append(tr("COMMUNITY_COMMISSION_FEE") % profile.guild_currency_reward)
	return "\n".join(lines)

func _get_threat_context(_quest_type_key: String) -> String:
	if _quest_type_key == RECOVER_EQUIPMENT_QUEST_KEY and not lost_adventurer_names.is_empty():
		return tr("QUEST_RECOVERY_CONTEXT") % " / ".join(lost_adventurer_names)
	var spot := get_spot_progress()
	if occupation_pool.is_empty() and occupation_chance <= 0.0 and (spot == null or not spot.occupation_selection_resolved):
		return ""
	if spot == null or not spot.occupation_selection_resolved or not spot.is_occupation_revealed():
		return tr("QUEST_CONTEXT_THREAT_UNKNOWN")
	var occupation := spot.occupation
	if occupation == null:
		if spot.stage == SpotProgress.Stage.SECURED:
			return tr("QUEST_CONTEXT_SITE_SECURED")
		return tr("QUEST_CONTEXT_NO_MONSTER_OCCUPATION")
	return tr("EXPEDITION_THREAT_DETAIL") % [
		occupation.get_display_name(),
		occupation.danger_level,
		AdventurerRank.get_display_name(occupation.get_difficulty()),
	]

func get_quest_profile_reward_preview(quest_type_key: String) -> Array[RewardPreview]:
	if quest_type_key == RECOVER_EQUIPMENT_QUEST_KEY:
		var recovery_preview: Array[RewardPreview] = []
		for item: ItemInfo in lost_equipment.keys():
			recovery_preview.append(RewardPreview.new(item, lost_equipment[item], lost_equipment[item]))
		return recovery_preview
	var profile := get_profile(quest_type_key)
	if profile == null:
		return []
	var preview := profile.get_reward_preview()
	var bonus := Manager.instance.regional.reward_bonus(DiscoveryRandomizer.get_kind(self), quest_type_key)
	for item: ItemInfo in bonus:
		for entry: RewardPreview in preview:
			if entry.item == item:
				entry.minimum += bonus[item]
				entry.maximum += bonus[item]
	return preview

func get_quest_minimum_rank(quest_type_key: String) -> AdventurerRank.Rank:
	var profile := get_profile(quest_type_key)
	if profile == null:
		return AdventurerRank.Rank.F
	return profile.get_minimum_rank()

func get_quest_rank_experience_reward(quest_type_key: String, minimum_rank_override: int = -1) -> int:
	var profile := get_profile(quest_type_key)
	if profile == null:
		if minimum_rank_override < 0:
			return 1
		return int(AdventurerRank.clamp_rank(minimum_rank_override)) + 1
	return profile.get_rank_experience_reward(minimum_rank_override)

func get_spot_progress() -> SpotProgress:
	if hex == null or Manager.instance == null or Manager.instance.hub == null:
		return null
	return Manager.instance.hub.get_spot(hex)

func ensure_occupation_selected(rng: RandomNumberGenerator = null, notify_change: bool = true) -> MonsterOccupationDefinition:
	var spot := get_spot_progress()
	if spot == null:
		return null
	if spot.occupation_selection_resolved:
		return spot.occupation

	var resolved_chance := clampf(occupation_chance, 0.0, 1.0)
	var chance_roll := rng.randf() if rng != null else randf()
	if occupation_pool.is_empty() or resolved_chance <= 0.0 or chance_roll >= resolved_chance:
		spot.resolve_no_occupation()
		if notify_change:
			_notify_occupation_changed()
		return null

	var total_weight := 0.0
	for definition: MonsterOccupationDefinition in occupation_pool:
		if definition != null:
			total_weight += maxf(0.0, definition.spawn_weight)
	if total_weight <= 0.0:
		spot.resolve_no_occupation()
		if notify_change:
			_notify_occupation_changed()
		return null

	var selection_roll := (rng.randf() if rng != null else randf()) * total_weight
	var cumulative_weight := 0.0
	for definition: MonsterOccupationDefinition in occupation_pool:
		if definition == null or definition.spawn_weight <= 0.0:
			continue
		cumulative_weight += definition.spawn_weight
		if selection_roll <= cumulative_weight:
			spot.set_occupation(definition)
			if notify_change:
				_notify_occupation_changed()
			return definition

	var fallback := occupation_pool.filter(
		func(definition: MonsterOccupationDefinition) -> bool:
			return definition != null and definition.spawn_weight > 0.0
	).back() as MonsterOccupationDefinition
	spot.set_occupation(fallback)
	if notify_change:
		_notify_occupation_changed()
	return fallback

func set_occupation(definition: MonsterOccupationDefinition, revealed: bool = false) -> bool:
	var spot := get_spot_progress()
	if spot == null:
		return false
	spot.set_occupation(definition, revealed)
	_notify_occupation_changed()
	return true

func get_occupation() -> MonsterOccupationDefinition:
	var spot := get_spot_progress()
	return spot.occupation if spot != null else null

func has_occupation() -> bool:
	var spot := get_spot_progress()
	return spot != null and spot.has_occupation()

func is_occupation_revealed() -> bool:
	var spot := get_spot_progress()
	return spot != null and spot.is_occupation_revealed()

func reveal_occupation(rng: RandomNumberGenerator = null) -> MonsterOccupationDefinition:
	var spot := get_spot_progress()
	if spot == null:
		return null
	if not spot.occupation_selection_resolved:
		ensure_occupation_selected(rng, false)
	var revealed := spot.reveal_occupation()
	_notify_occupation_changed()
	return revealed

func clear_occupation(mark_secured: bool = true) -> MonsterOccupationDefinition:
	var spot := get_spot_progress()
	if spot == null:
		return null
	var cleared := spot.clear_occupation(mark_secured)
	_notify_occupation_changed()
	return cleared

func get_occupation_context_label() -> String:
	if not is_occupation_revealed():
		return ""
	var occupation := get_occupation()
	return occupation.get_display_name() if occupation != null else ""

func get_occupation_difficulty(include_hidden: bool = false) -> AdventurerRank.Rank:
	if not include_hidden and not is_occupation_revealed():
		return AdventurerRank.Rank.F
	var occupation := get_occupation()
	return occupation.get_difficulty() if occupation != null else AdventurerRank.Rank.F

func grant_player_inventory_rewards(rewards: Dictionary[ItemInfo, int], quest: Quest = null) -> void:
	if rewards.is_empty() or Manager.instance == null:
		return
	var combined := rewards.duplicate()
	if quest != null:
		var bonus := Manager.instance.regional.reward_bonus(DiscoveryRandomizer.get_kind(self), quest.quest_key)
		for item: ItemInfo in bonus: combined[item] = combined.get(item, 0) + bonus[item]
	var granted_rewards := quest.apply_loot_quantity_multiplier(combined) if quest != null else combined

	if Manager.instance.hub != null:
		var deposited := Manager.instance.hub.deposit_items(granted_rewards)
		if deposited.is_empty():
			return
		var title := tr("QUEST_REQUEST_REWARDS")
		if quest != null:
			quest.context["stockpile_reward_received"] = true
			title = tr("QUEST_NOTICE_ADDED_TO_STOCKPILE") % quest.get_display_name()
		if Manager.instance.toast != null:
			Manager.instance.toast.notify_rewards(title, deposited)
		return

	if Manager.instance.player_instance == null:
		return
	var inventory := Manager.instance.player_instance.inventory
	if inventory == null:
		return

	for item: ItemInfo in granted_rewards.keys():
		if item == null:
			continue
		var amount := maxi(0, granted_rewards[item])
		if amount <= 0:
			continue

		var remaining := inventory.add(item, amount)
		var added := amount - remaining
		if added > 0:
			_notify_item_reward(item, added)
		if remaining > 0:
			_notify_reward(tr("QUEST_REWARD_INVENTORY_FULL") % [remaining, item.get_display_name()], Color.RED)

func _get_configured_quest_types() -> Array[String]:
	if quest_profiles.is_empty():
		var legacy_types := quest_types.duplicate()
		if not lost_equipment.is_empty():
			legacy_types.append(RECOVER_EQUIPMENT_QUEST_KEY)
		return legacy_types

	var configured_types: Array[String] = []
	for profile in quest_profiles:
		if profile != null and profile.quest_key != "":
			configured_types.append(profile.quest_key)
	if not lost_equipment.is_empty():
		configured_types.append(RECOVER_EQUIPMENT_QUEST_KEY)
	return configured_types

func leave_lost_equipment(items: Array[EquipmentInfo], adventurer_name: String) -> void:
	for item in items:
		if item != null:
			lost_equipment[item] = int(lost_equipment.get(item, 0)) + 1
	if not adventurer_name.is_empty() and not lost_adventurer_names.has(adventurer_name):
		lost_adventurer_names.append(adventurer_name)
	if Manager.instance != null and Manager.instance.quests != null:
		Manager.instance.quests.quest_availability_changed.emit()
	_on_lost_equipment_changed()
	_notify_reward(tr("QUEST_EQUIPMENT_LEFT_BEHIND") % adventurer_name, Color.ORANGE)

func execute_recovery_quest(q: Quest) -> void:
	if not await q.wait_for_work(get_effective_quest_duration(q, 6.0), get_tree()):
		return
	var resolved_outcome := roll_quest_outcome(q)
	if resolved_outcome == null:
		resolved_outcome = QuestOutcome.new()
		resolved_outcome.message_key = "QUEST_OUTCOME_RECOVER_EQUIPMENT_SAFE"
		q.outcome = resolved_outcome
	q.return_from_quest()

func complete_recovery_quest(q: Quest) -> void:
	if lost_equipment.is_empty():
		return
	grant_player_inventory_rewards(lost_equipment, q)
	lost_equipment.clear()
	lost_adventurer_names.clear()
	_on_lost_equipment_changed()
	if Manager.instance != null and Manager.instance.quests != null:
		Manager.instance.quests.quest_availability_changed.emit()

func _on_lost_equipment_changed() -> void:
	pass

func _filter_profile_states(types: Array[String], active_state_name: String) -> Array[String]:
	if quest_profiles.is_empty():
		return types

	var filtered: Array[String] = []
	var active_occupation := has_occupation()
	var revealed_occupation := is_occupation_revealed()
	for quest_type in types:
		var profile := get_profile(quest_type)
		if profile == null or (
			profile.is_available_for_state(active_state_name)
			and profile.is_available_for_occupation(active_occupation, revealed_occupation)
			and profile.is_available_for_story()
		):
			filtered.append(quest_type)
	return filtered

func _notify_occupation_changed() -> void:
	if Manager.instance == null:
		return
	if Manager.instance.hub != null:
		Manager.instance.hub.changed.emit()
	if Manager.instance.quests != null:
		Manager.instance.quests.quest_availability_changed.emit()

func _notify_reward(message: String, color: Color = Color.WHITE) -> void:
	if Manager.instance != null and Manager.instance.toast != null:
		Manager.instance.toast.notify(message, color)

func _notify_item_reward(item: ItemInfo, amount: int, color: Color = Color.WHITE) -> void:
	if Manager.instance != null and Manager.instance.toast != null:
		Manager.instance.toast.notify_item_reward(item, amount, color)
	
func _on_create_quest_window_loaded(window_info: SceneInfo) -> void:
	window_instance = SceneManager.add(window_info, false);
	var quest_creation: QuestCreationUI = (window_instance.node as DraggableControl).content as QuestCreationUI;
	quest_creation.force_data(self)
	window_instance.on_enter.emit();
