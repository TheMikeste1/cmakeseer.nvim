local Configuration = require("cmakeseer.config").Configuration

describe("config module", function()
  describe("should_auto_link_compile_commands", function()
    it("defaults to enabled", function()
      assert.is_true(Configuration.new():should_auto_link_compile_commands())
    end)

    it("honors an explicit false", function()
      local config = Configuration.new({ auto_link_compile_commands = false })

      assert.is_false(config:should_auto_link_compile_commands())
    end)

    it("returns what the function form returns", function()
      assert.is_true(Configuration.new({
        auto_link_compile_commands = function()
          return true
        end,
      }):should_auto_link_compile_commands())
      assert.is_false(Configuration.new({
        auto_link_compile_commands = function()
          return false
        end,
      }):should_auto_link_compile_commands())
    end)

    it("resolves the function form at call time", function()
      local enabled = true
      local config = Configuration.new({
        auto_link_compile_commands = function()
          return enabled
        end,
      })

      assert.is_true(config:should_auto_link_compile_commands())
      enabled = false
      assert.is_false(config:should_auto_link_compile_commands())
    end)

    it("keeps the setting through a with() merge", function()
      local config = Configuration.new():with({ auto_link_compile_commands = false })

      assert.is_false(config:should_auto_link_compile_commands())
    end)
  end)

  describe("default_preset", function()
    it("defaults to nil", function()
      assert.is_nil(Configuration.new().default_preset)
    end)

    it("accepts a string value", function()
      local config = Configuration.new({ default_preset = "linux-debug" })

      assert.are.equal("linux-debug", config.default_preset)
    end)

    it("accepts a function value", function()
      local default_fn = function()
        return "linux-release"
      end
      local config = Configuration.new({ default_preset = default_fn })

      assert.are.equal(default_fn, config.default_preset)
      assert.is_function(config.default_preset)
    end)
  end)
end)
