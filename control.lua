local ceil = math.ceil
local floor = math.floor
local abs = math.abs
local max = math.max
local sqrt = math.sqrt

---@diagnostic disable-next-line: duplicate-type
---@alias unit_number uint64
---@alias surface_index integer

---@class Frustum
---@field x number x position of the player
---@field y number y position of the player
---@field max_dist number Maximum distance the screen can reach (diagonal)
---@field max_dist_sq number Precomputed square of max_dist. Can be more efficient to use this value for distance comparisons.
---@field debug_rect BoundingBox? Bounding box of the frustum for debug drawing

script.on_init(function()
	---@type table<unit_number, LuaRenderObject>
	storage.carriage_animations = {}
end)

local configs = require("global/config_loader").get_rolling_stock_config()

local LOCOMOTIVE_STOCK = {}

local locos = {}
---@type table<string, AnimatedTrainsConfig>
local entity_to_config = {}
for name, config in pairs(configs) do
    table.insert(LOCOMOTIVE_STOCK, name .. "-ATL")
		locos[name .. "-ATL"] = true
		entity_to_config[name .. "-ATL"] = config
end

local CACHE_UPDATE_INTERVAL = 20
local frustums_cache = {}
local frustums_cache_tick = -1

---@type table<unit_number, LuaEntity>
local visible_locos_cache = {}
local frustum_margin = 1.1

local CARRIAGE_SIZE = 7 -- approx length + gap

local function draw_bbox(top, left, bottom, right, surface)
	rendering.draw_rectangle{
		color = {r = 0, g = 1, b = 0, a = 0.5},
		width = 2,
		filled = false,
		left_top = {left, top},
		right_bottom = {right, bottom},
		surface = surface,
		time_to_live = CACHE_UPDATE_INTERVAL,
		draw_on_ground = false
	}
end

local RED = {r = 1, g = 0, b = 0, a = 0.5}
local GREEN = {r = 0, g = 1, b = 0, a = 0.5}
local BLUE = {r = 0, g = 0, b = 1, a = 0.5}

local function draw_dot(x, y, surface, color, text)
	rendering.draw_circle{
		color = color,
		radius = 1,
		filled = true,
		target = {x, y},
		surface = surface,
		time_to_live = CACHE_UPDATE_INTERVAL,
		draw_on_ground = false
	}
	if text then
		rendering.draw_text{
			text = text,
			target = {x - 1, y - .75},
			surface = surface,
			time_to_live = CACHE_UPDATE_INTERVAL,
			color = {r = 1, g = 1, b = 1, a = 1},
			scale = 2,
			draw_on_ground = false
		}
	end
end



---Get per surface an array of all frustums: The coordinates of their screens
---@return table<surface_index, Frustum[]>
local function get_players_frustums()
	local players_by_surface = {}
	local pixel_per_tile = 32 -- Should be 32, but greater for debug purposes so we can see "off-screen"

	for _, player in pairs(game.connected_players) do
		if player.character then
			local position = player.position --[[@as MapPosition.struct]]

			-- TODO cache all the fixed values per player
			local zoom = player.zoom
			if zoom < 0.4 then
				-- Max zoom level before screen turns into radar view. Doesn't need to render
				-- TODO is there a way a mod could change this value?
				goto continue
			end
			local screen_width = player.display_resolution.width
			local screen_height = player.display_resolution.height

			local half_width = screen_width / 2 / pixel_per_tile / zoom
			local half_height = screen_height / 2 / pixel_per_tile / zoom
			local margin_width = half_width * (frustum_margin - 1)
			local margin_height = half_height * (frustum_margin - 1)

			local dx = half_width + margin_width
			local dy = half_height + margin_height

			local dm = max(dx, dy)
			local max_dist_sq = 2 * dm * dm
			local max_dist = sqrt(max_dist_sq)

			local surface_index = player.surface.index
			local arr = players_by_surface[surface_index]
			if not arr then
				arr = {}
				players_by_surface[surface_index] = arr
			end

			arr[#arr + 1] = {
				x = position.x,
				y = position.y,
				max_dist_sq = max_dist_sq,
				max_dist = max_dist,
				debug_rect = {
					left = position.x - dm,
					top = position.y - dm,
					right = position.x + dm,
					bottom = position.y + dm
				}
			}

			-- draw_bbox( -- Debug
			-- 	position.y - dm,
			-- 	position.x - dm,
			-- 	position.y + dm,
			-- 	position.x + dm,
			-- 	player.surface
			-- )
		end
		::continue::
	end
	return players_by_surface
end

---@param players_by_surface table<surface_index, Frustum[]>
---@return table<unit_number, LuaEntity>
local function get_visible_locomotives(players_by_surface)
	local visible_locos = {}

	for surface_index, players in pairs(players_by_surface) do
		local n_players = #players
		if n_players == 0 then goto continue end

		-- TODO possible optimization: Trains that are already visible for one player are still checked for the next player

		local trains = game.train_manager.get_trains{stock = LOCOMOTIVE_STOCK, surface = surface_index}
		if not trains then goto continue end

		local n_trains = #trains
		if n_trains == 0 then goto continue end

		for ti = 1, n_trains do
			local train = trains[ti]
			---@cast train -?

			local carriages = train.carriages
			local n_carriages = #carriages

			---@diagnostic disable-next-line: need-check-nil
			local first_pos = carriages[1].position
			---@cast first_pos MapPosition.struct

			local train_extent = n_carriages * CARRIAGE_SIZE

			local skip_for_all_players = true
			for pi = 1, n_players do
				local player = players[pi]
				---@cast player -?
				local dx = player.x - first_pos.x
				local dy = player.y - first_pos.y
				local dist_sq = dx * dx + dy * dy
				local threshold = player.max_dist + train_extent
				if dist_sq <= threshold * threshold then
					-- this train could intersect a player's view, do more detailed check
					skip_for_all_players = false
					break
				else
					--draw_dot(first_pos.x, first_pos.y, surface_index, BLUE, string.format("%.1f", dist_sq)) -- Debug
				end
			end
			if skip_for_all_players then goto continue_train end

			for _, locomotive in pairs(train.carriages) do
				if not locos[locomotive.name] then goto continue_carriage end
				--for _, locomotive in pairs(loco_list) do
				---@cast locomotive.position MapPosition.struct
				local lx = locomotive.position.x
				local ly = locomotive.position.y

					for _, p in pairs(players) do
						local dx = p.x - lx
						local dy = p.y - ly
						local d = dx * dx + dy * dy
						if d <= p.max_dist_sq then
							visible_locos[locomotive.unit_number] = locomotive
							--draw_dot(lx, ly, surface_index, GREEN, string.format("%.1f", d)) -- Debug
							break
						else
							--draw_dot(lx, ly, surface_index, RED, string.format("%.1f", d)) -- Debug
						end
					end
				--end
				::continue_carriage::
			end
			::continue_train::
		end
		::continue::
	end
	return visible_locos
end


-- local profiler = helpers.create_profiler(true)
----

local function draw_locomotives_rotated_animation()
	local animations = storage.carriage_animations
	for unit_number, locomotive in pairs(visible_locos_cache) do
		if not locomotive.valid then
			animations[unit_number] = nil
			goto continue
		end
		
		local config = entity_to_config[locomotive.name]
		if not config then goto continue end

		local animation = animations[unit_number]
		if not animation then
			animation = rendering.draw_animation{
					animation = "atl-" .. config.name,
					target = locomotive,
					orientation_target = locomotive,
					surface = locomotive.surface,
					use_target_orientation = true,
					render_layer = "object",
					animation_speed = 0
				}
				animations[unit_number] = animation
		end
		
		animation.animation_speed = (locomotive.speed or 0) * (config.animation_speed_multiplier or 0)

		::continue::
	end
end

---@param event EventData.on_tick
script.on_event(defines.events.on_tick, function(event)

	local frustums_by_surface
	local tick = event.tick
	
	if (tick % CACHE_UPDATE_INTERVAL) == 0 or frustums_cache_tick < 0 then
		frustums_by_surface = get_players_frustums()
		
		frustums_cache = frustums_by_surface
		frustums_cache_tick = tick
		
		visible_locos_cache = get_visible_locomotives(frustums_by_surface)
	end

	-- profiler.reset()
	-- -- for i=1,5000 do
		draw_locomotives_rotated_animation()
	-- -- end
	-- profiler.stop()
	-- -- game.print( profiler )
end)

---@type AnimatedRollingStockBuiltEventLibrary
local entity_built = require("events/entity_built")
script.on_event(defines.events.on_built_entity, entity_built.on_built_entity, entity_built.on_built_entity_filter)
script.on_event(defines.events.on_robot_built_entity, entity_built.on_robot_built_entity, entity_built.on_robot_built_entity_filter)
script.on_event(defines.events.script_raised_built, entity_built.script_raised_built, entity_built.script_built_filter)
script.on_event(defines.events.on_player_setup_blueprint, entity_built.on_player_setup_blueprint, nil)
-- script.on_event(defines.events.script_raised_revive, entity_built.event, entity_built.filter)