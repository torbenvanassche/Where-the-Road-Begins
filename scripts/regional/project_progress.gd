class_name ProjectProgress
extends RefCounted

static func stages(definition: CommunityProjectDefinition, state: CommunityProjectState, regional: RegionalProgression) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if definition.follow_up_to != null:
		rows.append({"text": definition.follow_up_to.get_title(), "done": regional.project_complete(definition.follow_up_to.id)})
	else:
		rows.append({"text": TranslationServer.translate("PROJECT_STAGE_SERVICE"), "done": regional.is_unlocked()})
	for requirement: StoryObjective in definition.story_requirements:
		if requirement == null: continue
		var key := requirement.text if not requirement.text.is_empty() else "COMMUNITY_STORY_REQUIREMENT"
		var done := state.completed or state.blueprint_issued or Manager.instance.continuing.objective_met(requirement)
		rows.append({"text": TranslationServer.translate(key), "done": done})
	rows.append({"text": TranslationServer.translate(definition.objective_key), "done": state.fieldwork_done or state.completed})
	if definition.construction != null:
		rows.append({"text": TranslationServer.translate("PROJECT_STAGE_AUTHORIZE"), "done": state.blueprint_issued})
		rows.append({"text": TranslationServer.translate("PROJECT_STAGE_PLACE"), "done": state.completed or regional.get_project_buildable(definition.id) != null})
	if definition.follow_up_to != null and definition.construction == null:
		rows.append({"text": TranslationServer.translate("VILLAGE_RETURN_HAND_IN"), "done": state.completed})
	else:
		rows.append({"text": TranslationServer.translate("PROJECT_STAGE_BUILD" if definition.construction != null else "PROJECT_STAGE_CONTRIBUTE"), "done": state.completed})
		rows.append({"text": TranslationServer.translate("PROJECT_STAGE_ACTIVE"), "done": state.completed})
	return rows
