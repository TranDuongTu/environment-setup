return {
  {
    "nvim-tree/nvim-web-devicons",
    config = function()
      -- Nerd Fonts have no protobuf glyph and nvim-web-devicons ships no proto
      -- entry, so Neo-tree falls back to its plain "*" file icon. Register
      -- custom icons: 󰏓 is nf-md-package (U+F03D3) — box = proto buffers.
      require("nvim-web-devicons").set_icon({
        ["proto"]         = { icon = "󰏓", color = "#e8863c", cterm_color = "173", name = "Proto" },
        ["buf.yaml"]      = { icon = "󰏓", color = "#58a6ff", cterm_color = "75",  name = "BufYaml" },
        ["buf.gen.yaml"]  = { icon = "󰏓", color = "#58a6ff", cterm_color = "75",  name = "BufGenYaml" },
        ["buf.policy.yaml"] = { icon = "󰏓", color = "#58a6ff", cterm_color = "75", name = "BufPolicyYaml" },
        ["buf.lock"]      = { icon = "󰏓", color = "#58a6ff", cterm_color = "75",  name = "BufLock" },
      })
    end,
  },
  {
    "nvim-neo-tree/neo-tree.nvim",
    branch = "v3.x",
    dependencies = {
      "nvim-lua/plenary.nvim",
      "nvim-tree/nvim-web-devicons",
      "MunifTanjim/nui.nvim",
    },
    opts = {
      -- Needed because Neo-tree's setup drops any selector/rail entry whose
      -- source isn't in this top-level list (defaults omit document_symbols).
      sources = {
        "filesystem",
        "buffers",
        "git_status",
        "document_symbols",
      },
      -- Vertical source rail: 3-column split with one icon per source, active
      -- row highlighted, clickable. Replaces the horizontal winbar selector.
      -- lua/neo-tree-rail.lua wires itself through these events; deferred
      -- require avoids load-order issues during lazy setup.
      event_handlers = {
        {
          event = "after_render",
          handler = function(state) require("neo-tree-rail").update(state) end,
        },
        {
          event = "neo_tree_window_after_close",
          handler = function(args) require("neo-tree-rail").close(args) end,
        },
      },
      filesystem = {
        filtered_items = {
          visible = true,
          hide_dotfiles = false,
        },
      },
    },
  },
  {
    "akinsho/toggleterm.nvim",
    version = "*",
    opts = {
      open_mapping = [[<C-\>]],
      direction = "float",
    },
  },
}