class_name VillageLifeRules
extends Resource

@export var activities: Array[VillageActivity] = []
## Adventurers on duty, the arrival guide and story mentors always take priority.
@export_range(0, 8, 1) var max_visitors := 2
@export_range(0.0, 120.0, 1.0) var initial_delay := 4.0
@export_range(1.0, 120.0, 1.0) var visit_interval := 7.0
@export_range(0.0, 120.0, 1.0) var home_break := 18.0
## Give the first walker a head start at a shared guild door.
@export_range(0.0, 3.0, 0.1) var companion_delay := 0.8
@export_range(0.0, 1.0, 0.05) var personality_remark_chance := 0.5
@export var story_requirements: Array[StoryObjective] = []
