maraxsis.on_event(maraxsis.events.on_init(), function()
    storage.fishing_tower_spawners = storage.fishing_tower_spawners or {}
    storage.quality_plants = storage.quality_plants or {}
end)

maraxsis.on_event(defines.events.on_script_trigger_effect, function(event)
    local effect_id = event.effect_id
    if effect_id ~= "maraxsis-fishing-plant-created" then return end
    local entity = event.target_entity

    rendering.draw_animation {
        animation = "maraxsis-fishing-plant-animation",
        target = entity,
        surface = entity.surface_index,
        render_layer = "lower-object",
        animation_speed = 0.5,
    }
end)

maraxsis.on_event(maraxsis.events.on_built(), function(event)
    local entity = event.entity
    if not entity.valid or entity.name ~= "maraxsis-fishing-tower" then return end
    if entity.surface.name == "maraxsis-trench" then return end

    local fish_spawner = entity.surface.create_entity {
        name = "maraxsis-fish-spawner",
        position = entity.position,
        force = "neutral",
    }

    fish_spawner.destructible = false
    fish_spawner.disabled_by_script = false
    fish_spawner.operable = false
    fish_spawner.minable_flag = false

    local registration_number = script.register_on_object_destroyed(entity)
    storage.fishing_tower_spawners[registration_number] = fish_spawner
end)

maraxsis.on_event(defines.events.on_object_destroyed, function(event)
    local spawner = storage.fishing_tower_spawners[event.registration_number]
    if spawner then spawner.destroy() end
end)

-- https://mods.factorio.com/mod/quality-trees

--- @param plant LuaEntity
--- @return string
local function plant_key(plant)
    local position = plant.position
    return plant.surface_index .. ":" .. position.x .. "," .. position.y
end

--- @param plant LuaEntity
--- @return string
local function old_plant_key(plant)
    local position = plant.position
    return plant.surface.name .. ":" .. math.floor(position.x / 2) .. "," .. math.floor(position.y / 2)
end

local function register_plant(plant, quality)
    -- no need to store normal quality
    if quality and quality.level > 0 then
        storage.quality_plants[plant_key(plant)] = quality

        rendering.draw_sprite {
            sprite = "quality." .. quality.name,
            target = {entity = plant, offset = {-0.5, 0.5}},
            surface = plant.surface,
            x_scale = 0.5,
            y_scale = 0.5,
            render_layer = "light-effect"
        }
    end
end

--- @param quality LuaQualityPrototype
--- @return integer
local function levels_above_normal(quality)
    local levels = 0
    while quality.previous do
        quality = quality.previous
        levels = levels + 1
    end
    return levels
end

--- Raises a quality by as many levels as `by` is above normal. Stop at the highest one we've unlocked.
--- @param quality LuaQualityPrototype
--- @param by LuaQualityPrototype
--- @param force LuaForce?
--- @return LuaQualityPrototype
local function raise_quality(quality, by, force)
    for _ = 1, levels_above_normal(by) do
        local next = quality.next
        if not next or (force and not force.is_quality_unlocked(next)) then break end
        quality = next
    end
    return quality
end

--- The game rolls quality from the tower's modules and beacons by itself, but always
--- starts from normal. This makes the harvest start from the seed's quality instead.
--- @param plant LuaEntity
--- @param inv_buffer LuaInventory
--- @param tower LuaEntity?
local function harvest_plant(plant, inv_buffer, tower)
    local key = plant_key(plant)
    local seed_quality = storage.quality_plants[key]
    if not seed_quality then
        key = old_plant_key(plant)
        seed_quality = storage.quality_plants[key]
    end
    storage.quality_plants[key] = nil
    if not seed_quality then return end

    local items = {}
    for i = 1, #inv_buffer do
        local stack = inv_buffer[i]
        if stack.valid_for_read then
            table.insert(items, {
                name = stack.name,
                count = stack.count,
                quality = stack.quality,
            })
        end
    end
    inv_buffer.clear()

    local changes = {}
    for _, item in pairs(items) do
        local quality = raise_quality(item.quality, seed_quality, tower and tower.force)
        inv_buffer.insert {name = item.name, count = item.count, quality = quality}
        if item.quality ~= quality then
            table.insert(changes, {
                name = item.name,
                from = item.quality,
                to = quality,
                count = item.count,
            })
        end
    end
    if tower and next(changes) then
        maraxsis.execute_later("fishing_tower_correct_statistics", 1, tower.force, tower.surface, changes)
    end
end

--- Fix the production statistics after we changed the quality of the ooozma.
--- The game only counts the harvest after the harvest event, so this runs a
--- tick later.
--- @param force LuaForce
--- @param surface LuaSurface
--- @param changes {name: string, from: LuaQualityPrototype, to: LuaQualityPrototype, count: integer}[]
local function correct_statistics(force, surface, changes)
    if not force.valid or not surface.valid then return end
    local statistics = force.get_item_production_statistics(surface)
    for _, change in pairs(changes) do
        local original = {name = change.name, quality = change.from}
        statistics.set_input_count(original, math.max(0, statistics.get_input_count(original) - change.count))
        statistics.on_flow({name = change.name, quality = change.to}, change.count)
    end
end
maraxsis.register_delayed_function("fishing_tower_correct_statistics", correct_statistics)

maraxsis.on_event(defines.events.on_tower_mined_plant, function(event)
    harvest_plant(event.plant, event.buffer, event.tower)
end)

maraxsis.on_event(defines.events.on_player_mined_entity, function(event)
    local entity = event.entity
    if entity and entity.valid and entity.type == "plant" then
        harvest_plant(entity, event.buffer)
    end
end)

maraxsis.on_event(defines.events.on_robot_mined_entity, function(event)
    local entity = event.entity
    if entity and entity.valid and entity.type == "plant" then
        harvest_plant(entity, event.buffer)
    end
end)

maraxsis.on_event(defines.events.on_tower_planted_seed, function(event)
    local quality = event.seed.quality
    local plant = event.plant
    if plant.name == "maraxsis-fishing-plant" or plant.name == "maraxsis-ooozma-bait" then
        register_plant(plant, quality)
        local speed_bonus = event.tower.speed_bonus
        if speed_bonus > 0 then
            local growth_ticks = prototypes.entity[plant.name].growth_ticks
            plant.tick_grown = game.tick + growth_ticks / (1 + speed_bonus)
        end
    end
end)