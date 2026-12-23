class_name IncidentDefinition
extends Resource

@export var id := ""
@export var title_key := ""
@export_multiline var description_key := ""
@export var site_kind := ""
@export var eligible_states: Array[String] = []
@export var problem_state := ""
@export var repair_types: Array[String] = []
@export var funding_cost := 35

@export_group("Prevention")
## Checked before repair jobs when looking for work from the journal.
@export var prevention_types: Array[String] = []
## Active local protection always takes priority. Zero disables regional prevention.
@export_range(0, 100, 1) var stewardship_required := 0
@export_range(0, 10, 1) var extra_stewardship_per_hazard := 1
## The resident can refer to the crew who protected this site with {crew}.
@export var protected_reply: StoryLine
@export var stewardship_reply: StoryLine
@export var prevention_reward: ProgressionReward

@export_group("Story Progress")
@export var story_requirements: Array[StoryObjective] = []
@export var repair_reward: ProgressionReward
@export var funded_reward: ProgressionReward

func stewardship_prevents(standing: GuildReputation) -> bool:
	return stewardship_required > 0 and standing.stewardship >= stewardship_required + standing.regional_hazard * extra_stewardship_per_hazard

func maintenance_types() -> Array[String]:
	var jobs := prevention_types.duplicate()
	for key: String in repair_types:
		if not jobs.has(key): jobs.append(key)
	return jobs

func get_title() -> String:
	return tr(title_key)
