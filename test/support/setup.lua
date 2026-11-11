-- A server with the core and the inventory (and OGP UI when asked), and a player who joined, with the fakes the inventory needs.
local Fakes = require("fakes")

return function(Mock, root, coreRoot)
    local uiRoot = (string.gsub(coreRoot, "ogp_core$", "ogp_ui"))

    -- opts.ui: with OGP UI. opts.deferClient: the player is not connected yet.
    local function setup(opts)
        opts = opts or {}
        local world = Mock.NewWorld(coreRoot)
        world:AddAddon(root, "ogp_inventory")
        if opts.ui then world:AddAddon(uiRoot, "ogp_ui") end
        local server = world:NewServer()
        Fakes.server(world, server.env)
        Fakes.compress(server.env)
        server:Boot()
        local client = world:NewClient(opts.name or "alice")
        Fakes.player(client.localPlayer, server.env, world)
        Fakes.compress(client.env)
        client.env.util.TraceLine = server.env.util.TraceLine -- the same world on both sides: the client traces as the server does
        if not opts.deferClient then client:Boot() end
        world:Flush()
        return world, server, client, client.localPlayer, server.env.OGP.Inventory
    end

    -- a prop in the world, near the player
    local function prop(env, opts)
        opts = opts or {}
        local ent = env.ents.Create(opts.class or "prop_physics")
        ent:SetModel(opts.model or "models/props_c17/oildrum001.mdl")
        ent:SetPos(opts.pos or env.Vector(50, 0, 0))
        ent:Spawn()
        ent.mass = opts.mass or 10
        ent.color = opts.color
        ent.skin = opts.skin
        return ent
    end

    return setup, prop
end
