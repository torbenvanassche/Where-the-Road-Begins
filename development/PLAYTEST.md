# Gameplay walkthrough

Use **New Game** to check the guided walk. **Fresh arrival** has the opening budget but can skip the introduction. Later checkpoints include extra supplies for development and are unsuitable for balance checks.

1. Start with 100 coins. Explore before talking to the adventurer by the gate. Follow them to the woods, pause to let them wait, then return to the board. Post a timber harvest under Guild commissions. Check that the journal credits the crew who actually brought the timber home.
2. Buy and place the forge blueprint, gather the remaining timber and iron, and finish the forge. Try buying the ore while the crew is away. With auto-collect off, the marker should return to the board when timber is ready.
3. Complete any two village requests. Do the fieldwork and contribute supplies. The well also needs blueprint authorization, placement and construction. Discover the neighbouring village and map a walking route between stables. Use Journal → Trade for both deliveries, crafting the equipment at the blacksmith. The improvements and partnership can happen in either order.
4. **A Lasting Trade Network** requires one local repair or preventive commission and one repeat partner delivery. Try both paying locals to resolve an incident and sending a crew on separate runs. Check that the chapter pays 75 coins and 2 prestige once, even after reloading. Compare the quoted payout with Rewards received after the horse returns.
5. **Beyond the Old Road** accepts a successful ruins expedition, securing occupied woods, or Deep extract at depth 2 or deeper without a collapse. A shallow mine should suggest Deepen mine first. Earlier qualifying reports count, so this chapter may already be complete.
6. **The Next Name on the Board** asks an experienced adventurer to draft a job for someone else to lead. Collect a successful report. Check both names in the epilogue and confirm that the board stays available.

## Later chapter shortcuts

Use **Pause → Checkpoints → Development checkpoints** in a debug build.
Auto-collect is off in these saves.

- **09** starts after the repeat delivery. Maintain the spring, collect the report and check for 75 coins and 2 prestige from the chapter. Reload a personal save to check that the grant stays paid.
- **Alt · Local disruption** starts before the repair decision. **Alt · Protected spring** shows the preventive result after eight seconds of unpaused play if you leave the spring alone.
- **10** lets you post a survey. **Alt · Expedition report** skips the travel. Collect the survey and look for the expedition leader at the board.
- **11** starts before drafting. **12** starts with the completed draft ready to collect. Compare the mentor and lead in the journal with the names on the report.
- **13** starts after the handover. Ask the successor for another draft and check that the original ending remains in the journal.

## Preventive work

1. Use the journal to find maintenance before a disruption. Confirm that opening
   the job leaves the site unchanged. Maintain a fresh spring for one protected
   draw, or protect the intake for three. Check the crew and remaining draws
   after saving and loading.
2. With the incident timer near zero, compare a braced mine with an unbraced
   mine. At 10 stewardship and one hazard, only the braced mine should avoid
   the disruption. At zero hazard both should. Check the resident's report,
   unchanged uses and single prestige reward after reloading.
3. Secure an occupied forest and collect the report. Send another crew to delve
   into surveyed ruins. Check that the preview and return name the trailblazers,
   that the expedition belongs to the new crew and that the trail survives a reload.

## Optional progression

- Train an idle packhorse after the opening chapter for 100 coins with 10 reputation. Capacity rises from 8 to 12 and speed from 2.2 to 2.7. Partner orders rotate between provisions, workshop stock and water supplies. Reputation and local influence improve payments by up to 20%.
- Build a wharf at level 2. It should stay visible after construction and after reloading. At level 3, check that guild crews can reach sites by boat. Packhorse trade still requires a walking route.

## Managing work

Commission offers show wages, the selling value of consumed supplies, conditional service income, worker readiness and the pay needed to attract an uninterested eligible worker. Timing separates travel, work and recovery; estimates can change with injuries or routes. Optional support reserves another profession, changes danger weighting and can make an order wait.

Repeat last order on Guild commissions reuses its site, pay, rank and support while checking and reserving costs again. Completed site cards also offer repetition. An unavailable site or insufficient supplies blocks posting rather than bypassing the normal lifecycle.

Journal → Commissions lists work that needs attention. Test collecting a reward with auto-collect off, opening a commission waiting for crew, and jumping to Trade for a blocked shipment. Each entry should clear when its issue is resolved.

Look for Alchemist’s field trial at mapped woods. Collect the two samples, then compare the commission recovery estimate with the restorative salve and the scouting radius with the surveyor’s draught. Cancel a prepared order before departure to check the refund, then save and resume an order after departure.

The blacksmith accepts quantity 1–99 with eight orders maximum. Ingredients reserve immediately; cancellation refunds unfinished work. Watch active progress, change recipes while it runs and save with work queued.

Prestige funds projects. Recruitment standing preserves the highest reached prestige balance, so spending prestige never removes earned candidate rank access. Reputation improves established-partner pay and unlocks carrier training. Bookkeeping-only regional metrics are not prominent progression bars.

## Personalities and village activity

1. Compare two recruits of the same profession. Check their traits before
   hiring and after reloading. The details page should explain each trait.
2. Let the guide finish the first posting before expecting village activity.
   Watch a pair leave the hall, stop apart and face each other. Chat near
   the speaker and check the other adventurer's name. Wait for both to return.
3. While a visitor is out, post work they qualify for. Check the crew tooltip,
   wage and departure. The visit should yield without delaying the commission.
   Try a supported job with a rank F lead and a request from a resident.
4. Compare the tavern at dusk with daytime activity. Check visits to the well,
   pantry and workshop after each improvement and the market after partnership.
   Load a save made during a visit and check that no ghost prompt remains.

## Returning residents and guild mentors

1. Compare Village improved and Chapter complete at the board. After the opening,
   each finished improvement should unlock one resident request. Finish the third
   improvement later and check that only its resident announces a new request.
2. Arrange fresh work from a request. Try once with the original lead available
   and once with them away. Check the credited crew, hand in the supplies, then
   reload. The reply should remain in the journal and the payment should occur once.
3. Reach the handover. Review the draft with the author at the board or from the
   journal. Post it, speak to the author by the gate, then collect the crew's report.
   The author should still accept unrelated work when eligible.
4. After the ending, let the successful lead offer another job. Cancel and retry,
   then collect it. Check the original handover and newest crew in the journal
   after loading. Ignoring further drafts should leave the ending complete.

## Save workflow

Start a new world from the title screen or use Continue to resume the newest valid save. Save & Quit from Pause and check that Continue restores in-progress work. In an isolated profile, check that a damaged newer save leaves the previous valid save available.

Use named manual slots, F5 quick save and F9 quick load. Pause → Checkpoints exposes autosave settings, saved versions and backup recovery. Autosaves rotate five slots every five unpaused minutes by default. Eight prior versions of overwritten slots are kept. Loading first preserves the current ready world in Before rollback.

Check successive crop cycles, repeated cancellations, save/load mid-order and shipment recall. The next crop must retain its own full water window. Closing any window must not stop work. Notice whether required actions, waiting reasons, income and longer-term goals are understandable without consulting the code.

There is no bundled automated test suite. Inspect the game directly with development checkpoints and isolated user data.

## Player feedback and bug reports

1. Create a public Helpdesk project in [YouTrack Cloud](https://www.jetbrains.com/youtrack/helpdesk/). The free tier supports three support agents and unlimited reporters.
2. In the project settings, open **Channels → Online Forms**. Use the default form or create one with a **Bug / Feedback** category. For bugs, ask for the game version, platform, steps to reproduce, and what the player expected to happen. [YouTrack online forms](https://www.jetbrains.com/help/youtrack/cloud/helpdesk-online-forms.html)
3. Copy the form's **Direct link** into `youtrack_form_url` under `[player_reporting]` in `project.godot`. Use the public HTTPS link. **Feedback & Bug Reports** appears on the title and pause menus when configured.
4. Open the form from both menus. Use a signed-out browser to confirm a player can submit with an email address, then confirm the ticket appears in Helpdesk. Players choose what they include in the form.
