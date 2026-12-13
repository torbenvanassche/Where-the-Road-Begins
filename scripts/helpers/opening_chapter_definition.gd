class_name OpeningChapterDefinition
extends Resource
## Opening targets and milestone grants are content, not UI conditions.
@export_range(0, 10, 1, "or_greater") var required_projects := 2
@export var preferred_timber_job := "harvest"
@export var timber_behaviour := "harvest"
@export var timber_journal_task := "complete_timber_commission"
@export var forge_reward: ProgressionReward
@export var completion_reward: ProgressionReward
## Extra milestones to fulfill before moving on to the continuing story.
@export var completion_requirements: Array[StoryObjective] = []
@export var title := "COMMUNITY_CHAPTER_TITLE"
@export_multiline var purpose := "CAMPAIGN_OPENING_PURPOSE"
@export_multiline var arrival_note := "OPENING_NOTE_ARRIVAL"
@export_multiline var forge_note := "OPENING_NOTE_FORGE"
@export_multiline var requests_note := "OPENING_NOTE_REQUESTS"
@export_multiline var road_note := "OPENING_NOTE_ROAD"
@export_multiline var equipment_note := "OPENING_NOTE_EQUIPMENT"
@export_multiline var partnership_note := "OPENING_NOTE_AFTER_TRADE"
