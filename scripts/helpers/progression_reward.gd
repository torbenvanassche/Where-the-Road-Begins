class_name ProgressionReward
extends Resource

@export var journal_entries: Array[String] = []
@export var journal_tasks: Array[String] = []
## Items must have a recipe unlock key.
@export var recipes: Array[ItemInfo] = []
@export_range(0, 1000, 1, "or_greater") var coins := 0
@export_range(0, 100, 1, "or_greater") var prestige := 0
@export var notice := ""
## Optional quest result flag for rewards tied to a special outcome.
@export var required_quest_flag := ""
