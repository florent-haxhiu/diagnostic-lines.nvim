# Far-right diagnostics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Messages stay readable when a diagnostic sits near (or past) the window's right edge, by capping the message column and routing an elbow connector back to it.

**Architecture:** A change to the pure `layout.build(items, width)` only. `handler` already passes the width; nothing else changes.

**Tech Stack:** Lua, mini.test.

**Spec:** `docs/superpowers/specs/2026-11-25-diagnostic-lines-design.md` §8.6 (amendment).

## Global Constraints

- `layout.lua` stays pure (no `vim.api`).
- Existing layout tests must pass unchanged. Behaviour only changes when a width is given and the old layout would leave under `MIN_WRAP_WIDTH` (10) for messages.
- New glyphs: `┌` (elbow start) and `┴` (an intermediate far-right column).

## Review Focus

1. Several far-right diagnostics at the **same** column: one `┘`, messages stacked.
2. A far-right diagnostic with a multi-line message: the `├` chain's `│` continues through its continuation rows.
3. Windows under 19 columns: old behaviour, no elbow.

---

### Task 1: Cap the message column; elbow for far-right diagnostics

**Files:**
- Modify: `lua/diagnostic-lines/layout.lua`, `tests/test_layout.lua`

**Interfaces:** `layout.build(items, width)`, with the same signature and return shape.

**Algorithm** (with a width; otherwise unchanged):
1. `T = width - MIN_WRAP_WIDTH - 9`, the largest column that still leaves 10 columns after `└──── E: `.
2. If `max_col <= T` or `T < 0`: the layout is exactly as before.
3. Otherwise, `base` = the largest item column `<= T` (none → no base).
   - `prefix_col` = `base + 6`, or `2` with no base.
   - `text_col` = `prefix_col + 3`.
4. **Far** items have `col > prefix_col - 2`. The rest are **near**: drawn as before using this `prefix_col`, with arm `prefix_col - col - 2` (which can be 0).
5. The far group is drawn first, as an elbow row:
   - gutter with near pending columns up to `prefix_col - 2`
   - `┌` at `prefix_col - 2`
   - `─` across, with `┴` at each far column and `┘` at the rightmost
   - all of it in the first far item's highlight, except each `┴`/`┘`, which takes its own item's highlight
6. Then one message per far item, in sorted order:
   - gutter (near pending columns)
   - at `prefix_col - 2`: `├` if more far items follow, else `└`
   - a space, then `PREFIX: text` at `prefix_col`
   - Continuation rows carry `│` at `prefix_col - 2` while more far items follow.
7. Then the near items, as before.

- [ ] **Step 1: Write failing tests** (width 60 unless noted):
  ```lua
  -- spec §8.6 sketch: near col 8 (E), far col 56 (H)
  { "        │   ┌" .. ("─"):rep(43) .. "┘",
    "        │   └ H: trailing whitespace",
    "        └──── E: unused local 'result'" }
  -- only a far item, past the edge (width 40, col 71)
  { "┌" .. ("─"):rep(70) .. "┘", "└ E: boom" }
  -- two far items (50 W "a", 56 H "b") + near col 0 (E "c")
  { "│   ┌" .. ("─"):rep(45) .. "┴" .. ("─"):rep(5) .. "┘",
    "│   ├ H: b", "│   └ W: a", "└──── E: c" }
  -- far multi-line keeps the ├ chain: same as above with b = "b1\nb2"
  { ..., "│   ├ H: b1", "│   │    b2", "│   └ W: a", ... }
  -- two far items at the same column (56: E "x", H "y"), no near
  { "┌" .. ("─"):rep(55) .. "┘", "├ E: x", "└ H: y" }
  -- shortened arm: near cols 40 (E "x") and 44 (W "y") → arm 0 for 44
  { (" "):rep(40) .. "│   └ W: y", (" "):rep(40) .. "└──── E: x" }
  -- under 19 columns: unchanged (existing "does not wrap below MIN" tests)
  ```
- [ ] **Step 2: Run** `make test FILE=tests/test_layout.lua`. Expected: the new cases FAIL; existing cases pass.
- [ ] **Step 3: Implement** in `layout.lua`.
- [ ] **Step 4: Run** `make test`. Expected: `Fails (0)`.
- [ ] **Step 5: Screenshot check** of the §8.6 sketch in a child Neovim.
- [ ] **Step 6: Commit** `feat: route far-right diagnostics back to a capped message column`, then update the README/help "Very narrow windows" text on PR #5.
