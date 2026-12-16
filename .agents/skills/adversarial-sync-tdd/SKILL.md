---
name: adversarial-sync-tdd
description: Test-first workflow for fixing sync, .inkpack, and storage edge cases (concurrent syncs, corrupted sync_state.json, page reordering, interrupted tombstones, retry/backoff, streaming I/O) while preserving InkNotes' never-lose-data invariant.
---

# Adversarial Sync & Storage TDD Workflow

Use this skill for every reliability or concurrency fix in `lib/features/sync/` and `lib/features/library/data/`.

## Invariants to Preserve
- Never lose user ink, PDFs, or page objects under partial failure, crash, or clock skew.
- Never upload or sync `.sqlite` files.
- Never log secrets, OAuth tokens, or unredacted local user paths.
- Never make background HTTP calls outside explicit user-triggered actions.

## Step 1: Red Test First (One Scenario at a Time)
1. Select **one** adverse scenario (e.g. concurrent sync with stale ETag, corrupted `sync_state.json`, interrupted tombstone deletion, 429/5xx retry on Drive, bilateral A<->B convergence after conflict, page reorder sync).
2. Write a deterministic unit/scenario test in the appropriate domain test file under `test/features/sync/` using local fakes/mock HTTP servers.
3. Run the new test and **confirm it fails for the expected reason**. Report the failure output before changing production code.

## Step 2: Minimal Safe Implementation
1. Implement the minimal fix in production code adhering to `AGENTS.md` (no RAM buffering > 5 MB, structured metadata instead of hardcoded strings, errors routed to `LocalLogService`).
2. If the target file is > 700 lines, extract the new logic (e.g. lock/ETag guard, quarantine handler, conflict metadata) into a dedicated helper class/file instead of bloating the monolith.

## Step 3: Green & Convergence Verification
1. Re-run the new test and verify it passes.
2. Run the entire sync test suite:
   - `flutter test test/features/m18_offline_sync_test.dart test/features/m18_5_drive_and_updates_test.dart test/features/ux_and_tombstone_sync_test.dart test/features/webdav_sync_provider_test.dart test/features/sync/`
3. Verify bilateral convergence (Device A syncs -> Device B syncs -> Device A syncs again -> both converge with zero data loss).
4. Invoke the `ink-quality-gate` skill before committing.