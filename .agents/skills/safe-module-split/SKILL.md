---
name: safe-module-split
description: Safely decomposes oversized Dart files (> 700 lines) in InkNotes into modular sub-files (<= 450 lines) with zero behavioral change, characterization tests first, and step-by-step human review gates.
---

# Safe Module Split Protocol

Use this skill whenever breaking down a large file in `lib/` (e.g. `manifest_sync_engine.dart`, `inkpack_service.dart`, `page_objects.dart`, `latex_engine.dart`, `settings_dialog.dart`).

## Strict Rules
- **Pure refactor only:** NEVER mix bugfixes, new features, or behavior changes into a structural split PR.
- **No silent regressions:** Preserve public APIs (use a thin facade or barrel export in the original file during transition if many callers depend on it).
- **One module per step:** Extract one cohesive responsibility at a time and verify tests after every extraction.

## Phase 1: Audit & Dependency Map (Read-Only)
1. Read the target file and list:
   - Total line count and top-level symbols (classes, functions, private helpers).
   - All incoming imports across `lib/` and `test/`.
   - Any cross-feature dependencies (especially `library`/`sync` importing `editor`).
2. Identify existing tests covering this file.

## Phase 2: Safety Net Verification
1. Run all tests touching the target file and record the baseline pass result.
2. If critical public behaviors lack test coverage, **write characterization tests first** and commit them separately BEFORE moving any production code.

## Phase 3: Split Blueprint (STOP FOR APPROVAL)
Present a concise extraction plan with:
- Exact new file paths and single responsibility for each (each target <= 450 lines).
- Whether the original file becomes a facade/coordinator or barrel export.
- Ordered sequence of extraction steps (lowest-coupling helpers first, orchestrator last).

**STOP here and wait for explicit user approval before editing production files.**

## Phase 4: Incremental Extraction Loop
For each planned sub-module:
1. Create the new file and move only the scoped symbols.
2. Keep visibility tight (avoid exposing internals unnecessarily; use `part` only when tightly coupled state makes separate libraries worse—prefer clean classes with explicit dependencies).
3. Update imports in the original file (and callers if breaking a cross-feature cycle).
4. Run `flutter analyze` and the targeted test suite immediately.
5. Summarize the step diff size and status, then proceed to the next extraction (or pause if requested).

## Phase 5: Final Verification
1. Verify all resulting files are <= 450 lines (or explain any justified exception).
2. Confirm no dead code, unused imports, or duplicate helpers remain.
3. Invoke the `ink-quality-gate` skill before concluding.