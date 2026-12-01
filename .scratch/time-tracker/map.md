## Destination

A locked product and technical architecture specification (`PRODUCT.md`, `CONTEXT.md`, IPC/API contracts, and synced storage model) along with a sequenced, unblocked backlog of implementation tickets on the local markdown issue tracker, ready for autonomous build runs.

## Notes

> **Retired 2026-11-30:** the macOS app (Phase 3, decision 05) and peer
> replication were removed. See
> [`docs/adr/0001-retire-macos-app-and-peer-sync.md`](../../docs/adr/0001-retire-macos-app-and-peer-sync.md).
> The decision entries below are kept as history.

- Domain: Offline-first multi-platform time tracking with Simple Time Tracker parity, frictionless 1-tap logging, Wear OS tiles/complications, peer app interoperability (`bnpb`, `ActivityWatchSync`, `workout-planner`), and private AI analytics via MCP.
- Platforms: Flutter (Android) + Native Jetpack Compose for Wear OS (Pixel Watch) + Local stdio MCP server (macOS).
- Standing preferences: 100% private and local-first, zero mandatory cloud accounts, live continuous CSV export for `bnpb`, deterministic PII sanitization for LLM queries.
- Skills to consult: `wayfinder`, `domain-modeling`, `grilling`, `research`.

## Decisions so far

- [01: Wearable Data Layer Sync Protocol](issues/01-research-wearable-data-layer-sync.md): Adopt `DataClient` (with `setUrgent()`) as the replicated state store and offline buffer; anchor timestamps (`startedAtEpochMs`) eliminate polling and preserve watch battery life across Compose, ProtoLayout Tiles, and Complications.
- [02: STT CSV & BNPB Compatibility](issues/02-research-stt-csv-and-bnpb-compatibility.md): Enforce strict 8-column Simple Time Tracker CSV parity (`activity name,time started,time ended,comment,categories,record tags,duration,duration minutes`), `yyyy-MM-dd HH:mm:ss` timestamps, `", "` multi-tag joins, `"Contact"` tag filtering, ADR-0005 name markers (`w/`, `with `), and continuous atomic Write-Flush-Rename exports to prevent partial read corruption.
- [03: SQLite Schema and Timer State Machine](issues/03-local-sqlite-schema-and-state-machine.md): Normalized relational schema with monotonic UTC epoch arithmetic, 60-second heartbeat crash recovery, strict single-active-timer semantics via atomic `SWITCH`, and dedicated `tombstones` table for sync hygiene.
- [04: Wear OS UI, Tile, and Complication Spec](issues/04-wear-os-ui-and-tile-spec.md): Eliminate discovery friction via watch-face complication shortcuts and a 3-slot smart tile; protect against false touches using a 3s Undo window and 600ms hold-to-stop; prevent notification suppression via Action-and-Exit auto-finishing.
- [05: Desktop macOS Menu Bar & OS Automation](issues/05-desktop-macos-menu-bar-and-automation-spec.md): Low-profile `NSStatusItem` displaying active time; keyboard-navigable Quick Popover with `1`-`9` hotkeys; universal `timetracker://` deep link bus for peer apps (`bnpb`), Raycast, macOS Shortcuts, and Android Tasker intents.
- [06: MCP Server Tools and Privacy Guardrails](issues/06-mcp-server-tools-and-privacy-guardrails-spec.md): Offline stdio MCP CLI on macOS connecting directly to SQLite; deterministic `PIISanitizer` redacting contact names following `w/` and `with ` with anonymous tokens; rich analytical tools with write operations disabled by default.
- [07: Author Product and Architecture Specification](issues/07-author-product-and-architecture-spec.md): Destination reached; finalized canonical `PRODUCT.md`, locked domain in `CONTEXT.md`, and generated a sequenced 15-ticket implementation backlog across 5 phases.

- [08: Retrospective Day Record & Color Blocks Dashboard](specs/08-retrospective-day-record-and-color-blocks-dashboard.md): Tempo becomes a plain, continuous midnight-to-midnight record — an always-running Lap labeled after the fact, no pause/stop/GuardedStop, Untracked Records, Boundary edits, MidnightSplit, start/end IANA zones; phone dashboard is design D (Color Blocks). Status: ready-for-agent.
- [09: Voice-Assisted Activity Filtering](../../docs/designs/voice_assisted_activity_filtering.md): A modal-sheet typed Activity filter with a platform speech hand-off (`ACTION_RECOGNIZE_SPEECH`, no `RECORD_AUDIO`), Android-only, gated on a 49-Activity catalog. Status: proposed.

## Not yet specified

- **Calendar timeline overlay**: Ingesting device calendar events alongside tracked records (similar to `auto-vol`).
- **Direct legacy STT SQLite migration**: Automated import tool for historical SQLite databases from existing Simple Time Tracker installations.

## Out of scope

- Multi-tenant cloud backends, subscription servers, or centralized user account infrastructure.
- Web browser client (strictly native Android, Pixel Watch OS, and macOS).
- Third-party remote tracking or telemetry servers.
