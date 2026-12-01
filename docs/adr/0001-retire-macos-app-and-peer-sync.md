# 0001 — Retire the macOS app and peer-to-peer replication

- **Status:** Accepted
- **Date:** 2026-11-30

## Context

Tempo shipped a Flutter macOS app alongside Android and Wear OS. The Mac was
never a writer: `main.dart` branched into a read-replica mode with no
`DayRecorder`, CSV exporter, backup scheduler, or watch sync. Every label was
queued as an intent and applied by the phone. Without a paired Android phone the
Mac app had no data and could not record anything.

The Mac's advertised Quick Popover was also dead code: `QuickPopoverView` was
never mounted by the macOS runner or `TempoApp`. The live Mac surface was the
menu-bar elapsed-time readout, a global hotkey, and a second window rendering
the phone's Dashboard. Catalog editing and imports on the Mac wrote straight to
the local replica, so those changes never reached the phone.

The target carried real, recurring cost: a native target and ~1.4k lines of
Mac-only Dart, a 40-minute macOS CI job on every PR, a 95-line release job that
built and packaged a DMG/ZIP on every tag, and repeated Mac-only signing,
entitlement, and pairing fixes. There was no macOS store listing or
notarization, and release download counts were indistinguishable from one
download per release. The peer-replication subsystem (client, listener, pairing,
discovery, intent queue, bootstrap) existed only to serve the Mac.

## Decision

Remove the macOS app and the peer-to-peer replication subsystem. Tempo targets
Android and Wear OS. The local MCP server remains a pure-Dart CLI that runs on a
computer, including macOS, independently of the Flutter app.

Keep the historical database tables (`changes`, `sync_peers`,
`processed_intents`, `watch_watermarks`) and their migrations so existing stores
continue to open. `processed_intents` and `log_epoch` stay because Wear OS uses
them for action-idempotency.

## Consequences

- Less surface to build, sign, release, and test; CI no longer needs a macOS
  runner.
- No second-screen labeling or menu-bar readout. The phone and watch are the
  only capture surfaces.
- The documented product narrows from Android + macOS + watch to Android +
  watch, and the P2P sync design is superseded.
- `Drive` export/backup, deep links, and the MCP CLI are unaffected.
- The change feed (`changes`) and tombstones still exist in the schema and are
  still written on mutations; they have no reader after this decision. Removing
  them is a separate, riskier data-layer change and is intentionally out of
  scope here.
