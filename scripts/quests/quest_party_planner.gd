class_name QuestPartyPlanner
extends RefCounted

class Assignment extends RefCounted:
	var quest: Quest
	var primary: NPC
	var supports: Dictionary[StringName, NPC] = {}
	var members: Array[NPC] = []
	var score := 0.0

static func build(quest: Quest, available_npcs: Array[NPC], offered_pay := -1) -> Assignment:
	if quest == null:
		return null

	var best_assignment: Assignment = null
	var prefers_new_lead: bool = quest.context.has(Quest.DRAFT_AUTHOR)
	var arrival_lead := str(quest.context.get(Quest.ARRIVAL_HARVESTER, ""))
	var familiar_id := str(quest.context.get(Quest.VILLAGE_LEAD_ID, ""))
	for primary: NPC in available_npcs:
		if primary == null:
			continue
		var lead := primary.assess_quest_offer(quest, "", offered_pay)
		if not lead.accepts():
			continue

		var remaining := available_npcs.duplicate()
		remaining.erase(primary)
		var support_assignments: Dictionary[StringName, NPC] = {}
		var members: Array[NPC] = [primary]
		var score := lead.score
		var complete := true

		for definition: QuestSupportDefinition in quest.get_selected_support_definitions():
			var support_npc := _get_best_support_npc(quest, definition, remaining, offered_pay, primary)
			if support_npc == null:
				complete = false
				break
			support_assignments[definition.id] = support_npc
			members.append(support_npc)
			remaining.erase(support_npc)
			score += support_npc.assess_quest_offer(quest, definition.provider_role, offered_pay, primary).score * 0.25

		if not complete:
			continue
		if best_assignment != null:
			var leads_arrival := not arrival_lead.is_empty() and primary.get_display_name() == arrival_lead
			var best_leads_arrival := not arrival_lead.is_empty() and best_assignment.primary.get_display_name() == arrival_lead
			if leads_arrival != best_leads_arrival:
				if not leads_arrival: continue
			elif not familiar_id.is_empty() and (primary.career_id == familiar_id) != (best_assignment.primary.career_id == familiar_id):
				if primary.career_id != familiar_id: continue
			elif prefers_new_lead and primary.rank_experience != best_assignment.primary.rank_experience:
				if primary.rank_experience > best_assignment.primary.rank_experience: continue
			elif score <= best_assignment.score:
				continue
		best_assignment = Assignment.new()
		best_assignment.quest = quest
		best_assignment.primary = primary
		best_assignment.supports = support_assignments
		best_assignment.members = members
		best_assignment.score = score
	return best_assignment

static func get_minimum_offer(quest: Quest, available_npcs: Array[NPC]) -> int:
	var roles: Array[String] = [""]
	for definition: QuestSupportDefinition in quest.get_selected_support_definitions():
		if not roles.has(definition.provider_role):
			roles.append(definition.provider_role)
	var candidate_totals: Dictionary[int, bool] = {}
	var party_size := quest.get_required_party_size()
	for npc: NPC in available_npcs:
		if npc == null:
			continue
		for role: String in roles:
			var wage := npc.assess_quest_offer(quest, role).minimum_pay
			if wage >= 0 and wage * party_size > quest.get_offered_currency_reward():
				candidate_totals[wage * party_size] = true
	var totals := candidate_totals.keys()
	totals.sort()
	for amount: int in totals:
		if build(quest, available_npcs, amount) != null:
			return amount
	return -1

static func _get_best_support_npc(
	quest: Quest,
	definition: QuestSupportDefinition,
	available_npcs: Array[NPC],
	offered_pay: int,
	primary: NPC
) -> NPC:
	if definition == null or definition.provider_role == "":
		return null
	var best_npc: NPC = null
	var best_score := -1.0
	for npc: NPC in available_npcs:
		if npc == null:
			continue
		var decision := npc.assess_quest_offer(quest, definition.provider_role, offered_pay, primary)
		if not decision.accepts():
			continue
		if best_npc == null or decision.score > best_score:
			best_npc = npc
			best_score = decision.score
	return best_npc

static func commit(assignment: Assignment) -> bool:
	var quest := assignment.quest
	var primary := assignment.primary
	if quest == null or primary == null or not quest.add_to_party(primary):
		return false

	var supports: Dictionary[StringName, NPC] = assignment.supports
	for support_id: StringName in supports:
		var support_npc := supports[support_id] as NPC
		if support_npc != null and quest.add_to_party(support_npc, support_id):
			continue
		for assigned_npc: NPC in quest.party.duplicate():
			if assigned_npc != null:
				assigned_npc.cancel_assigned_quest(quest)
		quest.clear_party_assignments()
		return false
	return true

