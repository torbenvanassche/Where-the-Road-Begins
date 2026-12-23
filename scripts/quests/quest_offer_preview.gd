class_name QuestOfferPreview
extends RefCounted

const Preparation := preload("res://scripts/quests/expedition_preparation.gd")

class ScoutSurvey extends RefCounted:
	var day: int
	var minute: int
	var night: bool
	var radius: int

class Timing extends RefCounted:
	var travel_seconds: float
	var work_seconds: float
	var rest_seconds: float

	func get_return_seconds() -> int:
		return ceili(travel_seconds * 2.0 + work_seconds)

	func get_available_again_seconds() -> int:
		return ceili(travel_seconds * 2.0 + work_seconds + rest_seconds)

var scout_route := PackedVector2Array()
var scout_name := ""
var scout_round_trip_seconds := 0
var required_role := ""
var provider_details := PackedStringArray()
var ready_count := 0
var minimum_crew_offer := -1
var party_size := 1
var has_crew := false
var route_unavailable := false
var wages := 0
var supplies_value := 0
var service_income := 0
var work_seconds := 0.0
var timing: Timing
var rewards: Array[RewardPreview] = []
var _scout: NPC
var _scout_travel_seconds := 0.0
var _scout_preparation_bonus := 0

static func create(quest: Quest, manager: QuestManager) -> QuestOfferPreview:
	var result := QuestOfferPreview.new()
	if quest == null or quest.location == null: return result
	var is_scout := quest.quest_key == "scout"
	var profile := quest.get_profile()
	var objective := quest.get_objective()
	var supplies: Dictionary[ItemInfo, int] = {}
	if objective != null:
		supplies = objective.get_required_supplies(quest.quest_key)
		result.rewards = objective.get_quest_profile_reward_preview(quest.quest_key)
		result.work_seconds = objective.get_effective_quest_duration(quest, 0.0)
	result.wages = quest.offered_currency_reward
	result.party_size = quest.get_required_party_size()
	result.service_income = profile.guild_currency_reward if profile != null else 0
	for item: ItemInfo in supplies:
		result.supplies_value += item.get_sell_value() * int(supplies[item])
	var preparation := quest.context.get("preparation") as ItemInfo
	if preparation != null:
		result.supplies_value += preparation.get_sell_value()
	var available_for_assignment: Array[NPC] = []
	result.required_role = Manager.instance.hub.get_required_role_for_quest(quest)
	var has_supplies := objective == null or objective.has_required_supplies(quest.quest_key, Manager.instance.hub.stockpile)
	for home: FactionHome in manager._get_active_roster_homes():
		for instance: SceneInstance in home.get_roster_npcs():
			var npc := instance.node as NPC
			if npc == null:
				continue
			var available := npc.is_available_for_quest()
			if available and has_supplies:
				available_for_assignment.append(npc)
			if not npc.can_perform_role(result.required_role):
				continue
			var decision := npc.assess_quest_offer(quest, result.required_role)
			var reason := str(TranslationServer.translate(decision.reason_key))
			if decision.accepts():
				result.ready_count += 1
				reason = TranslationServer.translate("OFFER_READY")
			elif decision.reason_key == "OFFER_WAGE":
				reason %= decision.minimum_pay
			result.provider_details.append("%s: %s" % [npc.get_display_name(), reason])
	if result.provider_details.is_empty():
		result.provider_details.append(TranslationServer.translate("OFFER_RECRUIT"))
	var assignment := QuestPartyPlanner.build(quest, available_for_assignment)
	if assignment == null:
		result.minimum_crew_offer = QuestPartyPlanner.get_minimum_offer(quest, available_for_assignment)
		return result
	result.has_crew = true
	var projected := PackedStringArray()
	for volunteer: NPC in assignment.members:
		var key := "OFFER_LIKELY_LEAD" if volunteer == assignment.primary else "OFFER_LIKELY_SUPPORT"
		projected.append(TranslationServer.translate(key) % [volunteer.get_display_name(), volunteer.get_traits_label()])
	projected.append_array(result.provider_details)
	result.provider_details = projected
	quest.party.assign(assignment.members)
	quest.primary_member = assignment.primary
	quest.support_members.assign(assignment.supports)
	if objective != null:
		result.work_seconds = objective.get_effective_quest_duration(quest, 0.0)
		if quest.quest_key not in [QuestObjective.RECOVER_EQUIPMENT_QUEST_KEY, Preparation.FIELD_TRIAL]:
			var loot_multiplier := quest.get_loot_quantity_multiplier()
			for entry: RewardPreview in result.rewards:
				if entry.item is EquipmentInfo:
					continue
				entry.minimum = floori(entry.minimum * loot_multiplier)
				entry.maximum = ceili(entry.maximum * loot_multiplier)
	var travel := 0.0
	var rest := 0.0
	var grid := Manager.instance.transport.get_grid()
	for npc: NPC in assignment.members:
		var start := grid.get_hex_at_world_position(npc.global_position) if grid != null else null
		var path := npc.get_quest_route(grid, start, quest.location)
		if path.is_empty():
			result.route_unavailable = true
			return result
		if is_scout and npc == assignment.primary:
			for tile: HexBase in path:
				result.scout_route.append(Vector2(tile.global_position.x, tile.global_position.z))
		var distance := 0.0
		var previous := Vector2(npc.global_position.x, npc.global_position.z)
		for index in range(1, path.size()):
			var position := path[index].global_position
			var next := Vector2(position.x, position.z)
			distance += previous.distance_to(next)
			previous = next
		var seconds := distance / maxf(0.1, npc.get_effective_move_speed())
		travel = maxf(travel, seconds)
		var rules := npc.recovery_rules if npc.recovery_rules != null else AdventurerRecoveryRules.new()
		var estimate := rules.base_rest_seconds + (profile.duration_seconds if profile != null else 0.0) * rules.quest_duration_rest_multiplier
		if quest.get_effective_risk_key() == "QUEST_RISK_DANGEROUS": estimate *= rules.dangerous_quest_rest_multiplier
		elif quest.get_effective_risk_key() == "QUEST_RISK_UNCERTAIN": estimate *= rules.uncertain_quest_rest_multiplier_max
		rest = maxf(rest, minf(rules.maximum_rest_seconds, estimate) * quest.get_recovery_preparation_multiplier())
	if is_scout:
		result._scout = assignment.primary
		result._scout_travel_seconds = travel
		result._scout_preparation_bonus = quest.get_survey_preparation_bonus()
		result.scout_name = assignment.primary.get_display_name()
		result.scout_round_trip_seconds = ceili(travel * 2.0)
	else:
		result.timing = Timing.new()
		result.timing.travel_seconds = travel
		result.timing.work_seconds = result.work_seconds
		result.timing.rest_seconds = rest
	return result

func get_scout_survey(clock: TimeOfDay, depart_at_dawn: bool) -> ScoutSurvey:
	if not is_instance_valid(_scout):
		return null
	var departure := clock.get_elapsed_seconds()
	if depart_at_dawn:
		departure = clock.get_dawn_time(clock.get_day_number() + 1)
	var survey_time := departure + _scout_travel_seconds
	var phase := clock.get_phase_at(survey_time)
	var result := ScoutSurvey.new()
	result.day = clock.get_day_at(survey_time)
	result.minute = clock.get_clock_minutes_at(survey_time)
	result.night = phase != null and phase.phase == TimeOfDay.Phase.NIGHT
	result.radius = _scout.get_scouting_radius(result.night, _scout_preparation_bonus)
	return result

func get_crew_tooltip() -> String:
	var details := provider_details.duplicate()
	if party_size > 1:
		details.append(TranslationServer.translate("OFFER_SPLIT_PAY") % party_size)
	if minimum_crew_offer >= 0:
		details.append(TranslationServer.translate("OFFER_CREW_MINIMUM") % minimum_crew_offer)
	elif not has_crew:
		details.append(TranslationServer.translate("OFFER_WILL_WAIT"))
	return "\n".join(details)
