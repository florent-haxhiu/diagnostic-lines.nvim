-- Turn the diagnostics of ONE source line into `virt_lines` rows.
-- Pure: no vim.api calls (ADR-0003). The "architect's floor plan":
-- it decides what goes where; `render` does the building.
--
--   local x = foo(bar, baz)
--             │   └──── W: unused local 'bar'
--             └──────── E: undefined global 'foo'
local wrap = require("diagnostic-lines.wrap")

local M = {}

---@class DiagnosticLines.Item
---@field col integer       0-based DISPLAY column on the source line
---@field severity integer  vim.diagnostic.severity (1..4)
---@field message string    already formatted; may contain "\n"

---@alias DiagnosticLines.Chunk { [1]: string, [2]: string? }
---@alias DiagnosticLines.Row DiagnosticLines.Chunk[]

M.HL = {
  "DiagnosticVirtualLinesError",
  "DiagnosticVirtualLinesWarn",
  "DiagnosticVirtualLinesInfo",
  "DiagnosticVirtualLinesHint",
}

M.PREFIX = { "E", "W", "I", "H" }

--- Below this many columns of space for the message, don't wrap.
M.MIN_WRAP_WIDTH = 10

local VERTICAL, CORNER, TEE, ARM = "│", "└", "├", "─"
local ELBOW, JOIN, ELBOW_END = "┌", "┴", "┘"

--- Distance from the rightmost column to the severity prefix:
--- corner + 4 arm + 1 space.
local PREFIX_OFFSET = 6
--- Width of "E: ".
local PREFIX_WIDTH = 3
--- Prefix column when every diagnostic is far-right: elbow at column 0,
--- then a space.
local MIN_PREFIX_COL = 2

--- Rightmost column first, then most severe first; input order breaks ties.
---@param items DiagnosticLines.Item[]
---@return DiagnosticLines.Item[]
local function sort_items(items)
  local indexed = {}
  for i, item in ipairs(items) do
    indexed[i] = { item = item, index = i }
  end
  table.sort(indexed, function(a, b)
    if a.item.col ~= b.item.col then
      return a.item.col > b.item.col
    end
    if a.item.severity ~= b.item.severity then
      return a.item.severity < b.item.severity
    end
    return a.index < b.index
  end)
  local sorted = {}
  for i, entry in ipairs(indexed) do
    sorted[i] = entry.item
  end
  return sorted
end

--- Append text to a row, merging into the previous chunk when the
--- highlight matches (keeps rows short; spaces have no highlight).
---@param row DiagnosticLines.Row
---@param text string
---@param hl string|nil
local function push(row, text, hl)
  local last = row[#row]
  if last and last[2] == hl then
    last[1] = last[1] .. text
  else
    row[#row + 1] = { text, hl }
  end
end

--- Columns that still need a `│` because a later item lives there,
--- mapped to that item's highlight (the first later item wins).
---@param sorted DiagnosticLines.Item[]
---@param k integer
---@return table<integer, string>
local function pending_after(sorted, k)
  local pending = {}
  for j = #sorted, k + 1, -1 do
    pending[sorted[j].col] = M.HL[sorted[j].severity]
  end
  return pending
end

--- Fill columns [0, upto) with spaces and pending connectors.
---@param row DiagnosticLines.Row
---@param pending table<integer, string>
---@param upto integer
local function gutter(row, pending, upto)
  for col = 0, upto - 1 do
    local hl = pending[col]
    push(row, hl and VERTICAL or " ", hl)
  end
end

--- Column where every message's severity prefix starts. Normally just
--- right of the rightmost diagnostic; when that would leave under
--- MIN_WRAP_WIDTH for the text, it's capped to just right of the
--- rightmost diagnostic that does leave room (spec §8.6).
---@param sorted DiagnosticLines.Item[] rightmost first
---@param width integer|nil
---@return integer
local function prefix_column(sorted, width)
  local ideal = sorted[1].col + PREFIX_OFFSET
  if not width then
    return ideal
  end
  local last_fitting = width - M.MIN_WRAP_WIDTH - PREFIX_WIDTH - PREFIX_OFFSET
  if sorted[1].col <= last_fitting or last_fitting < 0 then
    return ideal
  end
  for _, item in ipairs(sorted) do
    if item.col <= last_fitting then
      return item.col + PREFIX_OFFSET
    end
  end
  return MIN_PREFIX_COL
end

--- Split into far-right items (right of where the arms end, so they
--- need the elbow) and near items (normal shape). A near item sitting
--- exactly at the elbow's corner joins the far group when there is one.
---@param sorted DiagnosticLines.Item[]
---@param corner_col integer
---@return DiagnosticLines.Item[] far, DiagnosticLines.Item[] near
local function split_far(sorted, corner_col)
  local has_far = sorted[1].col > corner_col
  local far, near = {}, {}
  for _, item in ipairs(sorted) do
    if has_far and item.col >= corner_col then
      far[#far + 1] = item
    else
      near[#near + 1] = item
    end
  end
  return far, near
end

--- The row that routes far-right diagnostics back to the message column:
---   │   ┌─────────┴────┘
---@param far DiagnosticLines.Item[]
---@param pending table<integer, string> near columns still to draw
---@param corner_col integer
---@return DiagnosticLines.Row
local function elbow_row(far, pending, corner_col)
  local line_hl = M.HL[far[1].severity]
  local marks = {} -- column → highlight of its most severe far item
  for i = #far, 1, -1 do
    marks[far[i].col] = M.HL[far[i].severity]
  end

  local row = {}
  gutter(row, pending, corner_col)
  push(row, marks[corner_col] and TEE or ELBOW, marks[corner_col] or line_hl)
  for col = corner_col + 1, far[1].col do
    if marks[col] then
      push(row, col == far[1].col and ELBOW_END or JOIN, marks[col])
    else
      push(row, ARM, line_hl)
    end
  end
  return row
end

---@param items DiagnosticLines.Item[]
---@param width integer|nil Window text-area width; nil = don't wrap.
---@return DiagnosticLines.Row[]
function M.build(items, width)
  if #items == 0 then
    return {}
  end

  local sorted = sort_items(items)
  local prefix_col = prefix_column(sorted, width)
  local text_col = prefix_col + PREFIX_WIDTH
  local corner_col = prefix_col - 2

  -- Every message starts at text_col, so they all share one wrap width.
  local available = width and (width - text_col)
  local wrap_width = (available and available >= M.MIN_WRAP_WIDTH) and available or nil

  local far, near = split_far(sorted, corner_col)
  local rows = {}

  -- Far-right diagnostics: one elbow, then their messages stacked under
  -- its corner, connected by ├ while more follow.
  if #far > 0 then
    local near_pending = pending_after(near, 0)
    rows[#rows + 1] = elbow_row(far, near_pending, corner_col)

    for k, item in ipairs(far) do
      local hl = M.HL[item.severity]
      local more = far[k + 1]
      local pending = vim.deepcopy(near_pending)
      pending[corner_col] = more and M.HL[more.severity] or nil
      local lines = wrap.wrap(item.message, wrap_width)

      local first = {}
      gutter(first, near_pending, corner_col)
      push(first, more and TEE or CORNER, hl)
      push(first, " ", nil)
      push(first, M.PREFIX[item.severity] .. ": " .. lines[1], hl)
      rows[#rows + 1] = first

      for i = 2, #lines do
        local continuation = {}
        gutter(continuation, pending, text_col)
        push(continuation, lines[i], hl)
        rows[#rows + 1] = continuation
      end
    end
  end

  for k, item in ipairs(near) do
    local hl = M.HL[item.severity]
    local pending = pending_after(near, k)
    local lines = wrap.wrap(item.message, wrap_width)

    local first = {}
    gutter(first, pending, item.col)
    push(first, pending[item.col] and TEE or CORNER, hl)
    push(first, ARM:rep(prefix_col - item.col - 2), hl)
    push(first, " ", nil)
    push(first, M.PREFIX[item.severity] .. ": " .. lines[1], hl)
    rows[#rows + 1] = first

    for i = 2, #lines do
      local continuation = {}
      gutter(continuation, pending, text_col)
      push(continuation, lines[i], hl)
      rows[#rows + 1] = continuation
    end
  end

  return rows
end

return M
