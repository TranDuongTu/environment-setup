-- Vertical source rail for Neo-tree: a 3-column split on the left edge of the
-- sidebar showing one icon per source, active row highlighted. Replaces the
-- horizontal winbar source_selector (which only renders horizontally).
-- Driven entirely by Neo-tree events, so it follows source switches, tree
-- open/close, and tab layout changes. Rows pick their icon from each source's
-- own display_name, so glyphs stay in sync with the plugin's defaults.
local M = {}

local ns = vim.api.nvim_create_namespace("neo-tree-rail")
-- tabid -> rail window id (exposed for tests/debugging)
local rails = {}
M._ns = ns

local rail_buf = vim.api.nvim_create_buf(false, true)
vim.bo[rail_buf].buflisted = false
-- The rail is chrome, not an editor surface: stop it from leaking into
-- buffers/marks/session state as if the user had visited a real buffer.
vim.bo[rail_buf].swapfile = false
vim.bo[rail_buf].bufhidden = "hide"

-- Icon lookup: first chunk of the source's display_name (e.g. " 󰉓 Files "
-- -> 󰉓), which Neo-tree ships for every built-in source. Falls back to the
-- source name for external sources without a display_name.
local source_label = function(source_name)
  local cfg = require("neo-tree").config[source_name] or {}
  for part in (cfg.display_name or source_name):gmatch("%S+") do
    return part
  end
  return source_name:sub(1, 1)
end

local sources_list = function()
  return require("neo-tree").config.sources
end

local render = function(state)
  local rail = rails[state.tabid or 0]
  if not rail or not vim.api.nvim_win_is_valid(rail) then
    return
  end
  local buf = vim.api.nvim_win_get_buf(rail)
  local rows = {}
  for _, source in ipairs(sources_list()) do
    table.insert(rows, source_label(source) .. " ")
  end
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rows)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, source in ipairs(sources_list()) do
    local active = source == state.name
    vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
      end_row = i - 1,
      end_col = 0,
      hl_eol = true,
      hl_group = active and "NeoTreeTabActive" or "NeoTreeTabInactive",
    })
  end
end

local set_win_options = function(win)
  local opts = {
    ["winfixwidth"] = true,
    ["signcolumn"] = "no",
    ["foldcolumn"] = "0",
    ["number"] = false,
    ["relativenumber"] = false,
    ["cursorline"] = false,
    ["cursorcolumn"] = false,
    ["spell"] = false,
    ["wrap"] = false,
    ["winhighlight"] = "Normal:NeoTreeNormal,NormalNC:NeoTreeNormalNC,SignColumn:NeoTreeNormal",
  }
  for opt, val in pairs(opts) do
    vim.api.nvim_set_option_value(opt, val, { win = win })
  end
end

-- Switch the sidebar to the source on the cursor row. Native selector does
-- the same via its winbar click handler (source + position + focus).
M.switch = function()
  if vim.api.nvim_get_current_buf() ~= rail_buf then
    return
  end
  vim.wo.cursorline = false
  local source = sources_list()[vim.fn.line(".")]
  if not source then
    return
  end
  require("neo-tree.command").execute({
    source = source,
    position = "left",
    action = "focus",
  })
end

vim.keymap.set("n", "<LeftMouse>", function() M.switch() end, { buffer = rail_buf, nowait = true })
vim.keymap.set("n", "<CR>", function() M.switch() end, { buffer = rail_buf, nowait = true })
vim.keymap.set("n", "q", function()
  for _, win in pairs(rails) do
    if win == vim.api.nvim_get_current_win() then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
end, { buffer = rail_buf, nowait = true })

-- Called from the after_render handler: opens the rail on first sight of a
-- sidebar tree, then re-renders icons/highlight on every source switch.
M.update = function(state)
  if state.current_position ~= "left" then
    return
  end
  if not state.winid or not vim.api.nvim_win_is_valid(state.winid) then
    return
  end
  local tabid = state.tabid or 0
  local rail = rails[tabid]
  if not rail or not vim.api.nvim_win_is_valid(rail) then
    local ok, win = pcall(vim.api.nvim_open_win, rail_buf, false, {
      win = state.winid,
      split = "left",
      width = 3,
    })
    if not ok then
      return
    end
    rail = win
    rails[tabid] = win
    set_win_options(rail)
  end
  render(state)
end

-- Called from the neo_tree_window_after_close handler.
M.close = function(args)
  local rail = rails[args.tabid or 0]
  if rail then
    rails[args.tabid or 0] = nil
    pcall(vim.api.nvim_win_close, rail, true)
  end
end

-- tests/debugging: peek at the rail window registry
M._rails = rails

return M
