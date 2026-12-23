class_name StoryConversations
extends Resource

@export_group("Arrival Walk")
@export var meet: Array[StoryLine] = []
@export var woods: Array[StoryLine] = []
@export var return_to_village: Array[StoryLine] = []
@export var at_board: Array[StoryLine] = []
@export var old_report_key := "STORY_INTRO_REPORT_TEXT"

@export_group("Reactions")
@export var timber_collected: StoryLine
@export var timber_followup: StoryLine
@export var forge_opened: StoryLine
@export var first_promotion: StoryLine
@export var expedition_returned: StoryLine
@export var handover_returned: StoryLine

@export_group("Mentorship")
@export var mentor_at_board: StoryLine
@export var mentor_at_gate: StoryLine
@export var successor_at_board: StoryLine
@export var next_crew_returned: StoryLine
