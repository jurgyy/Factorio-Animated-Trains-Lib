local config_loader = require("global/config_loader")
local entity_built_configs = config_loader.get_entity_built_config()
local rolling_stock_config = config_loader.get_rolling_stock_config()

local name_to_atl_name = {}
local atl_name_to_name = {}

for entity_name, _ in pairs(rolling_stock_config) do
  local atl_name = entity_name .. "-ATL"
  name_to_atl_name[entity_name] = atl_name
  atl_name_to_name[atl_name] = entity_name
end


---@param entity LuaEntity
---@param config AnimatedTrainsConfig
---@return LuaRenderObject
local function draw_animation(entity, config)
  local animations = storage.carriage_animations
  local animation = rendering.draw_animation{
      animation = "atl-" .. config.name,
      target = entity,
      orientation_target = entity,
      surface = entity.surface,
      use_target_orientation = true,
      render_layer = "object",
      animation_speed = 0
    }
    ---@cast entity.unit_number unit_number
    animations[entity.unit_number] = animation
    return animation
end


---@param source_entity_name string
---@param event EventData.on_built_entity
local function draw_and_call_remote_built_events(source_entity_name, event)
  local remotes = entity_built_configs[source_entity_name]
  if remotes then
    for _, remote_interface in pairs(remotes) do
      remote.call(remote_interface.remote_interface, remote_interface.remote_function, event)
    end
  end
  draw_animation(event.entity, rolling_stock_config[source_entity_name])
end

---@param event EventData.on_built_entity
---@param entity LuaEntity
---@param atl_name string
local function handle_source_loco_built(event, entity, atl_name)
  if not prototypes.entity[atl_name] then return end

  local surface = entity.surface

  ---@type LuaSurface.create_entity_param.locomotive | LuaSurface.create_entity_param.cargo_wagon
  local entity_data = {
    name = atl_name,
    position = entity.position,
    direction = entity.direction,
    force = entity.force,
    raise_built = false, -- Will be called manually after the entity is created
    fast_replace = true,
    create_build_effect_smoke = false,
    orientation = entity.orientation,
    enable_logistics_while_moving = entity.enable_logistics_while_moving,
    -- grid = entity.grid, -- TODO Fix this. The line was wrong (Thanks EmmyLua)
    color = entity.color,
    copy_color_from_train_stop = entity.copy_color_from_train_stop,
    --player = event.player_index, -- If set will give the player the item back
    spill = false
  }
  local source_entity_name = entity.name

  local new_entity = surface.create_entity(entity_data)
  if not new_entity then
    game.print("Failed to create entity: " .. atl_name)
    return
  end

  event.entity = new_entity
  draw_and_call_remote_built_events(source_entity_name, event)
end

local function handle_atl_ghost_built(event, entity, source_name)
  if not prototypes.entity[source_name] then return end

  local upgrade_order = entity.order_upgrade{target = source_name, force = entity.force}
  if not upgrade_order then error("Upgrade order failed from entity " .. entity.name .. " to entity " .. source_name); return end
  entity.apply_upgrade(source_name, nil)
end

local entity_built = {}

---@param event EventData.on_built_entity
entity_built.on_built_entity = function(event)
  local entity = event.entity
  if not entity or not entity.valid then return end

  if entity.type == "entity-ghost" and (entity.ghost_type == "cargo-wagon" or entity.ghost_type == "locomotive") then
    local source_name = atl_name_to_name[entity.ghost_name]
    if source_name then
      -- ATL ghost build
      handle_atl_ghost_built(event, entity, source_name)
      -- else
      -- Source ghost built
      -- Do nothing
    end
  else
    local source_name = atl_name_to_name[entity.name]
    local atl_name = name_to_atl_name[entity.name]
    if not source_name and not atl_name  then return end
    -- local source_name = atl_name_to_name[entity.name]
    if source_name then
      -- ATL entity built
      draw_and_call_remote_built_events(source_name, event)
    elseif atl_name then
      -- Source entity built
      handle_source_loco_built(event, entity, atl_name)
    end
  end
end

-- ---@param event EventData.script_raised_built
-- entity_built.script_raised_built = function(event)
-- end

entity_built.on_robot_built_entity = entity_built.on_built_entity
entity_built.script_raised_built = entity_built.on_built_entity

entity_built.on_built_entity_filter = {
  {filter = "name", name = "entity-ghost"},
  {mode = "and", filter = "type", type = "entity-ghost"},
  {mode = "and", filter = "ghost_type", type = "locomotive"},
  
  {mode = "or", filter = "name", name = "entity-ghost"},
  {mode = "and", filter = "type", type = "entity-ghost"},
  {mode = "and", filter = "ghost_type", type = "cargo-wagon"},

  -- {filter = "name", name = "entity-ghost", mode = "or"},
  -- {filter = "type", type = "entity-ghost", mode = "and"},
  -- {filter = "ghost_type", type = "cargo-wagon", mode = "and"},

  {mode = "or", filter = "type", type = "locomotive"},
  {mode = "or", filter = "type", type = "cargo-wagon"},
}

entity_built.on_robot_built_entity_filter = entity_built.on_built_entity_filter
entity_built.script_built_filter = entity_built.on_built_entity_filter

entity_built.on_player_setup_blueprint = function(event)
  local blueprint = event.stack
	if not blueprint then return log("No item stack for this blueprint?") end
	local entities = blueprint.get_blueprint_entities()
	if not entities then return log("No entities in this blueprint") end

  local changed = false
  for _, entity in pairs(entities) do
    local source_name = atl_name_to_name[entity.name]
    if not source_name then goto continue end

    entity.name = source_name
    changed = true

    ::continue::
  end

  if changed then
    blueprint.set_blueprint_entities(entities)
  end
end

---@class AnimatedRollingStockBuiltEventLibrary
---@field on_built_entity fun(event: EventData.on_built_entity)
---@field on_robot_built_entity fun(event: EventData.on_built_entity)
---@field script_raised_built fun(event: EventData.on_built_entity)
---@field on_player_setup_blueprint fun(event: EventData.on_player_setup_blueprint)
---@field on_built_entity_filter table
---@field on_robot_built_entity_filter table
---@field script_built_filter table
return entity_built