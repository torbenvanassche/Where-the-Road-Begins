class_name VillageActivity
extends Resource

enum Company { SOLO, COMPANION, TEACH_NOVICE }

## A registered settlement service, or use Project ID to visit a completed improvement.
@export var service: StringName = &"QuestBoard"
@export var project_id := ""
@export_range(0.5, 3.0, 0.05) var standing_distance := 1.0
@export_range(0.4, 4.0, 0.05) var walk_speed := 1.25
@export_range(2.0, 120.0, 1.0) var stay_seconds := 16.0
@export var company: Company = Company.SOLO
@export var status_key := ""
## Supports {speaker} and, for paired activities, {partner}.
@export var greeting: StoryLine

@export_group("Availability")
## Hours use the village clock. Equal values mean all day. Overnight ranges are supported.
@export_range(0, 23, 1) var start_hour := 6
@export_range(0, 23, 1) var end_hour := 19
@export var story_requirements: Array[StoryObjective] = []
@export var requires_prior_work := false
@export_range(0.0, 10.0, 0.1) var weight := 1.0
## A match increases the chance of this visit for the speaker.
@export var favoured_traits: Array[AdventurerTraitDefinition] = []
@export_range(0.0, 10.0, 0.1) var affinity_multiplier := 3.0

func active_at(hour: int) -> bool:
	if start_hour == end_hour: return true
	if start_hour < end_hour: return hour >= start_hour and hour < end_hour
	return hour >= start_hour or hour < end_hour

func weight_for(npc: NPC) -> float:
	if requires_prior_work and npc.last_completed_quest_key.is_empty(): return 0.0
	for entry: AdventurerTraitDefinition in npc.get_traits():
		if entry != null and favoured_traits.has(entry): return weight * affinity_multiplier
	return weight
