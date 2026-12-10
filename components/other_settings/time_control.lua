-- TIME CONTROL's game clock for the once-a-day reset (1.86.0).
--
-- Gold/Silver/Crystal keep two clocks in G1R:
--   * the GAME clock (src/core/gen2/Clock.lua): the device clock read through
--     the save's offsets (save.rtc.startMinute / startDay), which Oak, Mom,
--     DST and the TIME CONTROL page set. Time of day, VAR_HOUR, VAR_WEEKDAY.
--   * BugContest.now(): the raw device clock, which the daily reset timer
--     (swarms, phone "already told you" flags, fruit trees, Kurt, the Bug
--     Contest flag), the Pokerus tick and Buena's day all count days on.
-- So changing the game clock never started a new day, and the DST trick
-- (DST on just before midnight = new day = daily flags cleared) did nothing.
--
-- This makes BugContest.now() (when it's asked for "now") read the game
-- clock instead: the same offsets, and an hour that runs past midnight
-- carries into the day, as on the cart.
--
-- Going BACK in time never counts as days passing: the cart would see a
-- huge "days since" and reset early. Here the day count simply waits (a
-- bias stored in save.rtc.phDayBias), so moving the clock back and forward
-- again (DST off, DST on) gives a new day each time it crosses midnight,
-- which is exactly the DST trick.
--
-- Palettes.clockDaytime() with no hour is the third clock: it reads the
-- device hour (os.date) straight, skipping the save's offsets. The engine
-- calls it that way for the time-of-day evolutions (after a battle and
-- after a Rare Candy: Espeon by day, Umbreon by night) and for the Magnet
-- Train's palettes, so those followed the device and not TIME CONTROL.
-- With no hour given, it now asks the game clock for the hour instead.
return function(mod)
  local okV, GameVersion = pcall(require, "src.core.GameVersion")
  if not (okV and type(GameVersion.generation) == "function"
      and GameVersion.generation() == 2) then
    return
  end

  -- The save the overworld is running, taken from the time-event poll that
  -- also drives the daily reset.
  local liveSave
  pcall(function()
    local World = require("src.world.gen2.World")
    if type(World) ~= "table" or World._phGameClock then return end
    local orig = World.checkTimeEvents
    if type(orig) ~= "function" then return end
    World._phGameClock = true
    World.checkTimeEvents = function(self, ...)
      local s = self and self.game and self.game.save
      if type(s) == "table" then liveSave = s end
      return orig(self, ...)
    end
  end)
  local function currentSave()
    if type(liveSave) == "table" then return liveSave end
    local ok, Game = pcall(require, "src.core.Game")
    if ok and type(Game) == "table" and type(Game.save) == "table" then
      return Game.save
    end
    return nil
  end

  -- Time-of-day evolutions and the Magnet Train: the game clock's hour.
  pcall(function()
    local Palettes = require("src.world.gen2.Palettes")
    local Clock = require("src.core.gen2.Clock")
    if type(Palettes) ~= "table" or Palettes._phGameClock then return end
    local origDaytime = Palettes.clockDaytime
    if type(origDaytime) ~= "function" or type(Clock) ~= "table"
        or type(Clock.hour) ~= "function" then
      return
    end
    Palettes._phGameClock = true
    Palettes.clockDaytime = function(hour, ...)
      if hour == nil then
        local save = currentSave()
        if type(save) == "table" then
          local ok, h = pcall(Clock.hour, save)
          if ok and type(h) == "number" then hour = h end
        end
      end
      return origDaytime(hour, ...)
    end
  end)

  local okB, BugContest = pcall(require, "src.core.gen2.BugContest")
  if not okB or type(BugContest) ~= "table" or type(BugContest.now) ~= "function"
      or BugContest._phGameClock then
    return
  end
  BugContest._phGameClock = true

  local origNow = BugContest.now
  local WRAP = tonumber(BugContest.DAY_WRAP) or 0
  local MIN_PER_DAY = 24 * 60

  local function wrapDay(d)
    if WRAP > 0 then return d % WRAP end
    return d
  end
  -- a - b on the wrapped day ring, as the shortest signed step
  local function dayDiff(a, b)
    local d = a - b
    if WRAP > 0 then
      d = d % WRAP
      if d > WRAP / 2 then d = d - WRAP end
    end
    return d
  end

  -- The game clock in BugContest.now()'s shape, for `save`.
  local function gameNow(base, save)
    local r = type(save) == "table" and save.rtc
    if type(r) ~= "table" then return base end
    local offMin = tonumber(r.startMinute) or 0
    local offDay = tonumber(r.startDay) or 0
    local bias = tonumber(r.phDayBias) or 0
    local total = (tonumber(base.hour) or 0) * 60 + (tonumber(base.minute) or 0) + offMin
    local carry = math.floor(total / MIN_PER_DAY)
    total = total % MIN_PER_DAY
    local day = wrapDay((tonumber(base.day) or 0) + offDay + carry + bias)
    local last = tonumber(r.phLastDay)
    if last then
      local d = dayDiff(day, last)
      if d < 0 then
        -- the clock went back: hold the day where it was
        r.phDayBias = bias - d
        day = last
      end
    end
    r.phLastDay = day
    return { day = day, hour = math.floor(total / 60), minute = total % 60,
             second = base.second }
  end

  BugContest.now = function(stamp, ...)
    local base = origNow(stamp, ...)
    -- an explicit timestamp is somebody converting a date, not "now"
    if stamp ~= nil or type(base) ~= "table" then return base end
    local ok, out = pcall(gameNow, base, currentSave())
    if ok and type(out) == "table" then return out end
    return base
  end
end
