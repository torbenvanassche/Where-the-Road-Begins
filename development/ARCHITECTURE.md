# Extending the game

The runtime remains organized around existing services. Keep gameplay decisions
in managers/resources and presentation in controls; do not make a new feature
depend on a specific journal tab or a particular window being open.

## Ownership and persistence

| Area | Owner | Extension point |
| --- | --- | --- |
| Scene/item discovery | `GameContentCatalog`, `DataManager` | Explicit resources in `resources/catalogs/default_game_content.tres` |
| Story and unlocks | `SettlementCampaign`, `ContinuingCampaign`, `RegionalProgression` | `resources/campaign/` and the Story Progress fields on quest profiles |
| Conversations | `StoryConversations`, `StoryLine` | `resources/campaign/story_conversations.tres` and `translations/translations.csv` |
| Trade orders | `TransportManager` | `resources/shipments/trade_catalog.tres` and individual shipment requests |
| World generation | `HexGrid`, `MainGrid`, `StarterLayoutPlan`, `GenerationBudget` | Versioned terrain constraints, budgeted searches and finite world/pacing settings; see `WORLD_GENERATION.md` |
| NPC work | `QuestManager`, `QuestPostingService`, `OperationManager` | Quest profiles, supplies, outcomes, role requirements |
| World sites | `QuestObjective` subclasses | State-specific behaviours and occupation rules |
| Deliveries | `DeliveryQuest`, `DeliveryDefinition`, `DeliveryOutcome` | Reusable lifecycle; carrier movement stays separate |
| Settlement requests | `RegionalProgression`, `RegionalCatalog` | Typed project/discovery/incident resources |
| Blueprint placement | `WorldPlacement`, `StructurePlacementPreview` | Context-menu placement, shared drag preview, cancellation without consuming inventory |
| Crafting | `CraftingManager`, `CraftingJob`, `ItemInfo` | Per-item recipes/durations, one reserved job |
| Saves | `GameSnapshot`, `SaveCodec` | Explicit persisted fields and typed receiving properties |

Do not pay rewards in UI handlers. Managers own once-only completion guards,
inventory reservation/refunds and persistent unlocks. Closing a window must not
stop crafting, delivery movement or an assigned commission.

Budgeted generation helpers are coroutines: propagate `await` through their
callers and checkpoint inside loops. Use `HexAStar.rebuild_budgeted` during
startup or paused restoration; its graph is incomplete until the await finishes.
Keep new world-generation settings in `GameSnapshot.WORLD_SETTINGS`. Existing
saves without `generation_version` use version 1; new worlds use version 2.

## Add a chapter, commission, or unlock

- Open `resources/campaign/opening_chapter.tres` to edit the veteran's notes,
  the starter commission, the request count, and the forge and partnership
  rewards. Completion Requirements adds milestones between the first partnership
  and the continuing story.
- Open `resources/campaign/continuing_story.tres` to arrange chapters. Add a
  `StoryChapterDefinition` with a stable ID before the epilogue and set its
  text and Objectives in the Inspector. The journal shows the first chapter
  with an unmet objective. Text fields accept literal text or translation keys.
- Duplicate a `QuestProfile` from `resources/quest_profiles/`. Give it a new
  Quest Key and keep a Behaviour that the chosen site already supports. Add the
  profile to the relevant commission set in `resources/regional/catalog.tres`
  or to Quest Profiles on the site's scene. The profile controls supplies, rank,
  duration, outcomes, and rewards.
- A Story Objective can check a successful commission, a community project,
  a recipe unlock, or an existing story milestone. A commission check uses its
  Quest Key and can also specify a site kind. Copy the same type of check into
  Story Requirements on a quest profile to gate when that commission appears.
  Use a milestone the player can reach before the commission becomes available.
- Assign a Completion Reward to a chapter or quest to award coins, prestige,
  journal unlocks, or recipes. Recipe items need their own Recipe Unlock Key.
  Quest rewards are paid on successful completion, and chapter rewards are
  paid once per saved chapter ID. Keep existing IDs stable across edits.

## Edit story conversations

- Open `resources/campaign/story_conversations.tres`. Each Arrival Walk beat
  has an ordered list of lines. Caption Seconds controls the time for each line.
  Prefix Speaker puts a name on the fixed subtitle. Participant uses the
  adventurer guiding the walk. The old expedition report stays in the journal.
- Reactions use the same line resource. The timber reaction uses the actual
  commission lead, and the expedition and handover use the returning crew's
  lead. Clearing a reaction leaves the recorded crew credit and milestone intact.
- Put shipped copy in `translations/translations.csv` and assign its key in
  Text Key. Lines can use `{speaker}`. Timber collection also supports
  `{crew}`. The later timber reflection supports `{job}` and the promotion
  supports `{rank}` and `{job}`. The forge reaction uses `{coins}`.
  Expedition and handover support `{crew}`, `{site}`, and `{job}`.
  Handover also supports `{mentor}`.

## Add a trade order

1. Duplicate a `ShipmentRequest` from `resources/shipments/`. Give it a unique
   ID, title, description, cargo, and payout. Story Requirements can gate the
   order on a service, a commission, or another story milestone. Requirement Hint
   explains that prerequisite in the Trade window.
2. Open `trade_catalog.tres`. Add the request to Partnership Orders for a step
   in the village's first trade sequence. The village becomes a partner after
   all these orders are delivered. Add a request to Repeat Orders to put it in
   the village's rotation. The rotation skips orders whose requirements are unmet.
   The Opening Journal fields can supply a tailored objective and guidance.
3. Keep order IDs stable for saved deliveries. Move withdrawn requests to
   Retired Orders so older journeys can still display them.

## Add a community project

1. Create a `CommunityProjectDefinition` resource with a stable unique ID.
2. Set its author, objective/exploration translation keys, site kind, accepted
   commission keys, material/coin/prestige costs and completion rewards.
3. Configure permanent work modifiers with `duration_site_kinds` and/or
   `duration_behaviours`. Configure extra loot through `bonus_quest_keys` and
   `bonus_items`. Configure crafting through `crafting_item_ids` and its multiplier.
   Matching duration effects use the strongest benefit rather than multiplying
   overlapping discounts; matching item bonuses add together.
4. Set a recipe unlock if needed, plus the visual, position and scale of the
   completed improvement. Add compact `CommunityBenefit` UI entries describing
   the same effects. Keep these captions synchronized with the configured values.
5. Append the resource to `resources/regional/catalog.tres`. Register new item
   resources with the game-content catalog. Existing saves initialize missing
   project states; never rename shipped IDs without a migration.

These settings no longer require branches in the crafting manager, project UI,
reward calculations or improvement presentation. New *types* of effects still
need a deliberate gameplay implementation and corresponding persistence/tests.

## Add a commission or delivery

- Prefer a `QuestProfile` for a new approach to an existing site behaviour. Define
  required role, supplies, states, duration, outcomes and standing/service rewards.
- Add site behaviour code only for a genuinely new action. Use the shared posting
  service so failed posting refunds money and reserved supplies atomically.
- A delivery is a `DeliveryDefinition` plus its outcome, not a horse-specific
  quest. Movement and presentation belong to a carrier/controller.
- Static content uses resources; save state uses typed state records. Flexible
  `Dictionary[String, Variant]` is for serialization/metadata boundaries.

## UI conventions

- Service windows inherit `tools/custom_window/base_window.tscn`. Use its content,
  header-actions and footer extension points. Pause/settings remain full-screen
  overlays. Inherit frame/theme settings instead of copying nine-patch overrides.
- `themes/game_theme.tres` and `GameUI` own the visual language. Use existing
  heading/muted/tab/action variations and shared separators.
- `ItemPreview.create` builds readonly item slots for mine commissions, request
  contributions/rewards and crafting. Default commission slots are 56px; crafting
  can supply its own size and slot scene. Keep normal inventory slots interactive.
- `RewardStatUI` renders icon/value/caption groups. `set_amount` formats quantities;
  `set_text_value` supports percentage/duration effects without a separate widget.
- Request tables share column widths between header and rows. Reserve scrollbar
  gutters; put actions outside scrolling bodies. A status tooltip must repeat
  the full status, not inherit unrelated reward text from its parent.
- Do not reconstruct a window on every frame. Subscribe to relevant signals,
  coalesce expensive refreshes and disconnect when controls leave the tree.
- A held `SceneInfo` can queue itself directly; optional windows do not require a
  second lookup by ID. Gameplay still uses the explicit catalog for named lookups.

## Manual validation

Use development checkpoints and isolated user data. Inspect service windows at 1280×720 and 960×540, including keyboard/controller navigation, scrolling and fixed actions. Save during active work and queueing, then verify cancellation and rollback preserve resources. The automated test suite has been removed.

For a constructed improvement, set the project blueprint and construction resource.
Use a CommunityBuildable with foundation and finished Interaction steps. The
foundation recipe must match the project materials. Blueprint authorization charges
coins/prestige; delivery charges materials; finish_construction grants benefits once.
Completed legacy water requests keep their benefits and receive a placement permit
once, without another reward or payment.

ItemInfo.usage_key documents practical uses. CraftingGuidance marks current request
and shipment demand and opens recipe previews; crafting still takes place at the
blacksmith. Toast supports formatted text, item icons and grouped reward summaries.

## Coordination helpers

- QuestPartyPlanner selects distinct workers and support; QuestManager owns registration and assignment scheduling.
- QuestOfferPreview calculates offer feedback without assigning people or spending resources.
- GameplayNavigation translates gameplay request signals into windows; RegionalProgression does not cast concrete UI controls.
- ProjectProgress supplies consistent request stages.
- ContinuingCampaign owns the follow-on trade-network milestone and once-only grant.
- TradeDemand owns recurring partner orders and standing-based payouts.
- KnownTradeRoutes caches the revealed walking graph using navigation revisions and exploration invalidation.
- HexQueries owns terrain lookup and traversal queries; AdventurerModifiers combines equipment and injury effects.
- RefreshGate coalesces dirty UI updates and retains them while cached views are hidden.
- Transport journey_progress_changed updates countdowns without rebuilding cargo controls or refreshing campaign state.
- OperationHistory retains 48 full settled operations and 160 compact reports; active/unclaimed work is never pruned.
- SaveHistory, SnapshotMigrations and SiteSnapshot separate version storage, schema changes and site persistence from restoration order.
