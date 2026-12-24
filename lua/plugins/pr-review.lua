return {
  {
    "folke/snacks.nvim",
    opts = function()
      require("pr_review").setup()
    end,
    -- stylua: ignore
    keys = {
      { "<leader>gp", function() require("pr_review").open() end, desc = "View PR (lazygit, read-only)" },
      { "<leader>gP", function() Snacks.picker.gh_pr({ search = "(review-requested:@me OR author:@me) " }) end, desc = "My PRs and Review Requests" },
    },
  },
  {
    "lewis6991/gitsigns.nvim",
    opts = function(_, opts)
      local on_attach = opts.on_attach
      opts.on_attach = function(buf)
        if on_attach then
          on_attach(buf)
        end
        require("pr_review").on_attach(buf)
      end
    end,
    -- stylua: ignore
    keys = {
      { "<leader>gm", function() require("pr_review").toggle() end, desc = "Toggle Gutter: PR / Uncommitted" },
    },
  },
}
