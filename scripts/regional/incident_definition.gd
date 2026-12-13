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

@export_group("Story Progress")
@export var story_requirements: Array[StoryObjective] = []
@export var repair_reward: ProgressionReward
@export var funded_reward: ProgressionReward

func get_title() -> String:
	return tr(title_key)
