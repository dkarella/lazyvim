local edit = vim.fn.shellescape(vim.fn.stdpath("config") .. "/scripts/lazygit-edit")

return {
  "snacks.nvim",
  opts = {
    scroll = { enabled = false },
    terminal = {
      win = {
        position = "bottom",
        height = 0.4,
        wo = {
          winbar = "",
        },
      },
    },
    lazygit = {
      win = {
        position = "float",
        border = "none",
        width = 0,
        height = 0,
      },
      -- The default edit command quits lazygit. This one hides it, so that it keeps its state.
      config = {
        os = {
          edit = edit .. " {{filename}}",
          editAtLine = edit .. " {{filename}} {{line}}",
        },
      },
    },
    picker = {
      sources = {
        explorer = {
          hidden = true,
        },
        files = {
          hidden = true,
        },
        grep = {
          hidden = true,
        },
      },
    },
  },
}
