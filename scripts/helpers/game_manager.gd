class_name Manager extends Node

const FILE_PATH := "user://settings.ini"
const SUPPORTED_LANGUAGES := {"en": "SETTINGS_LANGUAGE_ENGLISH"}

static var instance: Manager;

var spring_arm_camera: SpringArmFollowCamera;
var player_instance: PlayerController;

var move_player: bool = true;
var is_paused: bool = false;

var config := ConfigFile.new()
var input: InputSettings
var graphics: GraphicsSettings

@onready var interaction_prompt: WSD = $"../game_ui/interaction_prompt";
@onready var market: MarketManager = $market_manager;
@onready var quests: QuestManager = $quest_manager;
@onready var hub: HubState = $hub_state;
@onready var operations: OperationManager = $operation_manager;
@onready var journal: JournalManager = $journal_manager;
@onready var campaign: SettlementCampaign = $settlement_campaign;
@onready var transport: TransportManager = $transport_manager
@onready var crafting: CraftingManager = $crafting_manager
@onready var regional: RegionalProgression = $regional_progression
@onready var reputation: GuildReputation = $guild_reputation;
@onready var time_of_day: TimeOfDay = $time_of_day;
@onready var toast: Toast = $"../game_ui/ToastNotifications";

@export var initial_scene: SceneInfo;
@export var start_at_title := false
var active_settlement: Settlement;
var continuing: ContinuingCampaign

var settlements: Array[Settlement] = []

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS;
	SceneManager.bind_game_root(get_parent())
	instance = self;
	if continuing == null:
		var navigation := GameplayNavigation.new()
		navigation.name = "GameplayNavigation"
		continuing = ContinuingCampaign.new()
		continuing.name = "ContinuingCampaign"
		add_child(continuing)
		add_child(navigation)
	if hub != null and not hub.changed.is_connected(quests.queue_assignment):
		hub.changed.connect(quests.queue_assignment)
		hub.mapped_changed.connect(quests.queue_assignment)
	if not time_of_day.day_ended.is_connected(quests.on_dawn):
		time_of_day.day_ended.connect(quests.on_dawn)
	_connect_quest_notifications()
	_load_or_create()
	input = InputSettings.new(config)
	input.apply_bindings()
	
	if DataManager.instance == null:
		call_deferred("_ready");
		return
		
	if not start_at_title:
		if not SaveGames.is_loading:
			WorldLoading.begin_new_world()
		initial_scene.queue(_initialized)

func _connect_quest_notifications() -> void:
	if quests == null:
		return
	if not quests.quest_added.is_connected(_on_quest_added):
		quests.quest_added.connect(_on_quest_added)
	if not quests.quest_state_changed.is_connected(_on_quest_state_changed):
		quests.quest_state_changed.connect(_on_quest_state_changed)
	if not quests.quest_failed.is_connected(_on_quest_failed):
		quests.quest_failed.connect(_on_quest_failed)
	if not quests.quest_cancelled.is_connected(_on_quest_cancelled):
		quests.quest_cancelled.connect(_on_quest_cancelled)
	if not operations.operation_completed.is_connected(_on_quest_rewards_collected):
		operations.operation_completed.connect(_on_quest_rewards_collected)

func _on_quest_added(quest: Quest) -> void:
	if not quest.uses_guild_roster(): return
	# Posting feedback stays in the commission window.

func _on_quest_state_changed(quest: Quest, state: String) -> void:
	if not quest.uses_guild_roster(): return
	if state == "complete": _notify_quest_ready.call_deferred(quest)

func _notify_quest_ready(quest: Quest) -> void:
	if not SaveGames.is_loading and not quest.context.get("reward_claimed", false):
		_notify_quest("QUEST_NOTICE_COMPLETE", quest, GameUI.SUCCESS)

func _on_quest_rewards_collected(quest: Quest) -> void:
	if quest != null and quest.uses_guild_roster() and not SaveGames.is_loading and not quest.context.get("stockpile_reward_received", false):
		_notify_quest("QUEST_NOTICE_FINISHED", quest, GameUI.SUCCESS)

func _on_quest_failed(quest: Quest, reason_key: String) -> void:
	if not quest.uses_guild_roster(): return
	if toast == null or quest == null:
		return
	toast.notify(
		tr("QUEST_NOTICE_FAILED") % [quest.get_display_name(), tr(reason_key)],
		GameUI.DANGER
	)

func _on_quest_cancelled(quest: Quest, _reason_key: String) -> void:
	if not quest.uses_guild_roster(): return
	_notify_quest("QUEST_NOTICE_CANCELLED", quest, GameUI.MUTED)

func _notify_quest(message_key: String, quest: Quest, accent: Color) -> void:
	if toast == null or quest == null:
		return
	toast.notify(tr(message_key) % quest.get_display_name(), accent)
	
func _initialized(_scene_info: SceneInfo) -> void:
	SceneManager.add(_scene_info);

func _load_or_create() -> void:
	if FileAccess.file_exists(FILE_PATH):
		config.load(FILE_PATH)
	else:
		config.save(FILE_PATH)
	var saved_locale := str(config.get_value("general", "locale", "en"))
	set_language(saved_locale, false)
	if graphics == null:
		var world_environment := time_of_day.environment
		graphics = GraphicsSettings.new(config, get_tree().root, world_environment.environment if world_environment != null else null)
		graphics.changed.connect(save)

func set_language(locale: String, persist := true) -> void:
	var selected := locale if SUPPORTED_LANGUAGES.has(locale) else "en"
	TranslationServer.set_locale(selected)
	config.set_value("general", "locale", selected)
	if persist:
		save()

func save() -> void:
	config.save(FILE_PATH)
	
func input_moves_player() -> bool:
	return move_player and not controller_ui_active()

func controller_ui_active() -> bool:
	return InputManager.is_device(InputManager.InputDevice.CONTROLLER) and InputManager.controller_ui.active_root() != null
	
func _physics_process(_delta: float) -> void:
	if not controller_ui_active() and Input.is_action_just_pressed("toggle_input") and spring_arm_camera != null:
		spring_arm_camera.snap_camera_on_player_moved(!move_player);
		move_player = !move_player;

func _unhandled_input(event: InputEvent) -> void:
	if start_at_title:
		return
	if event is InputEventKey and event.echo:
		return
	if not event.is_action_pressed("cancel"):
		if event.is_action_pressed("pause"):
			pause_game(not is_paused)
			get_viewport().set_input_as_handled()
		return

	_handle_cancel_input()
	get_viewport().set_input_as_handled()

func _handle_cancel_input() -> void:
	var current_ui_scene := SceneManager.get_current_ui_scene()
	if current_ui_scene != null and current_ui_scene.id != "pause_menu":
		if _can_close_ui_scene(current_ui_scene):
			SceneManager.remove_current_ui_scene()
		return

	pause_game(not is_paused)

func _can_close_ui_scene(scene_info: SceneInfo) -> bool:
	for scene_instance in scene_info.get_live_instances():
		if not SceneManager.is_visible(scene_instance):
			continue
		if scene_instance.node.has_method("can_close") and not scene_instance.node.can_close():
			return false
	return true

func spawn_player(spawn_hex: HexBase = null) -> void:
	var spawn_position := _resolve_spawn_position(spawn_hex);
	DataManager.instance.get_scene_by_name("player").queue(_on_player_loaded.bind(spawn_position));

func _resolve_spawn_position(spawn_hex: HexBase = null) -> Vector3:
	if spawn_hex != null:
		return spawn_hex.global_position;
	if active_settlement != null and active_settlement.spawn_position != null:
		return active_settlement.spawn_position.global_position;
	return Vector3.ZERO;
	
func spawn_in_settlement() -> void:
	if active_settlement == null:
		Debug.err("Can't create player in settlement, no settlement is active.")
		return
	spawn_player()

func _on_player_loaded(player_scene: SceneInfo, spawn_position: Vector3) -> void:
	if not player_instance:
		player_instance = SceneManager.add(player_scene, true).node;
		spring_arm_camera.target = player_instance;
		if hub != null:
			hub.adopt_inventory(player_instance.inventory)
	player_instance.global_position = spawn_position;
	Manager.instance.spring_arm_camera.snap_to_target();
	
func pause_game(force: bool = !is_paused) -> void:
	is_paused = force;
	get_tree().paused = is_paused;
	var pause_scene := DataManager.instance.get_scene_by_name("pause_menu");
	var settings_scene := DataManager.instance.get_scene_by_name("settings_menu");
	if is_paused:
		pause_scene.queue(func(s: SceneInfo) -> void: SceneManager.add(s));
	else:
		SceneManager.remove_scene(settings_scene);
		SceneManager.remove_scene(pause_scene);
		
func set_active_settlement(settle: Settlement) -> void:
	active_settlement = settle;
	if campaign != null:
		campaign.watch_settlement(settle)
	
func get_settlement(interaction: Interaction) -> Settlement:
	if interaction != null and interaction.settlement != null:
		return interaction.settlement
	for settlement in settlements:
		if settlement.contains_interaction(interaction):
			return settlement;
	return null;
