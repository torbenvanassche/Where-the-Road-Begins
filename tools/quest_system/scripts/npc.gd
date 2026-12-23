class_name NPC extends CharacterBody3D

class QuestDecision extends RefCounted:
	var reason_key := ""
	var minimum_pay := -1
	var score := 0.0

	func accepts() -> bool:
		return reason_key.is_empty()

const SLOPE_SURFACE_COLLISION_MASK := 1 << 3
const NAMEPLATE_RADIUS := 1.25
const NAMEPLATE_MAX_HOVER_DISTANCE := 12.0

@export var material: Material
@export var move_speed := 5.0
@export_range(0.1, 5.0, 0.05) var arrival_walk_speed := 1.25
@export var arrive_distance := 0.1
@export var stuck_repath_seconds := 1.5
@export var stuck_distance_epsilon := 0.05

@export_group("Recovery")
@export var recovery_rules: AdventurerRecoveryRules

@export_group("Rank")
@export var rank: AdventurerRank.Rank = AdventurerRank.Rank.F
@export var rank_experience: int = 0

@export_group("Scouting")
@export_range(0, 8, 1) var scouting_exploration_radius := 2
var _last_survey_hex: Vector3i
var _last_survey_radius := -1

@export_group("Equipment")
@export var equipment: NpcEquipmentSlots

@onready var interaction_trigger: Area3D = get_node_or_null("InteractionTrigger") as Area3D
var _nameplate: PanelContainer
var _nameplate_label: Label
var _nameplate_role: Label
var _nameplate_profile: NpcInfo
var _nameplate_area: Area3D
var _player_nearby := false

enum NPCState { IDLE, READY_TO_MOVE, MOVING_TO_QUEST, AT_QUEST, RETURNING, DONE, RESTING, RETURNING_HOME }
enum QuestFate { UNHARMED, INJURED, DEAD }

var current_path: Array[HexBase] = []
var current_target_index := 0
var state_machine: StateMachine
var current_quest: Quest
var npc_info: NpcInfo
var recruited_display_name := ""
var career_id := ""
var recruited_traits: Array[AdventurerTraitDefinition] = []
var has_recruited_traits := false
var home_position := Vector3.ZERO
var operation_home_anchor: Node3D
var recovery_anchor: Node3D
var earned_currency: int = 0
var rest_remaining_seconds := 0.0
var rest_duration_seconds := 0.0
var last_completed_quest_key := ""
var recovering_from_injury := false
var active_injuries: Array[AdventurerInjury] = []
var career_age_seconds := 0.0
var retirement_pending := false
var _last_rest_display_second := -1
var _last_rest_rate := 1.0
var _last_progress_position := Vector3.ZERO
var _stuck_time := 0.0
var arrival_walking := false
var village_activity: VillageActivity:
	set(value):
		if village_activity != null and value == null: rotation.y = 0.0
		village_activity = value
var _wait_for_player := true
var arrival_route_blocked := false
var _arrival_destination := Vector3.INF
const GATE_CLEARANCE := 0.42
const GATE_ALIGNMENT_TOLERANCE := 0.04
const GATE_OPEN_APPROACH_DISTANCE := 0.7
const ARRIVAL_FOLLOW_RANGE_SQUARED := 25.0
enum GateCrossing { APPROACH, CROSS, DONE }
var _arrival_gate_index := -1
var _arrival_gate_crossing := GateCrossing.APPROACH

signal arrived()
signal movement_failed(npc: NPC)
signal rank_progress_changed()
signal activity_changed(npc: NPC)
signal rest_progress_changed(npc: NPC)
signal died(npc: NPC)
signal injuries_changed(npc: NPC)
signal retired(npc: NPC)

func _ready() -> void:
	$mesh/RootNode/unit.material_override = material
	if interaction_trigger != null and not interaction_trigger.area_entered.is_connected(_on_interaction_trigger_area_entered):
		interaction_trigger.area_entered.connect(_on_interaction_trigger_area_entered)
	if npc_info == null:
		npc_info = DataManager.instance.npcs.pick_random()
	if npc_info != null:
		rank = npc_info.starting_rank
	_initialize_equipment()
	_setup_nameplate()
	_rank_up_from_experience()
	home_position = global_position
	visible = false

	var states: Array[String] = []
	for s in NPCState.keys():
		states.append(get_state_as_string(NPCState[s]))
	state_machine = StateMachine.new(states)
	add_child(state_machine)

	state_machine.bind_update(get_state_as_string(NPCState.MOVING_TO_QUEST), _update_moving_to_quest)
	state_machine.bind_update(get_state_as_string(NPCState.RETURNING), _update_returning)
	state_machine.bind_update(get_state_as_string(NPCState.RESTING), _update_resting)
	state_machine.bind_update(get_state_as_string(NPCState.RETURNING_HOME), _update_returning_home)
	state_machine.state_entered.connect(_on_state_entered)
	set_state(NPCState.IDLE)

func _setup_nameplate() -> void:
	_nameplate = PanelContainer.new()
	_nameplate.name = "Nameplate"
	_nameplate.visible = false
	_nameplate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_nameplate.z_index = 50
	var card_style := StyleBoxFlat.new()
	card_style.bg_color = Color(0.055, 0.068, 0.063, 0.98)
	card_style.set_border_width_all(2)
	card_style.set_corner_radius_all(3)
	card_style.content_margin_left = 10.0
	card_style.content_margin_right = 10.0
	card_style.content_margin_top = 5.0
	card_style.content_margin_bottom = 5.0
	card_style.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	card_style.shadow_size = 4
	card_style.shadow_offset = Vector2(0.0, 2.0)
	_nameplate.add_theme_stylebox_override("panel", card_style)
	_nameplate_label = Label.new()
	_nameplate_label.text = get_display_name()
	_nameplate_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_nameplate_label.add_theme_font_override("font", ThemeDB.get_project_theme().default_font)
	_nameplate_label.add_theme_font_size_override("font_size", 16)
	_nameplate_label.add_theme_color_override("font_color", Color(0.95, 0.91, 0.78))
	_nameplate_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.8))
	_nameplate_label.add_theme_constant_override("shadow_offset_x", 1)
	_nameplate_label.add_theme_constant_override("shadow_offset_y", 1)
	var labels := VBoxContainer.new()
	labels.mouse_filter = Control.MOUSE_FILTER_IGNORE
	labels.add_theme_constant_override("separation", 1)
	labels.add_child(_nameplate_label)
	_nameplate_role = Label.new()
	_nameplate_role.theme_type_variation = &"MutedSmallLabel"
	_nameplate_role.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	labels.add_child(_nameplate_role)
	_nameplate.add_child(labels)
	_refresh_nameplate_role()
	var ui_layer: CanvasLayer = null
	if Manager.instance != null:
		ui_layer = Manager.instance.get_parent().get_node_or_null("game_ui") as CanvasLayer
	if ui_layer != null:
		ui_layer.add_child(_nameplate)
	else:
		add_child(_nameplate)

	_nameplate_area = Area3D.new()
	_nameplate_area.name = "NameplateProximity"
	_nameplate_area.collision_layer = 0
	_nameplate_area.collision_mask = 1 # Player body/Interactor only; does not participate in gameplay triggers.
	_nameplate_area.monitoring = true
	_nameplate_area.monitorable = false
	add_child(_nameplate_area)
	var shape_node := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = NAMEPLATE_RADIUS
	shape_node.shape = sphere
	_nameplate_area.add_child(shape_node)
	_nameplate_area.area_entered.connect(_on_nameplate_area_entered)
	_nameplate_area.area_exited.connect(_on_nameplate_area_exited)

func _refresh_nameplate_role() -> void:
	_nameplate_profile = npc_info
	var color := get_role_color()
	_nameplate_role.text = get_role_label()
	_nameplate_role.add_theme_color_override("font_color", color)
	var style := _nameplate.get_theme_stylebox("panel") as StyleBoxFlat
	style.border_color = color.darkened(0.2)

func _on_nameplate_area_entered(area: Area3D) -> void:
	if area.get_parent() is PlayerController:
		_player_nearby = true

func _on_nameplate_area_exited(area: Area3D) -> void:
	if area.get_parent() is PlayerController:
		_player_nearby = false

func _exit_tree() -> void:
	if is_instance_valid(_nameplate):
		_nameplate.queue_free()

func _process(_delta: float) -> void:
	if _nameplate == null:
		return
	if not visible:
		_nameplate.hide()
		return
	var display_name := get_display_name()
	if _nameplate_label.text != display_name:
		_nameplate_label.text = display_name
	var should_show := _player_nearby or _is_hovered_by_mouse()
	var camera_controller := Manager.instance.spring_arm_camera if Manager.instance != null else null
	var camera := camera_controller.camera if camera_controller != null else null
	if not should_show or camera == null:
		_nameplate.hide()
		return
	var anchor_3d := global_position + Vector3.UP * 0.58
	if camera.is_position_behind(anchor_3d):
		_nameplate.hide()
		return
	var anchor := camera.unproject_position(anchor_3d)
	if not get_viewport().get_visible_rect().has_point(anchor):
		_nameplate.hide()
		return
	if _nameplate_profile != npc_info:
		_refresh_nameplate_role()
	_nameplate.show()
	_nameplate.size = _nameplate.get_combined_minimum_size()
	_nameplate.position = (anchor - Vector2(_nameplate.size.x * 0.5, _nameplate.size.y + 4.0)).round()

func _is_hovered_by_mouse() -> bool:
	if Manager.instance == null or Manager.instance.spring_arm_camera == null:
		return false
	var camera := Manager.instance.spring_arm_camera.camera as Camera3D
	if camera == null:
		return false
	var mouse := get_viewport().get_mouse_position()
	var origin := camera.project_ray_origin(mouse)
	var direction := camera.project_ray_normal(mouse)
	var to_npc := global_position + Vector3.UP * 0.25 - origin
	var along := to_npc.dot(direction)
	if along < 0.0 or along > NAMEPLATE_MAX_HOVER_DISTANCE:
		return false
	return (origin + direction * along).distance_squared_to(global_position + Vector3.UP * 0.25) <= NAMEPLATE_RADIUS * NAMEPLATE_RADIUS

func _on_state_entered(state: String) -> void:
	if arrival_walking and state != get_state_as_string(NPCState.IDLE):
		arrival_walking = false
		village_activity = null
		current_path.clear()
	_set_world_presence(state in [
		get_state_as_string(NPCState.MOVING_TO_QUEST),
		get_state_as_string(NPCState.AT_QUEST),
		get_state_as_string(NPCState.RETURNING),
		get_state_as_string(NPCState.RETURNING_HOME),
	])
	if state == get_state_as_string(NPCState.MOVING_TO_QUEST):
		_begin_move_to_quest()
	elif state == get_state_as_string(NPCState.AT_QUEST):
		arrived.emit()
	elif state == get_state_as_string(NPCState.RETURNING):
		_begin_return_to_recovery()
	elif state == get_state_as_string(NPCState.DONE):
		_complete_quest()
	elif state == get_state_as_string(NPCState.RESTING):
		_begin_resting()
	elif state == get_state_as_string(NPCState.RETURNING_HOME):
		_begin_return_to_operation_home()
	activity_changed.emit(self)

func get_state_as_string(state: NPCState) -> String:
	return NPCState.keys()[state].to_lower()

func is_state(state: NPCState) -> bool:
	return state_machine != null and get_state_as_string(state) == state_machine.get_current_state()

func set_state(state: NPCState) -> void:
	if state_machine == null:
		return
	state_machine.set_state(get_state_as_string(state))

func _set_world_presence(is_present: bool) -> void:
	visible = is_present
	if interaction_trigger != null:
		interaction_trigger.monitoring = is_present
		interaction_trigger.monitorable = is_present

func set_operation_home(anchor: Node3D) -> void:
	operation_home_anchor = anchor
	if operation_home_anchor != null and is_instance_valid(operation_home_anchor):
		home_position = operation_home_anchor.global_position

func get_operation_home_position() -> Vector3:
	if operation_home_anchor != null and is_instance_valid(operation_home_anchor):
		return operation_home_anchor.global_position
	return home_position

func set_recovery_anchor(anchor: Node3D) -> void:
	recovery_anchor = anchor

func get_recovery_position() -> Vector3:
	if recovery_anchor != null and is_instance_valid(recovery_anchor):
		return recovery_anchor.global_position
	if Manager.instance != null and Manager.instance.active_settlement != null:
		var tavern_service := Manager.instance.active_settlement.get_service(&"Tavern")
		if tavern_service != null and tavern_service.has_method("get_recreation_anchor"):
			var resolved_anchor := tavern_service.call("get_recreation_anchor") as Node3D
			if resolved_anchor != null and is_instance_valid(resolved_anchor):
				recovery_anchor = resolved_anchor
				return recovery_anchor.global_position
	return get_operation_home_position()

func _on_interaction_trigger_area_entered(other: Area3D) -> void:
	if current_quest == null or not (is_state(NPCState.MOVING_TO_QUEST) or is_state(NPCState.RETURNING)):
		return

	var target: Interaction = null
	if other.has_meta("target"):
		target = other.get_meta("target") as Interaction
	if target == null or not target.can_be_triggered_by_npc:
		return

	target.on_npc_triggered(self)

func assign_quest(q: Quest) -> void:
	if operation_home_anchor == null or not is_instance_valid(operation_home_anchor):
		home_position = global_position
	else:
		home_position = operation_home_anchor.global_position
	current_quest = q
	_last_survey_radius = -1
	rest_remaining_seconds = 0.0
	rest_duration_seconds = 0.0
	recovering_from_injury = false
	set_state(NPCState.READY_TO_MOVE)

func cancel_assigned_quest(quest: Quest) -> void:
	if current_quest != quest:
		return
	current_quest = null
	current_path.clear()
	velocity = Vector3.ZERO
	home_position = get_operation_home_position()
	global_position = home_position
	set_state(NPCState.IDLE)

func get_rank() -> AdventurerRank.Rank:
	return rank

func configure_recruited_identity(
	display_name: String,
	starting_rank: AdventurerRank.Rank,
	traits: Array[AdventurerTraitDefinition]
) -> void:
	recruited_display_name = display_name
	recruited_traits = traits.duplicate()
	has_recruited_traits = true
	set_rank(starting_rank)

func get_display_name() -> String:
	if not recruited_display_name.is_empty():
		return recruited_display_name
	if npc_info == null:
		return tr("SCENE_ADVENTURER_NAME")
	var profile_name := npc_info.get_display_name()
	return tr("SCENE_ADVENTURER_NAME") if profile_name == npc_info.id.capitalize() else profile_name

func get_rank_label() -> String:
	return AdventurerRank.get_display_name(rank)

func set_rank(value: AdventurerRank.Rank) -> void:
	var new_rank := AdventurerRank.clamp_rank(value)
	if rank == new_rank:
		return
	rank = new_rank
	rank_progress_changed.emit()

func promote_rank() -> void:
	set_rank(AdventurerRank.get_next(rank))

func is_rank_at_least(minimum: AdventurerRank.Rank) -> bool:
	return AdventurerRank.is_at_least(rank, minimum)

func get_effective_move_speed() -> float:
	if npc_info == null:
		return move_speed
	return npc_info.get_move_speed(move_speed, rank)

func get_equipped_items() -> Array[EquipmentInfo]:
	if equipment == null:
		return []
	return equipment.get_equipped_items()

func get_equipment_unlock_rank(slot: EquipmentInfo.Slot) -> AdventurerRank.Rank:
	if slot == EquipmentInfo.Slot.ARMOR or slot == _get_signature_equipment_slot():
		return AdventurerRank.Rank.F
	if slot == EquipmentInfo.Slot.ACCESSORY:
		return AdventurerRank.Rank.D
	return AdventurerRank.Rank.B

func is_equipment_slot_unlocked(slot: EquipmentInfo.Slot) -> bool:
	return AdventurerRank.is_at_least(rank, get_equipment_unlock_rank(slot))

func _get_signature_equipment_slot() -> EquipmentInfo.Slot:
	var roles := get_operation_roles()
	if roles.has("hunter") or (roles.has("security") and not roles.has("delver")):
		return EquipmentInfo.Slot.WEAPON
	return EquipmentInfo.Slot.TOOL

func get_equipment_success_multiplier(quest: Quest) -> float:
	return AdventurerModifiers.get_equipment_success_multiplier(self, quest)

func get_equipment_danger_multiplier(quest: Quest) -> float:
	return AdventurerModifiers.get_equipment_danger_multiplier(self, quest)

func get_equipment_duration_multiplier(quest: Quest) -> float:
	return AdventurerModifiers.get_equipment_duration_multiplier(self, quest)

func get_equipment_loot_multiplier(quest: Quest) -> float:
	return AdventurerModifiers.get_equipment_loot_multiplier(self, quest)

func roll_quest_fate(quest: Quest) -> QuestFate:
	if quest == null or quest.outcome == null or not quest.outcome.is_dangerous:
		return QuestFate.UNHARMED
	var rules := recovery_rules if recovery_rules != null else AdventurerRecoveryRules.new()
	var rank_surplus := maxi(0, int(rank) - int(quest.get_minimum_rank()))
	var experience_safety_multiplier := pow(0.9, rank_surplus)
	var equipment_death_multiplier := equipment.get_death_chance_multiplier() if equipment != null else 1.0
	for injury in active_injuries:
		equipment_death_multiplier *= injury.death_chance_multiplier
	var death_chance := clampf(rules.get_death_chance() * equipment_death_multiplier * experience_safety_multiplier, 0.0, 1.0)
	if randf() < death_chance:
		return QuestFate.DEAD
	var equipment_injury_multiplier := equipment.get_injury_chance_multiplier() if equipment != null else 1.0
	for injury in active_injuries:
		equipment_injury_multiplier *= injury.injury_chance_multiplier
	var injury_chance := clampf(rules.get_injury_chance() * equipment_injury_multiplier * experience_safety_multiplier, 0.0, 1.0)
	if randf() < injury_chance:
		add_injury(rules.roll_injury(active_injuries))
		return QuestFate.INJURED
	return QuestFate.UNHARMED

func add_injury(injury: AdventurerInjury) -> bool:
	if injury == null or has_injury(injury.id):
		return false
	active_injuries.append(injury)
	injuries_changed.emit(self)
	activity_changed.emit(self)
	return true

func has_injury(injury_id: StringName) -> bool:
	return active_injuries.any(func(injury: AdventurerInjury) -> bool: return injury != null and injury.id == injury_id)

func treat_injury(injury: AdventurerInjury) -> bool:
	if injury == null or not active_injuries.has(injury):
		return false
	active_injuries.erase(injury)
	injuries_changed.emit(self)
	activity_changed.emit(self)
	return true

func get_injuries_label() -> String:
	if active_injuries.is_empty():
		return tr("NPC_INJURIES_NONE")
	var names: Array[String] = []
	for injury in active_injuries:
		if injury != null:
			names.append(injury.get_display_name())
	return ", ".join(names)

func get_injury_severity() -> int:
	var total := 0
	for injury in active_injuries:
		if injury != null:
			total += injury.severity
	return total

func is_severely_injured() -> bool:
	var rules := recovery_rules if recovery_rules != null else AdventurerRecoveryRules.new()
	return active_injuries.size() >= rules.maximum_persistent_injuries or get_injury_severity() >= rules.forced_retirement_severity

func get_profession_label() -> String:
	if npc_info == null:
		return tr("NPC_PROFESSION_GENERALIST")
	return npc_info.get_profession_display_name()

func get_role_label() -> String:
	if npc_info == null:
		return tr("NPC_ROLE_ADVENTURER")
	return npc_info.get_role_display_name()

func get_role_color() -> Color:
	return npc_info.get_role_color() if npc_info != null else NpcInfo.DEFAULT_ROLE_COLOR

func get_operation_roles() -> Array[String]:
	if npc_info == null:
		return ["adventurer"]
	return npc_info.get_operation_roles()

func can_perform_role(required_role: String) -> bool:
	if npc_info != null:
		return npc_info.can_perform_role(required_role)
	return required_role.is_empty() or required_role == "adventurer"

func get_traits_label() -> String:
	var traits := get_traits()
	if traits.is_empty():
		return tr("NPC_TRAITS_NONE")
	var trait_labels: Array[String] = []
	for trait_definition: AdventurerTraitDefinition in traits:
		if trait_definition != null:
			trait_labels.append(trait_definition.get_display_name())
	return ", ".join(trait_labels)

func get_traits() -> Array[AdventurerTraitDefinition]:
	if has_recruited_traits:
		return recruited_traits
	return npc_info.traits if npc_info != null else []

func assess_quest_offer(quest: Quest, required_role := "", offered_pay := -1, supporting: NPC = null) -> QuestDecision:
	if required_role.is_empty() and Manager.instance != null and Manager.instance.hub != null:
		required_role = Manager.instance.hub.get_required_role_for_quest(quest)
	var decision := QuestDecision.new()
	if quest != null and _authored_draft(quest):
		decision.reason_key = "STORY_DRAFT_MENTOR"
		return decision
	decision.reason_key = _get_quest_eligibility_issue(quest, required_role)
	if not decision.reason_key.is_empty():
		return decision
	var scoring_profile := npc_info if npc_info != null else NpcInfo.new()
	var traits := get_traits()
	var terms := scoring_profile.get_quest_terms(quest, rank, _get_distance_to_quest(quest), traits)
	decision.minimum_pay = terms.minimum_pay
	var total_pay := offered_pay if offered_pay >= 0 else quest.get_offered_currency_reward()
	var member_pay := quest.get_guaranteed_member_pay(total_pay)
	decision.score = terms.score_at(member_pay)
	if decision.minimum_pay < 0:
		decision.reason_key = "OFFER_UNINTERESTED"
	elif member_pay < decision.minimum_pay:
		decision.reason_key = "OFFER_WAGE"
	else:
		var prepared := quest.context.get("preparation") != null or not quest.get_selected_support_ids().is_empty()
		var challenging := quest.get_effective_risk_key() in ["QUEST_RISK_UNCERTAIN", "QUEST_RISK_DANGEROUS"]
		for entry: AdventurerTraitDefinition in traits:
			if entry == null: continue
			if prepared: decision.score += entry.prepared_job_bonus
			if challenging: decision.score += entry.challenging_job_bonus
			if quest.context.has(Quest.VILLAGE_REQUEST): decision.score += entry.village_request_bonus
			if supporting != null and supporting.rank <= entry.novice_max_rank:
				decision.score += entry.novice_support_bonus
	return decision

func _authored_draft(quest: Quest) -> bool:
	var author_id := str(quest.context.get(Quest.DRAFT_AUTHOR_ID, ""))
	if not author_id.is_empty(): return career_id == author_id
	return quest.context.has(Quest.DRAFT_AUTHOR) and str(quest.context[Quest.DRAFT_AUTHOR]) == get_display_name()

func _get_quest_eligibility_issue(quest: Quest, required_role: String) -> String:
	if quest == null or not quest.is_state(Quest.QuestState.WAITING) or not quest.party.is_empty():
		return "OFFER_UNINTERESTED"
	if not can_perform_role(required_role):
		return "OFFER_WRONG_ROLE"
	if not is_rank_at_least(quest.get_minimum_rank()):
		return "OFFER_RANK"
	if current_quest != null:
		return "OFFER_ASSIGNED"
	if not is_available_for_quest():
		return "OFFER_RECOVERING"
	if Manager.instance != null and Manager.instance.hub != null:
		var objective := quest.get_objective()
		if objective != null:
			if quest.context.get("supplies_reserved", false):
				if not objective.quest_has_required_supplies(quest):
					return "QUEST_POST_MISSING_SUPPLIES"
			elif not objective.has_required_supplies(quest.quest_key, Manager.instance.hub.stockpile):
				return "QUEST_POST_MISSING_SUPPLIES"
	return ""

func wants_quest(quest: Quest) -> bool:
	return assess_quest_offer(quest).accepts()

func add_rank_experience(amount: int) -> void:
	if amount <= 0:
		return
	rank_experience += amount
	if _rank_up_from_experience():
		return
	rank_progress_changed.emit()

func complete_assigned_quest(quest: Quest, rank_experience_reward: int, payment: int = 0, injured: bool = false) -> void:
	if current_quest != quest:
		return
	var previous_rank := rank
	add_rank_experience(rank_experience_reward)
	if quest.uses_guild_roster() and not SaveGames.is_loading:
		if rank > previous_rank:
			Manager.instance.campaign.record_opening_promotion(get_display_name())
		Manager.instance.continuing.chronicle.record_commission(self, quest, rank > previous_rank, injured)
	earned_currency += maxi(0, payment)
	last_completed_quest_key = quest.quest_key if quest != null else ""
	_start_recovery_after_quest(quest, injured)
	current_quest = null
	current_path.clear()
	if rest_remaining_seconds > 0.0:
		set_state(NPCState.RESTING)
	else:
		set_state(NPCState.RETURNING_HOME)

func is_available_for_quest() -> bool:
	return current_quest == null and state_machine != null and is_state(NPCState.IDLE) and rest_remaining_seconds <= 0.0 and not is_severely_injured()

func start_arrival_walk(start: Vector3, wait_for_player := true, activity: VillageActivity = null) -> void:
	global_position = start
	village_activity = activity
	_wait_for_player = wait_for_player
	arrival_walking = true
	arrival_route_blocked = false
	_arrival_destination = Vector3.INF
	_set_world_presence(true)

func walk_arrival_path(path: Array[HexBase], final_position := Vector3.INF) -> void:
	if not arrival_walking: return
	current_path = path
	_arrival_gate_index = -1
	_arrival_destination = final_position
	current_target_index = 0 if path.size() == 1 and final_position.is_finite() else 1
	_reset_stuck_tracking()

func end_arrival_walk() -> void:
	if not arrival_walking: return
	arrival_walking = false
	village_activity = null
	current_path.clear()
	velocity = Vector3.ZERO
	global_position = get_operation_home_position()
	_set_world_presence(false)

func get_activity_state_key() -> String:
	if state_machine == null:
		return get_state_as_string(NPCState.IDLE)
	return state_machine.get_current_state()

func get_activity_status_label() -> String:
	if is_state(NPCState.RESTING):
		var rate := _get_town_rest_rate()
		var key := "NPC_STATUS_RECOVERING_INJURY" if recovering_from_injury else "NPC_STATUS_RESTING"
		if rate > 1.0:
			key = "NPC_STATUS_NIGHT_RECOVERY" if recovering_from_injury else "NPC_STATUS_NIGHT_REST"
		return tr(key) % _get_rest_display_seconds(rate)
	if not is_state(NPCState.IDLE):
		var status_key := "NPC_STATUS_%s" % get_activity_state_key().to_upper()
		var translated := tr(status_key)
		return translated if translated != status_key else get_activity_state_key().capitalize().replace("_", " ")
	if is_severely_injured():
		return tr("NPC_STATUS_TOO_INJURED")
	if village_activity != null and not village_activity.status_key.is_empty():
		return tr("VILLAGE_ACTIVITY_AVAILABLE") % tr(village_activity.status_key)
	return tr("NPC_STATUS_AVAILABLE")

func get_rest_progress_ratio() -> float:
	if rest_duration_seconds <= 0.0:
		return 0.0
	return clampf(1.0 - rest_remaining_seconds / rest_duration_seconds, 0.0, 1.0)

func get_rank_progress_label() -> String:
	if int(rank) >= int(AdventurerRank.get_max_rank()):
		return tr("ADVENTURER_RANK_PROGRESS_MAX") % [get_rank_label()]
	return tr("ADVENTURER_RANK_PROGRESS") % [
		get_rank_label(),
		rank_experience,
		_get_rank_threshold(AdventurerRank.get_next(rank)),
	]

func _begin_move_to_quest() -> void:
	var active_scene := SceneManager.get_active_scene()
	var grid: HexGrid = null
	if active_scene != null:
		grid = active_scene.node as HexGrid
	var start_hex := grid.get_hex_at_world_position(global_position) if grid != null else null
	current_path = _get_path_to_quest(grid, start_hex)
	current_target_index = 1
	_reset_stuck_tracking()
	if current_path.is_empty():
		_fail_current_movement()

func _begin_return_to_recovery() -> void:
	var active_scene := SceneManager.get_active_scene()
	var grid: HexGrid = null
	if active_scene != null:
		grid = active_scene.node as HexGrid
	var start_hex := grid.get_hex_at_world_position(global_position) if grid != null else null
	var recovery_position := get_recovery_position()
	var recovery_hex := grid.get_hex_at_world_position(recovery_position) if grid != null else null
	current_path = _get_path_to_home(grid, start_hex, recovery_hex)
	current_target_index = 1
	_reset_stuck_tracking()
	if current_path.is_empty():
		_finish_return_at_recovery()

func _begin_return_to_operation_home() -> void:
	var grid := _get_active_grid()
	var start_hex := grid.get_hex_at_world_position(global_position) if grid != null else null
	home_position = get_operation_home_position()
	var home_hex := grid.get_hex_at_world_position(home_position) if grid != null else null
	current_path = _get_path_to_home(grid, start_hex, home_hex)
	current_target_index = 1
	_reset_stuck_tracking()
	if current_path.is_empty():
		_finish_return_at_operation_home()

func _complete_quest() -> void:
	current_path.clear()
	arrived.emit()

func _begin_resting() -> void:
	velocity = Vector3.ZERO
	current_path.clear()
	global_position = get_recovery_position()
	_last_rest_rate = _get_town_rest_rate()
	_last_rest_display_second = _get_rest_display_seconds(_last_rest_rate)

func _update_resting() -> void:
	if rest_remaining_seconds <= 0.0:
		set_state(NPCState.RETURNING_HOME)
		return
	var rate := _get_town_rest_rate()
	rest_remaining_seconds = maxf(0.0, rest_remaining_seconds - get_physics_process_delta_time() * rate)
	var rest_display_second := _get_rest_display_seconds(rate)
	if rest_display_second != _last_rest_display_second or rate != _last_rest_rate:
		_last_rest_display_second = rest_display_second
		_last_rest_rate = rate
		rest_progress_changed.emit(self)
	if rest_remaining_seconds <= 0.0:
		recovering_from_injury = false
		set_state(NPCState.RETURNING_HOME)

func _get_town_rest_rate() -> float:
	# Guild members rest at the tavern or at their faction home in town.
	if not is_instance_valid(recovery_anchor) and not is_instance_valid(operation_home_anchor):
		return 1.0
	if Manager.instance == null or not Manager.instance.time_of_day.is_night():
		return 1.0
	return recovery_rules.night_rest_speed_multiplier if recovery_rules != null else AdventurerRecoveryRules.DEFAULT_NIGHT_REST_SPEED

func _get_rest_display_seconds(rate: float) -> int:
	if rate <= 1.0:
		return ceili(rest_remaining_seconds)
	var night_seconds := minf(rest_remaining_seconds / rate, Manager.instance.time_of_day.get_seconds_until_dawn())
	return ceili(rest_remaining_seconds - night_seconds * (rate - 1.0))

func _start_recovery_after_quest(quest: Quest, injured: bool = false) -> void:
	var rules := recovery_rules
	if rules == null:
		rules = AdventurerRecoveryRules.new()
	recovering_from_injury = injured
	var ration_used := false
	if recovering_from_injury and Manager.instance != null and Manager.instance.hub != null:
		var recovery_cost := rules.get_injury_recovery_cost()
		if not recovery_cost.is_empty():
			ration_used = Manager.instance.hub.withdraw_items(recovery_cost)
	rest_duration_seconds = rules.calculate_rest_seconds(quest, ration_used)
	if Manager.instance != null and Manager.instance.hub != null:
		var faction := Manager.instance.hub.get_faction_for_npc(self)
		if faction != null:
			rest_duration_seconds = faction.get_recovery_duration(rest_duration_seconds)
	rest_duration_seconds *= quest.get_recovery_preparation_multiplier()
	rest_remaining_seconds = rest_duration_seconds
	if recovering_from_injury:
		_notify_injury_recovery(ration_used)

func die_after_quest(quest: Quest) -> void:
	if current_quest != quest:
		return
	current_quest = null
	current_path.clear()
	velocity = Vector3.ZERO
	_leave_equipment_at_objective(quest)
	if quest.uses_guild_roster() and not SaveGames.is_loading:
		Manager.instance.continuing.chronicle.record(self, "fallen", quest.get_display_name())
	died.emit(self)
	queue_free()

func can_retire() -> bool:
	return current_quest == null and state_machine != null and (is_state(NPCState.IDLE) or is_state(NPCState.RESTING))

func retire(automatic: bool = false) -> bool:
	if not can_retire():
		retirement_pending = automatic
		return false
	_return_equipment_to_stockpile()
	if is_instance_valid(Manager.instance) and Manager.instance.continuing != null and not SaveGames.is_loading:
		Manager.instance.continuing.chronicle.record(self, "retired")
	retired.emit(self)
	if Manager.instance != null and Manager.instance.toast != null:
		var key := "NPC_RETIRED_AGE_NOTICE" if automatic else "NPC_RETIRED_NOTICE"
		Manager.instance.toast.notify(tr(key) % get_display_name(), Color(0.46, 0.34, 0.2, 1.0))
	queue_free()
	return true

func _return_equipment_to_stockpile() -> void:
	if equipment == null:
		return
	if Manager.instance != null and Manager.instance.hub != null:
		for item in equipment.get_equipped_items():
			Manager.instance.hub.stockpile.add(item, 1, true)
	equipment.clear()

func _leave_equipment_at_objective(quest: Quest) -> void:
	if equipment == null:
		return
	var items := equipment.get_equipped_items()
	if items.is_empty():
		return
	var objective := quest.get_objective() if quest != null else null
	if objective != null:
		objective.leave_lost_equipment(items, get_display_name())
	equipment.clear()

func _notify_injury_recovery(ration_used: bool) -> void:
	if Manager.instance == null or Manager.instance.toast == null:
		return
	var npc_name := get_display_name()
	var recovery_seconds := int(ceil(rest_duration_seconds))
	var message_key := "NPC_INJURY_RATION_NOTICE" if ration_used else "NPC_INJURY_RECOVERY_NOTICE"
	Manager.instance.toast.notify(tr(message_key) % [npc_name, recovery_seconds], Color(0.72, 0.28, 0.12, 1.0))

func _update_moving_to_quest() -> void:
	_follow_path(func(): set_state(NPCState.AT_QUEST), get_effective_move_speed())

func _update_returning() -> void:
	_follow_path(func(): set_state(NPCState.DONE), get_effective_move_speed())

func _update_returning_home() -> void:
	_follow_path(_finish_return_at_operation_home, get_effective_move_speed())

func _follow_path(on_arrived: Callable, speed: float) -> void:
	if current_path.is_empty():
		_handle_empty_path()
		return
	var grid := _get_active_grid()
	_follow_terrain(grid)
	if current_quest != null and current_quest.quest_key == "scout" and grid != null:
		survey_scout_hex(grid.get_hex_at_world_position(global_position))
	if current_target_index >= current_path.size():
		velocity = Vector3.ZERO
		move_and_slide()
		_follow_terrain(grid)
		on_arrived.call()
		return
	if arrival_walking and current_target_index > 0 and _follow_arrival_gate(grid, speed):
		return
	var target_position := current_path[current_target_index].global_position
	if arrival_walking and current_target_index == current_path.size() - 1 and _arrival_destination.is_finite():
		target_position = _arrival_destination
	var direction := target_position - global_position
	direction.y = 0
	if direction.length() < arrive_distance:
		current_target_index += 1
		_reset_stuck_tracking()
		return
	_move_along_path(direction, speed, grid)

func _follow_arrival_gate(grid: HexGrid, speed: float) -> bool:
	var settlement := Manager.instance.active_settlement
	if grid == null or not is_instance_valid(settlement): return false
	var from := current_path[current_target_index - 1]
	var target := current_path[current_target_index]
	var door := settlement.get_gate_door(grid, from.cube_id, target.cube_id)
	if door == null: return false
	if _arrival_gate_index != current_target_index:
		_arrival_gate_index = current_target_index
		_arrival_gate_crossing = GateCrossing.APPROACH
	if _arrival_gate_crossing == GateCrossing.DONE: return false

	var centre: Vector3 = door.call("get_passage_center")
	var through := target.global_position - from.global_position
	through.y = 0.0
	through = through.normalized() * GATE_CLEARANCE
	var waypoint := centre - through if _arrival_gate_crossing == GateCrossing.APPROACH else centre + through
	var direction := waypoint - global_position
	direction.y = 0.0
	var distance := direction.length()
	if _arrival_gate_crossing == GateCrossing.APPROACH:
		var gate_ready := distance <= GATE_OPEN_APPROACH_DISTANCE and bool(door.call("open_for_traveller"))
		if distance <= GATE_ALIGNMENT_TOLERANCE:
			if not gate_ready:
				velocity = Vector3.ZERO
				_reset_stuck_tracking()
				return true
			_arrival_gate_crossing = GateCrossing.CROSS
			direction = centre + through - global_position
			direction.y = 0.0
			distance = direction.length()
	elif not bool(door.call("open_for_traveller")):
		velocity = Vector3.ZERO
		_reset_stuck_tracking()
		return true

	if distance <= GATE_ALIGNMENT_TOLERANCE:
		_arrival_gate_crossing = GateCrossing.DONE
		_reset_stuck_tracking()
		return false
	_move_along_path(direction, minf(speed, distance / get_physics_process_delta_time()), grid)
	return true

func _move_along_path(direction: Vector3, speed: float, grid: HexGrid) -> void:
	if village_activity != null and not direction.is_zero_approx():
		look_at(global_position + direction, Vector3.UP)
	velocity = direction.normalized() * speed
	move_and_slide()
	_follow_terrain(grid)
	_update_stuck_tracking()

func _follow_terrain(grid: HexGrid) -> void:
	if grid == null:
		return
	var current_hex := grid.get_hex_at_world_position(global_position, 0.0)
	if current_hex == null:
		return
	var traversal_method := _get_current_traversal_method(grid, current_hex)
	if current_hex is HexSlope:
		var ray_start := global_position + Vector3.UP * 3.0
		var ray_end := global_position - Vector3.UP * 3.0
		var query := PhysicsRayQueryParameters3D.create(
			ray_start,
			ray_end,
			SLOPE_SURFACE_COLLISION_MASK,
			[get_rid()]
		)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			global_position.y = (hit["position"] as Vector3).y
			velocity.y = 0.0
			return
	global_position.y = current_hex.get_surface_height_at_for_method(global_position, traversal_method)
	velocity.y = 0.0

func _get_current_traversal_method(
	grid: HexGrid,
	current_hex: HexBase
) -> HexInfo.TraversalTag:
	if current_target_index > 0 and current_target_index < current_path.size():
		var from_hex := current_path[current_target_index - 1]
		var to_hex := current_path[current_target_index]
		if grid.can_traverse_between(from_hex, to_hex, HexInfo.TraversalTag.WALK):
			return HexInfo.TraversalTag.WALK
		if grid.can_traverse_between(from_hex, to_hex, HexInfo.TraversalTag.BOAT):
			return HexInfo.TraversalTag.BOAT
	if current_hex.is_traversable(HexInfo.TraversalTag.WALK):
		return HexInfo.TraversalTag.WALK
	return HexInfo.TraversalTag.BOAT

func _get_active_grid() -> HexGrid:
	var active_scene := SceneManager.get_active_scene()
	return active_scene.node as HexGrid if active_scene != null else null

func _physics_process(_delta: float) -> void:
	career_age_seconds += maxf(0.0, _delta)
	var rules := recovery_rules if recovery_rules != null else AdventurerRecoveryRules.new()
	if rules.automatic_retirement_seconds > 0.0 and career_age_seconds >= rules.automatic_retirement_seconds:
		retirement_pending = true
	if retirement_pending and can_retire():
		retire(true)
		return
	if arrival_walking and not current_path.is_empty():
		var player := Manager.instance.player_instance
		if not _wait_for_player:
			var speed := village_activity.walk_speed if village_activity != null else arrival_walk_speed
			_follow_path(func() -> void: current_path.clear(), speed)
		elif is_instance_valid(player) and _should_continue_arrival_walk(player):
			var guide_speed := minf(arrival_walk_speed, player.movement.move_speed * 0.9)
			_follow_path(func() -> void: current_path.clear(), guide_speed)
		else:
			velocity = Vector3.ZERO
		return
	state_machine.update()

func _should_continue_arrival_walk(player: PlayerController) -> bool:
	var offset := player.global_position - global_position
	offset.y = 0.0
	if offset.length_squared() <= ARRIVAL_FOLLOW_RANGE_SQUARED:
		return true
	# Wait for players behind us, but catch up with those who explored ahead.
	var player_hex := player.get_hex()
	return player_hex != null and current_path.find(player_hex, current_target_index) >= 0

func _rank_up_from_experience() -> bool:
	var promoted := false
	while int(rank) < int(AdventurerRank.get_max_rank()):
		var next_rank := AdventurerRank.get_next(rank)
		var required_experience := _get_rank_threshold(next_rank)
		if required_experience <= 0 or rank_experience < required_experience:
			break
		rank = next_rank
		promoted = true
	if promoted:
		rank_progress_changed.emit()
	return promoted

func _initialize_equipment() -> void:
	if equipment != null:
		equipment = equipment.duplicate(true) as NpcEquipmentSlots
		return
	if npc_info != null and npc_info.default_equipment != null:
		equipment = npc_info.default_equipment.duplicate(true) as NpcEquipmentSlots
		return
	equipment = NpcEquipmentSlots.new()

func _get_rank_threshold(target_rank: AdventurerRank.Rank) -> int:
	if npc_info == null:
		return NpcInfo.get_fallback_rank_experience_threshold(target_rank)
	return npc_info.get_rank_experience_threshold(target_rank)

func _get_distance_to_quest(quest: Quest) -> float:
	if quest == null or quest.location == null:
		return 0.0
	var active_scene := SceneManager.get_active_scene()
	if active_scene == null:
		return 0.0
	var grid := active_scene.node as HexGrid
	if grid == null:
		return 0.0
	# A stroll through town must not change the quoted wage.
	var start_hex := grid.get_hex_at_world_position(get_operation_home_position() if arrival_walking else global_position)
	if start_hex == null:
		return 0.0
	return float(GridUtils.cube_distance(start_hex.cube_id, quest.location.cube_id))

func _get_path_to_quest(grid: HexGrid, start_hex: HexBase) -> Array[HexBase]:
	return get_quest_route(grid, start_hex, current_quest.location) if current_quest != null else []

func get_quest_route(grid: HexGrid, start_hex: HexBase, destination: HexBase) -> Array[HexBase]:
	if grid == null or start_hex == null or destination == null:
		return []
	if _can_use_boats_from_active_settlement():
		return grid.pathfinder.get_hex_path_for_methods(
			start_hex.cube_id,
			destination.cube_id,
			[HexInfo.TraversalTag.WALK, HexInfo.TraversalTag.BOAT]
		)
	return grid.pathfinder.get_hex_path(start_hex.cube_id, destination.cube_id)

func _get_path_to_home(grid: HexGrid, start_hex: HexBase, home_hex: HexBase) -> Array[HexBase]:
	if grid == null or start_hex == null or home_hex == null:
		return []
	if _can_use_boats_from_active_settlement():
		return grid.pathfinder.get_hex_path_for_methods(
			start_hex.cube_id,
			home_hex.cube_id,
			[HexInfo.TraversalTag.WALK, HexInfo.TraversalTag.BOAT]
		)
	return grid.pathfinder.get_hex_path(start_hex.cube_id, home_hex.cube_id)

func _handle_empty_path() -> void:
	if arrival_walking:
		current_path.clear()
		velocity = Vector3.ZERO
		arrival_route_blocked = true
		return
	if is_state(NPCState.RETURNING):
		_finish_return_at_recovery()
		return
	if is_state(NPCState.RETURNING_HOME):
		_finish_return_at_operation_home()
		return
	_fail_current_movement()

func _fail_current_movement() -> void:
	velocity = Vector3.ZERO
	current_path.clear()
	movement_failed.emit(self)

func _finish_return_at_recovery() -> void:
	global_position = get_recovery_position()
	current_path.clear()
	velocity = Vector3.ZERO
	set_state(NPCState.DONE)

func _finish_return_at_operation_home() -> void:
	home_position = get_operation_home_position()
	global_position = home_position
	current_path.clear()
	velocity = Vector3.ZERO
	set_state(NPCState.IDLE)
	if Manager.instance != null and Manager.instance.quests != null:
		Manager.instance.quests.call_deferred("try_assign_waiting_quests")

func _reset_stuck_tracking() -> void:
	_last_progress_position = global_position
	_stuck_time = 0.0

func _update_stuck_tracking() -> void:
	var flat_position := Vector2(global_position.x, global_position.z)
	var flat_last_position := Vector2(_last_progress_position.x, _last_progress_position.z)
	if flat_position.distance_to(flat_last_position) > stuck_distance_epsilon:
		_reset_stuck_tracking()
		return

	_stuck_time += get_physics_process_delta_time()
	if _stuck_time < stuck_repath_seconds:
		return

	if not _try_repath_current_movement():
		_handle_empty_path()
		return
	_reset_stuck_tracking()

func _try_repath_current_movement() -> bool:
	if arrival_walking: return false
	var active_scene := SceneManager.get_active_scene()
	if active_scene == null:
		return false
	var grid := active_scene.node as HexGrid
	if grid == null:
		return false

	var start_hex := grid.get_hex_at_world_position(global_position)
	if is_state(NPCState.RETURNING):
		var recovery_hex := grid.get_hex_at_world_position(get_recovery_position())
		current_path = _get_path_to_home(grid, start_hex, recovery_hex)
	elif is_state(NPCState.RETURNING_HOME):
		home_position = get_operation_home_position()
		var home_hex := grid.get_hex_at_world_position(home_position)
		current_path = _get_path_to_home(grid, start_hex, home_hex)
	else:
		current_path = _get_path_to_quest(grid, start_hex)
	current_target_index = 1
	return not current_path.is_empty()

func _can_use_boats_from_active_settlement() -> bool:
	return (
		Manager.instance != null
		and Manager.instance.active_settlement != null
		and Manager.instance.active_settlement.has_service(&"Shipyard")
	)

func get_scouting_radius(at_night: bool, preparation_bonus := 0) -> int:
	var bonus := equipment.get_scouting_radius_bonus() if equipment != null else 0
	return maxi(0, scouting_exploration_radius + bonus - int(at_night)) + preparation_bonus

func survey_scout_hex(center: HexBase) -> void:
	if center == null or current_quest == null or current_quest.quest_key != "scout":
		return
	var cycle := Manager.instance.time_of_day
	var radius := get_scouting_radius(cycle.is_night(), current_quest.get_survey_preparation_bonus())
	if _last_survey_hex == center.cube_id and _last_survey_radius == radius:
		return
	var grid := _get_active_grid()
	if grid == null:
		return
	_last_survey_hex = center.cube_id
	_last_survey_radius = radius
	grid.generate_chunks_around_grid_id(center.grid_id)
	for nearby_tile: SceneInstance in grid.get_tiles_in_radius(center.cube_id, radius):
		var tile := nearby_tile.node as HexBase
		if tile != null and not tile.is_explored:
			current_quest.record_scouted_hex(tile)
