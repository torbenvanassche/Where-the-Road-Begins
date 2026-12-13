class_name StoryLine
extends Resource

enum Speaker { PARTICIPANT, VETERAN, NONE }

## Translation key in translations.csv. Literal text also works for drafting.
@export_multiline var text_key := ""
## Participant is resolved by the event, such as the adventurer who led the job.
@export var speaker: Speaker
@export var prefix_speaker := false
@export_range(0.5, 15.0, 0.1) var caption_seconds := 3.0

func render(participant: String = "", details: Dictionary[String, String] = {}, rich_text := false) -> String:
	var name := participant
	match speaker:
		Speaker.VETERAN: name = TranslationServer.translate("STORY_SPEAKER_VETERAN")
		Speaker.NONE: name = ""
	var values := details.duplicate()
	values["speaker"] = name
	if rich_text:
		for key: String in values:
			values[key] = values[key].replace("[", "[lb]")
	var line := TranslationServer.translate(text_key).format(values)
	if prefix_speaker and not name.is_empty() and not line.is_empty():
		return TranslationServer.translate("STORY_SPEAKER_CAPTION").format({"speaker": values["speaker"], "line": line})
	return line
