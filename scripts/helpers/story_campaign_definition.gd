class_name StoryCampaignDefinition
extends Resource

## The journal shows the first chapter with an unmet objective. Leave the finale last.
@export var chapters: Array[StoryChapterDefinition] = []

@export_group("Mentorship")
## Suggestions for a new lead. Other commissions remain selectable.
@export var draft_jobs: Array[String] = ["harvest", "forage", "fill", "draw_careful"]
## The successful lead can write the next optional draft after the ending.
@export var continue_mentoring := true
## Idle authors meet the player at the board and watch for their crew at the gate.
@export var show_mentors := true
