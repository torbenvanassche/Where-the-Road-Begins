class_name Buildable extends Node3D

@export var build_steps: Array[Interaction] = []
@export var start_step_index: int = 0;
var current_step: Interaction;

signal step_changed(buildable: Buildable)

func _ready() -> void:
	current_step = build_steps[start_step_index];
	for step in build_steps:
		if step is BuildRequest:
			step.completed.connect(_on_step_completed.bind(step))
		if build_steps.find(step) != start_step_index:
			step.visible = false;
		if "buildable_structure" in step:
			step.buildable_structure = self;
		step._on_visibility_changed();
	current_step.visible = true;

func refresh_step_state(owner_settlement: Settlement) -> void:
	if current_step == null:
		return
	# A finished service can require a higher level to operate than to build.
	var foundation := current_step as BuildRequest
	visible = foundation == null or owner_settlement == null or owner_settlement.level >= foundation.required_settlement_level
	if foundation != null:
		foundation.visible = visible
	
func _on_step_completed(step: BuildRequest) -> void:
	if step != current_step: return
	var index := build_steps.find(step);
	if index < build_steps.size() - 1:
		current_step.visible = false;
		current_step = build_steps[index + 1];
		current_step.visible = true;
		step_changed.emit(self)
	else:
		Debug.err("Can't advance step on structure, as it would go out of range!")
