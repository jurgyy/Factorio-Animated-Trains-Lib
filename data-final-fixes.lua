---@alias atl_data_type "atl-config"

---@class AnimatedTrainsConfigModData : data.ModData
---@field data_type atl_data_type
---@field data AnimatedTrainsConfig

---@class LuaAnimatedTrainsConfigModData : LuaModData
---@field data_type atl_data_type
---@field data AnimatedTrainsConfig

---@class AnimatedTrainsConfig
---@field name string Name of the train entity this config applies to
---@field layers AnimatedTrainsLayer[] Different render layers that make up the animation
---@field animation_speed_multiplier number? Multiplier for the animation speed, default is 1
---@field frames_per_rotation integer Number of frames per rotation axis

---@class AnimatedTrainsLayer
---@field file_path string File path of the sprite sheets without the extension and without the "-<number>" suffix.
---@field spritter_table SpritterOutput
---@field draw_as_shadow boolean?
---@field draw_as_glow boolean?
---@field draw_as_light boolean?

---@class SpritterOutput Lua Table that the spritter sprite sheet tool generates - https://github.com/fgardt/factorio-spritter
---@field spritter integer[] Spritter version
---@field file_count integer Number of files the animations are split across
---@field line_length integer Columns of sprites per file
---@field lines_per_file integer Rows of sprites per file
---@field sprite_count integer Total number of frames across the entire animation
---@field height integer Height of each individual sprite frame
---@field width integer Width of each individual sprite frame
---@field shift {[1]: number, [2]: number} Shift of the sprite, index 1 is the x axis, index 2 is the y axis
---@field scale number Scale of the sprite

--------

---@class CreateRotatedAnimationLayerParameters
---@field spritter SpritterOutput
---@field filepath string
---@field empty_filepath string? If not provided defaults to an 512x512 empty. If your frames are larger, provide your own
---@field frame_count integer
---@field layer_count integer
---@field animation_speed number?
---@field draw_as_glow boolean?
---@field draw_as_light boolean?
---@field draw_as_shadow boolean?
---@field layers data.RotatedAnimation[]? Appends the new layers to the existing layers if provided

---@param params CreateRotatedAnimationLayerParameters
---@return data.RotatedAnimation[], integer
local function create_rotated_animation_layers(params)
  local spritter = params.spritter
  local filepath = params.filepath
  local empty_filepath = params.empty_filepath or "__animated-trains-lib__/graphics/empty512x512.png"
  local frame_count = params.frame_count
  local layer_count = params.layer_count
  local animation_speed = params.animation_speed or 1
  local draw_as_glow = params.draw_as_glow or false
  local draw_as_light = params.draw_as_light or false
  local draw_as_shadow = params.draw_as_shadow or false
  local layers = params.layers or {}

  if frame_count < 1 or spritter.sprite_count % frame_count ~= 0 then
    error("Sprite count must be divisible by the animation frame count.")
  end
  if layer_count < 1 or spritter.line_length < 1 or spritter.lines_per_file < 1 then
    error("Invalid sprite sheet layout or animation layer count.")
  end
  if spritter.sprite_count % frame_count ~= 0 then
    error("Sprite count must be divisible by the animation frame count.")
  end

  local direction_count = spritter.sprite_count / frame_count
  ---@cast direction_count integer

  local frames_per_file = spritter.line_length * spritter.lines_per_file
  if spritter.file_count * frames_per_file < spritter.sprite_count then
    error("Animated Trains: Spritter file count cannot contain all sprite frames.")
  end

  local function append_direction_stripes(stripes, direction)
    local frame_index = direction * frame_count
    local frames_remaining = frame_count

    while frames_remaining > 0 do
      local file_index = math.floor(frame_index / frames_per_file)
      local frame_index_in_file = frame_index % frames_per_file
      local column = frame_index_in_file % spritter.line_length
      local row = math.floor(frame_index_in_file / spritter.line_length)
      local stripe_frame_count = math.min(frames_remaining, spritter.line_length - column) --[[@as integer]]

      stripes[#stripes + 1] = {
        filename = filepath .. "-" .. file_index .. ".png",
        width_in_frames = stripe_frame_count,
        height_in_frames = 1,
        x = column * spritter.width,
        y = row * spritter.height
      }

      frame_index = frame_index + stripe_frame_count
      frames_remaining = frames_remaining - stripe_frame_count
    end
  end

  local existing_layers = #layers
  for layer_index = 1, layer_count do
    local first_direction = math.floor((layer_index - 1) * direction_count / layer_count)
    local end_direction = math.floor(layer_index * direction_count / layer_count)
    local stripes = {}

    for direction = 0, direction_count - 1 do
      if direction >= first_direction and direction < end_direction then
        append_direction_stripes(stripes, direction)
      else
        for _ = 1, frame_count do
          stripes[#stripes + 1] = {
            filename = empty_filepath,
            width_in_frames = 1,
            height_in_frames = 1,
            x = 0,
            y = 0
          }
        end
      end
    end

    layers[existing_layers + layer_index] = {
      animation_speed = animation_speed,
      direction_count = direction_count,
      frame_count = frame_count,
      width = spritter.width,
      height = spritter.height,
      scale = spritter.scale,
      shift = spritter.shift,
      stripes = stripes,
      draw_as_glow = draw_as_glow,
      draw_as_light = draw_as_light,
      draw_as_shadow = draw_as_shadow
    }
  end

  return layers, direction_count
end

local configs = require("global/config_loader").get_rolling_stock_config()

for name, config in pairs(configs) do
	if not #config.layers == 0 then error("No layers") end

  local animation_layers = {}
  for _, layer in pairs(config.layers) do  
    local spritter_lua = layer.spritter_table
    create_rotated_animation_layers{
      spritter = spritter_lua,
      filepath = layer.file_path,
      frame_count = config.frames_per_rotation,
      layer_count = 8,
      draw_as_glow = layer.draw_as_glow,
      draw_as_light = layer.draw_as_light,
      draw_as_shadow = layer.draw_as_shadow,
      layers = animation_layers
    }
  end

  data:extend{{
    type = "rotated-animation",
    name = "atl-" .. name,
    layers = animation_layers
  }}

  ---@type data.RollingStockPrototype
  local entity = data.raw["locomotive"][name] or data.raw["cargo-wagon"][name]
  if not entity then
    error("Animated Trains: Could not find entity '" .. name .. "' to apply animated train config to.")
  end
  local item = data.raw["item-with-entity-data"][name]
  if not item then
    error("Animated Trains: Could not find item-with-entity-data '" .. name .. "' to apply animated train config to.")
  end

  if not entity.fast_replaceable_group then
    entity.fast_replaceable_group = "ATL-" .. entity.name
  end

  log("Creating ATL copy of entity '" .. name .. "'")
  local copy = table.deepcopy(entity)
  copy.name = name .. "-ATL"
  copy.localised_name = copy.localised_name or {"entity-name." .. entity.name }
  copy.localised_description = copy.localised_description or (entity.localised_description and {"entity-description." .. entity.name }) or nil
  copy.pictures = nil
  copy.factoriopedia_alternative = name
  copy.hidden_in_factoriopedia = true
  copy.hidden = false
  copy.placeable_by = { item = item.name, count = 1 }
  ---@diagnostic disable-next-line: assign-type-mismatch
  data:extend({copy})
end
