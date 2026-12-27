local State = require("cmakeseer.state")

describe("discovered kits", function()
  local initial = { { name = "GCC", compilers = { C = "gcc" } } }

  before_each(function()
    State.set_discovered_kits(initial)
  end)

  after_each(function()
    State.set_discovered_kits({})
  end)

  it("accepts C-only kits and optional C++ compilers", function()
    local kits = { initial[1], { name = "Clang", compilers = { C = "clang", CXX = "clang++" } } }
    State.set_discovered_kits(kits)
    assert.are.same(kits, State.discovered_kits())
    kits[2].compilers.C = ""
    assert.are.equal("clang", State.discovered_kits()[2].compilers.C)
    State.set_discovered_kits({})
    assert.are.same({}, State.discovered_kits())
  end)

  it("rejects invalid lists without replacing the last valid kits", function()
    local invalid = {
      false,
      { key = initial[1] },
      { [2] = initial[1] },
      { "not a kit" },
      { { compilers = { C = "cc" } } },
      { { name = "", compilers = { C = "cc" } } },
      { { name = "GCC" } },
      { { name = "GCC", compilers = {} } },
      { { name = "GCC", compilers = { C = "" } } },
      { initial[1], { name = "Clang", compilers = { C = "clang", CXX = false } } },
    }
    for _, kits in ipairs(invalid) do
      assert.has_error(function()
        State.set_discovered_kits(kits)
      end)
      assert.are.same(initial, State.discovered_kits())
    end
  end)
end)
