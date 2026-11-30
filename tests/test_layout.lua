local h = require("tests.helpers")
local eq, rows_text, hl_at = h.eq, h.rows_text, h.hl_at
local layout = require("diagnostic-lines.layout")

local ERROR, WARN, HINT = 1, 2, 4

local T = MiniTest.new_set()

T["build()"] = MiniTest.new_set()

T["build()"]["no items gives no rows"] = function()
  eq(layout.build({}, nil), {})
end

T["build()"]["single diagnostic"] = function()
  eq(rows_text(layout.build({ { col = 4, severity = ERROR, message = "boom" } })), {
    "    └──── E: boom",
  })
end

T["build()"]["two columns: rightmost first, connector for the left one"] = function()
  local rows = layout.build({
    { col = 10, severity = ERROR, message = "undefined global 'foo'" },
    { col = 14, severity = WARN, message = "unused local 'bar'" },
  })
  eq(rows_text(rows), {
    "          │   └──── W: unused local 'bar'",
    "          └──────── E: undefined global 'foo'",
  })
  eq(hl_at(rows[1], 10), "DiagnosticVirtualLinesError")
  eq(hl_at(rows[1], 14), "DiagnosticVirtualLinesWarn")
  eq(hl_at(rows[1], 9), nil)
end

T["build()"]["same column stacks most severe first"] = function()
  eq(
    rows_text(layout.build({
      { col = 4, severity = WARN, message = "a" },
      { col = 4, severity = ERROR, message = "b" },
    })),
    { "    ├──── E: b", "    └──── W: a" }
  )
end

T["build()"]["multi-line message keeps pending connectors"] = function()
  eq(
    rows_text(layout.build({
      { col = 0, severity = ERROR, message = "x" },
      { col = 2, severity = ERROR, message = "first\nsecond" },
    })),
    { "│ └──── E: first", "│          second", "└────── E: x" }
  )
end

T["build()"]["empty message still gets a prefix"] = function()
  eq(rows_text(layout.build({ { col = 0, severity = HINT, message = "" } })), { "└──── H: " })
end

T["build() wrapping"] = MiniTest.new_set()

T["build() wrapping"]["wraps to the space left after the prefix"] = function()
  -- text starts at column 9, so width 19 leaves exactly MIN_WRAP_WIDTH (10)
  eq(rows_text(layout.build({ { col = 0, severity = ERROR, message = "aaa bbb ccc ddd" } }, 19)), {
    "└──── E: aaa bbb",
    "         ccc ddd",
  })
end

T["build() wrapping"]["does not wrap below MIN_WRAP_WIDTH"] = function()
  eq(rows_text(layout.build({ { col = 0, severity = ERROR, message = "aaa bbb ccc ddd" } }, 18)), {
    "└──── E: aaa bbb ccc ddd",
  })
  eq(rows_text(layout.build({ { col = 0, severity = ERROR, message = "aaa bbb ccc ddd" } }, 15)), {
    "└──── E: aaa bbb ccc ddd",
  })
end

T["build() wrapping"]["pending connectors continue through wrapped lines"] = function()
  eq(
    rows_text(layout.build({
      { col = 10, severity = ERROR, message = "undefined global 'foo'" },
      {
        col = 14,
        severity = WARN,
        message = "this is a very long message that would otherwise run off the edge of the window",
      },
    }, 63)),
    {
      "          │   └──── W: this is a very long message that would",
      "          │            otherwise run off the edge of the window",
      "          └──────── E: undefined global 'foo'",
    }
  )
end

T["build() far-right"] = MiniTest.new_set()

local INFO = 3

T["build() far-right"]["elbow routes a far-right diagnostic back (spec §8.6)"] = function()
  local rows = layout.build({
    { col = 8, severity = ERROR, message = "unused local 'result'" },
    { col = 56, severity = HINT, message = "trailing whitespace" },
  }, 60)
  eq(rows_text(rows), {
    "        │   ┌" .. ("─"):rep(43) .. "┘",
    "        │   └ H: trailing whitespace",
    "        └──── E: unused local 'result'",
  })
  eq(hl_at(rows[1], 8), "DiagnosticVirtualLinesError")
  eq(hl_at(rows[1], 12), "DiagnosticVirtualLinesHint")
  eq(hl_at(rows[1], 56), "DiagnosticVirtualLinesHint")
end

T["build() far-right"]["only a far item, past the window edge"] = function()
  eq(rows_text(layout.build({ { col = 71, severity = ERROR, message = "boom" } }, 40)), {
    "┌" .. ("─"):rep(70) .. "┘",
    "└ E: boom",
  })
end

T["build() far-right"]["several far columns share one elbow"] = function()
  local rows = layout.build({
    { col = 0, severity = ERROR, message = "c" },
    { col = 50, severity = WARN, message = "a" },
    { col = 56, severity = HINT, message = "b" },
  }, 60)
  eq(rows_text(rows), {
    "│   ┌" .. ("─"):rep(45) .. "┴" .. ("─"):rep(5) .. "┘",
    "│   ├ H: b",
    "│   └ W: a",
    "└──── E: c",
  })
  eq(hl_at(rows[1], 50), "DiagnosticVirtualLinesWarn")
end

T["build() far-right"]["multi-line far message keeps the chain connected"] = function()
  eq(
    rows_text(layout.build({
      { col = 0, severity = ERROR, message = "c" },
      { col = 50, severity = WARN, message = "a" },
      { col = 56, severity = HINT, message = "b1\nb2" },
    }, 60)),
    {
      "│   ┌" .. ("─"):rep(45) .. "┴" .. ("─"):rep(5) .. "┘",
      "│   ├ H: b1",
      "│   │    b2",
      "│   └ W: a",
      "└──── E: c",
    }
  )
end

T["build() far-right"]["far items at the same column stack under one corner"] = function()
  eq(
    rows_text(layout.build({
      { col = 56, severity = HINT, message = "y" },
      { col = 56, severity = ERROR, message = "x" },
    }, 60)),
    { "┌" .. ("─"):rep(55) .. "┘", "├ E: x", "└ H: y" }
  )
end

T["build() far-right"]["near the cap, arms get shorter instead"] = function()
  eq(
    rows_text(layout.build({
      { col = 40, severity = ERROR, message = "x" },
      { col = 44, severity = WARN, message = "y" },
    }, 60)),
    { (" "):rep(40) .. "│   └ W: y", (" "):rep(40) .. "└──── E: x" }
  )
end

T["build() far-right"]["a diagnostic right where the elbow starts joins it"] = function()
  eq(
    rows_text(layout.build({
      { col = 37, severity = ERROR, message = "a" },
      { col = 41, severity = WARN, message = "b" },
      { col = 45, severity = INFO, message = "c" },
      { col = 56, severity = HINT, message = "d" },
    }, 60)),
    {
      (" "):rep(37) .. "│   │   ├" .. ("─"):rep(10) .. "┘",
      (" "):rep(37) .. "│   │   ├ H: d",
      (" "):rep(37) .. "│   │   └ I: c",
      (" "):rep(37) .. "│   └──── W: b",
      (" "):rep(37) .. "└──────── E: a",
    }
  )
end

T["build() far-right"]["far messages still wrap"] = function()
  local rows = layout.build({
    { col = 56, severity = INFO, message = "aaaa bbbb cccc dddd eeee ffff gggg hhhh iiii jjjj kkkk llll" },
  }, 60)
  for _, text in ipairs(rows_text(rows)) do
    if text:find("^[└ ]") then
      eq(vim.fn.strdisplaywidth(text) <= 60, true)
    end
  end
  eq(#rows > 2, true)
end

return T
