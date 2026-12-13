class_name StoryChapterDefinition
extends Resource

enum Presentation { STANDARD, EXPEDITION, HANDOVER, EPILOGUE }

## Stable ID used to track chapter rewards in saves.
@export var id := ""
@export var title := ""
@export_multiline var purpose := ""
@export_multiline var guidance := ""
@export_multiline var veteran_note := ""
@export var objectives: Array[StoryObjective] = []
@export var completion_reward: ProgressionReward
@export var arrival_notice := ""
@export var offer_parallel_trade := false
@export var presentation: Presentation
