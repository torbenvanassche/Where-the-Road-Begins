# Gameplay review

The strongest part of the game is seeing a new adventurer become someone the guild relies on. The opening guide can now return as a mentor. Residents also come back with work made possible by the player's improvements.

## What to improve first

| Priority | What happens today | Suggested change | What a player should notice |
| --- | --- | --- | --- |
| 1 | Earlier repairs and expeditions count. With a repair and a ruins report already logged, one repeat delivery can take the journal straight to the handover. | When a chapter is already satisfied, let the returning crew mark their route on the veteran’s old report. Keep a short entry with the site and crew in the journal. | The player sees why the story advanced and keeps credit for exploring early. |
| 2 | Implemented. An idle mentor visits the board and waits at the gate. The successful lead can draft the next job. | Playtest whether players notice the handover and find the journal option while the author is out. | The opening walk has a visible payoff. The guild keeps running even if the player misses the encounter. |
| 3 | The three recurring orders carry 4–5 items. The horse already carries 8. Training costs 100 coins and raises capacity to 12, so only the speed boost matters today. | Offer a 9–12 item bulk order alongside an ordinary order after training. Let the player decline it. Keep dispatch manual. | The player can name a reason to train the horse. No ordinary delivery is blocked by the upgrade. |
| 4 | Implemented. Each resident posts a follow-up after the opening and their improvement. | Check whether players return to the board for the other requests after reading the first reply. | A finished project changes what the village asks for. The resident remembers who helped. |
| 5 | The old guild seal can drop from ruins, but the campaign does not respond to it. | Give the finder an optional line about the seal and let the player attach an impression to the report. Record the discovery when collected so selling it is safe. | Exploration connects to the veteran’s past without making a random drop necessary for progression. |

## Missing connections and cleanup decisions

- **Guild and exploration goals.** Eleven task resources have no page in the four registered journal entries. Several still receive completion calls, including mine depth, reputation and regional contracts. Choose a few for an optional page after the forge. Check old saves against actual world state before displaying historical progress. Keep the second-outpost goal out of the campaign.
- **Regional consequences implemented.** A protected site or enough stewardship can avert a disruption. Higher regional hazard raises the stewardship needed. Residents report the result, and crews can leave a safer route for later expeditions.
- **Inspector coverage.** The chapters and orders are resources, but the jobs that qualify for expeditions and repairs still live in lists in `ContinuingCampaign`. A new quest can work on a site yet fail to count toward the story. Move those qualifications and the planning priority onto quest profiles when adding more variants.
- **Late-game checkpoints.** Checkpoints 09–13 cover the network through the epilogue. The alternatives cover a disruption, a protected spring and an expedition report. A failed expedition and a draft waiting for a lead remain useful edge cases.

## Playtest before changing prices or pacing

1. Start a new game with 100 coins. At listed prices, the forge blueprint costs 30 and five iron ore cost another 30. That leaves 40 before wages and any purchased timber. Try a high first wage and a balance of 1–5 coins. Check whether a new player can find a recovery option. Forge aid currently checks for zero coins.
2. Try a cautious route and an exploration-first route. On the second run, complete preventive work and survey ruins before the partnership. Compare how easily the player can explain the change of chapter after their first repeat order.
3. Save during a recurring delivery, earn reputation through another job, then check the receipt after return and after reload. The coin amount should match dispatch. Older completed repeat deliveries without a stored price show a dash.
4. Try the handover with the original timber lead retired, with only one qualified worker available, and with automatic collection disabled. Check that the player understands who can lead and how to recover from a failed attempt.

The existing checkpoint generator exercises construction, crafting, trade, save restoration and selected commission states. It supplies extra resources and does not play the guided walk or the later chapters. See [the walkthrough](PLAYTEST.md) for the manual route.
