-- Test entry point. The runner sets OGP_ROOT (this addon) and OGP_CORE_ROOT (ogp_core, which provides
-- the fake Garry's Mod environment in test/support/).

local root = assert(OGP_ROOT, "OGP_ROOT is not set")
local coreRoot = assert(OGP_CORE_ROOT, "OGP_CORE_ROOT is not set")
package.path = coreRoot .. "/test/support/?.lua;" .. root .. "/test/support/?.lua;" .. package.path

local T = require("framework")
local Mock = require("gmod_mock")

-- One folder per module under test/, mirroring lua/ogp_inventory/.
local suites = {
    "loader/test_loader",
    "limits/test_limits",
    "items/test_items",
    "inventory/test_inventory",
    "inventory/test_grid",
    "inventory/test_predict",
    "inventory/test_take",
    "inventory/test_ammo_weapons",
    "inventory/test_net",
    "containers/test_containers",
    "containers/test_types",
    "containers/test_permanent",
    "display/test_fit",
    "display/test_display",
    "display/test_panel",
    "display/test_tabs",
    "tools/render",
}

for _, name in ipairs(suites) do
    print(name)
    dofile(root .. "/test/" .. name .. ".lua")(T, Mock, root, coreRoot)
end

return T.run()
