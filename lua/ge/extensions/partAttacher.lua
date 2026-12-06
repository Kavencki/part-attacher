-- Part Attacher (GE side) - mod author: Kavencki - Giedrius P. (c) 2026, all rights reserved
-- Put any jbeam part of any vehicle model onto any vehicle.
--
-- 1. Preview: the part is spawned as a temporary "ghost" object (config.mainPartName = part) and
--    held in the air relative to your car while you move it with the sliders.
-- 2. Attach: the ghost is deleted and your car is respawned with the part merged INTO its own
--    jbeam: an extra slot on the main part (moved/rotated with jbeam nodeMove/nodeRotate) plus
--    weld beams to the nearest body nodes, created at their current length so nothing is pulled.
--    The part is then a real part of the car (survives reset, shows in the parts tree).
--
-- Open/close the window: Ctrl+Shift+Y (rebindable in Options > Controls > Gameplay)
-- or from the console: partAttacher.toggleWindow()

local M = {}
M.dependencies = {'ui_imgui'}

local logTag = 'partAttacher'
-- ImGui, with every text that reaches the screen going through the translation (see L below)
local im = setmetatable({}, {__index = ui_imgui})
local ffi = require('ffi')
local jbeamIO = require('jbeam/io')
local jbeamSlotSystem = require('jbeam/slotSystem')

local maxListedParts = 400
local extraSlotPrefix = 'upa_extra_'
local extraSlotType = 'upa_extra'
local swapAlias = 'upa_engine_swap' -- part name the swapped-in engine gets inside the car
local gearboxAlias = 'upa_gearbox_swap' -- same for a swapped-in gearbox

-- UI state
-- UI and list state lives in one table: Lua allows at most 200 locals in a chunk
local S = {}

-- everything the mod logs while a modded car loads also goes to its own file
-- (settings/partAttacher/last_load.log): an exploding car can fill the game log past its limit, and
-- the game then cuts exactly the part that tells what went wrong
local gameLog = log
local function log(level, tag, text)
  gameLog(level, tag, text)
  if S.diag then S.diag[#S.diag + 1] = string.format('%s %s', tostring(level), tostring(text)) end
end

--------------------------------------------------------------------------------
-- language: the UI is written in Lithuanian, English comes from partAttacher/lang.lua (keyed by the
-- Lithuanian text), the other languages from partAttacher/lang_<code>.lua (keyed by the English
-- text, so a text missing there shows in English). Every text that reaches the screen (ImGui
-- labels, tooltips, messages) goes through L(). A text with values in it matches a key with %s / %d
-- placeholders; the values are kept (and translated when they are UI words themselves). ImGui
-- "##id" endings stay as they are. Results are cached.
--------------------------------------------------------------------------------

S.version = 'v1.6 beta'
S.settingsFile = '/settings/partAttacher/settings.json'
S.langCodes = {'en', 'lt', 'de', 'es', 'it', 'ru', 'zh', 'ja'}
S.lang = 'en' -- English by default
S.langDict = {}
pcall(function()
  local okLang, dict = pcall(require, 'ge/extensions/partAttacher/lang')
  if okLang and type(dict) == 'table' then S.langDict = dict end
end)
S.uiScale = 1 -- the window's text / button size (UI size slider); every opening starts at x1
pcall(function()
  local saved = jsonReadFile(S.settingsFile)
  for _, code in ipairs(S.langCodes) do
    if type(saved) == 'table' and saved.lang == code then S.lang = code end
  end
  -- part pictures are taken only once this is ticked (S.makePicsPtr): their loads make the game stutter
  S.makePicsSaved = type(saved) == 'table' and saved.makePics == true
end)
-- a size in pixels at the chosen UI size
S.px = function(v) return v * S.uiScale end
S.trExact, S.trPatterns, S.trCache, S.trCacheSize = {}, {}, {}, 0
-- the translation tables of one language (Lithuanian needs none)
S.loadLanguage = function(lang)
  S.trExact, S.trPatterns, S.trCache, S.trCacheSize = {}, {}, {}, 0
  if lang == 'lt' then return end
  local other
  if lang ~= 'en' then
    local okOther, t = pcall(require, 'ge/extensions/partAttacher/lang_' .. lang)
    other = okOther and type(t) == 'table' and t or {}
  end
  for key, en in pairs(type(S.langDict.en) == 'table' and S.langDict.en or {}) do
    local text = other and type(other[en]) == 'string' and other[en] or en
    if key:find('%', 1, true) then
      -- format string -> anchored Lua pattern, every placeholder a capture
      local pat, i = {'^'}, 1
      while i <= #key do
        local c = key:sub(i, i)
        if c == '%' and key:sub(i + 1, i + 1) == '%' then
          pat[#pat + 1] = '%%'
          i = i + 2
        elseif c == '%' then
          local _, e = key:find('^[-+ #0-9.]*[a-zA-Z]', i + 1)
          pat[#pat + 1] = e and '(.-)' or '%%'
          i = (e or i) + 1
        else
          pat[#pat + 1] = c:find('[%^%$%(%)%.%[%]%*%+%-%?]') and ('%' .. c) or c
          i = i + 1
        end
      end
      pat[#pat + 1] = '$'
      -- the translated text takes the captured texts back in, in the same order
      local fmt = text:gsub('%%%%', '\1'):gsub('%%[-+ #0-9.]*[a-zA-Z]', '%%s'):gsub('\1', '%%%%')
      S.trPatterns[#S.trPatterns + 1] = {pat = table.concat(pat), fmt = fmt, len = #key}
    else
      S.trExact[key] = text
    end
  end
  -- the longer (more specific) keys first
  table.sort(S.trPatterns, function(a, b) return a.len > b.len end)
end
pcall(S.loadLanguage, S.lang)

S.translate = function(text, depth)
  local exact = S.trExact[text]
  if exact then return exact end
  for _, p in ipairs(S.trPatterns) do
    local caps = {text:match(p.pat)}
    if caps[1] ~= nil then
      if depth < 2 then
        for i, c in ipairs(caps) do caps[i] = S.translate(c, depth + 1) end
      end
      local ok, res = pcall(string.format, p.fmt, unpack(caps))
      if ok then return res end
    end
  end
  return text
end

local function L(text)
  if S.lang == 'lt' or type(text) ~= 'string' or text == '' then return text end
  local cached = S.trCache[text]
  if cached then return cached end
  local visible, id = text:match('^(.-)(##.*)$')
  if not visible then visible, id = text, '' end
  local res = (visible ~= '' and S.translate(visible, 0) or visible) .. id
  if S.trCacheSize > 5000 then S.trCache, S.trCacheSize = {}, 0 end
  S.trCache[text] = res
  S.trCacheSize = S.trCacheSize + 1
  return res
end

-- the ImGui calls that put a label on screen
for _, name in ipairs({'Button', 'SmallButton', 'Checkbox', 'TreeNode1', 'CollapsingHeader1', 'SetTooltip',
    'SliderFloat', 'InputFloat', 'InputInt', 'InputText', 'RadioButton2', 'Selectable1'}) do
  im[name] = function(label, ...) return ui_imgui[name](L(label), ...) end
end
im.BeginCombo = function(label, preview, ...) return ui_imgui.BeginCombo(L(label), L(preview), ...) end
im.TextColored = function(col, text, ...) return ui_imgui.TextColored(col, L(text), ...) end

S.setLanguage = function(lang)
  S.lang = lang
  local okLoad, errLoad = pcall(S.loadLanguage, lang)
  if not okLoad then log('E', 'partAttacher', 'language ' .. tostring(lang) .. ': ' .. tostring(errLoad)) end
  S.saveSettings()
end

-- a bigger UI size is tried first: a small window at the normal size asks to keep it, and without
-- an answer in 15 s the size before comes back (S.drawUiScaleConfirm), so a size too big to use
-- can't get stuck. A smaller one, x1 or an approval is kept at once - until the window closes:
-- it always opens at x1 (drawWindow)
S.setUiScale = function(v, approved)
  local new = math.max(0.8, math.min(2, tonumber(v) or 1))
  local old = S.uiScaleConfirm and S.uiScaleConfirm.old or S.uiScale
  S.applyUiScale(new)
  if approved or new <= old + 1e-3 then
    S.uiScaleConfirm = nil
  else
    S.uiScaleConfirm = {old = old, timeLeft = 15}
  end
end

S.applyUiScale = function(v)
  S.uiScale = v
  if S.uiScalePtr then S.uiScalePtr[0] = v end
  S.themeCache = nil -- its paddings and spacings are sized too
end

-- the language, kept for the next game
S.saveSettings = function()
  pcall(function()
    if not FS:directoryExists('/settings/partAttacher/') then FS:directoryCreate('/settings/partAttacher/', true) end
    jsonWriteFile(S.settingsFile, {lang = S.lang, makePics = (S.makePicsPtr and S.makePicsPtr[0]) or nil}, true)
  end)
end

-- the game's ImGui font a language needs (lang.lua "fonts": Chinese and Japanese have a Noto Sans of
-- their own, the default font has Latin and Cyrillic), pushed when the game has it; all the game's
-- fonts are loaded at its start
S.pushLangFont = function(lang)
  return S.pushFontByName(type(S.langDict.fonts) == 'table' and S.langDict.fonts[lang])
end

S.pushFontByName = function(name)
  if type(name) ~= 'string' then return false end
  S.fontFound = S.fontFound or {}
  if S.fontFound[name] == nil then
    S.fontFound[name] = false
    pcall(function()
      for i = 0, ui_imgui.IoFontsGetCount() - 1 do
        if ffi.string(ui_imgui.IoFontsGetName(i)) == name then S.fontFound[name] = true end
      end
    end)
  end
  if not S.fontFound[name] then return false end
  ui_imgui.PushFont3(name)
  return true
end

local showWindow = im.BoolPtr(false)
S.partSearchPtr = im.ArrayChar(128)
S.modelSearchPtr = im.ArrayChar(64)
S.noCollisionPtr = im.BoolPtr(false)
S.copyPaintPtr = im.BoolPtr(true)
S.maxWeldsPtr = im.IntPtr(10)
S.maxGapPtr = im.FloatPtr(0.3)
S.strengthPtr = im.FloatPtr(40000) -- per weld beam; BeamNG's own bumper mounts: 28000 N
S.unbreakablePtr = im.BoolPtr(false)
S.stepPtr = im.FloatPtr(0.02)
S.keepTransmissionPtr = im.BoolPtr(true)
S.engineMeshPtr = im.BoolPtr(true) -- logic engine swap: also show the donor engine mesh
S.autoDrivetrainPtr = im.BoolPtr(true)
S.dtLockFPtr, S.dtLockRPtr, S.dtLockCPtr = im.BoolPtr(false), im.BoolPtr(false), im.BoolPtr(false) -- lockable diffs
S.dtPartTimePtr, S.dtLowRangePtr, S.dtLowRatioPtr = im.BoolPtr(false), im.BoolPtr(false), im.FloatPtr(2.72) -- 2WD/4WD, low range
S.meshOnlyPtr = im.BoolPtr(false) -- extra part as its model only (static mesh, no physics)
S.autoFitPtr = im.BoolPtr(true) -- a new part goes where the car's own part of the same kind sits
S.settlePtr = im.BoolPtr(true) -- settle time after spawn / reset: no damage while new parts settle
S.settleSeconds = 2.5

-- universal drivetrain settings
local layouts = {'RWD', 'FWD', 'AWD'}
local diffTypes = {'open', 'lsd', 'viscous', 'locked'}
S.dtLayoutPtr = im.IntPtr(0)
S.dtDiffPtr = im.IntPtr(1)
S.dtCenterPtr = im.IntPtr(2)
S.dtSplitPtr = im.FloatPtr(0.4)
S.dtFinalPtr = im.FloatPtr(3.7)
local dtLoadedFor               -- vehicle id the UI settings were last read from

-- logic suspension settings per axle
local function newSuspUI() return {lift = im.FloatPtr(0), spring = im.FloatPtr(1), damp = im.FloatPtr(1), sway = im.FloatPtr(1), donor = nil} end
local suspUI = {F = newSuspUI(), R = newSuspUI()}
local suspLoadedFor            -- vehicle id the suspension sliders were last read from

-- S.modelList -- sorted array of {key, label}
-- S.selectedModel
-- S.partList -- sorted array of {name, label, lower}
-- S.partCategories -- folders of slots the model offers: {label, parts}
-- S.otherCategories -- folders of other (mostly /vehicles/common) slots
-- S.engineList -- engines of the model for the swap folder: {name, label}
-- S.gearboxList -- gearboxes of the model for the gearbox swap folder
-- S.suspLists -- {susp_F = {...}, susp_R = {...}} suspensions of the model
-- S.partListModel
-- S.selectedPartName
-- S.selectedIsEngine

local entries = {}         -- ghosts being positioned: [ghostVehId] = entry
local selectedEntryId
local pendingSpawn         -- {partName, model, targetId, time, preset} of the ghost being spawned

--------------------------------------------------------------------------------
-- helpers
--------------------------------------------------------------------------------

local function msg(text, ttl)
  text = L(text)
  ui_message(text, ttl or 5, 'partAttacher')
  log('I', logTag, text)
end

local function getVeh(id)
  return id and getObjectByID(id) or nil
end

-- deletes one of the mod's vehicles (a preview, a part picture's ghost) and makes sure the game
-- forgets it. The game drops a deleted vehicle from its lists only after every mod's
-- onVehicleDestroyed has run: one mod failing there (sddf82's screenDimmer: "attempt to index
-- global 'discovered'") left the deleted ghost in the list, and the game's own aero then called
-- it every frame - an error a frame while part pictures were taken.
S.deleteVeh = function(veh)
  if not veh then return end
  veh:delete()
  pcall(invalidatePlayerVehicles)
  pcall(invalidateVehicleCache)
end

local function getVData(id)
  local d = core_vehicle_manager.getVehicleData(id)
  return d and d.vdata
end

local function imText(s)
  im.Text((L(tostring(s)):gsub('%%', '%%%%')))
end

-- a text for ImGui's printf-like Text / BulletText / TextColored: its "%" shown as they are
S.esc = function(s) return (tostring(s):gsub('%%', '%%%%')) end

local function isWheelNode(vdata, cid)
  local n = vdata and vdata.nodes and vdata.nodes[cid]
  return type(n) == 'table' and n.wheelID ~= nil
end

-- same rotation jbeam "nodeRotate" uses (MatrixF euler of -x,-y,-z degrees), as a BeamNG quat
local function eulerToQuat(rx, ry, rz)
  local m = MatrixF(true)
  m:setFromEuler(vec3(math.rad(-rx), math.rad(-ry), math.rad(-rz)))
  local f = vec3(m:mulP3F(vec3(0, 1, 0)))
  local u = vec3(m:mulP3F(vec3(0, 0, 1)))
  return quatFromDir(f, u)
end

-- orthonormal frame quat from three points (dir = a->b, up = a->c)
local function frameQuat(pa, pb, pc)
  local d = (pb - pa):normalized()
  local u = pc - pa
  u = (u - d * u:dot(d)):normalized()
  return quatFromDir(d, u)
end

-- rotation that maps the vehicle's jbeam (initial) frame to its current world frame,
-- measured from three nodes. BeamNG quat order: (a * b) applies a first, then b.
local function nodeFrameRot(veh, a, b, c)
  local ia = vec3(veh:getInitialNodePosition(a))
  local ib = vec3(veh:getInitialNodePosition(b))
  local ic = vec3(veh:getInitialNodePosition(c))
  local wa = vec3(veh:getNodeAbsPosition(a))
  local wb = vec3(veh:getNodeAbsPosition(b))
  local wc = vec3(veh:getNodeAbsPosition(c))
  return frameQuat(ia, ib, ic):inversed() * frameQuat(wa, wb, wc), wa, ia
end

-- three well spread, non collinear nodes out of cids (initial positions)
local function pickAnchors(veh, cids)
  if #cids < 3 then return nil end
  local pos = {}
  local centroid = vec3()
  for _, cid in ipairs(cids) do
    local p = vec3(veh:getInitialNodePosition(cid))
    pos[cid] = p
    centroid = centroid + p
  end
  centroid = centroid / #cids

  local a, b, c
  local best = -1
  for cid, p in pairs(pos) do
    local d = p:squaredDistance(centroid)
    if d > best then best, a = d, cid end
  end
  best = -1
  for cid, p in pairs(pos) do
    local d = p:squaredDistance(pos[a])
    if d > best then best, b = d, cid end
  end
  if a == b or best < 1e-4 then return nil end
  local ab = (pos[b] - pos[a]):normalized()
  best = -1
  for cid, p in pairs(pos) do
    local r = p - pos[a]
    local perp = (r - ab * r:dot(ab)):squaredLength()
    if perp > best then best, c = perp, cid end
  end
  if best < 1e-4 then return nil end
  return a, b, c
end

local function validAnchors(veh, a, b, c, nodeCount)
  if type(a) ~= 'number' or type(b) ~= 'number' or type(c) ~= 'number' then return false end
  if a == b or a == c or b == c then return false end
  if a < 0 or b < 0 or c < 0 or a >= nodeCount or b >= nodeCount or c >= nodeCount then return false end
  local pa, pb, pc = vec3(veh:getInitialNodePosition(a)), vec3(veh:getInitialNodePosition(b)), vec3(veh:getInitialNodePosition(c))
  if pa:distance(pb) < 0.05 then return false end
  local ab = (pb - pa):normalized()
  local r = pc - pa
  return (r - ab * r:dot(ab)):length() > 0.05
end

--------------------------------------------------------------------------------
-- merging parts into a vehicle's jbeam (runs inside the jbeam loader)
--------------------------------------------------------------------------------

local origFindParts, origGetPart, origUnifyPartJournal
local pendingUnifySwaps     -- part swaps of the vehicle being loaded, used between findParts and unify
local pendingUnifyEngine    -- same for an engine swap (version 2, renamed tree)
local pendingUnifyLogic     -- logic engine swap (version 4+): donor tuning parts to strip
local injectCtx            -- set while findParts runs for a vehicle that has extra parts
local loadedMaterialDirs = {}

local function extraAlias(i)
  return 'upa_extra_part_' .. i
end

local function loadMaterialsDir(dir)
  if loadedMaterialDirs[dir] then return end
  loadedMaterialDirs[dir] = true
  for _, filename in ipairs(FS:findFiles(dir, '*materials.json\t*.cs', -1, true, false) or {}) do
    if filename:find('.json', 1, true) then
      loadJsonMaterialsFile(filename)
    elseif TorqueScriptLua then
      TorqueScriptLua.exec(filename)
    end
  end
end

-- rename the part's own nodes / groups / break groups so they can't clash with the car's
local noRenameKeys = {information = true, slotType = true, partName = true, slots = true, slots2 = true, variables = true, components = true}
-- columns never renamed: mesh names, and powertrain type / device name / input device
local meshColumns = {flexbodies = {[1] = true}, props = {[1] = true, [2] = true}, powertrain = {[1] = true, [2] = true, [3] = true},
  -- controller file names, a thruster's electrics control, action ids: a JATO's are all "jato", its
  -- break group's name too
  controller = {[1] = true}, thrusters = {[5] = true}, actionsEnabled = {[1] = true}}

-- sections whose array rows start with node references (id1:, id2:, ...)
local nodeRefSections = {beams = true, hydros = true, triangles = true, quads = true, torsionbars = true}
local droppedRef = '__upa_dropped__'
-- values never renamed: coupler tags match another vehicle's tag (a pintle hitch's couplerTag
-- "pintle" is also its node and group name, a renamed one finds no trailer)
S.keepNameKeys = {couplerTag = true, tag = true, fifthwheelKey = true, kingpinKey = true,
  control = true, fileName = true, simpleFunction = true}

S.wheelSections = {pressureWheels = true, wheels = true, hubWheels = true, monoHubWheels = true,
  hubWheelsTSV = true, hubWheelsTSI = true, pressureWheelsTSV = true}
-- wheel row columns / options naming the groups of the nodes the wheel generator makes
S.wheelGroupKeys = {group = true, hubGroup = true, hubcapGroup = true, hubcapBreakGroup = true, breakGroup = true}

-- own node / group / break group names of a part go into names
local function collectPartNames(part, names)
  local function collectName(v)
    if type(v) == 'string' and v ~= '' then names[v] = true
    elseif type(v) == 'table' then for _, s in ipairs(v) do if type(s) == 'string' and s ~= '' then names[s] = true end end end
  end
  -- the hub / tire / hubcap groups of generated wheels ("wheel_RR", "tire_RR"): with two axles of
  -- the same donor, a tire mesh would grab the other wheel's tire nodes too (stretched tires)
  for sectionName, _ in pairs(S.wheelSections) do
    local section = part[sectionName]
    if type(section) == 'table' and type(section[1]) == 'table' then
      local cols = {}
      for i, colName in ipairs(section[1]) do
        if S.wheelGroupKeys[colName] then cols[#cols + 1] = i end
      end
      for r = 2, #section do
        local row = section[r]
        if type(row) == 'table' then
          if type(row[1]) == 'string' then
            for _, i in ipairs(cols) do collectName(row[i]) end
          end
          for k, v in pairs(row) do
            if S.wheelGroupKeys[k] then collectName(v)
            elseif type(v) == 'table' and not v[1] then
              for ok, ov in pairs(v) do if S.wheelGroupKeys[ok] then collectName(ov) end end
            end
          end
        end
      end
    end
  end
  for _, row in ipairs(part.nodes or {}) do
    if type(row) == 'table' then
      if type(row[1]) == 'string' and type(row[2]) == 'number' then names[row[1]] = true end
      for k, v in pairs(row) do
        if type(v) == 'table' and not v[1] then
          collectName(v.group) collectName(v.breakGroup) collectName(v.deformGroup)
        end
        if k == 'group' or k == 'breakGroup' or k == 'deformGroup' then collectName(v) end
      end
    end
  end
  for _, row in ipairs(part.beams or {}) do
    if type(row) == 'table' then
      for k, v in pairs(row) do
        if type(v) == 'table' and not v[1] then collectName(v.breakGroup) collectName(v.deformGroup) end
        if k == 'breakGroup' or k == 'deformGroup' then collectName(v) end
      end
    end
  end
end

-- a name with the prefix. A name made by an expression (a seat's occupant nodes:
-- "$='ocp'..$seatID..'ref'") gets it inside, so it still works out per seat: a prefix in front made
-- it a plain name, every seat's occupant then had the same nodes and their summed damping blew the
-- physics up at once
S.prefixName = function(prefix, name)
  if prefix == '' or type(name) ~= 'string' then return name end
  -- "$.1" is the game's shorthand for $prefix .. "1" (a shared off-road lamp, used four times on a
  -- roof rack, each slot handing it its own $prefix): it stays, the prefix goes into $prefix
  -- (renamePartRefs); in front of it all four lamps had the same nodes. So does every name made from
  -- $prefix ("$=$prefix" groups): it is prefixed already
  if name:sub(1, 2) == '$.' or name:find('$prefix', 1, true) then return name end
  if name:sub(1, 2) == '$=' then return "$='" .. prefix .. "'..(" .. name:sub(3) .. ')' end
  if name:sub(1, 1) == '$' then return "$='" .. prefix .. "'.." .. name end
  return prefix .. name
end

-- prefix every reference to a name in names; with stripExternal, node references in beams /
-- hydros / triangles... that point outside the set are cut (the part then hangs only on our welds).
-- aliasMap: foreign names to point at one of the car's own nodes instead (donor body point -> car node)
local function renamePartRefs(part, prefix, names, stripExternal, aliasMap)
  aliasMap = aliasMap or {}
  local function walk(t, skipCols)
    for k, v in pairs(t) do
      if type(v) == 'string' then
        local skip = (skipCols and type(k) == 'number' and skipCols[k]) or k == 'mesh' or S.keepNameKeys[k]
        if aliasMap[v] and not skip then
          t[k] = aliasMap[v]
        elseif names[v] and not skip then
          t[k] = S.prefixName(prefix, v)
        elseif stripExternal and type(k) == 'string' and k:sub(-1) == ':' then
          -- optional link option ("torqueJointNode1:" etc.) to a foreign node: a missing link
          -- target would make the loader throw the whole row (e.g. a wheel) away
          t[k] = nil
        end
      elseif type(v) == 'table' then
        walk(v, nil)
      end
    end
  end
  for sectionName, section in pairs(part) do
    if type(section) == 'table' and not noRenameKeys[sectionName] and section[1] == nil then
      -- a data section (a controller's settings): its own values name nodes too - the fifth wheel
      -- controller looks up "fifthwheelNode": "fwk2" by name and fails on a renamed node
      walk(section, nil)
    elseif type(section) == 'table' and not noRenameKeys[sectionName] then
      local cols = meshColumns[sectionName]
      local isRefSection = stripExternal and nodeRefSections[sectionName]
      for _, row in pairs(section) do
        if type(row) == 'table' then
          if isRefSection and type(row[1]) == 'string' and not row[1]:find(':', 1, true) then
            -- leading strings are node names: snapped -> car node, own -> prefixed, foreign -> dropped
            local i = 1
            local own, dropped = {}, false
            while type(row[i]) == 'string' do
              local ref = aliasMap[row[i]] or (names[row[i]] and S.prefixName(prefix, row[i]))
              if not ref and S.droppedRefs then S.droppedRefs[row[i]] = (S.droppedRefs[row[i]] or 0) + 1 end
              if ref then own[#own + 1] = ref else dropped = true end
              row[i] = ref or droppedRef
              i = i + 1
            end
            -- the part's nodes that held on to the donor's body: its mount points (S.mountRefs)
            if dropped and S.mountRefs then
              for _, ref in ipairs(own) do S.mountRefs[ref] = true end
            end
            for k = i, #row do
              if type(row[k]) == 'table' then walk(row[k], nil) end
            end
          else
            walk(row, cols)
          end
        end
      end
    end
  end
  -- the variables a part hands its sub parts in a slot ("$nodeRef": "rb3" of a light bulb, a sun
  -- visor): node and group names there are the part's own too - left as they were, the sub part sat
  -- on the car's own node of that name (out of place) or was thrown away
  local function renameVars(vars)
    for k, v in pairs(vars) do
      if type(v) == 'string' then
        if aliasMap[v] then vars[k] = aliasMap[v]
        elseif names[v] then vars[k] = S.prefixName(prefix, v)
        -- the $prefix a sub part names its nodes with ("$.1"): the extra's prefix goes in front
        elseif k == '$prefix' and prefix ~= '' and v:sub(1, #prefix) ~= prefix then vars[k] = S.prefixName(prefix, v) end
      end
    end
  end
  -- a part's own default $prefix (its "$." nodes when no slot hands it one)
  local varRows = prefix ~= '' and type(part.variables) == 'table' and part.variables
  local defaultCol
  for i, col in ipairs(varRows and type(varRows[1]) == 'table' and varRows[1] or {}) do
    if col == 'default' then defaultCol = i end
  end
  for r = 2, defaultCol and #varRows or 0 do
    local row = varRows[r]
    local v = type(row) == 'table' and row[1] == '$prefix' and row[defaultCol]
    if type(v) == 'string' and v:sub(1, #prefix) ~= prefix then row[defaultCol] = S.prefixName(prefix, v) end
  end
  for _, key in ipairs({'slots', 'slots2'}) do
    for _, row in pairs(type(part[key]) == 'table' and part[key] or {}) do
      if type(row) == 'table' then
        if type(row.variables) == 'table' then renameVars(row.variables) end
        for _, v in pairs(row) do
          if type(v) == 'table' and type(v.variables) == 'table' then renameVars(v.variables) end
        end
      end
    end
  end
  -- vehicle level sections that must stay the car's own
  part.refNodes = nil
  part.cameraExternal = nil
  part.cameraChase = nil
  -- the onboard cameras too (hood, driver, dash...): a donor's chassis / body brings its own "hood"
  -- camera on its own points - a second "hood" on the car (the game keeps one of them, often the
  -- donor's, hanging on points that may be cut off or far from the car's front)
  part.camerasInternal = nil
  part.camerasRelative = nil
  if type(part.cameras) == 'table' then part.cameras = nil end
end

-- names is shared by an extra part and its sub parts, so a sub part's references to its parent's
-- (already renamed) nodes get renamed too
local function prefixPart(part, prefix, names)
  collectPartNames(part, names)
  renamePartRefs(part, prefix, names, false)
end

local function addExtraSlots(rootPart, extras)
  local slots = rootPart.slots2 or rootPart.slots
  if not slots then
    rootPart.slots2 = {}
    slots = rootPart.slots2
  end
  for i, ex in ipairs(extras) do
    local mv, rt, pv = ex.move or {0, 0, 0}, ex.rot or {0, 0, 0}, ex.pivot or {0, 0, 0}
    table.insert(slots, {
      name = extraSlotPrefix .. i,
      allowTypes = {extraSlotType},
      denyTypes = {},
      default = extraAlias(i),
      description = 'Part Attacher: ' .. tostring(ex.part),
      -- jbeam applies higher indices first: rotate around the pivot, then move
      nodeMove = {x = mv[1], y = mv[2], z = mv[3]},
      nodeRotate1 = {x = rt[1], y = rt[2], z = rt[3], px = pv[1], py = pv[2], pz = pv[3]},
    })
  end
end

-- an added suspension (second rear axle) has no slot of the car to go into: one more slot on the
-- main part, holding the swap's alias part
S.addSwapSlots = function(rootPart, partSwaps)
  for kind, spec in pairs(type(partSwaps) == 'table' and partSwaps or {}) do
    if type(spec) == 'table' and spec.added then
      rootPart.slots2 = rootPart.slots2 or rootPart.slots or {}
      table.insert(rootPart.slots2, {
        name = 'upa_slot_' .. kind,
        allowTypes = {'upa_swap_' .. kind},
        denyTypes = {},
        default = 'upa_swap_' .. kind,
        description = 'Part Attacher: ' .. tostring(spec.part),
      })
    end
  end
end

-- slot name / type looks like a gearbox slot ("transmission", "gearbox", "transaxle")
local function isTransmissionSlot(s)
  if type(s) ~= 'table' then return false end
  local txt = tostring(s.name) .. ' ' .. tostring(s.type) .. ' ' .. (type(s.allowTypes) == 'table' and table.concat(s.allowTypes, ' ') or '')
  txt = txt:lower()
  return txt:find('transmission', 1, true) ~= nil or txt:find('gearbox', 1, true) ~= nil or txt:find('transaxle', 1, true) ~= nil
end

--------------------------------------------------------------------------------
-- engine swap v3 ("logic swap"): the car keeps its own engine block physics (nodes, beams, mounts,
-- gearbox links - nothing can break), only the engine DATA (torque curve, rpm, inertia, turbo /
-- supercharger, sounds) and the engine block MESH come from the donor
--------------------------------------------------------------------------------

-- data sections the combustion engine reads through names given in mainEngine
local engineRefKeys = {'soundConfig', 'soundConfigExhaust', 'turbocharger', 'supercharger', 'nitrousOxideInjection'}

-- keys holding node references (resolved to the donor's node numbers): these stay the car's own
local function isNodeKey(k)
  return type(k) == 'string' and (k:find(':', 1, true) ~= nil or k:lower():find('node', 1, true) ~= nil)
end

-- plain data copy (no cdata / functions), so it can live in the vehicle config
local function cleanCopy(v, depth)
  depth = depth or 0
  local t = type(v)
  if t == 'number' or t == 'string' or t == 'boolean' then return v end
  if t ~= 'table' or depth > 10 then return nil end
  local out = {}
  for k, x in pairs(v) do
    if type(k) == 'number' or type(k) == 'string' then
      local c = cleanCopy(x, depth + 1)
      if c ~= nil then out[k] = c end
    end
  end
  return out
end

-- the donor engine's final data, from a fully loaded vehicle (the ghost): ECU / internals / intake
-- parts have already been merged into mainEngine by the game's own loader
local function captureEngineData(vd)
  if type(vd) ~= 'table' or type(vd.mainEngine) ~= 'table' then return nil end
  local main = {}
  -- like powertrain init: the device row's inline options first, the section overrides them
  for _, d in pairs(vd.powertrain or {}) do
    if type(d) == 'table' and d.name == 'mainEngine' then
      for k, x in pairs(d) do
        if k ~= 'type' and k ~= 'name' and k ~= 'inputName' and k ~= 'inputIndex' and k ~= 'cid' and k ~= 'partOrigin' and k ~= 'partPath' and not isNodeKey(k) then
          main[k] = cleanCopy(x)
        end
      end
    end
  end
  for k, x in pairs(vd.mainEngine) do
    if not isNodeKey(k) then main[k] = cleanCopy(x) end
  end
  local data = {mainEngine = main}
  for _, key in ipairs(engineRefKeys) do
    local ref = main[key]
    if type(ref) == 'string' and type(vd[ref]) == 'table' then data[ref] = cleanCopy(vd[ref]) end
  end
  return data
end

-- put the donor engine data into the car (phase 2): keep the car's node references and fuel
local function applyEngineData(vehicle, data)
  if type(data) ~= 'table' or type(data.mainEngine) ~= 'table' then return false end
  -- start from the car's own data (radiator / cooling / fuel come from the car's other parts),
  -- then every engine characteristic of the donor on top; node references and fuel stay the car's
  local newMain = type(vehicle.mainEngine) == 'table' and deepcopy(vehicle.mainEngine) or {}
  for k, v in pairs(data.mainEngine) do
    if not isNodeKey(k) and k ~= 'energyStorage' and k ~= 'requiredEnergyType' then newMain[k] = deepcopy(v) end
  end
  -- the car's turbo / supercharger / nitrous don't belong to the donor engine
  for _, key in ipairs(engineRefKeys) do
    if data.mainEngine[key] == nil and key ~= 'soundConfig' and key ~= 'soundConfigExhaust' then newMain[key] = nil end
  end
  vehicle.mainEngine = newMain
  for k, v in pairs(data) do
    if k ~= 'mainEngine' then vehicle[k] = deepcopy(v) end
  end
  return true
end

-- part defines a gearbox powertrain device (manualGearbox, automaticGearbox, dctGearbox, cvtGearbox, sequentialGearbox)
local function isGearboxPart(part)
  if type(part) ~= 'table' or type(part.powertrain) ~= 'table' then return false end
  for _, row in ipairs(part.powertrain) do
    if type(row) == 'table' and type(row[1]) == 'string' and row[1]:find('Gearbox$') then return true end
  end
  return false
end

-- slot that holds the gearbox, judged by its name or by what its default part contains
local function slotHoldsGearbox(s, getPart)
  if isTransmissionSlot(s) then return true end
  if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' and getPart then
    local ok, part = pcall(getPart, s.default)
    return ok and isGearboxPart(part)
  end
  return false
end

-- the mod moves a donor part with nodeMove (index 0) and turns it with nodeRotate1 (index 1). jbeam
-- applies the higher index to a node first, so the donor's own moves / offsets / rotations (a wheel
-- slot's nodeOffset puts the wheels at the hubs) go 2 up and act before ours: left at index 0, a
-- wheel offset landed after our rotation, unrotated, and the wheels sat off their hubs (the brake
-- disc meshes drifted away from them)
S.shiftTransforms = function(t)
  if type(t) ~= 'table' then return end
  local renamed = {}
  for k, v in pairs(t) do
    local base, idx = type(k) == 'string' and k:match('^(node%u%l+)(%d*)$')
    if base == 'nodeOffset' or base == 'nodeMove' or base == 'nodeRotate' then
      renamed[#renamed + 1] = {k, base .. ((tonumber(idx) or 0) + 2), v}
    end
  end
  for _, r in ipairs(renamed) do t[r[1]] = nil end
  for _, r in ipairs(renamed) do t[r[2]] = r[3] end
end

-- every slot of a part, and the property rows of its node / mesh / prop sections
S.shiftPartTransforms = function(part)
  if type(part) ~= 'table' then return end
  for _, s in ipairs(part.slots2 or part.slots or {}) do S.shiftTransforms(s) end
  for sectionName, _ in pairs({nodes = true, flexbodies = true, props = true}) do
    for _, row in ipairs(type(part[sectionName]) == 'table' and part[sectionName] or {}) do
      if type(row) == 'table' and row[1] == nil then S.shiftTransforms(row) end
    end
  end
end

-- jbeam property rows that move/rotate every following row of this part (reset at the end so
-- other parts merged after it are not affected)
local transformSections = {nodes = true, flexbodies = true, props = true}
local function addTransformRows(part, spec)
  local mv, rt, pv = spec.move or {0, 0, 0}, spec.rot or {0, 0, 0}, spec.pivot or {0, 0, 0}
  S.shiftPartTransforms(part)
  for sectionName, section in pairs(part) do
    if transformSections[sectionName] and type(section) == 'table' and type(section[1]) == 'table' and type(section[1][1]) == 'string' then
      table.insert(section, 2, {
        nodeMove = {x = mv[1], y = mv[2], z = mv[3]},
        nodeRotate1 = {x = rt[1], y = rt[2], z = rt[3], px = pv[1], py = pv[2], pz = pv[3]},
      })
      table.insert(section, {nodeMove = '', nodeRotate1 = ''})
    end
  end
end

-- the donor engine, dressed up to sit in the car's engine slot, keep the car's gearbox and fuel
local function buildSwapEngine(ioCtx, swap)
  local donor, filename = origGetPart(ioCtx, swap.part)
  local orig = origGetPart(ioCtx, swap.replaces)
  if type(donor) ~= 'table' then
    log('E', logTag, 'engine swap: donor engine ' .. tostring(swap.part) .. ' not found, keeping the original')
    return orig
  end
  donor.partName = swapAlias
  local keptSlots = {}
  local function get(name) return origGetPart(ioCtx, name) end
  if type(orig) == 'table' then
    donor.slotType = orig.slotType
    if swap.keepTransmission ~= false then
      local dslots = donor.slots2 or donor.slots
      if not dslots then
        donor.slots2 = {}
        dslots = donor.slots2
      end
      for i = #dslots, 1, -1 do
        if slotHoldsGearbox(dslots[i], get) then table.remove(dslots, i) end
      end
      for _, s in ipairs(orig.slots2 or orig.slots or {}) do
        if slotHoldsGearbox(s, get) then
          local copy = deepcopy(s)
          keptSlots[copy] = true
          table.insert(dslots, copy)
        end
      end
    end
    -- run on the car's own tank / fuel type
    if type(donor.mainEngine) == 'table' and type(orig.mainEngine) == 'table' then
      donor.mainEngine.energyStorage = orig.mainEngine.energyStorage or donor.mainEngine.energyStorage
      donor.mainEngine.requiredEnergyType = orig.mainEngine.requiredEnergyType or donor.mainEngine.requiredEnergyType
    end
  end
  -- the block itself moves via property rows; everything that goes into its slots (intake, ECU,
  -- headers... whatever is picked later in the parts menu) gets the same move/rotate as slot options,
  -- which jbeam hands down to every sub part. The car's own gearbox slot stays untouched.
  local imports = type(swap.importNodes) == 'table' and #swap.importNodes > 0 and swap.importNodes or nil
  if imports and type(donor.nodes) ~= 'table' then donor.nodes = {{'id', 'posX', 'posY', 'posZ'}} end
  addTransformRows(donor, swap)
  if imports then
    -- the donor's body points its engine mounts hang on, as own nodes (welded to the car later)
    local at = 3
    for _, n in ipairs(imports) do
      if type(n) == 'table' and type(n[1]) == 'string' and type(n[2]) == 'number' then
        local weight = n[7] and 2 or math.min(40, math.max(8, tonumber(n[5]) or 10))
        local group = (type(n[6]) == 'string' or type(n[6]) == 'table') and n[6] or ''
        table.insert(donor.nodes, at, {n[1], n[2], n[3], n[4], {nodeWeight = weight, collision = false, selfCollision = false, group = group}})
        at = at + 1
      end
    end
  end
  local mv, rt, pv = swap.move or {0, 0, 0}, swap.rot or {0, 0, 0}, swap.pivot or {0, 0, 0}
  for _, s in ipairs(donor.slots2 or donor.slots or {}) do
    if type(s) == 'table' and not keptSlots[s] then
      s.nodeMove = {x = mv[1], y = mv[2], z = mv[3]}
      s.nodeRotate1 = {x = rt[1], y = rt[2], z = rt[3], px = pv[1], py = pv[2], pz = pv[3]}
    end
  end
  return donor, filename
end

local function partSwapAlias(kind)
  return 'upa_swap_' .. tostring(kind)
end

-- a donor part in the car's slot of the part it replaces (gearbox, suspension...); its own sub slots
-- (transfer case, struts, wheels...) come along and get the same move/rotate
local function buildSwapGearbox(ioCtx, swap, alias)
  local donor, filename = origGetPart(ioCtx, swap.part)
  local orig = origGetPart(ioCtx, swap.replaces)
  if type(donor) ~= 'table' then
    log('E', logTag, 'part swap: donor part ' .. tostring(swap.part) .. ' not found, keeping the original')
    return orig
  end
  donor.partName = alias or gearboxAlias
  if type(orig) == 'table' then
    donor.slotType = orig.slotType
  elseif swap.added and alias then
    donor.slotType = alias -- the slot the mod added for it
  end
  local hasImports = type(swap.importNodes) == 'table' and #swap.importNodes > 0
  if hasImports and type(donor.nodes) ~= 'table' then
    donor.nodes = {{'id', 'posX', 'posY', 'posZ'}}
  end
  addTransformRows(donor, swap)
  if hasImports then
    -- the donor's body points the tree hangs on, as own (light, non colliding) nodes right after the
    -- move/rotate row so they sit where the donor had them; they get welded to the car's body
    local at = 3
    -- the donor's body points are its frame: the car has its own, so together they weigh no more
    -- than a light subframe (120 kg; a pickup's ~75 frame points at 8-15 kg each hung ~1 t on every
    -- swapped suspension). Each keeps its share of the donor's mass; stabilizeNodes gives a point
    -- back what its beams need.
    local donorSum = 0
    for _, n in ipairs(swap.importNodes) do
      if type(n) == 'table' and type(n[1]) == 'string' and not n[7] and not n[1]:find('^upvf') then
        donorSum = donorSum + math.min(25, math.max(2, tonumber(n[5]) or 5))
      end
    end
    local share = math.min(1, 120 / math.max(1, donorSum))
    for _, n in ipairs(swap.importNodes) do
      if type(n) == 'table' and type(n[1]) == 'string' and type(n[2]) == 'number' then
        -- the virtual frame's corners (upvf) keep their mass; mesh-only points are light
        local w = math.min(25, math.max(2, tonumber(n[5]) or 5))
        local weight = n[7] and 1 or (n[1]:find('^upvf') and w or math.max(1.5, w * share))
        -- keep the donor's groups: shock / spring / subframe meshes bind to them (shock tops etc.)
        local group = (type(n[6]) == 'string' or type(n[6]) == 'table') and n[6] or ''
        table.insert(donor.nodes, at, {n[1], n[2], n[3], n[4], {nodeWeight = weight, collision = false, selfCollision = false, group = group}})
        at = at + 1
      end
    end
  end
  -- the beams the donor's frame / body held the tree's own nodes with (link mounts, shock tops...),
  -- each with its full properties inline after a reset row, so nothing leaks between them and the
  -- part's own beams
  if type(swap.frameBeams) == 'table' and #swap.frameBeams > 0 then
    if type(donor.beams) ~= 'table' then donor.beams = {{'id1:', 'id2:'}} end
    local reset = {beamType = '|NORMAL', beamPrecompression = 1, beamLongBound = 1, beamShortBound = 1,
      breakGroup = '', deformGroup = '', deformLimitExpansion = ''}
    donor.beams[#donor.beams + 1] = deepcopy(reset)
    for _, fb in ipairs(swap.frameBeams) do
      if type(fb) == 'table' and type(fb[1]) == 'string' and type(fb[2]) == 'string' then
        donor.beams[#donor.beams + 1] = {fb[1], fb[2], type(fb[3]) == 'table' and deepcopy(fb[3]) or {}}
      end
    end
    donor.beams[#donor.beams + 1] = deepcopy(reset)
  end
  local mv, rt, pv = swap.move or {0, 0, 0}, swap.rot or {0, 0, 0}, swap.pivot or {0, 0, 0}
  for _, s in ipairs(donor.slots2 or donor.slots or {}) do
    if type(s) == 'table' then
      s.nodeMove = {x = mv[1], y = mv[2], z = mv[3]}
      s.nodeRotate1 = {x = rt[1], y = rt[2], z = rt[3], px = pv[1], py = pv[2], pz = pv[3]}
    end
  end
  return donor, filename
end

-- node groups used by a raw part's nodes (meshes of other parts can be hung on these)
local function partNodeGroups(part)
  local groups, seen, current = {}, {}, nil
  for _, row in ipairs(type(part) == 'table' and type(part.nodes) == 'table' and part.nodes or {}) do
    if type(row) == 'table' then
      if row[1] == nil and row.group ~= nil then current = row.group end
      if type(row[1]) == 'string' and type(row[2]) == 'number' then
        local g = current
        if type(row[5]) == 'table' and row[5].group ~= nil then g = row[5].group end
        for _, s in ipairs(type(g) == 'table' and g or {g}) do
          if type(s) == 'string' and s ~= '' and not seen[s] then
            seen[s] = true
            groups[#groups + 1] = s
          end
        end
      end
    end
  end
  return groups
end

-- logic swap: the car's own engine part (physics untouched) wearing the donor engine's mesh, hung on
-- the groups of the car's engine block nodes and placed like the preview showed it
local function buildMeshSwapEngine(ioCtx, spec)
  local part, filename = origGetPart(ioCtx, spec.replaces)
  if type(part) ~= 'table' or spec.meshSwap == false then return part, filename end
  local donor, donorFile = origGetPart(ioCtx, spec.part)
  if type(donor) ~= 'table' or type(donor.flexbodies) ~= 'table' then return part, filename end

  local groups = partNodeGroups(part)
  if #groups == 0 then return part, filename end

  local mv, rt, pv = spec.move or {0, 0, 0}, spec.rot or {0, 0, 0}, spec.pivot or {0, 0, 0}
  local header = donor.flexbodies[1]
  local fb = {type(header) == 'table' and type(header[1]) == 'string' and deepcopy(header) or {'mesh', '[group]:', 'nonFlexMaterials'}}
  fb[#fb + 1] = {
    nodeMove = {x = mv[1], y = mv[2], z = mv[3]},
    nodeRotate1 = {x = rt[1], y = rt[2], z = rt[3], px = pv[1], py = pv[2], pz = pv[3]},
  }
  local meshes = 0
  for i = 2, #donor.flexbodies do
    local row = donor.flexbodies[i]
    if type(row) == 'table' and type(row[1]) == 'string' then
      local copy = deepcopy(row)
      copy[2] = deepcopy(groups)
      fb[#fb + 1] = copy
      meshes = meshes + 1
    elseif type(row) == 'table' and row[1] == nil then
      fb[#fb + 1] = deepcopy(row) -- property rows of the donor's list
    end
  end
  fb[#fb + 1] = {nodeMove = '', nodeRotate1 = ''}
  if meshes > 0 then
    part.flexbodies = fb
    -- the donor's spinning pulleys and belt tensioners are props, not meshes: they come too, on the
    -- car's block nodes, placed with the donor mesh (the car's own engine props went with its mesh)
    local okP, res = pcall(S.swapEngineProps, part, donor, donorFile, spec, groups)
    if not okP then log('W', logTag, 'engine swap props: ' .. tostring(res)) end
    -- a resized engine: its model (block, pulleys) grows / shrinks around the preview's pivot, before
    -- the move / turn; the physics stay the car's block
    local sc = S.extraScale(spec)
    if sc then S.scalePart({flexbodies = part.flexbodies}, sc) end
  end
  return part, filename
end

-- the game turns a prop's place with the jbeam move / turn, never the prop itself: a turned (or
-- resized) swapped engine gets its pulleys as plain meshes on the block (turned and sized like it,
-- they just don't spin); an engine as it sat on its donor keeps them spinning (props)
S.swapPropsStatic = function(spec)
  local rt = type(spec) == 'table' and type(spec.rot) == 'table' and spec.rot or {}
  for i = 1, 3 do
    if math.abs(tonumber(rt[i]) or 0) > 0.5 then return true end
  end
  return S.extraScale(spec) ~= nil
end

-- a resized swapped engine with "power by size" on: its torque (and so its kW at every rpm) goes
-- with the engine's volume - a bigger block, a bigger displacement (x1.30 all round = x2.20).
-- 1 at the real size or with it off; kept within x0.05 .. x25
S.enginePowerFactor = function(spec)
  if type(spec) ~= 'table' or spec.scalePower == false or spec.scale == nil then return 1 end
  local x, y, z = S.scaleAxes(spec.scale)
  return math.min(25, math.max(0.05, x * y * z))
end

-- in the loaded car: the combustion engine's torque curve and its intake / exhaust torque additions
-- times k (a turbo / supercharger boosts that torque, so they follow; nitrous adds its own fixed
-- power); the torque multiplier curve stays (it is a factor). Its friction and engine braking go
-- with it, so a shrunk engine still idles. Returns how many curve points changed.
S.scaleEngineTorque = function(vehicle, k)
  local name
  for _, d in pairs(type(vehicle.powertrain) == 'table' and vehicle.powertrain or {}) do
    if type(d) == 'table' and d.type == 'combustionEngine' and type(d.name) == 'string' and (not name or d.name == 'mainEngine') then name = d.name end
  end
  local sections = {}
  if name and type(vehicle[name]) == 'table' then sections[#sections + 1] = vehicle[name] end
  for _, d in pairs(type(vehicle.powertrain) == 'table' and vehicle.powertrain or {}) do
    if type(d) == 'table' and d.name == name then sections[#sections + 1] = d end -- inline device options
  end
  local n = 0
  for _, sec in ipairs(sections) do
    for _, key in ipairs({'friction', 'dynamicFriction', 'engineBrakeTorque'}) do
      if type(sec[key]) == 'number' then sec[key] = sec[key] * k end
    end
    for _, key in ipairs({'torque', 'torqueModIntake', 'torqueModExhaust'}) do
      local t = sec[key]
      if type(t) == 'table' and type(t[1]) == 'table' then
        local col = 2
        for i, h in ipairs(t[1]) do
          if h == 'torque' then col = i end
        end
        for i = 2, #t do
          local row = t[i]
          if type(row) == 'table' and type(row[col]) == 'number' then
            row[col] = row[col] * k
            n = n + 1
          end
        end
      end
    end
  end
  return n
end

-- the models of a props section as flexbody rows hung on these node groups (lights left out)
S.propMeshRows = function(props, groups)
  local rows = {}
  if type(props) ~= 'table' or type(props[1]) ~= 'table' then return rows end
  local col
  for i, h in ipairs(props[1]) do
    if h == 'mesh' then col = i end
  end
  if not col then return rows end
  for i = 2, #props do
    local mesh = type(props[i]) == 'table' and props[i][col]
    if type(mesh) == 'string' and mesh ~= '' and mesh ~= 'SPOTLIGHT' and mesh ~= 'POINTLIGHT' then
      rows[#rows + 1] = {mesh, deepcopy(groups)}
    end
  end
  return rows
end

-- a resized preview: its props (pulleys, fans...) would stay at their full size and place (the game
-- does not size props): as plain meshes on the part's own node groups they grow with it
S.propsToMeshes = function(part)
  if type(part) ~= 'table' or type(part.props) ~= 'table' then return end
  local groups = partNodeGroups(part)
  if #groups == 0 then return end
  local rows = S.propMeshRows(part.props, groups)
  if #rows == 0 then return end
  if type(part.flexbodies) ~= 'table' or type(part.flexbodies[1]) ~= 'table' then
    part.flexbodies = {{'mesh', '[group]:', 'nonFlexMaterials'}}
  end
  for _, row in ipairs(rows) do part.flexbodies[#part.flexbodies + 1] = row end
  -- the lights stay props (S.scalePart sizes them)
  local col
  for i, h in ipairs(part.props[1]) do
    if h == 'mesh' then col = i end
  end
  local keep, lights = {part.props[1]}, 0
  for i = 2, #part.props do
    local row = part.props[i]
    local mesh = type(row) == 'table' and col and row[col]
    if type(row) == 'table' and row[1] == nil then
      keep[#keep + 1] = row
    elseif mesh == 'SPOTLIGHT' or mesh == 'POINTLIGHT' then
      keep[#keep + 1] = row
      lights = lights + 1
    end
  end
  part.props = lights > 0 and keep or nil
end

-- the points of a raw part: name -> vec3, and a list {name, pos}
S.rawNodePositions = function(p)
  local byName, list = {}, {}
  for _, row in ipairs(type(p) == 'table' and type(p.nodes) == 'table' and p.nodes or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
      local pos = vec3(row[2], row[3], row[4])
      byName[row[1]] = pos
      list[#list + 1] = {name = row[1], pos = pos}
    end
  end
  return byName, list
end

-- a donor props section on the car's engine block: every prop's three nodes (idRef, idX, idY) are
-- the car's block nodes of the same name when its block has them (engines mostly name them alike:
-- e3l, e3r, e4l), else the block node nearest to where the donor's one sits (moved like the donor
-- mesh). Returns the new rows (header first) and how many props came, or nil.
-- carByName / carList: the car's block points (S.rawNodePositions); donorPos: name -> vec3 of the
-- donor's; mv: the donor mesh's move {x, y, z}
S.remapSwapProps = function(props, carByName, carList, donorPos, mv)
  if type(props) ~= 'table' or type(props[1]) ~= 'table' or #carList < 3 then return nil, 0 end
  local cols = {}
  for i, h in ipairs(props[1]) do
    if h == 'idRef:' or h == 'idX:' or h == 'idY:' then cols[#cols + 1] = i end
  end
  if #cols ~= 3 then return nil, 0 end
  local move = vec3(mv[1] or 0, mv[2] or 0, mv[3] or 0)
  local function pick(name, used)
    if type(name) ~= 'string' then return nil end
    if carByName[name] and not used[name] then return name end
    local p = donorPos[name]
    if not p then return nil end
    p = p + move
    local best, bestD = nil, math.huge
    for _, n in ipairs(carList) do
      if not used[n.name] then
        local d = (n.pos - p):squaredLength()
        if d < bestD then best, bestD = n.name, d end
      end
    end
    return best
  end
  local out, count = {deepcopy(props[1])}, 0
  for i = 2, #props do
    local row = props[i]
    if type(row) == 'table' and type(row[1]) == 'string' then
      local copy, used, ok = deepcopy(row), {}, true
      for _, c in ipairs(cols) do
        local n = pick(row[c], used)
        if not n then ok = false break end
        copy[c] = n
        used[n] = true
      end
      if ok then
        out[#out + 1] = copy
        count = count + 1
      end
    elseif type(row) == 'table' then
      out[#out + 1] = deepcopy(row) -- property rows of the donor's list
    end
  end
  return out, count
end

-- the donor engine's props in the car's engine part (see buildMeshSwapEngine); the donor's points
-- and its folder are kept for its tuning parts' props (prepareTuneParts)
S.swapDonorPos, S.swapDaeDir = {}, {}
S.swapEngineProps = function(part, donor, donorFile, spec, groups)
  local donorPos = S.rawNodePositions(donor)
  local carByName, carList = S.rawNodePositions(part)
  local dir = type(donorFile) == 'string' and donorFile:match('^(.*/)') or ''
  S.swapDonorPos[tostring(spec.part)] = donorPos
  S.swapDaeDir[tostring(spec.part)] = dir
  if S.swapPropsStatic(spec) then
    -- turned / resized: the pulleys as meshes on the block, in front of the list's reset row
    local rows = S.propMeshRows(donor.props, groups or {})
    local fb = part.flexbodies
    for _, row in ipairs(rows) do table.insert(fb, #fb, row) end
    part.props = nil
    log('I', logTag, string.format('engine swap: %d donor props (pulleys...) as fixed meshes (the engine is turned or resized)', #rows))
    return
  end
  local mv, rt, pv = spec.move or {0, 0, 0}, spec.rot or {0, 0, 0}, spec.pivot or {0, 0, 0}
  local rows, count = S.remapSwapProps(donor.props, carByName, carList, donorPos, mv)
  if not rows or count == 0 then
    part.props = nil
    return
  end
  -- marked like an added part's props (S.placeExtraProps gives them their model-file pivot), moved
  -- and turned like the donor mesh; the model file is looked for in the donor's folder first
  table.insert(rows, 2, {upaPropFix = true, upaScale = '', upaDaeDir = dir,
    nodeMove = {x = mv[1], y = mv[2], z = mv[3]},
    nodeRotate1 = {x = rt[1], y = rt[2], z = rt[3], px = pv[1], py = pv[2], pz = pv[3]}})
  rows[#rows + 1] = {upaPropFix = '', upaScale = '', upaDaeDir = '', nodeMove = '', nodeRotate1 = ''}
  part.props = rows
  log('I', logTag, string.format('engine swap: %d donor props (pulleys...) on the car\'s block', count))
end

local tuneSlotPrefix = 'upat_' -- donor engine tuning slots inside the car's engine part

-- does a slot hold engine data (ECU, internals, intake / turbo, supercharger, nitrous)?
local function slotHoldsEngineData(s, getPart)
  if type(s) ~= 'table' or slotHoldsGearbox(s, getPart) then return false end
  local txt = (tostring(s.name) .. ' ' .. (type(s.allowTypes) == 'table' and table.concat(s.allowTypes, ' ') or '')):lower()
  -- oil pans / mounts / headers belong to the block: they stay the car's own
  for _, w in ipairs({'oilpan', 'oil_pan', 'mount', 'header', 'exhaust', 'manifold'}) do
    if txt:find(w, 1, true) then return false end
  end
  local def = type(s.default) == 'string' and s.default ~= '' and getPart(s.default) or nil
  if type(def) == 'table' then
    -- engine data that points at nodes (oil pan nodes, torque reaction...) is part of the block
    if type(def.mainEngine) == 'table' then
      for k, _ in pairs(def.mainEngine) do
        if isNodeKey(k) then return false end
      end
    end
    return type(def.mainEngine) == 'table' or type(def.turbocharger) == 'table' or type(def.supercharger) == 'table'
      or type(def.nitrousOxideInjection) == 'table'
  end
  -- empty by default (nitrous, supercharger...): judge by the slot's name
  for _, w in ipairs({'ecu', 'intake', 'internals', 'turbo', 'supercharger', 'n2o', 'nitrous'}) do
    if txt:find(w, 1, true) then return true end
  end
  return false
end

-- logic swap v4: the car's engine part keeps its physics (nodes, beams, mounts, gearbox links),
-- takes the donor engine's base data and sounds, and swaps its tuning slots for the donor's, so the
-- donor ECU / internals / turbos can be picked in the normal parts menu (they come in physics-free)
local function buildLogicEngine(ioCtx, spec)
  local part, filename = buildMeshSwapEngine(ioCtx, spec)
  if (tonumber(spec.version) or 0) < 4 or type(part) ~= 'table' then return part, filename end
  local donor = origGetPart(ioCtx, spec.part)
  if type(donor) ~= 'table' then return part, filename end
  local function get(name)
    local ok, p = pcall(origGetPart, ioCtx, name)
    return ok and p or nil
  end

  -- base engine data: the donor's, with the car's node references and fuel
  if type(donor.mainEngine) == 'table' then
    local carMain = type(part.mainEngine) == 'table' and part.mainEngine or {}
    local newMain = {}
    for k, v in pairs(donor.mainEngine) do
      if not isNodeKey(k) then newMain[k] = deepcopy(v) end
    end
    -- the car's wiring stays the car's: its node / group references, fuel, the beams and deform
    -- groups of its own block, and the engine outputs its other devices hang on (the MD-Series air
    -- compressor and PTO sit on outputs 2 and 3: with the donor's single output the compressor got
    -- no speed and the vehicle Lua died)
    local carKeys = {energyStorage = true, requiredEnergyType = true, breakTriggerBeam = true,
      waterDamage = true, radiator = true, engineBlock = true}
    local function refsGroups(v)
      if type(v) ~= 'table' then return false end
      for key, _ in pairs(v) do
        if type(key) == 'string' and key:sub(-1) == ':' then return true end
      end
      return false
    end
    for k, v in pairs(carMain) do
      if isNodeKey(k) or carKeys[k] or (type(k) == 'string' and k:find('^deformGroups')) or refsGroups(v) then
        newMain[k] = deepcopy(v)
      end
    end
    local carPorts, donorPorts = tonumber(carMain.numberOfOutputPorts), tonumber(donor.mainEngine.numberOfOutputPorts)
    if carPorts or donorPorts then newMain.numberOfOutputPorts = math.max(carPorts or 1, donorPorts or 1) end
    -- the car's compression brake (truck controller) needs a curve the donor may not have
    if carMain.torqueCompressionBrake ~= nil and newMain.torqueCompressionBrake == nil then
      newMain.torqueCompressionBrake = deepcopy(carMain.torqueCompressionBrake)
    end
    part.mainEngine = newMain
    for _, key in ipairs({'soundConfig', 'soundConfigExhaust'}) do
      local ref = donor.mainEngine[key]
      if type(ref) == 'string' and type(donor[ref]) == 'table' then part[ref] = deepcopy(donor[ref]) end
    end
    -- the donor's tuning variables ($revLimiterRPM...) its data uses
    if type(donor.variables) == 'table' then
      if type(part.variables) ~= 'table' then
        part.variables = deepcopy(donor.variables)
      else
        for i, row in ipairs(donor.variables) do
          if i > 1 or not (type(row) == 'table' and row[1] == 'name') then table.insert(part.variables, deepcopy(row)) end
        end
      end
    end
  end

  -- slots: the car's structural ones stay (mounts, oil pan, headers, gearbox), its tuning ones go;
  -- the donor's tuning slots come in, moved like the donor mesh so their meshes sit on the block
  local mv, rt, pv = spec.move or {0, 0, 0}, spec.rot or {0, 0, 0}, spec.pivot or {0, 0, 0}
  local slots = {}
  for _, s in ipairs(part.slots2 or part.slots or {}) do
    if not slotHoldsEngineData(s, get) then slots[#slots + 1] = s end
  end
  local added = 0
  for _, s in ipairs(donor.slots2 or donor.slots or {}) do
    if slotHoldsEngineData(s, get) then
      local copy = deepcopy(s)
      copy.name = tuneSlotPrefix .. tostring(s.name or s.type)
      copy.allowTypes = copy.allowTypes or (s.type and {s.type}) or {}
      copy.denyTypes = copy.denyTypes or {}
      copy.type = nil
      copy.nodeMove = {x = mv[1], y = mv[2], z = mv[3]}
      copy.nodeRotate1 = {x = rt[1], y = rt[2], z = rt[3], px = pv[1], py = pv[2], pz = pv[3]}
      slots[#slots + 1] = copy
      added = added + 1
    end
  end
  part.slots2 = slots
  part.slots = nil
  log('I', logTag, string.format('engine logic swap: %d donor tuning slots in %s', added, tostring(spec.replaces)))
  local okUi, errUi = pcall(S.noteEngineUi, ioCtx, spec, donor, slots)
  if not okUi then log('W', logTag, 'engine swap parts menu names: ' .. tostring(errUi)) end
  return part, filename
end

-- the parts menu takes a part's name and its slots' names from the jbeam files as they were read:
-- after a logic swap the engine row still said the car's old engine ("2.0L I4 Diesel Engine") and the
-- donor's tuning slots showed their raw names ("upat_bastion_v8_ecu"). Noted per load (the vehicle's
-- ioCtx, which the menu reads with) and handed to the menu by S.wrappedAvailableParts: the donor
-- engine's own name, every slot of the swapped engine with its real name ("Engine Management").
-- The slot ids themselves keep the prefix (the unify step finds the donor's tuning parts by it).
S.engineUi = setmetatable({}, {__mode = 'k'})
S.noteEngineUi = function(ioCtx, spec, donor, slots)
  if type(ioCtx) ~= 'table' or type(spec) ~= 'table' or type(spec.replaces) ~= 'string' then return end
  local info = type(donor) == 'table' and type(donor.information) == 'table' and donor.information or {}
  local slotUi = {}
  for _, s in ipairs(type(slots) == 'table' and slots or {}) do
    local name = type(s) == 'table' and (s.name or s.type)
    if type(name) == 'string' then
      local desc = s.description
      if type(desc) ~= 'string' or desc == '' then
        -- no description of its own: its name without our prefix and the donor's model, readable
        local short = name
        if short:sub(1, #tuneSlotPrefix) == tuneSlotPrefix then short = short:sub(#tuneSlotPrefix + 1) end
        if type(spec.model) == 'string' and spec.model ~= '' and short:sub(1, #spec.model + 1) == spec.model .. '_' then
          short = short:sub(#spec.model + 2)
        end
        short = short:gsub('_', ' ')
        desc = short:sub(1, 1):upper() .. short:sub(2)
      end
      slotUi[name] = {name = name, type = s.type, allowTypes = s.allowTypes, denyTypes = s.denyTypes,
        description = desc, coreSlot = s.coreSlot}
    end
  end
  S.engineUi[ioCtx] = S.engineUi[ioCtx] or {}
  S.engineUi[ioCtx][spec.replaces] = {
    description = type(info.name) == 'string' and info.name ~= '' and info.name or nil,
    slotInfoUi = slotUi,
  }
end

-- jbeamIO.getAvailableParts, for the parts menu: a swapped engine's entry shows the donor's names
-- (a copy: the game's cached entry stays as it is, the same model without a swap shows its own)
-- (an entry: description / slotInfoUi replace the part's; addSlots joins its slot list (the main
-- part's added slots); create: a made-up part no file has - an added part's alias - is listed too)
S.wrappedAvailableParts = function(ioCtx, ...)
  local res = S.origAvailableParts(ioCtx, ...)
  local ui = type(ioCtx) == 'table' and S.engineUi[ioCtx]
  if type(res) ~= 'table' or not ui then return res end
  for partName, names in pairs(ui) do
    local entry = res[partName]
    if type(entry) ~= 'table' and names.create then entry = {description = partName, authors = ''} end
    if type(entry) == 'table' then
      local copy = {}
      for k, v in pairs(entry) do copy[k] = v end
      copy.description = names.description or copy.description
      copy.slotInfoUi = names.slotInfoUi or copy.slotInfoUi
      if type(names.addSlots) == 'table' then
        local slots = {}
        for k, v in pairs(type(copy.slotInfoUi) == 'table' and copy.slotInfoUi or {}) do slots[k] = v end
        for k, v in pairs(names.addSlots) do slots[k] = v end
        copy.slotInfoUi = slots
      end
      res[partName] = copy
    end
  end
  return res
end

-- the parts menu's names of an added part (S.wrappedAvailableParts): noted per load
S.noteUi = function(ioCtx, partName, entry)
  if type(ioCtx) ~= 'table' or type(partName) ~= 'string' then return end
  S.engineUi[ioCtx] = S.engineUi[ioCtx] or {}
  local cur = S.engineUi[ioCtx][partName] or {}
  for k, v in pairs(entry) do
    if k == 'addSlots' and type(cur.addSlots) == 'table' then
      for sk, sv in pairs(v) do cur.addSlots[sk] = sv end
    else
      cur[k] = v
    end
  end
  S.engineUi[ioCtx][partName] = cur
end

-- a slot list (slots2) as the parts menu takes it: name -> {name, allowTypes, denyTypes, description}
S.slotUiOf = function(slots)
  local out = {}
  for _, s in ipairs(type(slots) == 'table' and slots or {}) do
    local name = type(s) == 'table' and (s.name or s.type)
    if type(name) == 'string' then
      out[name] = {name = name, type = s.type, allowTypes = s.allowTypes, denyTypes = s.denyTypes,
        description = s.description, coreSlot = s.coreSlot}
    end
  end
  return out
end

--------------------------------------------------------------------------------
-- mesh only ("static mesh"): just a part's model, no physics of its own. The model needs nodes of
-- its groups to hang on (a radiator's mesh hangs on its own car's radiator support): those come
-- along as light, non colliding points, glued softly to each other and later to the car's body.
--------------------------------------------------------------------------------

-- the points a part's meshes hang on: its own nodes, and the donor car's nodes of the mesh groups
-- (default parts), as {name, x, y, z, group}; at most 80, nearest to the middle
S.meshNodesFor = function(model, partName)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'})
  if not okCtx or not ioCtx then return {} end
  local part = jbeamIO.getPart(ioCtx, partName)
  if type(part) ~= 'table' then return {} end
  local groups = {}
  for _, row in ipairs(type(part.flexbodies) == 'table' and part.flexbodies or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'mesh' and type(row[2]) == 'table' then
      for _, g in ipairs(row[2]) do if type(g) == 'string' then groups[g] = true end end
    end
  end
  if next(groups) == nil then
    -- only props (a hydraulic handbrake): the donor car's nodes they hang on (idRef, idX, idY)
    local pr, want, pts = part.props, {}, {}
    if type(pr) ~= 'table' then return pts end
    for _, c in ipairs(S.propNodeColumns(pr)) do
      for r = 2, #pr do
        local row = pr[r]
        if type(row) == 'table' and row[1] ~= nil and type(row[c]) == 'string' and row[c] ~= '' then want[row[c]] = true end
      end
    end
    local pos, missing = S.donorNodePositions(model, want), {}
    for name in pairs(want) do if not pos[name] then missing[name] = true end end
    if next(missing) and type(part.slotType) == 'string' then
      -- not on the donor's default parts (the Vivace's lever sits on its race interior's shifter):
      -- the nodes of the parts that offer its slot
      local st = part.slotType
      local okA, avail = pcall(jbeamIO.getAvailableParts, ioCtx)
      for pname, info in pairs(okA and type(avail) == 'table' and avail or {}) do
        local holds = false
        for slotName, s in pairs(type(info) == 'table' and type(info.slotInfoUi) == 'table' and info.slotInfoUi or {}) do
          if type(s) == 'table' then
            for _, t in ipairs(type(s.allowTypes) == 'table' and s.allowTypes or {s.type or slotName}) do
              if t == st then holds = true end
            end
          end
        end
        if holds and next(missing) then
          local okP, p = pcall(origGetPart or jbeamIO.getPart, ioCtx, pname)
          for _, row in ipairs(okP and type(p) == 'table' and type(p.nodes) == 'table' and p.nodes or {}) do
            if type(row) == 'table' and type(row[1]) == 'string' and missing[row[1]]
              and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
              pos[row[1]] = vec3(row[2], row[3], row[4])
              missing[row[1]] = nil
            end
          end
        end
      end
    end
    -- one place only: the nodes of the first prop whose three nodes are all there (a handbrake lists
    -- its manual, LHD and sequential shifter places; on a car just one of them exists)
    local cols = S.propNodeColumns(pr)
    for r = 2, #pr do
      local row, all = pr[r], #cols > 0
      if type(row) == 'table' and row[1] ~= nil then
        for _, c in ipairs(cols) do if not (type(row[c]) == 'string' and pos[row[c]]) then all = false end end
        if all then
          for _, c in ipairs(cols) do
            local p = pos[row[c]]
            if p then pts[#pts + 1] = {row[c], p.x, p.y, p.z, ''}; pos[row[c]] = nil end
          end
          return pts
        end
      end
    end
    return pts
  end
  local out, seen, ownCount = {}, {}, 0
  local function take(p, all)
    local group, engineGroup
    for _, row in ipairs(type(p.nodes) == 'table' and p.nodes or {}) do
      if type(row) == 'table' then
        if row[1] == nil and row.group ~= nil then group = row.group end
        if row[1] == nil and row.engineGroup ~= nil then engineGroup = row.engineGroup end
        if type(row[1]) == 'string' and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
          local g = (type(row[5]) == 'table' and row[5].group ~= nil) and row[5].group or group
          local eg = (type(row[5]) == 'table' and row[5].engineGroup ~= nil) and row[5].engineGroup or engineGroup
          local inGroup = false
          for _, s in ipairs(type(g) == 'table' and g or {g}) do if groups[s] then inGroup = true end end
          if (all or inGroup) and not seen[row[1]] then
            seen[row[1]] = true
            -- the part's own air intake points (snorkel) stay intake points as a model only part too
            out[#out + 1] = {row[1], row[2], row[3], row[4], inGroup and deepcopy(g) or '', (all and S.isIntakeGroup(eg)) and deepcopy(eg) or nil}
          end
        end
      end
    end
  end
  take(part, true)
  ownCount = #out
  local visited = {}
  local function rec(name, depth)
    if depth > 30 or visited[name] then return end
    visited[name] = true
    local p = jbeamIO.getPart(ioCtx, name)
    if type(p) ~= 'table' then return end
    if name ~= partName then take(p, false) end
    for _, s in ipairs(p.slots2 or p.slots or {}) do
      if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' then rec(s.default, depth + 1) end
    end
  end
  local main = jbeamIO.getMainPartName(ioCtx)
  if main then rec(main, 0) end
  if #out > 80 then
    local c = vec3()
    for _, n in ipairs(out) do c = c + vec3(n[2], n[3], n[4]) end
    c = c / #out
    local own, rest = {}, {}
    for i, n in ipairs(out) do
      if i <= ownCount then own[#own + 1] = n else rest[#rest + 1] = n end
    end
    table.sort(rest, function(a, b) return vec3(a[2], a[3], a[4]):squaredDistance(c) < vec3(b[2], b[3], b[4]):squaredDistance(c) end)
    out = own
    for i = 1, math.max(0, 80 - #own) do if rest[i] then out[#out + 1] = rest[i] end end
  end
  return out
end

-- where the named nodes are on a donor car: its default parts, from its main part down.
-- want: {name = true}; returns {name = vec3} for those found
S.donorNodePositions = function(model, want)
  local pos = {}
  local left = 0
  for _ in pairs(want) do left = left + 1 end
  if left == 0 then return pos end
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'})
  if not okCtx or not ioCtx then return pos end
  local seen = {}
  local function find(name, depth)
    if left == 0 or depth > 30 or type(name) ~= 'string' or name == '' or seen[name] then return end
    seen[name] = true
    local okP, p = pcall(origGetPart, ioCtx, name)
    if not okP or type(p) ~= 'table' then return end
    for _, row in ipairs(type(p.nodes) == 'table' and p.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and want[row[1]] and not pos[row[1]]
        and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
        pos[row[1]] = vec3(row[2], row[3], row[4])
        left = left - 1
      end
    end
    for _, s in ipairs(p.slots2 or p.slots or {}) do
      if type(s) == 'table' then find(s.default, depth + 1) end
    end
  end
  local okM, main = pcall(jbeamIO.getMainPartName, ioCtx)
  if okM and main then find(main, 0) end
  return pos
end

-- the columns of a props list that name its nodes (idRef, idX, idY)
S.propNodeColumns = function(pr)
  local cols = {}
  for i, h in ipairs(type(pr) == 'table' and type(pr[1]) == 'table' and pr[1] or {}) do
    if h == 'idRef:' or h == 'idX:' or h == 'idY:' then cols[#cols + 1] = i end
  end
  return cols
end

-- a part that is only a gauge screen's logic: a gauge screen controller (an HTML cluster), no points
-- and no meshes of its own (the digidash's "Race Dash Software" with its cells below it)
S.isScreenLogicPart = function(ioCtx, name)
  local okP, part = pcall(origGetPart, ioCtx, name)
  if not okP or type(part) ~= 'table' then return false end
  for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' then return false end
  end
  for _, row in ipairs(type(part.flexbodies) == 'table' and part.flexbodies or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'mesh' then return false end
  end
  for i, row in ipairs(type(part.controller) == 'table' and part.controller or {}) do
    if i > 1 and type(row) == 'table' and type(row[1]) == 'string' and S.isGaugeDisplay(row[1]) then return true end
  end
  return false
end

-- the part itself, cut down to its meshes on those points (no beams, data or slots of its own) -
-- and its props (gauge needles) on their nodes, with its gauge screens. model: the donor, where the
-- needles' nodes the mesh points lack are looked up (a gauge cluster is all on its car's dashboard
-- nodes: as "model only" it had a face and no needles)
S.buildMeshOnlyPart = function(ioCtx, partName, meshNodes, model)
  local part, filename = origGetPart(ioCtx, partName)
  if type(part) ~= 'table' then return part, filename end
  -- (glowMap too: the Vivace race gauges switch their old screen to its "off" texture with it, else
  -- that screen asks for a gauge texture nothing makes - "no texture")
  local out = {partName = part.partName, slotType = part.slotType, information = part.information, flexbodies = part.flexbodies,
    glowMap = part.glowMap}
  -- the slots of its gauge screen's logic (the race dash's digidash software: the screen's
  -- controller and its cells, data only) - the rest of its slots stay empty
  local slotKey = part.slots2 and 'slots2' or (part.slots and 'slots' or nil)
  if slotKey then
    local kept, screens = {}, 0
    for _, s in ipairs(part[slotKey]) do
      if type(s) == 'table' and type(s.default) == 'string' then
        if s.default ~= '' and S.isScreenLogicPart(ioCtx, s.default) then
          kept[#kept + 1] = s
          screens = screens + 1
        end
      elseif type(s) == 'table' and s[1] ~= nil then
        kept[#kept + 1] = s -- a header row
      end
    end
    if screens > 0 then out[slotKey] = kept end
  end
  local nodes = {{'id', 'posX', 'posY', 'posZ'}, {collision = false, selfCollision = false, staticCollision = false, nodeWeight = 1}}
  local list, have = {}, {}
  for _, n in ipairs(type(meshNodes) == 'table' and meshNodes or {}) do
    if type(n) == 'table' and type(n[1]) == 'string' and type(n[2]) == 'number' then
      nodes[#nodes + 1] = {n[1], n[2], n[3], n[4], {group = n[5] or '', engineGroup = n[6]}}
      list[#list + 1] = {name = n[1], pos = vec3(n[2], n[3], n[4])}
      have[n[1]] = true
    end
  end
  local pr = part.props
  local cols = S.propNodeColumns(pr)
  if #cols > 0 then
    local want, any = {}, false
    for r = 2, #pr do
      local row = pr[r]
      if type(row) == 'table' and row[1] ~= nil then
        for _, c in ipairs(cols) do
          if type(row[c]) == 'string' and row[c] ~= '' and not have[row[c]] then want[row[c]], any = true, true end
        end
      end
    end
    if any and model then
      for name, p in pairs(S.donorNodePositions(model, want)) do
        nodes[#nodes + 1] = {name, p.x, p.y, p.z, {group = ''}}
        list[#list + 1] = {name = name, pos = p}
        have[name] = true
      end
    end
    -- the props whose three nodes are there (the others would only be thrown away by the game)
    local keep = {pr[1]}
    for r = 2, #pr do
      local row = pr[r]
      if type(row) == 'table' and row[1] == nil then
        keep[#keep + 1] = row
      elseif type(row) == 'table' then
        local ok = true
        for _, c in ipairs(cols) do
          if type(row[c]) == 'string' and row[c] ~= '' and not have[row[c]] then ok = false end
        end
        if ok then keep[#keep + 1] = row end
      end
    end
    out.props = keep
  end
  -- its gauge screens (an HTML gauge cluster) and their data modules, with their settings
  if type(part.controller) == 'table' then
    local rows = {part.controller[1]}
    for i = 2, #part.controller do
      local row = part.controller[i]
      local file = type(row) == 'table' and row[1]
      if type(file) == 'string' and (S.isGaugeDisplay(file) or file:find('^gauges/customModules/')) then
        rows[#rows + 1] = row
        local name = type(row[2]) == 'table' and type(row[2].name) == 'string' and row[2].name or file
        if type(part[name]) == 'table' then out[name] = part[name] end
      end
    end
    if #rows > 1 then out.controller = rows end
  end
  out.nodes = nodes
  -- every point glued to its 6 nearest: soft, never breaking, the model just follows
  local beams = {{'id1:', 'id2:'}, {beamType = '|NORMAL', beamSpring = 200000, beamDamp = 10, beamDeform = math.huge, beamStrength = math.huge}}
  local seenPair = {}
  for i, a in ipairs(list) do
    local near = {}
    for j, b in ipairs(list) do
      local d = a.pos:distance(b.pos)
      if j ~= i and d > 0.01 then near[#near + 1] = {j = j, d = d} end
    end
    table.sort(near, function(x, y) return x.d < y.d end)
    for m = 1, math.min(6, #near) do
      local j = near[m].j
      local key = math.min(i, j) .. ':' .. math.max(i, j)
      if not seenPair[key] then
        seenPair[key] = true
        beams[#beams + 1] = {a.name, list[j].name}
      end
    end
  end
  out.beams = beams
  return out, filename
end

-- grow / shrink a part around a point (sc = {x, y, z factors, pivot x, y, z}; the old {factor,
-- pivot x, y, z} too): its node positions and its meshes (flexbody pos / scale), before the slot's
-- own rotate / move. Beams get their new lengths at spawn. Each axis on its own: a mesh turned by
-- its flexbody rot gets stretched along the car's axes, not its own.
-- keep (optional): function(mesh, groups) -> true for a placed mesh (one with a pos) that only moves
-- and keeps its size (a scaled suspension's brake discs / calipers); nodeDelta (optional): node name
-- -> {dx, dy, dz} for nodes that only move by that (a scaled suspension's wheel axle nodes)
S.scalePart = function(part, sc, keep, nodeDelta)
  if type(part) ~= 'table' or type(sc) ~= 'table' then return end
  local f, p
  if sc[6] ~= nil then
    f = {tonumber(sc[1]) or 1, tonumber(sc[2]) or 1, tonumber(sc[3]) or 1}
    p = {tonumber(sc[4]) or 0, tonumber(sc[5]) or 0, tonumber(sc[6]) or 0}
  else
    local s = tonumber(sc[1]) or 1
    f = {s, s, s}
    p = {tonumber(sc[2]) or 0, tonumber(sc[3]) or 0, tonumber(sc[4]) or 0}
  end
  if f[1] <= 0 or f[2] <= 0 or f[3] <= 0 then return end
  if math.abs(f[1] - 1) < 1e-4 and math.abs(f[2] - 1) < 1e-4 and math.abs(f[3] - 1) < 1e-4 then return end
  -- a number, or a jbeam expression / variable ("$=...", "$name") wrapped into a new expression
  local function exprOf(v)
    if type(v) == 'string' and v:sub(1, 1) == '$' then return v:sub(1, 2) == '$=' and v:sub(3) or v end
  end
  local function scaled(v, axis)
    local s = f[axis]
    local c = p[axis] * (1 - s)
    if type(v) == 'number' then return v * s + c end
    local expr = exprOf(v)
    return expr and string.format('$=(%s)*%.6g+%.6g', expr, s, c) or v
  end
  local function times(v, axis)
    local s = f[axis]
    if type(v) == 'number' then return v * s end
    local expr = exprOf(v)
    return expr and string.format('$=(%s)*%.6g', expr, s) or s
  end
  for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'id' then
      local d = type(nodeDelta) == 'table' and nodeDelta[row[1]]
      for axis = 1, 3 do
        if d then row[axis + 1] = S.linExpr(row[axis + 1], 1, d[axis]) else row[axis + 1] = scaled(row[axis + 1], axis) end
      end
    end
  end
  -- mesh: vertex -> pos + rot * (scale * vertex), so around p: pos' = s * pos + (1 - s) * p, scale' = s * scale
  local fb = part.flexbodies
  if type(fb) == 'table' and type(fb[1]) == 'table' and type(fb[1][1]) == 'string' then
    local headerSize = #fb[1]
    local curPos, curScale
    for r = 2, #fb do
      local row = fb[r]
      if type(row) == 'table' then
        if row[1] == nil then
          -- a property row: its pos / scale count for the rows below it
          if row.pos ~= nil then curPos = type(row.pos) == 'table' and row.pos or nil end
          if row.scale ~= nil then curScale = type(row.scale) == 'table' and row.scale or nil end
        elseif type(row[1]) == 'string' then
          for i = #row + 1, headerSize do row[i] = {} end
          local opts = row[headerSize + 1]
          if type(opts) ~= 'table' then
            opts = {}
            row[headerSize + 1] = opts
          end
          local pos = type(opts.pos) == 'table' and opts.pos or curPos or {}
          local scl = type(opts.scale) == 'table' and opts.scale or curScale or {}
          local keepSize = keep and (type(opts.pos) == 'table' or curPos ~= nil) and keep(row[1], row[2])
          opts.pos = {x = scaled(pos.x or 0, 1), y = scaled(pos.y or 0, 2), z = scaled(pos.z or 0, 3)}
          if not keepSize then
            opts.scale = {x = times(scl.x or 1, 1), y = times(scl.y or 1, 2), z = times(scl.z or 1, 3)}
          end
        end
      end
    end
  end
  S.scaleLights(part, f, exprOf)
  S.scaleThrusters(part, f, exprOf)
end

-- a * v + b for a number or a jbeam expression / variable ("$=...", "$name"); nil / '' count as 0
S.linExpr = function(v, a, b)
  if v == nil or v == '' then v = 0 end
  if type(v) == 'number' then return v * a + b end
  if type(v) == 'string' and v:sub(1, 1) == '$' then
    return string.format('$=(%s)*%.6g+%.6g', v:sub(1, 2) == '$=' and v:sub(3) or v, a, b)
  end
  return v
end

-- a suspension (a swapped part's tree) grown / shrunk while its wheels keep their size; sc = {x, y,
-- z factors, pivot x, y, z}. entries: the tree's unify journal entries; root: a part above them that
-- is no entry (a preview's main part); rootOptions: the slot options the tree's top came with.
-- The wheel side - the parts under a slot with a nodeOffset (rims, tires, hubcaps, often the axle
-- nodes the rims bring), which that offset places at the hubs - is not scaled: the offset follows the
-- hub to its new place. Axle nodes of the suspension's own only move with their hub too, brake meshes
-- (discs, calipers, drums) keep their size. Everything else gets S.scalePart. Returns a log line.
S.scaleSwapTree = function(entries, sc, root, rootOptions)
  local f = {tonumber(sc[1]) or 1, tonumber(sc[2]) or 1, tonumber(sc[3]) or 1}
  local p = {tonumber(sc[4]) or 0, tonumber(sc[5]) or 0, tonumber(sc[6]) or 0}
  local function sig(v)
    return type(v) == 'table' and string.format('%s|%s|%s', tostring(v.x), tostring(v.y), tostring(v.z)) or ''
  end
  local function eachNode(part, fn)
    for _, row in ipairs(type(part) == 'table' and type(part.nodes) == 'table' and part.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'id'
        and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
        fn(row[1], row[2], row[3], row[4])
      end
    end
  end
  local function mean(t)
    local s = 0
    for _, v in ipairs(t) do s = s + v end
    return #t > 0 and s / #t or nil
  end
  -- the wheel side: entries grouped by the offset they came with (one wheel slot: both sides)
  local plain, groups, order = {}, {}, {}
  if type(root) == 'table' then plain[#plain + 1] = root end
  for _, entry in ipairs(entries) do
    local opts, key = entry[4], nil
    if type(opts) == 'table' then
      local keys = {}
      for k, v in pairs(opts) do
        if type(k) == 'string' and k:match('^nodeOffset%d*$') and type(v) == 'table'
          and not (type(rootOptions) == 'table' and sig(rootOptions[k]) == sig(v)) then keys[#keys + 1] = k end
      end
      table.sort(keys)
      key = keys[1]
    end
    if key then
      local id = key .. '#' .. sig(opts[key])
      local g = groups[id]
      if not g then
        g = {key = key, value = opts[key], entries = {}}
        groups[id] = g
        order[#order + 1] = g
      end
      g.entries[#g.entries + 1] = entry
    elseif type(entry[2]) == 'table' then
      plain[#plain + 1] = entry[2]
    end
  end
  -- the scaled parts' node places, and the wheels: their generated node groups (meshes on those are
  -- wheel side meshes), and the axle nodes the scaled parts hold themselves
  local pos, wheelGroups = {}, {}
  for _, part in ipairs(plain) do
    eachNode(part, function(name, x, y, z) pos[name] = {x, y, z} end)
  end
  local axles = {}
  local function readWheels(part)
    for sectionName, section in pairs(type(part) == 'table' and part or {}) do
      if S.wheelSections[sectionName] and type(section) == 'table' and type(section[1]) == 'table' then
        local col = {}
        for i, h in ipairs(section[1]) do
          if type(h) == 'string' then col[(h:gsub(':$', ''))] = i end
        end
        for r = 2, #section do
          local row = section[r]
          if type(row) == 'table' and type(row[1]) == 'string' then
            for _, k in ipairs({'group', 'hubGroup'}) do
              if col[k] and type(row[col[k]]) == 'string' and row[col[k]] ~= '' then wheelGroups[row[col[k]]] = true end
            end
            local n1, n2 = col.node1 and row[col.node1], col.node2 and row[col.node2]
            if type(n1) == 'string' and type(n2) == 'string' then axles[#axles + 1] = {n1, n2} end
          end
        end
      end
    end
  end
  for _, part in ipairs(plain) do readWheels(part) end
  for _, g in ipairs(order) do
    for _, entry in ipairs(g.entries) do readWheels(entry[2]) end
  end
  -- axle nodes of the scaled parts' own: both move by their middle's shift (the wheel stays as wide)
  local nodeDelta, freeMids = {}, {}
  for _, ax in ipairs(axles) do
    local a, b = pos[ax[1]], pos[ax[2]]
    if a and b and not nodeDelta[ax[1]] then
      local mid = {(a[1] + b[1]) * 0.5, (a[2] + b[2]) * 0.5, (a[3] + b[3]) * 0.5}
      local d = {(f[1] - 1) * (mid[1] - p[1]), (f[2] - 1) * (mid[2] - p[2]), (f[3] - 1) * (mid[3] - p[3])}
      nodeDelta[ax[1]], nodeDelta[ax[2]] = d, d
      freeMids[#freeMids + 1] = mid
    end
  end
  -- every wheel slot: its offset moves the wheel side where the hub went
  local wheelParts, freeUsed = 0, 0
  for _, g in ipairs(order) do
    local rx, lx, ys, zs = {}, {}, {}, {}
    local function add(x, y, z)
      if x < -1e-4 then rx[#rx + 1] = x elseif x > 1e-4 then lx[#lx + 1] = x end
      ys[#ys + 1] = y
      zs[#zs + 1] = z
    end
    -- the wheel side's own nodes (axle nodes the rims bring), before the offset: the offset grows with
    -- the suspension (a * offset) and K adds the rest
    for _, entry in ipairs(g.entries) do eachNode(entry[2], function(_, x, y, z) add(x, y, z) end) end
    local a = {f[1], f[2], f[3]}
    if #ys == 0 then
      -- meshes only: they sit around axle nodes of the suspension's own, which only move
      local oy = type(g.value) == 'table' and tonumber(g.value.y) or nil
      for _, m in ipairs(freeMids) do
        if not oy or math.abs(m[2] - oy) < 0.4 then add(m[1], m[2], m[3]) end
      end
      if #ys > 0 then
        a = {1, 1, 1}
        freeUsed = freeUsed + 1
      end
    end
    local mR, mL = mean(rx), mean(lx)
    local my, mz = mean(ys) or 0, mean(zs) or 0
    local kx, shift = 0, nil
    if mR and mL then
      kx = (f[1] - 1) * (mL - mR) * 0.5
      shift = (f[1] - 1) * ((mL + mR) * 0.5 - p[1])
    elseif mL then
      kx = (f[1] - 1) * (mL - p[1])
    elseif mR then
      kx = -(f[1] - 1) * (mR - p[1])
    end
    local v = g.value
    local new = {x = S.linExpr(v.x, a[1], kx), y = S.linExpr(v.y, a[2], (f[2] - 1) * (my - p[2])),
      z = S.linExpr(v.z, a[3], (f[3] - 1) * (mz - p[3]))}
    -- the offset is mirrored (x away from the middle): a pivot off the axle's middle shifts both sides
    local moveKey = g.key:gsub('^nodeOffset', 'nodeMove')
    for _, entry in ipairs(g.entries) do
      entry[4][g.key] = deepcopy(new)
      if shift and math.abs(shift) > 1e-3 then
        local mv = entry[4][moveKey]
        if type(mv) == 'table' then
          entry[4][moveKey] = {x = S.linExpr(mv.x, 1, shift), y = mv.y or 0, z = mv.z or 0}
        else
          entry[4][moveKey] = {x = shift, y = 0, z = 0}
        end
      end
      wheelParts = wheelParts + 1
    end
  end
  local function keep(mesh, grp)
    for _, name in ipairs(type(grp) == 'table' and grp or {grp}) do
      if type(name) == 'string' and wheelGroups[name] then return true end
    end
    local m = type(mesh) == 'string' and mesh:lower() or ''
    return m:find('brake', 1, true) ~= nil or m:find('caliper', 1, true) ~= nil or m:find('rotor', 1, true) ~= nil
      or m:find('drum', 1, true) ~= nil
  end
  local sc6 = {f[1], f[2], f[3], p[1], p[2], p[3]}
  for _, part in ipairs(plain) do S.scalePart(part, sc6, keep, nodeDelta) end
  return string.format('x%.2f / %.2f / %.2f: %d parts scaled, %d wheel side parts moved with their hubs (%d wheel slots, %d placed by the axle nodes), %d axle nodes moved',
    f[1], f[2], f[3], #plain, wheelParts, #order, freeUsed, tableSize(nodeDelta))
end

-- a scaled rocket (thrusters, e.g. a JATO): its push goes with its nozzle's area, its fuel (burn
-- seconds) with its size. f = {x, y, z} factors.
S.scaleThrusters = function(part, f, exprOf)
  local th = part.thrusters
  if type(th) ~= 'table' or type(th[1]) ~= 'table' then return end
  local g = (f[1] * f[2] * f[3]) ^ (1 / 3)
  local function by(v, k)
    if type(v) == 'number' then return v * k end
    local expr = exprOf(v)
    return expr and string.format('$=(%s)*%.6g', expr, k) or v
  end
  local cols = {}
  for i, h in ipairs(th[1]) do
    if h == 'factor' or h == 'thrustLimit' then cols[#cols + 1] = i end
  end
  local n = 0
  for r = 2, #th do
    local row = th[r]
    if type(row) == 'table' and row[1] == nil then
      for _, key in ipairs({'factor', 'thrustLimit'}) do
        if row[key] ~= nil then row[key] = by(row[key], g * g) end
      end
    elseif type(row) == 'table' then
      for _, i in ipairs(cols) do
        if row[i] ~= nil then row[i] = by(row[i], g * g) end
      end
      n = n + 1
    end
  end
  if type(part.jato) == 'table' and part.jato.fuel ~= nil then part.jato.fuel = by(part.jato.fuel, g) end
  if n > 0 then
    log('I', logTag, string.format('%s: %d thruster(s) of the scaled part, thrust x%.2f', tostring(part.partName), n, g * g))
  end
end

-- the lights of a scaled part (SPOTLIGHT / POINTLIGHT props, e.g. a bulb in a lamp's slot): a bigger
-- lamp gives more light - its intensity goes with its area, its range, flare and glow size with its
-- size, and its offset from its node too (the node itself moved with the part). f = {x, y, z} factors.
S.scaleLights = function(part, f, exprOf)
  local pr = part.props
  if type(pr) ~= 'table' or type(pr[1]) ~= 'table' or type(pr[1][1]) ~= 'string' then return end
  local g = (f[1] * f[2] * f[3]) ^ (1 / 3)
  local function by(v, k)
    if type(v) == 'number' then return v * k end
    local expr = exprOf(v)
    return expr and string.format('$=(%s)*%.6g', expr, k) or v
  end
  local headerSize, meshCol = #pr[1], nil
  for i, name in ipairs(pr[1]) do if name == 'mesh' then meshCol = i end end
  if not meshCol then return end
  -- a property row's values count for the rows below it
  local keys = {'lightIntensityCd', 'lightIntensityLm', 'lightBrightness', 'lightRange', 'flareScale', 'lightSourceRadius', 'baseTranslation', 'baseTranslationGlobal'}
  local cur, count = {}, 0
  for r = 2, #pr do
    local row = pr[r]
    if type(row) == 'table' and row[1] == nil then
      for _, k in ipairs(keys) do if row[k] ~= nil then cur[k] = row[k] end end
    elseif type(row) == 'table' and (row[meshCol] == 'SPOTLIGHT' or row[meshCol] == 'POINTLIGHT') then
      local opts
      if #row == headerSize then
        opts = {}
        row[headerSize + 1] = opts
      elseif type(row[headerSize + 1]) == 'table' then
        opts = row[headerSize + 1]
      end
      if opts then
        local function get(k, default)
          if opts[k] ~= nil then return opts[k] end
          if cur[k] ~= nil then return cur[k] end
          return default
        end
        local bright = false
        for _, k in ipairs({'lightIntensityCd', 'lightIntensityLm', 'lightBrightness'}) do
          local v = get(k)
          if v ~= nil then
            opts[k] = by(v, g * g)
            bright = true
          end
        end
        -- the game's own default brightness is 1, its range 10 m, its flare 1
        if not bright then opts.lightBrightness = g * g end
        opts.lightRange = by(get('lightRange', 10), g)
        opts.flareScale = by(get('flareScale', 1), g)
        local rad = get('lightSourceRadius')
        if type(rad) == 'number' and rad > 0 then opts.lightSourceRadius = rad * g end
        local bt = get('baseTranslation')
        if type(bt) == 'table' then opts.baseTranslation = {x = by(bt.x or 0, g), y = by(bt.y or 0, g), z = by(bt.z or 0, g)} end
        local bg = get('baseTranslationGlobal')
        if type(bg) == 'table' then opts.baseTranslationGlobal = {x = by(bg.x or 0, f[1]), y = by(bg.y or 0, f[2]), z = by(bg.z or 0, f[3])} end
        count = count + 1
      end
    end
  end
  if count > 0 then
    log('I', logTag, string.format('%s: %d light(s) of the scaled part, brightness x%.2f, range and flare x%.2f', tostring(part.partName), count, g * g, g))
  end
end

-- a size as it is kept (ex.scale, preset.scale): a number for the same on every axis, or {x, y, z};
-- as its three factors
S.scaleAxes = function(v)
  if type(v) == 'table' then
    return tonumber(v.x or v[1]) or 1, tonumber(v.y or v[2]) or 1, tonumber(v.z or v[3]) or 1
  end
  local s = tonumber(v) or 1
  return s, s, s
end

-- the kept form of three factors: nil at the real size, a number when they are all alike
S.scaleValue = function(x, y, z)
  if math.abs(x - 1) < 1e-4 and math.abs(y - 1) < 1e-4 and math.abs(z - 1) < 1e-4 then return nil end
  if math.abs(x - y) < 1e-4 and math.abs(y - z) < 1e-4 then return x end
  return {x = x, y = y, z = z}
end

-- for the Installed list: x1.50, or x1.20 / 0.90 / 1.00 for X / Y / Z
S.scaleLabel = function(v)
  local x, y, z = S.scaleAxes(v)
  if math.abs(x - y) < 1e-4 and math.abs(y - z) < 1e-4 then return string.format('x%.2f', x) end
  return string.format('x%.2f / %.2f / %.2f', x, y, z)
end

-- the scale of an installed extra part ({x, y, z factors, pivot x, y, z}), nil at its own size
S.extraScale = function(ex)
  if type(ex) ~= 'table' or type(ex.pivot) ~= 'table' then return nil end
  local x, y, z = S.scaleAxes(ex.scale)
  if not S.scaleValue(x, y, z) then return nil end
  return {x, y, z, ex.pivot[1], ex.pivot[2], ex.pivot[3]}
end

-- front end swap: a made-up part holding another car's front parts (bumper, fenders, hood, lights...)
-- in its slots, each at the place it has on its own car (the offsets its slots there add up to). As
-- a preview it is the main part; installed it sits in an extra slot, so its parts come as sub parts
-- of that extra (one virtual mount for the whole front end).
S.buildFrontEndPart = function(ioCtx, name, spec)
  local slots, filename = {}, nil
  for i, p in ipairs(type(spec) == 'table' and type(spec.parts) == 'table' and spec.parts or {}) do
    local okP, part, file = pcall(origGetPart, ioCtx, p.name)
    if okP and type(part) == 'table' then
      filename = filename or file
      local st = part.slotType
      local slot = {
        name = 'upa_fe_' .. i,
        allowTypes = type(st) == 'table' and deepcopy(st) or {tostring(st or p.name)},
        denyTypes = {},
        default = p.name,
        description = 'Part Attacher front end: ' .. tostring(p.name),
      }
      local o = type(p.offset) == 'table' and p.offset or {}
      if (tonumber(o[1]) or 0) ~= 0 or (tonumber(o[2]) or 0) ~= 0 or (tonumber(o[3]) or 0) ~= 0 then
        slot.nodeOffset = {x = tonumber(o[1]) or 0, y = tonumber(o[2]) or 0, z = tonumber(o[3]) or 0}
      end
      slots[#slots + 1] = slot
    end
  end
  return {partName = name, slotType = 'main', information = {name = 'Front end', authors = 'Part Attacher'}, slots2 = slots}, filename
end

--------------------------------------------------------------------------------
-- a different wheel on every corner: with partAttacher.cornerWheels on, every rim slot (wheel_*,
-- "Front Wheels" / "Rear Wheels") gets a twin for the left side (<slot>_upaL); the original one is
-- the right side. Both show in the game's own Parts menu. A rim (and its tyre and hubcap) carries
-- both sides' hub nodes, meshes and size settings: while the parts are unified each corner's parts
-- keep only their own side, and their size settings move right in front of that side's wheel row
-- (settings apply to the rows below them), so every wheel gets its own size. S.cornerLoad lives for
-- one car's load: its twin slots (sides) while the parts are found, then the unify step.
--------------------------------------------------------------------------------
S.cornerSuffix = '_upaL'

-- a rim slot: wheel_F_4, wheel_R_5, wheel_F_8... (not one already split)
S.isWheelSlot = function(id)
  id = tostring(id)
  return id:lower():sub(1, 6) == 'wheel_' and id:sub(-#S.cornerSuffix) ~= S.cornerSuffix
end

S.addCornerSlots = function(part)
  local cl = S.cornerLoad
  if not (cl and cl.finding) or type(part) ~= 'table' then return end
  for _, key in ipairs({'slots2', 'slots'}) do
    local list = part[key]
    if type(list) == 'table' then
      local i = 1
      while i <= #list do
        local s = list[i]
        local id = type(s) == 'table' and (s.name or s.type)
        if id and S.isWheelSlot(id) then
          local twin = deepcopy(s)
          twin.name, twin.type = id .. S.cornerSuffix, nil
          twin.allowTypes = type(s.allowTypes) == 'table' and deepcopy(s.allowTypes) or {s.type or id}
          twin.denyTypes = type(s.denyTypes) == 'table' and deepcopy(s.denyTypes) or {}
          -- (a translated description is a table: that one is left as it is)
          if type(s.description) == 'string' and s.description ~= '' then
            twin.description = s.description .. ' - left'
            s.description = s.description .. ' - right'
          elseif type(s.description) ~= 'table' then
            twin.description = id .. ' - left'
          end
          table.insert(list, i + 1, twin)
          cl.sides[id], cl.sides[twin.name] = 'R', 'L'
          i = i + 1
        end
        i = i + 1
      end
    end
  end
end

-- 'L' / 'R' of a corner group name (wheel_FL, wheelhub_RR, tire_FL, hubcap_FR), nil when it has none
S.groupSide = function(g)
  if type(g) ~= 'string' then return nil end
  local c = g:match('_[FfRr]([LlRr])%d*$')
  return c and c:upper() or nil
end

-- a corner's part (raw, as the unify step gets it) cut down to its own side: nodes by their group's
-- side or which side of the car they sit (left is +X), rows that use a dropped node, meshes by their
-- groups or place; its size settings (pressureWheels rows without a wheel) are taken out and returned
S.keepCornerSide = function(part, side, kept)
  local removed, any = {}, false
  if type(part.nodes) == 'table' then
    local out, group = {}, nil
    for _, row in ipairs(part.nodes) do
      if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' then
        local g = type(row[5]) == 'table' and row[5].group ~= nil and row[5].group or group
        local s
        for _, gg in ipairs(type(g) == 'table' and g or {g}) do s = s or S.groupSide(gg) end
        s = s or (row[2] > 0.01 and 'L' or row[2] < -0.01 and 'R' or nil)
        if s and s ~= side then
          removed[row[1]], any = true, true
        else
          out[#out + 1] = row
          kept[row[1]] = true
        end
      else
        if type(row) == 'table' and row[1] == nil and row.group ~= nil then group = row.group end
        out[#out + 1] = row
      end
    end
    part.nodes = out
  end
  if any then
    for _, key in ipairs({'beams', 'triangles', 'quads', 'hydros', 'torsionbars', 'props'}) do
      if type(part[key]) == 'table' then
        local out = {}
        for _, row in ipairs(part[key]) do
          local drop = false
          if type(row) == 'table' and row[1] ~= nil then
            for _, v in ipairs(row) do if type(v) == 'string' and removed[v] then drop = true break end end
          end
          if not drop then out[#out + 1] = row end
        end
        part[key] = out
      end
    end
  end
  if type(part.flexbodies) == 'table' then
    local out = {}
    for _, row in ipairs(part.flexbodies) do
      local s
      if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'table' then
        for _, g in ipairs(row[2]) do s = s or S.groupSide(g) end
        for i = 3, #row do
          local o = row[i]
          if not s and type(o) == 'table' and type(o.pos) == 'table' and type(o.pos.x) == 'number' then
            s = o.pos.x > 0.01 and 'L' or o.pos.x < -0.01 and 'R' or nil
          end
        end
      end
      if not s or s == side then out[#out + 1] = row end
    end
    part.flexbodies = out
  end
  local mods = {}
  if type(part.pressureWheels) == 'table' then
    local out = {}
    for i, row in ipairs(part.pressureWheels) do
      if i == 1 then
        out[1] = row -- the header
      elseif type(row) == 'table' and row[1] == nil then
        mods[#mods + 1] = row
      elseif type(row) == 'table' and type(row[1]) == 'string' then
        local s = row[1]:match('([LlRr])%d*$')
        if not s or s:upper() == side then out[#out + 1] = row end
      end
    end
    part.pressureWheels = out
  end
  return mods
end

-- the unify step of a car with corner wheels: the corners' parts cut to their side, then each
-- wheel row gets its corner's size settings in front of it, followed again by the settings its own
-- part gave before it (so those still win, as they did when the rim came first)
S.splitCornerWheels = function(journal)
  local cl = S.cornerLoad
  local corners, split = {}, 0
  for _, entry in ipairs(journal) do
    local part, path = entry[2], entry[5]
    if type(part) == 'table' and type(path) == 'string' then
      local segs = {}
      for seg in path:gmatch('[^/]+') do segs[#segs + 1] = seg end
      -- the closest corner slot above this part (the last segment is the part's own name)
      for i = #segs - 1, 1, -1 do
        local side = cl.sides[segs[i]]
        if side then
          local parent = '/' .. table.concat(segs, '/', 1, i - 1) .. (i > 1 and '/' or '')
          local key = parent .. '|' .. side
          local c = corners[key] or {parent = parent, side = side, mods = {}, nodes = {}, taken = {}}
          corners[key] = c
          c.taken[#c.taken + 1] = {part = part, mods = S.keepCornerSide(part, side, c.nodes), depth = #segs, idx = #c.taken + 1}
          split = split + 1
          break
        end
      end
    end
  end
  if split == 0 then return 'no wheel slot on this car' end
  -- the journal lists a part after its sub parts (the tyre before its rim), the merged tables have
  -- the rim first: its settings first, or the rim's "hasTire": false would win and the wheel would
  -- get no tyre at all
  for _, c in pairs(corners) do
    table.sort(c.taken, function(a, b) return a.depth < b.depth or (a.depth == b.depth and a.idx < b.idx) end)
    for _, t in ipairs(c.taken) do
      for _, m in ipairs(t.mods) do c.mods[#c.mods + 1] = m end
    end
  end
  local fed = 0
  for _, entry in ipairs(journal) do
    local part, path = entry[2], entry[5]
    local pw = type(part) == 'table' and part.pressureWheels
    if type(pw) == 'table' and type(pw[1]) == 'table' and type(path) == 'string' then
      local col1, col2
      for i, h in ipairs(pw[1]) do
        if h == 'node1:' then col1 = i elseif h == 'node2:' then col2 = i end
      end
      local out, own = {pw[1]}, {}
      for i = 2, #pw do
        local row = pw[i]
        if type(row) == 'table' and type(row[1]) == 'string' then
          -- its corner: by the hub nodes its rim brought, else by its side under the same parent
          local hit
          for _, c in pairs(corners) do
            if (col1 and c.nodes[row[col1]]) or (col2 and c.nodes[row[col2]]) then hit = c end
          end
          if not hit then
            local s = row[1]:match('([LlRr])%d*$')
            for _, c in pairs(corners) do
              if s and s:upper() == c.side and path:sub(1, #c.parent) == c.parent and (not hit or #c.parent > #hit.parent) then hit = c end
            end
          end
          if hit and #hit.mods > 0 then
            for _, m in ipairs(hit.mods) do out[#out + 1] = deepcopy(m) end
            for _, m in ipairs(own) do out[#out + 1] = deepcopy(m) end
            hit.used = true
            fed = fed + 1
          end
          out[#out + 1] = row
        else
          if type(row) == 'table' and row[1] == nil then own[#own + 1] = row end
          out[#out + 1] = row
        end
      end
      part.pressureWheels = out
    end
  end
  -- a corner whose wheel row was not found: its size settings go back into its parts, so its wheel
  -- still gets one (as before the split)
  local n, lost = 0, {}
  for key, c in pairs(corners) do
    n = n + 1
    if not c.used and #c.mods > 0 then
      lost[#lost + 1] = key
      for _, t in ipairs(c.taken) do
        if type(t.part.pressureWheels) ~= 'table' then t.part.pressureWheels = {{'name', 'hubGroup', 'group', 'node1:', 'node2:', 'nodeS', 'nodeArm:', 'wheelDir'}} end
        for _, m in ipairs(t.mods) do table.insert(t.part.pressureWheels, m) end
      end
    end
  end
  return string.format('%d corners (%d parts cut to their side), %d wheels got their own size%s', n, split, fed,
    #lost > 0 and ('; no wheel row found for ' .. table.concat(lost, ', ') .. ' - its sizes kept in its parts') or '')
end

local function wrappedGetPart(ioCtx, partName)
  local ctx = injectCtx
  -- a front end preview's made-up main part (S.loadFrontEnds, set by wrappedFindParts)
  local frontEnd = type(S.loadFrontEnds) == 'table' and S.loadFrontEnds[partName]
  if frontEnd then return S.buildFrontEndPart(ioCtx, partName, frontEnd) end
  -- preview of a scaled part: every part of it, as it would load otherwise, grown / shrunk
  if ctx and ctx.ghostScale and not ctx.scaleBusy then
    ctx.scaleBusy = true
    local okS, part, filename = pcall(wrappedGetPart, ioCtx, partName)
    ctx.scaleBusy = false
    if okS then
      pcall(S.propsToMeshes, part)
      S.scalePart(part, ctx.ghostScale)
      return part, filename
    end
  end
  -- turbo / supercharger (logic): the car's engine part, as it would load otherwise, plus the donor's
  -- forced induction section and tuning variables
  if ctx and ctx.fiSwap and partName == ctx.fiSwap.enginePart and not ctx.fiBusy then
    ctx.fiBusy = true
    local okFi, part, filename = pcall(wrappedGetPart, ioCtx, partName)
    ctx.fiBusy = false
    if okFi then
      S.injectForcedInduction(part, ctx.fiSwap)
      return part, filename
    end
  end
  if ctx and ctx.meshOnlyMain and partName == ctx.meshOnlyMain.name then
    -- preview of a mesh only part
    return S.buildMeshOnlyPart(ioCtx, partName, ctx.meshOnlyMain.nodes, ctx.meshOnlyMain.model)
  end
  if ctx and ctx.meshSwap and partName == ctx.meshSwap.replaces then
    return buildLogicEngine(ioCtx, ctx.meshSwap)
  end
  -- an interior swap: the car's steering wheel / shifter / seat wearing the donor's models
  if ctx and type(ctx.interior) == 'table' and ctx.interior[partName] then
    local okI, part, filename = pcall(S.buildInteriorPart, ioCtx, partName, ctx.interior[partName])
    if okI and part then return part, filename end
    log('E', logTag, 'interior swap of ' .. tostring(partName) .. ' failed: ' .. tostring(part))
  end
  if ctx and ctx.swap and (partName == ctx.swap.replaces or partName == swapAlias) then
    return buildSwapEngine(ioCtx, ctx.swap)
  end
  if ctx and ctx.gbSwap and (partName == ctx.gbSwap.replaces or partName == gearboxAlias) then
    return buildSwapGearbox(ioCtx, ctx.gbSwap, gearboxAlias)
  end
  if ctx and ctx.partSwaps then
    for kind, spec in pairs(ctx.partSwaps) do
      local alias = partSwapAlias(kind)
      if partName == spec.replaces or partName == alias then
        -- a swap's tree is never a sub part of an extra (its parts must keep their own names)
        ctx.current = nil
        local swapPart, swapFile = buildSwapGearbox(ioCtx, spec, alias)
        S.addCornerSlots(swapPart) -- a swapped suspension's wheels split too
        return swapPart, swapFile
      end
    end
  end
  if ctx and type(partName) == 'string' then
    local idx = tonumber(partName:match('^upa_extra_part_(%d+)$'))
    if idx and ctx.extras[idx] then
      -- donor part behind the alias of extra slot #idx (only its model for a mesh only extra)
      local ex = ctx.extras[idx]
      local part, filename
      if type(ex.frontEnd) == 'table' then
        part, filename = S.buildFrontEndPart(ioCtx, ex.part, ex.frontEnd)
      elseif ex.meshOnly then
        part, filename = S.buildMeshOnlyPart(ioCtx, ex.part, ex.meshNodes, ex.model)
      else
        part, filename = origGetPart(ioCtx, ex.part)
        if type(part) == 'table' then
          -- its hidden downforce triangles on its car's body (a wing's, a lip's): their nodes come along
          ctx.aeroBrought = ctx.aeroBrought or {}
          ctx.aeroBrought[idx] = ctx.aeroBrought[idx] or {}
          local okAe, errAe = pcall(S.addAeroAnchors, part, ex.model, string.format('extra part %d (%s)', idx, tostring(ex.part)), nil, ctx.aeroBrought[idx])
          if not okAe then log('E', logTag, string.format('extra part %d: keeping its downforce triangles failed: %s', idx, tostring(errAe))) end
          -- a model on fewer than 3 points of its own (a gooseneck hitch): some of its car's nodes come along
          local okA, errA = pcall(S.addMeshAnchors, part, ex.model, string.format('extra part %d (%s)', idx, tostring(ex.part)), nil)
          if not okA then log('E', logTag, string.format('extra part %d: bringing its model\'s points failed: %s', idx, tostring(errA))) end
        end
      end
      ctx.current = idx
      ctx.names[idx] = ctx.names[idx] or {}
      if type(part) == 'table' then
        part.partName = partName
        part.slotType = extraSlotType
        -- the nodes its props (gauge needles) hang on, from its car where the part lacks them
        if not ex.meshOnly and type(ex.frontEnd) ~= 'table' then pcall(S.addPropAnchors, part, ex.model, idx, ctx.names[idx]) end
        S.scalePart(part, S.extraScale(ex))
        S.tagExtraProps(part, S.extraScale(ex))
        S.shiftPartTransforms(part) -- its own offsets act before the extra slot's move / rotate
        -- its own list of vehicle actions would switch off the car's (a JATO's lists only "jato")
        part.actionsEnabled = nil
        prefixPart(part, 'upa' .. idx .. '_', ctx.names[idx])
        if type(ex.frontEnd) == 'table' then S.renameExtraControllers(part, 'upa' .. idx .. '_')
        else S.renameExtraControllers(part, 'upa' .. idx .. '_', S.isGaugeDisplay) end
        if ex.noLogic then S.stripPartLogic(part, idx) end
        -- a second engine: its engine data apart (its torque goes onto the car's engine in Phase2),
        -- its devices / sounds / controllers stay out
        if ex.engine2 and not ex.meshOnly then S.prepareEngine2Part(part, idx) end
        S.stripCouplerImports(part, idx)
        S.noteExtraDevices(part, idx)
        -- the parts menu: the donor part's own name and its slots' names (ECU, intake...)
        local info = type(part.information) == 'table' and part.information or {}
        pcall(S.noteUi, ioCtx, partName, {create = true,
          description = (ex.engine2 and 'Second engine: ' or '') .. tostring(info.name or ex.part),
          slotInfoUi = S.slotUiOf(part.slots2 or part.slots)})
      end
      return part, filename
    end
  end

  local part, filename = origGetPart(ioCtx, partName)
  -- a preview whose model hangs on fewer than 3 points of its own (a gooseneck hitch) - S.addMeshAnchors
  local anchorMain = S.meshAnchorMain
  if anchorMain and partName == anchorMain.name and type(part) == 'table' then
    S.meshAnchorMain = nil
    local okA, errA = pcall(S.addMeshAnchors, part, anchorMain.model, 'preview of ' .. tostring(partName), nil)
    if not okA then log('E', logTag, 'preview of ' .. tostring(partName) .. ': bringing its model\'s points failed: ' .. tostring(errA)) end
  end
  -- a sub part ticked off in the "comes with" list (a frame alone, without its body...) comes empty
  if type(part) == 'table' and S.skipSubPart(ctx, partName) then
    part = {partName = partName, slotType = part.slotType, information = part.information}
  end
  -- a body swap leaves the donor's running gear out (its preview and the installed body)
  if type(part) == 'table' and (S.bodyGhost or (ctx and ctx.current)) and S.isBodyStub(ctx, partName, part) then
    part = {partName = partName, slotType = part.slotType, information = part.information}
  end
  if ctx and type(part) == 'table' then
    if not ctx.rootDone and partName == ctx.mainPart then
      ctx.rootDone = true
      -- added swap slots (second rear axle) before the extra slots: the extras must stay last (below)
      S.addSwapSlots(part, ctx.partSwaps)
      addExtraSlots(part, ctx.extras)
      -- the parts menu: the added parts' slots by a readable name, not "upa_extra_1"
      local addSlots = {}
      for i, ex in ipairs(ctx.extras) do
        local name = extraSlotPrefix .. i
        addSlots[name] = {name = name, allowTypes = {extraSlotType}, denyTypes = {},
          description = string.format('%s %d: %s', ex.engine2 and 'Second engine' or 'Added part', i, tostring(ex.part))}
      end
      if next(addSlots) then pcall(S.noteUi, ioCtx, partName, {addSlots = addSlots}) end
    elseif ctx.current then
      -- extra slots come last on the main part, so every part loaded from here on is a sub part of one
      local pex = ctx.extras[ctx.current]
      -- a sub part's hidden downforce triangles on the donor's body (a bumper's lip) - S.addAeroAnchors
      if type(pex) == 'table' and not pex.meshOnly and type(pex.frontEnd) ~= 'table' then
        ctx.aeroBrought = ctx.aeroBrought or {}
        ctx.aeroBrought[ctx.current] = ctx.aeroBrought[ctx.current] or {}
        local okAe, errAe = pcall(S.addAeroAnchors, part, pex.model, string.format('extra part %d, %s', ctx.current, tostring(partName)),
          ctx.names[ctx.current], ctx.aeroBrought[ctx.current])
        if not okAe then log('E', logTag, string.format('extra part %d, %s: keeping its downforce triangles failed: %s', ctx.current, tostring(partName), tostring(errAe))) end
      end
      if type(pex) == 'table' and not pex.meshOnly and type(pex.frontEnd) ~= 'table' then pcall(S.addPropAnchors, part, pex.model, ctx.current, ctx.names[ctx.current]) end
      S.scalePart(part, S.extraScale(ctx.extras[ctx.current]))
      S.tagExtraProps(part, S.extraScale(ctx.extras[ctx.current]))
      S.shiftPartTransforms(part)
      part.actionsEnabled = nil
      prefixPart(part, 'upa' .. ctx.current .. '_', ctx.names[ctx.current])
      local cex = ctx.extras[ctx.current]
      if type(cex) == 'table' and type(cex.frontEnd) == 'table' then S.renameExtraControllers(part, 'upa' .. ctx.current .. '_')
      elseif type(cex) == 'table' then S.renameExtraControllers(part, 'upa' .. ctx.current .. '_', S.isGaugeDisplay) end
      -- settings a sub part adds to a renamed screen of its part (the digidash cells: "gauge")
      S.followRenamedSections(part, 'upa' .. ctx.current .. '_')
      if type(cex) == 'table' and cex.noLogic then S.stripPartLogic(part, ctx.current) end
      if type(cex) == 'table' and cex.engine2 and not cex.meshOnly then S.prepareEngine2Part(part, ctx.current) end
      S.stripCouplerImports(part, ctx.current)
      S.noteExtraDevices(part, ctx.current)
    end
  end
  -- the car's own wheel slots (not an added part's) get their left twins
  if not (ctx and ctx.current) then S.addCornerSlots(part) end
  return part, filename
end

-- a part from the shared folder (/vehicles/common/etkf/...) has its meshes and materials in its model's
-- own folder (/vehicles/etkf/): for every donor part and its default sub parts, those folders
S.commonMeshDirs = function(ioCtx, names)
  local out, seen, visited = {}, {}, {}
  local function walk(name, depth)
    if depth > 6 or type(name) ~= 'string' or name == '' or visited[name] then return end
    visited[name] = true
    local okP, part, filename = pcall(origGetPart, ioCtx, name)
    if not okP or type(part) ~= 'table' then return end
    local sub = type(filename) == 'string' and filename:match('^/?vehicles/common/([^/]+)/')
    if sub and not seen[sub] then
      seen[sub] = true
      out[#out + 1] = '/vehicles/' .. sub .. '/'
    end
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      if type(s) == 'table' then walk(s.default, depth + 1) end
    end
  end
  for _, n in ipairs(names) do walk(n, 0) end
  return out
end

local function wrappedFindParts(ioCtx, vehicleConfig)
  pendingUnifySwaps, pendingUnifyEngine, pendingUnifyLogic, S.pendingUnifyExtras = nil, nil, nil, nil
  S.pendingUnifyGearbox = nil
  S.railHooks = {} -- per swap kind: nodes that rode a donor frame rail (S.detachSwapRails)
  S.extraDevices = {} -- powertrain device name -> index of the added part it came with (S.connectExtraDevices)
  S.renamedSections = {} -- per added part's prefix: settings sections its controllers were renamed from / to
  S.extraMounts = {} -- per added part: its node names that held on to the donor (S.isolateExtras)
  S.bodyMounts = {} -- per added body: the body nodes its left out running gear hung on (S.isBodyStub)
  local pa = type(vehicleConfig) == 'table' and type(vehicleConfig.partAttacher) == 'table' and vehicleConfig.partAttacher
  -- a part's preview with physics: its model may need some of its car's nodes (S.addMeshAnchors)
  S.meshAnchorMain = (pa and pa.ghost and type(pa.frontEnd) ~= 'table' and type(pa.meshOnly) ~= 'table'
    and type(vehicleConfig.mainPartName) == 'string' and type(pa.model) == 'string') and {name = vehicleConfig.mainPartName, model = pa.model} or nil
  -- a scaled suspension preview: its tree grows / shrinks in the unify step, its wheels keep their size
  S.ghostSwapScale = (pa and pa.ghost and type(pa.swapScale) == 'table') and pa.swapScale or nil
  -- a different wheel on every corner: twin rim slots while the parts are found (S.addCornerSlots)
  S.cornerLoad = (pa and pa.cornerWheels == true and not pa.ghost) and {finding = true, sides = {}} or nil
  -- a body swap preview: the donor's running gear stays out while its parts load (S.findPartsHook clears it)
  S.bodyGhost = (pa and pa.ghost and type(pa.frontEnd) == 'table' and pa.frontEnd.body) and pa.frontEnd or nil
  -- a preview's sub parts ticked off in its "comes with" list (S.skipSubPart; cleared with S.bodyGhost)
  S.ghostSkip = nil
  if pa and pa.ghost and type(pa.skip) == 'table' and #pa.skip > 0 then
    S.ghostSkip = {}
    for _, name in ipairs(pa.skip) do S.ghostSkip[name] = true end
    S.ghostSkip[tostring(vehicleConfig.mainPartName)] = nil -- never the previewed part itself
  end
  -- a modded car starts loading: collect the mod's log lines for last_load.log
  S.diag = (pa and not pa.ghost) and {string.format('=== %s  %s', os.date('%Y-%m-%d %H:%M:%S'), tostring(vehicleConfig.mainPartName or (vehicleConfig.partsTree and vehicleConfig.partsTree.chosenPartName) or '?'))} or nil
  -- a front end preview: its made-up main part, and the real parts in it for their mesh folders
  S.loadFrontEnds = {}
  local previewParts = {type(vehicleConfig) == 'table' and vehicleConfig.mainPartName or nil}
  if pa and pa.ghost and type(pa.frontEnd) == 'table' and type(vehicleConfig.mainPartName) == 'string' then
    S.loadFrontEnds[vehicleConfig.mainPartName] = pa.frontEnd
    previewParts = {}
    for _, p in ipairs(type(pa.frontEnd.parts) == 'table' and pa.frontEnd.parts or {}) do previewParts[#previewParts + 1] = p.name end
  end
  local extras = pa and type(pa.extraParts) == 'table' and pa.extraParts or {}
  -- a preview of a shared (common) part: its model's folder for meshes and materials
  if pa and pa.ghost and type(ioCtx) == 'table' and type(ioCtx.preloadedDirs) == 'table' and vehicleConfig.mainPartName then
    local have, more = {}, false
    for _, d in ipairs(ioCtx.preloadedDirs) do have[d] = true end
    for _, d in ipairs(S.commonMeshDirs(ioCtx, previewParts)) do
      if not have[d] and FS:directoryExists(d) then
        table.insert(ioCtx.preloadedDirs, d)
        have[d] = true
        more = true
      end
      pcall(loadMaterialsDir, d)
    end
    if more then jbeamIO.startLoading(ioCtx.preloadedDirs) end
  end
  -- preview of a mesh only part: its main part is the cut down part
  -- (or of a scaled part: all of its parts grow / shrink around its pivot)
  local ghostScale = pa and pa.ghost and type(pa.scale) == 'table' and pa.scale or nil
  if pa and pa.ghost and (type(pa.meshOnly) == 'table' or ghostScale) and type(ioCtx) == 'table' then
    injectCtx = {extras = {}, names = {}, ghostScale = ghostScale}
    if type(pa.meshOnly) == 'table' then injectCtx.meshOnlyMain = {name = vehicleConfig.mainPartName, nodes = pa.meshOnly.nodes, model = pa.model} end
    local okM, a, b, c, d, e, f, g = pcall(origFindParts, ioCtx, vehicleConfig)
    injectCtx = nil
    if not okM then log('E', logTag, 'findParts failed: ' .. tostring(a)) return nil end
    return a, b, c, d, e, f, g
  end
  local swap = pa and type(pa.engineSwap) == 'table' and pa.engineSwap.part and pa.engineSwap.replaces and pa.engineSwap or nil
  local gbSwap = pa and type(pa.gearboxSwap) == 'table' and pa.gearboxSwap.part and pa.gearboxSwap.replaces and pa.gearboxSwap or nil
  local fiSwap = pa and type(pa.fiSwap) == 'table' and pa.fiSwap.enginePart and pa.fiSwap or nil
  local partSwaps
  if pa and type(pa.partSwaps) == 'table' then
    for kind, spec in pairs(pa.partSwaps) do
      if type(spec) == 'table' and spec.part and (spec.replaces or spec.added) then
        partSwaps = partSwaps or {}
        partSwaps[kind] = spec
      end
    end
  end
  -- interior swaps (steering wheel, shifter, seats): car part name -> spec (S.buildInteriorPart)
  local interior
  for _, spec in ipairs(pa and type(pa.interiorSwaps) == 'table' and pa.interiorSwaps or {}) do
    if type(spec) == 'table' and type(spec.carPart) == 'string' and spec.model and spec.part then
      interior = interior or {}
      interior[spec.carPart] = spec
    end
  end
  if (#extras == 0 and not swap and not gbSwap and not partSwaps and not fiSwap and not interior) or type(ioCtx) ~= 'table' or type(ioCtx.preloadedDirs) ~= 'table' then
    return origFindParts(ioCtx, vehicleConfig)
  end

  -- make the donor models visible to this load; the same table is the mesh search path list
  local dirs = ioCtx.preloadedDirs
  local have, added = {}, false
  for _, d in ipairs(dirs) do have[d] = true end
  local donorModels = {}
  for _, ex in ipairs(extras) do donorModels[#donorModels + 1] = ex.model end
  if swap then donorModels[#donorModels + 1] = swap.model end
  if gbSwap then donorModels[#donorModels + 1] = gbSwap.model end
  for _, spec in pairs(partSwaps or {}) do donorModels[#donorModels + 1] = spec.model end
  for _, spec in pairs(interior or {}) do donorModels[#donorModels + 1] = spec.model end
  for _, model in ipairs(donorModels) do
    local d = '/vehicles/' .. tostring(model) .. '/'
    if not have[d] and FS:directoryExists(d) then
      table.insert(dirs, d)
      have[d] = true
      added = true
    end
    pcall(loadMaterialsDir, d)
  end
  if added then jbeamIO.startLoading(dirs) end
  -- the model folders of shared (common) donor parts too, for their meshes and materials
  local donorParts = {}
  for _, ex in ipairs(extras) do
    if type(ex.frontEnd) == 'table' then
      for _, p in ipairs(type(ex.frontEnd.parts) == 'table' and ex.frontEnd.parts or {}) do donorParts[#donorParts + 1] = p.name end
    else
      donorParts[#donorParts + 1] = ex.part
    end
  end
  if swap then donorParts[#donorParts + 1] = swap.part end
  if gbSwap then donorParts[#donorParts + 1] = gbSwap.part end
  for _, spec in pairs(partSwaps or {}) do donorParts[#donorParts + 1] = spec.part end
  for _, spec in pairs(interior or {}) do donorParts[#donorParts + 1] = spec.part end
  local more = false
  for _, d in ipairs(S.commonMeshDirs(ioCtx, donorParts)) do
    if not have[d] and FS:directoryExists(d) then
      table.insert(dirs, d)
      have[d] = true
      more = true
    end
    pcall(loadMaterialsDir, d)
  end
  if more then jbeamIO.startLoading(dirs) end

  -- engine swap v3 is a logic swap: the car keeps its engine part, only its mesh changes here
  local engineVersion = swap and (tonumber(swap.version) or 1) or 0
  local meshSwap = engineVersion >= 3 and swap or nil
  local partSwapEngine = engineVersion < 3 and swap or nil
  injectCtx = {mainPart = vehicleConfig.mainPartName, extras = extras, names = {}, swap = partSwapEngine, meshSwap = meshSwap, gbSwap = gbSwap, partSwaps = partSwaps, fiSwap = fiSwap, interior = interior}
  local ok, a, b, c, d, e, f, g = pcall(origFindParts, ioCtx, vehicleConfig)
  injectCtx = nil
  pendingUnifySwaps = partSwaps -- the loader unifies the parts right after this
  S.pendingUnifyExtras = #extras > 0 and extras or nil
  pendingUnifyEngine = engineVersion == 2 and swap or nil
  pendingUnifyLogic = engineVersion >= 4 and swap or nil
  -- a resized gearbox swap: its tree grows / shrinks in the unify step (S.scaleGearboxTree)
  S.pendingUnifyGearbox = gbSwap and S.extraScale(gbSwap) and gbSwap or nil
  if not ok then
    log('E', logTag, 'findParts failed: ' .. tostring(a))
    return nil
  end
  return a, b, c, d, e, f, g
end

-- prefix for the node names of a swapped part's tree
local function partSwapPrefix(kind)
  return 'ups' .. tostring(kind) .. '_'
end

local enginePrefix = 'upse_'

-- unique names for a whole part tree: its node / group / break group / rail names get prefix,
-- references to the donor's body are cut or (snapMap) pointed at the car's own nodes
local function renameTreeParts(parts, prefix, snapMap, extraNames)
  local names = {}
  for name, _ in pairs(extraNames or {}) do names[name] = true end
  for _, part in ipairs(parts) do
    collectPartNames(part, names)
    -- rail names too (slidenodes point at them), the car may have a rail of the same name
    if type(part.rails) == 'table' then
      for railName, _ in pairs(part.rails) do
        if type(railName) == 'string' then names[railName] = true end
      end
    end
  end
  for _, part in ipairs(parts) do
    renamePartRefs(part, prefix, names, true, snapMap)
    if type(part.rails) == 'table' then
      local renamed = {}
      for railName, rail in pairs(part.rails) do
        renamed[type(railName) == 'string' and (prefix .. railName) or railName] = rail
      end
      part.rails = renamed
    end
  end
end

-- slidenodes of a swapped tree that ride a rail of the donor's frame (the semi's tandem axle slides on
-- frame rails): the rail never comes along, and a slidenode fixed to a missing rail (rail id -1) blew
-- the physics up. Those rows go; their nodes hang on the virtual frame like the other mount points
-- (S.railHooks, picked up in Phase2).
S.detachSwapRails = function(subtree, kind)
  local rails = {}
  for _, part in ipairs(subtree) do
    for name, _ in pairs(type(part.rails) == 'table' and part.rails or {}) do rails[name] = true end
  end
  local held = {}
  for _, part in ipairs(subtree) do
    local section = part.slidenodes
    if type(section) == 'table' and type(section[1]) == 'table' then
      local idCol, railCol
      for i, col in ipairs(section[1]) do
        if col == 'id:' or col == 'id' then idCol = i elseif col == 'railName' then railCol = i end
      end
      for r = #section, 2, -1 do
        local row = section[r]
        if idCol and railCol and type(row) == 'table' and type(row[idCol]) == 'string' and type(row[railCol]) == 'string' and not rails[row[railCol]] then
          held[#held + 1] = row[idCol]
          table.remove(section, r)
        end
      end
    end
  end
  if #held > 0 then
    S.railHooks = S.railHooks or {}
    S.railHooks[kind] = held
    log('I', logTag, string.format('part swap %s: %d slide rail mounts on the donor frame left out, the virtual frame holds their nodes (%s)', kind, #held, table.concat(held, ', ')))
  end
end

-- a swapped tree's own drivetrain devices may be named like one of the car's outside the tree (the
-- semi axle's "transfercase" shaft next to the pickup's transfercase): one overwrote the other, the
-- car's chain broke and the universal drivetrain saw nothing to replace. Clashing donor devices get
-- the swap prefix, with their data section and the inputs that point at them.
S.renameClashingDevices = function(journal, subtree, kind)
  local inTree, carNames, rename = {}, {}, {}
  for _, part in ipairs(subtree) do inTree[part] = true end
  local function eachDevice(part, fn)
    local pt = type(part) == 'table' and part.powertrain
    if type(pt) ~= 'table' or type(pt[1]) ~= 'table' then return end
    local nameCol, inputCol
    for i, col in ipairs(pt[1]) do
      if col == 'name' then nameCol = i elseif col == 'inputName' then inputCol = i end
    end
    if not nameCol then return end
    for r = 2, #pt do
      local row = pt[r]
      if type(row) == 'table' and type(row[nameCol]) == 'string' then fn(row, nameCol, inputCol) end
    end
  end
  for _, entry in ipairs(journal) do
    if type(entry[2]) == 'table' and not inTree[entry[2]] then
      eachDevice(entry[2], function(row, nameCol) carNames[row[nameCol]] = true end)
    end
  end
  for _, part in ipairs(subtree) do
    eachDevice(part, function(row, nameCol)
      if carNames[row[nameCol]] then rename[row[nameCol]] = partSwapPrefix(kind) .. row[nameCol] end
    end)
  end
  local list = {}
  for old, _ in pairs(rename) do list[#list + 1] = old end
  if #list == 0 then return end
  table.sort(list)
  for _, part in ipairs(subtree) do
    eachDevice(part, function(row, nameCol, inputCol)
      if rename[row[nameCol]] then row[nameCol] = rename[row[nameCol]] end
      if inputCol and rename[row[inputCol]] then row[inputCol] = rename[row[inputCol]] end
    end)
    for old, new in pairs(rename) do
      if type(part[old]) == 'table' then
        part[new], part[old] = part[old], nil
      end
    end
  end
  log('I', logTag, string.format('part swap %s: %d drivetrain devices renamed, the car has devices of those names (%s)', kind, #list, table.concat(list, ', ')))
end

-- a part that stays in the tree but brings nothing (no nodes, meshes, devices...)
S.emptyPart = function(part)
  for key, _ in pairs(part) do
    if key ~= 'partName' and key ~= 'slotType' and key ~= 'information' then part[key] = nil end
  end
end

-- a part with an engine or electric motor device
S.engineDeviceTypes = {combustionEngine = true, electricMotor = true}
S.isEngineDevicePart = function(part)
  local pt = type(part) == 'table' and part.powertrain
  for _, row in ipairs(type(pt) == 'table' and pt or {}) do
    if type(row) == 'table' and S.engineDeviceTypes[row[1]] then return true end
  end
  return false
end

-- what a swapped tree leaves out (journal entries of the swap's tree; returns the ones that stay):
-- - the sub parts ticked off in its "comes with" list (swapSpec.skip, part names), each with its
--   whole branch;
-- - a subframe: the donor's engine branch (engine, gearbox, transfer case and the diffs below it).
--   With both engines in the car the donor's revved in neutral and the car's drove nothing. Left out
--   by default (older swaps have no list: the same); ticked in the list it comes as a part only
--   (model and weight, S.stripToPhysics). Either way the car's own engine drives the new wheels
--   through the universal drivetrain (S.subframeEngineOut).
S.dropSwapBranches = function(entries, alias, kind, swapSpec)
  local isSub = tostring(kind):find('^sub_') ~= nil
  local hasList = type(swapSpec) == 'table' and type(swapSpec.skip) == 'table'
  local skip = {}
  for _, name in ipairs(hasList and swapSpec.skip or {}) do skip[name] = true end
  local cut, still, engineOut = {}, {}, false
  for _, e in ipairs(entries) do
    local part, path = e[2], e[5]
    local name = part.partName
    if name ~= alias and type(name) == 'string' and path:sub(-#name) == name then
      local slot = path:sub(1, #path - #name) -- its slot: everything below goes with it
      local engine = isSub and S.isEngineDevicePart(part)
      if skip[name] or (engine and not hasList) then
        cut[#cut + 1] = slot
        engineOut = engineOut or engine
      elseif engine then
        still[#still + 1] = slot
        engineOut = true
      end
    end
  end
  if #cut == 0 and #still == 0 then return entries end
  local function under(list, path)
    for _, p in ipairs(list) do
      if path:sub(1, #p) == p then return true end
    end
    return false
  end
  local kept, dropped, physical = {}, {}, {}
  for _, e in ipairs(entries) do
    if under(cut, e[5]) then
      dropped[#dropped + 1] = tostring(e[2].partName)
      S.emptyPart(e[2])
    else
      if under(still, e[5]) then
        physical[#physical + 1] = tostring(e[2].partName)
        S.stripToPhysics(e[2])
      end
      kept[#kept + 1] = e
    end
  end
  if #dropped > 0 then
    log('I', logTag, string.format('part swap %s: %d parts left out (%s)', kind, #dropped, table.concat(dropped, ', ')))
  end
  if #physical > 0 then
    log('I', logTag, string.format('part swap %s: the donor\'s engine comes as a part only, without its logic (%d parts: %s)', kind, #physical, table.concat(physical, ', ')))
  end
  if engineOut then
    log('I', logTag, string.format('part swap %s: the car\'s own engine drives the new wheels', kind))
    S.subframeEngineOut = kind -- Phase2: the universal drivetrain must drive them
  end
  return kept
end

-- a part reduced to its physics and model (a donor engine on a swapped-in subframe): no devices,
-- controllers, sounds, energy storage or settings sections that would merge into the car's own
-- (a "mainEngine" or "soundConfig" section of the same name would change the car's engine)
S.physicalKeys = {partName = true, slotType = true, information = true, nodes = true, beams = true,
  triangles = true, quads = true, flexbodies = true, props = true, rails = true, slidenodes = true,
  torsionbars = true, variables = true, glowMap = true, slots = true, slots2 = true}
S.stripToPhysics = function(part)
  for key, _ in pairs(part) do
    if not S.physicalKeys[key] then part[key] = nil end
  end
  -- exhaust smoke / flames of the car's engine would come out of this block
  for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
    if type(row) == 'table' then
      row.isExhaust = nil
      for _, v in ipairs(row) do
        if type(v) == 'table' then v.isExhaust = nil end
      end
    end
  end
end

-- a sub part ticked off in a "comes with" list: in a preview (S.ghostSkip) or in an added part's
-- tree (its skip list, part names)
S.skipSubPart = function(ctx, partName)
  if S.ghostSkip and S.ghostSkip[partName] then return true end
  local idx = ctx and ctx.current
  local ex = idx and type(ctx.extras) == 'table' and ctx.extras[idx]
  for _, name in ipairs(type(ex) == 'table' and type(ex.skip) == 'table' and ex.skip or {}) do
    if name == partName then return true end
  end
  return false
end

-- does the donor part's default tree hold an engine (a mid-engined car's subframe)
S.donorTreeHasEngine = function(model, partName)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'})
  if not (okCtx and ioCtx) then return false end
  local seen = {}
  local function rec(name, depth)
    if depth > 20 or seen[name] then return false end
    seen[name] = true
    local ok, part = pcall(jbeamIO.getPart, ioCtx, name)
    if not ok or type(part) ~= 'table' then return false end
    if depth > 0 and S.isEngineDevicePart(part) then return true end
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' and rec(s.default, depth + 1) then return true end
    end
    return false
  end
  return rec(partName, 0)
end

-- before the parts get merged: give the whole tree of a swapped part (found by its slot path, so
-- whatever sub parts were picked) unique node names and cut its references to the donor's body
local function renameSwappedTrees(journal, partSwaps)
  -- every swap's slot path first: a swap inside another one (a suspension swapped into a swapped-in
  -- subframe) is its own tree - the outer one leaves it out (renamed twice, or thrown out as a part
  -- its donor doesn't have, it broke)
  local slotPaths = {}
  for kind, _ in pairs(partSwaps) do
    local alias = partSwapAlias(kind)
    for _, entry in ipairs(journal) do
      local child, partPath = entry[2], entry[5]
      if type(child) == 'table' and child.partName == alias and type(partPath) == 'string' then
        slotPaths[kind] = partPath:sub(1, #partPath - #alias)
        break
      end
    end
  end
  local function nestedIn(kind, path)
    local own = slotPaths[kind]
    for k2, p2 in pairs(slotPaths) do
      if k2 ~= kind and own and #p2 > #own and p2:sub(1, #own) == own and path:sub(1, #p2) == p2 then return true end
    end
    return false
  end
  for kind, swapSpec in pairs(partSwaps) do
    local snapMap = type(swapSpec) == 'table' and type(swapSpec.snapMap) == 'table' and swapSpec.snapMap or nil
    local alias = partSwapAlias(kind)
    local slotPath
    for _, entry in ipairs(journal) do
      local child, partPath = entry[2], entry[5]
      if type(child) == 'table' and child.partName == alias and type(partPath) == 'string' then
        slotPath = partPath:sub(1, #partPath - #alias)
        break
      end
    end
    if slotPath then
      -- a sub part the donor car itself can't load (the rockbouncer IFS asks for the pickup's
      -- pickup_airbump_IFS) only shows up because this car also has pickup parts; its mounts were
      -- never looked up, so it would hang loose. Leave it out, as on the donor.
      local donorCtx
      if type(swapSpec) == 'table' and swapSpec.model then
        local okCtx, ctx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(swapSpec.model) .. '/', '/vehicles/common/'})
        donorCtx = okCtx and ctx or nil
      end
      local getRaw = origGetPart or jbeamIO.getPart
      local subtree, foreign, entries = {}, {}, {}
      for _, entry in ipairs(journal) do
        local part = entry[2]
        if type(part) == 'table' and type(entry[5]) == 'string' and entry[5]:sub(1, #slotPath) == slotPath and not nestedIn(kind, entry[5]) then
          if donorCtx and part.partName ~= alias and type(part.partName) == 'string' and not getRaw(donorCtx, part.partName) then
            foreign[#foreign + 1] = part.partName
            S.emptyPart(part)
          else
            entries[#entries + 1] = entry
          end
        end
      end
      entries = S.dropSwapBranches(entries, alias, kind, swapSpec)
      -- a scaled suspension: its tree grows / shrinks (raw names, before the renaming), its wheels keep
      -- their size
      local swapScale = type(swapSpec) == 'table' and S.extraScale(swapSpec)
      if swapScale then
        local rootOpts
        for _, entry in ipairs(entries) do
          if type(entry[2]) == 'table' and entry[2].partName == alias then
            rootOpts = entry[4]
            break
          end
        end
        local okSc, res = pcall(S.scaleSwapTree, entries, swapScale, nil, rootOpts)
        log(okSc and 'I' or 'E', logTag, string.format('part swap %s scaled: %s', kind, tostring(res)))
      end
      for _, entry in ipairs(entries) do subtree[#subtree + 1] = entry[2] end
      if #foreign > 0 then
        log('W', logTag, string.format('part swap %s: left out %d parts the donor %s does not have: %s', kind, #foreign, tostring(swapSpec.model), table.concat(foreign, ', ')))
      end
      S.detachSwapRails(subtree, kind)
      if not (type(swapSpec) == 'table' and swapSpec.added) then S.renameClashingDevices(journal, subtree, kind) end
      -- an added axle (second rear axle) sits next to the car's own one, often the same donor
      -- suspension twice: its wheels get names of their own (two "RL" wheels would clash), and its
      -- own drivetrain devices / controllers stay out (the universal drivetrain drives its wheels).
      -- Its named beams too ("axle_RR", which a wheel watches through axleBeams): else each axle's
      -- wheel would watch the other axle's beam
      local beamNames
      if type(swapSpec) == 'table' and swapSpec.added then
        local wheelSections = S.wheelSections
        local renamedWheels, strippedDevices = 0, 0
        beamNames = {}
        for _, part in ipairs(subtree) do
          for _, row in ipairs(type(part.beams) == 'table' and part.beams or {}) do
            if type(row) == 'table' then
              if type(row.name) == 'string' and row.name ~= '' then beamNames[row.name] = true end
              for _, v in ipairs(row) do
                if type(v) == 'table' and type(v.name) == 'string' and v.name ~= '' then beamNames[v.name] = true end
              end
            end
          end
          if type(part.powertrain) == 'table' then
            strippedDevices = strippedDevices + math.max(0, #part.powertrain - 1)
            part.powertrain = nil
          end
          part.controller = nil
          for sectionName, section in pairs(part) do
            if wheelSections[sectionName] and type(section) == 'table' then
              for _, row in ipairs(section) do
                if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'name' then
                  row[1] = partSwapPrefix(kind) .. row[1]
                  renamedWheels = renamedWheels + 1
                end
              end
            end
          end
        end
        log('I', logTag, string.format('part swap %s (added axle): %d wheels renamed, %d drivetrain devices of its own left out', kind, renamedWheels, strippedDevices))
      end
      -- a front suspension used at the rear (an IFS for off-road instead of a solid rear axle): its
      -- wheels FL / FR become the rear's RL / RR (the car's own front ones keep their names), its
      -- shafts follow them, its named beams get the swap's prefix like an added axle's
      if type(swapSpec) == 'table' and swapSpec.asRear and not swapSpec.added then
        local function toRear(name)
          if type(name) == 'string' and name:sub(1, 1) == 'F' then return 'R' .. name:sub(2) end
          return name
        end
        local renamedWheels, shafts = 0, 0
        beamNames = beamNames or {}
        for _, part in ipairs(subtree) do
          for _, row in ipairs(type(part.beams) == 'table' and part.beams or {}) do
            if type(row) == 'table' then
              if type(row.name) == 'string' and row.name ~= '' then beamNames[row.name] = true end
              for _, v in ipairs(row) do
                if type(v) == 'table' and type(v.name) == 'string' and v.name ~= '' then beamNames[v.name] = true end
              end
            end
          end
          for sectionName, section in pairs(part) do
            if S.wheelSections[sectionName] and type(section) == 'table' then
              for _, row in ipairs(section) do
                if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'name' and toRear(row[1]) ~= row[1] then
                  row[1] = toRear(row[1])
                  renamedWheels = renamedWheels + 1
                end
              end
            end
          end
          for _, row in ipairs(type(part.powertrain) == 'table' and part.powertrain or {}) do
            for _, v in ipairs(type(row) == 'table' and row or {}) do
              if type(v) == 'table' and type(v.connectedWheel) == 'string' and toRear(v.connectedWheel) ~= v.connectedWheel then
                v.connectedWheel = toRear(v.connectedWheel)
                shafts = shafts + 1
              end
            end
          end
        end
        log('I', logTag, string.format('part swap %s: a front suspension at the rear - %d wheels renamed to the rear\'s, %d shafts follow them', kind, renamedWheels, shafts))
      end
      S.droppedRefs = {}
      renameTreeParts(subtree, partSwapPrefix(kind), snapMap, beamNames)
      log('I', logTag, string.format('part swap %s: renamed %d parts below %s', kind, #subtree, slotPath))
      local missing = {}
      local expected = {}
      for _, name in ipairs(type(swapSpec) == 'table' and swapSpec.anchorNames or {}) do expected[name] = true end
      local hookRows = 0
      for name, uses in pairs(S.droppedRefs) do
        if expected[name] then hookRows = hookRows + uses else missing[#missing + 1] = name .. ' x' .. uses end
      end
      if hookRows > 0 then log('I', logTag, string.format('part swap %s: %d mount rows of hooks left behind (the virtual frame holds them)', kind, hookRows)) end
      table.sort(missing)
      if #missing > 0 then
        log('W', logTag, string.format('part swap %s: %d donor nodes not found, rows on them dropped: %s', kind, #missing, table.concat(missing, ', ')))
      end
      S.droppedRefs = nil
    end
  end
end

-- same for a swapped engine: the engine and everything in its slots, except the car's own gearbox
-- branch (it keeps its names; it gets welded to the new block instead)
local function renameSwappedEngine(journal, swap)
  local slotPath
  for _, entry in ipairs(journal) do
    local child, partPath = entry[2], entry[5]
    if type(child) == 'table' and child.partName == swapAlias and type(partPath) == 'string' then
      slotPath = partPath:sub(1, #partPath - #swapAlias)
      break
    end
  end
  if not slotPath then return end
  local keep = {}
  for _, name in ipairs(swap.keepNames or {}) do keep[name] = true end
  local subtree = {}
  for _, entry in ipairs(journal) do
    local child, partPath = entry[2], entry[5]
    if type(child) == 'table' and type(partPath) == 'string' and partPath:sub(1, #slotPath) == slotPath then
      local seg = partPath:sub(#slotPath + 1):match('^([^/]+)/')
      local isGearboxBranch = swap.keepTransmission ~= false and ((seg and isTransmissionSlot({name = seg})) or keep[child.partName])
      if not isGearboxBranch then subtree[#subtree + 1] = child end
    end
  end
  local snapMap = type(swap.snapMap) == 'table' and swap.snapMap or nil
  renameTreeParts(subtree, enginePrefix, snapMap)
  log('I', logTag, string.format('engine swap: renamed %d parts below %s', #subtree, slotPath))
end

-- physics a donor tuning part (turbo, intake, ECU...) must not bring into the car's engine
local tunePhysicsSections = {
  nodes = true, beams = true, triangles = true, quads = true, hydros = true, torsionbars = true, rails = true,
  slidenodes = true, pressureWheels = true, refNodes = true, props = true, cameraExternal = true, cameraChase = true,
}

-- logic swap v4: everything picked in the donor tuning slots comes in as data only (torque mods,
-- turbo / supercharger, sounds, variables), its meshes hung on the car's engine block nodes
local function prepareTuneParts(journal, spec)
  local enginePart, slotPath
  for _, entry in ipairs(journal) do
    local child, partPath = entry[2], entry[5]
    if type(child) == 'table' and child.partName == spec.replaces and type(partPath) == 'string' and partPath:sub(-#spec.replaces) == spec.replaces then
      enginePart, slotPath = child, partPath:sub(1, #partPath - #spec.replaces)
      break
    end
  end
  if not slotPath then return end
  local groups = partNodeGroups(enginePart)
  local count, propCount = 0, 0
  local carByName, carList = S.rawNodePositions(enginePart)
  local donorPos = S.swapDonorPos[tostring(spec.part)] or {}
  local daeDir = S.swapDaeDir[tostring(spec.part)] or ''
  for _, entry in ipairs(journal) do
    local child, partPath = entry[2], entry[5]
    if type(child) == 'table' and type(partPath) == 'string' and partPath:sub(1, #slotPath + #tuneSlotPrefix) == slotPath .. tuneSlotPrefix then
      -- their props (a supercharger's pulley) stay, on the car's block nodes; placed by their model
      -- file's pivot (S.placeExtraProps), moved like their meshes by the slot's move / turn
      local props, propMeshes
      if type(child.props) == 'table' and spec.meshSwap ~= false and S.swapPropsStatic(spec) then
        -- a turned / resized engine: as plain meshes on the block (S.swapPropsStatic)
        propMeshes = S.propMeshRows(child.props, groups)
        propCount = propCount + #propMeshes
      elseif type(child.props) == 'table' and spec.meshSwap ~= false then
        local own = S.rawNodePositions(child)
        local pos = {}
        for k, v in pairs(donorPos) do pos[k] = v end
        for k, v in pairs(own) do pos[k] = v end
        local okR, rows, n = pcall(S.remapSwapProps, child.props, carByName, carList, pos, spec.move or {0, 0, 0})
        if okR and rows and n > 0 then
          table.insert(rows, 2, {upaPropFix = true, upaScale = '', upaDaeDir = daeDir})
          rows[#rows + 1] = {upaPropFix = '', upaScale = '', upaDaeDir = ''}
          props = rows
          propCount = propCount + n
        end
      end
      for sectionName, _ in pairs(tunePhysicsSections) do child[sectionName] = nil end
      child.props = props
      -- their nodes are gone, so any node reference in their data (e.g. "oilpanNodes:") would stay a
      -- dangling name and crash the engine code: drop those, the car's own engine keeps its own
      for sectionName, section in pairs(child) do
        if type(section) == 'table' and not noRenameKeys[sectionName] and sectionName ~= 'flexbodies' and sectionName ~= 'powertrain' and sectionName ~= 'controller' then
          for k, _ in pairs(section) do
            if isNodeKey(k) then section[k] = nil end
          end
        end
      end
      if propMeshes and #propMeshes > 0 and #groups > 0 then
        if type(child.flexbodies) ~= 'table' or type(child.flexbodies[1]) ~= 'table' then
          child.flexbodies = {{'mesh', '[group]:', 'nonFlexMaterials'}}
        end
        for _, row in ipairs(propMeshes) do child.flexbodies[#child.flexbodies + 1] = row end
      end
      if type(child.flexbodies) == 'table' then
        if #groups > 0 then
          for i, row in ipairs(child.flexbodies) do
            if i > 1 and type(row) == 'table' and type(row[1]) == 'string' then row[2] = deepcopy(groups) end
          end
          -- a resized engine: its tuning parts' models grow with it (around the same pivot, before
          -- the slot's move / turn)
          local sc = S.extraScale(spec)
          if sc then S.scalePart({flexbodies = child.flexbodies}, sc) end
        else
          child.flexbodies = nil
        end
      end
      count = count + 1
    end
  end
  log('I', logTag, string.format('engine logic swap: %d donor tuning parts loaded as data (%d props on the block)', count, propCount))
end

-- a resized gearbox swap: the swapped-in gearbox and every part below it (transfer case...) grow /
-- shrink around the preview's pivot (nodes and models), before their move / turn - as its preview
-- showed. Returns a log line.
S.scaleGearboxTree = function(journal, spec)
  local sc = S.extraScale(spec)
  if not sc then return 'real size' end
  local slotPath
  for _, entry in ipairs(journal) do
    local child, partPath = entry[2], entry[5]
    if type(child) == 'table' and child.partName == gearboxAlias and type(partPath) == 'string'
      and partPath:sub(-#gearboxAlias) == gearboxAlias then
      slotPath = partPath:sub(1, #partPath - #gearboxAlias)
      break
    end
  end
  if not slotPath then return 'swapped gearbox not found in the tree' end
  local n = 0
  for _, entry in ipairs(journal) do
    local child, partPath = entry[2], entry[5]
    if type(child) == 'table' and type(partPath) == 'string' and partPath:sub(1, #slotPath) == slotPath then
      S.scalePart(child, sc)
      n = n + 1
    end
  end
  return string.format('%s: %d parts', S.scaleLabel(spec.scale), n)
end

-- an added part comes alone: rows of its tree that hang on the donor car's body (a pickup bullbar's
-- beams and triangles to the pickup's frame and bumper, "f1l", "fb2") would otherwise land on the
-- car's own nodes of the same name, anywhere on its body, and pull it apart. They are left out;
-- the part hangs on its virtual mount instead (S.mountExtra).
S.isolateExtras = function(journal, extras)
  for i, ex in ipairs(extras) do
    local path = '/' .. extraSlotPrefix .. i .. '/'
    local parts = {}
    for _, entry in ipairs(journal) do
      local part, partPath = entry[2], entry[5]
      if type(part) == 'table' and type(partPath) == 'string' and partPath:sub(1, #path) == path then parts[#parts + 1] = part end
    end
    if #parts > 0 and type(ex) == 'table' and not ex.meshOnly then
      local names = {}
      for _, part in ipairs(parts) do
        collectPartNames(part, names)
        for railName, _ in pairs(type(part.rails) == 'table' and part.rails or {}) do
          if type(railName) == 'string' then names[railName] = true end
        end
      end
      S.detachSwapRails(parts, 'extra' .. i) -- its nodes hang on the virtual mount's cage anyway
      S.droppedRefs, S.mountRefs = {}, {}
      for _, part in ipairs(parts) do renamePartRefs(part, '', names, true) end
      -- where the part held on to its donor (beams to the donor's body, slide rails on its frame): a
      -- hitch hangs on its virtual mount there only, so its plate / hook still moves (Phase2)
      for _, name in ipairs(type(S.railHooks) == 'table' and S.railHooks['extra' .. i] or {}) do S.mountRefs[name] = true end
      -- a body: where the donor's suspension, engine and frame held it
      for name, _ in pairs(type(S.bodyMounts) == 'table' and type(S.bodyMounts[i]) == 'table' and S.bodyMounts[i] or {}) do S.mountRefs[name] = true end
      if type(S.extraMounts) == 'table' then S.extraMounts[i] = S.mountRefs end
      S.mountRefs = nil
      local list, rows = {}, 0
      for name, uses in pairs(S.droppedRefs) do
        list[#list + 1] = name .. ' x' .. uses
        rows = rows + uses
      end
      S.droppedRefs = nil
      table.sort(list)
      if rows > 0 then
        log('I', logTag, string.format('extra part %d (%s): %d rows on the donor car\'s body left out (%s) - it hangs on its own virtual mount', i, tostring(ex.part), rows, table.concat(list, ', ')))
      end
    end
  end
end

-- "no logic" (S.setExtraLogic): an added part (and its sub parts) comes with its physics, model and
-- couplers only. Its controllers (a tow bar's that hands the throttle of the vehicle it sits on to
-- the coupled one), powertrain devices, energy storage and click triggers stay behind, so they can't
-- take over the car. It still couples with the game's own L key.
S.logicSections = {'controller', 'powertrain', 'energyStorage', 'triggers', 'triggerEventLinks', 'events'}
S.stripPartLogic = function(part, idx)
  local out = {}
  for _, key in ipairs(S.logicSections) do
    local sec = part[key]
    if type(sec) == 'table' then
      -- the rows' first column (a controller's file, a device's type) for the log
      local names = {}
      for r, row in ipairs(sec) do
        if r > 1 and type(row) == 'table' and type(row[1]) == 'string' then names[#names + 1] = row[1] end
      end
      out[#out + 1] = key .. (#names > 0 and (' (' .. table.concat(names, ', ') .. ')') or '')
      part[key] = nil
    end
  end
  if #out > 0 then
    log('I', logTag, string.format('extra part %d, %s: no logic - left out %s', idx, tostring(part.partName), table.concat(out, '; ')))
  end
end

-- a second engine (an added engine with ex.engine2): the game's powertrain is a tree - two engines
-- can't turn one shaft - so it is no device of its own. Its parts (block, ECU, intake, internals...)
-- come with their physics and models, and their engine data goes into a section of its own,
-- "upa<idx>_engine2", instead of the car's "mainEngine"; in Phase2 S.applyEngine2 adds the torque
-- it makes to the car's engine (both on one crankshaft, at the same rpm). Its devices (its own
-- gearbox...), their data, its sounds, turbo / supercharger, controllers and tuning variables stay
-- out: they would merge into the car's of the same name.
S.engine2Drop = {'soundConfig', 'soundConfigExhaust', 'turbocharger', 'supercharger', 'nitrousOxideInjection',
  'vehicleController', 'variables', 'gearbox', 'clutch', 'torqueConverter', 'torsionReactor', 'transfercase',
  'transferCase', 'rangebox', 'driveshaft', 'differential_F', 'differential_R'}
S.engine2Key = function(idx) return 'upa' .. tostring(idx) .. '_engine2' end
S.prepareEngine2Part = function(part, idx)
  local dropped = {}
  for r, row in ipairs(type(part.powertrain) == 'table' and part.powertrain or {}) do
    local name = r > 1 and type(row) == 'table' and row[2]
    if type(name) == 'string' and name ~= 'mainEngine' and part[name] ~= nil then
      part[name] = nil
      dropped[#dropped + 1] = name
    end
  end
  if type(part.mainEngine) == 'table' then
    part[S.engine2Key(idx)] = part.mainEngine
    part.mainEngine = nil
  end
  for _, key in ipairs(S.engine2Drop) do
    if part[key] ~= nil then
      part[key] = nil
      dropped[#dropped + 1] = key
    end
  end
  S.stripPartLogic(part, idx)
  if #dropped > 0 then
    log('I', logTag, string.format('second engine %d, %s: left out %s', idx, tostring(part.partName), table.concat(dropped, ', ')))
  end
end

-- a torque table (["rpm", "torque"] header, rows {rpm, torque}) at this rpm, straight lines between
-- its points; beyond its last point: its last value (the game's intake / exhaust tables) or 0 (a
-- base curve)
S.curveAt = function(t, rpm, holdLast)
  if type(t) ~= 'table' or type(t[1]) ~= 'table' then return 0 end
  local rc, tc = 1, 2
  for i, h in ipairs(t[1]) do
    if h == 'rpm' then rc = i elseif h == 'torque' then tc = i end
  end
  local pts = {}
  for i = 2, #t do
    local row = t[i]
    if type(row) == 'table' and type(row[rc]) == 'number' and type(row[tc]) == 'number' then pts[#pts + 1] = {row[rc], row[tc]} end
  end
  if #pts == 0 then return 0 end
  table.sort(pts, function(a, b) return a[1] < b[1] end)
  if rpm <= pts[1][1] then return pts[1][2] end
  for i = 2, #pts do
    if rpm <= pts[i][1] then
      local a, b = pts[i - 1], pts[i]
      local f = (b[1] - a[1]) > 0 and (rpm - a[1]) / (b[1] - a[1]) or 1
      return a[2] + (b[2] - a[2]) * f
    end
  end
  return holdLast and pts[#pts][2] or 0
end

-- the highest rpm of a torque table
S.curveMaxRpm = function(t)
  local m = 0
  for i = 2, type(t) == 'table' and #t or 0 do
    if type(t[i]) == 'table' and type(t[i][1]) == 'number' then m = math.max(m, t[i][1]) end
  end
  return m
end

-- in the loaded car: every second engine's torque (its base curve x its multiplier curve + its intake
-- and exhaust additions, as the game sums an engine's curves, x its "power by size") is added to the
-- car's engine as one more exhaust torque table; its friction, engine braking and inertia join the
-- car's (two crankshafts on one). A turbo / supercharger of the car's engine boosts both. Returns a log line.
S.applyEngine2 = function(vehicle, extras)
  local list = {}
  for i, ex in ipairs(type(extras) == 'table' and extras or {}) do
    if type(ex) == 'table' and ex.engine2 and not ex.meshOnly and type(vehicle[S.engine2Key(i)]) == 'table' then
      list[#list + 1] = {i = i, ex = ex, data = vehicle[S.engine2Key(i)]}
    end
  end
  if #list == 0 then return nil end
  local name
  for _, d in pairs(type(vehicle.powertrain) == 'table' and vehicle.powertrain or {}) do
    if type(d) == 'table' and d.type == 'combustionEngine' and type(d.name) == 'string' and (not name or d.name == 'mainEngine') then name = d.name end
  end
  local main = name and vehicle[name]
  if type(main) ~= 'table' or type(main.torque) ~= 'table' then return 'the car has no combustion engine to join - the second engine is only its model and weight' end
  -- the rpm range: the car's engine and every second engine
  local top = math.max(S.curveMaxRpm(main.torque), S.curveMaxRpm(main.torqueModIntake), S.curveMaxRpm(main.torqueModExhaust), tonumber(main.maxRPM) or 0)
  for _, e in ipairs(list) do
    e.top = math.max(S.curveMaxRpm(e.data.torque), S.curveMaxRpm(e.data.torqueModIntake), S.curveMaxRpm(e.data.torqueModExhaust))
    top = math.max(top, e.top)
  end
  local out = {{'rpm', 'torque'}}
  local peak, peakRpm = 0, 0
  for rpm = 0, top + 500, 250 do
    local add = 0
    for _, e in ipairs(list) do
      local d = e.data
      -- past its own last point it makes nothing (the car's engine may rev higher)
      local v = 0
      if rpm <= e.top then
        local mult = type(d.torqueModMult) == 'table' and S.curveAt(d.torqueModMult, rpm, true) or 1
        v = S.curveAt(d.torque, rpm, false) * mult + S.curveAt(d.torqueModIntake, rpm, true) + S.curveAt(d.torqueModExhaust, rpm, true)
      end
      add = add + v * S.enginePowerFactor({scale = e.ex.scale, scalePower = e.ex.scalePower})
    end
    if add > peak then peak, peakRpm = add, rpm end
    out[#out + 1] = {rpm, S.curveAt(main.torqueModExhaust, rpm, true) + add}
  end
  main.torqueModExhaust = out
  for _, e in ipairs(list) do
    for _, key in ipairs({'friction', 'dynamicFriction', 'engineBrakeTorque', 'inertia'}) do
      if type(e.data[key]) == 'number' and type(main[key]) == 'number' then main[key] = main[key] + e.data[key] end
    end
  end
  return string.format('%d second engine(s) on %s: +%d Nm at %d rpm (added to its torque)', #list, name, math.floor(peak + 0.5), peakRpm)
end

-- a coupler point's "importInputs" / "importElectrics" (node options): the vehicle the point belongs
-- to takes those inputs (throttle, brake, parking brake) and electrics (lights, signals) from the
-- vehicle coupled to it - right for the truck it was made for (B-Series' front tow hitch), but on
-- the car it's attached to, anything hooked on would drive it: the car loses its own throttle and
-- brakes. Added parts never bring them.
S.importKeys = {'importInputs', 'importElectrics'}
S.stripCouplerImports = function(part, idx)
  local n = 0
  local function clean(t)
    for _, key in ipairs(S.importKeys) do
      if t[key] ~= nil then
        t[key] = nil
        n = n + 1
      end
    end
  end
  for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
    if type(row) == 'table' then
      if row[1] == nil then
        clean(row) -- a modifier row: it would apply to the nodes below it
      else
        for i = 2, #row do
          if type(row[i]) == 'table' then clean(row[i]) end
        end
      end
    end
  end
  if n > 0 then
    log('I', logTag, string.format('extra part %d, %s: %d coupler input / electrics imports left out - nothing hooked on it drives the car', idx, tostring(part.partName), n))
  end
end

-- an added part's props (radiator fans, gauge needles...): the game draws a prop where its model
-- sits in the model file (the DAE node's place) and only follows its three nodes' motion from
-- there - the extra slot's move and turn never reach it (the race truck's radiator fans stayed
-- where the radiator is on the race truck). A prop's "baseTranslationGlobal" (its pivot, as
-- the game's own sun visors and handbrakes use) does get the slot's move and turn. So every prop
-- of an added part is marked here (with the part's size), and S.placeExtraProps gives the marked
-- ones their model-file pivot, sized like the part.
S.tagExtraProps = function(part, sc)
  local pr = part.props
  if type(pr) ~= 'table' or type(pr[1]) ~= 'table' or #pr < 2 then return end
  table.insert(pr, 2, {upaPropFix = true, upaScale = type(sc) == 'table' and deepcopy(sc) or ''})
  pr[#pr + 1] = {upaPropFix = '', upaScale = ''}
end

-- a model file node's turn: its matrix without its size, as the rows of a 3x3
S.daeRot = function(m)
  local r = {{}, {}, {}}
  for j = 1, 3 do
    local a, b, c = m[j], m[4 + j], m[8 + j]
    local l = math.sqrt(a * a + b * b + c * c)
    if l < 1e-9 then return nil end
    r[1][j], r[2][j], r[3][j] = a / l, b / l, c / l
  end
  return r
end

-- the places (translations) of the named nodes in the model files of these folders: {x, y, z} in
-- the car's space, with rot (S.daeRot). Each file is read once (its nodes kept); the folders' own files first.
S.daeNodeCache, S.daeFileLists = {}, {}
S.daeNodePos = function(mesh, dirs)
  local read = 0
  for _, d in ipairs(type(dirs) == 'table' and dirs or {}) do
    if type(d) == 'string' and not d:find(S.cutMeshRoot or '\0', 1, true) then
      local files = S.daeFileLists[d]
      if not files then
        files = FS:findFiles(d, '*.dae', -1, true, false) or {}
        table.sort(files, function(a, b)
          local da, db = select(2, a:gsub('/', '')), select(2, b:gsub('/', ''))
          if da ~= db then return da < db end
          return a < b
        end)
        S.daeFileLists[d] = files
      end
      for _, file in ipairs(files) do
        local idx = S.daeNodeCache[file]
        if not idx then
          if read >= 400 then return nil end
          read = read + 1
          idx = {}
          local text = readFile(file)
          if type(text) == 'string' then
            -- only Z-up files are in the car's space; their unit (centimetres...) in metres
            local zUp = (text:match('<up_axis>%s*([%w_]+)') or 'Z_UP') == 'Z_UP'
            local unit = tonumber(text:match('<unit [^>]*meter="([^"]+)"')) or 1
            if zUp then
              for name, mat in text:gmatch('<node id="[^"]*" name="([^"]+)"[^>]*>%s*<matrix[^>]*>([^<]*)</matrix>') do
                local m = {}
                for v in mat:gmatch('%S+') do m[#m + 1] = tonumber(v) or 0 end
                if #m >= 12 and not idx[name] then idx[name] = {x = m[4] * unit, y = m[8] * unit, z = m[12] * unit, rot = S.daeRot(m)} end
              end
            end
          end
          S.daeNodeCache[file] = idx
        end
        if idx[mesh] then return idx[mesh] end
      end
    end
  end
  return nil
end

-- in the loaded car: the marked props (S.tagExtraProps) get their pivot from the model file, sized
-- like their part (v * s + pivot * (1 - s), as S.scalePart sizes the nodes)
S.placeExtraProps = function(vehicle)
  local placed, missing = 0, {}
  for _, prop in pairs(type(vehicle.props) == 'table' and vehicle.props or {}) do
    if type(prop) == 'table' and prop.upaPropFix == true and prop.baseTranslationGlobal == nil
      and type(prop.mesh) == 'string' and prop.mesh ~= 'SPOTLIGHT' and prop.mesh ~= 'POINTLIGHT' then
      -- a swapped engine's props name their model's folder: looked for there first
      local dirs = vehicle.directoriesLoaded
      if type(prop.upaDaeDir) == 'string' and prop.upaDaeDir ~= '' then
        dirs = {prop.upaDaeDir}
        for _, d in ipairs(type(vehicle.directoriesLoaded) == 'table' and vehicle.directoriesLoaded or {}) do dirs[#dirs + 1] = d end
      end
      local p = S.daeNodePos(prop.mesh, dirs)
      if p then
        local sc = type(prop.upaScale) == 'table' and prop.upaScale or nil
        local f, c = {1, 1, 1}, {0, 0, 0}
        if sc and sc[6] ~= nil then
          f = {tonumber(sc[1]) or 1, tonumber(sc[2]) or 1, tonumber(sc[3]) or 1}
          c = {tonumber(sc[4]) or 0, tonumber(sc[5]) or 0, tonumber(sc[6]) or 0}
        elseif sc then
          local s = tonumber(sc[1]) or 1
          f, c = {s, s, s}, {tonumber(sc[2]) or 0, tonumber(sc[3]) or 0, tonumber(sc[4]) or 0}
        end
        prop.baseTranslationGlobal = {x = p.x * f[1] + c[1] * (1 - f[1]), y = p.y * f[2] + c[2] * (1 - f[2]), z = p.z * f[3] + c[3] * (1 - f[3])}
        placed = placed + 1
      else
        missing[#missing + 1] = prop.mesh
      end
    end
  end
  if placed > 0 or #missing > 0 then
    log('I', logTag, string.format('props of added parts: %d placed with their part (pivot from the model file)%s', placed,
      #missing > 0 and ('; model place not found for ' .. table.concat(missing, ' ', 1, math.min(10, #missing))) or ''))
  end
end

--------------------------------------------------------------------------------
-- a prop's turn. The game shows a prop's model turned by its frame times its baseRotation: the
-- frame from its three nodes - x toward idX, z toward idY (square to x), y = z cross x - and the
-- baseRotation as the matrix Ry(-y) Rz(z) Rx(x) (degrees). Checked on the 35 stock cars that
-- carry the common steering wheels (steer_01a...: each shows that same model the same way up,
-- facing its driver, only this way) and on the etk800's, the us_semi cabover's and longnose's own
-- wheels (frame times baseRotation is their model file's own turn). Its "rotation" (a steering
-- wheel's spin) turns about that turned model's own axes. 3x3 as rows.
--------------------------------------------------------------------------------
S.v3dot = function(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
S.v3cross = function(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
S.v3norm = function(a)
  local l = math.sqrt(S.v3dot(a, a))
  if l < 1e-9 then return nil end
  return {a[1] / l, a[2] / l, a[3] / l}
end
S.m3mul = function(a, b)
  local r = {}
  for i = 1, 3 do
    r[i] = {}
    for j = 1, 3 do r[i][j] = a[i][1] * b[1][j] + a[i][2] * b[2][j] + a[i][3] * b[3][j] end
  end
  return r
end
S.m3T = function(a) return {{a[1][1], a[2][1], a[3][1]}, {a[1][2], a[2][2], a[3][2]}, {a[1][3], a[2][3], a[3][3]}} end
S.m3apply = function(a, v) return {S.v3dot(a[1], v), S.v3dot(a[2], v), S.v3dot(a[3], v)} end
-- a turn about axis 1 (x), 2 (y) or 3 (z), degrees, right-handed
S.m3axis = function(axis, deg)
  local t = math.rad(deg)
  local c, s = math.cos(t), math.sin(t)
  if axis == 1 then return {{1, 0, 0}, {0, c, -s}, {0, s, c}} end
  if axis == 2 then return {{c, 0, s}, {0, 1, 0}, {-s, 0, c}} end
  return {{c, -s, 0}, {s, c, 0}, {0, 0, 1}}
end
-- the smallest turn taking the unit vector a onto the unit vector b
S.m3between = function(a, b)
  local ax = S.v3cross(a, b)
  local s, c = math.sqrt(S.v3dot(ax, ax)), S.v3dot(a, b)
  if s < 1e-9 then return S.m3axis(1, 0) end
  local x, y, z = ax[1] / s, ax[2] / s, ax[3] / s
  local t = 1 - c
  return {{t * x * x + c, t * x * y - s * z, t * x * z + s * y},
          {t * x * y + s * z, t * y * y + c, t * y * z - s * x},
          {t * x * z - s * y, t * y * z + s * x, t * z * z + c}}
end
-- a prop's frame from its three nodes' places (vec3s)
S.propFrameMat = function(pr, px, py)
  local x = S.v3norm({px.x - pr.x, px.y - pr.y, px.z - pr.z})
  if not x then return nil end
  local Y = {py.x - pr.x, py.y - pr.y, py.z - pr.z}
  local d = S.v3dot(Y, x)
  local z = S.v3norm({Y[1] - x[1] * d, Y[2] - x[2] * d, Y[3] - x[3] * d})
  if not z then return nil end
  local y = S.v3cross(z, x)
  return {{x[1], y[1], z[1]}, {x[2], y[2], z[2]}, {x[3], y[3], z[3]}}
end
-- a baseRotation {x, y, z} (degrees) as a turn, and back
S.propBaseMat = function(r)
  local bx = tonumber(type(r) == 'table' and r.x) or 0
  local by = tonumber(type(r) == 'table' and r.y) or 0
  local bz = tonumber(type(r) == 'table' and r.z) or 0
  return S.m3mul(S.m3mul(S.m3axis(2, -by), S.m3axis(3, bz)), S.m3axis(1, bx))
end
-- (read off its transpose, Rx(-x) Rz(-z) Ry(y))
S.propBaseEuler = function(Bm)
  local B = S.m3T(Bm)
  local sC = math.max(-1, math.min(1, -B[1][2]))
  local C = math.asin(sC)
  local A, b
  if math.abs(math.cos(C)) < 1e-6 then
    A, b = 0, math.atan2(-B[3][1], B[3][3])
  else
    A, b = math.atan2(B[3][2], B[2][2]), math.atan2(B[1][3], B[1][1])
  end
  return -math.deg(A), math.deg(b), -math.deg(C)
end
-- the turn jbeam "nodeRotate" {x, y, z} gives node places (MatrixF euler of -x, -y, -z): the props
-- of a turned part turn with its models
S.nodeRotateMat = function(r)
  local x, y, z = tonumber(r[1]) or 0, tonumber(r[2]) or 0, tonumber(r[3]) or 0
  if math.abs(x) + math.abs(y) + math.abs(z) < 1e-6 then return nil end
  local m = MatrixF(true)
  m:setFromEuler(vec3(math.rad(-x), math.rad(-y), math.rad(-z)))
  local c = {}
  for j, e in ipairs({vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1)}) do c[j] = vec3(m:mulP3F(e)) end
  return {{c[1].x, c[2].x, c[3].x}, {c[1].y, c[2].y, c[3].y}, {c[1].z, c[2].z, c[3].z}}
end

-- the columns of a props list: its nodes (ref, x, y), func, mesh, baseRotation (base), rotation (rot)
S.propCols = function(pr)
  local c = {}
  for i, h in ipairs(type(pr) == 'table' and type(pr[1]) == 'table' and pr[1] or {}) do
    if h == 'idRef:' then c.ref = i elseif h == 'idX:' then c.x = i elseif h == 'idY:' then c.y = i elseif h == 'func' then c.func = i
    elseif h == 'mesh' then c.mesh = i elseif h == 'baseRotation' then c.base = i elseif h == 'rotation' then c.rot = i end
  end
  return c
end

-- each prop row of a props list (fn(index, row, options)): its options are the option rows above
-- it (a "" clears one) with its own on top
S.eachPropRow = function(pr, fn)
  local width = #pr[1]
  local mods = {}
  for i = 2, #pr do
    local row = pr[i]
    if type(row) == 'table' and type(row[1]) == 'string' then
      local eff = {}
      for k, v in pairs(mods) do eff[k] = v end
      local own = #row > width and type(row[#row]) == 'table' and row[#row] or {}
      for k, v in pairs(own) do if v == '' then eff[k] = nil else eff[k] = v end end
      fn(i, row, eff)
    elseif type(row) == 'table' then
      for k, v in pairs(row) do if v == '' then mods[k] = nil else mods[k] = v end end
    end
  end
end

-- the places (name -> vec3) of the nodes a part's props hang on: the part's own, else where its
-- car's default parts have them (kept per car and names)
S.intNodeCache = {}
S.propNodesOf = function(part, model, pr, c)
  local nodes = S.rawNodePositions(part)
  local want, keys = {}, {}
  for i = 2, #pr do
    local row = pr[i]
    if type(row) == 'table' and type(row[1]) == 'string' then
      for _, k in ipairs({c.ref or 0, c.x or 0, c.y or 0}) do
        local n = row[k]
        if type(n) == 'string' and not nodes[n] and not want[n] then
          want[n] = true
          keys[#keys + 1] = n
        end
      end
    end
  end
  if #keys > 0 then
    table.sort(keys)
    local key = tostring(model) .. '|' .. table.concat(keys, ',')
    local found = S.intNodeCache[key]
    if not found then
      local ok, r = pcall(S.donorNodePositions, model, want)
      found = ok and type(r) == 'table' and r or {}
      S.intNodeCache[key] = found
    end
    for n, p in pairs(found) do nodes[n] = p end
  end
  return nodes
end

-- where a prop's model sits on its own car and how it is turned there. The game puts one with a
-- "baseTranslation" at its idRef point plus that offset in metres along its frame: x toward idX,
-- y toward idY, z = y cross x (checked: the etk800's common wheels' 0.6 from f5l lands on its own
-- wheel's place, the bluebuck's within 8 cm of its own, the race truck's in front of its driver's
-- seat); one with a "baseTranslationGlobal" at that point; else where its model file has it. Its
-- look is its frame times its baseRotation (nil without its nodes). opts: S.eachPropRow's.
S.propPlaceLook = function(row, c, opts, nodes, dirs)
  local pr, px, py = nodes[row[c.ref or 0]], nodes[row[c.x or 0]], nodes[row[c.y or 0]]
  local F = pr and px and py and S.propFrameMat(pr, px, py) or nil
  local base = type(opts.baseRotation) == 'table' and opts.baseRotation or row[c.base or 0]
  local look = F and S.m3mul(F, S.propBaseMat(base)) or nil
  local g, t = opts.baseTranslationGlobal, opts.baseTranslation
  if type(g) == 'table' then
    return vec3(tonumber(g.x) or 0, tonumber(g.y) or 0, tonumber(g.z) or 0), look
  elseif type(t) == 'table' then
    if not F then return nil, look end
    local tx, ty, tz = tonumber(t.x) or 0, tonumber(t.y) or 0, tonumber(t.z) or 0
    -- the frame's columns: x, y (= z cross x: the offset's z), z (toward idY: the offset's y)
    return vec3(pr.x + F[1][1] * tx + F[1][3] * ty + F[1][2] * tz,
                pr.y + F[2][1] * tx + F[2][3] * ty + F[2][2] * tz,
                pr.z + F[3][1] * tx + F[3][3] * ty + F[3][2] * tz), look
  end
  local m = row[c.mesh or 0]
  local p = type(m) == 'string' and S.daeNodePos(m, dirs)
  return p and vec3(p.x, p.y, p.z) or nil, look
end

-- in the loaded car: the interior swap's props (S.buildInteriorPart) hang on the car's frames, not
-- the donor's - with the donor's baseRotation they stood turned (the us_semi's wheel on the etk800:
-- 90 degrees). Each gets the baseRotation that shows it as in its model file on the car's frame; a
-- steering wheel then has its turning axis put on the car's own wheel's (the car's column), and the
-- player's turn (upaIntRot) goes on top.
S.orientInteriorProps = function(vehicle)
  local turned, lined, noModel = 0, 0, 0
  local nodes = type(vehicle.nodes) == 'table' and vehicle.nodes or {}
  local byName
  local function nodeOf(id)
    local cid = tonumber(id)
    if cid then return nodes[cid] end
    if type(id) ~= 'string' then return nil end
    if not byName then
      byName = {}
      for _, n in pairs(nodes) do
        if type(n) == 'table' and type(n.name) == 'string' then byName[n.name] = n end
      end
    end
    return byName[id]
  end
  for _, prop in pairs(type(vehicle.props) == 'table' and vehicle.props or {}) do
    if type(prop) == 'table' and prop.upaIntSwap == true and type(prop.mesh) == 'string' and prop.mesh ~= 'SPOTLIGHT'
      and prop.mesh ~= 'POINTLIGHT' and prop.baseRotationGlobal == nil then
      local nr, nx, ny = nodeOf(prop.idRef), nodeOf(prop.idX), nodeOf(prop.idY)
      local F = nr and nx and ny and nr.pos and nx.pos and ny.pos and S.propFrameMat(nr.pos, nx.pos, ny.pos)
      if F then
        local dirs = vehicle.directoriesLoaded
        if type(prop.upaDaeDir) == 'string' and prop.upaDaeDir ~= '' then
          dirs = {prop.upaDaeDir}
          for _, d in ipairs(type(vehicle.directoriesLoaded) == 'table' and vehicle.directoriesLoaded or {}) do dirs[#dirs + 1] = d end
        end
        local p = S.daeNodePos(prop.mesh, dirs)
        local M = p and p.rot
        -- a model turned in its file shows that way; one standing straight there (the common
        -- wheels, turned only by their baseRotation) as it was on its own car's frame
        local lk = prop.upaIntLook
        if type(lk) == 'table' and #lk == 9 and (not M or M[1][1] + M[2][2] + M[3][3] > 3 - 1e-4) then
          M = {{lk[1], lk[2], lk[3]}, {lk[4], lk[5], lk[6]}, {lk[7], lk[8], lk[9]}}
        elseif not M then
          M = S.m3mul(F, S.propBaseMat(prop.baseRotation))
          noModel = noModel + 1
        end
        local sp, cs = prop.rotation, prop.upaIntSpin
        if type(sp) == 'table' and type(cs) == 'table' and type(prop.upaIntBase) == 'table' then
          local sd = S.v3norm({tonumber(sp.x) or 0, tonumber(sp.y) or 0, tonumber(sp.z) or 0})
          local sc = S.v3norm({tonumber(cs.x) or 0, tonumber(cs.y) or 0, tonumber(cs.z) or 0})
          if sd and sc then
            local cd = S.m3apply(M, sd)
            local cc = S.m3apply(S.m3mul(F, S.propBaseMat(prop.upaIntBase)), sc)
            if S.v3dot(cd, cc) < 0 then cd = {-cd[1], -cd[2], -cd[3]} end
            M = S.m3mul(S.m3between(cd, cc), M)
            lined = lined + 1
          end
        end
        local R = type(prop.upaIntRot) == 'table' and S.nodeRotateMat(prop.upaIntRot)
        if R then M = S.m3mul(R, M) end
        local bx, by, bz = S.propBaseEuler(S.m3mul(S.m3T(F), M))
        prop.baseRotation = {x = bx, y = by, z = bz}
        turned = turned + 1
      end
    end
  end
  if turned > 0 then
    log('I', logTag, string.format('interior swap props: %d turned onto the car\'s frames (%d steering wheel models lined up with the car\'s column%s)',
      turned, lined, noModel > 0 and string.format(', %d without their model file turn', noModel) or ''))
  end
end

-- props (gauge needles, a steering wheel...) of an added part hang on three nodes each (idRef,
-- idX, idY: their place and their turn). A gauge part's are often its car's dashboard or body
-- nodes, not its own: left behind with the donor's body, the game threw those props away - gauges
-- without needles. Those nodes come along as light points of the part, where they are on the
-- donor car, each tied to the part's 3 nearest nodes. Called before the part is sized and renamed.
S.addPropAnchors = function(part, model, idx, known)
  -- known: names the added part already has (its parent parts - a supercharger under its engine: the
  -- engine has e3l, bringing another e3l would put the engine's beams on a 0.3 kg point)
  local pr = part.props
  if type(pr) ~= 'table' or type(pr[1]) ~= 'table' or type(part.nodes) ~= 'table' then return 0 end
  local cols = {}
  for i, h in ipairs(pr[1]) do
    if h == 'idRef:' or h == 'idX:' or h == 'idY:' then cols[#cols + 1] = i end
  end
  if #cols == 0 then return 0 end
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'})
  if not okCtx or not ioCtx then return 0 end
  local function eachNode(p, fn)
    for _, row in ipairs(type(p) == 'table' and type(p.nodes) == 'table' and p.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
        fn(row[1], vec3(row[2], row[3], row[4]))
      end
    end
  end
  -- the part's own nodes (to tie to) and those of its default sub parts (not missing either)
  local own, partNodes = {}, {}
  eachNode(part, function(n, p)
    own[n] = true
    partNodes[#partNodes + 1] = {n = n, p = p}
  end)
  if #partNodes < 3 then return 0 end
  local visited = {}
  local function sub(p, depth)
    for _, s in ipairs(type(p) == 'table' and (p.slots2 or p.slots) or {}) do
      local d = type(s) == 'table' and s.default
      if type(d) == 'string' and d ~= '' and not visited[d] and depth < 8 then
        visited[d] = true
        local okP, sp = pcall(origGetPart, ioCtx, d)
        if okP and type(sp) == 'table' then
          eachNode(sp, function(n) own[n] = true end)
          sub(sp, depth + 1)
        end
      end
    end
  end
  sub(part, 0)
  local missing, left = {}, 0
  for r = 2, #pr do
    local row = pr[r]
    if type(row) == 'table' and row[1] ~= nil then
      for _, c in ipairs(cols) do
        local n = row[c]
        if type(n) == 'string' and n ~= '' and not own[n] and not missing[n] and not (type(known) == 'table' and known[n]) then
          missing[n] = true
          left = left + 1
        end
      end
    end
  end
  if left == 0 then return 0 end
  -- where they are on the donor car: its default parts, from its main part down
  local pos, seen = {}, {}
  local function find(name, depth)
    if left == 0 or depth > 30 or seen[name] then return end
    seen[name] = true
    local okP, p = pcall(origGetPart, ioCtx, name)
    if not okP or type(p) ~= 'table' then return end
    eachNode(p, function(n, v)
      if missing[n] and not pos[n] then
        pos[n] = v
        left = left - 1
      end
    end)
    for _, s in ipairs(p.slots2 or p.slots or {}) do
      if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' then find(s.default, depth + 1) end
    end
  end
  local main = jbeamIO.getMainPartName(ioCtx)
  if main then find(main, 0) end
  -- the brought points only carry the props: the part's own beams / triangles to them (a
  -- supercharger's 4.7 MN/m beams to its engine's e3l / e3r / e4l, made for heavy block nodes) on a
  -- 0.3 kg point blew the car up at once. They are left out, as all its rows to the donor car are
  -- (S.isolateExtras) - the part hangs on its virtual mount
  local cut = 0
  if next(pos) then
    for _, key in ipairs({'beams', 'triangles', 'quads', 'hydros', 'torsionbars'}) do
      local sec = part[key]
      if type(sec) == 'table' then
        local keep = {}
        for i, row in ipairs(sec) do
          local uses = false
          if i > 1 and type(row) == 'table' then
            for c = 1, 4 do
              if type(row[c]) == 'string' and pos[row[c]] then uses = true break end
            end
          end
          if uses then cut = cut + 1 else keep[#keep + 1] = row end
        end
        part[key] = keep
      end
    end
  end
  if type(part.beams) ~= 'table' then part.beams = {{'id1:', 'id2:'}} end
  -- inline options: the modifier rows above them in the lists would apply to them too
  -- (upaPropAnchor: the virtual mount's cage leaves them out - S.mountExtra; they ride on their 3 beams)
  local nodeOpts = {nodeWeight = 0.3, collision = false, selfCollision = false, group = '', upaPropAnchor = true}
  local beamOpts = {beamType = '|NORMAL', beamSpring = 200000, beamDamp = 20, beamDeform = math.huge, beamStrength = math.huge,
    beamPrecompression = 1, breakGroup = '', deformGroup = ''}
  local added = {}
  for n, p in pairs(pos) do
    part.nodes[#part.nodes + 1] = {n, p.x, p.y, p.z, deepcopy(nodeOpts)}
    table.sort(partNodes, function(a, b) return a.p:squaredDistance(p) < b.p:squaredDistance(p) end)
    -- its 3 nearest part points, none sitting on it (a beam of no length has no direction)
    local tied = 0
    for _, pn in ipairs(partNodes) do
      if tied >= 3 then break end
      if pn.p:squaredDistance(p) > 0.02 * 0.02 then
        part.beams[#part.beams + 1] = {n, pn.n, deepcopy(beamOpts)}
        tied = tied + 1
      end
    end
    added[#added + 1] = n
  end
  if #added > 0 then
    table.sort(added)
    log('I', logTag, string.format('extra part %d, %s: %d prop nodes of its car brought along (gauge needles...): %s%s%s', idx, tostring(part.partName),
      #added, table.concat(added, ' '), left > 0 and string.format('; %d not found on the donor car', left) or '',
      cut > 0 and string.format('; %d of its beams / triangles to them left out (they only carry the props)', cut) or ''))
  end
  return #added
end

-- a part whose model hangs on fewer than 3 of its own points (a gooseneck hitch: the 2 points of its
-- ball, the rest of its model on its car's frame / flatbed) had no model at all, as a preview and
-- installed: the game needs 3 points not on one line to hold a mesh ("FLEXBODY ERROR ... VY node
-- not found"). Some of those car nodes come along as light, non colliding points of the part, in its
-- mesh groups: first those its click trigger and rails use, then those its beams go to, then the
-- nearest of its mesh groups - braced to its own points and to each other (one stiff piece). Its own
-- stiff beams to them stay out (made for heavy frame nodes). Before the part is sized and renamed;
-- known: names the added part already has. Returns how many came.
S.addMeshAnchors = function(part, model, label, known)
  if type(part) ~= 'table' or type(part.nodes) ~= 'table' or type(part.flexbodies) ~= 'table' then return 0 end
  local groups, groupList = {}, {}
  for _, row in ipairs(part.flexbodies) do
    if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'mesh' and type(row[2]) == 'table' then
      for _, g in ipairs(row[2]) do
        if type(g) == 'string' and g ~= '' and not groups[g] then
          groups[g] = true
          groupList[#groupList + 1] = g
        end
      end
    end
  end
  if #groupList == 0 then return 0 end
  -- the nodes of a part: name, place, in one of the mesh groups
  local function eachNode(p, fn)
    local group
    for _, row in ipairs(type(p) == 'table' and type(p.nodes) == 'table' and p.nodes or {}) do
      if type(row) == 'table' then
        if row[1] == nil and row.group ~= nil then group = row.group end
        if type(row[1]) == 'string' and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
          local g = (type(row[5]) == 'table' and row[5].group ~= nil) and row[5].group or group
          local inMesh = false
          for _, s in ipairs(type(g) == 'table' and g or {g}) do if groups[s] then inMesh = true end end
          fn(row[1], vec3(row[2], row[3], row[4]), inMesh)
        end
      end
    end
  end
  local isKnown = function(n) return type(known) == 'table' and known[n] ~= nil end
  local own, ownList, meshPts = {}, {}, {}
  eachNode(part, function(n, p, inMesh)
    own[n] = true
    ownList[#ownList + 1] = {n = n, p = p}
    if inMesh then meshPts[#meshPts + 1] = p end
  end)
  -- (no points of its own: it comes as its model only - S.partReason)
  if #ownList == 0 then return 0 end
  -- 3 points not on one line (1 cm off it at least): a mesh can hang on them
  local function spread(pts)
    if #pts < 3 then return false end
    local a, b, far = pts[1], nil, 0
    for _, p in ipairs(pts) do
      local d = p:squaredDistance(a)
      if d > far then b, far = p, d end
    end
    if not b or far < 0.0001 then return false end
    local ab = b - a
    local len = ab:length()
    for _, p in ipairs(pts) do
      if (p - a):cross(ab):length() / len > 0.01 then return true end
    end
    return false
  end
  if spread(meshPts) then return 0 end
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'})
  if not okCtx or not ioCtx then return 0 end
  -- the points of its default sub parts come with it: they count too
  local visited = {}
  local function sub(p, depth)
    for _, s in ipairs(type(p) == 'table' and (p.slots2 or p.slots) or {}) do
      local d = type(s) == 'table' and s.default
      if type(d) == 'string' and d ~= '' and not visited[d] and depth < 8 then
        visited[d] = true
        local okP, sp = pcall(origGetPart, ioCtx, d)
        if okP and type(sp) == 'table' then
          eachNode(sp, function(n, p2, inMesh)
            own[n] = true
            if inMesh then meshPts[#meshPts + 1] = p2 end
          end)
          sub(sp, depth + 1)
        end
      end
    end
  end
  sub(part, 0)
  if spread(meshPts) then return 0 end
  -- the car nodes it uses, by how much they matter: 1 its click triggers and rails, 2 its beams
  local level = {}
  local function want(n, lv)
    if type(n) == 'string' and n ~= '' and not own[n] and not isKnown(n) and (level[n] == nil or level[n] > lv) then level[n] = lv end
  end
  for _, key in ipairs({'triggers', 'triggers2'}) do
    local sec = part[key]
    if type(sec) == 'table' and type(sec[1]) == 'table' then
      local cols = {}
      for i, h in ipairs(sec[1]) do
        if h == 'idRef:' or h == 'idX:' or h == 'idY:' then cols[#cols + 1] = i end
      end
      for r = 2, #sec do
        local row = sec[r]
        if type(row) == 'table' and row[1] ~= nil then
          for _, c in ipairs(cols) do want(row[c], 1) end
        end
      end
    end
  end
  for _, rail in pairs(type(part.rails) == 'table' and part.rails or {}) do
    for _, n in ipairs(type(rail) == 'table' and type(rail['links:']) == 'table' and rail['links:'] or {}) do want(n, 1) end
  end
  for _, key in ipairs({'beams', 'triangles', 'quads'}) do
    local sec = part[key]
    for r = 2, type(sec) == 'table' and #sec or 0 do
      local row = sec[r]
      if type(row) == 'table' and row[1] ~= nil then
        for c = 1, 4 do want(row[c], 2) end
      end
    end
  end
  -- where they are on the donor car (3: the other nodes of its mesh groups): first the parts that
  -- hold its slot (a flatbed for its gooseneck), then its default parts from its main part down
  local pos, cands, seen = {}, {}, {}
  local function scan(p)
    eachNode(p, function(n, v, inMesh)
      if own[n] or isKnown(n) then return end
      if level[n] then
        if not pos[n] then pos[n] = v end
      elseif inMesh and not seen[n] then
        seen[n] = true
        cands[#cands + 1] = {n = n, p = v, level = 3}
      end
    end)
  end
  local types = {}
  for _, t in ipairs(type(part.slotType) == 'table' and part.slotType or {part.slotType}) do
    if type(t) == 'string' then types[t] = true end
  end
  local okA, avail = pcall(jbeamIO.getAvailableParts, ioCtx)
  for pname, info in pairs(okA and type(avail) == 'table' and avail or {}) do
    local holds = false
    for slotName, s in pairs(type(info) == 'table' and type(info.slotInfoUi) == 'table' and info.slotInfoUi or {}) do
      if type(s) == 'table' then
        for _, t in ipairs(type(s.allowTypes) == 'table' and s.allowTypes or {s.type or slotName}) do
          if types[t] then holds = true end
        end
      end
    end
    if holds then
      local okP, p = pcall(origGetPart, ioCtx, pname)
      if okP and type(p) == 'table' then scan(p) end
    end
  end
  local walked = {}
  local function tree(name, depth)
    if depth > 30 or type(name) ~= 'string' or name == '' or walked[name] then return end
    walked[name] = true
    local okP, p = pcall(origGetPart, ioCtx, name)
    if not okP or type(p) ~= 'table' then return end
    scan(p)
    for _, s in ipairs(p.slots2 or p.slots or {}) do
      if type(s) == 'table' then tree(s.default, depth + 1) end
    end
  end
  local okM, main = pcall(jbeamIO.getMainPartName, ioCtx)
  if okM and main then tree(main, 0) end
  for n, v in pairs(pos) do cands[#cands + 1] = {n = n, p = v, level = level[n]} end
  -- the nearest to the part first (within 2 m), none sitting on another point; 4 to 8 of them
  local centre = vec3()
  for _, o in ipairs(ownList) do centre = centre + o.p end
  centre = centre / #ownList
  for _, c in ipairs(cands) do c.d = c.p:squaredDistance(centre) end
  table.sort(cands, function(a, b)
    if a.level ~= b.level then return a.level < b.level end
    if a.d ~= b.d then return a.d < b.d end
    return a.n < b.n
  end)
  local chosen, pts = {}, {}
  for _, p in ipairs(meshPts) do pts[#pts + 1] = p end
  for _, c in ipairs(cands) do
    if #chosen >= 8 or (#chosen >= 4 and spread(pts)) then break end
    local clear = c.d < 4
    for _, o in ipairs(ownList) do
      if clear and o.p:squaredDistance(c.p) < 0.0004 then clear = false end
    end
    for _, o in ipairs(chosen) do
      if clear and o.p:squaredDistance(c.p) < 0.0004 then clear = false end
    end
    if clear then
      chosen[#chosen + 1] = c
      pts[#pts + 1] = c.p
    end
  end
  if #chosen == 0 or not spread(pts) then
    log('W', logTag, string.format('%s: its model hangs on %d of its points - too few to show it, and no nodes of its car found to add', tostring(label), #meshPts))
    return 0
  end
  local picked = {}
  for _, c in ipairs(chosen) do picked[c.n] = true end
  -- its own beams / triangles to them stay out (stiff beams made for heavy frame nodes)
  local cut = 0
  for _, key in ipairs({'beams', 'triangles', 'quads', 'hydros', 'torsionbars'}) do
    local sec = part[key]
    if type(sec) == 'table' then
      local keep = {}
      for i, row in ipairs(sec) do
        local uses = false
        if i > 1 and type(row) == 'table' then
          for c = 1, 4 do
            if type(row[c]) == 'string' and picked[row[c]] then uses = true break end
          end
        end
        if uses then cut = cut + 1 else keep[#keep + 1] = row end
      end
      part[key] = keep
    end
  end
  if type(part.beams) ~= 'table' or #part.beams == 0 then part.beams = {{'id1:', 'id2:'}} end
  -- inline options: the modifier rows above them in the lists would apply to them too. 0.5 kg each,
  -- 100 kN/m braces (w*dt about 0.75 with 11 of them)
  local beamOpts = {beamType = '|NORMAL', beamSpring = 100000, beamDamp = 10, beamDeform = math.huge, beamStrength = math.huge,
    beamPrecompression = 1, breakGroup = '', deformGroup = ''}
  local placed, names = {}, {}
  for _, c in ipairs(chosen) do
    part.nodes[#part.nodes + 1] = {c.n, c.p.x, c.p.y, c.p.z, {nodeWeight = 0.5, collision = false, selfCollision = false,
      staticCollision = false, group = deepcopy(groupList), upaMeshAnchor = true}}
    -- its 4 nearest own points and every point brought before it
    table.sort(ownList, function(a, b) return a.p:squaredDistance(c.p) < b.p:squaredDistance(c.p) end)
    for i, o in ipairs(ownList) do
      if i > 4 then break end
      part.beams[#part.beams + 1] = {c.n, o.n, deepcopy(beamOpts)}
    end
    for _, o in ipairs(placed) do part.beams[#part.beams + 1] = {c.n, o.n, deepcopy(beamOpts)} end
    placed[#placed + 1] = c
    names[#names + 1] = c.n
  end
  log('I', logTag, string.format('%s: its model hangs on %d of its points - %d nodes of its car brought along to hold it: %s%s', tostring(label),
    #meshPts, #names, table.concat(names, ' '), cut > 0 and string.format('; %d of its beams / triangles to them left out', cut) or ''))
  return #names
end

-- where named nodes are on a donor car: first the parts that hold the part's slot (a trunk for its
-- lip spoiler), then the donor's default parts from its main part down. want: {name = true};
-- returns {name = vec3} for those found
S.donorNodePlaces = function(ioCtx, part, want)
  local pos, left = {}, 0
  for _ in pairs(want) do left = left + 1 end
  if left == 0 then return pos end
  local function scan(p)
    for _, row in ipairs(type(p) == 'table' and type(p.nodes) == 'table' and p.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and want[row[1]] and not pos[row[1]]
        and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
        pos[row[1]] = vec3(row[2], row[3], row[4])
        left = left - 1
      end
    end
  end
  local types = {}
  for _, t in ipairs(type(part.slotType) == 'table' and part.slotType or {part.slotType}) do
    if type(t) == 'string' then types[t] = true end
  end
  local okA, avail = pcall(jbeamIO.getAvailableParts, ioCtx)
  for pname, info in pairs(okA and type(avail) == 'table' and avail or {}) do
    if left == 0 then break end
    local holds = false
    for slotName, s in pairs(type(info) == 'table' and type(info.slotInfoUi) == 'table' and info.slotInfoUi or {}) do
      if type(s) == 'table' then
        for _, t in ipairs(type(s.allowTypes) == 'table' and s.allowTypes or {s.type or slotName}) do
          if types[t] then holds = true end
        end
      end
    end
    if holds then
      local okP, p = pcall(origGetPart, ioCtx, pname)
      if okP and type(p) == 'table' then scan(p) end
    end
  end
  local walked = {}
  local function tree(name, depth)
    if left == 0 or depth > 30 or type(name) ~= 'string' or name == '' or walked[name] then return end
    walked[name] = true
    local okP, p = pcall(origGetPart, ioCtx, name)
    if not okP or type(p) ~= 'table' then return end
    scan(p)
    for _, s in ipairs(p.slots2 or p.slots or {}) do
      if type(s) == 'table' then tree(s.default, depth + 1) end
    end
  end
  local okM, main = pcall(jbeamIO.getMainPartName, ioCtx)
  if okM and main then tree(main, 0) end
  return pos
end

-- an added part's downforce (wing, spoiler, lip, splitter, diffuser): BeamNG puts much of it on
-- hidden lift triangles that sit partly or wholly on its car's body nodes (the Scintilla big wing:
-- its rear chassis and its front bumper for balance; the ETKI small spoiler: all of it on the
-- trunk). They were left out with the part's other rows to its donor's body, so the part came
-- without that downforce. Now the nodes of those triangles that it lacks come along as its points,
-- where they are on the donor (1 kg, no collision); Phase2 welds each to the car's nearest structure
-- (S.weldAeroAnchors), so the downforce goes into the car where it went on the donor. Its other
-- rows to them stay out (beams made for heavy body nodes). Before the part is sized and renamed;
-- known: names the added part already has (its parent parts); brought: the points this added part
-- brought already (its sub parts' other rows to them stay out too). Returns how many points came.
S.addAeroAnchors = function(part, model, label, known, brought)
  if type(part) ~= 'table' or type(part.nodes) ~= 'table' or type(part.triangles) ~= 'table' then return 0 end
  local own = {}
  local function ownNodes(p)
    for _, row in ipairs(type(p) == 'table' and type(p.nodes) == 'table' and p.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' then own[row[1]] = true end
    end
  end
  ownNodes(part)
  local function have(n) return own[n] or (type(known) == 'table' and known[n] ~= nil) end
  local function isBrought(n) return type(brought) == 'table' and brought[n] == true end
  -- its lift triangles: liftCoef from the row or from a modifier row above it, a number or a
  -- "$=$components..." expression
  local lift
  local liftRow, rows, usesBrought = {}, {}, false
  for i, row in ipairs(part.triangles) do
    if i > 1 and type(row) == 'table' then
      if row[1] == nil then
        if row.liftCoef ~= nil then lift = row.liftCoef end
      elseif type(row[1]) == 'string' and type(row[2]) == 'string' and type(row[3]) == 'string' then
        local l = lift
        if type(row[4]) == 'table' and row[4].liftCoef ~= nil then l = row[4].liftCoef end
        if (type(l) == 'number' and l ~= 0) or type(l) == 'string' then
          liftRow[row] = true
          rows[#rows + 1] = row
        end
      end
    end
  end
  -- (any row of it on a point a parent part brought: its sub part's rows to it get sorted below too)
  if type(brought) == 'table' and next(brought) then
    for _, key in ipairs({'beams', 'triangles', 'quads', 'hydros', 'torsionbars'}) do
      for i, row in ipairs(type(part[key]) == 'table' and part[key] or {}) do
        if i > 1 and type(row) == 'table' then
          for c = 1, 4 do
            if isBrought(row[c]) then usesBrought = true end
          end
        end
      end
    end
  end
  local want, pos = {}, {}
  local lacking = {}
  for _, row in ipairs(rows) do
    for c = 1, 3 do
      if not have(row[c]) then lacking[#lacking + 1] = row break end
    end
  end
  if #lacking > 0 then
    local okCtx, ioCtx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'})
    if okCtx and ioCtx then
      -- the points of its default sub parts come with it (a triangle on them is whole already)
      local visited = {}
      local function sub(p, depth)
        for _, s in ipairs(type(p) == 'table' and (p.slots2 or p.slots) or {}) do
          local d = type(s) == 'table' and s.default
          if type(d) == 'string' and d ~= '' and not visited[d] and depth < 8 then
            visited[d] = true
            local okP, sp = pcall(origGetPart, ioCtx, d)
            if okP and type(sp) == 'table' then
              ownNodes(sp)
              sub(sp, depth + 1)
            end
          end
        end
      end
      sub(part, 0)
      for _, row in ipairs(lacking) do
        for c = 1, 3 do
          if not have(row[c]) then want[row[c]] = true end
        end
      end
      if next(want) then pos = S.donorNodePlaces(ioCtx, part, want) end
    end
  end
  -- the nodes to bring: those of the lift triangles that are whole with them
  local picked, missing = {}, {}
  for _, row in ipairs(lacking) do
    local ok = true
    for c = 1, 3 do
      if not have(row[c]) and not pos[row[c]] then
        ok = false
        missing[row[c]] = true
      end
    end
    if ok then
      for c = 1, 3 do
        if not have(row[c]) then picked[row[c]] = true end
      end
    end
  end
  if next(picked) == nil and not usesBrought then
    if next(missing) then
      local miss = {}
      for n in pairs(missing) do miss[#miss + 1] = n end
      table.sort(miss)
      log('W', logTag, string.format('%s: %d downforce triangles on its car\'s body, their nodes not found on the donor (%s)', tostring(label), #lacking, table.concat(miss, ' ')))
    end
    return 0
  end
  local function anchor(n) return type(n) == 'string' and (picked[n] or isBrought(n)) end
  local function whole(row)
    for c = 1, 3 do
      if not (have(row[c]) or picked[row[c]]) then return false end
    end
    return true
  end
  -- on those points: its whole lift triangles stay (never colliding: they lie in the car's body),
  -- every other row of it stays out
  local cut, kept = 0, 0
  for _, key in ipairs({'beams', 'triangles', 'quads', 'hydros', 'torsionbars'}) do
    local sec = part[key]
    if type(sec) == 'table' then
      local keep = {}
      for i, row in ipairs(sec) do
        local uses = false
        if i > 1 and type(row) == 'table' and row[1] ~= nil then
          for c = 1, 4 do
            if anchor(row[c]) then uses = true break end
          end
        end
        if uses and key == 'triangles' and liftRow[row] and whole(row) then
          kept = kept + 1
          if type(row[4]) == 'table' then row[4].triangleType = 'NONCOLLIDABLE'
          else table.insert(row, 4, {triangleType = 'NONCOLLIDABLE'}) end
          keep[#keep + 1] = row
        elseif uses then
          cut = cut + 1
        else
          keep[#keep + 1] = row
        end
      end
      part[key] = keep
    end
  end
  local names = {}
  for n in pairs(picked) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do
    local p = pos[n]
    if type(brought) == 'table' then brought[n] = true end
    part.nodes[#part.nodes + 1] = {n, p.x, p.y, p.z, {nodeWeight = 1, collision = false, selfCollision = false,
      staticCollision = false, group = '', upaAeroAnchor = true}}
  end
  local lost = 0
  for _ in pairs(missing) do lost = lost + 1 end
  log('I', logTag, string.format('%s: %d of its downforce triangles sit on its car\'s body - kept, %d points of its car brought along for them (welded to this car)%s%s%s',
    tostring(label), kept, #names, #names > 0 and (': ' .. table.concat(names, ' ')) or '',
    cut > 0 and string.format('; %d of its other rows to them left out', cut) or '',
    lost > 0 and string.format('; %d nodes not found on the donor (their triangles stay out)', lost) or ''))
  return #names
end

-- the powertrain devices an added part (or a sub part of it) brings, by name
S.noteExtraDevices = function(part, idx)
  if type(S.extraDevices) ~= 'table' or type(part.powertrain) ~= 'table' then return end
  for _, row in ipairs(part.powertrain) do
    if type(row) == 'table' and type(row[2]) == 'string' and row[1] ~= 'type' then S.extraDevices[row[2]] = idx end
  end
end

-- an added exhaust: the game follows exhaust beams ("isExhaust") from start nodes (the engine's
-- exhaust ports, also "isExhaust") and lets the smoke, flames and exhaust sound out where a pipe
-- ends. An added exhaust came cut off at the donor's engine, so its pipes started nowhere and stayed
-- dead. Each pipe of it gets a start again - its end nearest the car's engine (or its own start
-- markers, if it has them) - and its beams count for the car's engine: its tips work like the
-- car's own, for any number of exhausts.
S.connectExtraExhausts = function(vehicle, extras)
  local engine
  for _, d in pairs(type(vehicle.powertrain) == 'table' and vehicle.powertrain or {}) do
    if type(d) == 'table' and d.type == 'combustionEngine' and type(d.name) == 'string' and (not engine or d.name == 'mainEngine') then engine = d.name end
  end
  if not engine then return 0 end
  local function added(n) return type(n.name) == 'string' and n.name:find('^upa%d+_') ~= nil end
  -- where the car's own exhaust starts (else its engine block): a pipe's inlet is its end nearest it
  local ref, refCount = vec3(0, 0, 0), 0
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.pos and n.isExhaust and n.isExhaust ~= '' and not added(n) then
      ref = ref + n.pos
      refCount = refCount + 1
    end
  end
  if refCount == 0 then
    local data = vehicle[engine]
    for _, cid in pairs(type(data) == 'table' and type(data.torqueReactionNodes_nodes) == 'table' and data.torqueReactionNodes_nodes or {}) do
      local n = vehicle.nodes[cid]
      if n and n.pos then
        ref = ref + n.pos
        refCount = refCount + 1
      end
    end
  end
  if refCount > 0 then ref = ref / refCount end
  local total = 0
  for i, ex in ipairs(extras) do
    local prefix = 'upa' .. i .. '_'
    local function mine(n) return n and type(n.name) == 'string' and n.name:sub(1, #prefix) == prefix end
    -- its exhaust beams as a graph of pipes
    local adj, beams = {}, 0
    for _, b in pairs(type(ex) == 'table' and not ex.meshOnly and vehicle.beams or {}) do
      if type(b) == 'table' and b.isExhaust and b.isExhaust ~= '' and mine(vehicle.nodes[b.id1]) and mine(vehicle.nodes[b.id2]) then
        b.isExhaust = engine
        adj[b.id1] = adj[b.id1] or {}
        adj[b.id2] = adj[b.id2] or {}
        table.insert(adj[b.id1], b.id2)
        table.insert(adj[b.id2], b.id1)
        beams = beams + 1
      end
    end
    local pipes = 0
    local seen = {}
    for cid, _ in pairs(adj) do
      if not seen[cid] then
        seen[cid] = true
        local stack, ends, marked = {cid}, {}, false
        while #stack > 0 do
          local c = table.remove(stack)
          local n = vehicle.nodes[c]
          if n.isExhaust and n.isExhaust ~= '' then
            n.isExhaust = engine
            marked = true
          end
          if #adj[c] == 1 then ends[#ends + 1] = c end
          for _, o in ipairs(adj[c]) do
            if not seen[o] then
              seen[o] = true
              stack[#stack + 1] = o
            end
          end
        end
        if not marked and #ends >= 2 then
          local best, bestD
          for _, c in ipairs(ends) do
            local p = vehicle.nodes[c].pos
            local d = refCount > 0 and p:distance(ref) or p.y -- no engine point: the front-most end
            if not bestD or d < bestD then best, bestD = c, d end
          end
          vehicle.nodes[best].isExhaust = engine
          marked = true
        end
        if marked then pipes = pipes + 1 end
      end
    end
    if pipes > 0 then
      log('I', logTag, string.format('extra part %d (%s): exhaust on %s (%d pipes, %d exhaust beams) - its tips smoke, pop and sound like the car\'s own',
        i, tostring(ex.part), engine, pipes, beams))
      total = total + pipes
    end
  end
  return total
end

--------------------------------------------------------------------------------
-- exhaust outlets on / off (section 4): each exhaust starts at a start node ("isExhaust" - an
-- engine's exhaust port, an added exhaust's inlet, S.connectExtraExhausts) and the game lets the
-- smoke, flames and exhaust sound out at the ends of the pipes it reaches. A start switched off
-- leads nowhere: its pipes go quiet (the car's own exhaust left on the engine after new mufflers
-- went on smoked from under the engine). Kept by the start node's name
-- (cfg.partAttacher.exhaustOff = {{n = name, p = its part}}); its pipes keep their marks, so
-- the list still shows its outlets.
--------------------------------------------------------------------------------
S.isExhaustFlag = function(v) return v ~= nil and v ~= false and v ~= '' end

S.applyExhaustOff = function(vehicle, list)
  local off = {}
  for _, e in ipairs(list) do
    local name = type(e) == 'table' and e.n or e
    if type(name) == 'string' then off[name] = true end
  end
  local done, left = 0, 0
  for _, n in pairs(type(vehicle.nodes) == 'table' and vehicle.nodes or {}) do
    if type(n) == 'table' and S.isExhaustFlag(n.isExhaust) then
      if off[n.name] then
        n.isExhaust = nil
        done = done + 1
      else
        left = left + 1
      end
    end
  end
  return string.format('%d switched off, %d left on%s', done, left, left == 0 and ' (no smoke; the exhaust sound comes from the engine)' or '')
end

-- devices of added parts that hang on an engine (a truck's air compressor on its engine's 3rd
-- output): the car's engine gets the output ports they need (an engine has only 1 unless its jbeam
-- says more), a port another device already uses moves them to a free one, and an engine of
-- another name than the donor's becomes theirs. Devices that need an energy storage the car does
-- not have (the compressor's air tank) are reported.
S.connectExtraDevices = function(vehicle)
  local pt = vehicle.powertrain
  if type(pt) ~= 'table' or type(S.extraDevices) ~= 'table' or next(S.extraDevices) == nil then return end
  local byName, kids = {}, {}
  for _, d in pairs(pt) do
    if type(d) == 'table' and type(d.name) == 'string' then byName[d.name] = d end
  end
  for _, d in pairs(byName) do
    if type(d.inputName) == 'string' then
      kids[d.inputName] = kids[d.inputName] or {}
      table.insert(kids[d.inputName], d)
    end
  end
  local engine = byName.mainEngine
  if not (engine and engine.type == 'combustionEngine') then
    engine = nil
    for name, d in pairs(byName) do
      if d.type == 'combustionEngine' and not S.extraDevices[name] and (not engine or name < engine.name) then engine = d end
    end
  end
  local storages = {}
  for _, s in pairs(type(vehicle.energyStorage) == 'table' and vehicle.energyStorage or {}) do
    if type(s) == 'table' and type(s.name) == 'string' then storages[s.name] = true end
  end
  local names = {}
  for name, _ in pairs(S.extraDevices) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local d = byName[name]
    local parent = d and byName[d.inputName]
    if d and not parent and engine and type(d.inputName) == 'string' and d.inputName:lower():find('engine', 1, true) then
      log('I', logTag, string.format('added device %s: the car has no %s, it goes onto %s', name, d.inputName, engine.name))
      d.inputName = engine.name
      parent = engine
      kids[engine.name] = kids[engine.name] or {}
      table.insert(kids[engine.name], d)
    end
    local data = parent and parent.type == 'combustionEngine' and vehicle[parent.name]
    if type(data) == 'table' then
      local ports = tonumber(data.numberOfOutputPorts) or 1
      local used = {}
      for _, c in ipairs(kids[parent.name] or {}) do
        if c ~= d then used[tonumber(c.inputIndex) or 1] = true end
      end
      local idx = tonumber(d.inputIndex) or 1
      if used[idx] then
        local from = idx
        idx = math.max(ports, 1) + 1
        while used[idx] do idx = idx + 1 end
        log('I', logTag, string.format('added device %s: output %d of %s is taken, it uses output %d', name, from, parent.name, idx))
      end
      d.inputIndex = idx
      if idx > ports then
        data.numberOfOutputPorts = idx
        log('I', logTag, string.format('added device %s: %s now has %d output ports (was %d)', name, parent.name, idx, ports))
      end
    end
    local own = d and vehicle[name]
    local need = type(own) == 'table' and own.energyStorage
    for _, s in ipairs(type(need) == 'table' and need or {need}) do
      if type(s) == 'string' and not storages[s] then
        log('W', logTag, string.format('added device %s needs the energy storage %s, the car has none', name, s))
        msg(string.format('%s neturi kur kaupti: reikia "%s" (pvz. oro bako is tos pacios masinos) - pridek ir ji.', name, s), 10)
      end
    end
  end
end

local function wrappedUnifyPartJournal(ioCtx, journal)
  local swaps = pendingUnifySwaps
  local engineSwap = pendingUnifyEngine
  local logicSwap = pendingUnifyLogic
  local extras = S.pendingUnifyExtras
  pendingUnifySwaps, pendingUnifyEngine, pendingUnifyLogic, S.pendingUnifyExtras = nil, nil, nil, nil
  -- corner wheels first, on the raw names (the swaps below rename the nodes of their trees)
  if S.cornerLoad and type(journal) == 'table' then
    local ok, res = pcall(S.splitCornerWheels, journal)
    log(ok and 'I' or 'E', logTag, 'wheels per corner: ' .. tostring(res))
  end
  S.cornerLoad = nil
  local ghostSwapScale = S.ghostSwapScale
  S.ghostSwapScale = nil
  if ghostSwapScale and type(journal) == 'table' then
    -- the preview's main part (the suspension): the parent that is no entry's child
    local children, root = {}, nil
    for _, entry in ipairs(journal) do
      if type(entry[2]) == 'table' then children[entry[2]] = true end
    end
    for _, entry in ipairs(journal) do
      if type(entry[1]) == 'table' and not children[entry[1]] then
        root = entry[1]
        break
      end
    end
    local ok, res = pcall(S.scaleSwapTree, journal, ghostSwapScale, root, nil)
    log(ok and 'I' or 'E', logTag, 'scaled suspension preview: ' .. tostring(res))
  end
  if extras and type(journal) == 'table' then
    local ok, err = pcall(S.isolateExtras, journal, extras)
    if not ok then log('E', logTag, 'isolating the added parts failed: ' .. tostring(err)) end
  end
  if logicSwap and type(journal) == 'table' then
    local ok, err = pcall(prepareTuneParts, journal, logicSwap)
    if not ok then log('E', logTag, 'preparing donor tuning parts failed: ' .. tostring(err)) end
  end
  local gbScaled = S.pendingUnifyGearbox
  S.pendingUnifyGearbox = nil
  if gbScaled and type(journal) == 'table' then
    local ok, res = pcall(S.scaleGearboxTree, journal, gbScaled)
    log(ok and 'I' or 'E', logTag, 'gearbox swap size: ' .. tostring(res))
  end
  S.subframeEngineOut = nil
  if swaps and type(journal) == 'table' then
    local ok, err = pcall(renameSwappedTrees, journal, swaps)
    if not ok then log('E', logTag, 'renaming swapped parts failed: ' .. tostring(err)) end
  end
  if engineSwap and type(journal) == 'table' then
    local ok, err = pcall(renameSwappedEngine, journal, engineSwap)
    if not ok then log('E', logTag, 'renaming swapped engine failed: ' .. tostring(err)) end
  end
  return origUnifyPartJournal(ioCtx, journal)
end

-- the loader's part finding: a body swap preview's running gear filter (S.bodyGhost) lives only
-- while its parts are found, so the game's own part lookups never see it
S.findPartsHook = function(ioCtx, vehicleConfig)
  local function done(...)
    S.bodyGhost = nil
    S.ghostSkip = nil
    if S.cornerLoad then S.cornerLoad.finding = false end
    return ...
  end
  return done(wrappedFindParts(ioCtx, vehicleConfig))
end

local function installLoaderHooks()
  if origFindParts then return end
  origFindParts = jbeamSlotSystem.findParts
  origGetPart = jbeamIO.getPart
  origUnifyPartJournal = jbeamSlotSystem.unifyPartJournal
  jbeamSlotSystem.findParts = S.findPartsHook
  jbeamIO.getPart = wrappedGetPart
  jbeamSlotSystem.unifyPartJournal = wrappedUnifyPartJournal
  -- the parts menu's names of a swapped engine (S.wrappedAvailableParts)
  if not S.origAvailableParts then
    S.origAvailableParts = jbeamIO.getAvailableParts
    jbeamIO.getAvailableParts = S.wrappedAvailableParts
  end
end

local function removeLoaderHooks()
  if not origFindParts then return end
  jbeamSlotSystem.findParts = origFindParts
  jbeamIO.getPart = origGetPart
  jbeamSlotSystem.unifyPartJournal = origUnifyPartJournal
  origFindParts, origGetPart, origUnifyPartJournal = nil, nil, nil
  if S.origAvailableParts then
    jbeamIO.getAvailableParts = S.origAvailableParts
    S.origAvailableParts = nil
  end
end

-- nodes nothing may be welded to: the driver / passenger dummies, seats, interior, cargo. On some
-- cars (bolide) the driver dummy even has more nodes than the chassis, and a suspension welded to
-- a soft ragdoll blows the physics up
S.loosePartWords = {'occupant', 'driver', 'passenger', 'seat', 'interior', 'cargo', 'dummy'}
local function isLooseNode(n)
  local o = tostring(n.partOrigin or ''):lower()
  for _, word in ipairs(S.loosePartWords) do
    if o:find(word, 1, true) then return true end
  end
  return false
end

-- every node isPart() picks gets beamed to its k nearest body nodes (current length, so no pull);
-- for imported donor body points, which must all be held or the suspension hangs on nothing
-- isPreferred(n): body nodes to use first (the car's original suspension mounts), then the chassis part
-- visualSet[name]: mesh-only points (1 kg), linked softly so they follow along without carrying load
local function weldEachToNearest(vehicle, isPart, isBody, spec, k, maxDist, isPreferred, visualSet)
  visualSet = visualSet or {}
  local wheelHubs = {}
  for _, w in pairs(vehicle.wheels or {}) do
    if type(w) == 'table' then
      if type(w.node1) == 'number' then wheelHubs[w.node1] = true end
      if type(w.node2) == 'number' then wheelHubs[w.node2] = true end
    end
  end
  local parts, bx, by, bz, bn = {}, {}, {}, {}, {}
  local partSet = {} -- (cids of the parts: the virtual mount's corners for an added part)
  local perOrigin = {}
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and type(n.cid) == 'number' and n.pos then
      if isPart(n) then
        parts[#parts + 1] = n
        partSet[n.cid] = true
      elseif isBody(n) and n.wheelID == nil and not wheelHubs[n.cid] and not isLooseNode(n)
        and (tonumber(n.nodeWeight) or 5) >= 1.0 then -- not on light sheet metal nodes
        local i = #bn + 1
        bn[i], bx[i], by[i], bz[i] = n, n.pos.x, n.pos.y, n.pos.z
        local o = tostring(n.partOrigin)
        perOrigin[o] = (perOrigin[o] or 0) + 1
      end
    end
  end
  if #parts == 0 or #bn == 0 then return 0, #parts end

  -- the car's structure, not fenders or bumpers: every part named like one (chassis, frame, body,
  -- subframe, tub...; the bolide has a chassis and two subframes) and the part with the most nodes
  local chassisOrigin, most = nil, 0
  for o, c in pairs(perOrigin) do
    if c > most then chassisOrigin, most = o, c end
  end
  local structural = {}
  if chassisOrigin then structural[chassisOrigin] = true end
  for o, _ in pairs(perOrigin) do
    local lo = o:lower()
    for _, word in ipairs({'chassis', 'frame', 'body', 'subframe', 'unibody', 'tub', 'monocoque', 'cage'}) do
      if lo:find(word, 1, true) then structural[o] = true break end
    end
  end

  local strength = tonumber(spec.strength) or 40000
  if strength < 0 then strength = math.huge end
  -- bends from half its strength, as BeamNG's own mount beams do (deform 14000 / strength 28000)
  local deform = strength == math.huge and math.huge or strength * 0.5
  local maxD2 = maxDist * maxDist
  vehicle.beams = vehicle.beams or {}
  -- beams are collected first: many welds often end on the same few mount nodes, and their summed
  -- stiffness gets scaled down to what the node mass can take at the 2 kHz step
  local pendingBeams = {}
  local function addBeam(a, b, spring, damp)
    -- mesh-only points are light: soft and almost undamped, or the 2 kHz step goes unstable
    -- (beam damping summed over a node, times the step, over its mass must stay well below 1)
    damp = damp or 150
    if visualSet[a.name] or visualSet[b.name] then spring, damp = 200000, 10 end
    pendingBeams[#pendingBeams + 1] = {a = a, b = b, spring = spring, damp = damp}
  end
  local function commitBeams()
    local added, addedDamp, existing = {}, {}, {}
    for _, pb in ipairs(pendingBeams) do
      for _, n in ipairs({pb.a, pb.b}) do
        added[n.cid] = (added[n.cid] or 0) + pb.spring
        addedDamp[n.cid] = (addedDamp[n.cid] or 0) + pb.damp
        existing[n.cid] = existing[n.cid] or 0
      end
    end
    for _, b in pairs(vehicle.beams) do
      if type(b) == 'table' and type(b.beamSpring) == 'number' and b.beamSpring < 1e9 then
        if existing[b.id1] then existing[b.id1] = existing[b.id1] + b.beamSpring end
        if existing[b.id2] then existing[b.id2] = existing[b.id2] + b.beamSpring end
      end
    end
    local defaultMass = tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 5
    local omega2 = 2500 * 2500 -- omega * dt = 1.25 at 2 kHz
    local factor = {}
    for cid, sum in pairs(added) do
      local n = vehicle.nodes[cid]
      -- the node's real mass (a 0.5 kg floor sized the welds of a 0.3 kg point for 0.5 kg: too stiff)
      local mass = math.max(0.05, tonumber(n and n.nodeWeight) or defaultMass)
      local budget = math.max(mass * omega2 - existing[cid], 0.3 * mass * omega2)
      -- (a virtual mount's corner of an added part, spec.balanceHooks: up to 0.6 - its welds damp
      -- the whole part against the car)
      local dampBudget = ((spec.balanceHooks and partSet[cid]) and 0.6 or 0.3) * mass / 0.0005
      factor[cid] = {
        spring = math.max(0.002, math.min(1, budget / sum)), -- no real floor: the budget is the limit
        damp = math.min(1, dampBudget / math.max(1e-9, addedDamp[cid])),
      }
    end
    local scaled = 0
    for _, pb in ipairs(pendingBeams) do
      local fa, fb = factor[pb.a.cid], factor[pb.b.cid]
      local fs, fd = math.min(fa.spring, fb.spring), math.min(fa.damp, fb.damp)
      if fs < 1 then scaled = scaled + 1 end
      local bcid = vehicle.maxIDs.beams or 0
      vehicle.maxIDs.beams = bcid + 1
      vehicle.beams[bcid] = {
        cid = bcid, id1 = pb.a.cid, id2 = pb.b.cid, beamType = 0,
        beamSpring = pb.spring * fs, beamDamp = pb.damp * fd, beamDeform = deform, beamStrength = strength,
        partOrigin = pb.a.partOrigin,
      }
    end
    return scaled
  end
  local preferredIdx = {}
  if isPreferred then
    for i = 1, #bn do
      if isPreferred(bn[i]) then preferredIdx[i] = true end
    end
  end
  local hasPreferred = next(preferredIdx) ~= nil
  -- filter: 'preferred', 'chassis' or nil (any body node)
  local function nearest(px, py, pz, filter)
    local best = {}
    for i = 1, #bn do
      local okNode = filter == nil
        or (filter == 'chassis' and structural[tostring(bn[i].partOrigin)])
        or (filter == 'preferred' and preferredIdx[i])
      if okNode then
        local dx, dy, dz = bx[i] - px, by[i] - py, bz[i] - pz
        local d2 = dx * dx + dy * dy + dz * dz
        if d2 >= 0.0001 and d2 <= maxD2 then
          if #best < k then
            best[#best + 1] = {i = i, d2 = d2}
            table.sort(best, function(a, b) return a.d2 < b.d2 end)
          elseif d2 < best[k].d2 then
            best[k] = {i = i, d2 = d2}
            table.sort(best, function(a, b) return a.d2 < b.d2 end)
          end
        end
      end
    end
    return best
  end

  -- spring rates kept moderate: too stiff for the node masses makes the 2 kHz physics step unstable
  local weldSpring = 4000000
  local count, loose = 0, 0
  local attached = {} -- cids of the car's nodes that carry the part
  for _, p in ipairs(parts) do
    p.collision, p.selfCollision = false, false
    local px, py, pz = p.pos.x, p.pos.y, p.pos.z
    local best = hasPreferred and nearest(px, py, pz, 'preferred') or {}
    if spec.spread then
      -- independent bundle: besides the original mounts, the load goes into the chassis' nearest
      -- nodes too, so no single body node carries a whole axle
      local used = {}
      for _, b in ipairs(best) do used[b.i] = true end
      for _, b in ipairs(nearest(px, py, pz, 'chassis')) do
        if not used[b.i] then best[#best + 1] = b end
      end
    end
    if #best == 0 then best = nearest(px, py, pz, 'chassis') end
    if #best == 0 then best = nearest(px, py, pz, nil) end
    if #best == 0 then loose = loose + 1 end
    for _, b in ipairs(best) do
      addBeam(p, bn[b.i], weldSpring, spec.balanceHooks and 1500 or nil)
      attached[bn[b.i].cid] = true
      count = count + 1
    end
  end
  local weldCount = count

  -- tie the imported points to their 4 nearest neighbours: a virtual subframe keeps the donor
  -- geometry (shock tops, steering box, link mounts) even where the car's body gives a little.
  -- spec.rigidFrame: every load carrying point to every other within 4 m, a rigid frame of its own
  local linked = {}
  for i = 1, #parts do
    local near = {}
    local rigid = spec.rigidFrame and not visualSet[parts[i].name]
    for j = 1, #parts do
      if j ~= i then
        local d = parts[i].pos:distance(parts[j].pos)
        local limit = (rigid and not visualSet[parts[j].name]) and (spec.hookNodes and 10.0 or 4.0) or 1.5
        if d >= 0.01 and d <= limit then near[#near + 1] = {j = j, d = d} end
      end
    end
    table.sort(near, function(a, b) return a.d < b.d end)
    for m = 1, rigid and #near or math.min(4, #near) do
      local j = near[m].j
      local key = math.min(i, j) .. ':' .. math.max(i, j)
      if not linked[key] then
        linked[key] = true
        addBeam(parts[i], parts[j], weldSpring * 0.5)
        count = count + 1
      end
    end
  end

  -- spec.hookNodes: parts are the virtual frame's corners; every hook (a suspension node the donor's
  -- frame held, an imported donor body point) is held by all of them, never by the car's body.
  -- spec.visualNodes (mesh-only points) follow the 4 nearest hooks / corners softly.
  if spec.hookNodes then
    -- spec.balanceHooks (an added part, a front end): the hooks' beams to a corner ask for no more
    -- than its welds to the car do together. 69 hooks at half a weld each took 85% of a 3 kg corner's
    -- budget, its welds to the car got the rest: a front end rang on them, almost undamped
    local hookSpring, hookDamp = weldSpring * 0.5, nil
    if spec.balanceHooks and #spec.hookNodes > 0 then
      local perPart = math.max(1, weldCount / math.max(1, #parts))
      hookSpring = weldSpring * math.min(0.5, perPart / #spec.hookNodes)
      hookDamp = 150 * math.min(1, perPart / #spec.hookNodes)
    end
    for _, h in ipairs(spec.hookNodes) do
      h.selfCollision = false
      for _, p in ipairs(parts) do
        if h.pos:distance(p.pos) >= 0.01 then
          addBeam(h, p, hookSpring, hookDamp)
          count = count + 1
        end
      end
    end
    for _, v in ipairs(spec.visualNodes or {}) do
      v.collision, v.selfCollision = false, false
      local near = {}
      for _, list in ipairs({spec.hookNodes, parts}) do
        for _, n in ipairs(list) do
          local d = v.pos:distance(n.pos)
          if d >= 0.01 then near[#near + 1] = {n = n, d = d} end
        end
      end
      table.sort(near, function(a, b) return a.d < b.d end)
      for m = 1, math.min(4, #near) do
        addBeam(v, near[m].n, 200000)
        count = count + 1
      end
    end
  end
  local scaled = commitBeams()
  local structNames = {}
  for o, _ in pairs(structural) do structNames[#structNames + 1] = o end
  table.sort(structNames)
  log('I', logTag, string.format('welded to %s (structure: %s), %d weld beams softened to fit the node masses',
    hasPreferred and "the car's original suspension mounts" or 'the chassis', table.concat(structNames, ', '), scaled))
  return count, loose, attached
end

-- stability check of a swap: the physics step (2 kHz) blows up on a node whose summed beam stiffness
-- is too high for its mass (omega * dt > ~2). Only for nodes the mod made or re-weighted (imported
-- points, virtual frame, hooks, welded body nodes): every one gets just enough mass for omega * dt
-- <= 1.4. Damping is only reported - BeamNG copes with it (its own 0.1 kg shock and tyre nodes
-- carry a lot of it), and counting it once hung 40 kg on every coilover node.
local function stabilizeNodes(vehicle, nodeSet, label)
  local dt = 0.0005
  local K, C = {}, {}
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and b.beamType ~= 5 and (nodeSet[b.id1] or nodeSet[b.id2]) then
      local k = 0
      if type(b.beamSpring) == 'number' and b.beamSpring < 1e10 then k = b.beamSpring end
      if b.beamType == 2 and type(b.beamLimitSpring) == 'number' and b.beamLimitSpring < 1e10 then k = math.max(k, b.beamLimitSpring) end
      local c = 0
      for _, key in ipairs({'beamDamp', 'beamDampRebound', 'beamDampFast', 'beamDampReboundFast', 'beamLimitDamp', 'beamLimitDampRebound'}) do
        if type(b[key]) == 'number' and b[key] < 1e9 then c = math.max(c, b[key]) end
      end
      for _, cid in ipairs({b.id1, b.id2}) do
        if nodeSet[cid] then
          K[cid] = (K[cid] or 0) + k
          C[cid] = (C[cid] or 0) + c
        end
      end
    end
  end
  local defaultMass = tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 25
  local fixed, added, worst = 0, 0, {}
  for cid, _ in pairs(nodeSet) do
    local n = vehicle.nodes[cid]
    if type(n) == 'table' and n.wheelID == nil then
      local m = tonumber(n.nodeWeight) or defaultMass
      local needK = (K[cid] or 0) * dt * dt / 1.96 -- omega * dt <= 1.4  <=>  m >= K * dt^2 / 1.4^2
      local need = needK
      if need > m then
        local newMass = math.min(40, need)
        worst[#worst + 1] = {name = tostring(n.name), m = m, need = need, wdt = math.sqrt((K[cid] or 0) / m) * dt, cdt = (C[cid] or 0) * dt / m}
        n.nodeWeight = newMass
        n.upaStab = (tonumber(n.upaStab) or 0) + newMass - m -- (the weight section shows it per group)
        added = added + newMass - m
        fixed = fixed + 1
        -- (the weight section shows how much of the car's weight this added)
        vehicle.upaStabMass = (tonumber(vehicle.upaStabMass) or 0) + newMass - m
      end
    end
  end
  table.sort(worst, function(a, b) return a.need / a.m > b.need / b.m end)
  local list = {}
  for i = 1, math.min(6, #worst) do
    local w = worst[i]
    list[#list + 1] = string.format('%s %.1f->%.1f kg (w*dt %.2f, c*dt/m %.2f)', w.name, w.m, math.min(40, w.need), w.wdt, w.cdt)
  end
  log(fixed > 0 and 'W' or 'I', logTag, string.format('%s stability: %d nodes made heavier (+%.0f kg)%s', label, fixed, added,
    #list > 0 and (': ' .. table.concat(list, '; ')) or ''))
  -- the riskiest nodes as they are now, for the diagnostics file
  local risk, total = {}, 0
  for cid, _ in pairs(nodeSet) do
    local n = vehicle.nodes[cid]
    if type(n) == 'table' then
      local m = tonumber(n.nodeWeight) or defaultMass
      total = total + m
      risk[#risk + 1] = {name = tostring(n.name), m = m, wdt = math.sqrt((K[cid] or 0) / m) * dt, cdt = (C[cid] or 0) * dt / m, wheel = n.wheelID ~= nil}
    end
  end
  table.sort(risk, function(a, b) return a.wdt > b.wdt end)
  local top = {}
  for i = 1, math.min(8, #risk) do
    local r = risk[i]
    top[#top + 1] = string.format('%s%s %.1f kg w*dt %.2f c*dt/m %.2f', r.name, r.wheel and ' (tyre)' or '', r.m, r.wdt, r.cdt)
  end
  log('I', logTag, string.format('%s: %d nodes, %.0f kg; riskiest now: %s', label, #risk, total, table.concat(top, '; ')))
  return fixed
end

--------------------------------------------------------------------------------
-- a lighter car (section 3, "Norimas svoris"): every point's mass (not the wheels', the tyres act by
-- them) goes down by one factor, but never below what the 2 kHz physics step needs for the beams on
-- it, and never up. So the lightest it can get is limited; the factor is found for the weight asked
-- for. The limit is stricter than stabilizeNodes' (which lightens nothing around the point it makes
-- heavier): here the neighbours get lighter too, and two light points on one stiff beam swing sqrt 2
-- times faster than one alone - omega * dt <= 1.4 per point blew the pigeon up at 1179 kg every
-- time. So omega * dt <= 1.0 and damping * dt / mass <= 1.0; points with torsion bars or on a rail
-- (their stiffness isn't a beam's) keep their mass.
--------------------------------------------------------------------------------
-- nodes, beams: a vehicle's (jbeam stage) or its vehicle data's. Returns per point {m, floor}
-- of the ones that can be lightened, the mass of the rest, and the sum of both now
S.massFloors = function(nodes, beams, defaultMass, vehicle)
  local dt = 0.0005
  local K, C = {}, {}
  -- points a torsion bar or a slide node works on: kept as they are
  local keep = {}
  for _, sec in ipairs({'torsionbars', 'torsionHydros'}) do
    for _, tb in pairs(type(vehicle) == 'table' and type(vehicle[sec]) == 'table' and vehicle[sec] or {}) do
      if type(tb) == 'table' then
        for _, key in ipairs({'id1', 'id2', 'id3', 'id4'}) do
          if type(tb[key]) == 'number' then keep[tb[key]] = true end
        end
      end
    end
  end
  for _, sn in pairs(type(vehicle) == 'table' and type(vehicle.slidenodes) == 'table' and vehicle.slidenodes or {}) do
    if type(sn) == 'table' and type(sn.id) == 'number' then keep[sn.id] = true end
  end
  for _, b in pairs(type(beams) == 'table' and beams or {}) do
    if type(b) == 'table' and b.beamType ~= 5 and type(b.id1) == 'number' and type(b.id2) == 'number' then
      local k = 0
      if type(b.beamSpring) == 'number' and b.beamSpring < 1e10 then k = b.beamSpring end
      if b.beamType == 2 and type(b.beamLimitSpring) == 'number' and b.beamLimitSpring < 1e10 then k = math.max(k, b.beamLimitSpring) end
      local c = 0
      for _, key in ipairs({'beamDamp', 'beamDampRebound', 'beamDampFast', 'beamDampReboundFast', 'beamLimitDamp', 'beamLimitDampRebound'}) do
        if type(b[key]) == 'number' and b[key] < 1e9 then c = math.max(c, b[key]) end
      end
      for _, cid in ipairs({b.id1, b.id2}) do
        K[cid] = (K[cid] or 0) + k
        C[cid] = (C[cid] or 0) + c
      end
    end
  end
  local list, fixed, total = {}, 0, 0
  for cid, n in pairs(type(nodes) == 'table' and nodes or {}) do
    if type(n) == 'table' then
      local m = tonumber(n.nodeWeight) or defaultMass
      total = total + m
      if n.wheelID ~= nil or keep[n.cid or cid] then
        fixed = fixed + m
      else
        -- omega * dt <= 1.0 (K dt^2 / m <= 1), damping * dt / mass <= 1.0
        local floor = math.max((K[cid] or 0) * dt * dt, (C[cid] or 0) * dt, 0.05)
        list[#list + 1] = {cid = cid, m = m, floor = math.min(m, floor)}
      end
    end
  end
  return list, fixed, total
end

-- the factor that gives the weight asked for, and the weights it can reach: {factor, natural, min, result}
S.massPlan = function(list, fixed, total, target)
  local function at(f)
    local s = fixed
    for _, e in ipairs(list) do s = s + math.max(e.m * f, e.floor) end
    return s
  end
  local lo, hi = 0, 1
  local minTotal = at(0)
  if not target or target >= total then return {factor = 1, natural = total, min = minTotal, result = total} end
  if target <= minTotal then return {factor = 0, natural = total, min = minTotal, result = minTotal} end
  for _ = 1, 40 do
    local mid = (lo + hi) / 2
    if at(mid) > target then hi = mid else lo = mid end
  end
  return {factor = lo, natural = total, min = minTotal, result = at(lo)}
end

-- at load (the last step before the settle time): the car made as light as asked
-- (cfg.partAttacher.targetMass, kg); vehicle.upaWeightInfo keeps what it was for the window
S.applyTargetMass = function(vehicle, target)
  local defaultMass = tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 25
  local list, fixed, total = S.massFloors(vehicle.nodes, vehicle.beams, defaultMass, vehicle)
  local plan = S.massPlan(list, fixed, total, tonumber(target))
  if plan.factor < 1 then
    for _, e in ipairs(list) do
      local n = vehicle.nodes[e.cid]
      if n then n.nodeWeight = math.max(e.m * plan.factor, e.floor) end
    end
  end
  vehicle.upaWeightInfo = {natural = plan.natural, min = plan.min, result = plan.result, target = tonumber(target)}
  return string.format('%.0f kg -> %.0f kg (asked %.0f, the lightest it can be %.0f; factor %.2f, wheels kept)',
    plan.natural, plan.result, tonumber(target) or 0, plan.min, plan.factor)
end

-- independent swapped bundle: its own beams (not the tyres) and the car's body around the nodes it
-- hangs on (two rings of beams) never break, so the load of a foreign axle can't tear the car apart.
-- They still bend as before (a crash dents them): undeformable too, they left most of a car with a
-- front and a rear swap rubbery. The settle time protects and restores them like any other beam.
local function reinforceSwap(vehicle, subtreeSet, attached)
  local wheelNode = {}
  for cid, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.wheelID ~= nil then wheelNode[cid] = true end
  end
  local ring = {}
  for cid, _ in pairs(attached) do ring[cid] = 0 end
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and not subtreeSet[b.id1] and not subtreeSet[b.id2] then
      if ring[b.id1] == 0 and not ring[b.id2] then ring[b.id2] = 1 end
      if ring[b.id2] == 0 and not ring[b.id1] then ring[b.id1] = 1 end
    end
  end
  local kept = 0
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and not wheelNode[b.id1] and not wheelNode[b.id2] then
      local inBundle = subtreeSet[b.id1] or subtreeSet[b.id2]
      local nearMount = ring[b.id1] == 0 or ring[b.id2] == 0 or (ring[b.id1] and ring[b.id2])
      if inBundle or nearMount then
        b.beamStrength = math.huge
        kept = kept + 1
      end
    end
  end
  return kept
end

-- weld beams between the nodes isPart() picks and the car body (isBody()), at their current length
local function addWelds(vehicle, isPart, isBody, ex, label)
  local wheelHubs = {}
  for _, w in pairs(vehicle.wheels or {}) do
    if type(w) == 'table' then
      if type(w.node1) == 'number' then wheelHubs[w.node1] = true end
      if type(w.node2) == 'number' then wheelHubs[w.node2] = true end
    end
  end
  local defaultWeight = vehicle.options and vehicle.options.nodeWeight or 25

  local partNodes, partSet, body = {}, {}, {}
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and type(n.cid) == 'number' and n.pos then
      if isPart(n) then
        partNodes[#partNodes + 1] = n
        partSet[n.cid] = true
      elseif isBody(n) and n.wheelID == nil and not wheelHubs[n.cid] and not isLooseNode(n) then
        body[#body + 1] = {n = n, w = type(n.nodeWeight) == 'number' and n.nodeWeight or defaultWeight}
      end
    end
  end
  if #partNodes == 0 or #body == 0 then
    log('W', logTag, tostring(label) .. ': no nodes to weld')
    return 0
  end

  for _, n in ipairs(partNodes) do
    n.selfCollision = false
    if ex.noCollision then
      n.collision = false
      n.staticCollision = true
    end
  end
  if ex.noCollision then
    for _, t in pairs(vehicle.triangles or {}) do
      if type(t) == 'table' and partSet[t.id1] and partSet[t.id2] and partSet[t.id3] then t.triangleType = 'NONCOLLIDABLE' end
    end
  end

  -- candidates: part nodes with body nodes in reach, best (heavy, close) body nodes first
  local maxGap = math.max(0.02, tonumber(ex.maxGap) or 0.3)
  local maxGap2, minD2 = maxGap * maxGap, 0.01 * 0.01
  local bx, by, bz = {}, {}, {}
  for k, b in ipairs(body) do bx[k], by[k], bz[k] = b.n.pos.x, b.n.pos.y, b.n.pos.z end
  local bodyCount = #body
  local cands = {}
  local nearestPair
  for _, pn in ipairs(partNodes) do
    local px, py, pz = pn.pos.x, pn.pos.y, pn.pos.z
    local reach = {}
    local bestD2, bestK = math.huge, nil
    for k = 1, bodyCount do
      local dx, dy, dz = bx[k] - px, by[k] - py, bz[k] - pz
      local d2 = dx * dx + dy * dy + dz * dz
      if d2 >= minD2 then
        if d2 < bestD2 then bestD2, bestK = d2, k end
        if d2 <= maxGap2 then
          local d = math.sqrt(d2)
          reach[#reach + 1] = {n = body[k].n, d = d, score = body[k].w * (1 - 0.5 * d / maxGap)}
        end
      end
    end
    if bestK and (not nearestPair or bestD2 < nearestPair.d * nearestPair.d) then
      nearestPair = {p = pn, b = body[bestK].n, d = math.sqrt(bestD2)}
    end
    if #reach > 0 then
      table.sort(reach, function(x, y) return x.score > y.score end)
      cands[#cands + 1] = {p = pn, reach = reach, score = reach[1].score}
    end
  end

  -- spread the welds over the part (farthest point sampling)
  local wanted = math.max(1, tonumber(ex.welds) or 10)
  local chosen = {}
  while #chosen < wanted do
    local best, bestScore = nil, -math.huge
    for _, c in ipairs(cands) do
      if not c.used then
        local minD = math.huge
        for _, ch in ipairs(chosen) do minD = math.min(minD, c.p.pos:distance(ch.p.pos)) end
        if minD > 0.05 then
          local s = (#chosen == 0) and c.score or (minD * (1 + 0.05 * c.score))
          if s > bestScore then best, bestScore = c, s end
        end
      end
    end
    if not best then break end
    best.used = true
    chosen[#chosen + 1] = best
  end
  if #chosen == 0 and nearestPair then
    log('W', logTag, string.format('%s is %.2f m from the body, welding to the nearest node only', tostring(label), nearestPair.d))
    chosen[1] = {p = nearestPair.p, reach = {{n = nearestPair.b, d = nearestPair.d}}}
  end

  local strength = tonumber(ex.strength) or 40000
  if strength < 0 then strength = math.huge end
  local deform = strength == math.huge and math.huge or strength * 0.5 -- bends from half, as above
  vehicle.beams = vehicle.beams or {}
  local count = 0
  for _, c in ipairs(chosen) do
    for k = 1, math.min(3, #c.reach) do
      local bcid = vehicle.maxIDs.beams or 0
      vehicle.maxIDs.beams = bcid + 1
      vehicle.beams[bcid] = {
        cid = bcid, id1 = c.p.cid, id2 = c.reach[k].n.cid, beamType = 0,
        beamSpring = 4000000, beamDamp = 250, beamDeform = deform, beamStrength = strength,
        partOrigin = c.p.partOrigin,
      }
      count = count + 1
    end
  end
  return count
end

-- which points of an added part the virtual mount's cage holds. Light ones (under S.cageLightMass:
-- a wing's skin, its side plates) ride on the part's own beams, as on their own car: the cage's 8
-- beams on each of them took the 2 kHz step past what such a point can take (the scintilla's frame
-- mounted wing, 0.2 kg points, blew the car up at once; a supercharger's 0.3 kg pulley points did
-- before). Only those the part's own beams tie to a held point: a light part hanging on nothing
-- else stays held whole. Returns the held points and how many ride. They don't push the car's body
-- (as the held ones don't). massScale: the part was made that much lighter (S.lightenAdded): the
-- points are judged by their own weight on the donor - a wing whose 0.5 kg points all went under
-- 0.35 kg was held whole again, 8 cage beams on every light point, and blew the car up.
S.cageLightMass = 0.35
S.cageNodes = function(vehicle, list, defaultMass, massScale)
  local inPart, heavy = {}, {}
  local limit = S.cageLightMass * (tonumber(massScale) or 1)
  for _, n in ipairs(list) do
    inPart[n.cid] = true
    if (tonumber(n.nodeWeight) or defaultMass) >= limit then heavy[n.cid] = true end
  end
  if next(heavy) == nil then return list, 0 end
  -- the part's own beams between its points: not broken (5) or push-only (7) ones, nor damping-only
  local adj = {}
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and inPart[b.id1] and inPart[b.id2] and b.id1 ~= b.id2 and b.beamType ~= 5 and b.beamType ~= 7
      and (tonumber(b.beamSpring) or 1) > 0 then
      adj[b.id1] = adj[b.id1] or {}
      adj[b.id2] = adj[b.id2] or {}
      table.insert(adj[b.id1], b.id2)
      table.insert(adj[b.id2], b.id1)
    end
  end
  local reached, queue, qi = {}, {}, 1
  for cid in pairs(heavy) do
    reached[cid] = true
    queue[#queue + 1] = cid
  end
  while qi <= #queue do
    local cid = queue[qi]
    qi = qi + 1
    for _, o in ipairs(adj[cid] or {}) do
      if not reached[o] then
        reached[o] = true
        queue[#queue + 1] = o
      end
    end
  end
  local hold, ride = {}, {}
  for _, n in ipairs(list) do
    if heavy[n.cid] or not reached[n.cid] then
      hold[#hold + 1] = n
    else
      ride[#ride + 1] = n
    end
  end
  -- held points on one line hold nothing about that line: the part turned over about it (the
  -- sunburst2's right hillclimb side skirt: its 0.3 kg points rode on the 4 points of its car
  -- brought along for its model, all in a row under the sill - the left one, 0.8 kg points, held
  -- fine). Then its light points are held too (third result; S.mountExtra sizes their masses)
  if #ride > 0 and S.onOneLine(hold) then
    for _, n in ipairs(ride) do hold[#hold + 1] = n end
    return hold, 0, ride
  end
  for _, n in ipairs(ride) do n.selfCollision = false end
  return hold, #ride
end

-- points (with .pos) on one line: none of them more than 2 cm (or 2% of their span) off the line
-- through the two farthest apart (found from the first point: far enough for this check)
S.onOneLine = function(points)
  if #points < 3 then return true end
  local function farthest(from)
    local best, bd = nil, -1
    for _, n in ipairs(points) do
      local d = n.pos:distance(from)
      if d > bd then best, bd = n.pos, d end
    end
    return best, bd
  end
  local b = farthest(points[1].pos)
  local a, span = farthest(b)
  if span < 1e-3 then return true end
  local dir = (b - a) / span
  local off = 0
  for _, n in ipairs(points) do off = math.max(off, (n.pos - a):cross(dir):length()) end
  return off < math.max(0.02, 0.02 * span)
end

-- the points an added part's hidden downforce triangles hang on (S.addAeroAnchors): each welded to
-- its 4 nearest structure nodes of the car (or of another added part) within 1.2 m, not to the part:
-- the downforce goes into the car where it went on the donor. One out of reach of everything (a
-- front balance triangle beyond a short car's nose) keeps up softly and gives no downforce.
S.weldAeroAnchors = function(vehicle, i, ex, isPart, isBody)
  local set, list = {}, {}
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and type(n.cid) == 'number' and n.upaAeroAnchor and isPart(n) then
      set[n.cid] = true
      list[#list + 1] = n
    end
  end
  if #list == 0 then return nil end
  local function isAnchor(n) return set[n.cid] == true end
  local count = weldEachToNearest(vehicle, isAnchor, isBody, {strength = ex.strength}, 4, 1.2, nil, nil)
  -- held: welded to the car, or tied to one that is (weldEachToNearest ties neighbours together)
  local toCar, links = {}, {}
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and (set[b.id1] or set[b.id2]) then
      if set[b.id1] and set[b.id2] then
        links[b.id1] = links[b.id1] or {}
        links[b.id2] = links[b.id2] or {}
        table.insert(links[b.id1], b.id2)
        table.insert(links[b.id2], b.id1)
      else
        toCar[set[b.id1] and b.id1 or b.id2] = true
      end
    end
  end
  local held, queue = {}, {}
  for cid in pairs(toCar) do
    held[cid] = true
    queue[#queue + 1] = cid
  end
  local q = 1
  while queue[q] do
    for _, o in ipairs(links[queue[q]] or {}) do
      if not held[o] then
        held[o] = true
        queue[#queue + 1] = o
      end
    end
    q = q + 1
  end
  local looseSet, looseNames, visual = {}, {}, {}
  for _, n in ipairs(list) do
    if not held[n.cid] then
      looseSet[n.cid] = true
      looseNames[#looseNames + 1] = tostring(n.name)
      visual[n.name] = true
    end
  end
  local dead = 0
  if #looseNames > 0 then
    -- their triangles give nothing (a triangle on a point that hangs on nothing would only flap)
    for _, t in pairs(vehicle.triangles or {}) do
      if type(t) == 'table' and (looseSet[t.id1] or looseSet[t.id2] or looseSet[t.id3]) then
        t.liftCoef, t.dragCoef = 0, 0
        t.triangleType = 'NONCOLLIDABLE'
        dead = dead + 1
      end
    end
    pcall(weldEachToNearest, vehicle, function(n) return looseSet[n.cid] == true end, isBody, {strength = -1}, 3, 10.0, nil, visual)
    table.sort(looseNames)
  end
  stabilizeNodes(vehicle, set, 'extra part ' .. i .. ' downforce points')
  return string.format('extra part %d (%s): %d downforce points welded to the car (%d welds)%s', i, tostring(ex.part), #list - #looseNames, count,
    #looseNames > 0 and string.format('; %d out of reach of the car (%s) - their %d triangles give no downforce', #looseNames, table.concat(looseNames, ' '), dead) or '')
end

-- an added part with physics on a virtual mount: 8 light frame points around it hold the nodes of
-- the part (a rigid cage; S.cageNodes), and only those points are welded to the car's structure (chassis / frame
-- / body nodes, spread, stiffness sized to the node masses). The part keeps its weight, its own
-- beams and its collisions; no node of the car carries a node of the part directly. hooks: only
-- these nodes are held by the cage (a hitch's mount points), the rest moves on the part's own beams.
S.mountExtra = function(vehicle, i, ex, isPart, isBody, hooks)
  local defaultMass = tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 25
  -- 40% lighter, its beams as much softer (S.lightenAdded) - before its mount is sized to its mass
  local partSet = {}
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and type(n.cid) == 'number' and isPart(n) then partSet[n.cid] = true end
  end
  local okL, resL = pcall(S.lightenAdded, vehicle, partSet, 'extra part ' .. i)
  log(okL and 'I' or 'E', logTag, okL and tostring(resL) or ('extra part ' .. i .. ': lightening failed: ' .. tostring(resL)))
  local list, mass = {}, 0
  local lo, hi = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  for _, n in pairs(vehicle.nodes) do
    -- not the 0.3 kg points brought along for its props (S.addPropAnchors): the cage's 8 stiff beams
    -- on each of them blew the car up (a supercharger's pulley points); they follow on their own beams.
    -- Nor the points of its hidden downforce triangles: welded to the car itself (S.weldAeroAnchors)
    if type(n) == 'table' and n.pos and isPart(n) and not n.upaPropAnchor and not n.upaAeroAnchor then
      list[#list + 1] = n
      mass = mass + (tonumber(n.nodeWeight) or defaultMass)
      lo:set(math.min(lo.x, n.pos.x), math.min(lo.y, n.pos.y), math.min(lo.z, n.pos.z))
      hi:set(math.max(hi.x, n.pos.x), math.max(hi.y, n.pos.y), math.max(hi.z, n.pos.z))
    end
  end
  if #list == 0 then return 0, 0, 0 end
  -- a second engine sits in the engine bay among the car's own engine, radiator and body: the car's
  -- points inside its block (deeper than S.unblockOverlaps' 4 cm) were shoved out at once - the car
  -- "exploded" on attaching. It never collides (it is inside the car anyway)
  if ex.noCollision or ex.engine2 then
    local set = {}
    for _, n in ipairs(list) do
      n.collision, n.staticCollision = false, true
      set[n.cid] = true
    end
    for _, t in pairs(vehicle.triangles or {}) do
      if type(t) == 'table' and set[t.id1] and set[t.id2] and set[t.id3] then t.triangleType = 'NONCOLLIDABLE' end
    end
  end
  -- the box around the part, 5 cm out, at least 16 cm thick (a flat part would give coinciding corners)
  local c = (lo + hi) * 0.5
  local h = (hi - lo) * 0.5
  h = vec3(math.max(0.08, h.x + 0.05), math.max(0.08, h.y + 0.05), math.max(0.08, h.z + 0.05))
  local nextCid = 0
  while vehicle.nodes[nextCid] ~= nil do nextCid = nextCid + 1 end
  local frameSet, k = {}, 0
  local cornerMass = math.min(3, math.max(0.5, mass * 0.04))
  for _, sx in ipairs({-1, 1}) do
    for _, sy in ipairs({-1, 1}) do
      for _, sz in ipairs({-1, 1}) do
        k = k + 1
        vehicle.nodes[nextCid] = {cid = nextCid, name = 'upa' .. i .. '_upavf' .. k, pos = c + vec3(sx * h.x, sy * h.y, sz * h.z),
          nodeWeight = cornerMass, collision = false, selfCollision = false, staticCollision = false, partOrigin = list[1].partOrigin}
        frameSet[nextCid] = true
        nextCid = nextCid + 1
      end
    end
  end
  vehicle.maxIDs.nodes = math.max(tonumber(vehicle.maxIDs.nodes) or 0, nextCid)
  local function isFrame(n) return frameSet[n.cid] == true end
  local perCorner = math.max(2, math.min(8, math.floor((tonumber(ex.welds) or 10) / 3 + 0.5)))
  local reach = math.max(1.0, (tonumber(ex.maxGap) or 0.3) * 3)
  local hold = hooks
  local lightHeld
  if not hold then
    local riding
    hold, riding, lightHeld = S.cageNodes(vehicle, list, defaultMass, okL and (S.curAddedFactor or S.addedMassFactor) or 1)
    if riding > 0 then
      log('I', logTag, string.format('extra part %d: %d light points (under %.2f kg) ride on the part\'s own beams, %d held by the mount',
        i, riding, S.cageLightMass * (okL and (S.curAddedFactor or S.addedMassFactor) or 1), #hold))
    end
    if lightHeld then
      log('I', logTag, string.format('extra part %d: its %d heavier points lie on one line - its %d light points are held by the mount too (it would turn about that line)',
        i, #hold - #lightHeld, #lightHeld))
    end
  end
  local count, loose = weldEachToNearest(vehicle, isFrame, isBody,
    {strength = ex.strength, rigidFrame = true, hookNodes = hold, spread = true, balanceHooks = true}, perCorner, reach, nil, nil)
  stabilizeNodes(vehicle, frameSet, 'extra part ' .. i .. ' mount')
  -- the light points the mount holds: as much mass as their beams need at the 2 kHz step
  if lightHeld then
    local set = {}
    for _, n in ipairs(lightHeld) do set[n.cid] = true end
    stabilizeNodes(vehicle, set, 'extra part ' .. i .. ' light points')
  end
  return count, loose or 0, mass
end

-- a collision triangle of the part that sits in the car's body at spawn (the part placed a little
-- into the bumper) would shove those body nodes out at once: it stops colliding with the car
S.unblockOverlaps = function(vehicle, isPart)
  local function closest(p, a, b, c)
    local ab, ac, ap = b - a, c - a, p - a
    local d1, d2 = ab:dot(ap), ac:dot(ap)
    if d1 <= 0 and d2 <= 0 then return a end
    local bp = p - b
    local d3, d4 = ab:dot(bp), ac:dot(bp)
    if d3 >= 0 and d4 <= d3 then return b end
    local vc = d1 * d4 - d3 * d2
    if vc <= 0 and d1 >= 0 and d3 <= 0 then return a + ab * (d1 / (d1 - d3)) end
    local cp = p - c
    local d5, d6 = ab:dot(cp), ac:dot(cp)
    if d6 >= 0 and d5 <= d6 then return c end
    local vb = d5 * d2 - d1 * d6
    if vb <= 0 and d2 >= 0 and d6 <= 0 then return a + ac * (d2 / (d2 - d6)) end
    local va = d3 * d6 - d5 * d4
    if va <= 0 and d4 - d3 >= 0 and d5 - d6 >= 0 then return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6))) end
    local denom = 1 / (va + vb + vc)
    return a + ab * (vb * denom) + ac * (vc * denom)
  end
  local carNodes = {}
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.pos and n.selfCollision == true and not isPart(n) then carNodes[#carNodes + 1] = n.pos end
  end
  local gap, fixed = 0.04, 0
  for _, t in pairs(vehicle.triangles or {}) do
    local na, nb, nc = vehicle.nodes[t.id1], vehicle.nodes[t.id2], vehicle.nodes[t.id3]
    if type(t) == 'table' and t.triangleType ~= 'NONCOLLIDABLE' and na and nb and nc and isPart(na) and isPart(nb) and isPart(nc) then
      local a, b, c = na.pos, nb.pos, nc.pos
      local x0, x1 = math.min(a.x, b.x, c.x) - gap, math.max(a.x, b.x, c.x) + gap
      local y0, y1 = math.min(a.y, b.y, c.y) - gap, math.max(a.y, b.y, c.y) + gap
      local z0, z1 = math.min(a.z, b.z, c.z) - gap, math.max(a.z, b.z, c.z) + gap
      for _, p in ipairs(carNodes) do
        if p.x >= x0 and p.x <= x1 and p.y >= y0 and p.y <= y1 and p.z >= z0 and p.z <= z1 and closest(p, a, b, c):distance(p) < gap then
          t.triangleType = 'NONCOLLIDABLE'
          fixed = fixed + 1
          break
        end
      end
    end
  end
  -- ...and the other way: a point of the part at a collision triangle of the car (a front end's
  -- panels in the car's inner fenders, radiator support, frame ends) was pushed by it every step
  -- while its mount pulled it back - the whole front end shook. Such a point stops colliding with
  -- its own car (ground, walls and other vehicles still hit it). Only the car's triangles in the
  -- part's box are looked at
  local partNodes = {}
  local lo, hi = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.pos and isPart(n) and n.selfCollision ~= false then
      partNodes[#partNodes + 1] = n
      lo:set(math.min(lo.x, n.pos.x), math.min(lo.y, n.pos.y), math.min(lo.z, n.pos.z))
      hi:set(math.max(hi.x, n.pos.x), math.max(hi.y, n.pos.y), math.max(hi.z, n.pos.z))
    end
  end
  local gap2, freed = 0.05, 0
  if #partNodes > 0 then
    for _, t in pairs(vehicle.triangles or {}) do
      local na, nb, nc = vehicle.nodes[t.id1], vehicle.nodes[t.id2], vehicle.nodes[t.id3]
      if type(t) == 'table' and t.triangleType ~= 'NONCOLLIDABLE' and na and nb and nc and na.pos and nb.pos and nc.pos
        and not isPart(na) and not isPart(nb) and not isPart(nc) then
        local a, b, c = na.pos, nb.pos, nc.pos
        local x0, x1 = math.min(a.x, b.x, c.x) - gap2, math.max(a.x, b.x, c.x) + gap2
        local y0, y1 = math.min(a.y, b.y, c.y) - gap2, math.max(a.y, b.y, c.y) + gap2
        local z0, z1 = math.min(a.z, b.z, c.z) - gap2, math.max(a.z, b.z, c.z) + gap2
        if x1 >= lo.x and x0 <= hi.x and y1 >= lo.y and y0 <= hi.y and z1 >= lo.z and z0 <= hi.z then
          for _, n in ipairs(partNodes) do
            local p = n.pos
            if n.selfCollision ~= false and p.x >= x0 and p.x <= x1 and p.y >= y0 and p.y <= y1 and p.z >= z0 and p.z <= z1
              and closest(p, a, b, c):distance(p) < gap2 then
              n.selfCollision = false
              freed = freed + 1
            end
          end
        end
      end
    end
  end
  return fixed, freed
end

--------------------------------------------------------------------------------
-- logic suspension: the car keeps its own suspension geometry and physics; springs, dampers, sway
-- bars and ride height get the donor's character and / or the slider values
--------------------------------------------------------------------------------

local BEAM_BOUNDED_TYPE = 2

-- s = {part = car suspension part, springMul, dampMul, swayMul, lift (m), donor = {spring, damp, sway}}
local function tuneSuspensionAxle(vehicle, s)
  if type(s) ~= 'table' or type(s.part) ~= 'string' then return 'no suspension part' end
  local slotPath
  for _, n in pairs(vehicle.nodes or {}) do
    if type(n) == 'table' and n.partOrigin == s.part and type(n.partPath) == 'string' and n.partPath:sub(-#s.part) == s.part then
      slotPath = n.partPath:sub(1, #n.partPath - #s.part)
      break
    end
  end
  if not slotPath then return 'suspension part ' .. s.part .. ' not found' end
  local inSub = {}
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and type(n.cid) == 'number' and type(n.partPath) == 'string' and n.partPath:sub(1, #slotPath) == slotPath then
      inSub[n.cid] = true
    end
  end

  -- springs: bounded beams with a spring rate; dampers: bounded beams with damping only
  local springs, dampers, bounded = {}, {}, {}
  local springSum, dampSum = 0, 0
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and b.beamType == BEAM_BOUNDED_TYPE and (inSub[b.id1] or inSub[b.id2]) then
      bounded[#bounded + 1] = b
      local k, c = tonumber(b.beamSpring) or 0, tonumber(b.beamDamp) or 0
      if k > 0 and k < 1000000 then
        springs[#springs + 1] = b
        springSum = springSum + k
      elseif k == 0 and c > 0 then
        dampers[#dampers + 1] = b
        dampSum = dampSum + c
      end
    end
  end
  local bars, barSum = {}, 0
  for _, t in pairs(vehicle.torsionbars or {}) do
    if type(t) == 'table' and type(t.spring) == 'number' and (inSub[t.id1] or inSub[t.id2] or inSub[t.id3] or inSub[t.id4]) then
      bars[#bars + 1] = t
      barSum = barSum + t.spring
    end
  end

  -- donor character: scale the car's rates to the donor's average, then the sliders on top
  local donor = type(s.donor) == 'table' and s.donor or {}
  local springScale = tonumber(s.springMul) or 1
  if tonumber(donor.spring) and #springs > 0 and springSum > 0 then springScale = springScale * donor.spring / (springSum / #springs) end
  local dampScale = tonumber(s.dampMul) or 1
  if tonumber(donor.damp) and #dampers > 0 and dampSum > 0 then dampScale = dampScale * donor.damp / (dampSum / #dampers) end
  local swayScale = tonumber(s.swayMul) or 1
  if tonumber(donor.sway) and #bars > 0 and barSum > 0 then swayScale = swayScale * donor.sway / (barSum / #bars) end
  -- a truck's rates on a car's light suspension nodes: x8 damping / x13 sway bar made the 2 kHz
  -- physics step blow up, so the scales stay within x6
  springScale = math.min(6, math.max(0.05, springScale))
  dampScale = math.min(6, math.max(0.05, dampScale))
  swayScale = math.min(6, math.max(0, swayScale))

  for _, b in ipairs(springs) do b.beamSpring = b.beamSpring * springScale end
  -- and no damper gets more than its lighter end node can take (damping * step / mass <= 0.25)
  local defaultMass = tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 5
  local capped = 0
  for _, b in ipairs(dampers) do
    local n1, n2 = vehicle.nodes[b.id1], vehicle.nodes[b.id2]
    local m = math.min(tonumber(n1 and n1.nodeWeight) or defaultMass, tonumber(n2 and n2.nodeWeight) or defaultMass)
    local cap = 0.25 * math.max(0.5, m) / 0.0005
    for _, key in ipairs({'beamDamp', 'beamDampRebound', 'beamDampFast', 'beamDampReboundFast'}) do
      if type(b[key]) == 'number' then
        local scaled = b[key] * dampScale
        if scaled > cap and scaled > b[key] then
          scaled = math.max(b[key], cap) -- never below the car's own value
          capped = capped + 1
        end
        b[key] = scaled
      end
    end
  end
  if capped > 0 then log('I', logTag, string.format('logic suspension: %d damper values capped to fit the node masses', capped)) end
  for _, t in ipairs(bars) do
    t.spring = t.spring * swayScale
    if type(t.damp) == 'number' then t.damp = t.damp * math.min(swayScale, 1) end
  end

  -- ride height: longer / shorter springs (precompressionRange is metres added to the rest length);
  -- when lifting, the droop limits of the bounded beams get the same extra travel
  local lift = tonumber(s.lift) or 0
  if lift ~= 0 then
    for _, b in ipairs(springs) do
      local n1, n2 = vehicle.nodes[b.id1], vehicle.nodes[b.id2]
      if n1 and n2 and n1.pos and n2.pos then
        local L = n1.pos:distance(n2.pos)
        local range = type(b.precompressionRange) == 'number' and b.precompressionRange or ((tonumber(b.beamPrecompression) or 1) - 1) * L
        b.precompressionRange = range + lift
      end
    end
    -- the shocks' travel limits (absolute range or a ratio of the length) would stop the lift / drop
    for _, b in ipairs(bounded) do
      local n1, n2 = vehicle.nodes[b.id1], vehicle.nodes[b.id2]
      local L = (n1 and n2 and n1.pos and n2.pos) and math.max(0.05, n1.pos:distance(n2.pos)) or 0.5
      if lift > 0 then
        if type(b.longBoundRange) == 'number' then
          b.longBoundRange = b.longBoundRange + lift
        elseif type(b.beamLongBound) == 'number' then
          b.beamLongBound = b.beamLongBound + lift / L
        end
      else
        if type(b.shortBoundRange) == 'number' then
          b.shortBoundRange = b.shortBoundRange - lift
        elseif type(b.beamShortBound) == 'number' then
          b.beamShortBound = math.min(0.95, b.beamShortBound - lift / L)
        end
      end
    end
  end
  return string.format('%d springs x%.2f, %d dampers x%.2f, %d sway bars x%.2f, lift %+.0f mm',
    #springs, springScale, #dampers, dampScale, #bars, swayScale, lift * 1000)
end

--------------------------------------------------------------------------------
-- universal drivetrain: rebuild everything after the gearbox (driveshaft, diffs, halfshafts)
--------------------------------------------------------------------------------

local diffPresets = {
  open = {diffType = 'open'},
  lsd = {diffType = 'lsd', lsdPreload = 50, lsdLockCoef = 0.2, lsdRevLockCoef = 0.1},
  viscous = {diffType = 'viscous', viscousCoef = 3, viscousTorque = 2000, viscousExponent = 1.5},
  locked = {diffType = 'locked', lockTorque = 10000},
}

local function buildUniversalDrivetrain(vehicle, spec)
  local pt = vehicle.powertrain
  if type(pt) ~= 'table' then return 'no powertrain section' end

  local byName, keyOf, children = {}, {}, {}
  for k, d in pairs(pt) do
    if type(d) == 'table' and type(d.name) == 'string' then
      byName[d.name] = d
      keyOf[d.name] = k
    end
  end
  for _, d in pairs(byName) do
    if type(d.inputName) == 'string' then
      children[d.inputName] = children[d.inputName] or {}
      table.insert(children[d.inputName], d)
    end
  end

  -- the gearbox the engine drives (through clutch / torque converter)
  local function reachesEngine(d)
    for _ = 1, 20 do
      if not d then return false end
      if d.name == 'mainEngine' then return true end
      d = byName[d.inputName]
    end
    return false
  end
  local gearbox
  for _, d in pairs(byName) do
    if type(d.type) == 'string' and d.type:find('Gearbox$') and reachesEngine(d) then
      gearbox = d
      break
    end
  end
  if not gearbox then return 'no gearbox driven by mainEngine' end
  local attach = gearbox
  local kids = children[gearbox.name] or {}
  if #kids == 1 and kids[1].type == 'rangeBox' then attach = kids[1] end

  -- everything below the gearbox goes, and so does anything hanging on a missing device
  local removed = {}
  local function markDesc(name)
    for _, c in ipairs(children[name] or {}) do
      if not removed[c.name] then
        removed[c.name] = true
        markDesc(c.name)
      end
    end
  end
  markDesc(attach.name)
  for name, d in pairs(byName) do
    if not removed[name] and type(d.inputName) == 'string' and d.inputName ~= 'dummy' and not byName[d.inputName] then
      removed[name] = true
      markDesc(name)
    end
  end

  -- devices that turn a wheel get re-used (suspension "spindle" shafts etc.)
  local wheelDev, keptWheel = {}, {}
  for name, d in pairs(byName) do
    if type(d.connectedWheel) == 'string' then
      if removed[name] then wheelDev[d.connectedWheel] = d else keptWheel[d.connectedWheel] = true end
    end
  end

  -- wheels grouped into axles by their position (jbeam: -Y is the front, +X is the left)
  local wheels = {}
  for _, w in pairs(vehicle.wheels or {}) do
    if type(w) == 'table' and type(w.name) == 'string' and type(w.node1) == 'number' and vehicle.nodes[w.node1] then
      local p1 = vehicle.nodes[w.node1].pos
      local n2 = type(w.node2) == 'number' and vehicle.nodes[w.node2]
      local p2 = n2 and n2.pos or p1
      wheels[#wheels + 1] = {name = w.name, x = (p1.x + p2.x) * 0.5, y = (p1.y + p2.y) * 0.5}
    end
  end
  if #wheels == 0 then return 'no wheels' end
  table.sort(wheels, function(a, b) return a.y < b.y end)
  local axles = {}
  for _, w in ipairs(wheels) do
    local last = axles[#axles]
    if last and math.abs(w.y - last.y) < 0.3 then
      table.insert(last.wheels, w)
    else
      axles[#axles + 1] = {y = w.y, wheels = {w}}
    end
  end
  -- the front axle, and an added second front axle (its wheels are named upssusp_F2_...) with every
  -- axle ahead of it - set in front of the car's own front axle, the car's own is front too
  local frontCount = 1
  for i, ax in ipairs(axles) do
    for _, w in ipairs(ax.wheels) do
      if w.name:find('^upssusp_F2_') then frontCount = math.max(frontCount, i == 1 and 2 or i) end
    end
  end
  frontCount = math.min(frontCount, math.max(1, #axles - 1))
  local frontAxles, rearAxles = {}, {}
  for i = 1, #axles do
    if i <= frontCount then frontAxles[#frontAxles + 1] = axles[i] else rearAxles[#rearAxles + 1] = axles[i] end
  end
  if #rearAxles == 0 then rearAxles = frontAxles end

  local layout = spec.layout or 'RWD'
  local finalDrive = tonumber(spec.finalDrive) or 3.7
  local axleDiff = diffPresets[spec.diffType] or diffPresets.open
  local centerDiff = diffPresets[spec.centerType] or diffPresets.viscous

  local added, usedNames = {}, {}
  for name, _ in pairs(byName) do
    if not removed[name] then usedNames[name] = true end
  end
  local function uniqueName(base)
    local name, i = base, 2
    while usedNames[name] do
      name = base .. '_' .. i
      i = i + 1
    end
    usedNames[name] = true
    return name
  end
  local function addDevice(d) added[#added + 1] = d end
  local function addDiff(base, uiName, inputName, inputIndex, preset, ratio, extra)
    local d = {type = 'differential', name = uniqueName(base), inputName = inputName, inputIndex = inputIndex,
      gearRatio = ratio, uiName = uiName, defaultVirtualInertia = 0.25, friction = 0.5}
    for k, v in pairs(preset) do d[k] = v end
    for k, v in pairs(extra or {}) do d[k] = v end
    -- a locker: the picked type plus "locked", switched while driving (the game's "toggle
    -- differential mode" key, its powertrain UI buttons, or section 4); locked = both sides turn alike
    if d.locker then
      local kind = type(d.diffType) == 'string' and d.diffType or 'open'
      d.diffType = kind == 'locked' and {'locked', 'open'} or {kind, 'locked'}
      d.lockTorque = math.max(tonumber(d.lockTorque) or 0, 10000)
      d.uiSimpleModeControl = true
      d.locker = nil
    end
    addDevice(d)
    return d.name
  end
  local function attachWheel(w, parentName, idx)
    if keptWheel[w.name] then return end -- already driven by something else (e.g. a hybrid motor)
    local dev = wheelDev[w.name]
    if dev then
      dev.inputName, dev.inputIndex = parentName, idx
      removed[dev.name] = nil
      usedNames[dev.name] = true
    else
      addDevice({type = 'shaft', name = uniqueName('wheelaxle' .. w.name), inputName = parentName, inputIndex = idx,
        connectedWheel = w.name, uiName = 'Axle ' .. w.name, friction = 1, dynamicFriction = 0.002})
    end
  end
  -- several wheels on one side (dually): locked splitter
  local function buildSide(list, parentName, idx)
    if #list == 0 then return end
    if #list == 1 then return attachWheel(list[1], parentName, idx) end
    local name = addDiff('dually', 'Dually', parentName, idx, diffPresets.locked, 1)
    local half = math.ceil(#list / 2)
    local a, b = {}, {}
    for i, w in ipairs(list) do if i <= half then a[#a + 1] = w else b[#b + 1] = w end end
    buildSide(a, name, 1)
    buildSide(b, name, 2)
  end
  local function buildAxle(axle, parentName, idx, label)
    local lockable = (label == 'F' and spec.lockerF) or (label == 'R' and spec.lockerR)
    local name = addDiff('differential_' .. label, (label == 'F' and 'Front' or 'Rear') .. ' Differential', parentName, idx, axleDiff, finalDrive,
      lockable and {locker = true} or nil)
    local left, right = {}, {}
    for _, w in ipairs(axle.wheels) do
      if w.x > 0 then left[#left + 1] = w else right[#right + 1] = w end
    end
    if #left == 0 or #right == 0 then
      left, right = {}, {}
      for i, w in ipairs(axle.wheels) do if i <= #axle.wheels / 2 then left[#left + 1] = w else right[#right + 1] = w end end
    end
    buildSide(left, name, 1)
    buildSide(right, name, 2)
  end
  local function buildAxles(list, parentName, idx, label)
    if #list == 1 then return buildAxle(list[1], parentName, idx, label) end
    local lockable = (label == 'F' and spec.lockerF) or (label == 'R' and spec.lockerR)
    local name = addDiff('tandem_' .. label, 'Inter-axle Differential', parentName, idx, diffPresets.viscous, 1, lockable and {locker = true} or nil)
    local half = math.ceil(#list / 2)
    local a, b = {}, {}
    for i, ax in ipairs(list) do if i <= half then a[#a + 1] = ax else b[#b + 1] = ax end end
    buildAxles(a, name, 1, label)
    buildAxles(b, name, 2, label)
  end

  -- low range: a range box between the gearbox and the driveshaft, high / low switched while driving
  local driveInput = attach.name
  if spec.lowRange then
    local rangeBox = uniqueName('upa_rangebox')
    addDevice({type = 'rangeBox', name = rangeBox, inputName = attach.name, inputIndex = 1, uiName = 'Range Box',
      gearRatios = {1, math.max(1.2, tonumber(spec.lowRatio) or 2.72)}, friction = 0.3, dynamicFriction = 0.0005, uiSimpleModeControl = true})
    driveInput = rangeBox
  end
  local shaftName = uniqueName('driveshaft')
  addDevice({type = 'shaft', name = shaftName, inputName = driveInput, inputIndex = 1, uiName = 'Driveshaft', friction = 0.3, dynamicFriction = 0.0005})
  if layout == 'AWD' and frontAxles[1] ~= rearAxles[1] and spec.partTime then
    -- part-time 4WD: a transfer case that is 2WD (rear) or locked 4WD (50 / 50), switched while driving
    local transferCase = uniqueName('upa_transfercase')
    addDevice({type = 'splitShaft', name = transferCase, inputName = shaftName, inputIndex = 1, uiName = '4WD',
      splitType = 'locked', canDisconnect = true, isDisconnected = true, primaryOutputID = 2, lockTorque = 10000, friction = 0.5})
    buildAxles(frontAxles, transferCase, 1, 'F')
    buildAxles(rearAxles, transferCase, 2, 'R')
  elseif layout == 'AWD' and frontAxles[1] ~= rearAxles[1] then
    local split = math.min(0.95, math.max(0.05, tonumber(spec.frontSplit) or 0.4))
    local center = addDiff('upa_center_diff', 'Center Differential', shaftName, 1, centerDiff, 1, {diffTorqueSplit = split, locker = spec.lockerC or nil})
    buildAxles(frontAxles, center, 1, 'F')
    buildAxles(rearAxles, center, 2, 'R')
  elseif layout == 'FWD' then
    buildAxles(frontAxles, shaftName, 1, 'F')
  else
    buildAxles(rearAxles, shaftName, 1, 'R')
  end

  -- apply: drop the old devices, add ours
  local maxKey = -1
  for k, _ in pairs(pt) do if type(k) == 'number' and k > maxKey then maxKey = k end end
  local removedCount = 0
  for name, _ in pairs(removed) do
    pt[keyOf[name]] = nil
    removedCount = removedCount + 1
  end
  for _, d in ipairs(added) do
    maxKey = maxKey + 1
    pt[maxKey] = d
    -- powertrain merges vehicle[deviceName] into the device: drop leftovers of the old device of that name
    if byName[d.name] and type(vehicle[d.name]) == 'table' then vehicle[d.name] = nil end
  end

  -- controllers that point at a device that no longer exists would break vehicle init
  if type(vehicle.controller) == 'table' then
    local gone = {}
    for name, _ in pairs(removed) do if not usedNames[name] then gone[name] = true end end
    local function refsGone(t, depth)
      if depth > 4 or type(t) ~= 'table' then return false end
      for _, v in pairs(t) do
        if type(v) == 'string' and gone[v] then return true end
        if type(v) == 'table' and refsGone(v, depth + 1) then return true end
      end
      return false
    end
    for k, c in pairs(vehicle.controller) do
      if type(c) == 'table' and (refsGone(c, 0) or (type(c.name) == 'string' and refsGone(vehicle[c.name], 0))) then
        log('I', logTag, 'universal drivetrain: dropping controller ' .. tostring(c.name or c.fileName))
        vehicle.controller[k] = nil
      end
    end
  end

  return string.format('%s from %s: removed %d devices, added %d, %d axles', layout, attach.name, removedCount, #added, #axles)
end

--------------------------------------------------------------------------------
-- target vehicle setup (for the ghost preview)
--------------------------------------------------------------------------------

local function setupTarget(e, target)
  e.targetId = target:getID()
  local vd = getVData(e.targetId)
  local n = target:getNodeCount()

  local a, b, c
  local ref = vd and vd.refNodes and vd.refNodes[0]
  if ref then
    a, b, c = ref.ref, ref.back, ref.up
    if not validAnchors(target, a, b, c, n) then c = ref.left end
  end
  local body = {}
  for cid = 0, n - 1 do
    if not isWheelNode(vd, cid) then body[#body + 1] = cid end
  end
  if not validAnchors(target, a, b, c, n) then
    a, b, c = pickAnchors(target, body)
  end
  if not a then return false end
  e.tA, e.tB, e.tC = a, b, c

  -- jbeam space bounds of the target body (for "put on roof")
  local tMin, tMax = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  for _, cid in ipairs(body) do
    local p = vec3(target:getInitialNodePosition(cid))
    tMin:set(math.min(tMin.x, p.x), math.min(tMin.y, p.y), math.min(tMin.z, p.z))
    tMax:set(math.max(tMax.x, p.x), math.max(tMax.y, p.y), math.max(tMax.z, p.z))
  end
  e.tMin, e.tMax = tMin, tMax
  e.targetName = target.jbeam or tostring(e.targetId)
  e.targetVData = vd -- a respawn (parts changed) renumbers nodes, setupTarget runs again then
  return true
end

--------------------------------------------------------------------------------
-- ghost setup (once the spawned ghost has physics)
--------------------------------------------------------------------------------

local function initEntry(e, ghost)
  local vd = getVData(e.id)
  if not vd or not vd.nodes then return false end
  local n = ghost:getNodeCount()
  if n == 0 then return 'empty' end

  -- connected node groups (clusters) via beams, each one is teleported on its own
  local parent = {}
  for cid = 0, n - 1 do parent[cid] = cid end
  local function find(x)
    while parent[x] ~= x do
      parent[x] = parent[parent[x]]
      x = parent[x]
    end
    return x
  end
  for _, beam in pairs(vd.beams or {}) do
    if type(beam) == 'table' and parent[beam.id1] and parent[beam.id2] then
      local r1, r2 = find(beam.id1), find(beam.id2)
      if r1 ~= r2 then parent[r1] = r2 end
    end
  end
  local groups = {}
  for cid = 0, n - 1 do
    local r = find(cid)
    groups[r] = groups[r] or {}
    table.insert(groups[r], cid)
  end

  e.clusters = {}
  local pMin, pMax = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  local centroid = vec3()
  for _, nodes in pairs(groups) do
    local cl = {nodes = nodes, rep = nodes[1]}
    cl.initRep = vec3(ghost:getInitialNodePosition(cl.rep))
    cl.a, cl.b, cl.c = pickAnchors(ghost, nodes)
    table.insert(e.clusters, cl)
    for _, cid in ipairs(nodes) do
      local p = vec3(ghost:getInitialNodePosition(cid))
      centroid = centroid + p
      pMin:set(math.min(pMin.x, p.x), math.min(pMin.y, p.y), math.min(pMin.z, p.z))
      pMax:set(math.max(pMax.x, p.x), math.max(pMax.y, p.y), math.max(pMax.z, p.z))
    end
  end
  table.sort(e.clusters, function(x, y) return #x.nodes > #y.nodes end)
  e.pivot = e.pivot or centroid / n -- an edited part keeps its stored pivot
  e.pMin, e.pMax = pMin, pMax
  e.nodeCount = n
  return true
end

--------------------------------------------------------------------------------
-- placement
--------------------------------------------------------------------------------

local function offsetRot(e)
  return eulerToQuat(e.rot[1][0], e.rot[2][0], e.rot[3][0])
end

local function offsetVec(e)
  return vec3(e.off[1][0], e.off[2][0], e.off[3][0])
end

-- teleport every cluster of the ghost to its pose relative to the target and kill its velocity.
-- part jbeam point J ends up at target jbeam point pivot + Roff*(J - pivot) + off, exactly what
-- nodeRotate1 + nodeMove do when the part is merged.
local function holdGhost(e, ghost, target)
  local Rt, wA, iA = nodeFrameRot(target, e.tA, e.tB, e.tC)
  local Roff = offsetRot(e)
  local off = offsetVec(e)
  local Rdes = Roff * Rt -- part jbeam frame -> world

  local mainCl = e.clusters[1]
  local RpMain
  if mainCl.a then
    RpMain = nodeFrameRot(ghost, mainCl.a, mainCl.b, mainCl.c)
  else
    RpMain = quat(ghost:getClusterRotationSlow(mainCl.rep))
  end

  for _, cl in ipairs(e.clusters) do
    local Rp = cl.a and nodeFrameRot(ghost, cl.a, cl.b, cl.c) or RpMain
    local diff = Rp:inversed() * Rdes
    local jT = e.pivot + Roff * (cl.initRep - e.pivot) + off
    local posDes = wA + Rt * (jT - iA)
    ghost:setClusterPosRelRot(cl.rep, posDes.x, posDes.y, posDes.z, diff.x, diff.y, diff.z, diff.w)
    ghost:applyClusterVelocityScaleAdd(cl.rep, 0, 0, 0, 0)
  end
end

local function resetOffsets(e)
  for i = 1, 3 do
    e.off[i][0] = 0
    e.rot[i][0] = 0
  end
end

-- centre the part over the target and sit it just above the highest point of the body
local function putOnRoof(e)
  if not (e.tMin and e.pMin) then return end
  local tc = (e.tMin + e.tMax) * 0.5
  local pc = (e.pMin + e.pMax) * 0.5
  resetOffsets(e)
  e.off[1][0] = tc.x - pc.x
  e.off[2][0] = tc.y - pc.y
  e.off[3][0] = e.tMax.z - e.pMin.z + 0.3
end

-- distance from the ghost to the car body and how many ghost nodes are within reach
local function measureGap(e, ghost, target)
  local tVD = getVData(target:getID())
  local tx, ty, tz = {}, {}, {}
  for cid = 0, target:getNodeCount() - 1 do
    if not isWheelNode(tVD, cid) then
      local p = target:getNodeAbsPosition(cid)
      tx[#tx + 1], ty[#ty + 1], tz[#tz + 1] = p.x, p.y, p.z
    end
  end
  local maxGap2 = S.maxGapPtr[0] * S.maxGapPtr[0]
  local nearest, inReach = math.huge, 0
  for cid = 0, ghost:getNodeCount() - 1 do
    local p = ghost:getNodeAbsPosition(cid)
    local px, py, pz = p.x, p.y, p.z
    local best = math.huge
    for k = 1, #tx do
      local dx, dy, dz = tx[k] - px, ty[k] - py, tz[k] - pz
      local d2 = dx * dx + dy * dy + dz * dz
      if d2 < best then best = d2 end
    end
    if best <= maxGap2 then inReach = inReach + 1 end
    if best < nearest then nearest = best end
  end
  return math.sqrt(nearest), inReach
end

--------------------------------------------------------------------------------
-- merge / unmerge
--------------------------------------------------------------------------------

local function getPA(vehId)
  local d = core_vehicle_manager.getVehicleData(vehId)
  local pa = d and d.config and d.config.partAttacher
  return type(pa) == 'table' and pa or {}
end

local function getExtras(vehId)
  local pa = getPA(vehId)
  return type(pa.extraParts) == 'table' and pa.extraParts or {}
end

local function getSwap(vehId)
  local pa = getPA(vehId)
  return type(pa.engineSwap) == 'table' and pa.engineSwap or nil
end

-- depth first search in a partsTree node
local function findTreeNode(node, pred)
  if type(node) ~= 'table' then return nil end
  if pred(node) then return node end
  for _, child in pairs(node.children or {}) do
    local res = findTreeNode(child, pred)
    if res then return res end
  end
end

-- the sub part choices made in the game's Parts menu (wheels, tyres, struts...) under the car's
-- tree node pred finds, as a copy: a part taken off the car (Move) carries them in its preview
-- (preset.subTree) and gets them back when attached again
S.treeChildren = function(target, pred)
  local d = core_vehicle_manager.getVehicleData(target:getID())
  local node = d and d.config and findTreeNode(d.config.partsTree, pred)
  return node and type(node.children) == 'table' and deepcopy(node.children) or nil
end

-- a swap's slot in the car's tree changes hands (the car's own part <-> the swapped-in alias): the
-- Parts menu choices under it go with what they belong to, not back to the defaults (new wheels on
-- a swapped rear suspension came back as the spawn's after Move). spec.origTree keeps the car's own
-- part's (back when the swap is undone or moved); spec.subTree is the swapped-in part's own, brought
-- back from its preview (used once, not kept); the same part put in again keeps what it has.
-- Call before node.chosenPartName changes. old: the swap's spec before (nil: none).
S.swapTreeChildren = function(node, spec, old, alias)
  if not node then return end
  if spec then
    local isAlias = node.chosenPartName == alias
    if not isAlias then
      spec.origTree = type(node.children) == 'table' and deepcopy(node.children) or nil
    elseif type(old) == 'table' then
      spec.origTree = spec.origTree or old.origTree
    end
    local samePart = isAlias and type(old) == 'table' and old.part == spec.part and old.model == spec.model
    if type(spec.subTree) == 'table' then
      node.children = spec.subTree
    elseif not samePart then
      node.children = nil -- another part's sub slots don't fit this one
    end
    spec.subTree = nil
  else
    node.children = type(old) == 'table' and type(old.origTree) == 'table' and old.origTree or nil
  end
end

-- auto undo: every change the mod makes to a car keeps the config the car had, and where it stood,
-- for 20 s. If the game finds the car unstable in that time (its physics blew up), the change is
-- undone at once (M.onInstabilityDetected)
S.undoSeconds = 20
S.armUndo = function(target, oldConfig)
  local fwd = vec3(target:getDirectionVector())
  fwd.z = 0
  S.undo = S.undo or {}
  S.undo[target:getID()] = {
    config = deepcopy(oldConfig),
    pos = vec3(target:getPosition()),
    rot = fwd:length() > 1e-3 and quatFromDir(fwd:normalized(), vec3(0, 0, 1)) or nil,
    timeLeft = S.undoSeconds,
  }
  return S.undo[target:getID()]
end

--------------------------------------------------------------------------------
-- undo / redo (the buttons at the top of the window): every change the mod makes to a car keeps
-- the config the car had before it, S.historyMax back per car. Undo puts that config back and keeps
-- the one the car had for redo; a new change empties redo. What the game's own Parts menu changed
-- between them is in the config redo brings back.
--------------------------------------------------------------------------------
S.historyMax = 30
S.history = {}

-- the car's lists ({config, what}); a car of another model in its place starts anew
S.historyFor = function(target)
  local id = target:getID()
  local model = target:getJBeamFilename()
  local h = S.history[id]
  if not h or h.model ~= model then
    h = {model = model, undo = {}, redo = {}}
    S.history[id] = h
  end
  return h
end

-- the same value (tables by what they hold)
S.sameValue = function(a, b, depth)
  if a == b then return true end
  depth = depth or 0
  if type(a) ~= 'table' or type(b) ~= 'table' or depth > 40 then return false end
  for k, v in pairs(a) do
    if not S.sameValue(v, b[k], depth + 1) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

S.historyNames = {
  engineSwap = 'Variklio swap', gearboxSwap = 'Pavaru dezes swap', fiSwap = 'Turbo / kompresorius',
  radiatorSwap = 'Radiatoriaus swap', partSwaps = 'Detaliu swap', interiorSwaps = 'Salonas',
  drivetrain = 'Pavaros', suspTune = 'Pakaba', hydraulics = 'Hidraulika',
  cornerWheels = 'Skirtingi ratai kiekvienam kampui', steerLock = 'Vairo pasukimas (priekiniu ratu kampas)',
  rws = 'Galiniu ratu vairavimas', jet = 'Reaktyvine masina', exhaustOff = 'Duslintuvai ir vamzdziai',
  evSwap = 'Elektros variklis', safety = 'Saugos elektronika', cut = 'Masinos pjovimas',
  targetMass = 'Svoris', ownMassCut = 'Svoris', addedMassCut = 'Svoris',
}

-- what a change did, as a list of short texts (Lithuanian, translated when shown)
S.describeChange = function(oldCfg, newCfg)
  local a = type(oldCfg) == 'table' and type(oldCfg.partAttacher) == 'table' and oldCfg.partAttacher or {}
  local b = type(newCfg) == 'table' and type(newCfg.partAttacher) == 'table' and newCfg.partAttacher or {}
  local what, seen = {}, {}
  local function add(s)
    if not seen[s] then
      seen[s] = true
      what[#what + 1] = s
    end
  end
  -- the added parts, by their key (donor, part, place): one taken from the middle is found too
  local ea = type(a.extraParts) == 'table' and a.extraParts or {}
  local eb = type(b.extraParts) == 'table' and b.extraParts or {}
  local count = {}
  for _, ex in ipairs(ea) do
    if type(ex) == 'table' then count[S.extraKey(ex)] = (count[S.extraKey(ex)] or 0) - 1 end
  end
  for _, ex in ipairs(eb) do
    if type(ex) == 'table' then count[S.extraKey(ex)] = (count[S.extraKey(ex)] or 0) + 1 end
  end
  local added, removed = {}, {}
  for _, ex in ipairs(eb) do
    local k = type(ex) == 'table' and S.extraKey(ex)
    if k and count[k] > 0 then
      count[k] = count[k] - 1
      added[#added + 1] = tostring(ex.part)
    end
  end
  for _, ex in ipairs(ea) do
    local k = type(ex) == 'table' and S.extraKey(ex)
    if k and count[k] < 0 then
      count[k] = count[k] + 1
      removed[#removed + 1] = tostring(ex.part)
    end
  end
  if #added > 0 and #added == #removed then
    for _, n in ipairs(added) do add(string.format('Pakeista detale: %s', n)) end
  else
    for _, n in ipairs(added) do add(string.format('Prideta detale: %s', n)) end
    for _, n in ipairs(removed) do add(string.format('Nuimta detale: %s', n)) end
  end
  if #added == 0 and #removed == 0 and not S.sameValue(a.extraParts, b.extraParts) then add('Pridetu detaliu nustatymai') end
  -- the rest of the mod's settings of the car
  local durable = {}
  for _, d in ipairs(S.durableKeys or {}) do durable[d.key] = d.label end
  local keys = {}
  for k in pairs(a) do keys[k] = true end
  for k in pairs(b) do keys[k] = true end
  local sorted = {}
  for k in pairs(keys) do
    if k ~= 'extraParts' and type(k) == 'string' then sorted[#sorted + 1] = k end
  end
  table.sort(sorted)
  for _, k in ipairs(sorted) do
    if not S.sameValue(a[k], b[k]) then add(S.historyNames[k] or durable[k] or 'Kiti modo nustatymai') end
  end
  if #what == 0 then
    add(S.sameValue(type(oldCfg) == 'table' and oldCfg.partsTree, type(newCfg) == 'table' and newCfg.partsTree) and 'Pakeitimas' or 'Masinos detales')
  end
  return what
end

-- a change's texts, translated, on one line (the first three and how many more)
S.historyText = function(what)
  local parts = {}
  for i, s in ipairs(type(what) == 'table' and what or {}) do
    if i > 3 then
      parts[#parts] = parts[#parts] .. string.format(' (+%d)', #what - 3)
      break
    end
    parts[#parts + 1] = L(s)
  end
  return table.concat(parts, ', ')
end

-- before a change goes on the car: what it has now goes on its undo list (redo empties)
S.pushHistory = function(target, oldConfig, newConfig, what)
  for id in pairs(S.history) do
    if not getObjectByID(id) then S.history[id] = nil end
  end
  local h = S.historyFor(target)
  local e = {config = deepcopy(oldConfig), what = what or S.describeChange(oldConfig, newConfig)}
  local oldRedo = h.redo
  h.undo[#h.undo + 1] = e
  while #h.undo > S.historyMax do table.remove(h.undo, 1) end
  h.redo = {}
  -- the auto undo took the change back (the car went unstable): the lists as they were
  return function()
    if h.undo[#h.undo] == e then
      h.undo[#h.undo] = nil
      h.redo = oldRedo
    end
  end
end

-- undo (back) or redo: the car respawns in place with that config, the one it has goes on the other
-- list. Unstable right after: the auto undo puts the car back and the lists too.
S.historyStep = function(target, back)
  local h = S.historyFor(target)
  local from, to = back and h.undo or h.redo, back and h.redo or h.undo
  local e = from[#from]
  if not e then return false end
  local d = core_vehicle_manager.getVehicleData(target:getID())
  if not (d and d.config) then msg('Nerasti masinos duomenys.') return false end
  from[#from] = nil
  local cur = {config = deepcopy(d.config), what = e.what}
  to[#to + 1] = cur
  while #to > S.historyMax do table.remove(to, 1) end
  S.armUndo(target, d.config).revert = function()
    if to[#to] == cur then to[#to] = nil end
    from[#from + 1] = e
  end
  target:respawn(serialize(e.config))
  msg(string.format(back and 'Atsaukta: %s' or 'Grazinta: %s', S.historyText(e.what)), 5)
  return true
end

-- the buttons under the header: the mod's last changes to the car the player is in
S.drawHistoryBar = function(player)
  local h = player and S.history[player:getID()]
  if h and h.model ~= player:getJBeamFilename() then h = nil end
  local nUndo, nRedo = h and #h.undo or 0, h and #h.redo or 0
  local function button(label, on, tip)
    if not on then im.PushStyleVar1(im.StyleVar_Alpha, 0.4) end
    local pressed = im.Button(label)
    if not on then im.PopStyleVar(1) end
    if im.IsItemHovered() then ui_imgui.SetTooltip(S.esc(tip)) end
    return pressed and on
  end
  local undoTip = nUndo > 0 and string.format(L('Atsaukti: %s'), S.historyText(h.undo[nUndo].what)) .. '\n' .. string.format(L('Dar galima atsaukti: %d'), nUndo)
    or L('Nera ka atsaukti: modas sios masinos dar nekeite.')
  local redoTip = nRedo > 0 and string.format(L('Grazinti: %s'), S.historyText(h.redo[nRedo].what)) .. '\n' .. string.format(L('Dar galima grazinti: %d'), nRedo)
    or L('Nera ka grazinti.')
  if button(string.format('< Atsaukti (%d)##histUndo', nUndo), nUndo > 0, undoTip) then S.historyStep(player, true) end
  im.SameLine()
  if button(string.format('Grazinti (%d) >##histRedo', nRedo), nRedo > 0, redoTip) then S.historyStep(player, false) end
  -- (a press above just took a step: the lists are shorter now)
  local last = h and h.undo[#h.undo]
  if last then
    im.SameLine()
    ui_imgui.TextColored(im.ImVec4(0.6, 0.6, 0.63, 1), S.esc(string.format(L('Paskutinis: %s'), S.historyText(last.what))))
  end
end

S.tickUndo = function(dt)
  for id, u in pairs(S.undo or {}) do
    u.timeLeft = u.timeLeft - (tonumber(dt) or 0)
    if u.timeLeft <= 0 then S.undo[id] = nil end
  end
end

-- the game's instability hook: the car is put back as it was before the change (upright, where it
-- stood), and the game does not deal with it any more (no ghosting / teleport)
S.onInstability = function(vid, returnData)
  local u = S.undo and S.undo[vid]
  if not u then return end
  S.undo[vid] = nil
  local veh = getObjectByID(vid)
  if not veh then return end
  -- the change is gone: off the undo / redo lists too
  if u.revert then pcall(u.revert) end
  -- setPosRot places the car anew from its initial node positions (like the game's safeTeleport):
  -- setPositionRotation moves it from where its nodes are now, and a blown up car's are NaN - the
  -- car came back at NaN and blew up again. The game's spawn turn: quat(0, 0, 1, 0) * rotation.
  local r = quat(0, 0, 1, 0) * (u.rot or quat(0, 0, 0, 1))
  veh:setPosRot(u.pos.x, u.pos.y, u.pos.z + 0.2, r.x, r.y, r.z, r.w)
  -- the load that blew up stays readable: the undo's load writes last_load.log anew
  pcall(function()
    local dir = '/settings/partAttacher/'
    local text = readFile(dir .. 'last_load.log')
    if type(text) == 'string' then writeFile(dir .. 'unstable_load.log', text) end
  end)
  veh:respawn(serialize(u.config))
  if type(returnData) == 'table' then returnData.instabilityHandled = true end
  log('W', logTag, 'the car went unstable right after a change: the change was undone')
  -- a weight asked for in section 3 that was too light: said so, kept for the window
  local wt = S.weightTry
  if wt and wt.vid == vid and os.clock() - wt.at < 30 then
    S.weightTry = nil
    S.weightFailed = S.weightFailed or {}
    S.weightFailed[vid] = wt.want
    log('W', logTag, string.format('target weight %d kg was too light for this car: undone', wt.want))
    msg(string.format('%d kg per lengva - fizika tapo nestabili, svoris grazintas. Pabandyk didesni.', wt.want), 10)
    return
  end
  msg('Masina tapo nestabili po pakeitimo - jis atsauktas, masina grazinta i buvusia.', 10)
end

-- respawn the car (in place, like the parts menu does) after mutate(cfg) changed its config
local function respawnWithConfig(target, mutate)
  local d = core_vehicle_manager.getVehicleData(target:getID())
  if not (d and d.config) then msg('Nerasti masinos duomenys.') return false end
  local cfg = deepcopy(d.config)
  cfg.partAttacher = type(cfg.partAttacher) == 'table' and cfg.partAttacher or {}
  mutate(cfg)
  S.armUndo(target, d.config).revert = S.pushHistory(target, d.config, cfg)
  target:respawn(serialize(cfg))
  return true
end

-- an added part as one key (its donor, part and place), to find it again in the new list
S.extraKey = function(ex)
  local function v3(t)
    t = type(t) == 'table' and t or {}
    return string.format('%.4f,%.4f,%.4f', tonumber(t[1]) or 0, tonumber(t[2]) or 0, tonumber(t[3]) or 0)
  end
  local sc = type(ex.scale) == 'table' and v3(ex.scale) or tostring(ex.scale)
  return table.concat({tostring(ex.model), tostring(ex.part), v3(ex.move), v3(ex.rot), v3(ex.pivot), sc, tostring(ex.meshOnly)}, '|')
end

-- also(cfg): more changes to the config in the same respawn (a front end empties the car's own front slots)
local function respawnWithExtras(target, extras, also)
  return respawnWithConfig(target, function(cfg)
    local children = type(cfg.partsTree) == 'table' and type(cfg.partsTree.children) == 'table' and cfg.partsTree.children or nil
    -- the Parts menu choices under each added part's slot, to go with that part to its new slot
    -- (removing one shifts the others' numbers; a moved one brings its own - ex.subTree)
    local oldTrees = {}
    if children then
      for i, old in ipairs(type(cfg.partAttacher.extraParts) == 'table' and cfg.partAttacher.extraParts or {}) do
        local node = children[extraSlotPrefix .. i]
        if type(old) == 'table' and type(node) == 'table' and type(node.children) == 'table' then
          oldTrees[#oldTrees + 1] = {key = S.extraKey(old), children = node.children}
        end
      end
    end
    cfg.partAttacher.extraParts = extras
    -- forget old choices of our slots, the indices may have shifted
    if children then
      for slotId, _ in pairs(children) do
        if type(slotId) == 'string' and slotId:sub(1, #extraSlotPrefix) == extraSlotPrefix then children[slotId] = nil end
      end
    end
    if type(cfg.parts) == 'table' then
      for slotId, _ in pairs(cfg.parts) do
        if type(slotId) == 'string' and slotId:find(extraSlotPrefix, 1, true) then cfg.parts[slotId] = nil end
      end
    end
    -- and back: each part's own choices under its slot now
    for j, ex in ipairs(extras) do
      if type(ex) == 'table' then
        local sub = type(ex.subTree) == 'table' and ex.subTree or nil
        ex.subTree = nil
        if not sub then
          local key = S.extraKey(ex)
          for _, o in ipairs(oldTrees) do
            if not o.used and o.key == key then
              o.used, sub = true, o.children
              break
            end
          end
        end
        if sub and children then children[extraSlotPrefix .. j] = {chosenPartName = extraAlias(j), children = sub} end
      end
    end
    if also then also(cfg) end
  end)
end

--------------------------------------------------------------------------------
-- engine swap
--------------------------------------------------------------------------------

local function modelDirs(model)
  return {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'}
end

local function isEnginePart(part)
  if type(part) ~= 'table' or type(part.powertrain) ~= 'table' then return false end
  for _, row in ipairs(part.powertrain) do
    if type(row) == 'table' and row[2] == 'mainEngine' and type(row[1]) == 'string' and row[1] ~= 'type' then return true end
  end
  return false
end

-- rough peak power of an engine part from its base torque curve (without turbo / ECU parts)
local function engineInfo(part)
  local me = type(part) == 'table' and part.mainEngine
  if type(me) ~= 'table' then return nil end
  local best = 0
  for _, row in ipairs(type(me.torque) == 'table' and me.torque or {}) do
    if type(row) == 'table' and type(row[1]) == 'number' and type(row[2]) == 'number' then
      best = math.max(best, row[1] * row[2] * 2 * math.pi / 60 / 1000)
    end
  end
  return {kw = best, maxRPM = tonumber(me.maxRPM), fuel = me.requiredEnergyType}
end

-- the car's own combustion engine part (the original one when it was swapped already)
local function getTargetEngine(vehId)
  local swap = getSwap(vehId)
  if swap then return swap.replaces end
  local vd = getVData(vehId)
  for name, part in pairs(vd and vd.activePartsData or {}) do
    if isEnginePart(part) then return name end
  end
  -- fallback: look at every chosen part of the config
  local d = core_vehicle_manager.getVehicleData(vehId)
  local veh = getVeh(vehId)
  if not (d and d.config and veh) then return nil end
  local ok, ioCtx = pcall(jbeamIO.startLoading, modelDirs(veh.jbeam))
  if not ok then return nil end
  local found = findTreeNode(d.config.partsTree, function(n)
    return type(n.chosenPartName) == 'string' and n.chosenPartName ~= '' and isEnginePart(jbeamIO.getPart(ioCtx, n.chosenPartName))
  end)
  return found and found.chosenPartName
end

-- centroid of a part's jbeam nodes, straight from the file
local function rawNodeCentroid(model, partName)
  local ok, part = pcall(function()
    return jbeamIO.getPart(jbeamIO.startLoading(modelDirs(model)), partName)
  end)
  if not ok or type(part) ~= 'table' then return nil end
  local sum, count = vec3(), 0
  for _, row in ipairs(part.nodes or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
      sum = sum + vec3(row[2], row[3], row[4])
      count = count + 1
    end
  end
  return count > 0 and sum / count or nil
end

-- default sub parts of the donor engine (they get the same move/rotate as the block)
local function collectDonorNames(model, enginePart, keepTransmission)
  local names, list = {}, {}
  local ok, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not ok then return list end
  local function rec(partName, depth, isRoot)
    if depth > 20 or names[partName] then return end
    local part = jbeamIO.getPart(ioCtx, partName)
    if type(part) ~= 'table' then return end
    if not isRoot then
      names[partName] = true
      list[#list + 1] = partName
    end
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      local skip = isRoot and keepTransmission and slotHoldsGearbox(s, function(n) return jbeamIO.getPart(ioCtx, n) end)
      if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' and not skip then
        rec(s.default, depth + 1, false)
      end
    end
  end
  rec(enginePart, 0, true)
  return list
end

local function treeNodeIsEngine(replaces)
  return function(n) return n.chosenPartName == replaces or n.chosenPartName == swapAlias end
end

-- does this partsTree child (slot id + chosen part) hold the gearbox?
local function treeChildIsGearbox(slotId, child, ioCtx)
  if isTransmissionSlot({name = slotId}) then return true end
  local name = type(child) == 'table' and child.chosenPartName
  if type(name) ~= 'string' or name == '' then return false end
  if name == gearboxAlias then return true end
  local ok, part = pcall(jbeamIO.getPart, ioCtx, name)
  return ok and isGearboxPart(part)
end

local function vehicleIoCtx(vehId)
  local veh = getVeh(vehId)
  local dirs = modelDirs(veh and veh.jbeam)
  -- donor models of swaps/extras are part of the car too
  local pa = getPA(vehId)
  for _, spec in ipairs({pa.engineSwap or false, pa.gearboxSwap or false}) do
    if spec and spec.model then table.insert(dirs, '/vehicles/' .. spec.model .. '/') end
  end
  -- (a swapped-in subframe's parts: a suspension swap can go into it)
  for _, spec in pairs(type(pa.partSwaps) == 'table' and pa.partSwaps or {}) do
    if type(spec) == 'table' and spec.model then table.insert(dirs, '/vehicles/' .. spec.model .. '/') end
  end
  local ok, ioCtx = pcall(jbeamIO.startLoading, dirs)
  return ok and ioCtx or nil
end

-- points (a cid set) made f times as heavy, and every beam and torsion bar on them f times as stiff,
-- damped and strong (an air bump stop's push: its surface): each point swings as fast as before
-- (omega = sqrt(k / m), damping per mass the same), so the physics stay as stable as they were - only
-- lighter. Just making points lighter can't work: a BeamNG point already sits near the physics step's
-- limit for its beams (lightened alone, a pickup suspension went jelly and glitched). Tyre beams are
-- never touched.
S.scaleBeamKeys = {'beamSpring', 'beamDamp', 'beamDampRebound', 'beamDampFast', 'beamDampReboundFast',
  'beamLimitSpring', 'beamLimitDamp', 'beamLimitDampRebound', 'springExpansion', 'dampExpansion', 'beamDeform',
  'beamStrength', 'surface'}
-- internalOnly: only the beams with both ends in the set; the ones to the rest (the car's own parts'
-- suspension mounts) stay as they are, and the points on them are returned (boundary) for the
-- stability check
S.scaleNodeGroup = function(vehicle, set, f, internalOnly)
  local defaultMass = tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 25
  local before, after, beams = 0, 0, 0
  local boundary = {}
  for cid, _ in pairs(set) do
    local n = vehicle.nodes[cid]
    if type(n) == 'table' then
      local m = tonumber(n.nodeWeight) or defaultMass
      before = before + m
      n.nodeWeight = m * f
      after = after + m * f
    end
  end
  local function scale(t, keys)
    for _, key in ipairs(keys) do
      local v = t[key]
      -- (FLT_MAX / math.huge: unbreakable, stays so)
      if type(v) == 'number' and v > 0 and v < 1e30 then t[key] = v * f end
    end
  end
  for _, b in pairs(type(vehicle.beams) == 'table' and vehicle.beams or {}) do
    if type(b) == 'table' and (set[b.id1] or set[b.id2]) then
      if b.wheelID == nil and (not internalOnly or (set[b.id1] and set[b.id2])) then
        scale(b, S.scaleBeamKeys)
        beams = beams + 1
      elseif set[b.id1] then
        boundary[b.id1] = true
      elseif set[b.id2] then
        boundary[b.id2] = true
      end
    end
  end
  for _, sec in ipairs({'torsionbars', 'torsionHydros'}) do
    for _, tb in pairs(type(vehicle[sec]) == 'table' and vehicle[sec] or {}) do
      if type(tb) == 'table' then
        local ids, any, all = {tb.id1, tb.id2, tb.id3, tb.id4}, false, true
        for _, id in ipairs(ids) do
          if set[id] then any = true else all = false end
        end
        if any and (not internalOnly or all) then
          scale(tb, {'spring', 'damp', 'deform', 'strength'})
          beams = beams + 1
        elseif any then
          for _, id in ipairs(ids) do
            if set[id] then boundary[id] = true end
          end
        end
      end
    end
  end
  return before, after, beams, boundary
end

-- the Weight tab (11): how much lighter everything the mod adds or swaps in is (added parts,
-- suspension / subframe swaps, a gearbox swap; cfg addedMassCut %, 40 by default, at most 60) and
-- the car's own parts (cfg ownMassCut %, at most 50). Lighter = its points and the beams on them
-- together (S.scaleNodeGroup), so it moves the same and stays as stable. The tyres and every point a
-- tyre's beams reach (the hub axle, the wheel's stabilizer / arm point) and points on a rail keep
-- theirs - those beams aren't scaled, a lighter point on them would swing faster.
S.addedMassCutDefault = 40
S.addedMassFactor = 1 - S.addedMassCutDefault / 100
-- a percent from the config (nil: the default) as a factor, and the percent
S.massFactorOf = function(pct, default, maxPct)
  local p = tonumber(pct)
  if p == nil then p = default end
  p = math.max(0, math.min(maxPct, p))
  return 1 - p / 100, p
end
-- the added / swapped parts' factor of the vehicle loading now (onJbeamLoadingPhase2 sets it)
S.lightenAdded = function(vehicle, set, label)
  return S.lightenSet(vehicle, set, S.curAddedFactor or S.addedMassFactor, label)
end
S.lightenSet = function(vehicle, set, f, label, internalOnly)
  if f >= 0.999 then return label .. ': its own weight (0%)' end
  local keep = {}
  for _, w in pairs(type(vehicle.wheels) == 'table' and vehicle.wheels or {}) do
    if type(w) == 'table' then
      for _, key in ipairs({'node1', 'node2', 'nodeArm', 'nodeStabilizer', 'nodeS'}) do
        if type(w[key]) == 'number' then keep[w[key]] = true end
      end
    end
  end
  for _, b in pairs(type(vehicle.beams) == 'table' and vehicle.beams or {}) do
    if type(b) == 'table' and b.wheelID ~= nil then
      if type(b.id1) == 'number' then keep[b.id1] = true end
      if type(b.id2) == 'number' then keep[b.id2] = true end
    end
  end
  for _, sn in pairs(type(vehicle.slidenodes) == 'table' and vehicle.slidenodes or {}) do
    if type(sn) == 'table' and type(sn.id) == 'number' then keep[sn.id] = true end
  end
  local light = {}
  for cid, _ in pairs(set) do
    local n = vehicle.nodes[cid]
    if type(n) == 'table' and n.wheelID == nil and not keep[cid] then light[cid] = true end
  end
  local before, after, beams, boundary = S.scaleNodeGroup(vehicle, light, f, internalOnly)
  -- (the points whose beams to the rest stayed as they were: as heavy as those beams need)
  if internalOnly and next(boundary) then
    local okS, errS = pcall(stabilizeNodes, vehicle, boundary, label .. ' mounts')
    if not okS then log('E', logTag, label .. ': stability check failed: ' .. tostring(errS)) end
  end
  return string.format('%s: %.0f kg -> %.0f kg (x%.2f, %d beams on them as much softer - each point swings as before)',
    label, before, after, f, beams)
end

-- the car's own parts lighter (cfg ownMassCut %): every point the mod didn't add or swap in - not
-- the added parts (upa<i>_), the mod's helper points (upa.. / ups..), the swapped-in parts (upa_..),
-- nor anything below a swapped part's slot (its donor's sub parts keep their own names)
S.lightenOwn = function(vehicle, marker)
  local f, pct = S.massFactorOf(marker.ownMassCut, 0, 50)
  if f >= 0.999 then return nil end
  local paths, prefixes = {}, {}
  for kind, _ in pairs(type(marker.partSwaps) == 'table' and marker.partSwaps or {}) do
    local alias = partSwapAlias(kind)
    prefixes[#prefixes + 1] = partSwapPrefix(kind)
    for _, n in pairs(vehicle.nodes) do
      if type(n) == 'table' and n.partOrigin == alias and type(n.partPath) == 'string' and n.partPath:sub(-#alias) == alias then
        paths[#paths + 1] = n.partPath:sub(1, #n.partPath - #alias)
        break
      end
    end
  end
  -- the suspension stays as the car has it (hubs, uprights, arms, springs, dampers, brakes, steering,
  -- sway bars): lightened with the rest, its springs and dampers went softer while the hubs and tyres
  -- (never lightened) kept their weight - the rear bounced after every spawn. Its parts: the ones
  -- the hubs are in or one beam away from them, and the ones named so
  local hub = {}
  for _, w in pairs(type(vehicle.wheels) == 'table' and vehicle.wheels or {}) do
    if type(w) == 'table' then
      for _, key in ipairs({'node1', 'node2', 'nodeArm', 'nodeStabilizer'}) do
        if type(w[key]) == 'number' then hub[w[key]] = true end
      end
    end
  end
  local suspParts = {}
  local function notePart(cid)
    local n = vehicle.nodes[cid]
    if type(n) == 'table' and type(n.partOrigin) == 'string' then suspParts[n.partOrigin] = true end
  end
  for cid, _ in pairs(hub) do notePart(cid) end
  for _, b in pairs(type(vehicle.beams) == 'table' and vehicle.beams or {}) do
    if type(b) == 'table' and b.wheelID == nil then
      if hub[b.id1] then notePart(b.id2) end
      if hub[b.id2] then notePart(b.id1) end
    end
  end
  -- (never the body / frame - the part with the most points - even if a hub is beamed to it)
  local perPart, biggest, most = {}, nil, 0
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and type(n.partOrigin) == 'string' then
      perPart[n.partOrigin] = (perPart[n.partOrigin] or 0) + 1
      if perPart[n.partOrigin] > most then biggest, most = n.partOrigin, perPart[n.partOrigin] end
    end
  end
  if biggest then suspParts[biggest] = nil end
  S.suspPartWords = S.suspPartWords or {'suspension', 'hub', 'brake', 'coilover', 'shock', 'strut', 'spring',
    'swaybar', 'sway_bar', 'steering', 'knuckle', 'leaf', 'axle_f', 'axle_r', 'wheeldata'}
  local set, kept = {}, 0
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and type(n.cid) == 'number' then
      local name, po, pp = tostring(n.name or ''), tostring(n.partOrigin or ''), tostring(n.partPath or '')
      local added = name:find('^upa') ~= nil or name:find('^ups') ~= nil or po:find('^upa_') ~= nil
      for _, p in ipairs(prefixes) do
        if added then break end
        added = name:sub(1, #p) == p
      end
      for _, p in ipairs(paths) do
        if added then break end
        added = pp:sub(1, #p) == p
      end
      local susp = suspParts[po] == true
      if not susp then
        local low = po:lower()
        for _, word in ipairs(S.suspPartWords) do
          if low:find(word, 1, true) then
            susp = true
            break
          end
        end
      end
      if susp and not added then kept = kept + 1 end
      if not added and not susp then set[n.cid] = true end
    end
  end
  log('I', logTag, string.format('your vehicle\'s own parts: %d points of its suspension stay as they are', kept))
  return S.lightenSet(vehicle, set, f, string.format('your vehicle\'s own parts -%d%%', pct), true)
end

-- names of the car's gearbox parts below its engine slot; they stay as they are
local function collectKeepNames(vehId, replaces)
  local d = core_vehicle_manager.getVehicleData(vehId)
  local list = {}
  local engineNode = findTreeNode(d and d.config and d.config.partsTree, treeNodeIsEngine(replaces))
  if not engineNode then return list end
  local ioCtx = vehicleIoCtx(vehId)
  local function rec(node)
    if type(node.chosenPartName) == 'string' and node.chosenPartName ~= '' then list[#list + 1] = node.chosenPartName end
    for _, c in pairs(node.children or {}) do rec(c) end
  end
  for slotId, child in pairs(engineNode.children or {}) do
    if treeChildIsGearbox(slotId, child, ioCtx) then rec(child) end
  end
  return list
end

-- respawn the car with a swap spec (or nil to restore the original engine)
local function respawnWithSwap(target, spec, replaces)
  local ioCtx = vehicleIoCtx(target:getID())
  return respawnWithConfig(target, function(cfg)
    cfg.partAttacher.engineSwap = spec
    local engineNode = findTreeNode(cfg.partsTree, treeNodeIsEngine(replaces))
    if engineNode then
      -- logic swap (v3) keeps the car's own engine part; v1/v2 put the donor part in its slot
      local newChosen = (spec and (tonumber(spec.version) or 1) < 3) and swapAlias or replaces
      local changed = engineNode.chosenPartName ~= newChosen
      engineNode.chosenPartName = newChosen
      -- the slot changed hands: drop the old engine's sub slot choices, keep the gearbox branch
      if changed and type(engineNode.children) == 'table' then
        for slotId, child in pairs(engineNode.children) do
          if not treeChildIsGearbox(slotId, child, ioCtx) then engineNode.children[slotId] = nil end
        end
      end
    end
  end)
end

--------------------------------------------------------------------------------
-- gearbox swap
--------------------------------------------------------------------------------

local function treeNodeIsGearbox(replaces)
  return function(n) return n.chosenPartName == replaces or n.chosenPartName == gearboxAlias end
end

-- the car's own gearbox part (the original one when it was swapped already)
local function getTargetGearbox(vehId)
  local pa = getPA(vehId)
  if type(pa.gearboxSwap) == 'table' then return pa.gearboxSwap.replaces end
  local vd = getVData(vehId)
  for name, part in pairs(vd and vd.activePartsData or {}) do
    if isGearboxPart(part) then return name end
  end
  local d = core_vehicle_manager.getVehicleData(vehId)
  local ioCtx = vehicleIoCtx(vehId)
  if not (d and d.config and ioCtx) then return nil end
  local found = findTreeNode(d.config.partsTree, function(n)
    return type(n.chosenPartName) == 'string' and n.chosenPartName ~= '' and isGearboxPart(jbeamIO.getPart(ioCtx, n.chosenPartName))
  end)
  return found and found.chosenPartName
end

local function respawnWithGearboxSwap(target, spec, replaces)
  return respawnWithConfig(target, function(cfg)
    local old = cfg.partAttacher.gearboxSwap
    cfg.partAttacher.gearboxSwap = spec
    local node = findTreeNode(cfg.partsTree, treeNodeIsGearbox(replaces))
    if node then
      -- the old gearbox's sub parts don't fit the new one: each keeps its own (S.swapTreeChildren)
      S.swapTreeChildren(node, spec, old, gearboxAlias)
      node.chosenPartName = spec and gearboxAlias or replaces
    end
  end)
end

--------------------------------------------------------------------------------
-- part swaps (front / rear suspension)
--------------------------------------------------------------------------------

local swapKinds = {
  susp_F = {label = 'Priekine pakaba'},
  susp_R = {label = 'Galine pakaba'},
  -- added axles: they replace nothing. Up to 5 rear axles in all (the car's own + 4), and a second
  -- front axle (it steers with its own steering cylinders). Their labels show in upper case too
  -- (label:upper(): TRECIA GALINE ASIS, KETVIRTA GALINE ASIS, PENKTA GALINE ASIS, ANTRA PRIEKINE ASIS)
  susp_R2 = {label = 'Antra galine asis', added = true, rear = 2},
  susp_R3 = {label = 'Trecia galine asis', added = true, rear = 3},
  susp_R4 = {label = 'Ketvirta galine asis', added = true, rear = 4},
  susp_R5 = {label = 'Penkta galine asis', added = true, rear = 5},
  susp_F2 = {label = 'Antra priekine asis', added = true, front = true},
  -- a whole subframe with what it carries (suspension, hubs, a mid-engined car's engine); a kind of
  -- its own, so a suspension swap can still go into it afterwards (susp_R inside sub_R)
  sub_F = {label = 'Priekinis subframe', subframe = true},
  sub_R = {label = 'Galinis subframe', subframe = true},
}

local function partNodeCentroid(part)
  local sum, count = vec3(), 0
  for _, row in ipairs(type(part) == 'table' and part.nodes or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
      sum = sum + vec3(row[2], row[3], row[4])
      count = count + 1
    end
  end
  return count > 0 and sum / count or nil
end

-- a suspension by its slot or name: "suspension", or an axle (a truck's front axle is us_semi_axle_F)
-- that is not a transaxle (gearbox + diff) or a shaft
S.isSuspensionText = function(txt)
  txt = tostring(txt):lower()
  if txt:find('suspension', 1, true) then return true end
  return txt:find('axle', 1, true) ~= nil and not txt:find('transaxle', 1, true) and not txt:find('shaft', 1, true)
end

-- a subframe (bolide_subframe_R_6: the rear suspension, hubs, often the engine of a mid-engined car
-- on one frame): swapped whole like a suspension, its tree comes with it
S.isSubframeText = function(txt)
  txt = tostring(txt):lower()
  return txt:find('subframe', 1, true) ~= nil or txt:find('sub_frame', 1, true) ~= nil
end

-- what = nil: a suspension; 'sub': a subframe; 'any': either
local function isSuspensionPart(part, name, what)
  if type(part) ~= 'table' then return false end
  local st = part.slotType
  local txt = (type(st) == 'table' and table.concat(st, ' ') or tostring(st)) .. ' ' .. tostring(name)
  local ok
  if what == 'sub' then ok = S.isSubframeText(txt)
  elseif what == 'any' then ok = S.isSuspensionText(txt) or S.isSubframeText(txt)
  else ok = S.isSuspensionText(txt) end
  return ok and partNodeCentroid(part) ~= nil
end

-- is the donor part a subframe
S.donorIsSubframe = function(model, partName)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, {'/vehicles/' .. tostring(model) .. '/', '/vehicles/common/'})
  local okP, part = false, nil
  if okCtx and ioCtx then okP, part = pcall(jbeamIO.getPart, ioCtx, partName) end
  return okP and isSuspensionPart(part, partName, 'sub') or false
end

-- 'susp_F' or 'susp_R' from where the nodes sit (jbeam: -Y is the front)
local function suspensionKind(part, name)
  local c = partNodeCentroid(part)
  if c then return c.y < 0 and 'susp_F' or 'susp_R' end
  return tostring(name):lower():find('_r', 1, true) and 'susp_R' or 'susp_F'
end

local function getPartSwap(vehId, kind)
  local ps = getPA(vehId).partSwaps
  return type(ps) == 'table' and type(ps[kind]) == 'table' and ps[kind] or nil
end

-- the car's own part a swap of this kind replaces: for a suspension (susp_F / susp_R) the shallowest
-- suspension part on that side - also one inside a swapped-in subframe; for a subframe (sub_F /
-- sub_R) its subframe on that side, else its suspension when it has none
local function getTargetSuspension(vehId, kind)
  local swap = getPartSwap(vehId, kind)
  if swap then return swap.replaces end
  local d = core_vehicle_manager.getVehicleData(vehId)
  local ioCtx = vehicleIoCtx(vehId)
  if not (d and d.config and ioCtx) then return nil end
  local side = 'susp_' .. tostring(kind):sub(-1)
  local best, bestDepth
  local function rec(node, depth, what)
    if type(node) ~= 'table' or depth > 12 then return end
    local name = node.chosenPartName
    if type(name) == 'string' and name ~= '' and (not bestDepth or depth < bestDepth) then
      local ok, part = pcall(jbeamIO.getPart, ioCtx, name)
      if ok and isSuspensionPart(part, name, what) and suspensionKind(part, name) == side then
        best, bestDepth = name, depth
      end
    end
    for _, c in pairs(node.children or {}) do rec(c, depth + 1, what) end
  end
  if swapKinds[kind] and swapKinds[kind].subframe then rec(d.config.partsTree, 0, 'sub') end
  if not best then rec(d.config.partsTree, 0, nil) end
  return best
end

-- the swapped-in subframe (sub_F / sub_R) whose tree holds this car part (or this kind's swap of it)
S.swapHolding = function(vehId, partName, kind)
  local d = core_vehicle_manager.getVehicleData(vehId)
  local tree = d and d.config and d.config.partsTree
  if not tree then return nil end
  local alias = kind and partSwapAlias(kind)
  for k, ks in pairs(swapKinds) do
    if ks.subframe and k ~= kind and getPartSwap(vehId, k) then
      local outerNode = findTreeNode(tree, function(n) return n.chosenPartName == partSwapAlias(k) end)
      if outerNode and findTreeNode(outerNode, function(n) return n ~= outerNode and (n.chosenPartName == partName or (alias ~= nil and n.chosenPartName == alias)) end) then
        return k
      end
    end
  end
  return nil
end

-- where the car's part sits in the car now: its nodes in the loaded car (a part inside a swapped-in
-- subframe was moved with it), else its own jbeam positions
S.carPartCentroid = function(vehId, ioCtx, partName)
  local vd = getVData(vehId)
  local sum, count = vec3(), 0
  for _, n in pairs(vd and type(vd.nodes) == 'table' and vd.nodes or {}) do
    if type(n) == 'table' and n.partOrigin == partName and n.pos then
      sum = sum + vec3(n.pos)
      count = count + 1
    end
  end
  if count > 0 then return sum / count end
  return ioCtx and partNodeCentroid(jbeamIO.getPart(ioCtx, partName)) or nil
end

-- the donor's body / frame points the part tree hangs on (shock tops, spring hangers, steering box,
-- diff mounts...): every name the tree references that is a node of the donor's default car but not
-- of the tree itself. Returned as {name, x, y, z} in donor jbeam coordinates.
local function collectImportNodes(model, partName, excludeGearbox)
  local ok, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not ok or not ioCtx then return {} end

  -- fn(row, nodeWeight, group): weight / group from the property rows above the node or its own options
  local function nodeRows(part, fn)
    local weight, group
    for _, row in ipairs(type(part) == 'table' and type(part.nodes) == 'table' and part.nodes or {}) do
      if type(row) == 'table' then
        if row[1] == nil then
          if type(row.nodeWeight) == 'number' then weight = row.nodeWeight end
          if row.group ~= nil then group = row.group end
        end
        if type(row[1]) == 'string' and type(row[2]) == 'number' and type(row[3]) == 'number' and type(row[4]) == 'number' then
          local w, g = weight, group
          if type(row[5]) == 'table' then
            if type(row[5].nodeWeight) == 'number' then w = row[5].nodeWeight end
            if row[5].group ~= nil then g = row[5].group end
          end
          fn(row, w, g)
        end
      end
    end
  end

  -- the swapped tree and its own nodes
  local own, treeParts = {}, {}
  local treeNames = {partName}
  for _, n in ipairs(collectDonorNames(model, partName, excludeGearbox == true)) do treeNames[#treeNames + 1] = n end
  local inTree = {}
  local ownPos = {}
  for _, name in ipairs(treeNames) do
    inTree[name] = true
    local part = jbeamIO.getPart(ioCtx, name)
    if type(part) == 'table' then
      treeParts[#treeParts + 1] = part
      nodeRows(part, function(row)
        own[row[1]] = vec3(row[2], row[3], row[4])
        ownPos[#ownPos + 1] = own[row[1]]
      end)
    end
  end

  -- every node of the donor's default car outside the tree
  local carNodes = {}
  local visited = {}
  local defaultOrder, extraOrder = {}, {} -- part names: the default car's, then all the others
  -- slots the tree fills itself: the donor's other parts for them (its default leaf spring axle
  -- when a 4-link is swapped...) share node names with the tree and must stay out
  local treeSlotTypes, defaultSlotTypes = {}, {}
  for _, part in ipairs(treeParts) do
    if type(part.slotType) == 'string' then treeSlotTypes[part.slotType] = true end
  end
  -- the same goes for a part that redefines many of the tree's own nodes, whatever its slot is
  -- called (the desert 4-link sits in "pickup_desert_suspension_R", the default leaf spring axle it
  -- replaces in "pickup_suspension_R": same ax1l / rx1l... nodes, a different axle)
  local function isAlternative(part)
    local total, shared = 0, 0
    nodeRows(part, function(row)
      total = total + 1
      if own[row[1]] then shared = shared + 1 end
    end)
    return shared >= 4 and shared >= 0.25 * total
  end
  local function rec(name, depth)
    if depth > 30 or visited[name] or inTree[name] then return end
    visited[name] = true
    local part = jbeamIO.getPart(ioCtx, name)
    if type(part) ~= 'table' then return end
    if (type(part.slotType) == 'string' and treeSlotTypes[part.slotType]) or isAlternative(part) then return end
    if type(part.slotType) == 'string' then defaultSlotTypes[part.slotType] = true end
    defaultOrder[#defaultOrder + 1] = name
    nodeRows(part, function(row, w, g)
      if not carNodes[row[1]] then carNodes[row[1]] = {row[2], row[3], row[4], w, deepcopy(g)} end
    end)
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' then rec(s.default, depth + 1) end
    end
  end
  local mainPart = jbeamIO.getMainPartName(ioCtx)
  if mainPart then rec(mainPart, 0) end
  -- then every other part of the donor: special suspensions (desert, off-road...) hang on frame /
  -- bed nodes that only the matching non-default frame or body variant has
  local okAll, allParts = pcall(jbeamIO.getAvailableParts, ioCtx)
  if okAll and type(allParts) == 'table' then
    local partNames = {}
    for name, _ in pairs(allParts) do
      if not inTree[name] and not visited[name] then partNames[#partNames + 1] = name end
    end
    table.sort(partNames)
    for _, name in ipairs(partNames) do
      local part = jbeamIO.getPart(ioCtx, name)
      -- only variants of the default car's own slots (desert frame for the frame slot, other beds...)
      local slotType = type(part) == 'table' and part.slotType
      if type(slotType) == 'string' and defaultSlotTypes[slotType] and not treeSlotTypes[slotType] and not isAlternative(part) then
        extraOrder[#extraOrder + 1] = name
        nodeRows(part, function(row, w, g)
          if not carNodes[row[1]] then carNodes[row[1]] = {row[2], row[3], row[4], w, deepcopy(g)} end
        end)
      end
    end
  end

  -- beam rows of a part with their effective properties; plain = a NORMAL beam (no spring / damper /
  -- limiter of its own: a piece of structure)
  local function eachBeam(part, fn)
    local props = {}
    for _, row in ipairs(type(part) == 'table' and type(part.beams) == 'table' and part.beams or {}) do
      if type(row) == 'table' then
        if row[1] == nil then
          for k, v in pairs(row) do props[k] = v end
        elseif type(row[1]) == 'string' and type(row[2]) == 'string' and not row[1]:find(':', 1, true) then
          local bt = props.beamType
          if type(row[3]) == 'table' and row[3].beamType ~= nil then bt = row[3].beamType end
          fn(row[1], row[2], props, row, bt == nil or bt == '|NORMAL' or bt == 'NORMAL' or bt == '')
        end
      end
    end
  end

  -- mount beams: plain beams between a tree node and a donor body node, from the tree itself and
  -- from the donor's frame / body (link mounts, shock tops... are often nodes of the suspension that
  -- only the FRAME part ties down). A tree node held that way by 3+ different body nodes is bolted
  -- to the body: it becomes a hook the virtual frame holds, and those mount beams and their body
  -- nodes stay behind. A node held by fewer (track bar, a link: ONE beam to the frame) moves, so
  -- its beams come along with their body ends imported, exactly as in the donor.
  local anchors = {} -- tree node -> {body node = true}
  local function addAnchor(a, b)
    local o, x = own[a] and a or b, own[a] and b or a
    anchors[o] = anchors[o] or {}
    anchors[o][x] = true
  end
  for _, part in ipairs(treeParts) do
    eachBeam(part, function(a, b, _, _, plain)
      if plain and (own[a] ~= nil) ~= (own[b] ~= nil) and carNodes[own[a] and b or a] then addAnchor(a, b) end
    end)
  end
  -- the donor's frame / body beams on tree nodes: the default car's parts first; a variant part
  -- (desert frame...) only for tree nodes the default car doesn't hold
  local frameRows, covered, seenBeam = {}, {}, {}
  local function takeFrame(name, onlyNew)
    local touched = {}
    eachBeam(jbeamIO.getPart(ioCtx, name), function(a, b, props, row, plain)
      local ownA, ownB = own[a] ~= nil, own[b] ~= nil
      local knownA, knownB = ownA or carNodes[a] ~= nil, ownB or carNodes[b] ~= nil
      local fresh = not onlyNew or ((not ownA or not covered[a]) and (not ownB or not covered[b]))
      local key = a < b and (a .. '|' .. b) or (b .. '|' .. a)
      if (ownA or ownB) and knownA and knownB and fresh and not seenBeam[key] then
        seenBeam[key] = true
        local o = {}
        for k, v in pairs(props) do o[k] = v end
        if type(row[3]) == 'table' then for k, v in pairs(row[3]) do o[k] = v end end
        for k, v in pairs(o) do
          -- the frame part's $variables are not defined in the car
          if type(v) == 'string' and v:sub(1, 1) == '$' then o[k] = nil end
        end
        o.breakGroup, o.deformGroup = nil, nil -- groups of the donor's frame, not of the swap
        frameRows[#frameRows + 1] = {a, b, o, mount = plain and ownA ~= ownB}
        if plain and ownA ~= ownB then addAnchor(a, b) end
        if ownA then touched[a] = true end
        if ownB then touched[b] = true end
      end
    end)
    for n, _ in pairs(touched) do covered[n] = true end
  end
  for _, name in ipairs(defaultOrder) do takeFrame(name, false) end
  for _, name in ipairs(extraOrder) do takeFrame(name, true) end

  local hooks, hookEnds, anchorNames = {}, {}, {}
  for o, set in pairs(anchors) do
    if tableSize(set) >= 3 then
      hooks[o] = true
      for x, _ in pairs(set) do hookEnds[x] = true end
    end
  end
  local function isHookMount(a, b, plain)
    return plain and ((hooks[a] and not own[b]) or (hooks[b] and not own[a]))
  end

  -- imported donor body points: every body node the tree (or a frame beam that comes along)
  -- uses, except the ones that only bolt a hook down
  local found, list = {}, {}
  local function import(v)
    if not own[v] and not found[v] and carNodes[v] then
      found[v] = true
      local p = carNodes[v]
      list[#list + 1] = {v, p[1], p[2], p[3], p[4], p[5]}
    end
  end
  local function scan(t, depth)
    if depth > 6 then return end
    for _, v in pairs(t) do
      if type(v) == 'string' then
        import(v)
      elseif type(v) == 'table' then
        scan(v, depth + 1)
      end
    end
  end
  for _, part in ipairs(treeParts) do
    for sectionName, section in pairs(part) do
      if type(section) == 'table' and not noRenameKeys[sectionName] and sectionName ~= 'nodes' then
        if sectionName == 'beams' then
          eachBeam(part, function(a, b, _, row, plain)
            if not isHookMount(a, b, plain) then scan(row, 0) end
          end)
          -- property rows may name nodes too (optional link options)
          for _, row in ipairs(section) do
            if type(row) == 'table' and row[1] == nil then scan(row, 0) end
          end
        else
          scan(section, 0)
        end
      end
    end
  end
  local reverse = {}
  for _, fr in ipairs(frameRows) do
    if not isHookMount(fr[1], fr[2], fr.mount) then
      reverse[#reverse + 1] = {fr[1], fr[2], deepcopy(fr[3])}
      import(fr[1])
      import(fr[2])
      scan(fr[3], 0) -- nodes in its options too (the third node of an LBEAM...)
    end
  end
  -- body nodes only hook mounts used: their rows in the tree get dropped on purpose
  for x, _ in pairs(hookEnds) do
    if not found[x] then anchorNames[#anchorNames + 1] = x end
  end
  table.sort(anchorNames)
  local hookList = {}
  for n, _ in pairs(hooks) do
    local p = own[n]
    hookList[#hookList + 1] = {n, p.x, p.y, p.z}
  end
  table.sort(hookList, function(x, y) return x[1] < y[1] end)

  -- the full bundle: the tree's meshes (shock tops, sway bar, subframe...) bind to node groups such
  -- as "pickup_frame" that live on the donor's body. Bring the donor body nodes of those groups that
  -- sit near the tree too, so the meshes have the same nodes to hang on as in the donor.
  -- They are marked visual (index 7): light and softly linked, they carry no load.
  local meshGroups = {}
  for _, part in ipairs(treeParts) do
    for _, row in ipairs(type(part.flexbodies) == 'table' and part.flexbodies or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'mesh' and type(row[2]) == 'table' then
        for _, g in ipairs(row[2]) do
          if type(g) == 'string' then meshGroups[g] = true end
        end
      end
    end
  end
  local function inMeshGroup(g)
    if type(g) == 'string' then return meshGroups[g] == true end
    if type(g) == 'table' then
      for _, s in ipairs(g) do if meshGroups[s] then return true end end
    end
    return false
  end
  local visual = {}
  for name, p in pairs(carNodes) do
    if not own[name] and not found[name] and inMeshGroup(p[5]) then
      local pos = vec3(p[1], p[2], p[3])
      local nearest = math.huge
      for _, op in ipairs(ownPos) do
        local d = op:squaredDistance(pos)
        if d < nearest then nearest = d end
      end
      nearest = math.sqrt(nearest)
      -- a body node that only bolted a hook down comes as a renamed mesh-only copy: the link /
      -- mount meshes still find a node of their group there, while its stiff mount beams (which
      -- name the original) stay behind instead of landing on a light mesh point
      local copyName = hookEnds[name] and ('upav_' .. name) or name
      if nearest <= 0.6 then visual[#visual + 1] = {name = copyName, p = p, d = nearest} end
    end
  end
  table.sort(visual, function(a, b) return a.d < b.d end)
  for i = 1, math.min(40, #visual) do
    local v = visual[i]
    list[#list + 1] = {v.name, v.p[1], v.p[2], v.p[3], v.p[4], v.p[5], true}
  end
  local hookEndList = {}
  for n, _ in pairs(hookEnds) do hookEndList[#hookEndList + 1] = n end
  table.sort(hookEndList)
  return list, ownPos, reverse, hookList, hookEndList, anchorNames
end

-- body nodes the car's ORIGINAL part was bolted to (strut towers, subframe mounts...): the places
-- built to carry suspension loads, so the new suspension's points get tied to these
local function collectTargetMounts(target, replaces, model)
  local names = {}
  local imports, _, _, _, hookEnds = collectImportNodes(model or target.jbeam, replaces)
  for _, n in ipairs(imports) do
    if not n[7] then names[#names + 1] = n[1] end -- load carrying points only, not mesh-only ones
  end
  -- and the body nodes whose own beams held the old part down
  for _, name in ipairs(hookEnds or {}) do names[#names + 1] = name end
  return names
end

-- node names of a part and its default sub parts (the car's part that is about to be replaced:
-- its nodes vanish, so nothing may get hooked onto them)
local function treeNodeNames(model, partName, excludeGearbox)
  local set = {}
  local ok, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not ok or not ioCtx then return set end
  local names = {partName}
  for _, n in ipairs(collectDonorNames(model, partName, excludeGearbox == true)) do names[#names + 1] = n end
  for _, name in ipairs(names) do
    local part = jbeamIO.getPart(ioCtx, name)
    for _, row in ipairs(type(part) == 'table' and type(part.nodes) == 'table' and part.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' then set[row[1]] = true end
    end
  end
  return set
end

-- donor body points that land on (or right next to) a real node of the car get hooked straight onto
-- it, like the factory part: the car's original suspension mounts within 25 cm, any body node within
-- 3 cm (the same suspension on the same car maps 1:1). Only the rest become imported + welded points.
-- Sets spec.snapMap {donorName = carName}, spec.importNodes (the rest) and spec.mountNames.
local function snapImports(target, spec, allImports, excludeNames, noSnap)
  spec.snapMap = {}
  local rest = {}
  local vd = getVData(target:getID())
  local mounts = {}
  for _, name in ipairs(spec.targetMounts or {}) do mounts[name] = true end
  local cands = {}
  for _, n in pairs(vd and vd.nodes or {}) do
    if type(n) == 'table' and type(n.name) == 'string' and n.pos and n.wheelID == nil
      and not n.name:find('^ups') and not n.name:find('^upa') and not (excludeNames and excludeNames[n.name]) then
      cands[#cands + 1] = {name = n.name, pos = vec3(n.pos), mount = mounts[n.name] == true}
    end
  end
  local Roff = eulerToQuat(spec.rot[1], spec.rot[2], spec.rot[3])
  local pivot = vec3(spec.pivot[1], spec.pivot[2], spec.pivot[3])
  local move = vec3(spec.move[1], spec.move[2], spec.move[3])
  for _, imp in ipairs(allImports) do
    local hit
    if not imp[7] and not noSnap then -- mesh-only points always come along with the bundle
      local p = vec3(imp[2], imp[3], imp[4])
      local pt = pivot + Roff * (p - pivot) + move -- where the point lands in the car's jbeam frame
      local bestMount, bestMountD, bestAny, bestAnyD = nil, 0.05, nil, 0.03
      for _, c in ipairs(cands) do
        local d = c.pos:distance(pt)
        if c.mount and d <= bestMountD then bestMount, bestMountD = c.name, d end
        if d <= bestAnyD then bestAny, bestAnyD = c.name, d end
      end
      hit = bestMount or bestAny
    end
    if hit then spec.snapMap[imp[1]] = hit else rest[#rest + 1] = imp end
  end
  spec.importNodes = rest
  spec.mountNames, spec.visualNames = {}, {}
  for _, n in ipairs(rest) do
    spec.mountNames[#spec.mountNames + 1] = n[1]
    if n[7] then spec.visualNames[#spec.visualNames + 1] = n[1] end
  end
  return tableSize(spec.snapMap), #rest
end

-- virtual frame of a suspension swap: 8 heavy own nodes, a box around the points the suspension
-- hangs on (hooks: its own nodes the donor's frame bolted down, and the imported donor body points),
-- or around the upper half of the suspension when it has few of them. In the car the 8 corners are
-- one rigid box, every hook is held by all 8, and only the box is welded to the chassis: the
-- suspension hangs on its own frame, never straight on the body.
local function addVirtualFrame(spec, ownPos, hooks)
  local pts = {}
  for _, n in ipairs(spec.importNodes or {}) do
    if not n[7] then pts[#pts + 1] = vec3(n[2], n[3], n[4]) end
  end
  for _, h in ipairs(hooks or {}) do pts[#pts + 1] = vec3(h[2], h[3], h[4]) end
  if #pts < 4 then
    local zs = {}
    for _, p in ipairs(ownPos or {}) do zs[#zs + 1] = p.z end
    table.sort(zs)
    local mid = zs[math.max(1, math.ceil(#zs / 2))]
    for _, p in ipairs(ownPos or {}) do
      if mid and p.z >= mid then pts[#pts + 1] = p end
    end
  end
  if #pts == 0 then return 0 end
  local lo, hi = vec3(pts[1]), vec3(pts[1])
  for _, p in ipairs(pts) do
    lo.x, lo.y, lo.z = math.min(lo.x, p.x), math.min(lo.y, p.y), math.min(lo.z, p.z)
    hi.x, hi.y, hi.z = math.max(hi.x, p.x), math.max(hi.y, p.y), math.max(hi.z, p.z)
  end
  local c = (lo + hi) * 0.5
  -- 10 cm outside the points, so no hook sits on a face of the box
  local hx = math.max(0.3, (hi.x - lo.x) * 0.5 + 0.1)
  local hy = math.max(0.3, (hi.y - lo.y) * 0.5 + 0.1)
  local hz = math.max(0.2, (hi.z - lo.z) * 0.5 + 0.1)
  spec.importNodes = spec.importNodes or {}
  spec.mountNames = spec.mountNames or {}
  spec.frameNames = {}
  local i = 0
  for _, sx in ipairs({-1, 1}) do
    for _, sy in ipairs({-1, 1}) do
      for _, sz in ipairs({-1, 1}) do
        i = i + 1
        local name = 'upvf' .. i
        spec.importNodes[#spec.importNodes + 1] = {name, c.x + sx * hx, c.y + sy * hy, c.z + sz * hz, 12, ''}
        spec.mountNames[#spec.mountNames + 1] = name
        spec.frameNames[#spec.frameNames + 1] = name
      end
    end
  end
  return i
end

-- everything a suspension swap needs from the donor: its body points (all imported, none snapped
-- onto the car's nodes) and the virtual frame they hang on
local function prepareSuspensionBundle(target, spec)
  -- an added axle has no part of its own to replace: it is welded around the car's rear suspension mounts
  local mountRef = spec.replaces or spec.mountRef
  -- inside a swapped-in subframe the replaced part is the subframe donor's: its mounts are that
  -- donor's nodes, in the car under the subframe swap's names
  local outer = type(spec.inside) == 'string' and getPartSwap(target:getID(), spec.inside) or nil
  spec.targetMounts = mountRef and collectTargetMounts(target, mountRef, outer and outer.model) or {}
  if outer then
    local p = partSwapPrefix(spec.inside)
    for i, name in ipairs(spec.targetMounts) do spec.targetMounts[i] = p .. name end
    log('I', logTag, string.format('suspension swap inside the swapped-in %s (%s): %d of its mount points to hang on',
      spec.inside, tostring(outer.part), #spec.targetMounts))
  end
  local imports, ownPos, frameBeams, hooks, _, anchorNames = collectImportNodes(spec.model, spec.part)
  spec.frameBeams = frameBeams
  spec.anchorNames = anchorNames -- mount rows on these get dropped on purpose
  spec.hookNames = {}
  for _, h in ipairs(hooks or {}) do spec.hookNames[#spec.hookNames + 1] = h[1] end
  local _, imported = snapImports(target, spec, imports, spec.replaces and treeNodeNames(target.jbeam, spec.replaces) or {}, true)
  local frame = addVirtualFrame(spec, ownPos, hooks)
  log('I', logTag, string.format('suspension swap: %d hooks, %d donor body points imported, virtual frame of %d nodes, %d working frame beams brought along',
    #spec.hookNames, imported, frame, #(frameBeams or {})))
  return imported + #spec.hookNames, frame
end

-- would the donor's wheel shafts find the devices they hang on in this car?
local function donorWheelsDrivable(vehId, model, partName, replaces)
  local ok, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not ok then return true end
  local names = {partName}
  for _, n in ipairs(collectDonorNames(model, partName, false)) do names[#names + 1] = n end
  local defined, needs = {}, {}
  for _, name in ipairs(names) do
    local part = jbeamIO.getPart(ioCtx, name)
    for _, row in ipairs(type(part) == 'table' and type(part.powertrain) == 'table' and part.powertrain or {}) do
      if type(row) == 'table' and type(row[2]) == 'string' and row[1] ~= 'type' then
        defined[row[2]] = true
        if type(row[3]) == 'string' then needs[#needs + 1] = row[3] end
      end
    end
  end
  -- the car's devices, without the ones that go away with the replaced part (a live axle's own
  -- differential and half shafts, the old suspension's drive shafts...)
  local removed = {}
  local d = core_vehicle_manager.getVehicleData(vehId)
  local oldNode = replaces and findTreeNode(d and d.config and d.config.partsTree, function(n) return n.chosenPartName == replaces end)
  local carCtx = oldNode and vehicleIoCtx(vehId)
  local function rec(node)
    local part = carCtx and type(node.chosenPartName) == 'string' and node.chosenPartName ~= '' and jbeamIO.getPart(carCtx, node.chosenPartName)
    for _, row in ipairs(type(part) == 'table' and type(part.powertrain) == 'table' and part.powertrain or {}) do
      if type(row) == 'table' and type(row[2]) == 'string' and row[1] ~= 'type' then removed[row[2]] = true end
    end
    for _, c in pairs(node.children or {}) do rec(c) end
  end
  if oldNode then rec(oldNode) end
  local carDevices = {}
  local vd = getVData(vehId)
  for _, dev in pairs(vd and vd.powertrain or {}) do
    if type(dev) == 'table' and type(dev.name) == 'string' and not removed[dev.name] then carDevices[dev.name] = true end
  end
  for _, input in ipairs(needs) do
    if not defined[input] and input ~= 'dummy' and not carDevices[input] then return false, input end
  end
  return true
end

local function respawnWithPartSwap(target, kind, spec, replaces, drivetrain)
  return respawnWithConfig(target, function(cfg)
    cfg.partAttacher.partSwaps = type(cfg.partAttacher.partSwaps) == 'table' and cfg.partAttacher.partSwaps or {}
    local swaps = cfg.partAttacher.partSwaps
    local old = swaps[kind]
    swaps[kind] = spec
    local alias = partSwapAlias(kind)
    -- (an added axle replaces nothing: only its own slot is looked for, emptied when it goes)
    local node = findTreeNode(cfg.partsTree, function(n) return (replaces ~= nil and n.chosenPartName == replaces) or n.chosenPartName == alias end)
    -- the same subframe only moved / turned: its tree stays, a suspension swapped into it too
    local same = node ~= nil and spec ~= nil and type(old) == 'table' and swapKinds[kind] and swapKinds[kind].subframe
      and old.part == spec.part and old.model == spec.model and node.chosenPartName == alias
    if node then
      -- struts, wheels... of the old part don't fit the new one: each part keeps its own Parts menu
      -- choices (S.swapTreeChildren) - the car's own come back when the swap goes, the swapped-in
      -- part's come back with it from its preview (Move)
      if same then
        spec.origTree = spec.origTree or old.origTree
        spec.subTree = nil
      else
        S.swapTreeChildren(node, spec, old, alias)
      end
      node.chosenPartName = spec and alias or (replaces or '')
    end
    if spec then spec.subTree = nil end
    if not same then
      -- a swap that went into this kind's old tree goes with it
      for k2, s2 in pairs(swaps) do
        if type(s2) == 'table' and s2.inside == kind then
          swaps[k2] = nil
          log('I', logTag, string.format('part swap %s went with the %s it was in', k2, kind))
        end
      end
    end
    if next(swaps) == nil then cfg.partAttacher.partSwaps = nil end
    if drivetrain then cfg.partAttacher.drivetrain = drivetrain end
  end)
end

local deleteEntry -- forward

local drivetrainSpecFromUI -- forward

-- engine swap version 2: the engine tree gets unique names (no more donor nodes overwriting the
-- car's body nodes), and the donor body points its mounts hang on come along (snapped onto the car
-- where they coincide, otherwise imported and welded to the car's original engine mounts)
local function prepareEngineBundle(target, spec)
  spec.version = 2
  local excludeGearbox = spec.keepTransmission ~= false
  spec.targetMounts = collectTargetMounts(target, spec.replaces)
  -- nothing may get hooked onto nodes that vanish or get renamed: the car's old engine tree, and the
  -- donor engine tree (an older swap of it may be in the car right now under its plain names)
  local exclude = treeNodeNames(target.jbeam, spec.replaces, excludeGearbox)
  for name, _ in pairs(treeNodeNames(spec.model, spec.part, excludeGearbox)) do exclude[name] = true end
  local snapped, imported = snapImports(target, spec, collectImportNodes(spec.model, spec.part, excludeGearbox), exclude)
  log('I', logTag, string.format('engine swap bundle: %d mount points snapped onto the car, %d imported', snapped, imported))
end

-- average spring rate (N/m), damping and sway bar stiffness of a donor suspension, straight from its
-- jbeam (default sub parts, $variables at their default values)
local function donorSuspensionRates(model, partName)
  local ok, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not ok or not ioCtx then return nil end
  local names = {partName}
  for _, n in ipairs(collectDonorNames(model, partName, false)) do names[#names + 1] = n end
  local parts, defaults = {}, {}
  for _, name in ipairs(names) do
    local part = jbeamIO.getPart(ioCtx, name)
    if type(part) == 'table' then
      parts[#parts + 1] = part
      for i, row in ipairs(type(part.variables) == 'table' and part.variables or {}) do
        if i > 1 and type(row) == 'table' and type(row[1]) == 'string' and type(row[5]) == 'number' then defaults[row[1]] = row[5] end
      end
    end
  end
  local function num(v)
    if type(v) == 'number' then return v end
    if type(v) == 'string' and v:sub(1, 1) == '$' and v:sub(2, 2) ~= '=' then return defaults[v] end
    return nil
  end
  local springSum, springN, dampSum, dampN, barSum, barN = 0, 0, 0, 0, 0, 0
  for _, part in ipairs(parts) do
    local props = {}
    for _, row in ipairs(type(part.beams) == 'table' and part.beams or {}) do
      if type(row) == 'table' then
        if row[1] == nil then
          for k, v in pairs(row) do props[k] = v end
        elseif type(row[1]) == 'string' and type(row[2]) == 'string' and not row[1]:find(':', 1, true) then
          local o = {}
          for k, v in pairs(props) do o[k] = v end
          for _, x in ipairs(row) do
            if type(x) == 'table' then for k, v in pairs(x) do o[k] = v end end
          end
          if type(o.beamType) == 'string' and o.beamType:find('BOUNDED', 1, true) then
            local k, c = num(o.beamSpring), num(o.beamDamp)
            if k and k > 0 and k < 1000000 then
              springSum, springN = springSum + k, springN + 1
            elseif k == 0 and c and c > 0 then
              dampSum, dampN = dampSum + c, dampN + 1
            end
          end
        end
      end
    end
    local barProps = {}
    for _, row in ipairs(type(part.torsionbars) == 'table' and part.torsionbars or {}) do
      if type(row) == 'table' then
        if row[1] == nil then
          for k, v in pairs(row) do barProps[k] = v end
        elseif type(row[1]) == 'string' and not row[1]:find(':', 1, true) then
          local spring = num(barProps.spring)
          for _, x in ipairs(row) do
            if type(x) == 'table' and x.spring ~= nil then spring = num(x.spring) end
          end
          if spring and spring > 0 then barSum, barN = barSum + spring, barN + 1 end
        end
      end
    end
  end
  return {
    spring = springN > 0 and springSum / springN or nil,
    damp = dampN > 0 and dampSum / dampN or nil,
    sway = barN > 0 and barSum / barN or nil,
    model = model, part = partName,
  }
end

local function swapPart(e, target)
  local kind = e.kind
  local added = e.added or (swapKinds[kind] and swapKinds[kind].added)
  local replaces = not added and (e.replaces or getTargetSuspension(target:getID(), kind)) or nil
  if not replaces and not added then msg('Nerasta masinos detale, kuria butu galima pakeisti.', 6) return end
  local off = offsetVec(e)
  local spec = {
    model = e.model,
    part = e.partName,
    replaces = replaces,
    version = 15,
    move = {off.x, off.y, off.z},
    rot = {e.rot[1][0], e.rot[2][0], e.rot[3][0]},
    pivot = {e.pivot.x, e.pivot.y, e.pivot.z},
    -- its size (the one the preview was built at): the suspension grows / shrinks, its wheels don't
    scale = S.scaleValue(e.builtScale[1], e.builtScale[2], e.builtScale[3]),
    maxGap = S.maxGapPtr[0],
    strength = S.unbreakablePtr[0] and -1 or math.max(1000, S.strengthPtr[0]),
    added = added or nil,
    mountRef = added and (e.mountRef or getTargetSuspension(target:getID(), swapKinds[kind].front and 'susp_F' or 'susp_R')) or nil,
    -- a suspension going into a swapped-in subframe: welded onto that subframe
    inside = not added and not swapKinds[kind].subframe and S.swapHolding(target:getID(), replaces, kind) or nil,
    -- the sub parts ticked off in the preview's "comes with" list (S.dropSwapBranches)
    skip = type(e.skip) == 'table' and deepcopy(e.skip) or nil,
    -- a front suspension used at the rear (the rear one, or an added rear axle): its wheels become
    -- rear wheels, its steering is locked
    asRear = (e.asRear and not (added and swapKinds[kind].front)) or nil,
    -- its Parts menu choices (wheels...) when it came off the car (Move), back on it
    subTree = type(e.subTree) == 'table' and deepcopy(e.subTree) or nil,
    perAxis = e.perAxisPtr[0] or nil,
  }
  local imported, frame = prepareSuspensionBundle(target, spec)
  local drivetrain
  local current = getPA(target:getID()).drivetrain
  if added then
    -- its own drivetrain devices stay out: the universal drivetrain drives it (the rear axles with
    -- inter-axle differentials between them; a second front axle with the front one)
    if not (type(current) == 'table' and current.enabled) then
      drivetrain = drivetrainSpecFromUI()
      if swapKinds[kind].front then
        msg(string.format('%s: ijungtos universalios pavaros (%s).', swapKinds[kind].label, drivetrain.layout), 8)
      else
        if drivetrain.layout == 'FWD' then drivetrain.layout = 'AWD' end
        if kind == 'susp_R2' then
          msg(string.format('Antra galine asis varoma universaliomis pavaromis (%s).', drivetrain.layout), 8)
        else
          msg(string.format('%s: ijungtos universalios pavaros (%s).', swapKinds[kind].label, drivetrain.layout), 8)
        end
      end
    end
  else
    local drivable, missing = donorWheelsDrivable(target:getID(), e.model, e.partName, replaces)
    if not drivable and S.autoDrivetrainPtr[0] and not (type(current) == 'table' and current.enabled) then
      drivetrain = drivetrainSpecFromUI()
      msg(string.format('Naujos pakabos velenai iesko "%s" - ijungiamos universalios pavaros (%s).', tostring(missing), drivetrain.layout), 8)
    end
    -- a mid-engined donor's subframe comes without its engine branch (S.dropSubframeEngine)
    if swapKinds[kind].subframe and not drivetrain and not (type(current) == 'table' and current.enabled)
      and S.donorTreeHasEngine(e.model, e.partName) then
      drivetrain = drivetrainSpecFromUI()
      msg(string.format('Donoro subframe variklis nededamas - naujus ratus suka tavo variklis per universalias pavaras (%s).', drivetrain.layout), 8)
    end
    -- a front suspension at the rear brings a front differential that would hang on the car's front
    -- drive: the universal drivetrain builds the drive from the wheels' real places instead
    if spec.asRear and not drivetrain and not (type(current) == 'table' and current.enabled) then
      drivetrain = drivetrainSpecFromUI()
      if drivetrain.layout == 'FWD' then drivetrain.layout = 'AWD' end
      msg(string.format('Priekine pakaba kaip galine: ijungtos universalios pavaros (%s).', drivetrain.layout), 8)
    end
  end
  deleteEntry(e)
  if respawnWithPartSwap(target, kind, spec, replaces, drivetrain) then
    msg(string.format('%s: %s -> %s (virtualus remas: %d tasku + %d donoro remo tasku)', swapKinds[kind].label, tostring(replaces or '+'), tostring(e.partName), frame, imported), 6)
  end
end

-- engine swap v4 (logic swap): the car keeps its own engine block physics; the donor's engine base
-- data, sounds and block mesh go into the car's engine part, and its tuning slots (ECU, internals,
-- intake / turbo...) replace the car's, so the donor engine can be tuned in the normal parts menu.
-- Nothing physical changes, so nothing can break or fly off.
local function swapEngine(e, target)
  local replaces = e.replaces or getTargetEngine(target:getID())
  if not replaces then msg('Si masina neturi vidaus degimo variklio, kuri butu galima pakeisti.', 6) return end
  local data = captureEngineData(getVData(e.id)) -- only for the power shown in the message
  local off = offsetVec(e)
  local spec = {
    model = e.model,
    part = e.partName,
    replaces = replaces,
    version = 4,
    mode = 'logic',
    meshSwap = S.engineMeshPtr[0],
    move = {off.x, off.y, off.z},
    rot = {e.rot[1][0], e.rot[2][0], e.rot[3][0]},
    pivot = {e.pivot.x, e.pivot.y, e.pivot.z},
    -- its size (the one the preview was built at): only the model, the physics stay the car's block
    scale = S.scaleValue(e.builtScale[1], e.builtScale[2], e.builtScale[3]),
    -- power by size (S.enginePowerFactor): on unless switched off
    scalePower = not ((e.scalePowerPtr and not e.scalePowerPtr[0]) or (not e.scalePowerPtr and e.scalePower == false)),
    perAxis = e.perAxisPtr[0] or nil,
  }
  local info = data and engineInfo(data) or {}
  deleteEntry(e)
  if respawnWithSwap(target, spec, replaces) then
    msg(string.format('Engine swap: %s -> %s (~%d kW bazine kreive)', tostring(replaces), tostring(e.partName), math.floor((info.kw or 0) * S.enginePowerFactor(spec) + 0.5)), 6)
  end
end

drivetrainSpecFromUI = function()
  return {
    enabled = true,
    layout = layouts[S.dtLayoutPtr[0] + 1],
    diffType = diffTypes[S.dtDiffPtr[0] + 1],
    centerType = diffTypes[S.dtCenterPtr[0] + 1],
    frontSplit = S.dtSplitPtr[0],
    finalDrive = S.dtFinalPtr[0],
    lockerF = S.dtLockFPtr[0] or nil,
    lockerR = S.dtLockRPtr[0] or nil,
    lockerC = S.dtLockCPtr[0] or nil,
    partTime = S.dtPartTimePtr[0] or nil,
    lowRange = S.dtLowRangePtr[0] or nil,
    lowRatio = S.dtLowRatioPtr[0],
  }
end

local function swapGearbox(e, target)
  local replaces = e.replaces or getTargetGearbox(target:getID())
  if not replaces then msg('Nerasta masinos pavaru deze, kuria butu galima pakeisti.', 6) return end
  local off = offsetVec(e)
  local spec = {
    model = e.model,
    part = e.partName,
    replaces = replaces,
    move = {off.x, off.y, off.z},
    rot = {e.rot[1][0], e.rot[2][0], e.rot[3][0]},
    pivot = {e.pivot.x, e.pivot.y, e.pivot.z},
    welds = math.max(1, S.maxWeldsPtr[0]),
    maxGap = S.maxGapPtr[0],
    strength = S.unbreakablePtr[0] and -1 or math.max(1000, S.strengthPtr[0]),
    -- its size (the one the preview was built at): the gearbox tree grows / shrinks (S.scaleGearboxTree)
    scale = S.scaleValue(e.builtScale[1], e.builtScale[2], e.builtScale[3]),
    -- its Parts menu choices when it came off the car (Move), back on it
    subTree = type(e.subTree) == 'table' and deepcopy(e.subTree) or nil,
    perAxis = e.perAxisPtr[0] or nil,
  }
  local useDrivetrain = S.autoDrivetrainPtr[0]
  deleteEntry(e)
  local ok = respawnWithConfig(target, function(cfg)
    local old = cfg.partAttacher.gearboxSwap
    cfg.partAttacher.gearboxSwap = spec
    local node = findTreeNode(cfg.partsTree, treeNodeIsGearbox(replaces))
    if node then
      S.swapTreeChildren(node, spec, old, gearboxAlias)
      node.chosenPartName = gearboxAlias
    end
    if useDrivetrain then cfg.partAttacher.drivetrain = drivetrainSpecFromUI() end
  end)
  if ok then msg(string.format('Gearbox swap: %s -> %s', tostring(replaces), tostring(e.partName)), 6) end
end

local function mergeIntoTarget(e)
  local ghost, target = getVeh(e.id), getVeh(e.targetId)
  if not ghost or not target then msg('Nerasta detale arba masina.') return end
  if e.mode == 'engine' then return swapEngine(e, target) end
  if e.mode == 'gearbox' then return swapGearbox(e, target) end
  if e.mode == 'partswap' then return swapPart(e, target) end
  local meshOnly = e.mode == 'meshonly'

  local nearest, inReach = measureGap(e, ghost, target)
  if inReach == 0 and not meshOnly then -- a mesh only part just follows the body, from any distance
    msg(string.format('Per toli nuo masinos: artimiausias tarpas %.2f m (leidziama %.2f m). Priartink detale arba padidink "Maks. tarpas".', nearest, S.maxGapPtr[0]), 8)
    return
  end

  local off = offsetVec(e)
  local extras = deepcopy(getExtras(e.targetId))
  -- a front end: the car's own front parts come off (kept in the extra, back when it is removed)
  local frontEnd = e.frontEnd and deepcopy(e.frontEnd) or nil
  local replaced
  if frontEnd then
    frontEnd.replaced = nil
    if frontEnd.removeOwn then
      replaced = S.targetFrontParts(target)
      frontEnd.replaced = #replaced > 0 and replaced or nil
    end
  end
  table.insert(extras, {
    model = e.model,
    part = e.partName,
    move = {off.x, off.y, off.z},
    rot = {e.rot[1][0], e.rot[2][0], e.rot[3][0]},
    pivot = {e.pivot.x, e.pivot.y, e.pivot.z},
    scale = S.scaleValue(e.builtScale[1], e.builtScale[2], e.builtScale[3]),
    welds = math.max(1, S.maxWeldsPtr[0]),
    maxGap = S.maxGapPtr[0],
    strength = S.unbreakablePtr[0] and -1 or math.max(1000, S.strengthPtr[0]),
    noCollision = S.noCollisionPtr[0] or nil,
    meshOnly = meshOnly or nil,
    meshNodes = meshOnly and e.meshNodes or nil,
    frontEnd = frontEnd,
    skin = e.skin,
    noLogic = (e.noLogic and not meshOnly) or nil,
    -- a second engine: its torque joins the car's engine (S.applyEngine2); with physics only
    engine2 = (e.engine2 and not meshOnly) or nil,
    -- its sub parts ticked off in the "comes with" list (S.skipSubPart): a frame without its body...
    skip = (not meshOnly and not frontEnd and type(e.skip) == 'table' and #e.skip > 0) and deepcopy(e.skip) or nil,
    -- cut in its preview (S.cutPreview): only what was left of it
    cut = (not frontEnd and type(e.cut) == 'table') and deepcopy(e.cut) or nil,
    -- its Parts menu choices when it came off the car (Move): back under its slot (respawnWithExtras)
    subTree = (not meshOnly and type(e.subTree) == 'table') and deepcopy(e.subTree) or nil,
    -- sized per axis (kept for Move / Copy, also at 1 / 1 / 1)
    perAxis = e.perAxisPtr[0] or nil,
  })
  -- a resized second engine's "power by size" switched off (S.enginePowerFactor: nil = on)
  if e.engine2 and ((e.scalePowerPtr and not e.scalePowerPtr[0]) or (not e.scalePowerPtr and e.scalePower == false)) then
    extras[#extras].scalePower = false
  end

  deleteEntry(e)
  local also = replaced and #replaced > 0 and function(cfg) S.setTreeParts(cfg, replaced, '') end or nil
  if respawnWithExtras(target, extras, also) then
    if frontEnd and frontEnd.body then
      msg(string.format('Kebulas is %s idiegtas (%d detales).', tostring(e.model), #frontEnd.parts), 6)
    elseif frontEnd then
      msg(string.format('Priekis is %s idiegtas (%d detales, %d savu nuimta).', tostring(e.model), #frontEnd.parts, replaced and #replaced or 0), 6)
    else
      msg(string.format('Detale %s idiegta i masina (%d tasku arti kebulo).', e.partName, inReach), 5)
    end
  end
end

local function removeExtra(target, index)
  local extras = deepcopy(getExtras(target:getID()))
  local ex = extras[index]
  if not ex then return end
  table.remove(extras, index)
  -- a front end gives the car its own front parts back
  local back = type(ex.frontEnd) == 'table' and type(ex.frontEnd.replaced) == 'table' and ex.frontEnd.replaced or nil
  respawnWithExtras(target, extras, back and function(cfg) S.setTreeParts(cfg, back, nil) end or nil)
end

--------------------------------------------------------------------------------
-- spawning the ghost
--------------------------------------------------------------------------------

-- preset: {move, rot, pivot?, mode?, replaces?} (an engine swap ghost or a part taken off the car)
local function registerEntry(id, partName, model, target, preset)
  if entries[id] then return entries[id] end
  pendingSpawn = nil
  local e = {
    id = id,
    partName = partName,
    model = model,
    state = 'loading',
    stateTimer = 0,
    hold = true,
    placeOnRoof = preset == nil or (preset.mode == 'meshonly' and preset.move == nil),
    mode = preset and preset.mode or 'part',
    meshNodes = preset and preset.meshNodes,
    replaces = preset and preset.replaces,
    kind = preset and preset.kind,
    added = preset and preset.added,
    asRear = preset and preset.asRear or nil,
    mountRef = preset and preset.mountRef,
    -- where the car's own engine / gearbox sits (a resized preview built again keeps it)
    presetMove = preset and (preset.home or preset.move),
    -- an engine preview's "power by size" (S.enginePowerFactor); nil = on
    scalePower = preset and preset.scalePower,
    autoMove = preset and preset.auto and preset.move,
    off = {im.FloatPtr(0), im.FloatPtr(0), im.FloatPtr(0)},
    rot = {im.FloatPtr(0), im.FloatPtr(0), im.FloatPtr(0)},
    frontEnd = preset and type(preset.frontEnd) == 'table' and preset.frontEnd or nil,
    skin = preset and type(preset.skin) == 'string' and preset.skin or nil,
    noLogic = preset and preset.noLogic == true or nil, -- an installed "no logic" part taken off keeps it
    engine2 = preset and preset.engine2 == true or nil, -- a second engine (S.spawnEngine2Ghost)
    -- sub parts ticked off in its "comes with" list (part names; S.drawSubParts)
    skip = preset and type(preset.skip) == 'table' and deepcopy(preset.skip) or nil,
    -- its own cut (S.cutPreview; an installed cut part taken off keeps it)
    cut = preset and type(preset.cut) == 'table' and deepcopy(preset.cut) or nil,
    -- a mirrored copy's cut, made once the preview is up (S.spawnMirror, S.tickPendingCuts)
    pendingCut = preset and type(preset.pendingCut) == 'table' and deepcopy(preset.pendingCut) or nil,
    -- the Parts menu choices under it (wheels, tyres...) when it came off the car (Move): back on it
    -- when attached (S.treeChildren)
    subTree = preset and type(preset.subTree) == 'table' and deepcopy(preset.subTree) or nil,
    -- size: the factors the preview was built with ({x, y, z}; only those get attached) and the
    -- sliders (one for all axes, or one per axis)
    builtScale = preset and S.extraScale(preset) and {S.scaleAxes(preset.scale)} or {1, 1, 1},
  }
  local b = e.builtScale
  e.scale = im.FloatPtr(b[1])
  e.scaleAxis = {im.FloatPtr(b[1]), im.FloatPtr(b[2]), im.FloatPtr(b[3])}
  -- one slider per axis: when they differ, or when the player chose so (kept at 1 / 1 / 1 too: going
  -- from 0.8 to 1.1 across 1.0 switched back to the one slider)
  e.perAxisPtr = im.BoolPtr((preset and preset.perAxis == true) or math.abs(b[1] - b[2]) > 1e-4 or math.abs(b[2] - b[3]) > 1e-4)
  if preset then
    for i = 1, 3 do
      e.off[i][0] = preset.move and preset.move[i] or 0
      e.rot[i][0] = preset.rot and preset.rot[i] or 0
    end
    if preset.pivot then e.pivot = vec3(preset.pivot[1], preset.pivot[2], preset.pivot[3]) end
  end
  if not (target and setupTarget(e, target)) then
    msg('Nepavyko nuskaityti masinos mazgu (nodes).')
  end
  entries[id] = e
  selectedEntryId = id
  S.tabRequest = 'part' -- the window shows the tab with the new preview's position (e.g. after Move in Installed)
  return e
end

-- a part's own sub parts (its slots' default parts) for the "comes with" list: {part, desc, engine}
S.subListCache = {}
S.subPartList = function(model, partName)
  local key = tostring(model) .. '|' .. tostring(partName)
  if S.subListCache[key] then return S.subListCache[key] end
  local list = {}
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  local okP, part = false, nil
  if okCtx and ioCtx then okP, part = pcall(origGetPart, ioCtx, partName) end
  for _, s in ipairs(okP and type(part) == 'table' and (part.slots2 or part.slots) or {}) do
    if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' then
      local okC, child = pcall(origGetPart, ioCtx, s.default)
      local desc = type(s.description) == 'string' and s.description ~= '' and s.description or tostring(s.name or s.type or s.default)
      list[#list + 1] = {part = s.default, desc = desc, engine = okC and S.isEngineDevicePart(child) or false}
    end
  end
  S.subListCache[key] = list
  return list
end

-- a subframe's list starts with the donor's engine ticked off
S.defaultSubframeSkip = function(model, partName)
  local skip = {}
  for _, s in ipairs(S.subPartList(model, partName)) do
    if s.engine then skip[#skip + 1] = s.part end
  end
  return skip
end

-- the preview's "comes with" list: its sub parts, each ticked on / off (a ticked off one comes empty,
-- with everything below it). Changes show after "Update the preview" (the preview is built again);
-- attaching uses the list as it is. Returns true when the preview was rebuilt (e is gone).
S.drawSubParts = function(e)
  local isSwap = e.mode == 'partswap'
  if not ((e.mode == 'part' and not e.frontEnd) or isSwap) then return false end
  local list = S.subPartList(e.model, e.partName)
  if #list == 0 then return false end
  local off = {}
  for _, n in ipairs(e.skip or {}) do off[n] = true end
  local on = 0
  for _, s in ipairs(list) do if not off[s.part] then on = on + 1 end end
  local isSub = isSwap and swapKinds[e.kind] and swapKinds[e.kind].subframe
  -- the header line: the list (folded), and its All / None / Update buttons, seen without opening it
  local open = im.TreeNode1(string.format('Kartu su (%d is %d)##subparts%d', on, #list, e.id))
  if im.IsItemHovered() then im.SetTooltip('Nuimk varnele nuo to, ko nereikia: ta detale ir viskas po ja neatvaziuoja nei perziuroje, nei masinoje.') end
  im.SameLine()
  if im.SmallButton('Visi##suball' .. e.id) then e.skip, e.skipDirty = {}, true end
  im.SameLine()
  if im.SmallButton('Jokiu##subnone' .. e.id) then
    e.skip = {}
    for _, s in ipairs(list) do e.skip[#e.skip + 1] = s.part end
    e.skipDirty = true
  end
  if im.IsItemHovered() then im.SetTooltip('Tik pati detale, be jos sub-detaliu (pvz. remas be kebulo, variklio ir pakabos).') end
  local rebuild = false
  if e.skipDirty then
    im.SameLine()
    rebuild = S.primaryButton('Atnaujinti perziura##sub' .. e.id, im.ImVec2(0, 0))
  end
  if open then
    for i, s in ipairs(list) do
      local ptr = im.BoolPtr(not off[s.part])
      if im.Checkbox(s.desc .. '##sub' .. e.id .. '_' .. i, ptr) then
        local new = {}
        for _, n in ipairs(e.skip or {}) do
          if n ~= s.part then new[#new + 1] = n end
        end
        if not ptr[0] then new[#new + 1] = s.part end
        e.skip, e.skipDirty = new, true
      end
      if im.IsItemHovered() then im.SetTooltip(s.part) end
      if s.engine and isSub then
        im.SameLine()
        imText('(variklis - be logikos)')
        if im.IsItemHovered() then im.SetTooltip('Pazymetas donoro variklis atvaziuoja tik kaip detale (modelis ir svoris, neveikia) - masina vis tiek suka tavo variklis.') end
      end
    end
    im.TreePop()
  end
  if rebuild then
    e.skipDirty = nil
    S.respawnGhost(e, nil)
    return true
  end
  return false
end

local function spawnGhost(model, partName, target, preset)
  -- a suspension alone has nothing to hang on (its frame is not there): the preview gets glued rigid
  -- (a front end too: its pieces - bumper, fenders, hood - would fall apart)
  local frontEnd = type(preset) == 'table' and type(preset.frontEnd) == 'table' and preset.frontEnd or nil
  local config = {mainPartName = partName, partAttacher = {ghost = true, model = model, rigid = (type(preset) == 'table' and preset.mode == 'partswap') or frontEnd ~= nil, frontEnd = frontEnd}}
  -- a donor livery on the preview's meshes (S.applyPartSkins)
  config.partAttacher.skin = type(preset) == 'table' and type(preset.skin) == 'string' and preset.skin or nil
  if type(preset) == 'table' and preset.mode == 'meshonly' then config.partAttacher.meshOnly = {nodes = preset.meshNodes} end
  -- its "comes with" list: a subframe starts without the donor's engine (it would not run there)
  if type(preset) == 'table' and preset.mode == 'partswap' and preset.skip == nil and swapKinds[preset.kind] and swapKinds[preset.kind].subframe then
    preset.skip = S.defaultSubframeSkip(model, partName)
  end
  if type(preset) == 'table' and preset.mode ~= 'meshonly' and type(preset.skip) == 'table' and #preset.skip > 0 then
    config.partAttacher.skip = deepcopy(preset.skip)
  end
  -- its own cut (S.cutPreview): applied to the whole preview (the ghost is the part)
  if type(preset) == 'table' and type(preset.cut) == 'table' and not frontEnd then
    config.partAttacher.partCut = deepcopy(preset.cut)
  end
  -- a scaled part: the preview is built at that size (around the pivot the part keeps); a scaled
  -- suspension without its wheels growing (S.scaleSwapTree)
  if type(preset) == 'table' and preset.mode == 'partswap' then
    config.partAttacher.swapScale = S.extraScale(preset) or nil
  else
    config.partAttacher.scale = type(preset) == 'table' and S.extraScale(preset) or nil
  end
  -- only the engine preview keeps its powertrain (its data feeds the swap message)
  if type(preset) == 'table' and preset.mode == 'engine' then config.partAttacher.keepPowertrain = true end
  if S.copyPaintPtr[0] then
    local td = core_vehicle_manager.getVehicleData(target:getID())
    if td and td.config and td.config.paints then config.paints = deepcopy(td.config.paints) end
  end

  -- onVehicleSpawned picks the ghost up too, in case spawnNewVehicle doesn't return it
  pendingSpawn = {partName = partName, model = model, targetId = target:getID(), time = os.clock(), preset = preset}

  -- safeSpawn off: the safe spawn search drops the part on the ground and returns nil
  local spawnPos = vec3(target:getPosition()) + vec3(0, 0, 4)
  local veh = core_vehicles.spawnNewVehicle(model, {config = config, pos = spawnPos, autoEnterVehicle = false, safeSpawn = false})
  if veh and type(veh) ~= 'boolean' and veh.getID then
    registerEntry(veh:getID(), partName, model, target, preset)
  end
end

-- ghost of a donor engine, placed where the car's engine sits (block centroids matched)
local function spawnEngineGhost(model, enginePart, target)
  local replaces = getTargetEngine(target:getID())
  if not replaces then msg('Si masina neturi vidaus degimo variklio, kuri butu galima pakeisti.', 6) return end
  local tc = rawNodeCentroid(target.jbeam, replaces)
  local dc = rawNodeCentroid(model, enginePart)
  local move = (tc and dc) and (tc - dc) or vec3()
  spawnGhost(model, enginePart, target, {mode = 'engine', replaces = replaces, move = {move.x, move.y, move.z}, rot = {0, 0, 0}})
end

-- a second engine: a preview of the donor engine as an added part with physics (S.prepareEngine2Part,
-- S.applyEngine2), where the car's engine sits, raised above the hood to be moved where it goes
S.spawnEngine2Ghost = function(model, enginePart, target)
  local own = getTargetEngine(target:getID())
  local tc = own and rawNodeCentroid(target.jbeam, own)
  local dc = rawNodeCentroid(model, enginePart)
  local move = (tc and dc) and (tc - dc + vec3(0, 0, 0.6)) or vec3(0, 0, 0.6)
  spawnGhost(model, enginePart, target, {mode = 'part', engine2 = true, move = {move.x, move.y, move.z}, rot = {0, 0, 0}})
  msg('Antras variklis: pastumk ji i vieta ir PRITVIRTINK. Jo sukimo momentas prisides prie tavo variklio.', 8)
end

-- ghost of a donor gearbox, placed where the car's gearbox sits
local function spawnGearboxGhost(model, gearboxPart, target)
  local replaces = getTargetGearbox(target:getID())
  if not replaces then msg('Nerasta masinos pavaru deze, kuria butu galima pakeisti.', 6) return end
  local pa = getPA(target:getID())
  -- the car's current gearbox may itself come from a donor model (engine swap without keeping it)
  local tc = rawNodeCentroid(target.jbeam, replaces)
  if not tc and type(pa.engineSwap) == 'table' then tc = rawNodeCentroid(pa.engineSwap.model, replaces) end
  local dc = rawNodeCentroid(model, gearboxPart)
  local move = (tc and dc) and (tc - dc) or vec3()
  spawnGhost(model, gearboxPart, target, {mode = 'gearbox', replaces = replaces, move = {move.x, move.y, move.z}, rot = {0, 0, 0}})
end

-- ghost of a donor suspension, placed where the car's suspension on that side sits
-- asRear: a front suspension going to the rear (kind susp_R), placed where the car's rear one is
local function spawnPartSwapGhost(model, partName, target, kind, asRear)
  if swapKinds[kind] and swapKinds[kind].added then
    -- an added axle: its preview goes 1.3 m behind the car's rear suspension per axle (the third
    -- 2.6 m...), a second front axle 1.3 m behind the car's front one (a twin steer truck)
    local k = swapKinds[kind]
    local ref = getTargetSuspension(target:getID(), k.front and 'susp_F' or 'susp_R')
    local ioCtx = vehicleIoCtx(target:getID())
    local tc = ref and ioCtx and partNodeCentroid(jbeamIO.getPart(ioCtx, ref))
    local dc = rawNodeCentroid(model, partName)
    local behind = k.front and 1.3 or 1.3 * ((k.rear or 2) - 1)
    local move = (tc and dc) and (tc + vec3(0, behind, 0) - dc) or vec3()
    return spawnGhost(model, partName, target, {mode = 'partswap', kind = kind, added = true, mountRef = ref, move = {move.x, move.y, move.z}, rot = {0, 0, 0},
      asRear = (asRear and not k.front) or nil})
  end
  local isSub = swapKinds[kind] and swapKinds[kind].subframe
  local replaces = getTargetSuspension(target:getID(), kind)
  if not replaces then
    if isSub then
      msg('Masina neturi subframe ar pakabos toje puseje: grazink savo subframe (Parts meniu) ir bandyk dar karta.', 8)
    else
      msg('Nerasta masinos ' .. swapKinds[kind].label:lower() .. ', kuria butu galima pakeisti.', 6)
    end
    return
  end
  if isSub then log('I', logTag, string.format('subframe swap: %s replaces the car\'s %s with its whole tree', tostring(partName), tostring(replaces))) end
  local ioCtx = vehicleIoCtx(target:getID())
  -- where the replaced part sits on the car now (in a swapped-in subframe it moved with it)
  local tc = S.carPartCentroid(target:getID(), ioCtx, replaces)
  local dc = rawNodeCentroid(model, partName)
  local move = (tc and dc) and (tc - dc) or vec3()
  spawnGhost(model, partName, target, {mode = 'partswap', kind = kind, replaces = replaces, move = {move.x, move.y, move.z}, rot = {0, 0, 0},
    asRear = asRear or nil})
end

local function removePartSwap(target, kind)
  local spec = getPartSwap(target:getID(), kind)
  if spec then respawnWithPartSwap(target, kind, nil, spec.replaces) end
end

-- swaps made before version 2 welded the moving mount nodes; redo them with imported body points
local function upgradePartSwap(target, kind)
  local spec = getPartSwap(target:getID(), kind)
  if not spec then return end
  spec = deepcopy(spec)
  local imported, frame = prepareSuspensionBundle(target, spec)
  spec.version = 15
  local drivetrain
  local current = getPA(target:getID()).drivetrain
  if not spec.added and S.autoDrivetrainPtr[0] and not (type(current) == 'table' and current.enabled) then
    -- the car's tree holds the swapped part now: check against the original part's devices
    local drivable, missing = donorWheelsDrivable(target:getID(), spec.model, spec.part, partSwapAlias(kind))
    if not drivable then
      drivetrain = drivetrainSpecFromUI()
      msg(string.format('Naujos pakabos velenai iesko "%s" - ijungiamos universalios pavaros (%s).', tostring(missing), drivetrain.layout), 8)
    end
  end
  if respawnWithPartSwap(target, kind, spec, spec.replaces, drivetrain) then
    msg(string.format('%s pataisyta: virtualus remas %d tasku + %d donoro remo tasku.', swapKinds[kind].label, frame, imported), 6)
  end
end

local function editPartSwap(target, kind)
  local spec = getPartSwap(target:getID(), kind)
  if not spec then return end
  local preset = deepcopy(spec)
  preset.mode, preset.kind = 'partswap', kind
  -- its wheels, tyres... as picked in the Parts menu: back on it when attached again
  local alias = partSwapAlias(kind)
  preset.subTree = S.treeChildren(target, function(n) return n.chosenPartName == alias end)
  preset.origTree = nil
  removePartSwap(target, kind)
  spawnGhost(spec.model, spec.part, target, preset)
end

--------------------------------------------------------------------------------
-- radiator (logic): the car keeps its own radiator and mesh, its engine gets the donor radiator's
-- cooling data (a radiator part is mostly data: two nodes and a mesh hung on its own car's body)
--------------------------------------------------------------------------------

-- cooling keys of a part's mainEngine, $variables at the part's defaults; nil when it has none
S.radiatorData = function(part)
  local me = type(part) == 'table' and type(part.mainEngine) == 'table' and part.mainEngine
  if not me then return nil end
  local defaults = {}
  for i, row in ipairs(type(part.variables) == 'table' and part.variables or {}) do
    if i > 1 and type(row) == 'table' and type(row[1]) == 'string' then defaults[row[1]] = row[5] end
  end
  local data, n = {}, 0
  for k, v in pairs(me) do
    if type(k) == 'string' and (k:find('^radiator') or k == 'coolantVolume' or k == 'thermostatTemperature') then
      if type(v) == 'string' and v:sub(1, 1) == '$' then v = defaults[v] end
      if type(v) == 'number' or type(v) == 'string' or type(v) == 'boolean' then
        data[k] = v
        n = n + 1
      end
    end
  end
  if not (data.radiatorArea or data.radiatorEffectiveness) then return nil end
  return data, n
end

S.applyRadiator = function(target, model, partName)
  if not target then msg('Isek i masina.', 5) return end
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  local part = okCtx and jbeamIO.getPart(ioCtx, partName)
  local data = S.radiatorData(part)
  if not data then msg('Si detale neturi ausinimo duomenu.', 5) return end
  local vd = getVData(target:getID())
  local me = vd and type(vd.mainEngine) == 'table' and vd.mainEngine
  if not me then msg('Si masina neturi vidaus degimo variklio, kuri butu galima ausinti.', 6) return end
  if respawnWithConfig(target, function(cfg)
    cfg.partAttacher.radiatorSwap = {model = model, part = partName, data = data}
  end) then
    msg(string.format('Radiatorius %s: plotas %s -> %s, efektyvumas %s -> %s%s', partName,
      tostring(me.radiatorArea or '-'), tostring(data.radiatorArea or '-'),
      tostring(me.radiatorEffectiveness or '-'), tostring(data.radiatorEffectiveness or '-'),
      me.thermalsEnabled == false and ' (sio variklio temperatura neskaiciuojama - poveikio nebus)' or ''), 8)
  end
end

S.removeRadiator = function(target)
  if target then respawnWithConfig(target, function(cfg) cfg.partAttacher.radiatorSwap = nil end) end
end

--------------------------------------------------------------------------------
-- snorkel (any added part with air intake points, engineGroup "engine_intake"): the engine floods
-- only while ALL of its intake points are under water, so with the snorkel's points among them it
-- keeps running until the snorkel's top goes under too. The car's engine may call its group
-- differently: the points are added to the engine's resolved list directly.
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- glowing materials: a part's mesh may be switched (materialOverride) to a material name that only
-- the donor's glowMap defines - e.g. the Scintilla's brake discs go "scintilla_brakedisc_front" ->
-- "scintilla_brakedisc_front_R", which the glowMap of its MAIN part turns into the plain or the
-- glowing disc. The donor's main part never comes along, so without its entries the disc has no
-- material at all (no texture).
--------------------------------------------------------------------------------

-- every glowMap entry of a model: its main part and its default parts below
S.donorGlowMap = function(model)
  S.glowCache = S.glowCache or {}
  if S.glowCache[model] then return S.glowCache[model] end
  local out = {}
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if okCtx and ioCtx then
    local visited = {}
    local function walk(name, depth)
      if depth > 8 or type(name) ~= 'string' or name == '' or visited[name] then return end
      visited[name] = true
      local okP, part = pcall(origGetPart or jbeamIO.getPart, ioCtx, name)
      if not okP or type(part) ~= 'table' then return end
      if type(part.glowMap) == 'table' then
        for k, v in pairs(part.glowMap) do
          if out[k] == nil then out[k] = v end
        end
      end
      for _, s in ipairs(part.slots2 or part.slots or {}) do
        if type(s) == 'table' then walk(s.default, depth + 1) end
      end
    end
    walk(jbeamIO.getMainPartName(ioCtx), 0)
  end
  S.glowCache[model] = out
  return out
end

-- the entries the vehicle's meshes need from its donors: every materialOverride target, and the
-- donor's own names ("scintilla_headlight" on an added light); the car's own entries stay
S.addDonorGlowMaps = function(vehicle, marker)
  local models, seen = {}, {}
  local function add(m)
    if type(m) == 'string' and m ~= '' and not seen[m] then
      seen[m] = true
      models[#models + 1] = m
    end
  end
  add(marker.model)
  for _, ex in ipairs(type(marker.extraParts) == 'table' and marker.extraParts or {}) do add(type(ex) == 'table' and ex.model) end
  for _, spec in pairs(type(marker.partSwaps) == 'table' and marker.partSwaps or {}) do add(type(spec) == 'table' and spec.model) end
  for _, key in ipairs({'engineSwap', 'gearboxSwap'}) do add(type(marker[key]) == 'table' and marker[key].model) end
  if #models == 0 then return end
  local targets = {}
  for _, section in ipairs({vehicle.flexbodies or {}, vehicle.props or {}}) do
    for _, fb in pairs(section) do
      if type(fb) == 'table' and type(fb.materialOverride) == 'table' then
        for _, mo in ipairs(fb.materialOverride) do
          if type(mo) == 'table' and type(mo[2]) == 'string' then targets[mo[2]] = true end
        end
      end
    end
  end
  vehicle.glowMap = type(vehicle.glowMap) == 'table' and vehicle.glowMap or {}
  local added = 0
  for _, model in ipairs(models) do
    for key, entry in pairs(S.donorGlowMap(model)) do
      if type(key) == 'string' and vehicle.glowMap[key] == nil and (targets[key] or key:sub(1, #model + 1) == model .. '_') then
        vehicle.glowMap[key] = deepcopy(entry)
        added = added + 1
      end
    end
  end
  if added > 0 and not marker.ghost then
    log('I', logTag, string.format('%d glowing / switched materials of the donor (brake discs, lights) added', added))
  end
end

--------------------------------------------------------------------------------
-- safety / driving electronics on any car (spec: {abs, tc, esc, twoStep = rpm, lineLock}): ABS on
-- every wheel (the wheels' own ABS), traction / stability control (the game's classic "esc"
-- controller, its modes switched while driving), 2-step launch control and a line lock (front
-- brakes held for a burnout). Whatever the car already has of these stays as it is.
--------------------------------------------------------------------------------

-- the 4 corner wheels {FL, FR, RL, RR}: by name, else by position (jbeam -Y is forward, +X left)
S.cornerWheels = function(vehicle)
  local list, byName = {}, {}
  for _, w in pairs(type(vehicle.wheels) == 'table' and vehicle.wheels or {}) do
    local n1 = type(w) == 'table' and vehicle.nodes[w.node1]
    local n2 = type(w) == 'table' and vehicle.nodes[w.node2]
    if type(w) == 'table' and type(w.name) == 'string' and n1 and n2 and n1.pos and n2.pos then
      list[#list + 1] = {name = w.name, pos = (n1.pos + n2.pos) * 0.5}
      byName[w.name] = true
    end
  end
  if #list < 4 then return nil end
  if byName.FL and byName.FR and byName.RL and byName.RR then return {'FL', 'FR', 'RL', 'RR'} end
  table.sort(list, function(a, b) return a.pos.y < b.pos.y end)
  local front, rear = {list[1], list[2]}, {list[#list - 1], list[#list]}
  local function leftFirst(a, b) return a.pos.x > b.pos.x end
  table.sort(front, leftFirst)
  table.sort(rear, leftFirst)
  return {front[1].name, front[2].name, rear[1].name, rear[2].name}
end

S.hasController = function(vehicle, fileNames)
  for _, c in pairs(type(vehicle.controller) == 'table' and vehicle.controller or {}) do
    if type(c) == 'table' and type(c.fileName) == 'string' and fileNames[c.fileName] then return true end
  end
  return false
end

S.addController = function(vehicle, row)
  local key = 0
  for k, _ in pairs(vehicle.controller) do
    if type(k) == 'number' and k >= key then key = k + 1 end
  end
  vehicle.controller[key] = row
end

-- classic esc controller modes: traction control and / or stability control, and "Off"
S.escConfig = function(wheelNames, tc, esc)
  local tcs = {slipThreshold = 0.03, minThrottleFactor = 0.05, maxBrakingFactor = 0.85, throttleProportionalFactor = 3.5,
    throttleIntegralFactor = 5, brakingProportionalFactor = 2, brakingIntegralFactor = 1, brakeThrottleSwitchThreshold = 20}
  local yaw = {maxSideAcceleration = 10, brakeForceMultiplier = 1, escThreshold = 0.2, characteristicSpeed = -1,
    proportionalFactor = 0.95, integralFactor = 2.0, maxIntegralPart = 2.0, skewStiffnessFront = 122500,
    skewStiffnessRear = 134100, desiredYawRateSmoothing = 570}
  local function mode(order, color, withTc, withEsc)
    local m = {escEnabled = true, escConfigurationEnabled = true, order = order, activeColor = color}
    for k, v in pairs(yaw) do m[k] = v end
    for k, v in pairs(tcs) do m[k] = v end
    if not withEsc then m.escThreshold = 999 end -- never brakes a wheel for the yaw
    if not withTc then m.slipThreshold = 99 end -- never cuts the throttle for wheelspin
    return m
  end
  local configurations = {['ESC Off'] = {escEnabled = false, escConfigurationEnabled = true, order = 40, activeColor = 'AA3939',
    overrideESCPulse = 1, overrideTCSPulse = 1}}
  if esc and tc then configurations['ESC + TC'] = mode(10, '98FB00', true, true) end
  if esc and not tc then configurations['ESC'] = mode(10, '98FB00', false, true) end
  if tc then configurations['TC'] = mode(20, 'FFD700', true, false) end
  return {fileName = 'esc', name = 'esc', actionedWheels = wheelNames, isDebugMode = 0, defaultConfig = 1, configurations = configurations}
end

S.applySafety = function(vehicle, spec)
  if type(vehicle.controller) ~= 'table' then return 'the car has no controllers (not a driven vehicle) - nothing added' end
  local done, own = {}, {}
  if spec.abs then
    local count = 0
    for _, w in pairs(type(vehicle.wheels) == 'table' and vehicle.wheels or {}) do
      if type(w) == 'table' then
        if not (w.enableABS or w.enableABSactuator) then count = count + 1 end
        w.enableABS = true
      end
    end
    done[#done + 1] = string.format('ABS on %d more wheels', count)
  end
  local corners = S.cornerWheels(vehicle)
  if spec.tc or spec.esc then
    if S.hasController(vehicle, {esc = true, ['drivingDynamics/supervisors/tractionControl'] = true, ['drivingDynamics/supervisors/yawControl'] = true}) then
      own[#own + 1] = 'traction / stability control'
    elseif not corners then
      own[#own + 1] = 'traction / stability control (needs 4 wheels)'
    else
      S.addController(vehicle, S.escConfig(corners, spec.tc, spec.esc))
      done[#done + 1] = string.format('%s on %s', spec.tc and spec.esc and 'ESC + TC' or spec.tc and 'TC' or 'ESC', table.concat(corners, ' '))
    end
  end
  local rpm = tonumber(spec.twoStep)
  if rpm then
    if S.hasController(vehicle, {twoStepLaunch = true}) then
      own[#own + 1] = '2-step'
    else
      S.addController(vehicle, {fileName = 'twoStepLaunch', rpmLimit = rpm})
      done[#done + 1] = string.format('2-step at %d rpm', rpm)
    end
  end
  if spec.lineLock then
    if S.hasController(vehicle, {lineLock = true}) then
      own[#own + 1] = 'line lock'
    elseif not corners then
      own[#own + 1] = 'line lock (needs 4 wheels)'
    else
      S.addController(vehicle, {fileName = 'lineLock', name = 'lineLock', lockedLines = {corners[1], corners[2]}})
      done[#done + 1] = string.format('line lock on %s %s', corners[1], corners[2])
    end
  end
  return table.concat(done, ', ') .. (#own > 0 and ('; kept the car\'s own / skipped: ' .. table.concat(own, ', ')) or '')
end

--------------------------------------------------------------------------------
-- rear wheel steering (4WS, as on the Pessima ZX AWS): every rear wheel's hub (the wheel, tyre and
-- disc on it) gets a kingpin of its own and turns on it, the upright / axle stays as it is (a
-- solid axle steers too). A tie rod hydro turns it, driven by the game's own rearWheelSteering
-- controller (speed and steering in, the rear steer out as electrics.upa_rws, -1..1, + = the same
-- way as the front wheels). Front is -Y, left +X; steering_input + is a right turn.
--------------------------------------------------------------------------------
S.rwsModes = {
  {id = 'speed', label = 'Pagal greiti: letai - priesinga kryptimi, greitai - ta pacia'},
  {id = 'pessima', label = 'Kaip Pessima AWS: pagal vairo kampa'},
  {id = 'opposite', label = 'Visada priesinga kryptimi (mazas posukio ratas)'},
  {id = 'same', label = 'Visada ta pacia kryptimi (krabas)'},
}

-- the controller's map: speed (m/s) across, steering input down, the rear steer (share of the
-- largest angle, deg) in it. By speed: the whole angle only while slow; from 10 m/s on it is held
-- to a few degrees (caps), whatever the largest angle is - 30 deg at 50 km/h would spin the car
S.rwsMap = function(mode, deg)
  local speeds = {0, 5, 10, 15, 20, 25, 30, 40, 60}
  local share = {-1, -1, -0.6, -0.1, 0.2, 0.35, 0.35, 0.3, 0.3}
  local caps = {math.huge, math.huge, 6, 1, 1, 2, 2, 2, 1.5}
  deg = math.max(1, tonumber(deg) or 6)
  local bySpeed = {}
  for j, k in ipairs(share) do bySpeed[j] = (k < 0 and -1 or 1) * math.min(math.abs(k), caps[j] / deg) end
  local map = {{0}}
  for _, s in ipairs(speeds) do map[1][#map[1] + 1] = s end
  for i = -10, 10 do
    local y = i / 10
    local row = {y}
    for j = 1, #speeds do
      local out
      if mode == 'pessima' then
        -- the Pessima's own curve (vehicles/pessima/lua/4ws.lua): with the front at small angles,
        -- against it past about half lock
        local a = math.abs(y)
        out = math.sin(a) * math.cos(a * 3.3) * 1.21 * (y < 0 and -1 or 1)
      elseif mode == 'opposite' then out = -y
      elseif mode == 'same' then out = y
      else out = bySpeed[j] * y end
      row[#row + 1] = out
    end
    map[#map + 1] = row
  end
  return map
end

S.rwsResult = {} -- vehicle id -> rear wheels steered at its last load (for the UI)

-- a node of the car's body / frame / chassis (by the part it came from), not of a suspension
S.isStructurePart = function(origin)
  local o = tostring(origin or ''):lower()
  if o:find('suspension', 1, true) or o:find('axle', 1, true) then return false end
  for _, word in ipairs({'body', 'frame', 'chassis', 'tub', 'cab'}) do
    if o:find(word, 1, true) then return true end
  end
  return false
end

-- opts.front: the front wheels' hubs instead (S.applySteerLock: more lock than the car has - their
-- kingpin turns on top of the car's own steering, by the steering input itself, opts.input)
S.applyRearSteer = function(vehicle, spec, vid, opts)
  opts = opts or {}
  local front = opts.front == true
  local label = front and 'front wheel lock' or 'rear wheel steering'
  if type(vehicle.nodes) ~= 'table' or type(vehicle.beams) ~= 'table' or type(vehicle.wheels) ~= 'table' then return 'no wheels' end
  if type(vehicle.controller) ~= 'table' or type(vehicle.maxIDs) ~= 'table' then return 'the car has no controllers (not a driven vehicle) - nothing added' end
  for _, h in pairs(type(vehicle.hydros) == 'table' and vehicle.hydros or {}) do
    if not front and type(h) == 'table' and (h.inputSource == '4ws' or h.inputSource == 'rws' or h.inputSource == 'upa_rws') then
      return 'the car steers its rear wheels itself - kept'
    end
  end
  local angle = math.rad(math.max(1, math.min(front and 80 or 45, tonumber(spec.angle) or 6)))
  local nodes = vehicle.nodes
  local wheels, sumY = {}, 0
  for _, w in pairs(vehicle.wheels) do
    local n1 = type(w) == 'table' and nodes[w.node1]
    local n2 = type(w) == 'table' and nodes[w.node2]
    if n1 and n2 and n1.pos and n2.pos and w.node1 ~= w.node2 then
      local c = (n1.pos + n2.pos) * 0.5
      wheels[#wheels + 1] = {name = tostring(w.name), c = c, hub = {w.node1, w.node2}}
      sumY = sumY + c.y
    end
  end
  if #wheels < 4 then return 'needs 4 wheels or more' end
  local midY = sumY / #wheels
  local byNode = {}
  for _, b in pairs(vehicle.beams) do
    if type(b) == 'table' and type(b.id1) == 'number' and type(b.id2) == 'number' then
      byNode[b.id1] = byNode[b.id1] or {}
      byNode[b.id2] = byNode[b.id2] or {}
      table.insert(byNode[b.id1], b)
      table.insert(byNode[b.id2], b)
    end
  end
  -- what spins with a wheel: its rim / tyre nodes (the wheel's own lists, wheelID) and its hubcap,
  -- which the game makes without a wheelID - in the hub, tyre or hubcap groups
  local spins, spinGroups = {}, {}
  for _, w in pairs(vehicle.wheels) do
    if type(w) == 'table' then
      for _, key in ipairs({'nodes', 'treadNodes'}) do
        for _, n in pairs(type(w[key]) == 'table' and w[key] or {}) do
          if type(n) == 'table' and type(n.cid) == 'number' then spins[n.cid] = true end
        end
      end
      for _, key in ipairs({'hubGroup', 'group', 'hubcapGroup'}) do
        if type(w[key]) == 'string' and w[key] ~= '' then spinGroups[w[key]] = true end
      end
    end
  end
  local function onWheel(cid)
    local n = nodes[cid]
    if type(n) ~= 'table' then return false end
    if n.wheelID ~= nil or spins[cid] then return true end
    for _, g in ipairs(type(n.group) == 'table' and n.group or {n.group}) do
      if type(g) == 'string' and (spinGroups[g] or g:lower():find('hubcap', 1, true)) then return true end
    end
    return false
  end
  -- every rear wheel's hub: the two nodes it spins on, and the beams that bolt them to the upright /
  -- axle end (not to the rim, tyre or hubcap)
  local rear = {}
  for _, W in ipairs(wheels) do
    if (front and W.c.y < midY - 0.5) or (not front and W.c.y > midY + 0.5) then
      local isHub = {[W.hub[1]] = true, [W.hub[2]] = true}
      W.bolts, W.near = {}, {}
      local seen, names, nearNames = {}, {}, {}
      W.spring, W.damp = 0, 0
      for _, h in ipairs(W.hub) do
        for _, b in ipairs(byNode[h] or {}) do
          local o = b.id1 == h and b.id2 or b.id1
          -- plain beams only: a shock, bump stop or limiter to the body stays on the hub as it is
          if (b.beamType == nil or b.beamType == 0) and not isHub[o] and not onWheel(o) and type(nodes[o]) == 'table' and nodes[o].pos then
            W.bolts[#W.bolts + 1] = {beam = b, hub = h, other = o}
            if not seen[o] then
              seen[o] = true
              names[#names + 1] = tostring(nodes[o].name)
              -- the upright / axle end: close by, never the body or frame (tied to those, the kingpin
              -- would hold the axle still against its springs). The hub itself often comes from a
              -- shared wheel part (the Miramar's rw1r), so its own part says nothing
              if not S.isStructurePart(nodes[o].partOrigin) and (nodes[o].pos - W.c):length() <= 0.45 then
                W.near[#W.near + 1] = o
                nearNames[#nearNames + 1] = tostring(nodes[o].name)
              end
            end
            W.spring = math.max(W.spring, tonumber(b.beamSpring) or 0)
            W.damp = math.max(W.damp, tonumber(b.beamDamp) or 0)
          end
        end
      end
      W.boltNames = table.concat(names, ' ', 1, math.min(#names, 10))
      W.nearNames = table.concat(nearNames, ' ')
      -- the upright needs points of its own to hold the kingpin; a hub held by many more beams than
      -- an axle end or an upright has is something else - left as it is
      W.ok = #W.near >= 2 and #W.bolts >= 2 and #W.bolts <= 12
      if not W.ok then
        log('W', logTag, string.format('%s: %s not turned - %d bolts to %s, upright points: %s', label, W.name, #W.bolts, W.boltNames, W.nearNames ~= '' and W.nearNames or 'none'))
      end
      rear[#rear + 1] = W
    end
  end
  local nextCid = 0
  while nodes[nextCid] ~= nil do nextCid = nextCid + 1 end
  local function addNode(name, pos, weight, origin)
    local cid = nextCid
    nodes[cid] = {cid = cid, name = name, pos = pos, nodeWeight = weight, collision = false, selfCollision = false,
      staticCollision = false, partOrigin = origin}
    while nodes[nextCid] ~= nil do nextCid = nextCid + 1 end
    vehicle.maxIDs.nodes = math.max(tonumber(vehicle.maxIDs.nodes) or 0, nextCid)
    return cid
  end
  local function addBeam(a, b, spring, damp, origin)
    local bcid = vehicle.maxIDs.beams or 0
    vehicle.maxIDs.beams = bcid + 1
    vehicle.beams[bcid] = {cid = bcid, id1 = a, id2 = b, beamType = 0, beamSpring = spring, beamDamp = damp,
      beamDeform = math.huge, beamStrength = math.huge, partOrigin = origin}
    return vehicle.beams[bcid]
  end
  -- an axle steers only when both its sides can
  table.sort(rear, function(a, b) return a.c.y < b.c.y end)
  local done, skipped, made = {}, {}, {}
  vehicle.hydros = type(vehicle.hydros) == 'table' and vehicle.hydros or {}
  local i = 1
  while i <= #rear do
    local axle = {rear[i]}
    while rear[i + 1] and math.abs(rear[i + 1].c.y - rear[i].c.y) < 0.3 do
      i = i + 1
      axle[#axle + 1] = rear[i]
    end
    i = i + 1
    local ok = #axle >= 2
    for _, W in ipairs(axle) do if not W.ok then ok = false end end
    for _, W in ipairs(axle) do
      if ok then
        -- only the hub turns (the wheel, tyre and disc on it), about a kingpin through the wheel's
        -- middle: two new points on the upright / axle end, 12 cm above and below. The hub's bolts go
        -- onto them (each keeps its name: a drive shaft may break with it), the hub hangs on both
        -- (a hinge), and a tie rod hydro from the upright to a steering arm on the hub turns it
        local c, origin = W.c, nodes[W.hub[1]].partOrigin
        -- the front wheels turn far (up to 80 deg): about their inner hub point instead, so it stays
        -- put. A drive shaft hangs on it (the ETK's halfshaft fw1r - fdiff, in the wheel's break
        -- group): swung 10 cm by a turn about the wheel's middle, it broke and the wheel fell off
        if front then
          local p1, p2 = nodes[W.hub[1]].pos, nodes[W.hub[2]].pos
          c = vec3(math.abs(p1.x) <= math.abs(p2.x) and p1 or p2)
        end
        local side = c.x >= 0 and 1 or -1
        -- soft enough for light new points (the physics step runs at 2 kHz); they get weight below
        local spring = math.max(1500000, math.min(5000000, W.spring > 0 and W.spring or 3000000))
        local damp = math.max(80, math.min(300, W.damp > 0 and W.damp or 150))
        local prefix = (front and 'upa_fws_' or 'upa_rws_') .. W.name .. '_'
        local kT = addNode(prefix .. 'kt', c + vec3(0, 0, 0.12), 6, origin)
        local kB = addNode(prefix .. 'kb', c - vec3(0, 0, 0.12), 6, origin)
        local arm = addNode(prefix .. 'arm', c + vec3(0, -0.15, 0), 3, origin)
        local rod = addNode(prefix .. 'rod', c + vec3(-side * 0.3, -0.15, 0), 4, origin)
        for _, cid in ipairs({kT, kB, arm, rod, W.hub[1], W.hub[2]}) do made[cid] = true end
        for _, e in ipairs(W.bolts) do
          local k = nodes[e.other].pos.z >= c.z and kT or kB
          if e.beam.id1 == e.hub then e.beam.id1 = k else e.beam.id2 = k end
        end
        -- the upright: the kingpin and the tie rod's inner end held by the upright's points
        addBeam(kT, kB, spring, damp, origin)
        for _, n in ipairs(W.near) do
          addBeam(kT, n, spring, damp, origin)
          addBeam(kB, n, spring, damp, origin)
          addBeam(rod, n, spring, damp, origin)
        end
        addBeam(rod, kT, spring, damp, origin)
        addBeam(rod, kB, spring, damp, origin)
        -- the hub: its two nodes and the steering arm, each held at its distance from both kingpin points
        for _, h in ipairs(W.hub) do
          addBeam(h, kT, spring, damp, origin)
          addBeam(h, kB, spring, damp, origin)
          addBeam(h, arm, spring, damp, origin)
        end
        addBeam(W.hub[1], W.hub[2], spring, damp, origin)
        addBeam(arm, kT, spring, damp, origin)
        addBeam(arm, kB, spring, damp, origin)
        -- the tie rod: longer pushes the arm (15 cm ahead) out, so the wheel's front goes outwards;
        -- the rear steer out + is a right turn's way (with the front) - a left turn is -out
        local rodBeam = addBeam(arm, rod, spring, damp, origin)
        local f = -side * 0.15 * math.sin(angle) / 0.3
        rodBeam.beamType = 6
        local hid = 0
        for k, _ in pairs(vehicle.hydros) do if type(k) == 'number' and k >= hid then hid = k + 1 end end
        vehicle.hydros[hid] = {cid = hid, id1 = arm, id2 = rod, beam = rodBeam, beamType = 6, factor = f,
          inRate = 2, outRate = 2, autoCenterRate = 2, inLimit = 1 - math.abs(f), outLimit = 1 + math.abs(f),
          inputSource = opts.input or 'upa_rws', inputCenter = 0, inputInLimit = -1, inputOutLimit = 1, inputFactor = f < 0 and -1 or 1,
          analogue = false, partOrigin = origin, upaSteer = true}
        if type(vehicle.maxIDs.hydros) == 'number' then vehicle.maxIDs.hydros = math.max(vehicle.maxIDs.hydros, hid + 1) end
        if type(opts.result) == 'table' then
          opts.result.centres = opts.result.centres or {}
          table.insert(opts.result.centres, c)
        end
        done[#done + 1] = string.format('%s (hub %s-%s, %d bolts to %s moved to the kingpin, upright %s)', W.name,
          tostring(nodes[W.hub[1]].name), tostring(nodes[W.hub[2]].name), #W.bolts, W.boltNames, W.nearNames)
      else
        skipped[#skipped + 1] = W.name
      end
    end
  end
  if type(opts.result) == 'table' then
    opts.result.steered, opts.result.skipped = #done, #skipped
  elseif vid then
    S.rwsResult[vid] = {steered = #done, skipped = #skipped}
  end
  if #done == 0 then return 'no ' .. (front and 'front' or 'rear') .. ' wheel hub to turn (' .. table.concat(skipped, ' ') .. ')' end
  -- the new points (and the hubs) get just enough weight for the stiffness they now carry
  stabilizeNodes(vehicle, made, label)
  -- (the front hubs follow the steering input itself: no controller of their own)
  if front then
    return string.format('%.0f deg more: %s%s', math.deg(angle), table.concat(done, ', '),
      #skipped > 0 and ('; not turned: ' .. table.concat(skipped, ' ')) or '')
  end
  S.addController(vehicle, {fileName = 'steering/rearWheelSteering', name = 'upaRearSteering', mode = 'feedForward',
    rearSteeringOutputElectricsName = 'upa_rws', feedForwardMapData = S.rwsMap(spec.mode, math.deg(angle))})
  return string.format('%s, up to %.0f deg: %s%s', tostring(spec.mode), math.deg(angle), table.concat(done, ', '),
    #skipped > 0 and ('; not turned: ' .. table.concat(skipped, ' ')) or '')
end

-- the car's own front wheel lock, roughly (deg), for the UI: each steering cylinder turns its wheel
-- by its travel over the steering arm - how far ahead or behind the wheel's middle the arm's joint
-- sits. The cylinder often moves a rack end (the ETK's fh6r) and a tie rod carries that to the hub
-- (fh3r): the joint is the point nearest the wheel among the cylinder's ends and the points beamed
-- to them. nil when there is none (a steering box with torsion hydros: the Burnside)
S.steerLockEstimate = function(vehicle)
  local nodes = vehicle.nodes
  local neighbours = {}
  for _, b in pairs(type(vehicle.beams) == 'table' and vehicle.beams or {}) do
    if type(b) == 'table' and type(b.id1) == 'number' and type(b.id2) == 'number' and (b.beamType == nil or b.beamType == 0) then
      neighbours[b.id1] = neighbours[b.id1] or {}
      neighbours[b.id2] = neighbours[b.id2] or {}
      table.insert(neighbours[b.id1], b.id2)
      table.insert(neighbours[b.id2], b.id1)
    end
  end
  local centres, sumY = {}, 0
  for _, w in pairs(type(vehicle.wheels) == 'table' and vehicle.wheels or {}) do
    local n1 = type(w) == 'table' and nodes[w.node1]
    local n2 = type(w) == 'table' and nodes[w.node2]
    if n1 and n2 and n1.pos and n2.pos then
      local c = (n1.pos + n2.pos) * 0.5
      centres[#centres + 1] = c
      sumY = sumY + c.y
    end
  end
  if #centres < 2 then return nil end
  local midY = sumY / #centres
  local angles = {}
  for _, h in pairs(type(vehicle.hydros) == 'table' and vehicle.hydros or {}) do
    local a = type(h) == 'table' and not h.upaSteer and (h.inputSource == 'steering' or h.inputSource == 'steering_input') and nodes[h.id1]
    local b = a and nodes[h.id2]
    if a and b and a.pos and b.pos then
      local cands = {a, b}
      for _, id in ipairs({h.id1, h.id2}) do
        for _, o in ipairs(neighbours[id] or {}) do
          if type(nodes[o]) == 'table' and nodes[o].pos and nodes[o].wheelID == nil then cands[#cands + 1] = nodes[o] end
        end
      end
      local best, bestD, joint
      for _, c in ipairs(centres) do
        if c.y < midY then
          for _, n in ipairs(cands) do
            local d = (n.pos - c):length()
            if not bestD or d < bestD then best, bestD, joint = c, d, n end
          end
        end
      end
      if best and bestD < 0.45 then
        local arm = math.abs(joint.pos.y - best.y)
        local travel = (a.pos - b.pos):length() * math.max((tonumber(h.outLimit) or 1) - 1, 1 - (tonumber(h.inLimit) or 1))
        if arm > 0.03 and travel > 0 then angles[#angles + 1] = math.deg(math.asin(math.min(1, travel / arm))) end
      end
    end
  end
  if #angles == 0 then return nil end
  local sum = 0
  for _, x in ipairs(angles) do sum = sum + x end
  return sum / #angles
end

-- the car's own steering held straight (its cylinders and steering box travel 2 %: the knuckles stay
-- put, the virtual steering turns the hubs). Cylinders at the turned wheels only (a truck's steered
-- tag axle keeps its own); a steering box's torsion hydros all. Returns how many were held
S.holdOwnSteering = function(vehicle, centres)
  local k = 0.02
  local nodes = vehicle.nodes
  local neighbours = {}
  for _, b in pairs(type(vehicle.beams) == 'table' and vehicle.beams or {}) do
    if type(b) == 'table' and type(b.id1) == 'number' and type(b.id2) == 'number' then
      neighbours[b.id1] = neighbours[b.id1] or {}
      neighbours[b.id2] = neighbours[b.id2] or {}
      table.insert(neighbours[b.id1], b.id2)
      table.insert(neighbours[b.id2], b.id1)
    end
  end
  local function nearTurned(ids)
    for _, id in ipairs(ids) do
      local list = {id}
      for _, o in ipairs(neighbours[id] or {}) do list[#list + 1] = o end
      for _, cid in ipairs(list) do
        local n = nodes[cid]
        if type(n) == 'table' and n.pos then
          for _, c in ipairs(centres or {}) do
            if (n.pos - c):length() < 0.6 then return true end
          end
        end
      end
    end
    return false
  end
  local function steeringInput(h) return h.inputSource == nil or h.inputSource == 'steering' or h.inputSource == 'steering_input' end
  local held = 0
  for _, h in pairs(type(vehicle.hydros) == 'table' and vehicle.hydros or {}) do
    if type(h) == 'table' and not h.upaSteer and steeringInput(h) and nearTurned({h.id1, h.id2}) then
      local inL, outL = tonumber(h.inLimit) or 1, tonumber(h.outLimit) or 1
      h.inLimit = 1 - k * (1 - inL)
      h.outLimit = 1 + k * (outL - 1)
      if type(h.factor) == 'number' then h.factor = h.factor * k end
      held = held + 1
    end
  end
  for _, h in pairs(type(vehicle.torsionHydros) == 'table' and vehicle.torsionHydros or {}) do
    if type(h) == 'table' and steeringInput(h) then
      -- (an angle about 0, radians: factor, or its own limits / extents)
      for _, key in ipairs({'factor', 'extentFactor', 'inLimit', 'outLimit', 'inExtent', 'outExtent'}) do
        if type(h[key]) == 'number' then h[key] = h[key] * k end
      end
      held = held + 1
    end
  end
  return held
end

-- front wheel lock (section 5), virtual: every front hub turns on a kingpin of its own, by the
-- steering input, exactly up to the angle set (S.applyRearSteer with opts.front); the car's own
-- steering only holds the wheels straight. Up to 80 deg: a tie rod past that would flip over
S.steerResult = {} -- vehicle id -> {own, target, state, steered, skipped} of its last load (for the UI)
-- hidden for now (2026-11-14): the front wheels still break off on the ETK when they turn far - the
-- panel is not drawn and a saved setting is not applied; set to false to bring it back
S.steerLockHidden = true
S.applySteerLock = function(vehicle, spec, vid)
  local target = math.max(5, math.min(80, tonumber(spec.angle) or 35))
  local okE, own = pcall(S.steerLockEstimate, vehicle)
  own = okE and own or nil
  local res = {own = own, target = target}
  if vid then S.steerResult[vid] = res end
  local r = S.applyRearSteer(vehicle, {angle = target}, vid, {front = true, input = 'steering', result = res})
  if (res.steered or 0) == 0 then
    res.state = 'failed'
    return 'the front hubs could not be separated - the car steers as it did (' .. tostring(r) .. ')'
  end
  local held = S.holdOwnSteering(vehicle, res.centres)
  res.state = 'virtual'
  return string.format('virtual steering up to %.0f deg (the car\'s own, ~%s deg, held straight: %d cylinders / steering boxes): %s',
    target, own and string.format('%.0f', own) or '?', held, tostring(r))
end

--------------------------------------------------------------------------------
-- lowrider hydraulics: every wheel gets a hydraulic cylinder (a hydro) from the body above it down
-- to its hub, beside its spring. At spawn it is at its own length and pushes nothing; the
-- vehicle-side partAttacherHydraulics moves its electrics (upa_hyd_<wheel>, -1..1 of the
-- travel) from the keys: front, rear, lean, all up / down, and a hop (all out at once).
--------------------------------------------------------------------------------
S.hydResult = {} -- vehicle id -> wheels with a cylinder at the last load (for the UI)

S.applyHydraulics = function(vehicle, spec, vid)
  if type(vehicle.nodes) ~= 'table' or type(vehicle.beams) ~= 'table' or type(vehicle.wheels) ~= 'table' or type(vehicle.maxIDs) ~= 'table' then
    return 'no wheels'
  end
  local range = math.max(0.03, math.min(0.4, tonumber(spec.range) or 0.2))
  local speed = math.max(0.2, math.min(10, tonumber(spec.speed) or 2))
  local spring = math.max(20000, math.min(1000000, tonumber(spec.stiff) or 150000))
  local nodes = vehicle.nodes
  local wheels, sumY = {}, 0
  for _, w in pairs(vehicle.wheels) do
    local n1 = type(w) == 'table' and nodes[w.node1]
    local n2 = type(w) == 'table' and nodes[w.node2]
    if n1 and n2 and n1.pos and n2.pos then
      -- the inner hub node: it moves with the wheel, nearest the body
      local hub = math.abs(n1.pos.x) <= math.abs(n2.pos.x) and w.node1 or w.node2
      wheels[#wheels + 1] = {name = tostring(w.name), hub = hub, c = (n1.pos + n2.pos) * 0.5}
      sumY = sumY + wheels[#wheels].c.y
    end
  end
  if #wheels == 0 then return 'no wheels' end
  local midY = sumY / #wheels
  -- body points: the car's structure (body, frame...), heavy enough to push on
  local body = {}
  for cid, n in pairs(nodes) do
    if type(n) == 'table' and n.pos and n.wheelID == nil and S.isStructurePart(n.partOrigin) and (tonumber(n.nodeWeight) or 5) >= 1.5 then
      body[#body + 1] = cid
    end
  end
  vehicle.hydros = type(vehicle.hydros) == 'table' and vehicle.hydros or {}
  local done, missed, list = {}, {}, {}
  local cyls = {} -- per wheel: its mount and cylinder length, the cylinders are made after all are found
  local touched = {}
  local function weight(cid) return tonumber(nodes[cid].nodeWeight) or tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 5 end
  -- the relief valve: a cylinder never pushes or pulls harder than ~2.4 times its corner's weight.
  -- Past that it gives way (the game's hydro forceLimit), like a real one: at the end of the travel
  -- (the wheel on its bump stop, the tyre at the fender, the body on the ground) it does not keep
  -- building up force that would throw the car back up
  local mass = 0
  for cid, n in pairs(nodes) do
    if type(n) == 'table' then mass = mass + weight(cid) end
  end
  local relief = math.max(4000, mass * 9.81 * 0.6)
  local nextCid = 0
  while nodes[nextCid] ~= nil do nextCid = nextCid + 1 end
  local function addBeam(a, b, k, c, origin)
    local bcid = vehicle.maxIDs.beams or 0
    vehicle.maxIDs.beams = bcid + 1
    vehicle.beams[bcid] = {cid = bcid, id1 = a, id2 = b, beamType = 0, beamSpring = k, beamDamp = c,
      beamDeform = math.huge, beamStrength = math.huge, partOrigin = origin}
    return vehicle.beams[bcid]
  end
  for _, W in ipairs(wheels) do
    local hp = nodes[W.hub].pos
    local target = hp + vec3(0, 0, 0.45)
    local origin = nodes[W.hub].partOrigin
    -- the body points above the wheel, the frame / chassis and the heavy ones first
    local cands = {}
    for _, cid in ipairs(body) do
      local p = nodes[cid].pos
      if p.z > hp.z + 0.12 and math.abs(p.x - hp.x) < 0.5 and math.abs(p.y - hp.y) < 0.5 then
        local o = tostring(nodes[cid].partOrigin or ''):lower()
        local frame = o:find('frame', 1, true) or o:find('chassis', 1, true)
        cands[#cands + 1] = {cid = cid, d = (p - target):length() + (frame and 0 or 0.15) - math.min(weight(cid), 20) * 0.01}
      end
    end
    table.sort(cands, function(a, b) return a.d < b.d end)
    -- the cylinder pushes on a mount of its own, a little below up to 4 of them (not all in a line)
    -- and held by all: a single light unibody node (1.5 kg) would tear out of the panel, and the
    -- cylinder's damping alone would be too much for it at the 2 kHz physics step
    local held = {}
    if cands[2] then
      local a, b = nodes[cands[1].cid].pos, nodes[cands[2].cid].pos
      local ab = b - a
      held = {cands[1].cid, cands[2].cid}
      for i = 3, #cands do
        if #held >= 4 then break end
        local p = nodes[cands[i].cid].pos
        local off = ab:length() > 0.01 and (p - a):cross(ab):length() / ab:length() or (p - a):length()
        if off > 0.05 then held[#held + 1] = cands[i].cid end
      end
      if #held < 3 then held = {} end
    end
    local mount, names
    if #held >= 3 then
      local sum = vec3(0, 0, 0)
      names = {}
      for _, cid in ipairs(held) do
        sum = sum + nodes[cid].pos
        names[#names + 1] = tostring(nodes[cid].name)
      end
      local c = sum * (1 / #held)
      local drop = math.min(0.1, (c.z - hp.z) * 0.3)
      mount = nextCid
      nodes[mount] = {cid = mount, name = 'upa_hyd_' .. W.name .. '_mount', pos = c + vec3(0, 0, -drop), nodeWeight = 3,
        collision = false, selfCollision = false, staticCollision = false, partOrigin = origin}
      while nodes[nextCid] ~= nil do nextCid = nextCid + 1 end
      vehicle.maxIDs.nodes = math.max(tonumber(vehicle.maxIDs.nodes) or 0, nextCid)
      -- only the new mount gets weight if it needs it: the car's own points are as the game made them
      -- (our beams are softer than its body beams), and weight on the hubs would change the handling
      for _, cid in ipairs(held) do
        addBeam(mount, cid, 1000000, math.min(100, 40 * weight(cid)), origin)
      end
      touched[mount] = true
      names = table.concat(names, ' ')
    elseif cands[1] then
      -- too few points around: straight onto the best one
      mount = cands[1].cid
      names = tostring(nodes[mount].name)
    end
    if mount then
      cyls[#cyls + 1] = {W = W, mount = mount, names = names, origin = origin, len = math.max(0.1, (nodes[mount].pos - hp):length())}
    else
      missed[#missed + 1] = W.name
    end
  end
  -- every corner the same travel in metres and the same speed in m/s, so the car goes up and down
  -- level: the shortest cylinder sets them. Out at most 80 % of its length; in (shorter) at most
  -- half: more would pull the wheel up through its bump stop into the fender (the Sunburst's front
  -- one is 24 cm long). The game moves a hydro by a share of its length per second, so a longer one
  -- gets a smaller share (left as they were, the longer front ones rose faster and higher)
  local up, down, shortest = range, range, math.huge
  for _, c in ipairs(cyls) do
    up = math.min(up, 0.8 * c.len)
    down = math.min(down, 0.5 * c.len)
    shortest = math.min(shortest, c.len)
  end
  for _, c in ipairs(cyls) do
    local W, mount, origin, len = c.W, c.mount, c.origin, c.len
    local f, fIn = up / len, down / len
    local rate = speed * shortest / len
    -- damping x dt / mass stays below 0.15 on its lighter end
    local beam = addBeam(mount, W.hub, spring, math.min(3000, 300 * math.min(weight(mount), weight(W.hub))), origin)
    beam.beamType = 6
    local hid = 0
    for k, _ in pairs(vehicle.hydros) do if type(k) == 'number' and k >= hid then hid = k + 1 end end
    vehicle.hydros[hid] = {cid = hid, id1 = mount, id2 = W.hub, beam = beam, beamType = 6, factor = f,
      inRate = rate, outRate = rate, autoCenterRate = rate, inLimit = 1 - fIn, outLimit = 1 + f,
      inputSource = 'upa_hyd_' .. W.name, inputCenter = 0, inputInLimit = -1, inputOutLimit = 1, inputFactor = 1,
      analogue = false, forceLimit = relief, partOrigin = origin}
    if type(vehicle.maxIDs.hydros) == 'number' then vehicle.maxIDs.hydros = math.max(vehicle.maxIDs.hydros, hid + 1) end
    list[#list + 1] = {name = W.name, front = W.c.y < midY, left = W.c.x > 0}
    done[#done + 1] = string.format('%s (%s on %s, %.2f m)', W.name, tostring(nodes[W.hub].name), c.names, len)
  end
  if #cyls > 0 then
    done[1] = string.format('every corner -%.0f/+%.0f cm at %.2f m/s; %s', down * 100, up * 100, speed * shortest, done[1])
  end
  -- the new mounts get the weight their stiffness needs
  if next(touched) then stabilizeNodes(vehicle, touched, 'hydraulics') end
  -- the pumps' sound comes from the trunk, as in a real lowrider: the body point nearest it (the
  -- car faces -y, so the trunk is behind the rear axle, at +y)
  local rearY, hubZ = -math.huge, 0
  for _, W in ipairs(wheels) do
    rearY = math.max(rearY, W.c.y)
    hubZ = hubZ + W.c.z / #wheels
  end
  local trunk = vec3(0, rearY + 0.4, hubZ + 0.35)
  local soundNode, soundD
  for _, cid in ipairs(body) do
    local d = (nodes[cid].pos - trunk):length()
    if not soundD or d < soundD then soundNode, soundD = cid, d end
  end
  -- for the vehicle side: which wheel is where, how fast the keys move it, where it sounds from
  vehicle.upaHydraulics = {wheels = list, rate = tonumber(spec.rate) or 0.6, soundNode = soundNode}
  if vid then S.hydResult[vid] = {wheels = #list, missed = #missed} end
  return string.format('%d cylinders, travel up to +-%.0f cm, %.0f kN/m, relief at %.1f kN (car %.0f kg), pump sound at %s: %s%s', #list,
    range * 100, spring / 1000, relief / 1000, mass, soundNode and tostring(nodes[soundNode].name) or 'none', table.concat(done, ', '),
    #missed > 0 and ('; no body point above ' .. table.concat(missed, ' ')) or '')
end

--------------------------------------------------------------------------------
-- jet car (the 1950s jet and turbine cars): the attached rocket (the game's JATO controller) burns
-- with the throttle - the harder W is pressed, the harder it pushes (its thrusters go with the
-- JATO's input, 0..1) - and its fuel lasts spec.fuel seconds at full thrust instead of the JATO's
-- 12. The vehicle side (partAttacherJet) turns the throttle into the JATO's input.
--------------------------------------------------------------------------------
S.jetResult = {} -- vehicle id -> {found = a rocket was there, fuel = s} at the last load (for the UI)

S.applyJet = function(vehicle, spec, vid)
  local found = false
  for _, c in pairs(type(vehicle.controller) == 'table' and vehicle.controller or {}) do
    if type(c) == 'table' and (c.fileName == 'jato' or c.name == 'jato') then found = true end
  end
  -- the controller's settings (fuel, thruster nodes) are the vehicle's "jato" section
  local jato = type(vehicle.jato) == 'table' and vehicle.jato or nil
  if not (found and jato) then
    if vid then S.jetResult[vid] = {found = false} end
    return 'no rocket (JATO) on the vehicle - nothing to do'
  end
  local fuel = math.max(5, math.min(600, tonumber(spec.fuel) or 120))
  local old = jato.fuel
  jato.fuel = fuel
  vehicle.upaJet = {on = true}
  if vid then S.jetResult[vid] = {found = true, fuel = fuel} end
  return string.format('the rocket burns with the throttle (W), %.0f s of fuel at full thrust (it had %s)', fuel, tostring(old))
end

--------------------------------------------------------------------------------
-- EV swap: the car's combustion engine becomes the game's own electric motor (powertrain type
-- electricMotor, same device name, so its clutch / torque converter and gearbox stay), at the power
-- picked (kW): full torque up to 35 % of its top revs, then constant power to the revs the old
-- engine had. The fuel tanks give way to a battery (kWh). The motor keeps the engine's damage and
-- torque reaction points. It has one output: what else ran off the engine (a truck's air
-- compressor...) gets a small motor of its own; controllers only a combustion engine can feed (N2O,
-- anti-lag, an engine brake) come off.
--------------------------------------------------------------------------------
S.evResult = {} -- vehicle id -> what the last load made (for the UI)

-- the torque table of a motor of kw at up to maxRPM
S.evTorqueTable = function(kw, maxRPM)
  local rpmToAV = math.pi / 30
  local baseRPM = math.max(1000, maxRPM * 0.35)
  local tMax = kw * 1000 / (baseRPM * rpmToAV)
  local rows = {{'rpm', 'torque'}}
  local rpm = 0
  while rpm <= maxRPM do
    local t = rpm <= baseRPM and tMax or kw * 1000 / (rpm * rpmToAV)
    rows[#rows + 1] = {rpm, math.floor(t * 10 + 0.5) / 10}
    rpm = rpm + 250
  end
  return rows, tMax
end

S.applyEvSwap = function(vehicle, spec, vid)
  local pt = vehicle.powertrain
  if type(pt) ~= 'table' then return 'the car has no powertrain - nothing done' end
  local engine
  for _, d in pairs(pt) do
    if type(d) == 'table' and d.type == 'combustionEngine' and type(d.name) == 'string' and (not engine or d.name == 'mainEngine') then engine = d end
  end
  if not engine then return 'no combustion engine on this car - nothing done' end
  local name = engine.name
  local old = type(vehicle[name]) == 'table' and vehicle[name] or {}
  local kw = math.max(5, math.min(5000, tonumber(spec.kw) or 150))
  local kwh = math.max(1, math.min(1000, tonumber(spec.kwh) or 75))
  local maxRPM = math.max(3000, math.min(20000, tonumber(old.maxRPM) or 7000))
  local torque, tMax = S.evTorqueTable(kw, maxRPM)
  local motor = {
    torque = torque, maxRPM = maxRPM, inertia = 0.1, friction = 2, dynamicFriction = 0.0003, electricalEfficiency = 0.95,
    maxRegenPower = kw * 0.5, maxRegenTorque = tMax * 0.5, energyStorage = 'upaEvBattery', soundConfig = 'upaEvSound',
    uiName = 'Electric Motor',
  }
  -- the engine's place on the car: its damage, its torque reaction
  for _, key in ipairs({'torqueReactionNodes_nodes', 'torqueReactionNodes', 'waterDamage', 'engineBlock', 'breakTriggerBeam', 'engineGroup'}) do
    if old[key] ~= nil then motor[key] = deepcopy(old[key]) end
  end
  vehicle[name] = motor
  vehicle.upaEvSound = {sampleName = 'ElectricMotor', mainGain = -4.5}
  engine.type = 'electricMotor'
  -- the motor has one output, the drive's (1). What else ran off the engine (a truck's air
  -- compressor for its brakes, a hydraulic pump) gets a small motor of its own on the battery, as
  -- on a real electric truck, running whenever the ignition is on (electricalLoadCoef)
  local removed = {}
  local nextKey = 0
  for k, _ in pairs(pt) do if type(k) == 'number' and k >= nextKey then nextKey = k + 1 end end
  local offEngine = {}
  for _, d in pairs(pt) do
    if type(d) == 'table' and d.inputName == name and (tonumber(d.inputIndex) or 1) ~= 1 then offEngine[#offEngine + 1] = d end
  end
  for _, d in ipairs(offEngine) do
    local aux = 'upaAuxMotor' .. (#removed + 1)
    pt[nextKey] = {type = 'electricMotor', name = aux, inputName = 'dummy', inputIndex = 0}
    nextKey = nextKey + 1
    vehicle[aux] = {torque = {{'rpm', 'torque'}, {0, 80}, {2000, 80}, {2600, 40}, {3000, 0}}, maxRPM = 3000,
      inertia = 0.05, friction = 1, dynamicFriction = 0.0002, electricalEfficiency = 0.9, energyStorage = 'upaEvBattery',
      electricsThrottleName = 'electricalLoadCoef', uiName = 'Auxiliary Motor (' .. tostring(d.name) .. ')'}
    d.inputName, d.inputIndex = aux, 1
    removed[#removed + 1] = tostring(d.name)
  end
  -- the battery in the fuel tanks' place
  local storages = type(vehicle.energyStorage) == 'table' and vehicle.energyStorage or {}
  vehicle.energyStorage = storages
  local tanks = 0
  for k, s in pairs(storages) do
    if type(s) == 'table' and s.type == 'fuelTank' then
      storages[k] = nil
      tanks = tanks + 1
    end
  end
  local key = 0
  for k, _ in pairs(storages) do if type(k) == 'number' and k >= key then key = k + 1 end end
  storages[key] = {type = 'electricBattery', name = 'upaEvBattery'}
  vehicle.upaEvBattery = {energyType = 'electricEnergy', batteryCapacity = kwh, startingCapacity = kwh}
  -- controllers that need a combustion engine (they call engine functions the motor lacks): N2O,
  -- anti-lag, a truck's engine brake
  local dropped = {}
  for k, c in pairs(type(vehicle.controller) == 'table' and vehicle.controller or {}) do
    local fn = type(c) == 'table' and type(c.fileName) == 'string' and c.fileName:lower() or ''
    if fn:find('nitrous', 1, true) or fn:find('antilag', 1, true) or fn:find('compressionbrake', 1, true) then
      vehicle.controller[k] = nil
      dropped[#dropped + 1] = c.fileName
    end
  end
  if vid then S.evResult[vid] = {kw = kw, kwh = kwh, maxRPM = maxRPM, torque = tMax, removed = #removed} end
  return string.format('%s is an electric motor now: %d kW, %.0f Nm up to %d rpm, %d rpm top, battery %d kWh (%d fuel tanks out)%s%s',
    name, kw, tMax, math.floor(maxRPM * 0.35), maxRPM, kwh, tanks,
    #removed > 0 and ('; on motors of their own: ' .. table.concat(removed, ', ')) or '',
    #dropped > 0 and ('; controllers out: ' .. table.concat(dropped, ', ')) or '')
end

S.isIntakeGroup = function(g)
  for _, s in ipairs(type(g) == 'table' and g or {g}) do
    if type(s) == 'string' and s:lower():find('intake', 1, true) then return true end
  end
  return false
end

S.connectIntakes = function(vehicle, extras)
  local wd = type(vehicle.mainEngine) == 'table' and vehicle.mainEngine.waterDamage
  local list = type(wd) == 'table' and type(wd._engineGroup_nodes) == 'table' and wd._engineGroup_nodes or nil
  for i, ex in ipairs(extras) do
    local prefix = 'upa' .. i .. '_'
    local cids = {}
    for _, n in pairs(vehicle.nodes) do
      if type(n) == 'table' and type(n.name) == 'string' and n.name:sub(1, #prefix) == prefix and S.isIntakeGroup(n.engineGroup) then
        cids[#cids + 1] = n.cid
      end
    end
    if #cids > 0 then
      if list and #list > 0 then
        local have = {}
        for _, cid in ipairs(list) do have[cid] = true end
        for _, cid in ipairs(cids) do
          if not have[cid] then list[#list + 1] = cid end
        end
        log('I', logTag, string.format('extra part %d (%s): the engine takes its air through it too (%d of its %d intake points) - it floods only when all of them are under water', i, tostring(ex.part), #cids, #list))
      else
        -- an engine that can't flood stays so (a snorkel must not add a way to break it)
        log('I', logTag, string.format('extra part %d (%s): %d air intake points, but the car\'s engine never floods - nothing to do', i, tostring(ex.part), #cids))
      end
    end
  end
end

--------------------------------------------------------------------------------
-- turbo / supercharger (logic): the engine finds its forced induction through mainEngine.turbocharger /
-- .supercharger = "<section name>". The donor part's section (from it or its default sub parts: a
-- twin turbo is switched on in its exhaust manifold) goes into the car's engine part as upa_turbocharger
-- / upa_supercharger, with the donor's tuning variables (wastegate...: they show in the Tuning menu);
-- after loading the engine is pointed at them, over whatever the car's own intake had.
--------------------------------------------------------------------------------

S.forcedInductionOf = function(model, partName)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not okCtx or not ioCtx then return nil end
  local out, seenVar, visited = {variables = {}}, {}, {}
  local function take(name, depth)
    if depth > 4 or type(name) ~= 'string' or visited[name] then return end
    visited[name] = true
    local p = jbeamIO.getPart(ioCtx, name)
    if type(p) ~= 'table' then return end
    local me = type(p.mainEngine) == 'table' and p.mainEngine or {}
    for _, kind in ipairs({'turbocharger', 'supercharger'}) do
      local section = type(me[kind]) == 'string' and me[kind] or kind
      -- one turbo's data is often split over several parts (engine side in the intake, the boost
      -- curve in a sub part): merged like the game does, later parts adding to / overriding
      if type(p[section]) == 'table' then
        out[kind] = out[kind] or {}
        for k, v in pairs(p[section]) do out[kind][k] = deepcopy(v) end
      end
    end
    if me.torqueModIntake ~= nil and out.torqueModIntake == nil then out.torqueModIntake = deepcopy(me.torqueModIntake) end
    for i, row in ipairs(type(p.variables) == 'table' and p.variables or {}) do
      if i > 1 and type(row) == 'table' and type(row[1]) == 'string' and not seenVar[row[1]] then
        seenVar[row[1]] = true
        out.variables[#out.variables + 1] = deepcopy(row)
      end
    end
    for _, s in ipairs(p.slots2 or p.slots or {}) do
      if type(s) == 'table' then take(s.default, depth + 1) end
    end
  end
  take(partName, 0)
  -- only complete ones: the engine code needs a turbo's boost curve and a supercharger's type
  if out.turbocharger and not S.fiComplete('turbocharger', out.turbocharger) then out.turbocharger = nil end
  if out.supercharger and not S.fiComplete('supercharger', out.supercharger) then out.supercharger = nil end
  if not (out.turbocharger or out.supercharger) then return nil end
  return out
end

-- what turbocharger.lua / supercharger.lua need to start; anything less disables the whole vehicle
S.fiComplete = function(kind, section)
  if type(section) ~= 'table' then return false end
  if kind == 'turbocharger' then return type(section.pressurePSI) == 'table' and type(section.engineDef) == 'table' end
  return type(section.type) == 'string'
end

S.forcedInductionKind = function(fi)
  return (fi.turbocharger and fi.supercharger) and 'Turbo + kompresorius' or fi.turbocharger and 'Turbo' or 'Kompresorius'
end

S.applyForcedInduction = function(target, model, partName)
  if not target then msg('Isek i masina.', 5) return end
  local fi = S.forcedInductionOf(model, partName)
  if not fi then msg('Si detale neturi turbo / kompresoriaus duomenu.', 6) return end
  local enginePart = getTargetEngine(target:getID())
  if not enginePart then msg('Si masina neturi vidaus degimo variklio, kuri butu galima pakeisti.', 6) return end
  fi.model, fi.part, fi.enginePart = model, partName, enginePart
  if respawnWithConfig(target, function(cfg) cfg.partAttacher.fiSwap = fi end) then
    msg(string.format('%s (logic): %s ant variklio %s. Nustatymai (pvz. wastegate) - Tuning meniu.', L(S.forcedInductionKind(fi)), partName, enginePart), 8)
  end
end

S.removeForcedInduction = function(target)
  if target then respawnWithConfig(target, function(cfg) cfg.partAttacher.fiSwap = nil end) end
end

-- at load time, into the car's engine part: the donor section(s) and tuning variables
S.injectForcedInduction = function(part, fi)
  if type(part) ~= 'table' or type(fi) ~= 'table' then return end
  if type(fi.turbocharger) == 'table' then part.upa_turbocharger = deepcopy(fi.turbocharger) end
  if type(fi.supercharger) == 'table' then part.upa_supercharger = deepcopy(fi.supercharger) end
  if type(fi.variables) == 'table' and #fi.variables > 0 then
    if type(part.variables) ~= 'table' then
      part.variables = {{'name', 'type', 'unit', 'category', 'default', 'min', 'max', 'title', 'description'}}
    end
    local have = {}
    for _, row in ipairs(part.variables) do
      if type(row) == 'table' and type(row[1]) == 'string' then have[row[1]] = true end
    end
    for _, row in ipairs(fi.variables) do
      if type(row) == 'table' and type(row[1]) == 'string' and not have[row[1]] then table.insert(part.variables, deepcopy(row)) end
    end
  end
end

--------------------------------------------------------------------------------
-- mirror: a copy of a part on the other side of the car. Cars are symmetric about x = 0 in their
-- jbeam frame, so the mirror M flips x: the copy gets move' = M move, pivot' = M pivot and the
-- rotation M R M (x rotation the same, y and z negated). The part itself becomes its left / right
-- counterpart (door_FL -> door_FR, mirror_L -> mirror_R...); a part without one is placed mirrored
-- as it is (good for parts that are symmetric themselves).
--------------------------------------------------------------------------------

-- the donor's other-side part: one name token (between "_") swapped L <-> R, FL <-> FR...
S.counterpartName = function(model, partName)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not okCtx or not ioCtx or type(partName) ~= 'string' then return nil end
  local pairsLR = {FL = 'FR', FR = 'FL', RL = 'RR', RR = 'RL', L = 'R', R = 'L', fl = 'fr', fr = 'fl', rl = 'rr', rr = 'rl',
    l = 'r', r = 'l', Left = 'Right', Right = 'Left', left = 'right', right = 'left', LEFT = 'RIGHT', RIGHT = 'LEFT'}
  local tokens = {}
  for t in (partName .. '_'):gmatch('([^_]*)_') do tokens[#tokens + 1] = t end
  for i = #tokens, 1, -1 do
    local other = pairsLR[tokens[i]]
    if other then
      local cand = {}
      for j, t in ipairs(tokens) do cand[j] = j == i and other or t end
      local name = table.concat(cand, '_')
      if jbeamIO.getPart(ioCtx, name) then return name end
    end
  end
  return nil
end

-- a part's cut (S.cutPreview) as its mirrored copy needs it: every shape flipped across x = about
-- (the car's middle for the other side's part - door_FL's cut on door_FR -, the part's own middle
-- for the same part placed mirrored): its centre's x mirrored, its lean to a side (ry) and its turn
-- about the vertical (rz) the other way, its tilt (rx) and sizes as they are. The cut lives in the
-- preview's own (sized) jbeam space, which for the other side's part is the original's mirrored.
S.mirrorCutList = function(cut, about)
  local out = {}
  for _, c in ipairs(S.cutList(cut)) do
    local m = deepcopy(c)
    m.cx = 2 * about - (tonumber(m.cx) or 0)
    if tonumber(m.ry) then m.ry = -tonumber(m.ry) end
    if tonumber(m.rz) then m.rz = -tonumber(m.rz) end
    out[#out + 1] = m
  end
  return out
end

-- preview of the mirrored copy of a part placed with move / rot / pivot (tables of 3), same scale;
-- cut: the part's own cut, the copy gets it mirrored once its preview is up (updateEntry)
S.spawnMirror = function(target, model, partName, move, rot, pivot, meshOnly, scale, cut, perAxis)
  if not target then msg('Isek i masina.', 5) return end
  move, rot = move or {0, 0, 0}, rot or {0, 0, 0}
  local counterpart = S.counterpartName(model, partName)
  local part = counterpart or partName
  local preset = {rot = {rot[1], -rot[2], -rot[3]}, scale = pivot and scale or nil, perAxis = perAxis or nil}
  local meshNodes = meshOnly and S.meshNodesFor(model, part) or nil
  local cutAbout = 0
  if counterpart then
    preset.move = {-move[1], move[2], move[3]}
    if pivot then preset.pivot = {-pivot[1], pivot[2], pivot[3]} end
  else
    -- the same part: its middle goes to the mirrored spot of where its middle is now
    local c0
    if meshNodes and #meshNodes > 0 then
      c0 = vec3()
      for _, n in ipairs(meshNodes) do c0 = c0 + vec3(n[2], n[3], n[4]) end
      c0 = c0 / #meshNodes
    else
      c0 = rawNodeCentroid(model, part) or vec3()
    end
    local pv = pivot and vec3(pivot[1], pivot[2], pivot[3]) or c0
    -- the middle of the scaled part (each axis by its own factor)
    local sx, sy, sz = S.scaleAxes(preset.scale)
    local d = c0 - pv
    c0 = pv + vec3(d.x * sx, d.y * sy, d.z * sz)
    local mv = vec3(move[1], move[2], move[3])
    local center = eulerToQuat(rot[1], rot[2], rot[3]) * (c0 - pv) + pv + mv
    local target2 = vec3(-center.x, center.y, center.z)
    local newMove = target2 - (eulerToQuat(preset.rot[1], preset.rot[2], preset.rot[3]) * (c0 - pv) + pv)
    preset.move = {newMove.x, newMove.y, newMove.z}
    preset.pivot = {pv.x, pv.y, pv.z}
    cutAbout = c0.x
  end
  if meshOnly then
    if not meshNodes or #meshNodes == 0 then msg('Si detale neturi modelio (tik duomenys) - nera ka parodyti.', 6) return end
    preset.mode, preset.meshNodes = 'meshonly', meshNodes
  end
  local cuts = S.mirrorCutList(cut, cutAbout)
  if #cuts > 0 then preset.pendingCut = cuts end
  spawnGhost(model, part, target, preset)
  msg(counterpart and string.format('Veidrodine kopija: %s -> %s. Pastumdyk, jei reikia, ir PRITVIRTINK.', partName, counterpart)
    or string.format('Veidrodine kopija: %s (kitos puses detales nera - ta pati, pastatyta veidrodiskai). PRITVIRTINK.', partName), 8)
end

--------------------------------------------------------------------------------
-- auto position: a new part goes where the car's own part of the same kind sits (a bumper on the
-- car's bumper, a hood on its hood): the slots are matched by type without the model prefix
-- (pickup_bumper_F ~ etk800_bumper_F), the part centres are lined up
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- interior swap (tab "Salonas"): the car's steering wheel, shifter or seat keeps its part - its
-- points, beams, its place and its logic (the wheel turns with the steering, the lever with the
-- gears, the driver sits where he sat) - but wears another car's models. spec = {kind, carPart,
-- model, part, move, adjust}: move from the donor part's place to the car part's (found on
-- swapping), adjust the player's correction, both {x, y, z} in the car's jbeam space.
--------------------------------------------------------------------------------
S.interiorKinds = {steer = 'Vairas', shifter = 'Pavaru rankena', seat = 'Sedyne'}

-- the kind of a slot by its name or type ("etk800_steer", "pickup_shifter", "etk800_seat_FR"). A
-- steering wheel's has "steer" as a word of its own: the us_semi's "..._twinsteer" axles, air tanks
-- and brake valves are not; the seats' "..._occupants" are the people, not seats
S.interiorKind = function(name)
  local s = tostring(name or ''):lower()
  if s:find('seatbelt', 1, true) or s:find('occupant', 1, true) then return nil end
  if s:find('steeringwheel', 1, true) or s:find('steering_wheel', 1, true) or s:find('steer_wheel', 1, true) then return 'steer' end
  for word in s:gmatch('[^_]+') do
    if word:match('^steer%d*$') then return 'steer' end
  end
  if s:find('shifter', 1, true) or s:find('gearshift', 1, true) or s:find('shift_lever', 1, true) or s:find('shiftknob', 1, true) then return 'shifter' end
  if s:find('seat', 1, true) then return 'seat' end
  return nil
end

-- the node groups a part's models hang on (its flexbodies' [group] lists)
S.flexGroupsOf = function(part)
  local seen, out = {}, {}
  for i, row in ipairs(type(part) == 'table' and type(part.flexbodies) == 'table' and part.flexbodies or {}) do
    if i > 1 and type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'table' then
      for _, g in ipairs(row[2]) do
        if type(g) == 'string' and g ~= '' and not seen[g] then
          seen[g] = true
          out[#out + 1] = g
        end
      end
    end
  end
  return out
end

-- where a part sits, for the swap: a seat / shifter by its own points, a steering wheel where its
-- turning model sits (S.propPlaceLook: its model file's place, or its offset from its car's points
-- - the common wheels sit at 0 in their file); else its first model's place
S.interiorCenter = function(model, partName, kind)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  local part = okCtx and jbeamIO.getPart(ioCtx, partName)
  if type(part) ~= 'table' then return nil end
  if kind ~= 'steer' then
    local c = partNodeCentroid(part)
    if c then return c end
  end
  local dirs = modelDirs(model)
  local function real(p) return p and math.abs(p.x) + math.abs(p.y) + math.abs(p.z) > 1e-3 end
  local pr = part.props
  if type(pr) == 'table' and type(pr[1]) == 'table' then
    local c = S.propCols(pr)
    local nodes = S.propNodesOf(part, model, pr, c)
    local wheel, other
    S.eachPropRow(pr, function(_, row, opts)
      local m = row[c.mesh or 0]
      if type(m) ~= 'string' or m == 'SPOTLIGHT' or m == 'POINTLIGHT' then return end
      local p = S.propPlaceLook(row, c, opts, nodes, dirs)
      if not real(p) then return end
      if kind == 'steer' and row[c.func or 0] == 'steering' then wheel = wheel or p else other = other or p end
    end)
    if wheel or other then return wheel or other end
  end
  for i, row in ipairs(type(part.flexbodies) == 'table' and part.flexbodies or {}) do
    if i > 1 and type(row) == 'table' and type(row[1]) == 'string' then
      local p = S.daeNodePos(row[1], dirs)
      if p and real(p) then return vec3(p.x, p.y, p.z) end
    end
  end
  if kind == 'steer' then return partNodeCentroid(part) end
  return nil
end

-- the move that puts the donor part where the car's own one is ({x, y, z}; zeros when unknown),
-- whether it was found, and that spot (the player's turn goes about it)
S.interiorAutoMove = function(target, carPart, model, partName, kind)
  local c = S.interiorCenter(target.jbeam, carPart, kind)
  local d = S.interiorCenter(model, partName, kind)
  local pivot = c and {c.x, c.y, c.z} or nil
  if not (c and d) then return {0, 0, 0}, false, pivot end
  local mv = c - d
  return {mv.x, mv.y, mv.z}, true, pivot
end

-- the parts of a kind in all cars, mods' too, for the swap list (from the search list in all cars,
-- S.idx): by car, then name, the common parts last. A steering wheel has to have a turning wheel
-- model (a "steering" prop). Kept with that list; nil while it is being read.
S.interiorDonorsAll = function(kind)
  local x = S.idx
  if not (x and x.done) then return nil end
  x.intLists = x.intLists or {}
  if x.intLists[kind] then return x.intLists[kind] end
  local out = {}
  for _, p in ipairs(x.list) do
    if S.interiorKind(p.slot) == kind and (kind ~= 'steer' or p.steer) then
      local car = x.labels[p.model] or tostring(p.model)
      out[#out + 1] = {p = p, car = car, sort = (p.model == 'common' and '~' or '') .. car:lower() .. '|' .. p.label:lower()}
    end
  end
  table.sort(out, function(a, b) return a.sort < b.sort end)
  x.intLists[kind] = out
  return out
end

-- the car's part with the donor's models: the donor's meshes on the node groups the car part's own
-- meshes hung on (a seat's frame points, the floor), the donor's props (the turning wheel, the
-- moving lever) on the car part's own prop frames (its dash points) - placed by their model file's
-- pivot (S.placeExtraProps) - all moved by spec.move + spec.adjust. Its points and beams stay.
S.buildInteriorPart = function(ioCtx, partName, spec)
  local part, filename = origGetPart(ioCtx, partName)
  local donor, donorFile = origGetPart(ioCtx, spec.part)
  if type(part) ~= 'table' or type(donor) ~= 'table' then return part, filename end
  local mv, rt = {}, {}
  for i = 1, 3 do
    mv[i] = (tonumber(type(spec.move) == 'table' and spec.move[i]) or 0) + (tonumber(type(spec.adjust) == 'table' and spec.adjust[i]) or 0)
    rt[i] = tonumber(type(spec.rot) == 'table' and spec.rot[i]) or 0
  end
  -- a high index: applied after any move / turn the car part's slot gives it
  local moveRow = {x = mv[1], y = mv[2], z = mv[3]}
  -- the player's turn (degrees, like the part tab's), about the spot the part now sits at: index 10,
  -- after the move. Props get it as their turn too (S.orientInteriorProps).
  local hasRot = math.abs(rt[1]) + math.abs(rt[2]) + math.abs(rt[3]) > 1e-3
  local turnRow
  if hasRot then
    local pv = type(spec.pivot) == 'table' and spec.pivot or nil
    local c = pv and vec3(tonumber(pv[1]) or 0, tonumber(pv[2]) or 0, tonumber(pv[3]) or 0) or partNodeCentroid(part)
    if c then turnRow = {x = rt[1], y = rt[2], z = rt[3], px = c.x, py = c.y, pz = c.z} end
  end
  local groups = S.flexGroupsOf(part)
  if #groups == 0 then groups = partNodeGroups(part) end
  local meshes, props = 0, 0
  local dfb = donor.flexbodies
  if type(dfb) == 'table' and type(dfb[1]) == 'table' and #groups > 0 then
    local fb = {deepcopy(dfb[1]), {nodeMove9 = moveRow, nodeRotate10 = turnRow}}
    for i = 2, #dfb do
      local row = dfb[i]
      if type(row) == 'table' and type(row[1]) == 'string' then
        local copy = deepcopy(row)
        copy[2] = deepcopy(groups)
        fb[#fb + 1] = copy
        meshes = meshes + 1
      elseif type(row) == 'table' then
        fb[#fb + 1] = deepcopy(row)
      end
    end
    fb[#fb + 1] = {nodeMove9 = '', nodeRotate10 = ''}
    part.flexbodies = meshes > 0 and fb or nil
  else
    part.flexbodies = nil
  end
  local dpr, cpr = donor.props, part.props
  local placed = 0
  if type(dpr) == 'table' and type(dpr[1]) == 'table' then
    local dc, cc = S.propCols(dpr), S.propCols(cpr)
    -- where each donor prop sits on the donor and how it is turned there (on the donor's points):
    -- one placed by an offset from its points (the common wheels) keeps that place as a point of
    -- its own, so the move takes it where the car's own sits
    local places = {}
    local okN, dnodes = pcall(S.propNodesOf, donor, spec.model, dpr, dc)
    if okN and type(dnodes) == 'table' then
      local ddirs = modelDirs(spec.model)
      S.eachPropRow(dpr, function(i, row, opts)
        local okP, pos, look = pcall(S.propPlaceLook, row, dc, opts, dnodes, ddirs)
        if okP then
          places[i] = {pos = (opts.baseTranslation or opts.baseTranslationGlobal) and pos or nil, look = look}
        end
      end)
    end
    -- the car part's own frames by function (its steering wheel's three dash points...)
    local frames, firstFrame, carSteer = {}, nil, nil
    if cc.ref and cc.x and cc.y then
      for i = 2, #cpr do
        local row = cpr[i]
        if type(row) == 'table' and type(row[cc.ref]) == 'string' then
          local f = {row[cc.ref], row[cc.x], row[cc.y]}
          firstFrame = firstFrame or f
          local fn = cc.func and row[cc.func]
          if type(fn) == 'string' and not frames[fn] then frames[fn] = f end
          -- the car's own steering wheel: its turn and turning axis (the column) for the donor's
          if fn == 'steering' and not carSteer and cc.rot and type(row[cc.rot]) == 'table' then
            carSteer = {base = cc.base and type(row[cc.base]) == 'table' and deepcopy(row[cc.base]) or {x = 0, y = 0, z = 0}, spin = deepcopy(row[cc.rot])}
          end
        end
      end
    end
    local dir = type(donorFile) == 'string' and donorFile:match('^(.*/)') or ''
    local out = {deepcopy(dpr[1]), {upaPropFix = true, upaScale = '', upaDaeDir = dir, nodeMove9 = moveRow, nodeRotate10 = turnRow,
      upaIntSwap = true, upaIntRot = hasRot and {rt[1], rt[2], rt[3]} or ''}}
    local width = #dpr[1]
    for i = 2, #dpr do
      local row = dpr[i]
      if type(row) == 'table' and type(row[1]) == 'string' then
        local copy = deepcopy(row)
        local fn = dc.func and copy[dc.func]
        local f = (type(fn) == 'string' and frames[fn]) or firstFrame
        if f and dc.ref and dc.x and dc.y then copy[dc.ref], copy[dc.x], copy[dc.y] = f[1], f[2], f[3] end
        -- its own options (a table past the columns)
        local opts = #copy > width and type(copy[#copy]) == 'table' and copy[#copy] or nil
        if not opts and #copy == width then
          opts = {}
          copy[#copy + 1] = opts
        end
        if opts then
          -- its place: where it sat on the donor (its model file's place, S.placeExtraProps, or the
          -- point its offset gave it), then the move - not its offset from the car's other points
          opts.baseTranslation, opts.baseTranslationGlobal = nil, nil
          local pl = places[i]
          if pl and pl.pos then
            opts.baseTranslationGlobal = {x = pl.pos.x, y = pl.pos.y, z = pl.pos.z}
            placed = placed + 1
          end
          if pl and pl.look then
            local m = pl.look
            opts.upaIntLook = {m[1][1], m[1][2], m[1][3], m[2][1], m[2][2], m[2][3], m[3][1], m[3][2], m[3][3]}
          end
          if carSteer and fn == 'steering' then opts.upaIntBase, opts.upaIntSpin = carSteer.base, carSteer.spin end
        end
        out[#out + 1] = copy
        props = props + 1
      elseif type(row) == 'table' then
        local copy = deepcopy(row)
        copy.baseTranslation, copy.baseTranslationGlobal = nil, nil
        out[#out + 1] = copy
      end
    end
    out[#out + 1] = {upaPropFix = '', upaScale = '', upaDaeDir = '', nodeMove9 = '', nodeRotate10 = '', upaIntSwap = '', upaIntRot = ''}
    part.props = out
  else
    part.props = nil
  end
  -- the parts menu: the donor part's name on the car's
  local info = type(donor.information) == 'table' and donor.information or {}
  pcall(S.noteUi, ioCtx, partName, {description = string.format('%s (%s)', tostring(info.name or spec.part), tostring(spec.model))})
  log('I', logTag, string.format('interior swap %s: %s of %s (%d models, %d props%s), moved %.2f %.2f %.2f, turned %.1f %.1f %.1f', tostring(partName),
    tostring(spec.part), tostring(spec.model), meshes, props, placed > 0 and string.format(', %d placed by their offset on the donor', placed) or '',
    mv[1], mv[2], mv[3], rt[1], rt[2], rt[3]))
  return part, filename
end

S.autoFitMove = function(target, model, partName, meshNodes)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  local donorPart = okCtx and jbeamIO.getPart(ioCtx, partName)
  if type(donorPart) ~= 'table' or type(donorPart.slotType) ~= 'string' or donorPart.slotType == 'main' then return nil end
  local function keys(s)
    s = tostring(s):lower()
    return s, (s:gsub('^[^_]+_', ''))
  end
  local d1, d2 = keys(donorPart.slotType)
  local d = core_vehicle_manager.getVehicleData(target:getID())
  local carCtx = vehicleIoCtx(target:getID())
  if not (d and d.config and carCtx) then return nil end
  local found
  local function walk(node)
    if found or type(node) ~= 'table' then return end
    for slotName, child in pairs(node.children or {}) do
      if found then return end
      local chosen = type(child) == 'table' and child.chosenPartName
      if type(chosen) == 'string' and chosen ~= '' then
        local carPart = jbeamIO.getPart(carCtx, chosen)
        local c1, c2 = keys(type(carPart) == 'table' and carPart.slotType or slotName)
        local s1, s2 = keys(slotName)
        if (c1 == d1 or c2 == d2 or s1 == d1 or s2 == d2) and partNodeCentroid(carPart) then
          found = {name = chosen, center = partNodeCentroid(carPart)}
        end
      end
      walk(child)
    end
  end
  walk(d.config.partsTree)
  if not found then return nil end
  local dc
  if meshNodes and #meshNodes > 0 then
    dc = vec3()
    for _, n in ipairs(meshNodes) do dc = dc + vec3(n[2], n[3], n[4]) end
    dc = dc / #meshNodes
  else
    dc = rawNodeCentroid(model, partName)
  end
  if not dc then return nil end
  local mv = found.center - dc
  return {mv.x, mv.y, mv.z}, found.name
end

-- why a part can only come as its model: 'radiator' (mostly data), 'nomesh' (its mesh hangs on its
-- own car's body, it has no points of its own for it); nil when it can have physics
S.meshOnlyReason = function(model, partName)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  local part = okCtx and jbeamIO.getPart(ioCtx, partName)
  return S.partReason(part, okCtx and ioCtx or nil)
end

-- the same for a loaded part; 'data' / 'empty' for one with nothing to see or hold (S.partKind).
-- With ioCtx a part that is only slots (an ECU and its speed limiter) is what its default sub parts
-- are: spawned alone it would be a vehicle without a single point (its load fails)
S.partReason = function(part, ioCtx, depth)
  if type(part) ~= 'table' then return nil end
  if S.radiatorData(part) then return 'radiator' end
  local ownGroups, nodes = {}, 0
  local group
  for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
    if type(row) == 'table' then
      if row[1] == nil and row.group ~= nil then group = row.group end
      if type(row[1]) == 'string' and type(row[2]) == 'number' then
        nodes = nodes + 1
        local g = type(row[5]) == 'table' and row[5].group or group
        for _, s in ipairs(type(g) == 'table' and g or {g}) do if type(s) == 'string' then ownGroups[s] = true end end
      end
    end
  end
  local meshOwn, meshes = false, 0
  for _, row in ipairs(type(part.flexbodies) == 'table' and part.flexbodies or {}) do
    if type(row) == 'table' and type(row[1]) == 'string' and row[1] ~= 'mesh' and type(row[2]) == 'table' then
      meshes = meshes + 1
      for _, g in ipairs(row[2]) do if ownGroups[g] then meshOwn = true end end
    end
  end
  if meshes > 0 and (nodes == 0 or not meshOwn) then return 'nomesh' end
  -- only props (a hydraulic handbrake's lever on its car's shifter nodes): their models hang on their
  -- own car's nodes, like a mesh on its car's body - it can come as its model (S.meshNodesFor)
  if nodes == 0 and meshes == 0 and #S.propMeshRows(part.props, {}) > 0 then return 'nomesh' end
  -- the loaded part's slots come as a list of slot tables (no header row)
  local slots = 0
  for _, s in ipairs(part.slots2 or part.slots or {}) do
    if type(s) == 'table' then slots = slots + 1 end
  end
  if nodes == 0 and meshes == 0 then
    -- nothing to see or hold (a truck's air compressor: a powertrain device and its data only):
    -- 'data' goes straight onto the car, 'empty' has nothing that would do anything there
    local data = type(part.powertrain) == 'table' or type(part.energyStorage) == 'table' or type(part.controller) == 'table'
    if slots == 0 then return data and 'data' or 'empty' end
    if not ioCtx or (depth or 0) > 6 then return nil end
    local kind = data and 'data' or 'empty'
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      local d = type(s) == 'table' and s.default
      if type(d) == 'string' and d ~= '' then
        local okP, sub = pcall(origGetPart or jbeamIO.getPart, ioCtx, d)
        local r = okP and type(sub) == 'table' and S.partReason(sub, ioCtx, (depth or 0) + 1) or 'empty'
        -- a sub part with points of its own carries the rest
        if r == nil then return nil end
        -- one whose mesh hangs on its car's body: no points either, it can only come as its model
        if r == 'nomesh' or r == 'radiator' then return 'nomesh' end
        if r == 'data' then kind = 'data' end
      end
    end
    return kind
  end
  return nil
end

-- the coupler tags of a part and of its default sub parts: a fifth wheel's "fifthwheel_v2", a
-- pintle hitch's "pintle", a tow hitch's "tow_hitch"
S.partCouplerTags = function(model, partName)
  local list, seen, visited = {}, {}, {}
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not okCtx then return list end
  local function walk(name, depth)
    if depth > 6 or type(name) ~= 'string' or name == '' or visited[name] then return end
    visited[name] = true
    local okP, part = pcall(origGetPart, ioCtx, name)
    if not okP or type(part) ~= 'table' then return end
    for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
      -- a node's own options, or a modifier row for the nodes below it
      local opt = type(row) == 'table' and (row[1] == nil and row or type(row[5]) == 'table' and row[5]) or nil
      local tag = type(opt) == 'table' and opt.couplerTag
      if type(tag) == 'string' and tag ~= '' and not seen[tag] then
        seen[tag] = true
        list[#list + 1] = tag
      end
    end
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      if type(s) == 'table' then walk(s.default, depth + 1) end
    end
  end
  walk(partName, 0)
  return list
end

-- a part with nothing physical of its own (S.meshOnlyReason 'data') has no preview to place: it goes
-- straight onto the car as an added part, its devices on the car's engine (S.connectExtraDevices)
S.installDataPart = function(target, model, partName)
  local extras = deepcopy(getExtras(target:getID()))
  for _, ex in ipairs(extras) do
    if ex.dataOnly and ex.model == model and ex.part == partName then
      msg(string.format('%s jau idiegta.', tostring(partName)), 5)
      return
    end
  end
  extras[#extras + 1] = {model = model, part = partName, dataOnly = true}
  if respawnWithExtras(target, extras) then
    msg(string.format('%s: idiegta iskart (tik duomenys, be modelio - nera ka stumdyti).', tostring(partName)), 6)
  end
end

S.meshOnlyMessage = function(reason, partName)
  if reason == 'radiator' then
    return 'Radiatorius: rodomas tik jo modelis (be fizikos). Kad ausintu, rinkis ji aplanke ">> RADIATORIUS (ausinimas, logic)".'
  end
  if reason == 'data' or reason == 'empty' then return 'Si detale neturi modelio (tik duomenys) - nera ka parodyti.' end
  return string.format('Detale %s neturi savo modelio tasku (modelis kabo ant savo masinos kebulo) - atsiras tik jos modelis, be fizikos.', partName)
end

-- an installed part switched between "model only" and physics (on its virtual mount), in place
S.setExtraPhysics = function(target, index, physics)
  local extras = deepcopy(getExtras(target:getID()))
  local ex = extras[index]
  if not ex then return end
  if physics then
    local reason = S.meshOnlyReason(ex.model, ex.part)
    if reason then msg(S.meshOnlyMessage(reason, ex.part), 8) return end
    ex.meshOnly, ex.meshNodes = nil, nil
  else
    local nodes = S.meshNodesFor(ex.model, ex.part)
    if #nodes == 0 then msg('Si detale neturi modelio (tik duomenys) - nera ka parodyti.', 6) return end
    ex.meshOnly, ex.meshNodes = true, nodes
  end
  if respawnWithExtras(target, extras) then
    msg(physics and string.format('%s: dabar su fizika (virtualus tvirtinimas).', tostring(ex.part))
      or string.format('%s: dabar tik modelis (be fizikos).', tostring(ex.part)), 5)
  end
end

--------------------------------------------------------------------------------
-- front end swap (section 8): another car's whole front - bumper, fenders, hood, lights, grille -
-- as one preview, placed and sized like any part, installed as one part on one virtual mount
--------------------------------------------------------------------------------

-- a front end part by its slot / name (bumper_F is the front bumper, bumper_R the rear one; fender_R
-- is the right fender). Doors, mirrors, suspension and engine parts are never front end parts.
S.frontWords = {'bumper_f', 'bumperbar_f', 'bumper_front', 'front_bumper', 'fender', 'hood', 'bonnet',
  'headlight', 'grille', 'grill', 'foglight', 'fog_light', 'splitter', 'front_lip', 'lip_f', 'nose',
  'radsupport', 'radiator_support', 'license_plate_f', 'licenseplate_f', 'fascia_f', 'front_fascia'}
S.notFrontWords = {'rear', 'bumper_r', 'bumperbar_r', 'fender_rl', 'fender_rr', 'engine', 'suspension', 'steer',
  'brake', 'hub', 'wheel', 'tire', 'axle', 'coilover', 'shock', 'strut', 'sway', 'door', 'seat', 'interior',
  'dash', 'mirror', 'trunk', 'tailgate', 'radiator_', 'turbo', 'intercooler', 'intake', 'exhaust'}

S.isFrontPart = function(slotName, partName)
  local s = (tostring(slotName) .. ' ' .. tostring(partName)):lower()
  for _, w in ipairs(S.notFrontWords) do
    if s:find(w, 1, true) then return false end
  end
  for _, w in ipairs(S.frontWords) do
    if s:find(w, 1, true) then return true end
  end
  return false
end

S.slotOffset = function(s)
  local function num(v) return tonumber(v) or 0 end
  local o = type(s.nodeOffset) == 'table' and s.nodeOffset or {}
  local m = type(s.nodeMove) == 'table' and s.nodeMove or {}
  return num(o.x) + num(m.x), num(o.y) + num(m.y), num(o.z) + num(m.z)
end

-- the donor's front end parts in its default part tree: {name, slot, desc, offset (the move its
-- slots there add up to)}; below a front end part nothing more is picked (its sub parts come with it)
S.findFrontParts = function(model)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not okCtx then return {} end
  local okMain, main = pcall(jbeamIO.getMainPartName, ioCtx)
  if not okMain or type(main) ~= 'string' then return {} end
  local found, visited = {}, {}
  local function walk(name, depth, ox, oy, oz)
    if depth > 8 or visited[name] then return end
    visited[name] = true
    local okP, part = pcall(origGetPart, ioCtx, name)
    if not okP or type(part) ~= 'table' then return end
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      local child = type(s) == 'table' and s.default
      if type(child) == 'string' and child ~= '' then
        local dx, dy, dz = S.slotOffset(s)
        if S.isFrontPart(s.name, child) then
          local desc = type(s.description) == 'string' and s.description ~= '' and s.description or tostring(s.name)
          found[#found + 1] = {name = child, slot = s.name, desc = desc, offset = {ox + dx, oy + dy, oz + dz}}
        else
          walk(child, depth + 1, ox + dx, oy + dy, oz + dz)
        end
      end
    end
  end
  walk(main, 0, 0, 0, 0)
  return found
end

-- the box around those parts and their default sub parts, as they sit on the donor (a body without
-- its running gear: skipRunning; skipSet: sub parts ticked off)
S.donorFrontBounds = function(model, parts, skipRunning, skipSet)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not okCtx then return nil end
  local lo, hi = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  local count, visited = 0, {}
  local function walk(name, depth, ox, oy, oz)
    if depth > 6 or visited[name] then return end
    visited[name] = true
    local okP, part = pcall(origGetPart, ioCtx, name)
    if not okP or type(part) ~= 'table' then return end
    for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' and type(row[2]) == 'number' then
        local x, y, z = row[2] + ox, (tonumber(row[3]) or 0) + oy, (tonumber(row[4]) or 0) + oz
        lo:set(math.min(lo.x, x), math.min(lo.y, y), math.min(lo.z, z))
        hi:set(math.max(hi.x, x), math.max(hi.y, y), math.max(hi.z, z))
        count = count + 1
      end
    end
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      if type(s) == 'table' and type(s.default) == 'string' and s.default ~= '' and not (skipRunning and S.isRunningGear(s.name, s.default))
        and not (skipSet and skipSet[s.default]) then
        local dx, dy, dz = S.slotOffset(s)
        walk(s.default, depth + 1, ox + dx, oy + dy, oz + dz)
      end
    end
  end
  for _, p in ipairs(parts) do
    local o = p.offset or {}
    walk(p.name, 0, o[1] or 0, o[2] or 0, o[3] or 0)
  end
  if count == 0 then return nil end
  return lo, hi
end

-- the car's own front end parts in its parts tree: {path = slot names from the root, part}
S.targetFrontParts = function(target)
  local d = core_vehicle_manager.getVehicleData(target:getID())
  local tree = d and d.config and d.config.partsTree
  local list = {}
  local function walk(node, path, depth)
    if depth > 10 or type(node) ~= 'table' or type(node.children) ~= 'table' then return end
    for slot, child in pairs(node.children) do
      if type(slot) == 'string' and type(child) == 'table' and slot:sub(1, #extraSlotPrefix) ~= extraSlotPrefix then
        local part = child.chosenPartName
        local p = {}
        for i, v in ipairs(path) do p[i] = v end
        p[#p + 1] = slot
        if type(part) == 'string' and part ~= '' then
          if S.isFrontPart(slot, part) then list[#list + 1] = {path = p, part = part} else walk(child, p, depth + 1) end
        end
      end
    end
  end
  walk(tree, {}, 0)
  return list
end

-- the box around the car's front end (its own front parts' nodes; without those, its front 60 cm)
S.targetFrontBounds = function(target)
  local vd = getVData(target:getID())
  if not (vd and vd.nodes) then return nil end
  local names = {}
  for _, f in ipairs(S.targetFrontParts(target)) do names[f.part] = true end
  local n = target:getNodeCount()
  local function box(pick)
    local lo, hi = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
    local count = 0
    for cid = 0, n - 1 do
      local nd = vd.nodes[cid]
      if type(nd) == 'table' and not isWheelNode(vd, cid) and pick(nd, cid) then
        local p = vec3(target:getInitialNodePosition(cid))
        lo:set(math.min(lo.x, p.x), math.min(lo.y, p.y), math.min(lo.z, p.z))
        hi:set(math.max(hi.x, p.x), math.max(hi.y, p.y), math.max(hi.z, p.z))
        count = count + 1
      end
    end
    if count == 0 then return nil end
    return lo, hi
  end
  local lo, hi = box(function(nd) return names[nd.partOrigin] == true end)
  if lo then return lo, hi end
  local own = function(nd) return not (type(nd.name) == 'string' and (nd.name:find('^upa%d+_') or nd.name:find('^ups%w+_'))) end
  local allLo = box(own)
  if not allLo then return nil end
  return box(function(nd, cid) return own(nd) and target:getInitialNodePosition(cid).y < allLo.y + 0.6 end)
end

-- the made-up front end part's name for a donor
S.frontEndName = function(model) return 'upa_frontend_' .. tostring(model) end

-- body swap: another car's whole body (shell, panels, lights, glass, interior) on the car's own
-- running gear. Running gear is what a body swap leaves out of the donor and keeps (visible) on the
-- car: engine and what hangs on it, gearbox, suspension, wheels, brakes, steering, frame, fuel tank
S.runningWords = {'engine', 'transmission', 'gearbox', 'transfer', 'suspension', 'susp_', 'wheel', 'tire',
  'tyre', 'hub', 'brake', 'steer', 'axle', 'differential', 'diff_', '_diff', 'driveshaft', 'halfshaft',
  'propshaft', 'fueltank', 'fuel_tank', 'exhaust', 'muffler', 'header', 'intake', 'turbo', 'supercharger',
  'intercooler', 'radiator', 'coilover', 'shock', 'spring', 'strut', 'swaybar', 'sway_bar', 'frame',
  'chassis', 'oilpan', 'oil_', 'ecu', 'n2o', 'nitrous', 'flywheel', 'clutch', 'converter', 'trackbar',
  'panhard', '4link', 'fourlink', 'leaf', 'knuckle', 'spindle', 'enginemount', 'transmount', 'trackwidth',
  'alloy', 'beadlock', 'steelie', 'hubcap'} -- rims without "wheel" in their name (roamer_alloy_17x8_F)

-- a row bound to a wheel, tire or hub group (a rim's mesh, its hub nodes): running gear whatever
-- its part is called
S.isWheelGroup = function(groups)
  for _, g in pairs(type(groups) == 'table' and groups or {}) do
    local s = type(g) == 'string' and g:lower() or ''
    if s:find('wheel', 1, true) or s:find('tire', 1, true) or s:find('tyre', 1, true) or s:find('hub', 1, true) then return true end
  end
  return false
end

S.isRunningGear = function(slotName, partName)
  local s = (tostring(slotName) .. ' ' .. tostring(partName)):lower()
  for _, w in ipairs(S.runningWords) do
    if s:find(w, 1, true) then return true end
  end
  return false
end

-- the made-up body part's name for a donor
S.bodyName = function(model) return 'upa_body_' .. tostring(model) end

-- the donor's body in its default part tree: every part that is not running gear, as found from the
-- top (below a body part nothing more is picked: its sub parts come with it, its running gear left
-- out when it loads). A body on a frame (pickup) sits below the frame part: looked for there. Each
-- body part's own sub parts follow it (sub = true, parent = its index) to be ticked off one by one.
S.findBodyParts = function(model)
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  if not okCtx then return {} end
  local okMain, main = pcall(jbeamIO.getMainPartName, ioCtx)
  if not okMain or type(main) ~= 'string' then return {} end
  local found, visited = {}, {}
  local function walk(name, depth, ox, oy, oz)
    if depth > 8 or visited[name] then return end
    visited[name] = true
    local okP, part = pcall(origGetPart, ioCtx, name)
    if not okP or type(part) ~= 'table' then return end
    for _, s in ipairs(part.slots2 or part.slots or {}) do
      local child = type(s) == 'table' and s.default
      local slotName = type(s) == 'table' and tostring(s.name) or ''
      local lower = (slotName .. ' ' .. tostring(child)):lower()
      if type(child) == 'string' and child ~= '' and not lower:find('paint_design', 1, true) and not lower:find('skin', 1, true) then
        local dx, dy, dz = S.slotOffset(s)
        if not S.isRunningGear(slotName, child) then
          local desc = type(s.description) == 'string' and s.description ~= '' and s.description or slotName
          found[#found + 1] = {name = child, slot = slotName, desc = desc, offset = {ox + dx, oy + dy, oz + dz}}
          local top = #found
          local okC, cpart = pcall(origGetPart, ioCtx, child)
          for _, cs in ipairs(okC and type(cpart) == 'table' and (cpart.slots2 or cpart.slots) or {}) do
            local sub = type(cs) == 'table' and cs.default
            local subSlot = type(cs) == 'table' and tostring(cs.name) or ''
            local subLower = (subSlot .. ' ' .. tostring(sub)):lower()
            if type(sub) == 'string' and sub ~= '' and not S.isRunningGear(subSlot, sub)
              and not subLower:find('paint_design', 1, true) and not subLower:find('skin', 1, true) then
              local subDesc = type(cs.description) == 'string' and cs.description ~= '' and cs.description or subSlot
              found[#found + 1] = {name = sub, slot = subSlot, desc = subDesc, sub = true, parent = top}
            end
          end
        elseif lower:find('frame', 1, true) or lower:find('chassis', 1, true) then
          walk(child, depth + 1, ox + dx, oy + dy, oz + dz)
        end
      end
    end
  end
  walk(main, 0, 0, 0, 0)
  return found
end

-- the box around the car's own body (its nodes that are not running gear nor added parts)
S.targetBodyBounds = function(target)
  local vd = getVData(target:getID())
  if not (vd and vd.nodes) then return nil end
  local lo, hi = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  local count = 0
  for cid = 0, target:getNodeCount() - 1 do
    local nd = vd.nodes[cid]
    local added = type(nd) == 'table' and type(nd.name) == 'string' and (nd.name:find('^upa%d+_') or nd.name:find('^ups%w+_'))
    if type(nd) == 'table' and not added and not isWheelNode(vd, cid) and not S.isRunningGear(nd.partOrigin, '') then
      local p = vec3(target:getInitialNodePosition(cid))
      lo:set(math.min(lo.x, p.x), math.min(lo.y, p.y), math.min(lo.z, p.z))
      hi:set(math.max(hi.x, p.x), math.max(hi.y, p.y), math.max(hi.z, p.z))
      count = count + 1
    end
  end
  if count == 0 then return nil end
  return lo, hi
end

-- while a body swap's parts load (its preview, or the installed body: added part idx), a running gear
-- part of the donor comes empty. For the installed body, the body nodes it hung on are noted: the
-- body hangs on the car there (its mount points, like on the donor's own suspension and engine)
S.isBodyStub = function(ctx, partName, part)
  local idx = ctx and ctx.current
  local ex = idx and type(ctx.extras) == 'table' and ctx.extras[idx]
  local spec = S.bodyGhost or (type(ex) == 'table' and type(ex.frontEnd) == 'table' and ex.frontEnd.body and ex.frontEnd)
  if not spec then return false end
  -- a sub part ticked off in the body list
  for _, name in ipairs(type(spec) == 'table' and type(spec.skip) == 'table' and spec.skip or {}) do
    if name == partName then return true end
  end
  local st = part.slotType
  if type(st) == 'table' then st = table.concat(st, ' ') end
  if not S.isRunningGear(st, partName) then return false end
  if idx and type(S.bodyMounts) == 'table' then
    local mounts = S.bodyMounts[idx] or {}
    S.bodyMounts[idx] = mounts
    local own = {}
    for _, row in ipairs(type(part.nodes) == 'table' and part.nodes or {}) do
      if type(row) == 'table' and type(row[1]) == 'string' then own[row[1]] = true end
    end
    for _, sec in ipairs({'beams', 'triangles', 'quads', 'hydros', 'torsionbars'}) do
      for _, row in ipairs(type(part[sec]) == 'table' and part[sec] or {}) do
        if type(row) == 'table' then
          for k = 1, 4 do
            local v = row[k]
            if type(v) == 'string' and v ~= '' and v:sub(-1) ~= ':' and not own[v] then mounts['upa' .. idx .. '_' .. v] = true end
          end
        end
      end
    end
  end
  return true
end

-- a front end's / body's controllers come next to the car's own of the same names (door, hood and
-- tailgate latches, "Found duplicate controller" broke them): the vehicle controller stays the car's
-- alone, the others get the part's prefix on their name and on their settings section (a
-- controller reads its settings by its name). only(file): rename just those (an added part's
-- gauge screens). A gauge screen's data modules (gauges/customModules/...) keep their names: the
-- screen finds them by them ("Can't find controller: combustionEngineData" - no rpm, no needles),
-- and they hold no settings of their own, so the car's copy of one serves both.
S.renameExtraControllers = function(part, prefix, only)
  local rows = type(part) == 'table' and type(part.controller) == 'table' and part.controller
  if not rows then return end
  local keep = {}
  for i, row in ipairs(rows) do
    local file = type(row) == 'table' and row[1]
    if i == 1 or type(file) ~= 'string' or file == 'fileName' then
      keep[#keep + 1] = row -- the header, modifier rows
    elseif file:find('^gauges/customModules/') or (only and not only(file)) then
      keep[#keep + 1] = row -- as it is
    else
      local opts = type(row[2]) == 'table' and row[2] or nil
      local name = opts and type(opts.name) == 'string' and opts.name or file
      if name ~= 'vehicleController' and file ~= 'vehicleController' then
        local newName = prefix .. name
        if type(part[name]) == 'table' and part[newName] == nil then
          part[newName] = part[name]
          part[name] = nil
        end
        -- its sub parts' settings for it follow it (S.followRenamedSections)
        if type(S.renamedSections) == 'table' then
          S.renamedSections[prefix] = S.renamedSections[prefix] or {}
          S.renamedSections[prefix][name] = newName
        end
        if not opts then
          opts = {}
          row[2] = opts
        end
        opts.name = newName
        keep[#keep + 1] = row
      end
    end
  end
  part.controller = keep
end

-- a preview keeps only its HTML gauge screens (gauges/genericGauges: they read electrics, and skip
-- engine devices that aren't there), without the data modules they list (those need the engine a
-- preview doesn't run); nil when it has none
S.previewScreens = function(vehicle)
  local keep = {}
  for _, c in pairs(type(vehicle.controller) == 'table' and vehicle.controller or {}) do
    if type(c) == 'table' and c.fileName == 'gauges/genericGauges' then
      keep[#keep + 1] = c
      local sec = vehicle[c.name or c.fileName]
      if type(sec) == 'table' and type(sec.displayData) == 'table' then sec.displayData.customModules = nil end
    end
  end
  return #keep > 0 and keep or nil
end

-- a sub part of an added part that brings settings for a controller of its part that was renamed
-- (the digidash's cells fill in its screen's "gauge" section): they go to the renamed section, not
-- into the car's own controller of that name
S.followRenamedSections = function(part, prefix)
  local map = type(S.renamedSections) == 'table' and S.renamedSections[prefix]
  if type(part) ~= 'table' or type(map) ~= 'table' then return end
  for old, new in pairs(map) do
    if type(part[old]) == 'table' then
      if type(part[new]) == 'table' then
        tableMergeRecursive(part[new], part[old])
      else
        part[new] = part[old]
      end
      part[old] = nil
    end
  end
end

-- a gauge screen controller (an HTML gauge cluster, a navigation screen): an added dashboard's
-- would share the car's own "gauge" name and settings section and break one of the two clusters
S.isGaugeDisplay = function(file)
  if file:find('^gauges/customModules/') then return false end
  return file:find('^gauges/') ~= nil or file:find('Gauges$') ~= nil or file == 'beamNavigator'
end

-- for the load log: the nodes the 2 kHz physics step can least take (summed beam stiffness and
-- damping against the node's mass: w*dt over ~2 or c*dt/m over ~1 blows up at once), beams of no
-- length and nodes without a position - what a new body could bring
S.reportRiskiestNodes = function(vehicle)
  local opts = type(vehicle.options) == 'table' and vehicle.options or {}
  local defK, defD = tonumber(opts.beamSpring) or 4300000, tonumber(opts.beamDamp) or 580
  local defM = tonumber(opts.nodeWeight) or 25
  local k, d = {}, {}
  local zero, zeroList = 0, {}
  for _, b in pairs(type(vehicle.beams) == 'table' and vehicle.beams or {}) do
    if type(b) == 'table' and type(b.id1) == 'number' and type(b.id2) == 'number' and b.beamType ~= 5 then
      local s, dm = tonumber(b.beamSpring) or defK, tonumber(b.beamDamp) or defD
      if s ~= math.huge and s < 1e12 then
        k[b.id1] = (k[b.id1] or 0) + s
        k[b.id2] = (k[b.id2] or 0) + s
      end
      d[b.id1] = (d[b.id1] or 0) + dm
      d[b.id2] = (d[b.id2] or 0) + dm
      local n1, n2 = vehicle.nodes[b.id1], vehicle.nodes[b.id2]
      if n1 and n2 and n1.pos and n2.pos and n1.pos:distance(n2.pos) < 0.002 then
        zero = zero + 1
        if #zeroList < 6 then zeroList[#zeroList + 1] = tostring(n1.name) .. '-' .. tostring(n2.name) end
      end
    end
  end
  local list, noPos = {}, 0
  for cid, n in pairs(vehicle.nodes) do
    if type(n) == 'table' then
      if not n.pos or n.pos.x ~= n.pos.x then noPos = noPos + 1 end
      local m = math.max(0.001, tonumber(n.nodeWeight) or defM)
      local wdt = math.sqrt((k[n.cid or cid] or 0) / m) * 0.0005
      local cdt = (d[n.cid or cid] or 0) * 0.0005 / m
      list[#list + 1] = {n = n, m = m, wdt = wdt, cdt = cdt, risk = math.max(wdt / 2, cdt)}
    end
  end
  table.sort(list, function(a, b) return a.risk > b.risk end)
  local parts = {}
  for i = 1, math.min(8, #list) do
    local e = list[i]
    parts[#parts + 1] = string.format('%s (%s) %.2f kg w*dt %.2f c*dt/m %.2f', tostring(e.n.name), tostring(e.n.partOrigin), e.m, e.wdt, e.cdt)
  end
  log('I', logTag, 'node check, riskiest: ' .. table.concat(parts, '; '))
  -- by stiffness alone too: the car's own damped points (seats, tyres) fill the list above, and a
  -- light point near w*dt 2 (what blows up) hid behind them
  table.sort(list, function(a, b) return a.wdt > b.wdt end)
  local stiff = {}
  for i = 1, math.min(6, #list) do
    local e = list[i]
    stiff[#stiff + 1] = string.format('%s (%s) %.2f kg w*dt %.2f', tostring(e.n.name), tostring(e.n.partOrigin), e.m, e.wdt)
  end
  log('I', logTag, 'node check, stiffest: ' .. table.concat(stiff, '; '))
  if zero > 0 then log('W', logTag, string.format('node check: %d beams of no length (%s)', zero, table.concat(zeroList, ', '))) end
  if noPos > 0 then log('W', logTag, string.format('node check: %d nodes without a position', noPos)) end
end

-- a body swap with "hide my own body": the car's own body parts (all but its running gear) stay as
-- its frame - their nodes and beams hold the suspension, engine and the new body - but no longer
-- show or collide: their meshes and props go, their nodes and triangles stop colliding
S.hideOwnBody = function(vehicle, extras)
  local on, bodies = false, {}
  for i, ex in ipairs(type(extras) == 'table' and extras or {}) do
    if type(ex) == 'table' and type(ex.frontEnd) == 'table' and ex.frontEnd.body then
      bodies[#bodies + 1] = 'upa' .. i .. '_'
      if ex.frontEnd.hideOwn then on = true end
    end
  end
  if #bodies == 0 then return end
  -- the new body sits right over the car's frame, suspension and wheels (a taller car's wheels in a
  -- lower car's arches): the car and the body must not collide with each other or they blow apart
  -- at once. With the world, the road and other cars they still collide.
  local function inBody(n)
    if type(n.name) ~= 'string' then return false end
    for _, p in ipairs(bodies) do
      if n.name:sub(1, #p) == p then return true end
    end
    return false
  end
  local apart = 0
  for _, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and (inBody(n) or not (type(n.name) == 'string' and (n.name:find('^upa%d+_') or n.name:find('^ups%w+_')))) then
      if n.selfCollision ~= false then apart = apart + 1 end
      n.selfCollision = false
    end
  end
  log('I', logTag, string.format('body swap: the car and its new body don\'t collide with each other (%d nodes), with the world they do', apart))
  if not on then return end
  local partHidden = {}
  local function hiddenPart(origin)
    if type(origin) ~= 'string' or origin == '' then return false end
    if partHidden[origin] == nil then partHidden[origin] = not S.isRunningGear(origin, '') end
    return partHidden[origin]
  end
  local function own(n) return type(n) == 'table' and not (type(n.name) == 'string' and (n.name:find('^upa%d+_') or n.name:find('^ups%w+_'))) end
  local hiddenNode, nodes = {}, 0
  for _, n in pairs(vehicle.nodes) do
    if own(n) and type(n.cid) == 'number' and n.wheelID == nil and hiddenPart(n.partOrigin) and not S.isWheelGroup(n.group) then
      hiddenNode[n.cid] = true
      n.collision = false
      n.selfCollision = false
      nodes = nodes + 1
    end
  end
  local tris = 0
  for _, t in pairs(type(vehicle.triangles) == 'table' and vehicle.triangles or {}) do
    if type(t) == 'table' and hiddenNode[t.id1] and hiddenNode[t.id2] and hiddenNode[t.id3] then
      t.triangleType = 'NONCOLLIDABLE'
      tris = tris + 1
    end
  end
  local meshes, hiddenNames = 0, {}
  for _, fb in pairs(type(vehicle.flexbodies) == 'table' and vehicle.flexbodies or {}) do
    local g = type(fb) == 'table' and type(fb._group_nodes) == 'table' and fb._group_nodes
    if g and #g > 0 and hiddenNode[g[1]] and hiddenPart(fb.partOrigin) and not S.isWheelGroup(fb.group) and not S.isWheelGroup(fb['[group]']) then
      fb._group_nodes = {} -- no mesh is made for it
      meshes = meshes + 1
      hiddenNames[tostring(fb.partOrigin)] = true
    end
  end
  local names = {}
  for name, _ in pairs(hiddenNames) do names[#names + 1] = name end
  table.sort(names)
  log('I', logTag, 'body swap: meshes hidden of ' .. table.concat(names, ', '))
  local props = 0
  for k, p in pairs(type(vehicle.props) == 'table' and vehicle.props or {}) do
    if type(p) == 'table' and hiddenNode[tonumber(p.idRef)] and hiddenPart(p.partOrigin) then
      vehicle.props[k] = nil
      props = props + 1
    end
  end
  log('I', logTag, string.format('body swap: the car\'s own body hidden - %d nodes, %d triangles stop colliding, %d meshes and %d props gone; it stays as the frame under the new body',
    nodes, tris, meshes, props))
end

-- liveries of a donor (its "paint_design" parts): {skin = its global skin name, label}. A car's
-- livery switches its own materials to their "<material>.skin.<name>" versions; a donor's part
-- has none of those for the car's livery, so it gets its own donor livery (S.applyPartSkins).
S.donorSkins = function(model)
  S.skinListCache = S.skinListCache or {}
  if S.skinListCache[model] then return S.skinListCache[model] end
  local list, seen = {}, {}
  local okCtx, ioCtx = pcall(jbeamIO.startLoading, modelDirs(model))
  local okMap, map = false, nil
  if okCtx then okMap, map = pcall(jbeamIO.getAvailableSlotNameMap, ioCtx) end
  for _, name in ipairs(okMap and type(map) == 'table' and type(map.paint_design) == 'table' and map.paint_design or {}) do
    local okP, part = pcall(origGetPart, ioCtx, name)
    local skin = okP and type(part) == 'table' and (part.skinName or part.globalSkin)
    if type(skin) == 'string' and skin ~= '' and not seen[skin] then
      seen[skin] = true
      local info = type(part.information) == 'table' and part.information.name
      list[#list + 1] = {skin = skin, label = type(info) == 'string' and info or skin}
    end
  end
  table.sort(list, function(a, b) return a.label:lower() < b.label:lower() end)
  S.skinListCache[model] = list
  return list
end

-- the donor's materials of that livery, as {material, its livery version} pairs
S.skinOverrides = function(model, skin)
  S.skinMatCache = S.skinMatCache or {}
  local key = tostring(model) .. '|' .. tostring(skin)
  if S.skinMatCache[key] then return S.skinMatCache[key] end
  local list, seen = {}, {}
  local suffix = '.skin.' .. tostring(skin)
  for _, path in ipairs(FS:findFiles('/vehicles/' .. tostring(model) .. '/', '*materials.json', -1, true, false) or {}) do
    local okJ, data = pcall(jsonReadFile, path)
    for k, v in pairs(okJ and type(data) == 'table' and data or {}) do
      local name = type(v) == 'table' and type(v.name) == 'string' and v.name or k
      if type(name) == 'string' and #name > #suffix and name:sub(-#suffix) == suffix then
        local base = name:sub(1, #name - #suffix)
        if not seen[base] then
          seen[base] = true
          list[#list + 1] = {base, name}
        end
      end
    end
  end
  S.skinMatCache[key] = list
  return list
end

-- the donor liveries picked for a preview (all its meshes) or for added parts (their meshes),
-- as material overrides on those meshes: the car keeps its own livery
S.applyPartSkins = function(vehicle, marker)
  local function addTo(fb, overrides)
    local list = type(fb.materialOverride) == 'table' and fb.materialOverride or {}
    if #list == 2 and type(list[1]) == 'string' then list = {list} end
    for _, o in ipairs(overrides) do list[#list + 1] = {o[1], o[2]} end
    fb.materialOverride = list
  end
  local flexbodies = type(vehicle.flexbodies) == 'table' and vehicle.flexbodies or {}
  if marker.ghost then
    if type(marker.skin) ~= 'string' then return end
    local overrides = S.skinOverrides(marker.model, marker.skin)
    if #overrides == 0 then return end
    for _, fb in pairs(flexbodies) do
      if type(fb) == 'table' then addTo(fb, overrides) end
    end
    return
  end
  for i, ex in ipairs(type(marker.extraParts) == 'table' and marker.extraParts or {}) do
    if type(ex) == 'table' and type(ex.skin) == 'string' then
      local overrides = S.skinOverrides(ex.model, ex.skin)
      local prefix = 'upa' .. i .. '_'
      local meshes = 0
      for _, fb in pairs(flexbodies) do
        local first = type(fb) == 'table' and type(fb._group_nodes) == 'table' and vehicle.nodes[fb._group_nodes[1]]
        if first and type(first.name) == 'string' and first.name:sub(1, #prefix) == prefix then
          addTo(fb, overrides)
          meshes = meshes + 1
        end
      end
      log('I', logTag, string.format('extra part %d (%s): livery %s of %s on %d meshes (%d materials)', i, tostring(ex.part), ex.skin, tostring(ex.model), meshes, #overrides))
    end
  end
end

-- a combo of the donor's liveries (nothing when it has none); onPick(skin or nil) on a new pick
S.drawSkinPicker = function(id, model, current, onPick)
  local skins = S.donorSkins(model)
  if #skins == 0 then return end
  local shown = L('Be livery')
  for _, s in ipairs(skins) do
    if s.skin == current then shown = s.label end
  end
  if im.BeginCombo('Livery (donoro)##' .. id, shown) then
    if im.Selectable1('Be livery##' .. id .. 'none', current == nil) and current ~= nil then onPick(nil) end
    for _, s in ipairs(skins) do
      if ui_imgui.Selectable1(s.label .. '##' .. id .. s.skin, s.skin == current) and s.skin ~= current then onPick(s.skin) end
    end
    im.EndCombo()
  end
  if im.IsItemHovered() then im.SetTooltip('Tavo masinos livery netinka kitos masinos detalems - jos gauna savo masinos livery.') end
end

-- an installed part's donor livery changed in place
S.setExtraSkin = function(target, index, skin)
  local extras = deepcopy(getExtras(target:getID()))
  if not extras[index] then return end
  extras[index].skin = skin
  respawnWithExtras(target, extras)
end

-- an installed part's logic (its controllers, devices, triggers) switched off or back on, in place
S.setExtraLogic = function(target, index, on)
  local extras = deepcopy(getExtras(target:getID()))
  local ex = extras[index]
  if not ex then return end
  ex.noLogic = (not on) or nil
  if respawnWithExtras(target, extras) then
    msg(on and string.format('%s: vel su savo logika.', tostring(ex.part))
      or string.format('%s: be logikos - tik fizika, modelis ir kabliukai.', tostring(ex.part)), 5)
  end
end

-- the preview: centred on the car, its front at the car's front, its bottom at the car's front
-- bottom, and (autoScale) as wide as the car's own front end. A whole body (body; removeOwn then
-- hides the car's own body): centred on the car's own body, its bottom at that body's bottom, and
-- (autoScale) as long and as wide as it
S.spawnFrontEnd = function(target, model, parts, removeOwn, autoScale, skin, body, skip)
  if #parts == 0 then msg(body and 'Pasirink bent viena kebulo detale.' or 'Pasirink bent viena priekio detale.', 5) return end
  local spec = {parts = {}, removeOwn = (removeOwn and not body) or nil, body = body or nil, hideOwn = (removeOwn and body) or nil}
  for _, p in ipairs(parts) do spec.parts[#spec.parts + 1] = {name = p.name, offset = p.offset} end
  -- a body's sub parts ticked off: left out like its running gear (S.isBodyStub)
  local skipSet
  if body and type(skip) == 'table' and #skip > 0 then
    spec.skip = skip
    skipSet = {}
    for _, name in ipairs(skip) do skipSet[name] = true end
  end
  local preset = {mode = 'part', frontEnd = spec, rot = {0, 0, 0}, move = {0, 0, 0}, skin = skin}
  local dLo, dHi = S.donorFrontBounds(model, parts, body, skipSet)
  local tLo, tHi
  if body then tLo, tHi = S.targetBodyBounds(target) else tLo, tHi = S.targetFrontBounds(target) end
  if dLo then
    local c = (dLo + dHi) * 0.5
    preset.pivot = {c.x, c.y, c.z}
    if tLo and body then
      local sx, sy = 1, 1
      local dw, tw, dl, tl = dHi.x - dLo.x, tHi.x - tLo.x, dHi.y - dLo.y, tHi.y - tLo.y
      if autoScale and dw > 0.2 and tw > 0.2 and dl > 0.5 and tl > 0.5 then
        sx = math.max(0.6, math.min(1.6, tw / dw))
        sy = math.max(0.6, math.min(1.6, tl / dl))
      end
      local sz = (sx + sy) * 0.5
      preset.scale = S.scaleValue(sx, sy, sz)
      preset.move = {(tLo.x + tHi.x) * 0.5 - c.x, (tLo.y + tHi.y) * 0.5 - c.y, tLo.z - (c.z + (dLo.z - c.z) * sz)}
    elseif tLo then
      local s = 1
      local dw, tw = dHi.x - dLo.x, tHi.x - tLo.x
      if autoScale and dw > 0.2 and tw > 0.2 then s = math.max(0.6, math.min(1.6, tw / dw)) end
      preset.scale = s
      preset.move = {(tLo.x + tHi.x) * 0.5 - c.x, tLo.y - (c.y + (dLo.y - c.y) * s), tLo.z - (c.z + (dLo.z - c.z) * s)}
    end
  end
  spawnGhost(model, body and S.bodyName(model) or S.frontEndName(model), target, preset)
  if body then
    msg(string.format('Kebulas is %s: %d detales. Detale korteleje pastumdyk, pakeisk dydi ir spausk PRITVIRTINTI.', tostring(model), #parts), 8)
  else
    msg(string.format('Priekis is %s: %d detales. Detale korteleje pastumdyk, pakeisk dydi ir spausk PRITVIRTINTI.', tostring(model), #parts), 8)
  end
end

-- set the chosen parts at those tree paths (nil: back to each one's own part, '' empties the slot)
S.setTreeParts = function(cfg, list, value)
  for _, f in ipairs(list or {}) do
    local node = cfg.partsTree
    for _, slot in ipairs(f.path or {}) do
      node = type(node) == 'table' and type(node.children) == 'table' and node.children[slot] or nil
    end
    if type(node) == 'table' then
      node.chosenPartName = value or f.part
      node.children = nil
    end
    local last = f.path and f.path[#f.path]
    if last and type(cfg.parts) == 'table' and cfg.parts[last] ~= nil then cfg.parts[last] = value or f.part end
  end
end

local function spawnSelectedPart()
  local target = getPlayerVehicle(0)
  if not target then msg('Pirma isek i masina, ant kurios desi detale.') return end
  if not S.selectedModel or not S.selectedPartName then msg('Pasirink detale sarase.') return end
  if S.selectedIsEngine == 'radiator' then return S.applyRadiator(target, S.selectedModel, S.selectedPartName) end
  if S.selectedIsEngine == 'fi' then return S.applyForcedInduction(target, S.selectedModel, S.selectedPartName) end
  if not S.selectedIsEngine then
    -- a part that is mostly data (radiator...) or whose mesh hangs on its own car's body would be
    -- invisible on its own: it comes as its model only, as with the "Tik modelis" checkbox
    local meshOnly = S.meshOnlyPtr[0]
    local reason = S.meshOnlyReason(S.selectedModel, S.selectedPartName)
    if reason == 'data' then return S.installDataPart(target, S.selectedModel, S.selectedPartName) end
    if reason == 'empty' then msg(S.meshOnlyMessage(reason, S.selectedPartName), 6) return end
    if reason and not meshOnly then
      meshOnly = true
      msg(S.meshOnlyMessage(reason, S.selectedPartName), 8)
    elseif meshOnly and not reason then
      -- a hitch without physics has no coupler point: tell before it's placed
      local okT, tags = pcall(S.partCouplerTags, S.selectedModel, S.selectedPartName)
      if okT and #tags > 0 then
        msg(string.format('%s yra kablys (%s): jis veikia tik su fizika - 2 dalyje spausk "Su fizika".', tostring(S.selectedPartName), table.concat(tags, ', ')), 10)
      end
    end
    local preset
    if meshOnly then
      local meshNodes = S.meshNodesFor(S.selectedModel, S.selectedPartName)
      if #meshNodes == 0 then msg('Si detale neturi modelio (tik duomenys) - nera ka parodyti.', 6) return end
      preset = {mode = 'meshonly', meshNodes = meshNodes}
    end
    -- auto position: where the car's own part of the same kind is
    if S.autoFitPtr[0] then
      local okFit, move, carPart = pcall(S.autoFitMove, target, S.selectedModel, S.selectedPartName, preset and preset.meshNodes)
      if okFit and move then
        preset = preset or {}
        preset.move, preset.rot, preset.auto = move, {0, 0, 0}, true
        msg(string.format('Pastatyta ten, kur tavo masinos %s.', tostring(carPart)), 5)
      end
    end
    return spawnGhost(S.selectedModel, S.selectedPartName, target, preset)
  end
  if swapKinds[S.selectedIsEngine] then
    spawnPartSwapGhost(S.selectedModel, S.selectedPartName, target, S.selectedIsEngine)
  elseif S.selectedIsEngine == 'gearbox' then
    spawnGearboxGhost(S.selectedModel, S.selectedPartName, target)
  elseif S.selectedIsEngine then
    spawnEngineGhost(S.selectedModel, S.selectedPartName, target)
  else
    spawnGhost(S.selectedModel, S.selectedPartName, target, nil)
  end
end

-- the preview built again where it is now: at the size of its slider (scale), and model only or
-- with physics (meshOnly true / false; nil keeps its mode)
S.respawnGhost = function(e, meshOnly)
  local target = getVeh(e.targetId)
  if not target or not e.pivot then return end
  local preset = {
    move = {e.off[1][0], e.off[2][0], e.off[3][0]},
    rot = {e.rot[1][0], e.rot[2][0], e.rot[3][0]},
    pivot = {e.pivot.x, e.pivot.y, e.pivot.z},
    skin = e.skin,
    noLogic = e.noLogic,
    engine2 = e.engine2,
    skip = e.skip or {}, -- (an empty list: everything ticked, a subframe's engine too)
    cut = e.cut,
    subTree = e.subTree,
  }
  if e.engine2 then
    if e.scalePowerPtr then preset.scalePower = e.scalePowerPtr[0] else preset.scalePower = e.scalePower end
  end
  if e.mode == 'partswap' then
    -- a swap preview stays one (its "comes with" list changed)
    preset.mode, preset.kind, preset.replaces, preset.added, preset.mountRef = 'partswap', e.kind, e.replaces, e.added, e.mountRef
    preset.asRear = e.asRear
  elseif e.mode == 'engine' or e.mode == 'gearbox' then
    -- an engine / gearbox swap preview stays one (resized)
    preset.mode, preset.replaces, preset.home = e.mode, e.replaces, e.presetMove
    if e.scalePowerPtr then preset.scalePower = e.scalePowerPtr[0] else preset.scalePower = e.scalePower end
  end
  if e.perAxisPtr[0] then
    preset.scale = S.scaleValue(e.scaleAxis[1][0], e.scaleAxis[2][0], e.scaleAxis[3][0])
  else
    preset.scale = S.scaleValue(e.scale[0], e.scale[0], e.scale[0])
  end
  -- the per-axis sliders stay chosen, also at 1 / 1 / 1
  preset.perAxis = e.perAxisPtr[0] or nil
  if meshOnly == nil then meshOnly = e.mode == 'meshonly' end
  if e.frontEnd then
    -- a front end is never a model only part
    preset.frontEnd = e.frontEnd
    meshOnly = false
  end
  if meshOnly then
    local nodes = e.mode == 'meshonly' and e.meshNodes or S.meshNodesFor(e.model, e.partName)
    if not nodes or #nodes == 0 then msg('Si detale neturi modelio (tik duomenys) - nera ka parodyti.', 6) return end
    preset.mode, preset.meshNodes = 'meshonly', nodes
  elseif not e.frontEnd and e.mode ~= 'engine' and e.mode ~= 'gearbox' then
    local reason = S.meshOnlyReason(e.model, e.partName)
    if reason then msg(S.meshOnlyMessage(reason, e.partName), 8) return end
  end
  deleteEntry(e)
  spawnGhost(e.model, e.partName, target, preset)
end
S.rescaleGhost = function(e) S.respawnGhost(e, nil) end

-- take an installed part off the car again and turn it back into a movable ghost
local function editExtra(target, index)
  local ex = getExtras(target:getID())[index]
  if not ex then return end
  local preset = deepcopy(ex)
  if ex.meshOnly then preset.mode = 'meshonly' end
  -- its sub parts as picked in the Parts menu: back on it when attached again
  local alias = extraAlias(index)
  preset.subTree = S.treeChildren(target, function(n) return n.chosenPartName == alias end)
  removeExtra(target, index)
  spawnGhost(ex.model, ex.part, target, preset)
end

-- a copy of an installed part as a new preview, right where the part is (same place, turn and
-- size, the same Parts menu choices under it); the part itself stays on the car
S.copyExtra = function(target, index)
  local ex = getExtras(target:getID())[index]
  if not ex then return end
  local preset = deepcopy(ex)
  preset.mode = ex.meshOnly and 'meshonly' or 'part'
  local alias = extraAlias(index)
  preset.subTree = S.treeChildren(target, function(n) return n.chosenPartName == alias end)
  if type(preset.frontEnd) == 'table' then preset.frontEnd.replaced = nil end
  spawnGhost(ex.model, ex.part, target, preset)
  msg('Kopija atsirado toje pacioje vietoje - pastumdyk ja ir PRITVIRTINK.', 5)
end

-- a copy of a preview: one more preview of the same part, at the same place, turn and size
S.copyPreview = function(e)
  local target = getVeh(e.targetId)
  if not target then return end
  local preset = {
    mode = e.mode,
    meshNodes = e.meshNodes,
    frontEnd = e.frontEnd,
    skin = e.skin,
    noLogic = e.noLogic,
    engine2 = e.engine2,
    skip = e.skip,
    cut = e.cut,
    subTree = e.subTree,
    move = {e.off[1][0], e.off[2][0], e.off[3][0]},
    rot = {e.rot[1][0], e.rot[2][0], e.rot[3][0]},
    pivot = e.pivot and {e.pivot.x, e.pivot.y, e.pivot.z} or nil,
    scale = S.scaleValue(e.builtScale[1], e.builtScale[2], e.builtScale[3]),
    perAxis = e.perAxisPtr[0] or nil,
  }
  spawnGhost(e.model, e.partName, target, preset)
  msg('Kopija atsirado toje pacioje vietoje - pastumdyk ja ir PRITVIRTINK.', 5)
end

local function removeSwap(target)
  local swap = getSwap(target:getID())
  if swap then respawnWithSwap(target, nil, swap.replaces) end
end

local function removeGearboxSwap(target)
  local spec = getPA(target:getID()).gearboxSwap
  if type(spec) == 'table' then respawnWithGearboxSwap(target, nil, spec.replaces) end
end

local function editGearboxSwap(target)
  local spec = getPA(target:getID()).gearboxSwap
  if type(spec) ~= 'table' then return end
  local preset = deepcopy(spec)
  preset.mode = 'gearbox'
  preset.subTree = S.treeChildren(target, function(n) return n.chosenPartName == gearboxAlias end)
  preset.origTree = nil
  removeGearboxSwap(target)
  spawnGhost(spec.model, spec.part, target, preset)
end

local function setDrivetrain(target, spec)
  respawnWithConfig(target, function(cfg) cfg.partAttacher.drivetrain = spec end)
end

-- logic suspension: respawn the car with the sliders (and donor characters) of both axles
local function applySuspTune(target)
  local id = target:getID()
  local spec = {}
  for axle, kind in pairs({F = 'susp_F', R = 'susp_R'}) do
    local ui = suspUI[axle]
    local part = getTargetSuspension(id, kind)
    local changed = ui.donor or ui.lift[0] ~= 0 or ui.spring[0] ~= 1 or ui.damp[0] ~= 1 or ui.sway[0] ~= 1
    if part and changed then
      spec[axle] = {
        part = part,
        lift = ui.lift[0] / 100, -- the slider is in cm
        springMul = ui.spring[0], dampMul = ui.damp[0], swayMul = ui.sway[0],
        donor = ui.donor and deepcopy(ui.donor) or nil,
      }
    end
  end
  if next(spec) == nil then spec = nil end
  if respawnWithConfig(target, function(cfg) cfg.partAttacher.suspTune = spec end) then
    msg(spec and 'Pakabos nustatymai pritaikyti (logic).' or 'Pakaba grazinta i originalia.', 4)
  end
end

-- take the character (spring / damper / sway bar rates) of the suspension picked in the list
local function takeDonorCharacter(target, kind, model, partName)
  local rates = donorSuspensionRates(model, partName)
  if not rates or not (rates.spring or rates.damp or rates.sway) then
    msg('Nepavyko nuskaityti sios pakabos spyruokliu / amortizatoriu.', 6)
    return
  end
  local axle = kind == 'susp_F' and 'F' or 'R'
  suspUI[axle].donor = rates
  msg(string.format('%s charakteris: spyruokles %s N/m, slopinimas %s, stabilizatorius %s',
    partName, rates.spring and string.format('%.0f', rates.spring) or '-', rates.damp and string.format('%.0f', rates.damp) or '-',
    rates.sway and string.format('%.0f', rates.sway) or '-'), 8)
  applySuspTune(target)
end

-- final drive the car has now: product of gear ratios from the gearbox output down to a wheel
local function readFinalDrive(vehId)
  local vd = getVData(vehId)
  local pt = vd and vd.powertrain
  if type(pt) ~= 'table' then return nil end
  local byName, children = {}, {}
  for _, d in pairs(pt) do
    if type(d) == 'table' and type(d.name) == 'string' then byName[d.name] = d end
  end
  for _, d in pairs(byName) do
    if type(d.inputName) == 'string' then
      children[d.inputName] = children[d.inputName] or {}
      table.insert(children[d.inputName], d)
    end
  end
  local gearbox
  for _, d in pairs(byName) do
    if type(d.type) == 'string' and d.type:find('Gearbox$') then gearbox = d break end
  end
  if not gearbox then return nil end
  local function rec(d, ratio, depth)
    if depth > 20 then return nil end
    if d.connectedWheel then return ratio end
    for _, c in ipairs(children[d.name] or {}) do
      local r = rec(c, ratio * (tonumber(c.gearRatio) or 1), depth + 1)
      if r then return r end
    end
  end
  return rec(gearbox, 1, 0)
end

-- redo an engine swap made before version 2 with unique names, mount points and no self collision
local function upgradeEngineSwap(target)
  local swap = getSwap(target:getID())
  if not swap then return end
  local spec = deepcopy(swap)
  prepareEngineBundle(target, spec)
  if respawnWithSwap(target, spec, spec.replaces) then
    msg(string.format('Variklio swap pataisytas: %d tasku prisegta, %d atsinesta.', tableSize(spec.snapMap or {}), #(spec.importNodes or {})), 6)
  end
end

-- put the original engine back and turn the swapped one into a ghost again
local function editSwap(target)
  local swap = getSwap(target:getID())
  if not swap then return end
  local preset = deepcopy(swap)
  preset.mode = 'engine'
  removeSwap(target)
  spawnGhost(swap.model, swap.part, target, preset)
end

deleteEntry = function(e)
  entries[e.id] = nil
  if selectedEntryId == e.id then selectedEntryId = nil end
  local ghost = getVeh(e.id)
  if ghost then S.deleteVeh(ghost) end
end

--------------------------------------------------------------------------------
-- part / model lists
--------------------------------------------------------------------------------

-- what a model is, by the Type of its info.json: driven vehicles (Car, Truck, Heavy Machinery and any
-- type a mod brings: bus, motorcycle...) go straight in the list, trailers and static objects (props,
-- traffic dummies, test rigs, the walking unicycle) into folders of their own
S.modelGroups = {{id = 'trailer', label = 'Priekabos'}, {id = 'static', label = 'Statiniai objektai (props)'}}
S.staticModelTypes = {prop = true, traffic = true, debug = true, proptraffic = true, propparked = true}
S.modelGroupOf = function(m)
  local t = tostring(m.Type or ''):lower()
  if t == 'trailer' then return 'trailer' end
  if S.staticModelTypes[t] or m.key == 'unicycle' then return 'static' end
  return 'drive'
end

local function loadModelList()
  S.modelList = {}
  local ok, res = pcall(core_vehicles.getModelList, true)
  if ok and res and res.models then
    for _, m in ipairs(res.models) do
      if type(m) == 'table' and m.key then
        -- (a mod's info.json may give its brand or name as something else than text)
        local brand = type(m.Brand) == 'string' and m.Brand or ''
        local name = (type(m.Name) == 'string' or type(m.Name) == 'number') and tostring(m.Name) or tostring(m.key)
        local label = (brand ~= '' and (brand .. ' ') or '') .. name
        local okG, group = pcall(S.modelGroupOf, m)
        table.insert(S.modelList, {key = m.key, label = label .. '  [' .. tostring(m.key) .. ']', group = okG and group or 'drive'})
      end
    end
  end
  table.sort(S.modelList, function(a, b) return a.label:lower() < b.label:lower() end)
end

-- (a label that is not text - a mod part's broken slot type - sorts as its text form: in v1.4.6 it
-- stopped the part list half way, after the categories and before every swap folder)
local function sortByLabel(list)
  table.sort(list, function(a, b) return tostring(a.label):lower() < tostring(b.label):lower() end)
end

-- builds S.partList (flat, for search) and S.partCategories / S.otherCategories (folders by slot)
local function loadPartList(model)
  S.partIoCtx, S.partMain, S.partEntries, S.slotCache, S.treeChoice = nil, nil, {}, {}, {}
  S.partList, S.partCategories, S.otherCategories, S.engineList, S.gearboxList = {}, {}, {}, {}, {}
  S.suspLists = {susp_F = {}, susp_R = {}, sub_F = {}, sub_R = {}}
  S.partListModel = model
  S.selectedPartName = nil
  S.selectedIsEngine = nil
  local dirs = modelDirs(model)
  local ok, res = pcall(function()
    local ioCtx = jbeamIO.startLoading(dirs)
    return {jbeamIO.getAvailableParts(ioCtx), jbeamIO.getAvailableSlotNameMap(ioCtx), ioCtx}
  end)
  if not ok or type(res) ~= 'table' or type(res[1]) ~= 'table' then
    log('E', logTag, 'unable to list parts of ' .. tostring(model) .. ': ' .. tostring(res))
    return
  end
  local parts, slotMap, ioCtx = res[1], res[2] or {}, res[3]
  -- for the slot tree (like the game's Parts menu): the model's parts by slot, from its main part down
  S.partIoCtx, S.partSlotMap, S.slotCache, S.treeChoice = ioCtx, slotMap, {}, {}
  local okMain, mainName = pcall(jbeamIO.getMainPartName, ioCtx)
  S.partMain = okMain and mainName or nil

  -- slot type -> readable name ("Front Bumper"), from the slots the parts offer
  local slotDesc = {}
  for _, desc in pairs(parts) do
    if type(desc) == 'table' and type(desc.slotInfoUi) == 'table' then
      for slotName, s in pairs(desc.slotInfoUi) do
        if type(s) == 'table' then
          local d = type(s.description) == 'string' and s.description ~= '' and s.description or nil
          local types = type(s.allowTypes) == 'table' and s.allowTypes or {s.type or slotName}
          for _, t in ipairs(types) do
            if type(t) == 'string' and (not slotDesc[t] or slotDesc[t] == t) then slotDesc[t] = d or t end
          end
        end
      end
    end
  end

  local partEntries = {}
  for name, desc in pairs(parts) do
    local d = type(desc) == 'table' and type(desc.description) == 'string' and desc.description or ''
    local label = (d ~= '' and d ~= name) and (d .. '  (' .. name .. ')') or name
    local p = {name = name, label = label, lower = label:lower()}
    partEntries[name] = p
    table.insert(S.partList, p)
  end
  sortByLabel(S.partList)
  S.partEntries = partEntries

  -- folders: slots this model offers on top (merged by readable name), the rest under "Kita". A slot
  -- type that is not text (a mod part's "slotType" written wrong, e.g. a list in a list) is left out
  -- and named in the log with its parts, so the mod can be found
  local byLabel, byOther = {}, {}
  local badTypes = {}
  -- the parts are read with the game's own function (another mod's wrapper around it can't break
  -- the list); each part on its own: one that fails is skipped and its mod named (S.notePartProblem)
  local getPartSafe = origGetPart or jbeamIO.getPart
  local function eachPart(what, name, fn)
    local okP, part, file = pcall(getPartSafe, ioCtx, name)
    if not okP then
      S.notePartProblem(name, nil, part, what)
      return
    end
    if type(part) ~= 'table' then return end
    local okF, err = pcall(fn, part)
    if not okF then S.notePartProblem(name, file, err, what) end
  end
  for slotType, names in pairs(slotMap) do
    local folder
    if type(slotType) ~= 'string' then
      local some = {}
      for i = 1, math.min(5, type(names) == 'table' and #names or 0) do some[#some + 1] = tostring(names[i]) end
      badTypes[#badTypes + 1] = string.format('%s (%s)', type(slotType), table.concat(some, ', '))
      -- its mod, by the file of its first part
      local first = type(names) == 'table' and names[1]
      if first then
        local okP, _, file = pcall(getPartSafe, ioCtx, first)
        S.notePartProblem(first, okP and file or nil, 'its "slotType" is not text', 'part list')
      end
    elseif slotType == 'main' then
      folder = byLabel['Kebulas (main)'] or {label = 'Kebulas (main)', parts = {}}
      byLabel[folder.label] = folder
    elseif slotDesc[slotType] then
      local label = slotDesc[slotType]
      folder = byLabel[label] or {label = label, parts = {}}
      byLabel[label] = folder
    else
      folder = byOther[slotType] or {label = slotType, parts = {}}
      byOther[slotType] = folder
    end
    for _, name in ipairs(folder and type(names) == 'table' and names or {}) do
      if partEntries[name] then table.insert(folder.parts, partEntries[name]) end
    end
  end
  if #badTypes > 0 then
    log('W', logTag, string.format('part list of %s: %d slot types are not text (a mod\'s part with a broken "slotType"), left out - its parts: %s',
      tostring(model), #badTypes, table.concat(badTypes, '; ', 1, math.min(10, #badTypes))))
  end
  -- each swap folder on its own: one odd part a mod brought must not leave the others empty
  local function guarded(what, fn)
    local okB, errB = pcall(fn)
    if not okB then log('E', logTag, string.format('part list of %s: the %s folder failed: %s', tostring(model), what, tostring(errB))) end
  end
  for _, f in pairs(byLabel) do
    if #f.parts > 0 then sortByLabel(f.parts) table.insert(S.partCategories, f) end
  end
  for _, f in pairs(byOther) do
    if #f.parts > 0 then sortByLabel(f.parts) table.insert(S.otherCategories, f) end
  end
  sortByLabel(S.partCategories)
  sortByLabel(S.otherCategories)

  -- engine swap folder: real combustion engines that fit this model's engine slot (one odd engine
  -- part is skipped, not the whole folder)
  guarded('engine swap', function()
    for slotType, names in pairs(slotMap) do
      if slotDesc[slotType] and type(slotType) == 'string' and slotType:lower():find('engine', 1, true) then
        for _, name in ipairs(names) do
          eachPart('engine swap', name, function(part)
            if not isEnginePart(part) then return end
            local info = engineInfo(part) or {}
            local base = partEntries[name] and partEntries[name].label or name
            local extra = (tonumber(info.kw) and info.kw > 0) and string.format('   ~%d kW', math.floor(info.kw + 0.5)) or ''
            if tonumber(info.maxRPM) then extra = extra .. string.format(', %d rpm', math.floor(info.maxRPM)) end
            if type(info.fuel) == 'string' then extra = extra .. ', ' .. info.fuel end
            table.insert(S.engineList, {name = name, label = base .. extra})
          end)
        end
      end
    end
  end)
  sortByLabel(S.engineList)

  -- gearbox swap folder: parts with a gearbox device in the slots this model offers
  guarded('gearbox swap', function()
    for slotType, names in pairs(slotMap) do
      if slotDesc[slotType] and type(slotType) == 'string' and isTransmissionSlot({name = slotType}) then
        for _, name in ipairs(names) do
          eachPart('gearbox swap', name, function(part)
            if not isGearboxPart(part) then return end
            local kind = ''
            for _, row in ipairs(part.powertrain) do
              if type(row) == 'table' and type(row[1]) == 'string' and row[1]:find('Gearbox$') then kind = row[1]:gsub('Gearbox$', '') end
            end
            local base = partEntries[name] and partEntries[name].label or name
            table.insert(S.gearboxList, {name = name, label = base .. '   [' .. kind .. ']'})
          end)
        end
      end
    end
  end)
  sortByLabel(S.gearboxList)

  -- suspension swap folders: front / rear by where the part's nodes sit; subframes too (a whole
  -- subframe with its suspension, hubs and what else it carries swaps in for the car's subframe)
  guarded('suspension swap', function()
    for slotType, names in pairs(slotMap) do
      if slotDesc[slotType] and type(slotType) == 'string' and (S.isSuspensionText(slotType) or S.isSubframeText(slotType)) then
        for _, name in ipairs(names) do
          eachPart('suspension swap', name, function(part)
            if not isSuspensionPart(part, name, 'any') then return end
            local kind = suspensionKind(part, name)
            -- a subframe goes to its own folder (its swap is a kind of its own)
            if isSuspensionPart(part, name, 'sub') and not isSuspensionPart(part, name) then kind = 'sub_' .. kind:sub(-1) end
            local base = partEntries[name] and partEntries[name].label or name
            if S.suspLists[kind] then table.insert(S.suspLists[kind], {name = name, label = base}) end
          end)
        end
      end
    end
  end)
  sortByLabel(S.suspLists.susp_F)
  sortByLabel(S.suspLists.susp_R)
  sortByLabel(S.suspLists.sub_F)
  sortByLabel(S.suspLists.sub_R)

  -- turbo / supercharger folder: parts with a forced induction section of their own
  S.fiList = {}
  -- radiator folder: parts with cooling data (radiator area / effectiveness)
  S.radiatorList = {}
  guarded('turbo / radiator', function()
    for name, p in pairs(partEntries) do
      eachPart('turbo / radiator', name, function(part)
        if type(part.turbocharger) == 'table' or type(part.supercharger) == 'table' then
          local kind = (type(part.turbocharger) == 'table' and type(part.supercharger) == 'table') and 'turbo + supercharger'
            or type(part.turbocharger) == 'table' and 'turbo' or 'supercharger'
          table.insert(S.fiList, {name = name, label = p.label .. '   [' .. kind .. ']'})
        end
        local data = S.radiatorData(part)
        if type(data) == 'table' then
          local info = string.format('   [plotas %s, efekt. %s%s]', tostring(data.radiatorArea or '-'), tostring(data.radiatorEffectiveness or '-'),
            data.radiatorFanType and (', ' .. tostring(data.radiatorFanType)) or '')
          table.insert(S.radiatorList, {name = name, label = p.label .. info})
        end
      end)
    end
  end)
  sortByLabel(S.radiatorList)
  sortByLabel(S.fiList)
  S.startClassify(model)
end

--------------------------------------------------------------------------------
-- the search in all cars ("Visose masinose"): every car's parts - mods' too - in one list, with
-- their Parts menu names and their car. Read straight from the cars' jbeam files a few ms a frame
-- (S.idxStep) and kept on disk (S.idxFile): the next game reads again only the files that changed
-- (size / time). A part of /vehicles/common/ is listed once, as a common part. Static props are
-- left out, so are parts with nothing to put on a car (no points, models, props, devices or slots).
--------------------------------------------------------------------------------
S.idxFile = '/settings/partAttacher/partindex.json'
-- a part is {name, menu name, slot type, 's' for a turning steering wheel}; a saved list of
-- another version is read again
S.idxVersion = 2
S.allCarsPtr = im.BoolPtr(false)

-- a part's menu name: a text, or a translation key with its values ({txt, ctx}) as the game reads it
S.idxName = function(n)
  if type(n) == 'string' then return n end
  if type(n) ~= 'table' or type(n.txt) ~= 'string' then return '' end
  local ok, r = pcall(function()
    local loc = extensions.core_locales
    if n.ctx and loc and loc.contextTranslate then return loc.contextTranslate(n.txt, n.ctx) end
    return _tr and _tr(n.txt) or n.txt
  end)
  return ok and type(r) == 'string' and r or n.txt
end

-- a turning steering wheel model (a "steering" prop): the interior swap's wheels need one
S.idxHasSteering = function(part)
  local pr = part.props
  if type(pr) ~= 'table' or type(pr[1]) ~= 'table' then return false end
  local fc
  for i, h in ipairs(pr[1]) do if h == 'func' then fc = i end end
  for i = 2, fc and #pr or 0 do
    if type(pr[i]) == 'table' and pr[i][fc] == 'steering' then return true end
  end
  return false
end

S.idxUseful = function(part)
  for _, k in ipairs({'nodes', 'flexbodies', 'props', 'powertrain', 'energyStorage', 'controller', 'slots', 'slots2'}) do
    if type(part[k]) == 'table' and #part[k] > 1 then return true end
  end
  return false
end

-- a file's size and time: read again when they change
S.idxStamp = function(file)
  local ok, st = pcall(function() return FS:stat(file) end)
  if ok and type(st) == 'table' then return tostring(st.filesize) .. ':' .. tostring(st.modtime) end
  return '?'
end

S.idxStart = function()
  if S.idx then return end
  if not S.modelList then loadModelList() end
  local saved
  pcall(function() saved = jsonReadFile(S.idxFile) end)
  local dirs, labels = {{dir = '/vehicles/common/', model = 'common'}}, {}
  for _, m in ipairs(S.modelList or {}) do
    if m.group ~= 'static' then
      dirs[#dirs + 1] = {dir = '/vehicles/' .. m.key .. '/', model = m.key}
      labels[m.key] = m.label
    end
  end
  S.idx = {dirs = dirs, d = 0, labels = labels, queue = {}, q = 0, files = {},
    old = type(saved) == 'table' and saved.v == S.idxVersion and type(saved.files) == 'table' and saved.files or {}}
end

-- every frame (onUpdate) while the list is not done: first the cars' file lists (a file read before
-- and not changed comes from the saved list), then the new and changed files, then the list
S.idxStep = function(budget)
  local x = S.idx
  if not x or x.done then return end
  local t0 = os.clock()
  while x.d < #x.dirs and os.clock() - t0 < budget do
    x.d = x.d + 1
    local d = x.dirs[x.d]
    local okF, files = pcall(function() return FS:findFiles(d.dir, '*.jbeam', -1, false, false) end)
    for _, f in ipairs(okF and type(files) == 'table' and files or {}) do
      local st = S.idxStamp(f)
      local o = x.old[f]
      if type(o) == 'table' and o.st == st and o.m == d.model and type(o.p) == 'table' then
        x.files[f] = o
      else
        x.queue[#x.queue + 1] = {f = f, m = d.model, st = st}
      end
    end
  end
  if x.d < #x.dirs then return end
  while x.q < #x.queue and os.clock() - t0 < budget do
    x.q = x.q + 1
    local job = x.queue[x.q]
    local okR, data = pcall(jsonReadFile, job.f)
    local list = {}
    for name, part in pairs(okR and type(data) == 'table' and data or {}) do
      if type(name) == 'string' and type(part) == 'table' and (type(part.slotType) == 'string' or type(part.slotType) == 'table')
        and S.idxUseful(part) then
        local info = type(part.information) == 'table' and part.information or {}
        local slot = type(part.slotType) == 'string' and part.slotType or tostring(part.slotType[1] or '')
        list[#list + 1] = {name, S.idxName(info.name), slot, S.idxHasSteering(part) and 's' or ''}
      end
    end
    x.files[job.f] = {st = job.st, m = job.m, p = list}
    x.dirty = true
  end
  if x.q < #x.queue then return end
  -- the list to search: "Rear Diffuser (etk800_diffuser_R)", its car, its slot type
  local out, cars = {}, {}
  for _, e in pairs(x.files) do
    for _, p in ipairs(type(e.p) == 'table' and e.p or {}) do
      if type(p[1]) == 'string' then
        local d = type(p[2]) == 'string' and p[2] or ''
        local label = (d ~= '' and d ~= p[1]) and (d .. '  (' .. p[1] .. ')') or p[1]
        local car = x.labels[e.m] or tostring(e.m)
        out[#out + 1] = {name = p[1], model = e.m, label = label, slot = tostring(p[3] or ''), steer = p[4] == 's',
          lower = (label .. ' ' .. car .. ' ' .. tostring(p[3] or '')):lower()}
        cars[e.m] = true
      end
    end
  end
  table.sort(out, function(a, b) return a.lower < b.lower end)
  x.list, x.cars, x.done = out, tableSize(cars), true
  if x.dirty then
    pcall(function()
      if not FS:directoryExists('/settings/partAttacher/') then FS:directoryCreate('/settings/partAttacher/', true) end
      jsonWriteFile(S.idxFile, {v = S.idxVersion, files = x.files}, false)
    end)
  end
  log('I', logTag, string.format('search in all cars: %d parts of %d cars (%d files read, %d from the saved list)',
    #out, x.cars, #x.queue, tableSize(x.files) - #x.queue))
  x.old, x.queue = nil, {}
end

-- how far the list is read, in percent (the file lists a tenth, the files the rest)
S.idxProgress = function()
  local x = S.idx
  if not x or x.done then return 100 end
  local pct = x.d < #x.dirs and 10 * x.d / math.max(1, #x.dirs) or 10 + 90 * x.q / math.max(1, #x.queue)
  return math.floor(pct)
end

-- the parts whose name, car or slot has every word of the search (kept while the search stays)
S.idxSearch = function(s)
  local x = S.idx
  if x.hitsFor == s then return x.hits end
  local words = {}
  for w in s:gmatch('%S+') do words[#words + 1] = w end
  local hits = {}
  for _, p in ipairs(x.list) do
    local ok = true
    for _, w in ipairs(words) do
      if not p.lower:find(w, 1, true) then ok = false break end
    end
    if ok then hits[#hits + 1] = p end
  end
  x.hitsFor, x.hits = s, hits
  return hits
end

--------------------------------------------------------------------------------
-- parts that would do nothing on a car leave the list: no points, no model, no slots and no
-- devices (a lamp's bulb - its light hangs on the lamp's points -, an ECU's tune). The spawn button
-- refuses those anyway (S.partReason 'empty'). A part with devices but no model ('data': a truck's
-- air compressor, a tank) stays, marked, its tooltip says what it adds. Every part has to be read
-- for that: a few ms a frame (S.tickClassify), so picking a car doesn't stop the game.
--------------------------------------------------------------------------------
S.partKind, S.partData, S.hiddenParts = {}, {}, 0

-- the device / tank / controller types read out to the user
S.dataWords = {
  airCompressor = 'oro kompresorius', pressureTank = 'oro balionas', fuelTank = 'kuro bakas',
  electricBattery = 'baterija', n2oTank = 'azoto (N2O) balionas', electricMotor = 'elektros variklis',
}

S.startClassify = function(model)
  S.partKind, S.partData, S.hiddenParts = {}, {}, 0
  local names = {}
  for _, p in ipairs(S.partList or {}) do names[#names + 1] = p.name end
  S.classify = {model = model, names = names, i = 0}
end

-- the devices, tanks and controllers a part adds (their types)
S.partDataTypes = function(part)
  local list, seen = {}, {}
  for _, key in ipairs({'powertrain', 'energyStorage', 'controller'}) do
    for _, row in ipairs(type(part[key]) == 'table' and part[key] or {}) do
      local t = type(row) == 'table' and row[1]
      if type(t) == 'string' and t ~= '' and t ~= 'type' and t ~= 'fileName' and not seen[t] then
        seen[t] = true
        list[#list + 1] = t
      end
    end
  end
  return list
end

-- the tooltip's words for a 'data' part, in the window's language
S.dataWordsOf = function(name)
  local out = {}
  for _, t in ipairs(S.partData[name] or {}) do out[#out + 1] = L(S.dataWords[t] or t) end
  return #out > 0 and table.concat(out, ', ') or '?'
end

S.tickClassify = function()
  local c = S.classify
  if not c then return end
  if c.model ~= S.partListModel or not S.partIoCtx then S.classify = nil return end
  local getPart = origGetPart or jbeamIO.getPart
  local t0 = os.clock()
  while c.i < #c.names and os.clock() - t0 < 0.004 do
    c.i = c.i + 1
    local name = c.names[c.i]
    local okP, part = pcall(getPart, S.partIoCtx, name)
    if okP and type(part) == 'table' then
      local okR, reason = pcall(S.partReason, part, S.partIoCtx)
      if okR and (reason == 'empty' or reason == 'data') then
        S.partKind[name] = reason
        if reason == 'data' then S.partData[name] = S.partDataTypes(part) end
      end
    end
  end
  if c.i < #c.names then return end
  S.classify = nil
  -- the lists and folders without them (the slot tree skips them as it draws)
  local function keep(list)
    local out = {}
    for _, p in ipairs(list or {}) do if S.partKind[p.name] ~= 'empty' then out[#out + 1] = p end end
    return out
  end
  local before = #(S.partList or {})
  S.partList = keep(S.partList)
  S.hiddenParts = before - #S.partList
  for _, key in ipairs({'partCategories', 'otherCategories'}) do
    local folders = {}
    for _, f in ipairs(S[key] or {}) do
      f.parts = keep(f.parts)
      if #f.parts > 0 then folders[#folders + 1] = f end
    end
    S[key] = folders
  end
  log('I', logTag, string.format('part list of %s: %d parts with nothing to put on a car hidden', tostring(c.model), S.hiddenParts))
end

--------------------------------------------------------------------------------
-- part picture on hover: the mouse resting on a part in the list shows its model in a tooltip.
-- The part is spawned as a frozen ghost (every node fixed, see onJbeamLoadingPhase2) high above
-- the camera, a render view draws only that object (focus objects mode) and saves the picture,
-- so the next time it shows at once. In multiplayer nothing is spawned (BeamMP would send the
-- ghost to every player): only the pictures saved before show.
--------------------------------------------------------------------------------
S.hov = {rest = 0, idle = 0}
S.hoverPtr = im.BoolPtr(true)
-- new pictures (a model's batch, a hovered part without one) only when ticked; off by default
S.makePicsPtr = im.BoolPtr(S.makePicsSaved == true)
S.thumbDir = '/settings/partAttacher/thumbs/'
S.thumbRes = {384, 288}
S.thumbTex = {}
S.hoverViewName = 'partAttacherHover'

S.thumbFile = function(model, part)
  return S.thumbDir .. (tostring(model):gsub('[^%w_%-]', '_')) .. '/' .. (tostring(part):gsub('[^%w_%-%.]', '_')) .. '.png'
end

S.isMP = function()
  local mp = rawget(_G, 'MPCoreNetwork')
  if type(mp) ~= 'table' or type(mp.isMPSession) ~= 'function' then return false end
  local ok, res = pcall(mp.isMPSession)
  return ok and res == true
end

-- after a part's Selectable: the mouse on it asks for its picture (S.tickHover), the tooltip shows it
S.partHover = function(name)
  if not S.hoverPtr[0] or not S.selectedModel or type(name) ~= 'string' or not im.IsItemHovered() then return end
  local h = S.hov
  h.want, h.wantModel = name, S.selectedModel
  local show = h.show
  if not show or show.key ~= S.selectedModel .. '/' .. name then return end
  im.BeginTooltip()
  if show.tex then
    im.Image(show.tex:getID(), im.ImVec2(S.px(256), S.px(192)))
  else
    imText(show.text)
  end
  im.TextColored(im.ImVec4(0.6, 0.6, 0.6, 1), name)
  im.EndTooltip()
end

-- every frame after the window: a part hovered long enough gets its saved picture or a ghost
S.tickHover = function(dt)
  local h = S.hov
  local model, part = h.wantModel, h.want
  h.want = nil
  dt = math.min(dt, 0.1) -- a spawn's hitch must not count as time the picture had to render
  if h.ghost then S.hoverGhostTick(dt) end
  local key = part and (model .. '/' .. part) or nil
  if key ~= h.key then h.key, h.rest = key, 0 else h.rest = h.rest + dt end
  if not key then
    -- the ghost and its view stay 2 s (the mouse may go back to the same part), then go
    h.idle = h.idle + dt
    if h.idle > 2 and (h.ghost or h.show) then S.hoverStop() end
    return
  end
  h.idle = 0
  -- the spawn waits two frames, so "loading" is on screen before the spawn's hitch
  local sp = h.spawnNext
  if sp then
    sp.frames = sp.frames - 1
    if sp.key ~= key then h.spawnNext = nil
    elseif sp.frames <= 0 then
      h.spawnNext = nil
      S.hoverSpawn(sp.model, sp.part, sp.file, sp.key)
    end
    return
  end
  if h.rest < 0.25 or (h.show and h.show.key == key) then return end
  -- a part with devices but no model: what it adds, in words
  if S.partKind[part] == 'data' then
    S.hoverDeleteGhost()
    h.show = {key = key, text = string.format('Be modelio - ant masinos prideda: %s', S.dataWordsOf(part))}
    return
  end
  local file = S.thumbFile(model, part)
  if FS:fileExists(file) then
    S.hoverDeleteGhost()
    if not S.thumbTex[file] then S.thumbTex[file] = im.ImTextureHandler(file) end
    h.show = {key = key, tex = S.thumbTex[file]}
  elseif S.isMP() then
    S.hoverDeleteGhost()
    h.show = {key = key, text = 'Multiplayer: rodomi tik jau issaugoti vaizdai.'}
  elseif not S.makePicsPtr[0] then
    -- no loads (they stutter) until "take part pictures" is ticked
    S.hoverDeleteGhost()
    h.show = {key = key, text = 'Vaizdo dar nera - pazymek "Daryti detaliu vaizdus" po sarasu.'}
  else
    S.hoverDeleteGhost()
    h.show = {key = key, text = 'Kraunamas vaizdas...'}
    h.spawnNext = {model = model, part = part, file = file, key = key, frames = 2}
  end
end

S.hoverSpawn = function(model, part, file, key)
  S.hoverDeleteGhost()
  local h = S.hov
  h.show = {key = key, text = 'Kraunamas vaizdas...'}
  -- high above the camera: out of sight, and nothing there for the ghost to stand in
  local pos = core_camera.getPosition() + vec3(0, 0, 300)
  local config = {mainPartName = part, partAttacher = {ghost = true, hover = true, model = model}}
  -- a part with no points of its own for its mesh (flashers on the body, a trailer's air tanks on
  -- its frame) won't load alone: it comes as its model on its car's points, like its preview
  -- (spawnSelectedPart); one with no model at all has nothing to show
  local okR, reason = pcall(S.meshOnlyReason, model, part)
  reason = okR and reason or nil
  if reason then
    local okN, nodes = pcall(S.meshNodesFor, model, part)
    if reason == 'data' or reason == 'empty' or not okN or type(nodes) ~= 'table' or #nodes == 0 then
      h.show.text = 'Si detale neturi modelio (tik duomenys) - nera ka parodyti.'
      return
    end
    config.partAttacher.meshOnly = {nodes = nodes}
  end
  local ok, veh = pcall(core_vehicles.spawnNewVehicle, model, {config = config, pos = pos, rot = quat(0, 0, 0, 1), autoEnterVehicle = false, safeSpawn = false})
  if not ok or not veh or type(veh) == 'boolean' or not veh.getID then
    log('W', logTag, 'part picture: ' .. tostring(part) .. ' did not spawn: ' .. tostring(veh))
    h.show.text = 'Sios detales vaizdo nera.'
    return
  end
  h.ghost = {vid = veh:getID(), key = key, file = file, age = 0, frames = 0, shown = 0}
end

S.hoverGhostTick = function(dt)
  local h, g = S.hov, S.hov.ghost
  g.age = g.age + dt
  local veh = getVeh(g.vid)
  if not veh then
    S.hoverDeleteGhost()
    if h.show and h.show.key == g.key then h.show = {key = g.key, text = 'Sios detales vaizdo nera.'} end
    return
  end
  -- the camera goes on right after the spawn (the view is live: the meshes show as they come); a
  -- box not there yet gets up to 1 s
  if not g.view then
    if not S.hoverAim(g, veh) then
      if g.age < 1 then return end
      S.hoverDeleteGhost()
      h.show = {key = g.key, text = 'Sios detales vaizdo nera.'}
      return
    end
    -- a new handle each time: the view behind the name is a new one
    h.show = {key = g.key, tex = im.ImTextureHandler('#' .. S.hoverViewName), live = true}
    return
  end
  -- the picture is saved once the view has drawn it for a while
  g.frames = g.frames + 1
  g.shown = g.shown + dt
  if not g.saved and g.frames >= 10 and g.shown >= 0.4 then
    g.saved = true
    if S.savePicture(g.view, g.file) then log('I', logTag, 'part picture ' .. g.file .. ' saved') end
  end
end

-- a render view that draws only the given vehicle (focus objects mode), in the main view's
-- brightness (as the game's thumbnails take it)
S.makeView = function(name, veh)
  local w, ht = S.thumbRes[1], S.thumbRes[2]
  local v = RenderViewManagerInstance:getOrCreateView(name)
  v.luaOwned = true
  v.renderCubemap = false
  v.renderEditorIcons = false
  v.resolution = Point2I(w, ht)
  v.viewPort = RectI(0, 0, w, ht)
  v.namedTexTargetColor = name
  v.clearColor = ColorI(40, 44, 52, 255)
  pcall(function()
    local le = scenetree.findObject('PostEffectLocalExposureObject')
    local main = RenderViewManagerInstance:getView('main')
    if le and le.autoExposure ~= true then
      v.useManualEV, v.manualEV = true, le.manualEV
    elseif main and (main.currentExposure or 0) > 0 then
      v.useManualEV, v.currentExposure = false, main.currentExposure
    end
  end)
  v:enterFocusObjectsMode()
  v:addFocusObject(veh)
  return v
end

-- the view's camera from the front left and a bit above (spawned unturned, like quatFromDir(+Y), a
-- ghost faces +Y and its left is -X), far enough for a ball of radius r around c to fit
S.aimView = function(v, c, r)
  local w, ht = S.thumbRes[1], S.thumbRes[2]
  local fov = 30 -- across; the height gets less
  local halfV = math.atan(math.tan(math.rad(fov) / 2) * ht / w)
  local dist = r / math.sin(halfV) * 1.05
  local dir = vec3(-0.75, 1, 0.5):normalized()
  local m = MatrixF(true)
  m:createOrientFromDirUp(-dir, vec3(0, 0, 1))
  m:setPosition(c + dir * dist)
  v.frustum = Frustum.construct(false, math.rad(fov), w / ht, math.max(0.02, dist - r * 1.5), dist + r * 2 + 5)
  v.fov = fov
  v.cameraMatrix = m
end

S.savePicture = function(view, file)
  local dir = file:match('^(.*)/[^/]*$')
  if dir and not FS:directoryExists(dir) then FS:directoryCreate(dir, true) end
  local okS, res = pcall(function() return view:saveToDisk(file) end)
  if not (okS and res) then log('W', logTag, 'part picture ' .. file .. ' not saved: ' .. tostring(res)) end
  return okS and res
end

-- the hover ghost's view: its whole box
S.hoverAim = function(g, veh)
  local bb = veh:getSpawnWorldOOBB()
  local c, e = vec3(bb:getCenter()), vec3(bb:getHalfExtents())
  local r = e:length()
  if r < 0.02 then return false end
  g.view = S.makeView(S.hoverViewName, veh)
  S.aimView(g.view, c, r)
  return true
end

S.hoverDeleteGhost = function()
  local h = S.hov
  local g = h.ghost
  h.ghost = nil
  if not g then return end
  if g.view then pcall(function() RenderViewManagerInstance:destroyView(g.view) end) end
  local veh = getVeh(g.vid)
  if veh then S.deleteVeh(veh) end
  -- its live picture goes with it
  if h.show and h.show.live then h.show = nil end
end

S.hoverStop = function()
  S.hoverDeleteGhost()
  S.hov.show, S.hov.key, S.hov.rest, S.hov.spawnNext = nil, nil, 0, nil
end

-- the saved pictures go (e.g. a bad one); the next hover takes them again
S.clearThumbs = function()
  S.hoverStop()
  S.batchStop()
  S.thumbTex = {}
  if FS:directoryExists(S.thumbDir) then FS:directoryRemove(S.thumbDir) end
  msg('Issaugoti detaliu vaizdai istrinti.', 4)
end

--------------------------------------------------------------------------------
-- the pictures of a whole car at once (S.batchStart, when a model is picked in section 1): a few
-- of its factory configs load one by one as frozen ghosts, and every part in them gets its
-- picture - only its meshes and its sub parts' showing (setMeshAlpha, as the game's own part
-- highlight does), the camera on the points they hang on. One load per config instead of one
-- per part: the configs are picked so each brings parts with no picture yet.
--------------------------------------------------------------------------------
S.batchViewName = 'partAttacherBatch'
S.batchMaxConfigs = 8

-- the parts a config file names (flat "parts", or a tree)
S.pcParts = function(data)
  local list = {}
  if type(data.parts) == 'table' then
    for _, p in pairs(data.parts) do if type(p) == 'string' and p ~= '' then list[p] = true end end
  end
  local function walk(n, depth)
    if type(n) ~= 'table' or depth > 30 then return end
    if type(n.chosenPartName) == 'string' and n.chosenPartName ~= '' then list[n.chosenPartName] = true end
    for _, c in pairs(type(n.children) == 'table' and n.children or {}) do walk(c, depth + 1) end
  end
  walk(data.partsTree, 0)
  return list
end

S.batchStart = function(model)
  S.batchStop()
  if not S.hoverPtr[0] or not S.makePicsPtr[0] or type(model) ~= 'string' or S.isMP() then return end
  local okM, info = pcall(core_vehicles.getModel, model)
  if not okM or type(info) ~= 'table' or type(info.configs) ~= 'table' then return end
  -- the factory configs (not ones made with this mod); the default one goes first
  local defaultKey = type(info.model) == 'table' and info.model.default_pc or nil
  local cands = {}
  for key, c in pairs(info.configs) do
    if type(c) == 'table' and type(c.pcFilename) == 'string' then
      local okJ, data = pcall(jsonReadFile, c.pcFilename)
      if okJ and type(data) == 'table' and data.partAttacher == nil and data.partAttacher == nil then
        cands[#cands + 1] = {data = data, parts = S.pcParts(data), default = key == defaultKey}
      end
    end
  end
  local have = {}
  local function missing(c)
    local n = 0
    for p, _ in pairs(c.parts) do
      if not have[p] then
        if FS:fileExists(S.thumbFile(model, p)) then have[p] = true else n = n + 1 end
      end
    end
    return n
  end
  local queue = {}
  while #queue < S.batchMaxConfigs do
    local best, bestN
    for _, c in ipairs(cands) do
      if not c.used then
        local n = missing(c)
        if n > 0 and (not best or (c.default and not best.default) or (not best.default and n > bestN)) then best, bestN = c, n end
      end
    end
    -- a config that brings only a part or two isn't worth its load: the hover takes those
    if not best or (bestN < 3 and not best.default) then break end
    best.used = true
    queue[#queue + 1] = best
    for p, _ in pairs(best.parts) do have[p] = true end
  end
  if #queue == 0 then return end
  S.batch = {model = model, queue = queue, idx = 0, made = 0, wait = 0.3}
  log('I', logTag, string.format('part pictures of %s: %d of its %d configs to load', model, #queue, #cands))
end

S.batchStop = function()
  local b = S.batch
  S.batch = nil
  if b then S.batchDropGhost(b) end
end

S.batchDropGhost = function(b)
  local g = b.ghost
  b.ghost = nil
  if not g then return end
  if g.view then pcall(function() RenderViewManagerInstance:destroyView(g.view) end) end
  local veh = getVeh(g.vid)
  if veh then S.deleteVeh(veh) end
end

S.batchSpawn = function(b, c)
  local config = deepcopy(c.data)
  config.partAttacher = {ghost = true, hover = true, model = b.model}
  local pos = core_camera.getPosition() + vec3(40, 0, 300)
  local ok, veh = pcall(core_vehicles.spawnNewVehicle, b.model, {config = config, pos = pos, rot = quat(0, 0, 0, 1), autoEnterVehicle = false, safeSpawn = false})
  if not ok or not veh or type(veh) == 'boolean' or not veh.getID then
    log('W', logTag, 'part pictures: a config of ' .. b.model .. ' did not spawn: ' .. tostring(veh))
    return
  end
  b.ghost = {vid = veh:getID(), age = 0, frames = 0, view = S.makeView(S.batchViewName, veh)}
end

-- the parts of the loaded car with no picture yet, in its tree: each with its meshes and its sub
-- parts' (flexbodies and props by their part path) and the nodes those hang on
S.batchPartList = function(model, d)
  local meshes = {}
  for _, fb in pairs(type(d.vdata.flexbodies) == 'table' and d.vdata.flexbodies or {}) do
    local nodes = type(fb) == 'table' and type(fb._group_nodes) == 'table' and fb._group_nodes or {}
    if type(fb) == 'table' and type(fb.mesh) == 'string' and type(fb.partPath) == 'string' and #nodes > 0 then
      meshes[#meshes + 1] = {mesh = fb.mesh, path = fb.partPath, nodes = nodes}
    end
  end
  for _, pr in pairs(type(d.vdata.props) == 'table' and d.vdata.props or {}) do
    if type(pr) == 'table' and type(pr.mesh) == 'string' and pr.mesh ~= 'SPOTLIGHT' and pr.mesh ~= 'POINTLIGHT' and type(pr.partPath) == 'string' then
      meshes[#meshes + 1] = {mesh = pr.mesh, path = pr.partPath, nodes = {pr.idRef}}
    end
  end
  local list, seen = {}, {}
  local function walk(n, depth)
    if type(n) ~= 'table' or depth > 30 then return end
    local name, path = n.chosenPartName, n.partPath
    if type(name) == 'string' and name ~= '' and type(path) == 'string' and not seen[name] then
      seen[name] = true
      if not FS:fileExists(S.thumbFile(model, name)) then
        local e, ms, ns = {name = name, meshes = {}, nodes = {}}, {}, {}
        for _, m in ipairs(meshes) do
          if m.path == path or m.path:sub(1, #path + 1) == path .. '/' then
            if not ms[m.mesh] then ms[m.mesh] = true e.meshes[#e.meshes + 1] = m.mesh end
            for _, cid in ipairs(m.nodes) do
              if type(cid) == 'number' and not ns[cid] then ns[cid] = true e.nodes[#e.nodes + 1] = cid end
            end
          end
        end
        if #e.meshes > 0 and #e.nodes > 0 then list[#list + 1] = e end
      end
    end
    for _, c in pairs(type(n.children) == 'table' and n.children or {}) do walk(c, depth + 1) end
  end
  walk(d.config.partsTree, 0)
  return list
end

-- every frame: the next config loads after a pause (its load stops the game for a moment, the
-- pause spreads those out); a loaded one shows one part every few frames and takes its picture
S.batchTick = function(dt)
  local b = S.batch
  if not b then return end
  if not showWindow[0] or not S.hoverPtr[0] or not S.makePicsPtr[0] then S.batchStop() return end
  local g = b.ghost
  if not g then
    b.wait = b.wait - dt
    -- not on top of a hover picture's load
    if b.wait > 0 or S.hov.ghost or S.hov.spawnNext then return end
    b.idx = b.idx + 1
    local c = b.queue[b.idx]
    if not c then
      log('I', logTag, string.format('part pictures of %s: %d made', b.model, b.made))
      S.batch = nil
      return
    end
    b.wait = 1
    S.batchSpawn(b, c)
    return
  end
  local veh = getVeh(g.vid)
  g.age = g.age + dt
  g.frames = g.frames + 1
  if not veh or g.age > 120 then S.batchDropGhost(b) return end
  if not g.parts then
    -- its data and meshes come a few frames after the spawn
    if g.frames < 10 or g.age < 0.5 then return end
    local d = core_vehicle_manager.getVehicleData(g.vid)
    if not (d and d.vdata and d.config) then
      if g.age > 5 then S.batchDropGhost(b) end
      return
    end
    local okL, list = pcall(S.batchPartList, b.model, d)
    g.parts, g.i, g.step = okL and list or {}, 0, 0
    if not okL then log('E', logTag, 'part pictures: ' .. tostring(list)) end
    return
  end
  if g.step == 0 then
    g.i = g.i + 1
    local p = g.parts[g.i]
    if not p then S.batchDropGhost(b) return end
    local vehPos = veh:getPosition()
    local lo, hi
    for _, cid in ipairs(p.nodes) do
      local okP, np = pcall(function() return veh:getNodePosition(cid) + vehPos end)
      if okP and np then
        lo = lo and vec3(math.min(lo.x, np.x), math.min(lo.y, np.y), math.min(lo.z, np.z)) or vec3(np)
        hi = hi and vec3(math.max(hi.x, np.x), math.max(hi.y, np.y), math.max(hi.z, np.z)) or vec3(np)
      end
    end
    if not lo then return end
    veh:setMeshAlpha(0, '')
    for _, m in ipairs(p.meshes) do veh:setMeshAlpha(1, m, false) end
    -- a prop hangs on one node: a ball of 30 cm around it
    S.aimView(g.view, (lo + hi) * 0.5, math.max(0.3, (hi - lo):length() * 0.5))
    p.file = S.thumbFile(b.model, p.name)
    g.step = 1
    return
  end
  -- the meshes and the camera take a frame or two to show in the view
  g.step = g.step + 1
  if g.step >= 4 then
    local p = g.parts[g.i]
    if not FS:fileExists(p.file) and S.savePicture(g.view, p.file) then b.made = b.made + 1 end
    g.step = 0
  end
end

local function drawPartSelectable(p)
  local kind = S.partKind[p.name]
  if kind == 'empty' then return end
  local label = kind == 'data' and string.format('%s  [tik duomenys]', p.label) or p.label
  if im.Selectable1(label .. '##' .. p.name, p.name == S.selectedPartName and not S.selectedIsEngine) then
    S.selectedPartName = p.name
    S.selectedIsEngine = false
  end
  S.partHover(p.name)
  S.favContext(p.name, false, p.label)
end

local function drawEngineFolder()
  if S.engineList and #S.engineList > 0 and im.TreeNode1(string.format('>> VARIKLIO SWAP (engine swap)  (%d)##engineswap', #S.engineList)) then
    imText('kW - bazine kreive, turbo / ECU / internals prideda daugiau')
    for _, p in ipairs(S.engineList) do
      if im.Selectable1(p.label .. '##eng' .. p.name, p.name == S.selectedPartName and S.selectedIsEngine == true) then
        S.selectedPartName = p.name
        S.selectedIsEngine = true
      end
      S.partHover(p.name)
      S.favContext(p.name, true, p.label)
    end
    im.TreePop()
  end
  S.swapFolderTitles = S.swapFolderTitles or {
    susp_F = '>> PRIEKINE PAKABA (front suspension swap)', susp_R = '>> GALINE PAKABA (rear suspension swap)',
    sub_F = '>> PRIEKINIS SUBFRAME (front subframe swap)', sub_R = '>> GALINIS SUBFRAME (rear subframe swap)',
  }
  for _, kind in ipairs({'susp_F', 'susp_R', 'sub_F', 'sub_R'}) do
    local list = S.suspLists and S.suspLists[kind] or {}
    local title = S.swapFolderTitles[kind]
    if #list > 0 and im.TreeNode1(string.format('%s  (%d)##%s', title, #list, kind)) then
      for _, p in ipairs(list) do
        if im.Selectable1(p.label .. '##' .. kind .. p.name, p.name == S.selectedPartName and S.selectedIsEngine == kind) then
          S.selectedPartName = p.name
          S.selectedIsEngine = kind
        end
        S.partHover(p.name)
        S.favContext(p.name, kind, p.label)
      end
      im.TreePop()
    end
  end
  if S.gearboxList and #S.gearboxList > 0 and im.TreeNode1(string.format('>> PAVARU DEZES SWAP (gearbox swap)  (%d)##gearboxswap', #S.gearboxList)) then
    for _, p in ipairs(S.gearboxList) do
      if im.Selectable1(p.label .. '##gb' .. p.name, p.name == S.selectedPartName and S.selectedIsEngine == 'gearbox') then
        S.selectedPartName = p.name
        S.selectedIsEngine = 'gearbox'
      end
      S.partHover(p.name)
      S.favContext(p.name, 'gearbox', p.label)
    end
    im.TreePop()
  end
  if S.fiList and #S.fiList > 0 and im.TreeNode1(string.format('>> TURBO / KOMPRESORIUS (logic)  (%d)##forcedinduction', #S.fiList)) then
    imText('Tavo variklis gauna sito turbo / kompresoriaus duomenis ir garsa, nustatymai - Tuning meniu.')
    for _, p in ipairs(S.fiList) do
      if im.Selectable1(p.label .. '##fi' .. p.name, p.name == S.selectedPartName and S.selectedIsEngine == 'fi') then
        S.selectedPartName = p.name
        S.selectedIsEngine = 'fi'
      end
      S.partHover(p.name)
      S.favContext(p.name, 'fi', p.label)
    end
    im.TreePop()
  end
  if S.radiatorList and #S.radiatorList > 0 and im.TreeNode1(string.format('>> RADIATORIUS (ausinimas, logic)  (%d)##radiators', #S.radiatorList)) then
    imText('Tavo radiatorius lieka, varikliui perkeliami sito ausinimo duomenys.')
    for _, p in ipairs(S.radiatorList) do
      if im.Selectable1(p.label .. '##rad' .. p.name, p.name == S.selectedPartName and S.selectedIsEngine == 'radiator') then
        S.selectedPartName = p.name
        S.selectedIsEngine = 'radiator'
      end
      S.partHover(p.name)
      S.favContext(p.name, 'radiator', p.label)
    end
    im.TreePop()
  end
end

local function drawFolder(f, idPrefix)
  if im.TreeNode1(string.format('%s  (%d)##%s%s', f.label, #f.parts, idPrefix, f.label)) then
    for _, p in ipairs(f.parts) do drawPartSelectable(p) end
    im.TreePop()
  end
end

-- the slots of a part, as the game's Parts menu lists them: {name, desc, default, options}
S.slotsOf = function(partName)
  if not (S.partIoCtx and type(partName) == 'string') then return {} end
  local cached = S.slotCache[partName]
  if cached then return cached end
  -- (the game's own function: another mod's wrapper around it can't break the tree; a slot this mod
  -- can't read is skipped and its part's mod named - S.notePartProblem)
  local okPart, part, file = pcall(origGetPart or jbeamIO.getPart, S.partIoCtx, partName)
  local list = {}
  for _, s in ipairs(okPart and type(part) == 'table' and type(part.slots2 or part.slots) == 'table' and (part.slots2 or part.slots) or {}) do
    if type(s) == 'table' and type(s.name) == 'string' then
      local okS, errS = pcall(function()
        local deny = {}
        for _, t in ipairs(type(s.denyTypes) == 'table' and s.denyTypes or {}) do deny[t] = true end
        local options, seen = {}, {}
        for _, t in ipairs(type(s.allowTypes) == 'table' and s.allowTypes or {s.type or s.name}) do
          if not deny[t] then
            for _, n in ipairs(type(S.partSlotMap[t]) == 'table' and S.partSlotMap[t] or {}) do
              if not seen[n] then
                seen[n] = true
                options[#options + 1] = n
              end
            end
          end
        end
        local function label(n) return tostring(S.partEntries[n] and S.partEntries[n].label or n):lower() end
        table.sort(options, function(a, b) return label(a) < label(b) end)
        local desc = type(s.description) == 'string' and s.description ~= '' and s.description or s.name
        list[#list + 1] = {name = s.name, desc = desc, default = type(s.default) == 'string' and s.default or nil, options = options}
      end)
      if not okS then S.notePartProblem(partName, file, errS, 'slot tree') end
    end
  end
  S.slotCache[partName] = list
  return list
end

-- the slot tree from a part down: each slot opens to its options (the default marked *), and below
-- them the slots of the option picked there (or of the default), like the game's Parts menu
S.drawSlotTree = function(partName, path, depth)
  if depth > 12 then return end
  for _, s in ipairs(S.slotsOf(partName)) do
    local p = path .. '/' .. s.name
    local chosen = S.treeChoice[p] or s.default
    local subSlots = type(chosen) == 'string' and chosen ~= '' and S.slotsOf(chosen) or {}
    -- parts that would do nothing on a car are left out (S.tickClassify)
    local shown = 0
    for _, name in ipairs(s.options) do if S.partKind[name] ~= 'empty' then shown = shown + 1 end end
    if shown > 0 or #subSlots > 0 then
      if im.TreeNode1(string.format('%s  (%d)##tree%s', s.desc, shown, p)) then
        for _, name in ipairs(s.options) do
          local kind = S.partKind[name]
          if kind ~= 'empty' then
            local e = S.partEntries[name]
            local text = (e and e.label or name) .. (name == s.default and '  *' or '')
            if kind == 'data' then text = string.format('%s  [tik duomenys]', text) end
            if im.Selectable1(text .. '##tp' .. p .. '/' .. name, name == S.selectedPartName and not S.selectedIsEngine) then
              S.selectedPartName, S.selectedIsEngine = name, false
              S.treeChoice[p] = name
            end
            S.partHover(name)
            S.favContext(name, false, e and e.label or name)
          end
        end
        if #subSlots > 0 then
          imText(string.format('-- %s detales:', S.partEntries[chosen] and S.partEntries[chosen].label or chosen))
          S.drawSlotTree(chosen, p, depth + 1)
        end
        im.TreePop()
      end
    end
  end
end

local function selectModel(model)
  if model and model ~= S.selectedModel then
    S.selectedModel = model
    -- (what it built so far stays; the window says what went wrong - S.drawModProblems)
    local okL, errL = pcall(loadPartList, model)
    if not okL then
      log('E', logTag, 'part list of ' .. tostring(model) .. ' failed: ' .. tostring(errL))
      S.windowErr = {text = tostring(errL), at = os.clock()}
    end
    -- its part pictures only when "take part pictures" is ticked (S.batchStart checks)
    local okB, errB = pcall(S.batchStart, model)
    if not okB then log('E', logTag, 'part pictures: ' .. tostring(errB)) end
  end
end

-- a part found in all cars: its car becomes the picked model (a common part stays on the picked
-- one, any car has it) and the part is picked, as if picked in that car's list
S.pickFromAll = function(p, player)
  local model = p.model
  if model == 'common' then model = S.selectedModel or (player and player.jbeam) end
  if not model then return end
  selectModel(model)
  S.selectedPartName, S.selectedIsEngine = p.name, false
end

-- the list of the search in all cars: while it is read its progress, then the parts found with
-- their car (names as the cars have them: not run through the window's translation)
S.drawAllCarsSearch = function(s, player)
  S.idxStart()
  local x = S.idx
  if not x.done then
    imText(string.format('Renkamos visu masinu detales... %d%%', S.idxProgress()))
    return
  end
  local hits = S.idxSearch(s)
  for i = 1, math.min(#hits, maxListedParts) do
    local p = hits[i]
    local car = p.model == 'common' and L('bendra detale') or x.labels[p.model] or tostring(p.model)
    local here = p.model == 'common' or p.model == S.selectedModel
    if ui_imgui.Selectable1(p.label .. '   -   ' .. car .. '##allcars' .. i, here and p.name == S.selectedPartName and not S.selectedIsEngine) then
      S.pickFromAll(p, player)
    end
    if here then S.partHover(p.name) end
    S.favContext(p.name, false, p.label, p.model == 'common' and S.selectedModel or p.model)
  end
  if #hits == 0 then imText('Nieko nerasta.') end
  if #hits > maxListedParts then imText(string.format('... ir dar %d', #hits - maxListedParts)) end
end

--------------------------------------------------------------------------------
-- favourite parts (a Discord idea: parts used on build after build, from any car or mod, without
-- scrolling for them every time). A right click on a part in any list, or the button under the list,
-- adds it; the "Favourite parts" folder at the top of the list picks its car and the part at once.
-- Kept in settings/partAttacher/favorites.json: {model, part, kind (nil a part, true an engine,
-- 'susp_F' / 'gearbox' / 'fi' / 'radiator'... a swap folder's), label}
--------------------------------------------------------------------------------
S.favFile = '/settings/partAttacher/favorites.json'
S.favLoad = function()
  if S.favs then return S.favs end
  S.favs = {}
  local ok, data = pcall(jsonReadFile, S.favFile)
  for _, f in ipairs(ok and type(data) == 'table' and type(data.list) == 'table' and data.list or {}) do
    if type(f) == 'table' and type(f.model) == 'string' and type(f.part) == 'string' then S.favs[#S.favs + 1] = f end
  end
  return S.favs
end
S.favIndex = function(part, kind)
  for i, f in ipairs(S.favLoad()) do
    if f.part == part and (f.kind or false) == (kind or false) then return i end
  end
  return nil
end
S.favToggle = function(model, part, kind, label)
  if type(model) ~= 'string' or type(part) ~= 'string' then return end
  local i = S.favIndex(part, kind)
  if i then
    table.remove(S.favs, i)
  else
    S.favs[#S.favs + 1] = {model = model, part = part, kind = kind or nil, label = tostring(label or part)}
  end
  local ok, err = pcall(jsonWriteFile, S.favFile, {list = S.favs}, true)
  if not ok then log('E', logTag, 'saving the favourite parts failed: ' .. tostring(err)) end
end
-- the right click menu of a part row (right after its Selectable)
S.favContext = function(part, kind, label, model)
  if ui_imgui.BeginPopupContextItem('##favctx' .. tostring(kind) .. tostring(part)) then
    local on = S.favIndex(part, kind) ~= nil
    if ui_imgui.MenuItem1(L(on and 'Isimti is megstamu' or 'Prideti prie megstamu')) then
      S.favToggle(model or S.selectedModel, part, kind, label)
    end
    ui_imgui.EndPopup()
  end
end
-- a car's name as the model list shows it
S.modelLabelOf = function(model)
  if S.modelLabelsFor ~= S.modelList then
    S.modelLabelsFor, S.modelLabels = S.modelList, {}
    for _, m in ipairs(type(S.modelList) == 'table' and S.modelList or {}) do S.modelLabels[m.key] = m.label end
  end
  return S.modelLabels[model] or model
end
-- the folder at the top of the part list
S.drawFavFolder = function()
  local favs = S.favLoad()
  if #favs == 0 then return end
  if im.TreeNode1(string.format('Megstamos detales  (%d)##favourites', #favs)) then
    for i, f in ipairs(favs) do
      local kind = f.kind or false
      local sel = f.model == S.selectedModel and f.part == S.selectedPartName and kind == (S.selectedIsEngine or false)
      if ui_imgui.Selectable1(string.format('%s   -   %s##fav%d', tostring(f.label or f.part), tostring(S.modelLabelOf(f.model)), i), sel) then
        selectModel(f.model)
        S.selectedPartName, S.selectedIsEngine = f.part, kind
      end
      if f.model == S.selectedModel then S.partHover(f.part) end
      S.favContext(f.part, kind, f.label, f.model)
    end
    im.TreePop()
  end
  im.Separator()
end

--------------------------------------------------------------------------------
-- UI
--------------------------------------------------------------------------------

local function drawSpawnSection(player)
  if player and im.SmallButton('Mano masinos modelis') then selectModel(player.jbeam) end
  -- a rocket: the pickup's JATO as a preview, placed, sized and attached like any part
  if player then
    im.SameLine()
    if im.SmallButton('Raketa (JATO)') then
      -- (not selectModel: that would also start taking the pickup's part pictures)
      if S.selectedModel ~= 'pickup' then
        S.selectedModel = 'pickup'
        loadPartList('pickup')
      end
      S.selectedPartName, S.selectedIsEngine = 'pickup_bed_jato', false
      spawnSelectedPart()
    end
    if im.IsItemHovered() then im.SetTooltip('Pikapo JATO raketa ant tavo masinos: pastatyk, padidink (didesne - stipresne) ir pritvirtink. Ugnis - laikyk Alt+J arba Powertrain meniu "JATO".') end
  end

  -- model picker
  if not S.modelList then loadModelList() end
  local preview = S.selectedModel or 'pasirink modeli...'
  if im.BeginCombo('Modelis', preview) then
    im.InputText('Paieska##models', S.modelSearchPtr, 64)
    local ms = ffi.string(S.modelSearchPtr):lower()
    local function modelRow(m)
      if im.Selectable1(m.label .. '##' .. m.key, m.key == S.selectedModel) then selectModel(m.key) end
    end
    if ms ~= '' then
      -- a search finds every model, wherever it is filed
      for _, m in ipairs(S.modelList) do
        if m.label:lower():find(ms, 1, true) then modelRow(m) end
      end
    else
      -- driven vehicles, then the folders for trailers and static objects
      for _, m in ipairs(S.modelList) do
        if m.group == 'drive' then modelRow(m) end
      end
      for _, g in ipairs(S.modelGroups) do
        local count = 0
        for _, m in ipairs(S.modelList) do
          if m.group == g.id then count = count + 1 end
        end
        if count > 0 and im.TreeNode1(string.format('%s  (%d)##modelgroup_%s', g.label, count, g.id)) then
          for _, m in ipairs(S.modelList) do
            if m.group == g.id then modelRow(m) end
          end
          im.TreePop()
        end
      end
    end
    im.EndCombo()
  end

  if not S.selectedModel then
    if player then selectModel(player.jbeam) end
    if not S.selectedModel then return end
  end

  im.InputText('Ieskoti detales', S.partSearchPtr, 128)
  local s = ffi.string(S.partSearchPtr):lower()
  -- ticking it starts reading the list (S.idxStep), so it is ready by the time the words are typed
  if im.Checkbox('Visose masinose', S.allCarsPtr) and S.allCarsPtr[0] then S.idxStart() end
  if im.IsItemHovered() then im.SetTooltip('Ieskok detales visose masinose (ir modu), ne tik sioje: pvz. "diffuser" ar "rear seat" (turi buti visi zodziai). Paspaudus detale pasirenkama jos masina ir ji pati. Pirma karta sarasas sudaromas truputi ilgiau, po to issaugomas.') end
  if S.allCarsPtr[0] and S.idx then
    im.SameLine()
    im.TextColored(im.ImVec4(0.6, 0.6, 0.6, 1), S.idx.done and string.format('(%d detales is %d masinu)', #S.idx.list, S.idx.cars or 0)
      or string.format('Renkamos visu masinu detales... %d%%', S.idxProgress()))
  end
  if im.BeginChild1('##partlist', im.ImVec2(0, S.px(340)), true) then
    if s ~= '' and S.allCarsPtr[0] then
      S.drawAllCarsSearch(s, player)
    elseif s ~= '' then
      -- search: flat list
      local shown, total = 0, 0
      for _, p in ipairs(S.partList or {}) do
        if p.lower:find(s, 1, true) then
          total = total + 1
          if shown < maxListedParts then
            shown = shown + 1
            drawPartSelectable(p)
          end
        end
      end
      if total == 0 then imText('Nieko nerasta.') end
      if total > shown then imText(string.format('... ir dar %d', total - shown)) end
    else
      -- the swap folders, then the model's slot tree like the game's Parts menu, and at the bottom
      -- every part by type (common parts and other vehicles' too)
      S.drawFavFolder()
      drawEngineFolder()
      if S.partMain then
        im.Separator()
        S.drawSlotTree(S.partMain, '', 0)
      end
      im.Separator()
      if im.TreeNode1(string.format('Visos detales pagal tipa  (%d)##bytype', #(S.partCategories or {}))) then
        for _, f in ipairs(S.partCategories or {}) do drawFolder(f, 'c') end
        if S.otherCategories and #S.otherCategories > 0 then
          if im.TreeNode1(string.format('Kita (bendros / kitu masinu detales)  (%d)##other', #S.otherCategories)) then
            for _, f in ipairs(S.otherCategories) do drawFolder(f, 'o') end
            im.TreePop()
          end
        end
        im.TreePop()
      end
    end
  end
  im.EndChild()
  imText(string.format('%s: %d kategorijos, %d detales', tostring(S.partListModel), S.partCategories and #S.partCategories or 0, S.partList and #S.partList or 0))
  if S.hiddenParts > 0 then
    im.SameLine()
    im.TextColored(im.ImVec4(0.6, 0.6, 0.6, 1), string.format('(%d be modelio ir be poveikio paslepta)', S.hiddenParts))
    if im.IsItemHovered() then im.SetTooltip('Lemputes, ECU nustatymai ir kitos detales be savo tasku, modelio ir irenginiu - ant kitos masinos jos nieko nedaro, todel nerodomos.') end
  end
  im.Checkbox('Detales vaizdas uzvedus pele', S.hoverPtr)
  if im.IsItemHovered() then im.SetTooltip('Palaikyk pele ant detales sarase - mazame lange matysi jos issaugota vaizda. Naujus vaizdus daro tik pazymejus "Daryti detaliu vaizdus".') end
  im.SameLine()
  -- off (the default): nothing gets photographed, only pictures saved before show
  if im.Checkbox('Daryti detaliu vaizdus', S.makePicsPtr) then
    S.saveSettings()
    if S.makePicsPtr[0] then
      if S.hoverPtr[0] and S.selectedModel and not S.isMP() then
        local okB, errB = pcall(S.batchStart, S.selectedModel)
        if not okB then log('E', logTag, 'part pictures: ' .. tostring(errB)) end
        if okB and not S.batch then msg('Sios masinos konfiguracijose nauju detaliu nebera - kitu vaizdai atsiras uzvedus pele.', 6) end
      end
    else
      S.batchStop()
      S.hov.spawnNext = nil
    end
  end
  if im.IsItemHovered() then im.SetTooltip('Isjungta: niekas nefotografuojama (nestrigineja), rodomi tik jau padaryti vaizdai. Pazymejus - uzkraunamos kelios pasirinktos masinos gamyklines konfiguracijos ir nufotografuojamos visos ju detales (strigineja), o detale be vaizdo nufotografuojama uzvedus ant jos pele.') end
  im.SameLine()
  if im.SmallButton('Istrinti vaizdus') then S.clearThumbs() end
  if im.IsItemHovered() then im.SetTooltip('Istrina issaugotus detaliu vaizdus - kita karta jie bus padaryti is naujo.') end
  if S.batch then
    imText(string.format('Kuriami %s detaliu vaizdai: %d (konfiguracija %d is %d)', S.batch.model, S.batch.made, math.max(1, S.batch.idx), #S.batch.queue))
    im.SameLine()
    if im.SmallButton('Stabdyti') then S.batchStop() end
  end

  im.Checkbox('Masinos spalva', S.copyPaintPtr)
  im.SameLine()
  im.Checkbox('Tik modelis (be fizikos)', S.meshOnlyPtr)
  if im.IsItemHovered() then im.SetTooltip('Detale atsiras tik kaip modelis: nesveria, nesimusa, nelusta, tik juda kartu su masina. Detales be savo modelio tasku (radiatorius...) taip rodomos visada.') end
  im.Checkbox('Auto vieta', S.autoFitPtr)
  if im.IsItemHovered() then im.SetTooltip('Nauja detale atsiras ten, kur stovi tavo masinos tokia pati detale (buferis ant buferio, kapotas ant kapoto).') end
  -- the picked part into / out of the favourites (the folder at the top of the list)
  if S.selectedPartName then
    im.SameLine()
    local favOn = S.favIndex(S.selectedPartName, S.selectedIsEngine or false) ~= nil
    if im.SmallButton(favOn and 'Isimti is megstamu##favbtn' or 'Prideti prie megstamu##favbtn') then
      local e = S.partEntries[S.selectedPartName]
      S.favToggle(S.selectedModel, S.selectedPartName, S.selectedIsEngine or false, e and e.label or S.selectedPartName)
    end
    if im.IsItemHovered() then
      im.SetTooltip('Megstamos detales - aplanke saraso virsuje, is bet kurios masinos ar modo: paspaudus pasirenkama jos masina ir ji pati. Prideti / isimti galima ir desiniu peles mygtuku ant detales sarase.')
    end
  end
  local label = swapKinds[S.selectedIsEngine] and (swapKinds[S.selectedIsEngine].label:upper() .. ' SWAP - perziura: ' .. tostring(S.selectedPartName))
    or S.selectedIsEngine == 'gearbox' and ('GEARBOX SWAP - perziura: ' .. tostring(S.selectedPartName))
    or S.selectedIsEngine == 'radiator' and ('PRITAIKYTI RADIATORIU (logic): ' .. tostring(S.selectedPartName))
    or S.selectedIsEngine == 'fi' and ('PRITAIKYTI TURBO / KOMPRESORIU (logic): ' .. tostring(S.selectedPartName))
    or S.selectedIsEngine and ('ENGINE SWAP - perziura: ' .. tostring(S.selectedPartName))
    or ('Sukurti detale: ' .. (S.selectedPartName or '-'))
  -- the main button of the tab; for a suspension it is the real geometry swap
  if S.primaryButton(label, im.ImVec2(-1, 0)) then spawnSelectedPart() end
  -- an engine of the list: also as a second engine, next to the car's own
  if S.selectedIsEngine == true then
    if im.Button('PRIDETI KAIP ANTRA VARIKLI: ' .. tostring(S.selectedPartName), im.ImVec2(-1, 0)) and player then
      S.spawnEngine2Ghost(S.selectedModel, S.selectedPartName, player)
    end
    if im.IsItemHovered() then im.SetTooltip('Tavo variklis lieka, sis atsiranda salia kaip antras: su fizika ir modeliu, o jo sukimo momentas (su jo ECU, intake, internals) prisideda prie tavo variklio - abu ant vieno veleno. Parts meniu jis matosi su savo slotais. Jo turbo / kompresorius atskirai neveikia.') end
  end
  if swapKinds[S.selectedIsEngine] and swapKinds[S.selectedIsEngine].subframe then
    if im.IsItemHovered() then im.SetTooltip('Visas donoro subframe su viskuo, kas ant jo (pakaba, stebules, ratai), vietoj tavo subframe. Donoro variklis (vidurinio variklio masinos) nededamas - naujus ratus suka tavo variklis per universalias pavaras. Po to i ji dar galima swapinti kitos masinos pakaba.') end
  elseif swapKinds[S.selectedIsEngine] then
    if im.IsItemHovered() then im.SetTooltip('Tikras pakabos swap: donoro pakaba su ratais, stebulemis, stabdziais ir vairu ant tavo masinos.') end
    -- the other way: only the character goes onto the car's own suspension (see section 5)
    imText('Arba - tik charakteris, tavo pakabos geometrija lieka (saugiau):')
    if im.Button(string.format('LOGIC: perkelti tik charakteri - %s', tostring(S.selectedPartName)), im.ImVec2(-1, 0)) then
      if player then takeDonorCharacter(player, S.selectedIsEngine, S.selectedModel, S.selectedPartName) end
    end
    if im.IsItemHovered() then im.SetTooltip('Tavo pakabos geometrija lieka, perkeliami donoro spyruokliu, amortizatoriu ir stabilizatoriaus standumai. Niekas nelus. Koreguok 5 dalyje.') end
  end
  if S.selectedIsEngine == 'susp_R' then
    -- the next free rear axle: the second, then the third... up to 5 rear axles in all
    local nextKind
    for _, k in ipairs({'susp_R2', 'susp_R3', 'susp_R4', 'susp_R5'}) do
      if not (player and getPartSwap(player:getID(), k)) then nextKind = k break end
    end
    if not nextKind then
      imText('Jau 5 galines asys - daugiau nepridedama.')
    elseif nextKind == 'susp_R2' then
      if im.Button('PRIDETI KAIP ANTRA GALINE ASI (6 ratai): ' .. tostring(S.selectedPartName), im.ImVec2(-1, 0)) and player then
        spawnPartSwapGhost(S.selectedModel, S.selectedPartName, player, nextKind)
      end
      if im.IsItemHovered() then im.SetTooltip('Tavo galine pakaba lieka, si atsiranda uz jos kaip antra asis (pvz. 6x4 sunkvezimis). Abi asys varomos universaliomis pavaromis.') end
    else
      if im.Button(string.format('PRIDETI KAIP KITA GALINE ASI (%s): %s', swapKinds[nextKind].label, tostring(S.selectedPartName)), im.ImVec2(-1, 0)) and player then
        spawnPartSwapGhost(S.selectedModel, S.selectedPartName, player, nextKind)
      end
      if im.IsItemHovered() then im.SetTooltip('Dar viena galine asis uz ankstesniu (iki 5). Ji gali kabeti ir ant pridetos detales remo ar kitos pridetos asies, jei masinos kebulas per toli. Visos galines asys varomos universaliomis pavaromis.') end
    end
  elseif S.selectedIsEngine == 'susp_F' then
    -- a front suspension at the rear (an IFS for off-road instead of a solid rear axle)
    if im.Button('NAUDOTI KAIP GALINE PAKABA: ' .. tostring(S.selectedPartName), im.ImVec2(-1, 0)) and player then
      spawnPartSwapGhost(S.selectedModel, S.selectedPartName, player, 'susp_R', true)
    end
    if im.IsItemHovered() then im.SetTooltip('Si priekine pakaba stoja vietoj tavo galines: jos ratai tampa galiniais ir varomi kaip galiniai, vairas uzrakinamas tiesiai. Pvz. nepriklausoma pakaba vietoj tilto bekelei.') end
    -- ...or as one more rear axle (the second, third... up to 5 rear axles in all)
    local nextRear
    for _, k in ipairs({'susp_R2', 'susp_R3', 'susp_R4', 'susp_R5'}) do
      if not (player and getPartSwap(player:getID(), k)) then nextRear = k break end
    end
    if nextRear then
      if im.Button(string.format('PRIDETI KAIP KITA GALINE ASI (%s, priekine kaip galine): %s', swapKinds[nextRear].label, tostring(S.selectedPartName)), im.ImVec2(-1, 0)) and player then
        spawnPartSwapGhost(S.selectedModel, S.selectedPartName, player, nextRear, true)
      end
      if im.IsItemHovered() then im.SetTooltip('Si priekine pakaba atsiranda uz tavo galiniu asiu kaip dar viena galine asis (iki 5): jos ratai varomi kaip galiniai, vairas uzrakinamas tiesiai.') end
    end
    if not (player and getPartSwap(player:getID(), 'susp_F2')) then
      if im.Button('PRIDETI KAIP ANTRA PRIEKINE ASI: ' .. tostring(S.selectedPartName), im.ImVec2(-1, 0)) and player then
        spawnPartSwapGhost(S.selectedModel, S.selectedPartName, player, 'susp_F2')
      end
      if im.IsItemHovered() then im.SetTooltip('Tavo priekine pakaba lieka, si atsiranda uz jos kaip antra priekine asis (pvz. 8x4 sunkvezimis) ir sukasi su vairu savo vairo cilindrais. Varoma tik su FWD ar AWD pavaromis.') end
    end
  end
end

-- [-][+] [=====slider=====] label ; Ctrl+click on the slider lets you type a value
-- the number part of a slider format ("%.3f m" -> "%.3f") for its typing field
S.numberFormat = function(fmt)
  return type(fmt) == 'string' and fmt:match('%%[%-%+ #0]*%d*%.?%d*f') or '%.3f'
end

-- the width of a slider (or field) whose label sits on its right: the rest of the line once the
-- longest of the labels - measured as shown, in the chosen language and UI size - and whatever else
-- comes after it on the line (extra) fit. At least 100 px; nil when it can't be measured.
S.fitWidth = function(labels, extra)
  local ok, w = pcall(function()
    local style = im.GetStyle()
    local tw = 0
    for _, l in ipairs(labels) do
      local shown = (L(l):gsub('##.*$', ''))
      tw = math.max(tw, im.CalcTextSize(shown).x)
    end
    return im.GetContentRegionAvail().x - tw - style.ItemInnerSpacing.x - style.ItemSpacing.x - (extra or 0) - 6
  end)
  if not ok or type(w) ~= 'number' or w ~= w then return nil end
  return math.max(S.px(100), w)
end

-- [-][+] [=====slider=====] [number] label ; the number field takes a typed value (also beyond
-- the slider's range)
local function sliderRow(label, ptr, step, minV, maxV, fmt)
  im.PushID1(label)
  if im.SmallButton('-') then ptr[0] = ptr[0] - step end
  im.SameLine()
  if im.SmallButton('+') then ptr[0] = ptr[0] + step end
  im.SameLine()
  im.PushItemWidth(S.fitWidth({label}, S.px(80)) or S.px(-210))
  im.SliderFloat('##v', ptr, minV, maxV, fmt)
  im.PopItemWidth()
  im.SameLine()
  im.PushItemWidth(S.px(72))
  im.InputFloat('##n', ptr, 0, 0, S.numberFormat(fmt))
  im.PopItemWidth()
  im.SameLine()
  im.PopID()
  imText(label)
end

-- a size row like sliderRow; true once a new size is set (-/+, the slider or the field let go)
S.scaleRow = function(label, ptr)
  local apply = false
  im.PushID1('scale_' .. label)
  if im.SmallButton('-') then ptr[0] = ptr[0] - 0.1 apply = true end
  im.SameLine()
  if im.SmallButton('+') then ptr[0] = ptr[0] + 0.1 apply = true end
  im.SameLine()
  im.PushItemWidth(S.fitWidth({label}, S.px(80)) or S.px(-210))
  im.SliderFloat('##v', ptr, 0.1, 5, 'x%.2f')
  if im.IsItemDeactivatedAfterEdit() then apply = true end
  im.PopItemWidth()
  im.SameLine()
  im.PushItemWidth(S.px(72))
  im.InputFloat('##n', ptr, 0, 0, '%.2f')
  if im.IsItemDeactivatedAfterEdit() then apply = true end
  im.PopItemWidth()
  im.SameLine()
  im.PopID()
  imText(label)
  return apply
end

--------------------------------------------------------------------------------
-- gizmo: the selected preview moved, turned and sized with the mouse, like in the World Editor.
-- The game's own World Editor gizmo is used (worldEditorCppApi + debugDrawer:drawAxisGizmo; its Lua
-- side, editor/api/gizmo.lua, is done here without the editor). "Simple gizmo" draws our own (thick
-- lines on top of everything) in case the game's one doesn't show outside the editor.
-- Move: arrows along the car's axes (= the X / Y / Z sliders). Turn: rings around the part's own
-- axes (the sliders get the new angles). Size: the part's own axes, applied when the mouse is let go
-- (the preview is built again). The node grabber (left mouse on a vehicle) is off while it shows.
--------------------------------------------------------------------------------
S.gizmoModePtr = im.IntPtr(0) -- 0 off, 1 move, 2 turn, 3 size (the editor's gizmo modes are 1 / 2 / 3 too)
S.gizmoSimplePtr = im.BoolPtr(false)
S.gizmoNames = {'Isjungta', 'Perkelti', 'Sukti', 'Dydis'}
S.gizmo = {}

S.gizmoCanScale = function(e)
  return e.mode == 'part' or e.mode == 'meshonly' or e.mode == 'partswap' or e.mode == 'engine' or e.mode == 'gearbox'
end

-- the size the sliders hold now, per axis
S.gizmoScaleNow = function(e)
  if e.perAxisPtr and e.perAxisPtr[0] then return {e.scaleAxis[1][0], e.scaleAxis[2][0], e.scaleAxis[3][0]} end
  local s = e.scale and e.scale[0] or 1
  return {s, s, s}
end

-- a matrix with a rotation's axes as its columns (the editor's convention: column 1 forward,
-- column 2 up, column 3 the position)
S.gizmoMatrix = function(q, pos)
  local m = MatrixF(true)
  m:setColumn(0, q * vec3(1, 0, 0))
  m:setColumn(1, q * vec3(0, 1, 0))
  m:setColumn(2, q * vec3(0, 0, 1))
  if pos then m:setColumn(3, pos) end
  return m
end

-- a rotation (part jbeam frame -> car jbeam frame) as the turn sliders' degrees: the inverse of
-- eulerToQuat (MatrixF euler of -x, -y, -z)
S.quatToRot = function(q)
  local eu = S.gizmoMatrix(q):toEuler()
  local rx, ry, rz = -math.deg(eu.x), -math.deg(eu.y), -math.deg(eu.z)
  if not S.gizmoEulerChecked then
    S.gizmoEulerChecked = true
    local back = eulerToQuat(rx, ry, rz)
    local dot = math.abs(back.x * q.x + back.y * q.y + back.z * q.z + back.w * q.w)
    if dot < 0.999 then log('W', logTag, string.format('gizmo: the turn does not convert back to the sliders (%.4f)', dot)) end
  end
  return rx, ry, rz
end

-- where the gizmo is: the part's pivot in the world, the car's frame Rt (car jbeam -> world) and the
-- part's Rdes (part jbeam -> world) - the pose holdGhost holds the preview at
S.gizmoPose = function(e)
  local target = getVeh(e.targetId)
  if not (target and e.tA and e.pivot) then return nil end
  local Rt, wA, iA = nodeFrameRot(target, e.tA, e.tB, e.tC)
  local Roff = offsetRot(e)
  return {pos = wA + Rt * (e.pivot + offsetVec(e) - iA), Rt = Rt, Rdes = Roff * Rt}
end

-- the node grabber (left mouse on a vehicle pulls it) is off while a gizmo shows: a drag on the gizmo
-- would pull the car under it too
S.gizmoBlockGrab = function(on)
  if S.gizmoGrabBlocked == on then return end
  S.gizmoGrabBlocked = on
  pcall(function()
    local f = core_input_actionFilter
    if on then f.setGroup('partAttacherGizmo', f.createActionTemplate({'nodegrabber'})) end
    f.addAction(0, 'partAttacherGizmo', on)
  end)
end

S.gizmoBegin = function(e, pose, mode, extra)
  local d = {id = e.id, mode = mode, pos0 = pose.pos, Rt0 = pose.Rt, Rdes0 = pose.Rdes, off0 = offsetVec(e),
    scale0 = S.gizmoScaleNow(e)}
  for k, v in pairs(extra or {}) do d[k] = v end
  S.gizmo.drag = d
end

-- the dragged gizmo's pose into the sliders: a new world position (move), a new part rotation (turn),
-- a new size per axis (size: shown, applied on letting go)
S.gizmoApply = function(e, pos, Rdes, scale)
  local d = S.gizmo.drag
  if not d then return end
  if d.mode == 1 and pos then
    local o = d.off0 + d.Rt0:inversed() * (pos - d.pos0)
    e.off[1][0], e.off[2][0], e.off[3][0] = o.x, o.y, o.z
  elseif d.mode == 2 and Rdes then
    e.rot[1][0], e.rot[2][0], e.rot[3][0] = S.quatToRot(Rdes * d.Rt0:inversed())
  elseif d.mode == 3 and scale then
    d.scale = {}
    for i = 1, 3 do d.scale[i] = math.min(10, math.max(0.05, scale[i])) end
  end
end

S.gizmoEnd = function(e)
  local d = S.gizmo.drag
  S.gizmo.drag = nil
  if not (d and d.mode == 3 and d.scale and S.gizmoCanScale(e)) then return end
  local s = d.scale
  if not e.perAxisPtr[0] and math.abs(s[1] - s[2]) < 1e-3 and math.abs(s[2] - s[3]) < 1e-3 then
    e.scale[0] = s[1]
  else
    e.perAxisPtr[0] = true
    for i = 1, 3 do e.scaleAxis[i][0] = s[i] end
  end
  local b = e.builtScale or {1, 1, 1}
  if math.abs(s[1] - b[1]) > 1e-3 or math.abs(s[2] - b[2]) > 1e-3 or math.abs(s[3] - b[3]) > 1e-3 then
    S.rescaleGhost(e)
  end
end

-- the size being dragged, shown at the gizmo
S.gizmoScaleText = function(pos)
  local d = S.gizmo.drag
  if not (d and d.mode == 3 and d.scale) then return end
  local s = d.scale
  local t = (math.abs(s[1] - s[2]) < 1e-3 and math.abs(s[2] - s[3]) < 1e-3) and string.format('x%.2f', s[1])
    or string.format('x%.2f / %.2f / %.2f', s[1], s[2], s[3])
  debugDrawer:drawTextAdvanced(pos, String(t), ColorF(1, 1, 1, 1), true, false, ColorI(20, 20, 20, 200))
end

S.gizmoNativeOk = function()
  local api = rawget(_G, 'worldEditorCppApi')
  return api ~= nil and api.setAxisGizmoTransform ~= nil and api.onAxisGizmoMouseDown ~= nil
    and rawget(_G, 'debugDrawer') ~= nil and rawget(_G, 'getCameraMouseRay') ~= nil
end

-- the game's World Editor gizmo (editor/api/gizmo.lua's updateAxisGizmo, without the editor and
-- without pausing the game)
S.gizmoNative = function(e, pose, mode)
  local api = worldEditorCppApi
  local io = im.GetIO()
  local mp = im.GetMousePos()
  local mousePos = Point2I(mp.x, mp.y)
  if not S.gizmo.drag then
    local sc = mode == 3 and S.gizmoScaleNow(e) or {1, 1, 1}
    local m = S.gizmoMatrix(mode == 1 and pose.Rt or pose.Rdes, pose.pos)
    api.setAxisGizmoMode(mode)
    api.setAxisGizmoAlignment(1) -- local: the gizmo's axes are the matrix's (the car's / the part's)
    api.setAxisGizmoTransform(m, pose.pos, vec3(sc[1], sc[2], sc[3]))
  end
  pcall(api.setEventControlModifiers, io.KeyShift == true, io.KeyAlt == true, io.KeyCtrl == true)
  local ray = getCameraMouseRay()
  if ray then
    if not S.gizmo.drag and im.IsMouseClicked(0) and not io.WantCaptureMouse then
      api.onAxisGizmoMouseDown(mousePos, ray.pos, ray.dir)
      if api.getAxisGizmoSelectedElement() ~= -1 then S.gizmoBegin(e, pose, mode) end
    elseif S.gizmo.drag and not im.IsMouseDown(0) then
      api.onAxisGizmoMouseUp(mousePos, ray.pos, ray.dir)
      S.gizmoEnd(e)
    elseif S.gizmo.drag then
      api.onAxisGizmoMouseDragged(mousePos, ray.pos, ray.dir)
      local m = api.getAxisGizmoTransform()
      local f, u = vec3(m:getColumn(1)), vec3(m:getColumn(2))
      local Rdes = f:length() > 1e-6 and u:length() > 1e-6 and quatFromDir(f:normalized(), u:normalized()) or nil
      local sc = mode == 3 and vec3(api.getAxisGizmoScale()) or nil
      S.gizmoApply(e, vec3(m:getColumn(3)), Rdes, sc and {sc.x, sc.y, sc.z})
    else
      api.onAxisGizmoMouseMove(mousePos, ray.pos, ray.dir)
    end
  end
  debugDrawer:drawAxisGizmo()
  S.gizmoScaleText(pose.pos)
end

-- closest point on the line p + a*s to the ray o + d*t (a, d of length 1): s, or nil when parallel
S.lineRayParam = function(p, a, o, d)
  local w = p - o
  local b = a:dot(d)
  local den = 1 - b * b
  if den < 1e-6 then return nil end
  return (b * d:dot(w) - a:dot(w)) / den
end

-- where the ray o + d*t meets the plane through p across a (nil: behind or along it)
S.rayPlane = function(o, d, p, a)
  local den = a:dot(d)
  if math.abs(den) < 1e-4 then return nil end
  local t = a:dot(p - o) / den
  if t <= 0 then return nil end
  return o + d * t
end

-- v turned about the axis a (length 1) by ang radians (right hand)
S.rotAbout = function(v, a, ang)
  local c, s = math.cos(ang), math.sin(ang)
  return v * c + a:cross(v) * s + a * (a:dot(v) * (1 - c))
end

-- our own gizmo: arrows (move), rings (turn) or arrows with squares and a centre square (size), as
-- thick lines drawn on top of everything; picked and dragged with the mouse ray
S.gizmoSimple = function(e, pose, mode)
  local ray = getCameraMouseRay()
  if not ray then return end
  local o, d = vec3(ray.pos), vec3(ray.dir):normalized()
  local io = im.GetIO()
  local drag = S.gizmo.drag
  local p = pose.pos
  local q = mode == 1 and pose.Rt or pose.Rdes
  local len = math.max(0.15, (p - o):length() * 0.13)
  local axes = {q * vec3(1, 0, 0), q * vec3(0, 1, 0), q * vec3(0, 0, 1)}
  local pick = len * 0.09

  -- what the mouse is over: {kind = 'axis' / 'ring' / 'centre', i}
  local hot
  if drag then
    hot = drag.handle
  else
    local best = math.huge
    if mode == 2 then
      for i = 1, 3 do
        local x = S.rayPlane(o, d, p, axes[i])
        if x then
          local miss = math.abs((x - p):length() - len)
          local t = (x - o):length()
          if miss < pick and t < best then best, hot = t, {kind = 'ring', i = i} end
        end
      end
    else
      if mode == 3 then
        local x = S.rayPlane(o, d, p, d)
        if x and (x - p):length() < len * 0.14 then best, hot = (x - o):length(), {kind = 'centre'} end
      end
      for i = 1, 3 do
        local s = S.lineRayParam(p, axes[i], o, d)
        if s then
          s = math.max(len * 0.2, math.min(len * 1.25, s))
          local c = p + axes[i] * s
          local w = c - o
          local miss = (w - d * w:dot(d)):length()
          local t = w:dot(d)
          if miss < pick and t > 0 and t < best and not (hot and hot.kind == 'centre') then best, hot = t, {kind = 'axis', i = i} end
        end
      end
    end
    if hot and im.IsMouseClicked(0) and not io.WantCaptureMouse then
      local extra = {handle = hot}
      if hot.kind == 'axis' then
        extra.s0 = S.lineRayParam(p, axes[hot.i], o, d)
        extra.axis = axes[hot.i]
      elseif hot.kind == 'ring' then
        extra.axis = axes[hot.i]
        extra.x0 = S.rayPlane(o, d, p, axes[hot.i])
      else
        extra.normal = d
        extra.x0 = S.rayPlane(o, d, p, d)
      end
      S.gizmoBegin(e, pose, mode, extra)
      drag = S.gizmo.drag
    end
  end

  -- dragging: the mouse ray against the axis / ring / plane picked at the start
  if drag then
    if not im.IsMouseDown(0) then
      S.gizmoEnd(e)
      drag = nil
    else
      local h = drag.handle
      if h.kind == 'axis' and drag.s0 then
        local s = S.lineRayParam(drag.pos0, drag.axis, o, d)
        if s then
          if mode == 1 then
            S.gizmoApply(e, drag.pos0 + drag.axis * (s - drag.s0))
          elseif mode == 3 and math.abs(drag.s0) > 1e-4 then
            local sc = {drag.scale0[1], drag.scale0[2], drag.scale0[3]}
            sc[h.i] = sc[h.i] * math.max(0.05, s / drag.s0)
            S.gizmoApply(e, nil, nil, sc)
          end
        end
      elseif h.kind == 'ring' and drag.x0 then
        local x = S.rayPlane(o, d, drag.pos0, drag.axis)
        if x then
          local a = drag.axis
          local v0, v1 = drag.x0 - drag.pos0, x - drag.pos0
          local ang = math.atan2(a:dot(v0:cross(v1)), v0:dot(v1))
          local f = S.rotAbout(drag.Rdes0 * vec3(0, 1, 0), a, ang)
          local u = S.rotAbout(drag.Rdes0 * vec3(0, 0, 1), a, ang)
          S.gizmoApply(e, nil, quatFromDir(f:normalized(), u:normalized()))
        end
      elseif h.kind == 'centre' and drag.x0 then
        local x = S.rayPlane(o, d, drag.pos0, drag.normal)
        local r0 = (drag.x0 - drag.pos0):length()
        if x and r0 > 1e-4 then
          local k = math.max(0.05, (x - drag.pos0):length() / r0)
          S.gizmoApply(e, nil, nil, {drag.scale0[1] * k, drag.scale0[2] * k, drag.scale0[3] * k})
        end
      end
    end
  end

  -- drawing (where the part is now)
  if not S.gizmoCol then
    S.gizmoCol = {ColorF(0.95, 0.22, 0.2, 1), ColorF(0.35, 0.9, 0.3, 1), ColorF(0.25, 0.5, 1, 1)}
    S.gizmoHotCol = ColorF(1, 0.85, 0.1, 1)
    S.gizmoCentreCol = ColorF(0.9, 0.9, 0.9, 1)
  end
  local function col(i, kind)
    if hot and hot.kind == kind and (kind == 'centre' or hot.i == i) then return S.gizmoHotCol end
    return S.gizmoCol[i] or S.gizmoCentreCol
  end
  local function line(a, b, c, w) debugDrawer:drawLineInstance(a, b, w or 4, c, false) end
  if mode == 2 then
    local n = 48
    for i = 1, 3 do
      local a = axes[i]
      local b1 = axes[i % 3 + 1]
      local b2 = a:cross(b1)
      local c = col(i, 'ring')
      local prev = p + b1 * len
      for k = 1, n do
        local ang = k / n * 2 * math.pi
        local cur = p + (b1 * math.cos(ang) + b2 * math.sin(ang)) * len
        line(prev, cur, c, 3)
        prev = cur
      end
    end
  else
    for i = 1, 3 do
      local a = axes[i]
      local c = col(i, 'axis')
      local tip = p + a * len
      line(p + a * len * 0.15, tip, c, 4)
      local side1 = axes[i % 3 + 1] * len * 0.07
      local side2 = axes[(i + 1) % 3 + 1] * len * 0.07
      if mode == 1 then
        local head = tip + a * len * 0.25
        for _, sd in ipairs({side1, side1 * -1, side2, side2 * -1}) do line(tip + sd, head, c, 3) end
      else
        local box = {tip + side1 + side2, tip + side1 - side2, tip - side1 - side2, tip - side1 + side2}
        for k = 1, 4 do line(box[k], box[k % 4 + 1], c, 3) end
      end
    end
    if mode == 3 then
      -- the centre square (the whole part's size) faces the camera
      local r = d:cross(vec3(0, 0, 1))
      if r:length() < 1e-3 then r = vec3(1, 0, 0) end
      r = r:normalized() * len * 0.1
      local u = r:cross(d):normalized() * len * 0.1
      local c = col(0, 'centre')
      local box = {p + r + u, p + r - u, p - r - u, p - r + u}
      for k = 1, 4 do line(box[k], box[k % 4 + 1], c, 3) end
    end
  end
  S.gizmoScaleText(p + vec3(0, 0, len * 0.4))
end

-- every frame: the gizmo of the selected preview while the window is open and a gizmo mode is on
S.gizmoFrame = function()
  local mode = S.gizmoModePtr[0]
  local e = showWindow[0] and mode > 0 and selectedEntryId and entries[selectedEntryId] or nil
  if e and (e.state ~= 'ready' or (mode == 3 and not S.gizmoCanScale(e))) then e = nil end
  local pose = e and S.gizmoPose(e)
  S.gizmoBlockGrab(pose ~= nil)
  if not pose then
    S.gizmo.drag = nil
    if S.gizmo.nativeShown then
      S.gizmo.nativeShown = false
      pcall(function() worldEditorCppApi.setAxisGizmoSelectedElement(-1) end)
    end
    return
  end
  if S.gizmo.drag and S.gizmo.drag.id ~= e.id then S.gizmo.drag = nil end
  if not S.gizmoSimplePtr[0] and S.gizmoNativeOk() then
    local ok, err = pcall(S.gizmoNative, e, pose, mode)
    if ok then
      S.gizmo.nativeShown = true
      return
    end
    log('E', logTag, 'the game gizmo failed, the simple one is used: ' .. tostring(err))
    S.gizmoSimplePtr[0] = true
    S.gizmo.drag = nil
  end
  S.gizmoSimple(e, pose, mode)
end

-- the gizmo buttons in section 2
S.drawGizmoRow = function(e)
  imText('Gizmo (pele):')
  local n = S.gizmoCanScale(e) and 4 or 3
  if S.gizmoModePtr[0] >= n then S.gizmoModePtr[0] = 0 end
  for i = 1, n do
    im.SameLine()
    im.RadioButton2(S.gizmoNames[i] .. '##gizmo', S.gizmoModePtr, i - 1)
  end
  if S.gizmoModePtr[0] > 0 then
    im.SameLine()
    im.Checkbox('Paprastas gizmo', S.gizmoSimplePtr)
    if im.IsItemHovered() then
      im.SetTooltip('Jei zaidimo gizmo (is World Editor) nesimato - sitas nupiesia savo: storos linijos virs visko.')
    end
    im.TextColored(im.ImVec4(0.6, 0.6, 0.63, 1), 'Tempk rodykles, ziedus ar kubelius pele - slankikliai zemiau juda kartu. Dydis pritaikomas atleidus pele.')
  end
end

local function drawGhostSection()
  local ids = {}
  for id, _ in pairs(entries) do ids[#ids + 1] = id end
  table.sort(ids)
  if #ids == 0 then
    imText('Sukurk detale 1 dalyje - ji atsiras virs masinos.')
    return
  end

  if #ids > 1 and im.BeginChild1('##entries', im.ImVec2(0, S.px(70)), true) then
    for _, id in ipairs(ids) do
      local e = entries[id]
      if im.Selectable1(string.format('#%d %s##e%d', id, e.partName, id), id == selectedEntryId) then selectedEntryId = id end
    end
  end
  if #ids > 1 then im.EndChild() end

  local e = selectedEntryId and entries[selectedEntryId]
  if not e then
    selectedEntryId = ids[1]
    return
  end

  imText(string.format('Detale: %s (%s) -> masina %s', e.partName, e.model, tostring(e.targetName)))
  if e.state == 'loading' then imText('kraunama...') return end
  -- what it becomes on ATTACH, switchable here (the "Tik modelis" checkbox of section 1 stays on)
  if e.mode == 'meshonly' then
    im.TextColored(im.ImVec4(1.0, 0.72, 0.25, 1.0), 'Rezimas: TIK MODELIS - be fizikos, lenda kiaurai kliutis')
    im.SameLine()
    if im.SmallButton('Su fizika##ghostmode') then S.respawnGhost(e, false) return end
  elseif e.mode == 'part' then
    im.TextColored(im.ImVec4(0.55, 0.9, 0.55, 1.0), 'Rezimas: su fizika (virtualus tvirtinimas)')
    im.SameLine()
    if im.SmallButton('Tik modelis##ghostmode') then S.respawnGhost(e, true) return end
  end
  if e.engine2 and e.mode == 'part' then
    im.TextColored(im.ImVec4(1.0, 0.72, 0.25, 1.0), 'ANTRAS VARIKLIS: jo sukimo momentas prisides prie tavo variklio.')
  end

  local holdPtr = im.BoolPtr(e.hold)
  if im.Checkbox('Laikyti ore', holdPtr) then e.hold = holdPtr[0] end
  im.SameLine()
  if im.SmallButton('Taikinys = dabartine masina') then
    local player = getPlayerVehicle(0)
    if player and player:getID() ~= e.id and setupTarget(e, player) then msg('Taikinys pakeistas.') end
  end

  S.drawGizmoRow(e)
  imText('Pozicija masinos atzvilgiu (-Y = pirmyn). Tiksli reiksme - irasyk laukelyje desineje')
  im.PushItemWidth(S.px(120))
  im.InputFloat('+/- zingsnis (m)', S.stepPtr, 0.01, 0.1, '%.3f')
  im.PopItemWidth()
  local st = math.max(0.001, S.stepPtr[0])
  sliderRow('X (sonas)', e.off[1], st, -4, 4, '%.3f m')
  sliderRow('Y (pirmyn/atgal)', e.off[2], st, -8, 8, '%.3f m')
  sliderRow('Z (aukstis)', e.off[3], st, -3, 6, '%.3f m')
  sliderRow('Pasvirimas (X)', e.rot[1], 5, -180, 180, '%.1f deg')
  sliderRow('Pokrypis (Y)', e.rot[2], 5, -180, 180, '%.1f deg')
  sliderRow('Pasukimas (Z)', e.rot[3], 5, -180, 180, '%.1f deg')
  if e.mode == 'part' or e.mode == 'meshonly' or e.mode == 'partswap' or e.mode == 'engine' or e.mode == 'gearbox' then
    -- size: one factor for all axes, or one per axis (width X, length Y, height Z); the preview is
    -- built again at the new size once a slider / field is let go. A suspension (part swap) grows
    -- without its wheels (S.scaleSwapTree); a swapped engine only in its model (its physics stay the
    -- car's block), a swapped gearbox in its model and physics
    local isSusp = e.mode == 'partswap'
    if isSusp then imText('Pakabos dydis: ratai lieka savo dydzio, didinama tik pakaba.') end
    if e.mode == 'engine' then imText('Variklio dydis: didinamas tik modelis, fizika lieka tavo variklio.') end
    if e.mode == 'gearbox' then imText('Pavaru dezes dydis: modelis ir fizika.') end
    local apply = false
    if im.Checkbox('Dydis atskirai X / Y / Z', e.perAxisPtr) then
      if e.perAxisPtr[0] then
        for i = 1, 3 do e.scaleAxis[i][0] = e.scale[0] end
      else
        e.scale[0] = e.scaleAxis[1][0]
        apply = true
      end
    end
    if im.IsItemHovered() then
      im.SetTooltip(isSusp and 'Plotis, ilgis ir aukstis atskirai (pvz. platesne vaze - tik X, aukstesne pakaba - tik Z).'
        or 'Plotis, ilgis ir aukstis atskirai (pvz. platesnis buferis, ne aukstesnis).')
    end
    if e.perAxisPtr[0] then
      if S.scaleRow('Plotis (X)', e.scaleAxis[1]) then apply = true end
      if S.scaleRow('Ilgis (Y)', e.scaleAxis[2]) then apply = true end
      if S.scaleRow('Aukstis (Z)', e.scaleAxis[3]) then apply = true end
    else
      if S.scaleRow('Dydis (scale)', e.scale) then apply = true end
      if im.IsItemHovered() then
        im.SetTooltip(isSusp and 'Pakaba (svirtys, amortizatoriai, stebules) padideja / sumazeja apie savo centra, ratai ir stabdziai lieka tokio pat dydzio ir tik pasislenka kartu su stebulemis. Atleidus slankikli perziura persikrauna.'
          or e.mode == 'engine' and 'Variklio modelis padideja / sumazeja apie savo centra kartu su skriemuliais ir tiuningo detalemis (kompresorius, intake). Atleidus slankikli perziura persikrauna.'
          or 'Detale padideja / sumazeja apie savo centra (modelis ir fizika). Atleidus slankikli perziura persikrauna.')
      end
    end
    local b = e.builtScale
    if math.abs(b[1] - 1) > 1e-4 or math.abs(b[2] - 1) > 1e-4 or math.abs(b[3] - 1) > 1e-4 then
      if im.SmallButton('Tikras dydis') then
        e.scale[0] = 1
        for i = 1, 3 do e.scaleAxis[i][0] = 1 end
        apply = true
      end
    end
    e.scale[0] = math.min(10, math.max(0.05, e.scale[0]))
    for i = 1, 3 do e.scaleAxis[i][0] = math.min(10, math.max(0.05, e.scaleAxis[i][0])) end
    local want = e.perAxisPtr[0] and {e.scaleAxis[1][0], e.scaleAxis[2][0], e.scaleAxis[3][0]} or {e.scale[0], e.scale[0], e.scale[0]}
    if e.mode == 'engine' or e.engine2 then
      -- power by size: the torque / kW go with the engine's volume (S.enginePowerFactor), on ATTACH
      e.scalePowerPtr = e.scalePowerPtr or im.BoolPtr(e.scalePower ~= false)
      im.Checkbox('Galia (kW / Nm) pagal dydi', e.scalePowerPtr)
      if im.IsItemHovered() then
        im.SetTooltip('Didesnis variklis - didesnis turis: sukimo momentas ir galia keiciasi kartu su variklio turiu (plotis x ilgis x aukstis, pvz. x1.30 = x2.20). Turbo ir kompresorius didina kartu, N2O lieka toks pat. Isjungus - galia lieka donoro.')
      end
      if e.scalePowerPtr[0] then
        im.SameLine()
        imText(string.format('kW / Nm x%.2f', S.enginePowerFactor({scale = want, scalePower = true})))
      end
    end
    if apply and (math.abs(want[1] - b[1]) > 1e-3 or math.abs(want[2] - b[2]) > 1e-3 or math.abs(want[3] - b[3]) > 1e-3) then
      S.rescaleGhost(e)
      return
    end
  end
  if e.mode == 'part' or e.mode == 'meshonly' then
    -- a donor livery: the preview is built again with it
    local picked
    S.drawSkinPicker('ghost' .. e.id, e.model, e.skin, function(skin) picked = {skin = skin} end)
    if picked then
      e.skin = picked.skin
      S.respawnGhost(e, nil)
      return
    end
  end
  local isEngine = e.mode == 'engine'
  local isPartSwap = e.mode == 'partswap'
  local isGearbox = e.mode == 'gearbox' or isPartSwap -- same handling as a gearbox swap from here on
  if isEngine or isGearbox then
    if im.Button(isEngine and 'Senojo variklio vieta' or isPartSwap and 'Senosios pakabos vieta' or 'Senosios dezes vieta') then
      resetOffsets(e)
      for i = 1, 3 do e.off[i][0] = e.presetMove and e.presetMove[i] or 0 end
    end
    if im.IsItemHovered() then im.SetTooltip('Naujo variklio centras ten, kur buvo senojo') end
  else
    if im.Button('Donoro vieta') then resetOffsets(e) end
    if im.IsItemHovered() then im.SetTooltip('Detale ten, kur ji butu ant savo originalios masinos') end
    im.SameLine()
    if im.Button('Ant stogo') then putOnRoof(e) end
    if e.autoMove then
      im.SameLine()
      if im.Button('Kaip mano masinos detale') then
        resetOffsets(e)
        for i = 1, 3 do e.off[i][0] = e.autoMove[i] end
      end
    end
    im.SameLine()
    if im.Button('Veidrodine kopija') then
      local target = getVeh(e.targetId)
      S.spawnMirror(target, e.model, e.partName, {e.off[1][0], e.off[2][0], e.off[3][0]}, {e.rot[1][0], e.rot[2][0], e.rot[3][0]},
        e.pivot and {e.pivot.x, e.pivot.y, e.pivot.z}, e.mode == 'meshonly', S.scaleValue(e.builtScale[1], e.builtScale[2], e.builtScale[3]),
        not e.frontEnd and e.cut or nil, e.perAxisPtr[0])
    end
    if im.IsItemHovered() then im.SetTooltip('Atsiras tokia pati detale kitoje masinos puseje (kaire <-> desine), veidrodiskai.') end
    im.SameLine()
    if im.Button('Kopija') then S.copyPreview(e) end
    if im.IsItemHovered() then im.SetTooltip('Dar viena tokia pati detale toje pacioje vietoje (ta pati padetis ir dydis) - pastumdyk ja ir PRITVIRTINK.') end
  end

  im.Separator()
  if isEngine then
    imText('ENGINE SWAP: senas variklis (' .. tostring(e.replaces) .. ') bus pakeistas siuo.')
    imText('LOGIC SWAP: tavo variklio fizika lieka (niekas nesulus), keiciasi galia, sukimo momentas,')
    imText('apsukos, inercija, garsas. Tiuningas (ECU, internals, turbo...) - Parts meniu po varikliu.')
    im.Checkbox('Pakeisti ir variklio modeli (matosi donoro variklis)', S.engineMeshPtr)
    if im.IsItemHovered() then im.SetTooltip('Stumdyk perziura, kad modelis tilptu i variklio skyriu. Isjungus - lieka tavo variklio modelis, keiciasi tik galia ir garsas.') end
  elseif isPartSwap then
    local label = swapKinds[e.kind] and swapKinds[e.kind].label or tostring(e.kind)
    if e.added and e.kind == 'susp_R2' then
      imText('ANTRA GALINE ASIS: bus prideta uz esamos galines pakabos (pastumk Y, kad stovetu kur reikia).')
    elseif e.added then
      imText(string.format('%s: bus prideta (pastumk Y, kad stovetu kur reikia).', label:upper()))
    else
      imText(label:upper() .. ' SWAP: ' .. tostring(e.replaces) .. ' bus pakeista sita.')
    end
    if e.asRear then imText('Priekine pakaba kaip galine: jos ratai tampa galiniais, vairas uzrakinamas tiesiai.') end
    imText('Kartu keliauja ratai, stebules, amortizatoriai, stabdziai, vairavimas.')
    imText('Virinama tik per donoro tvirtinimo taskus - svirtys lieka judancios.')
    im.Checkbox('Jei ratai nebus varomi - ijungti universalias pavaras', S.autoDrivetrainPtr)
    if im.IsItemHovered() then im.SetTooltip('Patikrinama, ar naujos pakabos velenai randa masinos pavaras. Jei ne - ijungiamos universalios pavaros pagal 4 dalies nustatymus.') end
  elseif isGearbox then
    imText('GEARBOX SWAP: dabartine deze (' .. tostring(e.replaces) .. ') bus pakeista sita.')
    im.Checkbox('Kartu ijungti universalias pavaras (4 dalis)', S.autoDrivetrainPtr)
    if im.IsItemHovered() then im.SetTooltip('Rekomenduojama: kardanas, diferencialai ir pusasiai sugeneruojami is naujo, kad galia tikrai pasiektu ratus.') end
  end
  -- which of its sub parts come along (a frame alone; a subframe without its fuel tanks...)
  if S.drawSubParts(e) then return end
  -- cut it: only a frame's front, say
  if S.drawPreviewCut(e) then return end
  if not isEngine then -- a logic engine swap welds nothing
    imText(isGearbox and 'Tvirtinimas prie kebulo:' or 'Tvirtinimas (detale taps masinos dalimi):')
    if e.mode == 'part' then
      imText('Virtualus tvirtinimas: detale laiko 8 remo taskai aplink ja, prie masinos strukturos')
      imText('privirinami tik jie. Detale turi savo svori, fizika ir susidurimus.')
    end
    im.PushItemWidth(S.px(140))
    if im.InputInt('Suvirinimo tasku', S.maxWeldsPtr) then S.maxWeldsPtr[0] = math.min(40, math.max(1, S.maxWeldsPtr[0])) end
    im.InputFloat('Maks. tarpas (m)', S.maxGapPtr, 0.05, 0.25, '%.2f')
    if not S.unbreakablePtr[0] then
      im.InputFloat('Stiprumas (N)', S.strengthPtr, 5000, 20000, '%.0f')
      if im.IsItemHovered() then im.SetTooltip('Vienos suvirinimo sijos jega, nuo kurios ji nutruksta; lankstytis pradeda nuo puses. Numatyta 40000 (BeamNG buferio tvirtinimas - 28000).') end
    end
    im.PopItemWidth()
    im.Checkbox('Nesulauzoma', S.unbreakablePtr)
    if not isGearbox then
      im.SameLine()
      im.Checkbox('Be susidurimu', S.noCollisionPtr)
      if im.IsItemHovered() then im.SetTooltip('Detale nesimus su kitomis masinomis (tik dekoracija)') end
    end
  end
  im.Checkbox(string.format('Apsauga nuo sudauzymo pirmas %.1f s', S.settleSeconds), S.settlePtr)
  if im.IsItemHovered() then im.SetTooltip('Po spawn\'o / R visos masinos sijos kelias sekundes nesilanksto ir nelusta, kol naujos detales nusistovi. Po to - iprasta zalos fizika.') end

  if S.primaryButton(isEngine and 'ATLIKTI ENGINE SWAP' or isPartSwap and 'ATLIKTI PAKABOS SWAP' or isGearbox and 'ATLIKTI GEARBOX SWAP' or 'PRITVIRTINTI (idiegti i masina)', im.ImVec2(S.px(260), 0)) then
    mergeIntoTarget(e)
  end
  im.SameLine()
  if im.Button('Istrinti') then deleteEntry(e) end
end

local function drawInstalledSection(player)
  if not player then imText('Isek i masina.') return end
  local swap = getSwap(player:getID())
  if swap then
    imText(string.format('Variklis: %s (is %s), vietoj %s', tostring(swap.part), tostring(swap.model), tostring(swap.replaces)))
    if swap.scale ~= nil then im.SameLine() imText(S.scaleLabel(swap.scale)) end
    local powerK = S.enginePowerFactor(swap)
    if math.abs(powerK - 1) > 1e-3 then im.SameLine() imText(string.format('kW / Nm x%.2f', powerK)) end
    im.SameLine()
    if im.SmallButton('Perkelti##swap') then editSwap(player) end
    if im.IsItemHovered() then im.SetTooltip('Grazina sena varikli ir vel leidzia nauja stumdyti') end
    im.SameLine()
    if im.SmallButton('Grazinti originalu##swap') then removeSwap(player) end
    if (tonumber(swap.version) or 1) < 4 then
      im.SameLine()
      if im.SmallButton('PATAISYTI##fixengine') then editSwap(player) end
      if im.IsItemHovered() then im.SetTooltip('Senos versijos swap (fiziskai istatytas svetimas variklis). Grazina originalu ir atidaro perziura - spausk ATLIKTI ENGINE SWAP, bus padaryta nauju logic budu.') end
    end
  end
  local gbSwap = getPA(player:getID()).gearboxSwap
  if type(gbSwap) == 'table' then
    imText(string.format('Pavaru deze: %s (is %s), vietoj %s', tostring(gbSwap.part), tostring(gbSwap.model), tostring(gbSwap.replaces)))
    if gbSwap.scale ~= nil then im.SameLine() imText(S.scaleLabel(gbSwap.scale)) end
    im.SameLine()
    if im.SmallButton('Perkelti##gbswap') then editGearboxSwap(player) end
    im.SameLine()
    if im.SmallButton('Grazinti originalia##gbswap') then removeGearboxSwap(player) end
  end
  local fiSwap = getPA(player:getID()).fiSwap
  if type(fiSwap) == 'table' then
    imText(string.format('%s (logic): %s (is %s)', S.forcedInductionKind(fiSwap), tostring(fiSwap.part), tostring(fiSwap.model)))
    im.SameLine()
    if im.SmallButton('Grazinti originalu##fiswap') then S.removeForcedInduction(player) end
  end
  local radSwap = getPA(player:getID()).radiatorSwap
  if type(radSwap) == 'table' then
    imText(string.format('Radiatorius (logic): %s (is %s)', tostring(radSwap.part), tostring(radSwap.model)))
    im.SameLine()
    if im.SmallButton('Grazinti originalu##radswap') then S.removeRadiator(player) end
  end
  local anySwap = swap or type(gbSwap) == 'table' or type(radSwap) == 'table' or type(fiSwap) == 'table'
  for _, kind in ipairs({'sub_F', 'sub_R', 'susp_F', 'susp_F2', 'susp_R', 'susp_R2', 'susp_R3', 'susp_R4', 'susp_R5'}) do
    local ps = getPartSwap(player:getID(), kind)
    if ps then
      anySwap = true
      if ps.added then
        imText(string.format('%s: %s (is %s), prideta', swapKinds[kind].label, tostring(ps.part), tostring(ps.model)))
      else
        imText(string.format('%s: %s (is %s), vietoj %s', swapKinds[kind].label, tostring(ps.part), tostring(ps.model), tostring(ps.replaces)))
      end
      if ps.asRear then
        im.SameLine()
        imText('(priekine kaip galine)')
      end
      if ps.scale ~= nil then
        im.SameLine()
        imText(S.scaleLabel(ps.scale))
      end
      im.SameLine()
      if im.SmallButton('Perkelti##' .. kind) then editPartSwap(player, kind) end
      im.SameLine()
      if im.SmallButton('Grazinti originalia##' .. kind) then removePartSwap(player, kind) end
      if (tonumber(ps.version) or 1) < 15 then
        im.SameLine()
        if im.SmallButton('PATAISYTI##fix' .. kind) then upgradePartSwap(player, kind) end
        if im.IsItemHovered() then im.SetTooltip('Senos versijos swap: perdaro tvirtinima per donoro remo taskus (taiso vaira ir glitchus)') end
      end
    end
  end
  local extras = getExtras(player:getID())
  if #extras == 0 then
    if not anySwap then imText('Si masina dar neturi pridetu detaliu.') end
    return
  end
  for i, ex in ipairs(extras) do
    im.PushID1('extra' .. i)
    local isFront = type(ex.frontEnd) == 'table'
    if isFront then
      imText(string.format(ex.frontEnd.body and '%d. KEBULAS is %s (%d detales)' or '%d. PRIEKIS is %s (%d detales)', i, tostring(ex.model), #(ex.frontEnd.parts or {})))
    else
      imText(string.format('%d. %s  (is %s)%s', i, tostring(ex.part), tostring(ex.model), ex.meshOnly and '  [tik modelis]' or ex.dataOnly and '  [tik duomenys]'
        or ex.engine2 and '  [antras variklis]' or ex.noLogic and '  [be logikos]' or ''))
    end
    if ex.dataOnly then
      -- nothing to move, mirror or give physics: it can only come off
      im.SameLine()
      if im.SmallButton('Nuimti') then removeExtra(player, i) end
    else
      if S.extraScale(ex) then
        im.SameLine()
        imText(S.scaleLabel(ex.scale))
      end
      im.SameLine()
      if im.SmallButton('Perkelti') then editExtra(player, i) end
      if im.IsItemHovered() then im.SetTooltip('Nuima detale ir vel leidzia ja stumdyti') end
      im.SameLine()
      if im.SmallButton('Kopija') then S.copyExtra(player, i) end
      if im.IsItemHovered() then im.SetTooltip('Tokia pati detale kaip perziura toje pacioje vietoje; si lieka ant masinos.') end
      -- its own car's livery (the car's livery has nothing for another car's meshes)
      if #S.donorSkins(ex.model) > 0 then
        im.SameLine()
        if im.SmallButton('Livery') then im.OpenPopup('##skinpop' .. i) end
        if im.BeginPopup('##skinpop' .. i) then
          if im.Selectable1('Be livery##exskinnone', ex.skin == nil) and ex.skin ~= nil then S.setExtraSkin(player, i, nil) end
          for _, s in ipairs(S.donorSkins(ex.model)) do
            if ui_imgui.Selectable1(s.label .. '##exskin' .. s.skin, s.skin == ex.skin) and s.skin ~= ex.skin then S.setExtraSkin(player, i, s.skin) end
          end
          im.EndPopup()
        end
      end
      im.SameLine()
      if im.SmallButton('Nuimti') then removeExtra(player, i) end
      if isFront and im.IsItemHovered() then im.SetTooltip(ex.frontEnd.body and 'Kebulas nuimamas, tavo masinos kebulas vel matosi.' or 'Priekis nuimamas, tavo masinos savos priekio detales grizta.') end
    end
    if not ex.dataOnly and not isFront then
      im.SameLine()
      if im.SmallButton('Veidrodis') then S.spawnMirror(player, ex.model, ex.part, ex.move, ex.rot, ex.pivot, ex.meshOnly, ex.scale, ex.cut, ex.perAxis) end
      if im.IsItemHovered() then im.SetTooltip('Tokia pati detale kitoje puseje: atsiras perziura, pastumdyk ir PRITVIRTINK.') end
      im.SameLine()
      if ex.meshOnly then
        if im.SmallButton('Su fizika') then S.setExtraPhysics(player, i, true) end
        if im.IsItemHovered() then im.SetTooltip('Detale gauna savo fizika, svori ir susidurimus (virtualus tvirtinimas), toje pacioje vietoje.') end
      else
        if im.SmallButton('Tik modelis') then S.setExtraPhysics(player, i, false) end
        if im.IsItemHovered() then im.SetTooltip('Lieka tik detales modelis, be fizikos (nesveria, nesimusa).') end
        -- its controllers, devices and triggers off (a tow bar that takes over the car's throttle)
        im.SameLine()
        if ex.noLogic then
          if im.SmallButton('Su logika') then S.setExtraLogic(player, i, true) end
          if im.IsItemHovered() then im.SetTooltip('Detale vel atsinesa savo logika: valdiklius, pavaru irenginius ir mygtukus.') end
        else
          if im.SmallButton('Be logikos') then S.setExtraLogic(player, i, false) end
          if im.IsItemHovered() then im.SetTooltip('Lieka tik detales fizika, modelis ir kabliukai: jos valdikliai, pavaru irenginiai ir mygtukai nekeliauja i masina (pvz. tempimo strypas nebeperima gazo). Kabinasi L klavisu.') end
        end
      end
    end
    im.PopID()
  end
end

-- section 5: logic suspension (the car's own geometry, donor character and / or sliders)
local function drawSuspSection(player)
  if not player then imText('Isek i masina.') return end
  local id = player:getID()
  local current = getPA(id).suspTune

  -- show the car's saved settings when switching cars
  if suspLoadedFor ~= id then
    suspLoadedFor = id
    for _, axle in ipairs({'F', 'R'}) do
      local ui, s = suspUI[axle], type(current) == 'table' and current[axle] or nil
      ui.lift[0] = s and (tonumber(s.lift) or 0) * 100 or 0
      ui.spring[0] = s and tonumber(s.springMul) or 1
      ui.damp[0] = s and tonumber(s.dampMul) or 1
      ui.sway[0] = s and tonumber(s.swayMul) or 1
      ui.donor = s and s.donor or nil
    end
  end

  imText('Tavo pakabos geometrija ir fizika lieka - keiciasi tik jos charakteris. Niekas nelus.')
  imText('Donoro charakteri pasirink 1 dalyje: pakabu aplankas -> "LOGIC: perkelti tik charakteri".')
  for _, axle in ipairs({'F', 'R'}) do
    local ui = suspUI[axle]
    im.PushID1('susp' .. axle)
    im.Separator()
    imText(axle == 'F' and 'PRIEKIS' or 'GALAS')
    if ui.donor then
      imText(string.format('  donoro charakteris: %s (%s)', tostring(ui.donor.part), tostring(ui.donor.model)))
      im.SameLine()
      if im.SmallButton('pamirsti') then ui.donor = nil end
    end
    im.PushItemWidth(S.fitWidth({'Prosvaisa (cm)', 'Spyruokles x', 'Amortizatoriai x', 'Stabilizatorius x'}) or S.px(-170))
    im.SliderFloat('Prosvaisa (cm)', ui.lift, -20, 60, '%+.1f cm')
    im.SliderFloat('Spyruokles x', ui.spring, 0.1, 6, '%.2f')
    im.SliderFloat('Amortizatoriai x', ui.damp, 0.1, 6, '%.2f')
    im.SliderFloat('Stabilizatorius x', ui.sway, 0, 6, '%.2f')
    im.PopItemWidth()
    im.PopID()
  end
  im.Separator()
  if S.primaryButton('PRITAIKYTI PAKABA', im.ImVec2(S.px(220), 0)) then applySuspTune(player) end
  im.SameLine()
  if im.Button('Atstatyti originalia') then
    for _, axle in ipairs({'F', 'R'}) do suspUI[axle] = newSuspUI() end
    applySuspTune(player)
  end
  if type(current) == 'table' then imText('Busena: pritaikyta (logic).') end
  if not S.steerLockHidden then S.drawSteerLockSection(player) end
  S.drawRearSteerSection(player)
  S.drawCornerWheelsSection(player)
  S.drawHydraulicsSection(player)
end

-- lowrider hydraulics (S.applyHydraulics): travel, speed and stiffness, on or off; driven by keys
S.drawHydraulicsSection = function(player)
  local id = player:getID()
  local current = getPA(id).hydraulics
  if not S.hydRangePtr then S.hydRangePtr, S.hydSpeedPtr, S.hydStiffPtr = im.FloatPtr(20), im.FloatPtr(2), im.FloatPtr(150) end
  if S.hydLoadedFor ~= id then
    S.hydLoadedFor = id
    if type(current) == 'table' then
      S.hydRangePtr[0] = (tonumber(current.range) or 0.2) * 100
      S.hydSpeedPtr[0] = tonumber(current.speed) or 2
      S.hydStiffPtr[0] = (tonumber(current.stiff) or 150000) / 1000
    end
  end
  ui_imgui.SeparatorText(L('Lowrider hidraulika'))
  imText('Prie kiekvieno rato - hidraulinis cilindras: priekis, galas, sonai ir visa masina kyla / leidziasi klavisais, galima pasokti.')
  sliderRow('Eiga (cm)', S.hydRangePtr, 1, 3, 40, '%.0f cm')
  sliderRow('Greitis', S.hydSpeedPtr, 0.5, 0.5, 10, '%.1f')
  sliderRow('Standumas (kN/m)', S.hydStiffPtr, 10, 20, 1000, '%.0f')
  if S.primaryButton('IJUNGTI / ATNAUJINTI##hyd', im.ImVec2(S.px(220), 0)) then
    local spec = {range = S.hydRangePtr[0] / 100, speed = S.hydSpeedPtr[0], stiff = S.hydStiffPtr[0] * 1000}
    if respawnWithConfig(player, function(cfg) cfg.partAttacher.hydraulics = spec end) then msg('Hidraulika ijungta.', 5) end
  end
  if type(current) == 'table' then
    im.SameLine()
    if im.Button('Isjungti##hyd') then respawnWithConfig(player, function(cfg) cfg.partAttacher.hydraulics = nil end) end
    im.SameLine()
    if im.Button('Atstatyti auksti##hyd') then player:queueLuaCommand('electrics.values.upaHydReset = 1') end
    im.SameLine()
    if im.Button('Maybach sokis (5 s)##hyd') then player:queueLuaCommand('electrics.values.upaHydDance = 1') end
    local r = S.hydResult[id]
    if r then imText(string.format('Busena: ijungta - %d cilindrai.', r.wheels)) end
  end
  imText('Klavisai: Alt + Numpad 8/2 priekis, 9/3 galas, 4/6 pakrypti, 5/0 visa masina, Alt + Space - suolis (keiciama Options > Controls).')
  imText('Maybach sokis: Alt + Numpad 7 - masina 5 s soka (paspaudus dar karta - sustoja).')
end

-- switched on: the left twin slots start with the wheels (and their tyres, hubcaps) the car has now,
-- not with the slot's default
S.copyWheelsToTwins = function(cfg)
  local function walk(node, depth)
    if type(node) ~= 'table' or type(node.children) ~= 'table' or depth > 20 then return end
    local twins = {}
    for id, child in pairs(node.children) do
      if type(id) == 'string' and S.isWheelSlot(id) and node.children[id .. S.cornerSuffix] == nil then
        local twin = deepcopy(child)
        twin.id = id .. S.cornerSuffix
        twins[twin.id] = twin
      end
    end
    for id, twin in pairs(twins) do node.children[id] = twin end
    for _, child in pairs(node.children) do walk(child, depth + 1) end
  end
  walk(cfg.partsTree, 0)
  -- an old flat config
  if type(cfg.parts) == 'table' then
    local add = {}
    for id, name in pairs(cfg.parts) do
      if type(id) == 'string' and S.isWheelSlot(id) and cfg.parts[id .. S.cornerSuffix] == nil then add[id .. S.cornerSuffix] = name end
    end
    for id, name in pairs(add) do cfg.parts[id] = name end
  end
end

-- a different wheel on every corner (S.addCornerSlots): on or off; the wheels are picked in the
-- game's own Parts menu
S.drawCornerWheelsSection = function(player)
  local on = getPA(player:getID()).cornerWheels == true
  ui_imgui.SeparatorText(L('Skirtingi ratai kiekvienam kampui'))
  imText('Ijungus, zaidimo Parts meniu (ESC > Vehicle Config) prie "Front Wheels" ir "Rear Wheels" atsiras "- left" ir "- right": kiekvienam ratui savo ratlankis ir padanga.')
  if on then
    imText('Busena: ijungta.')
    if im.Button('Isjungti##corner') then respawnWithConfig(player, function(cfg) cfg.partAttacher.cornerWheels = nil end) end
  elseif S.primaryButton('IJUNGTI##corner', im.ImVec2(S.px(220), 0)) then
    if respawnWithConfig(player, function(cfg)
      cfg.partAttacher.cornerWheels = true
      S.copyWheelsToTwins(cfg)
    end) then
      msg('Skirtingi ratai ijungti: ESC > Vehicle Config > Parts - kiekvienam ratui pasirink savo.', 8)
    end
  end
end

-- front wheel lock (S.applySteerLock): ticked, the front wheels turn up to the slider's angle
S.drawSteerLockSection = function(player)
  local id = player:getID()
  local current = getPA(id).steerLock
  if not S.steerLockPtr then S.steerLockPtr, S.steerLockOnPtr = im.FloatPtr(45), im.BoolPtr(false) end
  if S.steerLockLoadedFor ~= id then
    S.steerLockLoadedFor = id
    S.steerLockOnPtr[0] = type(current) == 'table'
    if type(current) == 'table' then S.steerLockPtr[0] = tonumber(current.angle) or 45 end
  end
  ui_imgui.SeparatorText(L('Vairo pasukimas (priekiniu ratu kampas)'))
  im.Checkbox('Keisti vairo pasukima', S.steerLockOnPtr)
  if im.IsItemHovered() then im.SetTooltip('Virtualus vairas: kiekviena priekine stebule gauna savo sukimo asi (kingpin) ir ja suka vairas tiksliai iki sio kampo; masinos vairo cilindrai ratus tik laiko tiesiai.') end
  local r = S.steerResult[id]
  -- the car's own lock: from its last load with the setting, else from its data now (once per spawn)
  local own = r and r.own
  if not own and type(current) ~= 'table' then
    local vd = getVData(id)
    local c = S.steerOwnCache
    if not (c and c.id == id and c.vd == vd) then
      local okE, est = pcall(S.steerLockEstimate, vd or {})
      S.steerOwnCache = {id = id, vd = vd, own = okE and est or nil}
    end
    own = S.steerOwnCache.own
  end
  if own then
    im.SameLine()
    imText(string.format('(masinos savas: ~%.0f deg)', own))
  end
  if S.steerLockOnPtr[0] then
    im.PushItemWidth(S.fitWidth({'Ratu kampas'}) or S.px(-170))
    im.SliderFloat('Ratu kampas', S.steerLockPtr, 5, 80, '%.0f deg')
    if im.IsItemHovered() then im.SetTooltip('Iki 80 laipsniu (toliau trauke persiverstu). Virs ~45 ratai gali liesti kebula ar svirtis; jei masina tampa nestabili, pakeitimas atsaukiamas savaime.') end
    im.PopItemWidth()
    S.steerLockPtr[0] = math.max(5, math.min(80, S.steerLockPtr[0]))
    if S.primaryButton('PRITAIKYTI VAIRA##steerlock', im.ImVec2(S.px(220), 0)) then
      local spec = {angle = math.floor(S.steerLockPtr[0] + 0.5)}
      if respawnWithConfig(player, function(cfg) cfg.partAttacher.steerLock = spec end) then
        msg(string.format('Priekiniai ratai suksis iki ~%d deg.', spec.angle), 6)
      end
    end
  end
  if type(current) == 'table' then
    if S.steerLockOnPtr[0] then im.SameLine() end
    if im.Button('Isjungti##steerlock') then
      S.steerLockOnPtr[0] = false
      if respawnWithConfig(player, function(cfg) cfg.partAttacher.steerLock = nil end) then
        msg('Vairo pasukimas vel gamyklinis.', 5)
      end
    end
  end
  if type(current) == 'table' and r then
    if r.state == 'failed' then
      imText('Priekiniu ratu stebuliu nepavyko atskirti - vairas lieka masinos savas.')
    elseif r.state then
      imText(string.format('Busena: ijungta - priekiniai ratai iki ~%d deg.', tonumber(current.angle) or 45))
      imText('Masinos vairo cilindrai laiko ratus tiesiai, juos suka virtualus vairas.')
    end
  end
end

-- rear wheel steering (S.applyRearSteer): its mode and largest angle, on or off
S.drawRearSteerSection = function(player)
  local id = player:getID()
  local current = getPA(id).rws
  if not S.rwsModePtr then S.rwsModePtr, S.rwsAnglePtr = im.IntPtr(0), im.FloatPtr(6) end
  if S.rwsLoadedFor ~= id then
    S.rwsLoadedFor = id
    if type(current) == 'table' then
      S.rwsAnglePtr[0] = tonumber(current.angle) or 6
      for i, m in ipairs(S.rwsModes) do if m.id == current.mode then S.rwsModePtr[0] = i - 1 end end
    end
  end
  ui_imgui.SeparatorText(L('Galiniu ratu vairavimas (4WS, kaip Pessima AWS)'))
  imText('Galiniai ratai sukasi kartu su priekiniais: kiekvienas ratas su disku gauna savo sukimo asi (kingpin), pakaba ar tiltas lieka vietoje.')
  for i, m in ipairs(S.rwsModes) do im.RadioButton2(m.label .. '##rws', S.rwsModePtr, i - 1) end
  im.PushItemWidth(S.fitWidth({'Didziausias kampas'}) or S.px(-170))
  im.SliderFloat('Didziausias kampas', S.rwsAnglePtr, 1, 45, '%.0f deg')
  if im.IsItemHovered() then im.SetTooltip('Kampas stovint ir letai. Rezimas "pagal greiti" greitai vaziuojant ji riboja iki keliu laipsniu. Virs ~20 laipsn. ratai gali liesti kebula ar svirtis, o pakaba - lenktis.') end
  im.PopItemWidth()
  if S.primaryButton('IJUNGTI / ATNAUJINTI##rws', im.ImVec2(S.px(220), 0)) then
    local mode = (S.rwsModes[S.rwsModePtr[0] + 1] or S.rwsModes[1]).id
    local spec = {mode = mode, angle = math.floor(S.rwsAnglePtr[0] + 0.5)}
    if respawnWithConfig(player, function(cfg) cfg.partAttacher.rws = spec end) then
      msg('Galiniu ratu vairavimas ijungtas. Jei masina tampa nestabili - pakeitimas atsaukiamas savaime.', 8)
    end
  end
  if type(current) == 'table' then
    im.SameLine()
    if im.Button('Isjungti##rws') then respawnWithConfig(player, function(cfg) cfg.partAttacher.rws = nil end) end
    local r = S.rwsResult[id]
    if r and r.steered == 0 then
      imText('Galiniu ratu stebuliu nepavyko atskirti - si pakaba nesisuka.')
    elseif r then
      imText(string.format('Busena: ijungta - vairuojami %d galiniai ratai, iki %d deg.', r.steered, tonumber(current.angle) or 6))
    end
  end
end

local function drawDrivetrainSection(player)
  if not player then imText('Isek i masina.') return end
  local id = player:getID()
  local current = getPA(id).drivetrain
  local active = type(current) == 'table' and current.enabled

  -- show the car's saved settings when switching cars
  if dtLoadedFor ~= id then
    dtLoadedFor = id
    if active then
      for i, v in ipairs(layouts) do if v == current.layout then S.dtLayoutPtr[0] = i - 1 end end
      for i, v in ipairs(diffTypes) do if v == current.diffType then S.dtDiffPtr[0] = i - 1 end end
      for i, v in ipairs(diffTypes) do if v == current.centerType then S.dtCenterPtr[0] = i - 1 end end
      S.dtSplitPtr[0] = tonumber(current.frontSplit) or 0.4
      S.dtFinalPtr[0] = tonumber(current.finalDrive) or 3.7
      S.dtLockFPtr[0], S.dtLockRPtr[0], S.dtLockCPtr[0] = current.lockerF == true, current.lockerR == true, current.lockerC == true
      S.dtPartTimePtr[0], S.dtLowRangePtr[0] = current.partTime == true, current.lowRange == true
      S.dtLowRatioPtr[0] = tonumber(current.lowRatio) or 2.72
    else
      local fd = readFinalDrive(id)
      if fd and fd > 1 then S.dtFinalPtr[0] = fd end
    end
  end

  imText('Sugeneruoja kardana, diferencialus ir pusasius nuo BET KOKIOS pavaru dezes iki ratu.')
  imText('Busena: ' .. (active and string.format('IJUNGTA (%s, %s, %.2f)', tostring(current.layout), tostring(current.diffType), tonumber(current.finalDrive) or 0) or 'isjungta (originalios pavaros)'))

  imText('Varomi ratai:')
  for i, name in ipairs(layouts) do
    im.SameLine()
    im.RadioButton2(name .. '##layout', S.dtLayoutPtr, i - 1)
  end
  imText('Tilto diferencialas:')
  for i, name in ipairs(diffTypes) do
    im.SameLine()
    im.RadioButton2(name .. '##axdiff', S.dtDiffPtr, i - 1)
  end
  imText('Uzrakinami (locker):')
  im.SameLine()
  im.Checkbox('Priekinis##lockF', S.dtLockFPtr)
  im.SameLine()
  im.Checkbox('Galinis##lockR', S.dtLockRPtr)
  local awd = S.dtLayoutPtr[0] == 2
  local partTime = awd and S.dtPartTimePtr[0]
  if awd and not partTime then
    im.SameLine()
    im.Checkbox('Centrinis (abu tiltai kartu)##lockC', S.dtLockCPtr)
  end
  if im.IsItemHovered() then im.SetTooltip('Uzrakinamas diferencialas turi 2 rezimus: pasirinktas tipas ir "locked" (abi puses sukasi vienodai). Perjungiama vaziuojant - mygtukais zemiau arba zaidimo klavisu "Toggle differential mode".') end
  if awd then
    im.Checkbox('Perjungiamas 2WD / 4WD (part-time)', S.dtPartTimePtr)
    if im.IsItemHovered() then im.SetTooltip('Vietoj centrinio diferencialo - skirstymo deze kaip visureigiuose: 2WD (galas) arba 4WD (priekis ir galas sujungti 50 / 50). Perjungiama vaziuojant. Ant sauso asfalto 4WD posukiuose "stringa" - kaip tikroje masinoje.') end
    if S.dtPartTimePtr[0] then imText('   4WD rezime abu tiltai sujungti ir sukasi kartu (centrinio uzrakto nereikia).') end
  end
  if awd and not partTime then
    imText('Centrinis diferencialas:')
    for i, name in ipairs(diffTypes) do
      im.SameLine()
      im.RadioButton2(name .. '##cdiff', S.dtCenterPtr, i - 1)
    end
    im.PushItemWidth(S.fitWidth({'Priekio dalis (AWD)'}) or S.px(-160))
    im.SliderFloat('Priekio dalis (AWD)', S.dtSplitPtr, 0.05, 0.95, '%.2f')
    im.PopItemWidth()
  end
  im.Checkbox('Zemoji pavara (low range)', S.dtLowRangePtr)
  if im.IsItemHovered() then im.SetTooltip('Papildoma deze po pavaru deze: High (1:1) arba Low - letai, bet labai stipriai (bekelei, kopimui). Perjungiama vaziuojant.') end
  if S.dtLowRangePtr[0] then
    im.PushItemWidth(S.fitWidth({'Zemosios santykis'}) or S.px(-160))
    im.SliderFloat('Zemosios santykis', S.dtLowRatioPtr, 1.5, 4.5, '%.2f')
    im.PopItemWidth()
  end
  im.PushItemWidth(S.fitWidth({'Galutine pavara'}) or S.px(-160))
  im.SliderFloat('Galutine pavara', S.dtFinalPtr, 1.5, 8, '%.2f')
  im.PopItemWidth()
  if im.IsItemHovered() then im.SetTooltip('Didesnis skaicius = greitesnis isibegejimas, mazesnis max greitis. Ctrl+click - ivesti') end
  if im.SmallButton('Nuskaityti dabartine galutine pavara') then
    local fd = readFinalDrive(id)
    if fd then
      S.dtFinalPtr[0] = fd
      msg(string.format('Dabartine galutine pavara: %.2f', fd), 4)
    else
      msg('Nepavyko nuskaityti.', 4)
    end
  end

  if S.primaryButton(active and 'Atnaujinti pavaras' or 'IJUNGTI universalias pavaras', im.ImVec2(S.px(240), 0)) then
    setDrivetrain(player, drivetrainSpecFromUI())
  end
  if active then
    im.SameLine()
    if im.Button('Isjungti (originalios)') then setDrivetrain(player, nil) end
  end

  -- what the drivetrain on the car can switch while driving: lockers, 2WD / 4WD, high / low
  local partTimeOn = current and current.partTime and current.layout == 'AWD'
  if active and (current.lockerF or current.lockerR or (current.lockerC and not partTimeOn) or partTimeOn or current.lowRange) then
    im.Separator()
    imText('Perjungti vaziuojant:')
    -- every device with more than one mode whose name starts with one of the prefixes
    local function toggle(prefixes)
      local conds = {}
      for _, p in ipairs(prefixes) do conds[#conds + 1] = string.format('d.name:find(%q, 1, true) == 1', p) end
      player:queueLuaCommand(string.format("for _, d in pairs(powertrain.getDevices()) do if type(d.availableModes) == 'table' and #d.availableModes > 1 and (%s) then powertrain.toggleDeviceMode(d.name) end end",
        table.concat(conds, ' or ')))
    end
    local buttons = {}
    if partTimeOn then buttons[#buttons + 1] = {'2WD / 4WD##tglTC', {'upa_transfercase'}} end
    if current.lowRange then buttons[#buttons + 1] = {'High / Low##tglRB', {'upa_rangebox'}} end
    if current.lockerF then buttons[#buttons + 1] = {'Priekinis##tglF', {'differential_F', 'tandem_F'}} end
    if current.lockerR then buttons[#buttons + 1] = {'Galinis##tglR', {'differential_R', 'tandem_R'}} end
    if current.lockerC and not partTimeOn then buttons[#buttons + 1] = {'Centrinis##tglC', {'upa_center_diff'}} end
    for _, b in ipairs(buttons) do
      im.SameLine()
      if im.SmallButton(b[1]) then toggle(b[2]) end
    end
    if current.lockerF or current.lockerR or current.lockerC then
      im.SameLine()
      if im.SmallButton('Visi diferencialai##tglAll') then player:queueLuaCommand('powertrain.toggleDefaultDiffs()') end
    end
    -- everything at once: every lockable diff locked and the transfer case in 4WD (both axles and
    -- both sides of each axle turn together), or all of it back
    local lockAll = "for _, d in pairs(powertrain.getDevices()) do local m = d.availableModes if type(m) == 'table' and #m > 1 then local want "
      .. "if d.type == 'differential' then for _, x in ipairs(m) do if x == 'locked' then want = 'locked' end end "
      .. "elseif d.type == 'splitShaft' then want = 'connected' end "
      .. "if want and d.mode ~= want then powertrain.setDeviceMode(d.name, want) end end end"
    local unlockAll = "for _, d in pairs(powertrain.getDevices()) do local m = d.availableModes if type(m) == 'table' and #m > 1 then local want "
      .. "if d.type == 'differential' then want = d.defaultMode if want == 'locked' then for _, x in ipairs(m) do if x ~= 'locked' then want = x break end end end "
      .. "elseif d.type == 'splitShaft' then want = 'disconnected' end "
      .. "if want and d.mode ~= want then powertrain.setDeviceMode(d.name, want) end end end"
    if im.Button('UZRAKINTI VISKA##lockAll') then player:queueLuaCommand(lockAll) end
    if im.IsItemHovered() then im.SetTooltip('Visi uzrakinami diferencialai - locked, skirstymo deze - 4WD: abu tiltai ir abi kiekvieno tilto puses sukasi kartu.') end
    im.SameLine()
    if im.Button('ATRAKINTI VISKA##unlockAll') then player:queueLuaCommand(unlockAll) end
  end
  S.drawEvSection(player)
  S.drawJetSection(player)
  S.drawIndestructibleSection(player)
  S.drawExhaustSection(player)
end

-- the jet car (S.applyJet): the attached rocket on the throttle, its fuel; on or off
S.drawJetSection = function(player)
  local id = player:getID()
  local current = getPA(id).jet
  if not S.jetFuelPtr then S.jetFuelPtr = im.FloatPtr(120) end
  if S.jetLoadedFor ~= id then
    S.jetLoadedFor = id
    if type(current) == 'table' then S.jetFuelPtr[0] = tonumber(current.fuel) or 120 end
  end
  ui_imgui.SeparatorText(L('Reaktyvine masina (raketa su W)'))
  imText('Uzdeta raketa (JATO) dirba nuo W kaip 50-uju reaktyviniu masinu: kuo labiau spaudi gaza, tuo stipriau stumia (atbuline - ne). Alt+J veikia toliau.')
  sliderRow('Kuras (s pilna trauka)', S.jetFuelPtr, 5, 5, 600, '%.0f s')
  if S.primaryButton('IJUNGTI / ATNAUJINTI##jet', im.ImVec2(S.px(220), 0)) then
    local spec = {fuel = math.floor(S.jetFuelPtr[0] + 0.5)}
    if respawnWithConfig(player, function(cfg) cfg.partAttacher.jet = spec end) then msg('Reaktyvine masina: raketa dirba nuo W.', 5) end
  end
  if type(current) == 'table' then
    im.SameLine()
    if im.Button('Isjungti##jet') then respawnWithConfig(player, function(cfg) cfg.partAttacher.jet = nil end) end
    local r = S.jetResult[id]
    if r and r.found then
      imText(string.format('Busena: ijungta - raketa dirba nuo W, kuro %d s (R - papildo).', r.fuel))
    elseif r then
      imText('Ant masinos nera raketos: uzdek ja 1 dalyje mygtuku "Raketa (JATO)", tada spausk IJUNGTI / ATNAUJINTI.')
    end
  end
end

-- an indestructible engine (config indestructibleEngine): the vehicle side guards the engine
-- devices (partAttacherEngineGuard); its block's own beams - the part its torque reaction nodes
-- belong to - never bend or break, and no trigger beam can switch it off. Returns a log line.
S.hardenEngine = function(vehicle)
  vehicle.upaIndestructibleEngine = true
  local names = {}
  for _, d in pairs(type(vehicle.powertrain) == 'table' and vehicle.powertrain or {}) do
    if type(d) == 'table' and (d.type == 'combustionEngine' or d.type == 'electricMotor') and type(d.name) == 'string' then names[#names + 1] = d.name end
  end
  local origins = {}
  for _, name in ipairs(names) do
    local data = vehicle[name]
    if type(data) == 'table' then
      data.breakTriggerBeam = nil
      for _, cid in pairs(type(data.torqueReactionNodes_nodes) == 'table' and data.torqueReactionNodes_nodes or {}) do
        local n = vehicle.nodes[cid]
        if n and n.partOrigin then origins[n.partOrigin] = true end
      end
    end
  end
  local blockNodes = {}
  for cid, n in pairs(vehicle.nodes or {}) do
    if type(n) == 'table' and origins[n.partOrigin] then blockNodes[n.cid or cid] = true end
  end
  local hard = 0
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and blockNodes[b.id1] and blockNodes[b.id2] then
      b.beamStrength, b.beamDeform = math.huge, math.huge
      b.breakGroup, b.deformGroup = nil, nil
      hard = hard + 1
    end
  end
  local list = {}
  for o, _ in pairs(origins) do list[#list + 1] = o end
  table.sort(list)
  return string.format('%s - damage off; %d beams of its block (%s) never bend or break', #names > 0 and table.concat(names, ', ') or 'no engine',
    hard, #list > 0 and table.concat(list, ', ') or '-')
end

-- section 4: the indestructible engine, the unkillable clutch and the extreme radiator (config
-- indestructibleEngine / unkillableClutch / extremeRadiator: S.hardenEngine + the vehicle side's
-- partAttacherEngineGuard), switched on together with one button
S.durableKeys = {
  {key = 'indestructibleEngine', label = 'Variklis niekada nesugenda',
    tip = 'Variklis nebesugenda: nuo per dideliu apsuku, per didelio sukimo momento, vandens, perkaitimo (tarpine, ziedai, guoliai, issilydes blokas), alyvos trukumo ir smugio. Jo blokas nebesilanksto ir nelusta. Be kuro jis vis tiek sustoja. Veikia ir elektros varikliui.'},
  {key = 'unkillableClutch', label = 'Sankaba niekada neslysta ir nesudega',
    tip = 'Sankaba atlaiko tris kartus didesni sukimo momenta nei stipriausias variklis gali duoti, niekada neikaista, nesidevi ir nesugenda. Paspaudus sankabos pedala ji vis tiek atsijungia. Automato hidrotransformatorius slysta kaip iprastai (taip automatas pajuda is vietos).'},
  {key = 'extremeRadiator', label = 'Ekstremalus radiatorius - niekada neperkaista',
    tip = 'Variklio skystis, alyva, blokas ir cilindrai niekada neikaista daugiau nei sveikas silto variklio darbas - kad ir kokia apkrova, sugadintas radiatorius ar istekejes skystis.'},
}
S.drawIndestructibleSection = function(player)
  local id = player:getID()
  local pa = getPA(id)
  if S.durableFor ~= id or not S.durablePtr then
    S.durableFor, S.durablePtr = id, {}
    for _, d in ipairs(S.durableKeys) do S.durablePtr[d.key] = im.BoolPtr(pa[d.key] == true) end
  end
  ui_imgui.SeparatorText(L('Nesunaikinamas variklis'))
  local changed = false
  for _, d in ipairs(S.durableKeys) do
    im.Checkbox(d.label .. '##durable_' .. d.key, S.durablePtr[d.key])
    if im.IsItemHovered() then im.SetTooltip(d.tip) end
    if S.durablePtr[d.key][0] ~= (pa[d.key] == true) then changed = true end
  end
  if changed then
    if S.primaryButton('PRITAIKYTI##durable', im.ImVec2(S.px(200), 0)) then
      if respawnWithConfig(player, function(cfg)
        for _, d in ipairs(S.durableKeys) do cfg.partAttacher[d.key] = S.durablePtr[d.key][0] or nil end
      end) then
        msg('Variklio, sankabos ir radiatoriaus apsauga pritaikyta.', 5)
      end
    end
    im.SameLine()
    imText('Pakeista - spausk PRITAIKYTI (masina persikraus).')
  end
end

-- what the loaded car weighs (its points' masses: without fuel and cargo) and what brings it: the
-- car's own parts, each added part, each swap (its parts, wheels and frame points), the mod's helper
-- points; how much the stability fix added (stabilizeNodes); the lightest it can get (S.massFloors).
-- Kept with the vehicle data.
S.weightInfo = function(player)
  local id = player:getID()
  local vd = getVData(id)
  if not (vd and type(vd.nodes) == 'table') then return nil end
  if S.weightCache and S.weightCache.vd == vd then return S.weightCache.res end
  local defaultMass = tonumber(type(vd.options) == 'table' and vd.options.nodeWeight) or 25
  local extras = getExtras(id)
  local groups, own, total = {}, {}, 0
  local kinds = {}
  for kind, _ in pairs(swapKinds) do kinds[#kinds + 1] = kind end
  -- what each group is made of (sub): its parts by origin, the mod's virtual frame / mount, the
  -- donor's frame points a swap brought along, and the mass the stability check added
  local subNode -- (set per node below)
  local function add(key, label, m, order)
    local g = groups[key]
    if not g then
      g = {key = key, label = label, kg = 0, order = order, sub = {}}
      groups[key] = g
    end
    g.kg = g.kg + m
    local n = subNode
    local stab = math.min(m, math.max(0, tonumber(n.upaStab) or 0))
    local nm, po = tostring(n.name or ''), tostring(n.partOrigin or '')
    local s = (nm:find('upa?vf%d+$') and 'Virtualus remas / tvirtinimas')
      or (S.weightImports[nm] and 'Donoro remo taskai')
      or (po:find('^upa_swap_') and S.weightSwapPart[po:sub(10)]) or po
    if s == '' then s = '?' end
    g.sub[s] = (g.sub[s] or 0) + m - stab
    if stab > 0 then g.sub['Prideta stabilumui'] = (g.sub['Prideta stabilumui'] or 0) + stab end
  end
  -- the swaps' imported donor frame points (their names in the car) and their donor parts
  S.weightImports, S.weightSwapPart = {}, {}
  for kind, _ in pairs(swapKinds) do
    local sw = getPartSwap(id, kind)
    if sw then
      S.weightSwapPart[kind] = tostring(sw.part)
      for _, n in ipairs(type(sw.importNodes) == 'table' and sw.importNodes or {}) do
        if type(n) == 'table' and type(n[1]) == 'string' and not n[1]:find('^upvf') then
          S.weightImports[partSwapPrefix(kind) .. n[1]] = true
          S.weightImports[partSwapPrefix(kind) .. 'upav_' .. n[1]] = true
        end
      end
    end
  end
  for _, n in pairs(vd.nodes) do
    if type(n) == 'table' then
      subNode = n
      local m = tonumber(n.nodeWeight) or defaultMass
      total = total + m
      local name, po = tostring(n.name or ''), tostring(n.partOrigin or '')
      local i = tonumber(name:match('^upa(%d+)_'))
      local swapKind = po:match('^upa_swap_(.+)$')
      if not swapKind then
        for _, kind in ipairs(kinds) do
          if name:sub(1, #kind + 4) == 'ups' .. kind .. '_' then swapKind = kind end
        end
      end
      if i then
        local ex = extras[i]
        add('extra' .. i, L(string.format('Prideta detale %d: %s', i, type(ex) == 'table' and tostring(ex.part) or '?')), m, 3)
      elseif swapKind and swapKinds[swapKind] then
        add('swap' .. swapKind, L(swapKinds[swapKind].label) .. ' (swap)', m, 2)
      elseif name:find('^upse_') or po == swapAlias then
        add('engine', 'Variklio swap', m, 2)
      elseif po == gearboxAlias then
        add('gearbox', 'Pavaru dezes swap', m, 2)
      elseif name:find('^upa') or name:find('^ups') then
        add('helper', 'Modo pagalbiniai taskai', m, 4)
      else
        add('own', 'Tavo masinos detales', m, 1)
        own[po] = (own[po] or 0) + m
      end
    end
  end
  local list = {}
  local logParts = {}
  for _, g in pairs(groups) do
    list[#list + 1] = g
    local subs = {}
    for s, kg in pairs(g.sub) do subs[#subs + 1] = {part = s, kg = kg} end
    table.sort(subs, function(a, b) return a.kg > b.kg end)
    g.subs = subs
    local bits = {}
    for k = 1, math.min(12, #subs) do bits[#bits + 1] = string.format('%s %.0f', subs[k].part, subs[k].kg) end
    logParts[#logParts + 1] = string.format('%s %.0f kg [%s]', g.key, g.kg, table.concat(bits, ', '))
  end
  log('I', logTag, 'weight: ' .. table.concat(logParts, ' | '))
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.kg > b.kg
  end)
  local ownList = {}
  for po, kg in pairs(own) do ownList[#ownList + 1] = {part = po, kg = kg} end
  table.sort(ownList, function(a, b) return a.kg > b.kg end)
  local floors, fixed, now = S.massFloors(vd.nodes, vd.beams, defaultMass, vd)
  local plan = S.massPlan(floors, fixed, now, 0)
  local info = type(vd.upaWeightInfo) == 'table' and vd.upaWeightInfo or nil
  local res = {total = total, groups = list, own = ownList, stab = tonumber(vd.upaStabMass) or 0,
    natural = info and tonumber(info.natural) or total, min = plan.min, target = info and tonumber(info.target) or nil}
  S.weightCache = {vd = vd, res = res}
  return res
end

-- tab 11, weight: the total in kg and lbs, what brings it, and how much lighter the added / swapped
-- parts and the car's own parts are (S.lightenAdded / S.lightenOwn)
S.drawWeightSection = function(player)
  local id = player:getID()
  local okW, w = pcall(S.weightInfo, player)
  if not okW or type(w) ~= 'table' then
    imText('Nepavyko nuskaityti svorio.')
    return
  end
  local lbs = 2.20462
  imText(string.format('Viso: %.0f kg (%.0f lbs) - be kuro ir krovinio', w.total, w.total * lbs))
  if w.target and w.natural > w.total + 1 then
    imText(string.format('Sumazinta: tikras svoris %.0f kg (%.0f lbs)', w.natural, w.natural * lbs))
  end
  for _, g in ipairs(w.groups) do
    local text = string.format('%s: %.0f kg (%.0f lbs, %.0f%%)', g.label, g.kg, g.kg * lbs, 100 * g.kg / math.max(1, w.total))
    if type(g.subs) == 'table' and #g.subs > 0 then
      -- what it is made of, the heaviest first: its parts (a hidden own body stays as a frame and
      -- weighs too), the mod's frame / mount, donor frame points, the mass the stability check added
      if im.TreeNode1(text .. '##weight' .. g.key) then
        for k = 1, math.min(15, #g.subs) do
          local o = g.subs[k]
          ui_imgui.Text(S.esc(string.format('%s: %.0f kg', L(o.part), o.kg)))
        end
        im.TreePop()
      end
    else
      ui_imgui.BulletText(S.esc(L(text)))
    end
  end
  if w.stab >= 1 then
    imText(string.format('Is to stabilumui pridetu mases: %.0f kg (sunkesni taskai, kad fizika nesprogtu)', w.stab))
  end
  -- how much lighter the added / swapped parts and the car's own parts are (S.lightenAdded /
  -- S.lightenOwn: points and the beams on them together, as stable as before); APPLY reloads
  local pa = getPA(id)
  if S.weightFor ~= id or not S.addedCutPtr then
    S.weightFor = id
    local _, a = S.massFactorOf(pa.addedMassCut, S.addedMassCutDefault, 60)
    local _, o = S.massFactorOf(pa.ownMassCut, 0, 50)
    S.addedCutPtr, S.ownCutPtr = im.FloatPtr(a), im.FloatPtr(o)
  end
  ui_imgui.Separator()
  sliderRow('Pridetos ir pakeistos detales lengvesnes (proc.)', S.addedCutPtr, 5, 0, 60, '%.0f %%')
  if im.IsItemHovered() then
    im.SetTooltip('Pridetos detales, pakeistos pakabos / subframe ir pavaru deze: ju taskai lengvesni, o sijos ant ju (svirtys, spyruokles, amortizatoriai) tiek pat minkstesnes - juda taip pat ir lieka stabilios. 0 - donoro svoris.')
  end
  sliderRow('Tavo masinos detales lengvesnes (proc.)', S.ownCutPtr, 5, 0, 50, '%.0f %%')
  if im.IsItemHovered() then
    im.SetTooltip('Tavo masinos paciu detaliu (kebulo, variklio, salono...) taskai lengvesni, o sijos tarp ju tiek pat minkstesnes. Pakaba (stebules, svirtys, spyruokles, amortizatoriai, stabdziai) lieka kaip buvo - lengvesne masina sedi truputi auksciau ir kieciau, kaip tikra masina isemus is jos svori. Greiciau isibegeja ir sustoja.')
  end
  S.addedCutPtr[0] = math.max(0, math.min(60, S.addedCutPtr[0]))
  S.ownCutPtr[0] = math.max(0, math.min(50, S.ownCutPtr[0]))
  if S.primaryButton('PRITAIKYTI##weight', im.ImVec2(S.px(200), 0)) then
    local a, o = math.floor(S.addedCutPtr[0] + 0.5), math.floor(S.ownCutPtr[0] + 0.5)
    if respawnWithConfig(player, function(cfg)
      cfg.partAttacher.addedMassCut = a
      cfg.partAttacher.ownMassCut = o > 0 and o or nil
      cfg.partAttacher.targetMass = nil
    end) then
      msg(string.format('Svoris: pridetos detales -%d proc., tavo masina -%d proc.', a, o), 5)
    end
  end
  im.SameLine()
  if im.Button('Grazinti tikra svori##weightreset') then
    S.addedCutPtr[0], S.ownCutPtr[0] = 0, 0
    respawnWithConfig(player, function(cfg)
      cfg.partAttacher.addedMassCut = 0
      cfg.partAttacher.ownMassCut = nil
      cfg.partAttacher.targetMass = nil
    end)
  end
end

-- the car's exhausts as loaded (S.applyExhaustOff): every start node with the outlets its pipes
-- reach (the ends of the exhaust beams from it), and the ones switched off (their start mark is
-- gone, their pipes kept). {cid, name, part, on, outlets = {cid...}}, by part and name
S.exhaustList = function(player)
  local id = player:getID()
  local vd = getVData(id)
  if not (vd and type(vd.nodes) == 'table') then return {} end
  local off = {}
  for _, e in ipairs(type(getPA(id).exhaustOff) == 'table' and getPA(id).exhaustOff or {}) do
    if type(e) == 'table' and type(e.n) == 'string' then off[e.n] = true end
  end
  local adj = {}
  for _, b in pairs(type(vd.beams) == 'table' and vd.beams or {}) do
    if type(b) == 'table' and S.isExhaustFlag(b.isExhaust) and type(b.id1) == 'number' and type(b.id2) == 'number' then
      adj[b.id1] = adj[b.id1] or {}
      adj[b.id2] = adj[b.id2] or {}
      table.insert(adj[b.id1], b.id2)
      table.insert(adj[b.id2], b.id1)
    end
  end
  local list = {}
  for cid, n in pairs(vd.nodes) do
    if type(n) == 'table' and type(n.name) == 'string' and (S.isExhaustFlag(n.isExhaust) or off[n.name]) then
      -- its pipes, from the start: the ends (one beam, not the start itself) are where it lets out
      local seen, stack, outlets = {[cid] = true}, {cid}, {}
      while #stack > 0 do
        local c = table.remove(stack)
        if c ~= cid and #(adj[c] or {}) == 1 then outlets[#outlets + 1] = c end
        for _, o in ipairs(adj[c] or {}) do
          if not seen[o] then
            seen[o] = true
            stack[#stack + 1] = o
          end
        end
      end
      list[#list + 1] = {cid = cid, name = n.name, part = tostring(n.partOrigin or ''), on = not off[n.name], outlets = outlets}
    end
  end
  table.sort(list, function(a, b)
    if a.part ~= b.part then return a.part < b.part end
    return a.name < b.name
  end)
  return list
end

-- an exhaust's row name: its part as the Parts menu names it, an added part's by its number
S.exPartDesc = {}
S.exhaustPartLabel = function(player, e)
  local i = tonumber(e.name:match('^upa(%d+)_'))
  if i then
    local ex = getExtras(player:getID())[i]
    if type(ex) == 'table' then return L(string.format('Prideta detale %d: %s', i, tostring(ex.part))) end
  end
  local model = tostring(player.jbeam)
  if not S.exPartDesc[model] then
    local names = {}
    pcall(function() names = jbeamIO.getAvailableParts(jbeamIO.startLoading(modelDirs(model))) or {} end)
    S.exPartDesc[model] = names
  end
  local d = S.exPartDesc[model][e.part]
  d = type(d) == 'table' and type(d.description) == 'string' and d.description ~= '' and d.description or nil
  return d and (d .. '  (' .. e.part .. ')') or e.part
end

-- section 4, exhausts: each exhaust (from its start: the engine's ports, an added exhaust's inlet)
-- on or off, its outlets shown on the car (green on, red off, the one under the mouse bigger)
S.drawExhaustSection = function(player)
  local id = player:getID()
  ui_imgui.SeparatorText(L('Ismetimas (dumai ir garsas)'))
  local okL, list = pcall(S.exhaustList, player)
  if not okL or type(list) ~= 'table' or #list == 0 then
    imText('Si masina neturi ismetimo.')
    return
  end
  imText('Kiekvienas ismetimas prasideda prie variklio (ar pridetos detales) ir leidzia dumus pro savo galus. Isjunk nereikalinga - pvz. variklio, kai uzdejai kitus duslintuvus.')
  S.exShowPtr = S.exShowPtr or im.BoolPtr(true)
  if S.exFor ~= id or not S.exOn then S.exFor, S.exOn = id, {} end
  local changed, anyOn, hover = false, false, nil
  for _, e in ipairs(list) do
    if S.exOn[e.name] == nil then S.exOn[e.name] = e.on end
  end
  -- the car's own exhaust (every start that is not an added part's: its engine's ports) in one tick;
  -- the added mufflers keep theirs
  local own, ownOn = {}, false
  for _, e in ipairs(list) do
    if not e.name:find('^upa%d+_') then
      own[#own + 1] = e
      if S.exOn[e.name] then ownOn = true end
    end
  end
  if #own > 0 then
    local ptr = im.BoolPtr(ownOn)
    if im.Checkbox('Originalaus variklio dumai##exhown', ptr) then
      for _, e in ipairs(own) do S.exOn[e.name] = ptr[0] end
    end
    if im.IsItemHovered() then
      im.SetTooltip('Nuimk varnele - masinos savo variklio ismetimas nebeleis dumu ir garso (pridetu duslintuvu lieka). Tada PRITAIKYTI.')
      hover = 'own'
    end
  end
  -- every exhaust on its own
  if im.TreeNode1('Visi ismetimai (detaliai)##exhlist') then
    for k, e in ipairs(list) do
      local ptr = im.BoolPtr(S.exOn[e.name])
      -- part and point names as the car has them: not run through the window's translation
      local label = S.exhaustPartLabel(player, e) .. ' - ' .. e.name .. '   ' .. L(string.format('(galu: %d)', #e.outlets))
      if ui_imgui.Checkbox(label .. '##exh' .. k, ptr) then S.exOn[e.name] = ptr[0] end
      if im.IsItemHovered() then hover = e.name end
    end
    im.TreePop()
  end
  for _, e in ipairs(list) do
    if S.exOn[e.name] ~= e.on then changed = true end
    if S.exOn[e.name] then anyOn = true end
  end
  im.Checkbox('Rodyti angas ant masinos##exhshow', S.exShowPtr)
  if not anyOn then imText('Visi isjungti: dumu nebus, ismetimo garsas eis is variklio.') end
  if changed then
    if S.primaryButton('PRITAIKYTI##exhaust', im.ImVec2(S.px(200), 0)) then
      local offList = {}
      for _, e in ipairs(list) do
        if not S.exOn[e.name] then offList[#offList + 1] = {n = e.name, p = e.part} end
      end
      if respawnWithConfig(player, function(cfg) cfg.partAttacher.exhaustOff = #offList > 0 and offList or nil end) then
        msg('Ismetimas pritaikytas.', 5)
        S.exOn = nil
      end
    end
    im.SameLine()
    imText('Pakeista - spausk PRITAIKYTI (masina persikraus).')
  end
  if S.exShowPtr[0] and S.exOn then
    local vehPos = player:getPosition()
    for _, e in ipairs(list) do
      local col = S.exOn[e.name] and ColorF(0.2, 1, 0.3, 0.8) or ColorF(1, 0.2, 0.2, 0.8)
      local big = hover == e.name or (hover == 'own' and not e.name:find('^upa%d+_'))
      local r = big and 0.12 or 0.06
      for _, cid in ipairs(e.outlets) do
        local okP, p = pcall(function() return player:getNodePosition(cid) + vehPos end)
        if okP and p then debugDrawer:drawSphere(p, r, col) end
      end
    end
  end
end

-- tab "Salonas": the car's steering wheel, shifter and seats (found in its parts tree by their slot
-- names), each swappable for any part of that kind of the model picked in section 1; a swapped one
-- can be nudged (X / Y / Z) or put back
-- the picked car part (S.interiorPick) wears the donor part n of the car model from now on: moved
-- from the donor part's place to the car part's own (when both are found), the car reloads
S.interiorSwapTo = function(player, model, n)
  local carPart, kind = S.interiorPick, S.interiorPickKind
  if not (carPart and kind and model and n) then return end
  local okM, mv, found, pivot = pcall(S.interiorAutoMove, player, carPart, model, n, kind)
  if not okM then mv, found, pivot = {0, 0, 0}, false, nil end
  S.intAdj[carPart], S.intRot[carPart] = nil, nil
  if respawnWithConfig(player, function(cfg)
    local list = type(cfg.partAttacher.interiorSwaps) == 'table' and cfg.partAttacher.interiorSwaps or {}
    for j = #list, 1, -1 do if list[j].carPart == carPart then table.remove(list, j) end end
    list[#list + 1] = {kind = kind, carPart = carPart, model = model, part = n, move = mv, pivot = pivot}
    cfg.partAttacher.interiorSwaps = list
  end) then
    msg(found and string.format('%s pakeista i %s (%s). Jei reikia, pataisyk vieta X / Y / Z.', carPart, n, model)
      or string.format('%s pakeista i %s (%s), bet vieta nerasta - pastumk ja X / Y / Z.', carPart, n, model), 8)
  end
end

S.drawInteriorSection = function(player)
  if not player then imText('Isek i masina.') return end
  local id = player:getID()
  local d = core_vehicle_manager.getVehicleData(id)
  local swaps = type(getPA(id).interiorSwaps) == 'table' and getPA(id).interiorSwaps or {}
  local slots = {}
  local function walk(node, depth)
    if type(node) ~= 'table' or depth > 14 then return end
    for slotName, child in pairs(node.children or {}) do
      local chosen = type(child) == 'table' and child.chosenPartName
      if type(chosen) == 'string' and chosen ~= '' and not chosen:find('^upa') then
        local kind = S.interiorKind(slotName)
        if kind then slots[#slots + 1] = {slot = slotName, part = chosen, kind = kind} end
      end
      walk(child, depth + 1)
    end
  end
  walk(d and d.config and d.config.partsTree, 0)
  table.sort(slots, function(a, b) return a.kind .. a.slot < b.kind .. b.slot end)
  imText('1. Pasirink savo masinos vaira, pavaru rankena ar sedyne. 2. Pasirink donoro detale is bet kurios masinos (filtre gali rasyti masinos ar detales varda).')
  if #slots == 0 then imText('Nerasta vairo, pavaru rankenos ar sedyniu.') end
  S.intAdj, S.intRot = S.intAdj or {}, S.intRot or {}
  for i, s in ipairs(slots) do
    local spec
    for _, sp in ipairs(swaps) do if sp.carPart == s.part then spec = sp end end
    local label = string.format('%s: %s', L(S.interiorKinds[s.kind]), s.part)
    if spec then label = label .. string.format('  ->  %s (%s)', tostring(spec.part), tostring(spec.model)) end
    if im.Selectable1(label .. '##int' .. i, S.interiorPick == s.part) then S.interiorPick, S.interiorPickKind = s.part, s.kind end
    if spec and S.interiorPick == s.part then
      -- the swapped one: nudge it, or put the car's own back
      local adj = S.intAdj[s.part]
      if not adj then
        local a = type(spec.adjust) == 'table' and spec.adjust or {}
        adj = {im.FloatPtr(tonumber(a[1]) or 0), im.FloatPtr(tonumber(a[2]) or 0), im.FloatPtr(tonumber(a[3]) or 0)}
        S.intAdj[s.part] = adj
      end
      sliderRow('Pataisyti X (sonas)', adj[1], 0.01, -1, 1, '%.3f m')
      sliderRow('Pataisyti Y (pirmyn/atgal)', adj[2], 0.01, -1, 1, '%.3f m')
      sliderRow('Pataisyti Z (aukstis)', adj[3], 0.01, -1, 1, '%.3f m')
      -- its turn about its spot (a steering wheel is already put on the car's column by itself)
      local rot = S.intRot[s.part]
      if not rot then
        local r = type(spec.rot) == 'table' and spec.rot or {}
        rot = {im.FloatPtr(tonumber(r[1]) or 0), im.FloatPtr(tonumber(r[2]) or 0), im.FloatPtr(tonumber(r[3]) or 0)}
        S.intRot[s.part] = rot
      end
      if s.kind == 'steer' then imText('Donoro vairas pats pasukamas pagal tavo vairo kolonele. Jei reikia, pasuk ji X / Y / Z.') end
      sliderRow('Pasvirimas (X)', rot[1], 1, -180, 180, '%.1f deg')
      sliderRow('Pokrypis (Y)', rot[2], 1, -180, 180, '%.1f deg')
      sliderRow('Pasukimas (Z)', rot[3], 1, -180, 180, '%.1f deg')
      if im.Button('Pritaikyti vieta##intapply' .. i) then
        local carPart = s.part
        local pivot = spec.pivot
        if type(pivot) ~= 'table' then
          local okC, c = pcall(S.interiorCenter, player.jbeam, carPart, s.kind)
          pivot = okC and c and {c.x, c.y, c.z} or nil
        end
        respawnWithConfig(player, function(cfg)
          for _, sp in ipairs(type(cfg.partAttacher.interiorSwaps) == 'table' and cfg.partAttacher.interiorSwaps or {}) do
            if sp.carPart == carPart then
              sp.adjust = {adj[1][0], adj[2][0], adj[3][0]}
              sp.rot = {rot[1][0], rot[2][0], rot[3][0]}
              sp.pivot = sp.pivot or pivot
            end
          end
        end)
      end
      im.SameLine()
      if im.Button('Grazinti savo##intback' .. i) then
        local carPart = s.part
        S.intAdj[carPart], S.intRot[carPart] = nil, nil
        respawnWithConfig(player, function(cfg)
          local list = type(cfg.partAttacher.interiorSwaps) == 'table' and cfg.partAttacher.interiorSwaps or {}
          for k = #list, 1, -1 do if list[k].carPart == carPart then table.remove(list, k) end end
          cfg.partAttacher.interiorSwaps = #list > 0 and list or nil
        end)
      end
    end
  end
  -- the donor part of the picked kind, from any car (the search list in all cars, S.idx: read
  -- a few ms a frame the first time); the filter keeps the rows with every word of it in the
  -- part's or its car's name
  if S.interiorPick then
    ui_imgui.Separator()
    imText(string.format('Donoro detale is visu masinu - %s:', L(S.interiorKinds[S.interiorPickKind] or '')))
    S.idxStart()
    if not S.idx.done then
      imText(string.format('Renkamos visu masinu detales... %d%%', S.idxProgress()))
      return
    end
    S.intFilterPtr = S.intFilterPtr or im.ArrayChar(64)
    im.InputText('Filtras##intfilter', S.intFilterPtr, 64)
    local words = {}
    for w in ffi.string(S.intFilterPtr):lower():gmatch('%S+') do words[#words + 1] = w end
    local okD, all = pcall(S.interiorDonorsAll, S.interiorPickKind)
    if not okD or type(all) ~= 'table' then all = {} end
    local shown, total = 0, 0
    if im.BeginChild1('##intdonors', im.ImVec2(0, S.px(220)), true) then
      for k, e in ipairs(all) do
        local hit = true
        for _, w in ipairs(words) do
          if not e.p.lower:find(w, 1, true) then hit = false break end
        end
        if hit then
          total = total + 1
          if shown < maxListedParts then
            shown = shown + 1
            -- names as the cars have them: not run through the window's translation
            local car = e.p.model == 'common' and L('bendra detale') or e.car
            if ui_imgui.Selectable1(car .. ':  ' .. e.p.label .. '##intd' .. k, false) then
              -- a common part comes with the player's own car (any car has it)
              S.interiorSwapTo(player, e.p.model == 'common' and player.jbeam or e.p.model, e.p.name)
            end
          end
        end
      end
      if total == 0 then imText('Nieko nerasta.') end
      if total > shown then imText(string.format('... ir dar %d', total - shown)) end
    end
    im.EndChild()
  end
end

-- the EV swap (S.applyEvSwap): its power and battery, on or off
S.drawEvSection = function(player)
  local id = player:getID()
  local current = getPA(id).evSwap
  if not S.evKwPtr then S.evKwPtr, S.evKwhPtr = im.FloatPtr(150), im.FloatPtr(75) end
  if S.evLoadedFor ~= id then
    S.evLoadedFor = id
    if type(current) == 'table' then
      S.evKwPtr[0], S.evKwhPtr[0] = tonumber(current.kw) or 150, tonumber(current.kwh) or 75
    end
  end
  ui_imgui.SeparatorText(L('EV swap (elektros variklis)'))
  imText('Vidaus degimo variklis tampa elektros varikliu, sankaba / pavaru deze lieka. Kuro bakai - baterija.')
  sliderRow('Galia (kW)', S.evKwPtr, 10, 10, 1500, '%.0f kW')
  sliderRow('Baterija (kWh)', S.evKwhPtr, 5, 5, 250, '%.0f kWh')
  if S.primaryButton('PADARYTI ELEKTRINE##ev', im.ImVec2(S.px(240), 0)) then
    local spec = {kw = math.floor(S.evKwPtr[0] + 0.5), kwh = math.floor(S.evKwhPtr[0] + 0.5)}
    if respawnWithConfig(player, function(cfg) cfg.partAttacher.evSwap = spec end) then
      msg(string.format('EV swap: %d kW, baterija %d kWh.', spec.kw, spec.kwh), 6)
    end
  end
  if type(current) == 'table' then
    im.SameLine()
    if im.Button('Grazinti vidaus degimo varikli##ev') then respawnWithConfig(player, function(cfg) cfg.partAttacher.evSwap = nil end) end
    local r = S.evResult[id]
    if r then
      imText(string.format('Busena: elektrine - %d kW, %.0f Nm, iki %d rpm, baterija %d kWh.', r.kw, r.torque, r.maxRPM, r.kwh))
    end
  end
end

local placeWindow = true -- put the window back on screen when it gets opened

-- section 6: safety electronics (ABS, TC, ESC, 2-step, line lock) for the current car
S.drawSafetySection = function(player)
  if not player then imText('Isek i masina.') return end
  local id = player:getID()
  local current = getPA(id).safety
  if not S.sf then
    S.sf = {abs = im.BoolPtr(true), tc = im.BoolPtr(true), esc = im.BoolPtr(false), twoStep = im.BoolPtr(false),
      rpm = im.FloatPtr(4000), lineLock = im.BoolPtr(false)}
  end
  -- the car's installed choice when switching cars
  if S.sfLoadedFor ~= id then
    S.sfLoadedFor = id
    if type(current) == 'table' then
      S.sf.abs[0], S.sf.tc[0], S.sf.esc[0] = current.abs == true, current.tc == true, current.esc == true
      S.sf.twoStep[0] = tonumber(current.twoStep) ~= nil
      S.sf.rpm[0] = tonumber(current.twoStep) or 4000
      S.sf.lineLock[0] = current.lineLock == true
    end
  end
  imText('Prideda elektronika bet kuriai masinai (ko masina jau turi pati - nekeiciama).')
  if type(current) == 'table' then
    local on = {}
    if current.abs then on[#on + 1] = 'ABS' end
    if current.tc then on[#on + 1] = 'TC' end
    if current.esc then on[#on + 1] = 'ESC' end
    if current.twoStep then on[#on + 1] = string.format('2-step %d', tonumber(current.twoStep) or 0) end
    if current.lineLock then on[#on + 1] = 'line lock' end
    imText(string.format('Busena: idiegta - %s', table.concat(on, ', ')))
  else
    imText('Busena: neidiegta')
  end
  im.Checkbox('ABS (stabdziai neuzsiblokuoja)', S.sf.abs)
  im.Checkbox('Traction control (TC) - ratai nebuksuoja', S.sf.tc)
  im.Checkbox('Stabilumo kontrole (ESC) - neslysta / nesisuka', S.sf.esc)
  if im.IsItemHovered() then im.SetTooltip('Bendri nustatymai, ne pagal sia masina: ant labai neiprastu masinu gali veikti netiksliai.') end
  im.Checkbox('2-step (launch control)', S.sf.twoStep)
  if S.sf.twoStep[0] then
    im.SameLine()
    im.PushItemWidth(S.px(160))
    im.SliderFloat('##twostep', S.sf.rpm, 1500, 9000, '%.0f rpm')
    im.PopItemWidth()
  end
  im.Checkbox('Line lock (laiko priekinius stabdzius - burnout)', S.sf.lineLock)
  if S.primaryButton('IDIEGTI / ATNAUJINTI##safety', im.ImVec2(S.px(220), 0)) then
    local spec = {abs = S.sf.abs[0] or nil, tc = S.sf.tc[0] or nil, esc = S.sf.esc[0] or nil,
      twoStep = S.sf.twoStep[0] and math.floor(S.sf.rpm[0] / 100 + 0.5) * 100 or nil, lineLock = S.sf.lineLock[0] or nil}
    if next(spec) == nil then
      msg('Nieko nepasirinkta.')
    elseif respawnWithConfig(player, function(cfg) cfg.partAttacher.safety = spec end) then
      msg('Saugos elektronika idiegta. Rezimai - radialiniame meniu (Vehicle features) arba Options > Controls.', 8)
    end
  end
  if type(current) == 'table' then
    im.SameLine()
    if im.Button('Pasalinti##safety') then respawnWithConfig(player, function(cfg) cfg.partAttacher.safety = nil end) end
  end
  imText('Vaziuojant: TC / ESC rezimai (ESC + TC / TC / Off) - klavisas "Toggle ESC mode" arba radialinis meniu.')
  imText('2-step: stovint laikyk stabdi + pilna gaza, atleisk stabdi - startas. Ijungiama meniu / "Toggle Two-Step".')
  imText('Line lock: laikyk stabdi, ijunk "Toggle Line Lock" - priekiniai laikomi, galiniai buksuoja.')
end

--------------------------------------------------------------------------------
-- look: the game's own (Vue) menus - near black translucent panels, the BeamNG orange as the one
-- accent, rounded corners, roomy spacing; the sections as tabs
--------------------------------------------------------------------------------

S.accent = {1.0, 0.4, 0.0} -- BeamNG orange, #FF6600

-- colours / style values pushed around the window (built once: they never change)
S.themeStyle = function()
  if S.themeCache then return S.themeCache end
  local a = S.accent
  local function c(r, g, b, alpha) return im.ImVec4(r, g, b, alpha) end
  local function acc(alpha) return im.ImVec4(a[1], a[2], a[3], alpha) end
  S.themeCache = {
    colors = {
      {im.Col_WindowBg, c(0.08, 0.08, 0.09, 0.96)}, {im.Col_ChildBg, c(1, 1, 1, 0.03)},
      {im.Col_PopupBg, c(0.10, 0.10, 0.11, 0.98)}, {im.Col_Border, c(1, 1, 1, 0.08)},
      {im.Col_TitleBg, c(0.06, 0.06, 0.07, 1)}, {im.Col_TitleBgActive, c(0.11, 0.11, 0.12, 1)},
      {im.Col_TitleBgCollapsed, c(0.06, 0.06, 0.07, 0.9)},
      {im.Col_Text, c(0.95, 0.95, 0.95, 1)}, {im.Col_TextDisabled, c(0.55, 0.55, 0.58, 1)},
      {im.Col_FrameBg, c(1, 1, 1, 0.06)}, {im.Col_FrameBgHovered, c(1, 1, 1, 0.11)}, {im.Col_FrameBgActive, acc(0.25)},
      {im.Col_Button, c(1, 1, 1, 0.08)}, {im.Col_ButtonHovered, acc(0.45)}, {im.Col_ButtonActive, acc(0.7)},
      {im.Col_Header, acc(0.22)}, {im.Col_HeaderHovered, acc(0.38)}, {im.Col_HeaderActive, acc(0.55)},
      {im.Col_CheckMark, acc(1)}, {im.Col_SliderGrab, acc(0.9)}, {im.Col_SliderGrabActive, c(1, 0.55, 0.2, 1)},
      {im.Col_Separator, c(1, 1, 1, 0.12)}, {im.Col_TextSelectedBg, acc(0.35)},
      {im.Col_Tab, c(1, 1, 1, 0.05)}, {im.Col_TabHovered, acc(0.5)}, {im.Col_TabActive, acc(0.85)},
      {im.Col_TabUnfocused, c(1, 1, 1, 0.04)}, {im.Col_TabUnfocusedActive, acc(0.55)},
      {im.Col_ScrollbarBg, c(0, 0, 0, 0.15)}, {im.Col_ScrollbarGrab, c(1, 1, 1, 0.18)},
      {im.Col_ScrollbarGrabHovered, c(1, 1, 1, 0.28)}, {im.Col_ScrollbarGrabActive, acc(0.8)},
      {im.Col_ResizeGrip, acc(0.25)}, {im.Col_ResizeGripHovered, acc(0.6)}, {im.Col_ResizeGripActive, acc(0.9)},
    },
    vars = {
      {im.StyleVar_WindowRounding, 8}, {im.StyleVar_ChildRounding, 6}, {im.StyleVar_FrameRounding, 4},
      {im.StyleVar_PopupRounding, 6}, {im.StyleVar_GrabRounding, 4}, {im.StyleVar_TabRounding, 4},
      {im.StyleVar_ScrollbarRounding, 6}, {im.StyleVar_WindowBorderSize, 1}, {im.StyleVar_FrameBorderSize, 0},
      {im.StyleVar_WindowPadding, im.ImVec2(S.px(12), S.px(10))}, {im.StyleVar_FramePadding, im.ImVec2(S.px(8), S.px(4))},
      {im.StyleVar_ItemSpacing, im.ImVec2(S.px(8), S.px(6))}, {im.StyleVar_ItemInnerSpacing, im.ImVec2(S.px(6), S.px(4))},
    },
  }
  return S.themeCache
end

S.pushTheme = function()
  local t = S.themeStyle()
  for _, e in ipairs(t.colors) do im.PushStyleColor2(e[1], e[2]) end
  for _, e in ipairs(t.vars) do
    if type(e[2]) == 'number' then im.PushStyleVar1(e[1], e[2]) else im.PushStyleVar2(e[1], e[2]) end
  end
  return #t.colors, #t.vars
end

-- the main action of a section, filled with the accent colour as in the game's own menus
S.primaryButton = function(label, size)
  local a = S.accent
  im.PushStyleColor2(im.Col_Button, im.ImVec4(a[1], a[2], a[3], 0.88))
  im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(1, 0.52, 0.16, 1))
  im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.85, 0.33, 0, 1))
  im.PushStyleColor2(im.Col_Text, im.ImVec4(1, 1, 1, 1))
  local pressed = im.Button(label, size)
  im.PopStyleColor(4)
  return pressed
end

-- section 7, car cutter (experimental): the car's own body in its jbeam space (all of it, also what
-- a cut made into mesh holders) and three kept nodes that place the cut plane in the world.
-- Built again for every spawn of the car (its vehicle data is a new table then).
S.cutInfo = function(veh)
  local id = veh:getID()
  local vd = getVData(id)
  if not (vd and vd.nodes) then return nil end
  local c = S.cutCache
  if c and c.id == id and c.vd == vd then return c end
  local n = veh:getNodeCount()
  local lo, hi = vec3(math.huge, math.huge, math.huge), vec3(-math.huge, -math.huge, -math.huge)
  local solid, count = {}, 0
  for cid = 0, n - 1 do
    local nd = vd.nodes[cid]
    local name = type(nd) == 'table' and nd.name
    local added = type(name) == 'string' and (name:find('^upa%d+_') or name:find('^ups%w+_'))
    if nd and not added and not isWheelNode(vd, cid) then
      count = count + 1
      local p = vec3(veh:getInitialNodePosition(cid))
      lo:set(math.min(lo.x, p.x), math.min(lo.y, p.y), math.min(lo.z, p.z))
      hi:set(math.max(hi.x, p.x), math.max(hi.y, p.y), math.max(hi.z, p.z))
      if not nd.upaCut then solid[#solid + 1] = cid end
    end
  end
  if count < 3 then return nil end
  local a, b, cc
  local ref = vd.refNodes and vd.refNodes[0]
  if ref then
    a, b, cc = ref.ref, ref.back, ref.up
    if not validAnchors(veh, a, b, cc, n) then cc = ref.left end
  end
  if not validAnchors(veh, a, b, cc, n) then a, b, cc = pickAnchors(veh, solid) end
  if not a then return nil end
  S.cutCache = {id = id, vd = vd, lo = lo, hi = hi, a = a, b = b, c = cc}
  return S.cutCache
end

-- the cut plane across the car (jbeam y), and an arrow towards the side that comes off
-- rot / pivot: a turned plane (S.cutRotation) turns about the pivot
S.drawCutPlane = function(veh, info, y, keepFront, rot, pivot)
  local okR, Rt, wA, iA = pcall(nodeFrameRot, veh, info.a, info.b, info.c)
  if not okR or not Rt then return end
  local function world(x, z)
    local p = vec3(x, y, z)
    if rot then p = pivot + rot.rotate(p - pivot) end
    return wA + Rt * (p - iA)
  end
  local x0, x1 = info.lo.x - 0.15, info.hi.x + 0.15
  local z0, z1 = info.lo.z - 0.05, info.hi.z + 0.15
  local p1, p2, p3, p4 = world(x0, z0), world(x1, z0), world(x1, z1), world(x0, z1)
  local fill = color(255, 102, 0, 70)
  debugDrawer:drawTriSolid(p1, p2, p3, fill)
  debugDrawer:drawTriSolid(p1, p3, p4, fill)
  debugDrawer:drawTriSolid(p3, p2, p1, fill)
  debugDrawer:drawTriSolid(p4, p3, p1, fill)
  local edge = ColorF(1, 0.4, 0, 1)
  debugDrawer:drawLine(p1, p2, edge)
  debugDrawer:drawLine(p2, p3, edge)
  debugDrawer:drawLine(p3, p4, edge)
  debugDrawer:drawLine(p4, p1, edge)
  local mid = (p1 + p3) * 0.5
  local n = vec3(0, keepFront and 1 or -1, 0)
  local dir = Rt * (rot and rot.rotate(n) or n)
  debugDrawer:drawLine(mid, mid + dir * 1.0, ColorF(1, 0.15, 0.1, 1))
  debugDrawer:drawTextAdvanced(mid + dir * 1.1, String(L('nupjaunama')), ColorF(1, 1, 1, 1), true, false, ColorI(160, 20, 10, 200))
end

-- a hole's shape drawn on the car: its outline (orange) and a see-through fill
S.drawCutHole = function(veh, info, s)
  local okR, Rt, wA, iA = pcall(nodeFrameRot, veh, info.a, info.b, info.c)
  if not okR or not Rt then return end
  local c = vec3(s.cx, s.cy, s.cz)
  -- a turned box or tube turns about its centre (a ball needs no turn)
  local rot = s.shape ~= 'sphere' and S.cutRotation(s.rx, s.ry, s.rz) or nil
  local function world(p)
    if rot then p = c + rot.rotate(p - c) end
    return wA + Rt * (p - iA)
  end
  local edge = ColorF(1, 0.4, 0, 1)
  local fill = color(255, 102, 0, 50)
  local function line(a, b) debugDrawer:drawLine(world(a), world(b), edge) end
  local function circle(center, u, v, r)
    local prev
    for i = 0, 32 do
      local a = i / 32 * 2 * math.pi
      local p = center + u * (math.cos(a) * r) + v * (math.sin(a) * r)
      if prev then line(prev, p) end
      prev = p
    end
  end
  local X, Y, Z = vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1)
  if s.shape == 'box' then
    local hx, hy, hz = s.sx / 2, s.sy / 2, s.sz / 2
    local function corner(i, j, k) return c + vec3(i * hx, j * hy, k * hz) end
    for _, a in ipairs({-1, 1}) do
      for _, b in ipairs({-1, 1}) do
        line(corner(-1, a, b), corner(1, a, b))
        line(corner(a, -1, b), corner(a, 1, b))
        line(corner(a, b, -1), corner(a, b, 1))
      end
    end
    -- the six faces, both sides
    local faces = {
      {corner(-1, -1, -1), corner(1, -1, -1), corner(1, 1, -1), corner(-1, 1, -1)},
      {corner(-1, -1, 1), corner(1, -1, 1), corner(1, 1, 1), corner(-1, 1, 1)},
      {corner(-1, -1, -1), corner(1, -1, -1), corner(1, -1, 1), corner(-1, -1, 1)},
      {corner(-1, 1, -1), corner(1, 1, -1), corner(1, 1, 1), corner(-1, 1, 1)},
      {corner(-1, -1, -1), corner(-1, 1, -1), corner(-1, 1, 1), corner(-1, -1, 1)},
      {corner(1, -1, -1), corner(1, 1, -1), corner(1, 1, 1), corner(1, -1, 1)},
    }
    for _, f in ipairs(faces) do
      local p1, p2, p3, p4 = world(f[1]), world(f[2]), world(f[3]), world(f[4])
      debugDrawer:drawTriSolid(p1, p2, p3, fill)
      debugDrawer:drawTriSolid(p1, p3, p4, fill)
      debugDrawer:drawTriSolid(p3, p2, p1, fill)
      debugDrawer:drawTriSolid(p4, p3, p1, fill)
    end
  elseif s.shape == 'sphere' then
    local r = s.d / 2
    circle(c, X, Y, r)
    circle(c, X, Z, r)
    circle(c, Y, Z, r)
    debugDrawer:drawSphere(world(c), r, ColorF(1, 0.4, 0, 0.2))
  else
    local r, h = s.d / 2, s.len / 2
    local a, u, v = X, Y, Z
    if s.axis == 'y' then a, u, v = Y, X, Z elseif s.axis == 'z' then a, u, v = Z, X, Y end
    local e1, e2 = c - a * h, c + a * h
    circle(e1, u, v, r)
    circle(e2, u, v, r)
    circle(c, u, v, r)
    for i = 0, 7 do
      local ang = i / 8 * 2 * math.pi
      local off = u * (math.cos(ang) * r) + v * (math.sin(ang) * r)
      line(e1 + off, e2 + off)
    end
  end
  debugDrawer:drawTextAdvanced(world(c), String(L('isplaunama')), ColorF(1, 1, 1, 1), true, false, ColorI(160, 20, 10, 200))
end

-- the cut's shapes: a plane cuts an end off, the others cut a hole
S.cutShapeList = {{'plane', 'Plokstuma (nupjauti gala)'}, {'box', 'Kvadratas'}, {'sphere', 'Apvalus'}, {'cyl', 'Vamzdis'}}
S.cutShapeName = {box = 'kvadratas', sphere = 'apvalus', cyl = 'vamzdis'}

S.drawCutSection = function(player)
  if not player then imText('Isek i masina.') return end
  local info = S.cutInfo(player)
  if not info then imText('Nepavyko nuskaityti masinos.') return end
  local id = player:getID()
  local cuts = S.cutList(getPA(id).cut)
  -- the sliders start from the last cut made
  local current = cuts[#cuts]
  local length = math.max(0.5, info.hi.y - info.lo.y)
  local width = math.max(0.5, info.hi.x - info.lo.x)
  local height = math.max(0.5, info.hi.z - info.lo.z)
  local midX = (info.lo.x + info.hi.x) / 2
  S.cutPosPtr = S.cutPosPtr or im.FloatPtr(0)
  S.cutShowPtr = S.cutShowPtr or im.BoolPtr(true)
  if not S.cutHeightPtr then
    S.cutHeightPtr, S.cutSidePtr = im.FloatPtr(0), im.FloatPtr(0)
    S.cutSxPtr, S.cutSyPtr, S.cutSzPtr = im.FloatPtr(0.6), im.FloatPtr(0.6), im.FloatPtr(0.6)
    S.cutDPtr, S.cutLenPtr = im.FloatPtr(0.5), im.FloatPtr(3)
    S.cutAxis, S.cutShape = 'x', 'plane'
  end
  if not S.cutRzPtr then S.cutRxPtr, S.cutRyPtr, S.cutRzPtr = im.FloatPtr(0), im.FloatPtr(0), im.FloatPtr(0) end
  -- the car's own cut when switching cars, else the middle
  if S.cutLoadedFor ~= id then
    S.cutLoadedFor = id
    S.cutPosPtr[0], S.cutHeightPtr[0], S.cutSidePtr[0] = length * 0.5, height * 0.5, 0
    S.cutLenPtr[0] = width + 0.4
    S.cutKeepFront = true
    S.cutRxPtr[0] = type(current) == 'table' and tonumber(current.rx) or 0
    S.cutRyPtr[0] = type(current) == 'table' and tonumber(current.ry) or 0
    S.cutRzPtr[0] = type(current) == 'table' and tonumber(current.rz) or 0
    if type(current) == 'table' and S.cutShapes[current.shape] then
      S.cutShape = current.shape
      S.cutPosPtr[0] = (tonumber(current.cy) or info.lo.y) - info.lo.y
      S.cutHeightPtr[0] = (tonumber(current.cz) or info.lo.z) - info.lo.z
      S.cutSidePtr[0] = (tonumber(current.cx) or midX) - midX
      S.cutSxPtr[0] = tonumber(current.sx) or S.cutSxPtr[0]
      S.cutSyPtr[0] = tonumber(current.sy) or S.cutSyPtr[0]
      S.cutSzPtr[0] = tonumber(current.sz) or S.cutSzPtr[0]
      S.cutDPtr[0] = tonumber(current.d) or S.cutDPtr[0]
      S.cutLenPtr[0] = tonumber(current.len) or S.cutLenPtr[0]
      S.cutAxis = current.axis or 'x'
    elseif type(current) == 'table' and tonumber(current.y) then
      S.cutShape = 'plane'
      S.cutPosPtr[0] = tonumber(current.y) - info.lo.y
      S.cutKeepFront = current.keep ~= 'rear'
    end
    -- the parts the last cut took (none: the whole car)
    S.cutByParts, S.cutPicked = S.cutHasParts(current), {}
    for _, p in ipairs(S.cutByParts and current.parts or {}) do S.cutPicked[p] = true end
  end
  S.cutPicked = S.cutPicked or {}

  im.TextColored(im.ImVec4(1, 0.75, 0.2, 1), L('EKSPERIMENTINE funkcija: gali glitchinti, issisaugok masina pries pjaudamas.'))
  imText('Nupjauk savo masinos gala plokstuma arba isplauk joje skyle: kvadrata, apvalia ar vamzdi.')
  imText('Per pjuvi einantys modeliai perpjaunami tikrai (pirmas pjuvis uztrunka sekunde). Pridetos detales ir pakeistos pakabos lieka.')
  -- what the cut takes: the whole car, or only the parts ticked in the list (the rest stays whole,
  -- even beyond the cut)
  imText('Ka pjauti:')
  im.SameLine()
  local wholeButton = S.cutByParts and im.Button or S.primaryButton
  if wholeButton('Visa masina##cutwhole', im.ImVec2(0, 0)) then S.cutByParts = false end
  im.SameLine()
  local partsButton = S.cutByParts and S.primaryButton or im.Button
  if partsButton('Tik pasirinktas detales##cutbyparts', im.ImVec2(0, 0)) then S.cutByParts = true end
  if im.IsItemHovered() then im.SetTooltip('Pjuvis paima tik pazymetas detales (pvz. tik buferi ar tik dureles) - visa kita lieka sveika, net jei yra uz pjuvio.') end
  local picked = {}
  if S.cutByParts then
    S.cutPartFilterPtr = S.cutPartFilterPtr or im.ArrayChar(64)
    im.InputText('Filtras##cutpartfilter', S.cutPartFilterPtr, 64)
    local words = {}
    for w in ffi.string(S.cutPartFilterPtr):lower():gmatch('%S+') do words[#words + 1] = w end
    local okP, parts = pcall(S.cutCarParts, player)
    if not okP or type(parts) ~= 'table' then parts = {} end
    if im.BeginChild1('##cutparts', im.ImVec2(0, S.px(160)), true) then
      for k, p in ipairs(parts) do
        local hit = true
        for _, w in ipairs(words) do
          if not p.lower:find(w, 1, true) then hit = false break end
        end
        if hit then
          -- part names as the car has them: not run through the window's translation
          local ptr = im.BoolPtr(S.cutPicked[p.name] == true)
          if ui_imgui.Checkbox(p.label .. '##cutpart' .. k, ptr) then S.cutPicked[p.name] = ptr[0] or nil end
        end
      end
    end
    im.EndChild()
    for _, p in ipairs(parts) do
      if S.cutPicked[p.name] then picked[#picked + 1] = p.name end
    end
    table.sort(picked)
    imText(string.format('Pazymeta detaliu: %d', #picked))
    im.SameLine()
    if im.SmallButton('Nuimti visas##cutpartnone') then S.cutPicked = {} end
  end
  for i, sh in ipairs(S.cutShapeList) do
    if i > 1 then im.SameLine() end
    local button = S.cutShape == sh[1] and S.primaryButton or im.Button
    if button(sh[2] .. '##cutshape' .. sh[1], im.ImVec2(0, 0)) then S.cutShape = sh[1] end
  end

  local spec
  if S.cutShape == 'plane' then
    imText('Nupjauk dali savo masinos: kas uz plokstumos, nuimama (ratai, sijos, detales).')
    sliderRow('Pjovimo vieta nuo priekio (m)', S.cutPosPtr, 0.05, 0, length, '%.2f')
    S.cutPosPtr[0] = math.max(0, math.min(length, S.cutPosPtr[0]))
    imText(string.format('Masinos ilgis: %.2f m', length))
    local frontButton = S.cutKeepFront and S.primaryButton or im.Button
    if frontButton('Palikti PRIEKI##cutfront', im.ImVec2(0, 0)) then S.cutKeepFront = true end
    im.SameLine()
    local rearButton = S.cutKeepFront and im.Button or S.primaryButton
    if rearButton('Palikti GALA##cutrear', im.ImVec2(0, 0)) then S.cutKeepFront = false end
    -- a plane turned about the car's middle at the cut: an angled cut (turning it about its own
    -- normal changes nothing, so two turns)
    sliderRow('Pasukimas aplink vertikale (deg)', S.cutRzPtr, 5, -80, 80, '%.0f')
    sliderRow('Polinkis pirmyn / atgal (deg)', S.cutRxPtr, 5, -80, 80, '%.0f')
    S.cutRzPtr[0] = math.max(-80, math.min(80, S.cutRzPtr[0]))
    S.cutRxPtr[0] = math.max(-80, math.min(80, S.cutRxPtr[0]))
    spec = {y = info.lo.y + S.cutPosPtr[0], keep = S.cutKeepFront and 'front' or 'rear', cx = midX, cz = info.lo.z + height / 2,
      rx = S.cutRxPtr[0], rz = S.cutRzPtr[0]}
    im.Checkbox('Rodyti pjovimo plokstuma', S.cutShowPtr)
    if S.cutShowPtr[0] then
      S.drawCutPlane(player, info, spec.y, S.cutKeepFront, S.cutRotation(spec.rx, 0, spec.rz), vec3(spec.cx, spec.y, spec.cz))
    end
  else
    imText('Viskas formos viduje isplaunama (ir ratai, jei ju centras viduje), likusi masina lieka.')
    imText(string.format('Masina: ilgis %.2f m, plotis %.2f m, aukstis %.2f m', length, width, height))
    sliderRow('Vieta nuo priekio (m)', S.cutPosPtr, 0.05, 0, length, '%.2f')
    sliderRow('Vieta nuo apacios (m)', S.cutHeightPtr, 0.05, 0, height, '%.2f')
    sliderRow('Vieta i sona (m)', S.cutSidePtr, 0.05, -width / 2, width / 2, '%.2f')
    S.cutPosPtr[0] = math.max(0, math.min(length, S.cutPosPtr[0]))
    S.cutHeightPtr[0] = math.max(0, math.min(height, S.cutHeightPtr[0]))
    S.cutSidePtr[0] = math.max(-width / 2, math.min(width / 2, S.cutSidePtr[0]))
    spec = {shape = S.cutShape, cx = midX + S.cutSidePtr[0], cy = info.lo.y + S.cutPosPtr[0], cz = info.lo.z + S.cutHeightPtr[0]}
    if S.cutShape == 'box' then
      sliderRow('Plotis (m)', S.cutSxPtr, 0.05, 0.05, width + 0.5, '%.2f')
      sliderRow('Ilgis (m)', S.cutSyPtr, 0.05, 0.05, length, '%.2f')
      sliderRow('Aukstis (m)', S.cutSzPtr, 0.05, 0.05, height + 0.5, '%.2f')
      S.cutSxPtr[0] = math.max(0.05, S.cutSxPtr[0])
      S.cutSyPtr[0] = math.max(0.05, S.cutSyPtr[0])
      S.cutSzPtr[0] = math.max(0.05, S.cutSzPtr[0])
      spec.sx, spec.sy, spec.sz = S.cutSxPtr[0], S.cutSyPtr[0], S.cutSzPtr[0]
    elseif S.cutShape == 'sphere' then
      sliderRow('Skersmuo (m)', S.cutDPtr, 0.05, 0.05, math.max(width, height) + 0.5, '%.2f')
      S.cutDPtr[0] = math.max(0.05, S.cutDPtr[0])
      spec.d = S.cutDPtr[0]
    else
      sliderRow('Skersmuo (m)', S.cutDPtr, 0.05, 0.05, math.max(width, height) + 0.5, '%.2f')
      sliderRow('Vamzdzio ilgis (m)', S.cutLenPtr, 0.05, 0.1, length + 0.5, '%.2f')
      S.cutDPtr[0] = math.max(0.05, S.cutDPtr[0])
      S.cutLenPtr[0] = math.max(0.1, S.cutLenPtr[0])
      imText('Vamzdzio kryptis:')
      for _, ax in ipairs({{'x', 'Skersai (per sonus)'}, {'y', 'Isilgai (priekis - galas)'}, {'z', 'Statmenai (stogas - dugnas)'}}) do
        im.SameLine()
        local button = S.cutAxis == ax[1] and S.primaryButton or im.Button
        if button(ax[2] .. '##cutaxis' .. ax[1], im.ImVec2(0, 0)) then S.cutAxis = ax[1] end
      end
      spec.d, spec.len, spec.axis = S.cutDPtr[0], S.cutLenPtr[0], S.cutAxis
    end
    -- a box or a tube turned about its centre (a ball needs no turn)
    if S.cutShape ~= 'sphere' then
      sliderRow('Pasukimas aplink vertikale (deg)', S.cutRzPtr, 5, -180, 180, '%.0f')
      sliderRow('Polinkis pirmyn / atgal (deg)', S.cutRxPtr, 5, -90, 90, '%.0f')
      sliderRow('Pasvirimas i sona (deg)', S.cutRyPtr, 5, -90, 90, '%.0f')
      S.cutRzPtr[0] = math.max(-180, math.min(180, S.cutRzPtr[0]))
      S.cutRxPtr[0] = math.max(-90, math.min(90, S.cutRxPtr[0]))
      S.cutRyPtr[0] = math.max(-90, math.min(90, S.cutRyPtr[0]))
      spec.rx, spec.ry, spec.rz = S.cutRxPtr[0], S.cutRyPtr[0], S.cutRzPtr[0]
    end
    im.Checkbox('Rodyti pjovimo forma', S.cutShowPtr)
    if S.cutShowPtr[0] then S.drawCutHole(player, info, spec) end
  end

  -- a new cut adds to the ones the car has
  if S.primaryButton('PJAUTI##cutapply', im.ImVec2(-1, 0)) then
    if S.cutByParts and #picked == 0 then
      msg('Pasirink bent viena detale, kuria pjauti.', 5)
    else
      if S.cutByParts then spec.parts = picked end
      local list = deepcopy(cuts)
      list[#list + 1] = spec
      if S.applyCutList(player, list) then
        if spec.shape then
          msg(string.format('Isplauta skyle: %s.', S.cutShapeName[spec.shape]), 6)
        else
          msg(string.format('Masina nupjauta %.2f m nuo priekio, lieka %s.', spec.y - info.lo.y, spec.keep == 'rear' and 'galas' or 'priekis'), 6)
        end
      end
    end
  end
  -- the cuts the car has: each can come off on its own, or all at once
  if #cuts > 0 then
    imText(string.format('Pjuviai ant masinos: %d (jie susideda).', #cuts))
    for i, c in ipairs(cuts) do
      im.PushID1('cutitem' .. i)
      if S.cutShapes[c.shape] then
        imText(string.format('%d. skyle: %s, %.2f m nuo priekio', i, S.cutShapeName[c.shape], (tonumber(c.cy) or info.lo.y) - info.lo.y))
      else
        imText(string.format('%d. plokstuma %.2f m nuo priekio, lieka %s', i, (tonumber(c.y) or info.lo.y) - info.lo.y, c.keep == 'rear' and 'galas' or 'priekis'))
      end
      -- one for picked parts only: how many, their names on the mouse
      if S.cutHasParts(c) then
        im.SameLine()
        imText(string.format('(tik %d detales)', #c.parts))
        if im.IsItemHovered() then ui_imgui.SetTooltip(S.esc(table.concat(c.parts, '\n'))) end
      end
      im.SameLine()
      if im.SmallButton('Nuimti') then
        local list = deepcopy(cuts)
        table.remove(list, i)
        if S.applyCutList(player, list) then msg(string.format('%d pjuvis nuimtas.', i), 5) end
      end
      im.PopID()
    end
    if im.Button('Atkurti visa masina##cutundo', im.ImVec2(-1, 0)) then
      if S.applyCutList(player, {}) then msg('Masina vel visa.', 5) end
    end
  end
  imText('Prie pjuvio gali prideti kitos masinos pakaba (Detale, pakabos aplankas) ar detales.')
end

-- the car's own parts with points or models, for the cut's part list: {name, label, lower}, by
-- label ("Front Bumper  (etk800_bumper_F)"). Added parts and swapped suspensions are left out (a
-- cut never takes them). Kept with the vehicle data (a cut or any change builds it again).
S.cutCarParts = function(player)
  local vd = getVData(player:getID())
  if not vd then return {} end
  if S.cutPartsCache and S.cutPartsCache.vd == vd then return S.cutPartsCache.list end
  local function own(n)
    local name = type(n) == 'table' and n.name
    return type(n) == 'table' and not (type(name) == 'string' and (name:find('^upa%d+_') or name:find('^ups%w+_')))
      and not (type(n.partOrigin) == 'string' and n.partOrigin:find('^upa'))
  end
  local parts = {}
  for _, n in pairs(type(vd.nodes) == 'table' and vd.nodes or {}) do
    if own(n) and type(n.partOrigin) == 'string' then parts[n.partOrigin] = true end
  end
  -- a part with models only, on the car's own points
  for _, fb in pairs(type(vd.flexbodies) == 'table' and vd.flexbodies or {}) do
    local nodes = type(fb) == 'table' and (fb.upaGroupNodes or fb._group_nodes)
    if type(fb) == 'table' and type(fb.partOrigin) == 'string' and not parts[fb.partOrigin] and type(nodes) == 'table'
      and nodes[1] and own(vd.nodes[nodes[1]]) and not fb.partOrigin:find('^upa') then
      parts[fb.partOrigin] = true
    end
  end
  -- their Parts menu names
  local names = {}
  pcall(function()
    local ioCtx = jbeamIO.startLoading(modelDirs(player.jbeam))
    names = jbeamIO.getAvailableParts(ioCtx) or {}
  end)
  local list = {}
  for part, _ in pairs(parts) do
    local desc = type(names[part]) == 'table' and names[part].description
    local d = type(desc) == 'string' and desc or ''
    local label = (d ~= '' and d ~= part) and (d .. '  (' .. part .. ')') or part
    list[#list + 1] = {name = part, label = label, lower = label:lower()}
  end
  table.sort(list, function(a, b) return a.lower < b.lower end)
  S.cutPartsCache = {vd = vd, list = list}
  return list
end

-- the car with these cuts (none: whole again): the models are cut by all of them at once
S.applyCutList = function(player, list)
  local value
  if #list > 0 then
    local cutter = S.makeCutter({cuts = list})
    if not cutter then return false end
    -- the models across the cuts, cut for real (reads the car's model files: a second or two)
    local okB, meshes, summary, meshDir = pcall(S.buildCutMeshes, player, cutter, {cuts = list})
    if not okB then
      log('E', logTag, 'car cutter: cutting the models failed: ' .. tostring(meshes))
      meshes, summary = {}, 'failed'
    end
    log('I', logTag, 'car cutter: ' .. tostring(summary))
    value = {cuts = list, meshes = meshes, meshDir = okB and meshDir or nil}
  end
  -- the respawn comes in place: stand the car up first (a cut half tipped onto its cut end would
  -- spawn into the ground)
  local fwd = vec3(player:getDirectionVector())
  fwd.z = 0
  if fwd:length() > 1e-3 then
    local pos = player:getPosition()
    local rot = quatFromDir(fwd:normalized(), vec3(0, 0, 1))
    player:setPositionRotation(pos.x, pos.y, pos.z + 0.2, rot.x, rot.y, rot.z, rot.w)
  end
  return respawnWithConfig(player, function(cfg) cfg.partAttacher.cut = value end)
end

-- a preview cut (section 2): the part keeps only what is left (a frame's front alone). The preview
-- is built again with the cut, its meshes across the cut cut for real (as for a car); attached, the
-- part loses the same points by name (S.applyPartCut). list: all of its cuts, none = whole again
S.cutPreview = function(e, list)
  local ghost = getVeh(e.id)
  if not ghost then return false end
  if #list == 0 then
    e.cut = nil
  else
    local cutter = S.makeCutter({cuts = list})
    if not cutter then return false end
    local okB, meshes, summary, meshDir = pcall(S.buildCutMeshes, ghost, cutter)
    if not okB then
      log('E', logTag, 'part cutter: cutting the models failed: ' .. tostring(meshes))
      meshes, summary = {}, 'failed'
    end
    log('I', logTag, 'part cutter: ' .. tostring(summary))
    local names = S.cutGoneNames(ghost, cutter)
    if not names or #names.gone == 0 then
      msg('Sitoje vietoje detales nera ka pjauti.', 5)
      return false
    end
    e.cut = {cuts = list, meshes = meshes, meshDir = okB and meshDir or nil, gone = names.gone, wheels = names.wheels}
  end
  S.respawnGhost(e, nil)
  return true
end

-- the mirrored copies whose preview came up this frame (updateEntry) get their cut (S.spawnMirror):
-- after the loop over the previews, as cutting builds the preview again
S.tickPendingCuts = function()
  local q = S.cutQueue
  if not q then return end
  S.cutQueue = nil
  for _, id in ipairs(q) do
    local e = entries[id]
    if e and type(e.pendingCut) == 'table' then
      local list = e.pendingCut
      e.pendingCut = nil
      if S.cutPreview(e, list) then msg('Detale nupjauta - stumdyk ir PRITVIRTINK.', 5) end
    end
  end
end

-- the preview's own cut: a plane across it (keep its front or its rear, turned if wanted); cuts add up
S.drawPreviewCut = function(e)
  if not ((e.mode == 'part' or e.mode == 'meshonly') and not e.frontEnd) then return false end
  local ghost = getVeh(e.id)
  local cuts = e.cut and S.cutList(e.cut) or {}
  local open = im.TreeNode1(string.format('Pjauti sia detale (pjuviu: %d)##prevcut%d', #cuts, e.id))
  if im.IsItemHovered() then im.SetTooltip('Nupjauk dali perziuros (pvz. palik tik remo prieki), tada ja stumdyk ir PRITVIRTINK - i masina ateis tik likusi dalis.') end
  if not open then return false end
  local info = ghost and S.cutInfo(ghost)
  if not info then
    imText('Nepavyko nuskaityti detales.')
    im.TreePop()
    return false
  end
  local length = math.max(0.2, info.hi.y - info.lo.y)
  local height = math.max(0.2, info.hi.z - info.lo.z)
  local midX = (info.lo.x + info.hi.x) / 2
  local width = math.max(0.2, info.hi.x - info.lo.x)
  -- the panel's settings, per preview (a plane, or a hole: box, ball or tube as in section 7)
  local u = e.cutUI or {}
  e.cutUI = u
  u.pos = u.pos or im.FloatPtr(length / 2)
  u.h = u.h or im.FloatPtr(height / 2)
  u.side = u.side or im.FloatPtr(0)
  u.rx, u.ry, u.rz = u.rx or im.FloatPtr(0), u.ry or im.FloatPtr(0), u.rz or im.FloatPtr(0)
  u.sx = u.sx or im.FloatPtr(math.min(0.6, width))
  u.sy = u.sy or im.FloatPtr(math.min(0.6, length))
  u.sz = u.sz or im.FloatPtr(math.min(0.6, height))
  u.d = u.d or im.FloatPtr(math.min(0.5, math.max(width, height)))
  u.len = u.len or im.FloatPtr(width + 0.4)
  u.show = u.show or im.BoolPtr(true)
  u.shape, u.axis = u.shape or 'plane', u.axis or 'x'
  if u.keepFront == nil then u.keepFront = true end
  for i, sh in ipairs(S.cutShapeList) do
    if i > 1 then im.SameLine() end
    local button = u.shape == sh[1] and S.primaryButton or im.Button
    if button(sh[2] .. '##prevcutshape' .. sh[1] .. e.id, im.ImVec2(0, 0)) then u.shape = sh[1] end
  end
  local spec
  if u.shape == 'plane' then
    imText(string.format('Detales ilgis: %.2f m', length))
    sliderRow('Pjovimo vieta nuo priekio (m)', u.pos, 0.05, 0, length, '%.2f')
    u.pos[0] = math.max(0, math.min(length, u.pos[0]))
    local frontButton = u.keepFront and S.primaryButton or im.Button
    if frontButton('Palikti PRIEKI##prevcutfront' .. e.id, im.ImVec2(0, 0)) then u.keepFront = true end
    im.SameLine()
    local rearButton = u.keepFront and im.Button or S.primaryButton
    if rearButton('Palikti GALA##prevcutrear' .. e.id, im.ImVec2(0, 0)) then u.keepFront = false end
    sliderRow('Pasukimas aplink vertikale (deg)', u.rz, 5, -80, 80, '%.0f')
    sliderRow('Polinkis pirmyn / atgal (deg)', u.rx, 5, -80, 80, '%.0f')
    u.rz[0] = math.max(-80, math.min(80, u.rz[0]))
    u.rx[0] = math.max(-80, math.min(80, u.rx[0]))
    spec = {y = info.lo.y + u.pos[0], keep = u.keepFront and 'front' or 'rear', cx = midX, cz = info.lo.z + height / 2,
      rx = u.rx[0], rz = u.rz[0]}
    im.Checkbox('Rodyti pjovimo plokstuma##prevcutshow' .. e.id, u.show)
    if u.show[0] then
      S.drawCutPlane(ghost, info, spec.y, u.keepFront, S.cutRotation(spec.rx, 0, spec.rz), vec3(spec.cx, spec.y, spec.cz))
    end
  else
    -- a hole: only what is inside the orange shape goes
    imText('Isplaunama tik tai, kas oranzines formos viduje - likusi detale lieka.')
    imText(string.format('Detale: ilgis %.2f m, plotis %.2f m, aukstis %.2f m', length, width, height))
    sliderRow('Vieta nuo priekio (m)', u.pos, 0.05, 0, length, '%.2f')
    sliderRow('Vieta nuo apacios (m)', u.h, 0.05, 0, height, '%.2f')
    sliderRow('Vieta i sona (m)', u.side, 0.05, -width / 2, width / 2, '%.2f')
    u.pos[0] = math.max(0, math.min(length, u.pos[0]))
    u.h[0] = math.max(0, math.min(height, u.h[0]))
    u.side[0] = math.max(-width / 2, math.min(width / 2, u.side[0]))
    spec = {shape = u.shape, cx = midX + u.side[0], cy = info.lo.y + u.pos[0], cz = info.lo.z + u.h[0]}
    if u.shape == 'box' then
      sliderRow('Plotis (m)', u.sx, 0.05, 0.05, width + 0.5, '%.2f')
      sliderRow('Ilgis (m)', u.sy, 0.05, 0.05, length + 0.5, '%.2f')
      sliderRow('Aukstis (m)', u.sz, 0.05, 0.05, height + 0.5, '%.2f')
      u.sx[0], u.sy[0], u.sz[0] = math.max(0.05, u.sx[0]), math.max(0.05, u.sy[0]), math.max(0.05, u.sz[0])
      spec.sx, spec.sy, spec.sz = u.sx[0], u.sy[0], u.sz[0]
    elseif u.shape == 'sphere' then
      sliderRow('Skersmuo (m)', u.d, 0.05, 0.05, math.max(width, height) + 0.5, '%.2f')
      u.d[0] = math.max(0.05, u.d[0])
      spec.d = u.d[0]
    else
      sliderRow('Skersmuo (m)', u.d, 0.05, 0.05, math.max(width, height) + 0.5, '%.2f')
      sliderRow('Vamzdzio ilgis (m)', u.len, 0.05, 0.1, math.max(length, width) + 0.5, '%.2f')
      u.d[0], u.len[0] = math.max(0.05, u.d[0]), math.max(0.1, u.len[0])
      imText('Vamzdzio kryptis:')
      for _, ax in ipairs({{'x', 'Skersai (per sonus)'}, {'y', 'Isilgai (priekis - galas)'}, {'z', 'Statmenai (stogas - dugnas)'}}) do
        im.SameLine()
        local button = u.axis == ax[1] and S.primaryButton or im.Button
        if button(ax[2] .. '##prevcutaxis' .. ax[1] .. e.id, im.ImVec2(0, 0)) then u.axis = ax[1] end
      end
      spec.d, spec.len, spec.axis = u.d[0], u.len[0], u.axis
    end
    -- a box or a tube turned about its centre (a ball needs no turn)
    if u.shape ~= 'sphere' then
      sliderRow('Pasukimas aplink vertikale (deg)', u.rz, 5, -180, 180, '%.0f')
      sliderRow('Polinkis pirmyn / atgal (deg)', u.rx, 5, -90, 90, '%.0f')
      sliderRow('Pasvirimas i sona (deg)', u.ry, 5, -90, 90, '%.0f')
      u.rz[0] = math.max(-180, math.min(180, u.rz[0]))
      u.rx[0] = math.max(-90, math.min(90, u.rx[0]))
      u.ry[0] = math.max(-90, math.min(90, u.ry[0]))
      spec.rx, spec.ry, spec.rz = u.rx[0], u.ry[0], u.rz[0]
    end
    im.Checkbox('Rodyti pjovimo forma##prevcutshow' .. e.id, u.show)
    if u.show[0] then S.drawCutHole(ghost, info, spec) end
  end
  local rebuilt = false
  if S.primaryButton('PJAUTI DETALE##prevcutapply' .. e.id, im.ImVec2(-1, 0)) then
    local list = deepcopy(cuts)
    list[#list + 1] = spec
    rebuilt = S.cutPreview(e, list)
    if rebuilt then msg('Detale nupjauta - stumdyk ir PRITVIRTINK.', 5) end
  end
  if not rebuilt and #cuts > 0 then
    for i, c in ipairs(cuts) do
      im.PushID1('prevcutitem' .. i)
      if S.cutShapes[c.shape] then
        imText(string.format('%d. skyle: %s, %.2f m nuo priekio', i, S.cutShapeName[c.shape], (tonumber(c.cy) or info.lo.y) - info.lo.y))
      else
        imText(string.format('%d. plokstuma %.2f m nuo priekio, lieka %s', i, (tonumber(c.y) or info.lo.y) - info.lo.y, c.keep == 'rear' and 'galas' or 'priekis'))
      end
      im.SameLine()
      if im.SmallButton('Nuimti') then
        local list = deepcopy(cuts)
        table.remove(list, i)
        rebuilt = S.cutPreview(e, list)
      end
      im.PopID()
      if rebuilt then break end
    end
    if not rebuilt and im.Button('Atkurti visa detale##prevcutundo' .. e.id, im.ImVec2(-1, 0)) then
      rebuilt = S.cutPreview(e, {})
    end
  end
  im.TreePop()
  return rebuilt
end

-- section 8, front end swap: pick the donor car, tick its front parts, spawn them as one preview
S.feSearchPtr = im.ArrayChar(64)
S.feRemovePtr = im.BoolPtr(true)
S.feAutoScalePtr = im.BoolPtr(true)
S.feModePtr = im.IntPtr(0) -- 0: the front end only, 1: the whole body
S.feHideOwnPtr = im.BoolPtr(true)
S.drawFrontSection = function(player)
  if not player then imText('Isek i masina.') return end
  if not S.modelList then loadModelList() end
  if im.BeginCombo('Masina (donoras)##femodel', S.feModel or 'pasirink modeli...') then
    im.InputText('Paieska##femodels', S.feSearchPtr, 64)
    local ms = ffi.string(S.feSearchPtr):lower()
    for _, m in ipairs(S.modelList) do
      if (ms ~= '' and m.label:lower():find(ms, 1, true)) or (ms == '' and m.group == 'drive') then
        if im.Selectable1(m.label .. '##fe' .. m.key, m.key == S.feModel) then S.feModel = m.key end
      end
    end
    im.EndCombo()
  end
  if not S.feModel then
    imText('Pasirink masina, kurios prieki nori.')
    return
  end
  -- the front end only, or the whole body without the running gear
  im.RadioButton2('Tik priekis##femode', S.feModePtr, 0)
  ui_imgui.SameLine()
  im.RadioButton2('Visas kebulas (body swap)##femode', S.feModePtr, 1)
  local body = S.feModePtr[0] == 1
  -- its front end / body parts, found once per model and mode (all ticked)
  local mode = body and 'body' or 'front'
  if not (S.feParts and S.feParts.model == S.feModel and S.feParts.mode == mode) then
    local okF, list = pcall(body and S.findBodyParts or S.findFrontParts, S.feModel)
    if not okF then log('E', logTag, mode .. ' parts of ' .. tostring(S.feModel) .. ': ' .. tostring(list)) end
    if not (S.feParts and S.feParts.model == S.feModel) then S.feSkin = nil end
    S.feParts = {model = S.feModel, mode = mode, list = okF and list or {}, on = {}}
    for i = 1, #S.feParts.list do S.feParts.on[i] = im.BoolPtr(true) end
  end
  local list = S.feParts.list
  if #list == 0 then
    imText(body and 'Sios masinos kebulo detaliu nerasta.' or 'Sios masinos priekio detaliu nerasta.')
    return
  end
  imText(string.format(body and 'Kebulo detales (%d) - nuimk varneles, ko nereikia:' or 'Priekio detales (%d) - nuimk varneles, ko nereikia:', #list))
  if im.BeginChild1('##feparts', im.ImVec2(0, S.px(body and 300 or 200)), true) then
    for i, p in ipairs(list) do
      -- a body part's own sub parts under it, while it is ticked
      if not p.sub then
        ui_imgui.Checkbox(string.format('%s  (%s)##fepart%d', tostring(p.desc), tostring(p.name), i), S.feParts.on[i])
      elseif S.feParts.on[p.parent] and S.feParts.on[p.parent][0] then
        ui_imgui.Checkbox(string.format('      %s  (%s)##fepart%d', tostring(p.desc), tostring(p.name), i), S.feParts.on[i])
      end
    end
  end
  im.EndChild()
  if body then
    im.Checkbox('Paslepti savo masinos kebula', S.feHideOwnPtr)
    if im.IsItemHovered() then im.SetTooltip('Tavo kebulas ir jo detales tampa nematomi ir nesimusa - lieka tik ju fizika (remas), ratai, pakaba, variklis. Matosi tik naujas kebulas.') end
    im.Checkbox('Auto dydis (pagal tavo masinos ilgi ir ploti)', S.feAutoScalePtr)
  else
    im.Checkbox('Nuimti savo masinos priekio detales', S.feRemovePtr)
    if im.IsItemHovered() then im.SetTooltip('Tavo buferis, sparnai, kapotas, zibintai, groteles nuimami (Parts meniu), kai prieki pritvirtini; nuemus prieki - grizta.') end
    im.Checkbox('Auto dydis (pagal tavo masinos ploti)', S.feAutoScalePtr)
  end
  S.drawSkinPicker('fe', S.feModel, S.feSkin, function(skin) S.feSkin = skin end)
  if S.primaryButton(body and 'SPAWN BODY##febody' or 'SPAWN FRONT END##fespawn', im.ImVec2(-1, 0)) then
    -- the ticked parts; a ticked body part's sub parts that were ticked off are left out
    local picked, skip = {}, {}
    for i, p in ipairs(list) do
      if not p.sub then
        if S.feParts.on[i][0] then picked[#picked + 1] = p end
      elseif S.feParts.on[p.parent] and S.feParts.on[p.parent][0] and not S.feParts.on[i][0] then
        skip[#skip + 1] = p.name
      end
    end
    S.spawnFrontEnd(player, S.feModel, picked, body and S.feHideOwnPtr[0] or S.feRemovePtr[0], S.feAutoScalePtr[0], S.feSkin, body, skip)
  end
  if body then
    imText('Atsiras visas kebulas be ratu, pakabos ir variklio - Detale korteleje pastumdyk (X/Y/Z),')
  else
    imText('Atsiras visas priekis kaip viena perziura - Detale korteleje pastumdyk (X/Y/Z),')
  end
  imText('pakeisk dydi ir spausk PRITVIRTINTI. Idiegta korteleje ji galima perkelti ar nuimti.')
end

--------------------------------------------------------------------------------
-- saved vehicles (section 9): the whole car - its parts, paint and all the mod added to it - in
-- /settings/partAttacher/cars/<name>.json, spawned again later, on any map
--------------------------------------------------------------------------------

S.carsDir = '/settings/partAttacher/cars/'
S.saveNamePtr = im.ArrayChar(64)

-- a file name from the typed name: letters, digits, - and _ (spaces become _)
S.carFileName = function(name)
  local s = tostring(name or ''):gsub('[^%w%-_ ]', ''):gsub('^%s+', ''):gsub('%s+$', ''):gsub('%s+', '_')
  return s
end

-- the saved cars (read again after a save or a delete): {path, name, model, saved, ok}
S.listSavedCars = function()
  if S.savedCars then return S.savedCars end
  local list = {}
  local okF, files = pcall(function() return FS:findFiles(S.carsDir, '*.json', 0, true, false) end)
  for _, path in ipairs(okF and type(files) == 'table' and files or {}) do
    local okJ, data = pcall(jsonReadFile, path)
    data = okJ and type(data) == 'table' and data or {}
    local cfg = type(data.config) == 'table' and data.config or nil
    list[#list + 1] = {
      path = path,
      name = (type(data.name) == 'string' and data.name or path:match('([^/]+)%.json$') or path):gsub('%%', ''),
      model = tostring(data.model or (cfg and cfg.model) or '?'),
      saved = tostring(data.saved or ''),
      ok = cfg ~= nil,
    }
  end
  table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
  S.savedCars = list
  return list
end

S.saveCar = function(target, name)
  local file = S.carFileName(name)
  if file == '' then msg('Irasyk pavadinima.', 5) return end
  local d = core_vehicle_manager.getVehicleData(target:getID())
  if not (d and d.config) then msg('Nerasti masinos duomenys.') return end
  local path = S.carsDir .. file .. '.json'
  -- the same name again: the second press overwrites it
  if FS:fileExists(path) and S.overwriteAsk ~= path then
    S.overwriteAsk = path
    msg('Toks pavadinimas jau yra - spausk dar karta, kad perrasytum.', 6)
    return
  end
  S.overwriteAsk = nil
  local ok = pcall(function()
    if not FS:directoryExists(S.carsDir) then FS:directoryCreate(S.carsDir, true) end
    jsonWriteFile(path, {name = tostring(name):gsub('%%', ''), model = target:getJBeamFilename(), saved = os.date('%Y-%m-%d %H:%M'), version = S.version, config = d.config}, true)
  end)
  S.savedCars = nil
  if ok then msg(string.format('Issaugota: %s', file), 6) else msg('Nepavyko issaugoti.', 6) end
end

-- in place of the car the player is in (the same model respawns in place, like the parts menu)
S.spawnSavedCar = function(entry)
  local okJ, data = pcall(jsonReadFile, entry.path)
  if not okJ or type(data) ~= 'table' or type(data.config) ~= 'table' then msg('Sio failo nepavyko perskaityti.', 6) return end
  local cfg = data.config
  local model = data.model or cfg.model or cfg.mainPartName
  local target = getPlayerVehicle(0)
  if target and target:getJBeamFilename() == model then
    local d = core_vehicle_manager.getVehicleData(target:getID())
    if d and d.config then
      S.armUndo(target, d.config).revert = S.pushHistory(target, d.config, cfg, {string.format('Uzkrauta issaugota masina: %s', entry.name)})
    end
    target:respawn(serialize(cfg))
  else
    core_vehicles.replaceVehicle(model, {config = cfg})
  end
  msg(string.format('Atspawinta: %s', entry.name), 5)
end

-- the second press deletes it
S.deleteSavedCar = function(entry)
  if S.deleteAsk ~= entry.path then
    S.deleteAsk = entry.path
    return
  end
  S.deleteAsk = nil
  pcall(function() FS:removeFile(entry.path) end)
  S.savedCars = nil
  msg(string.format('Istrinta: %s', entry.name), 5)
end

S.drawSavedSection = function(player)
  im.PushItemWidth(S.fitWidth({'Pavadinimas##savename'}) or S.px(-120))
  im.InputText('Pavadinimas##savename', S.saveNamePtr, 64)
  im.PopItemWidth()
  if S.primaryButton('ISSAUGOTI SIA MASINA##savecar', im.ImVec2(-1, 0)) then
    if player then S.saveCar(player, ffi.string(S.saveNamePtr)) else msg('Isek i masina.') end
  end
  if im.IsItemHovered() then im.SetTooltip('Issaugo visa masina su viskuo, ka pridejai (detales, swapai, pavaros, elektronika, spalvos).') end
  ui_imgui.Separator()
  local list = S.listSavedCars()
  if #list == 0 then
    imText('Dar nera issaugotu masinu.')
    return
  end
  imText(string.format('Issaugotos masinos (%d):', #list))
  for i, c in ipairs(list) do
    im.PushID1('saved' .. i)
    if c.ok then
      if im.SmallButton('Atspawinti') then S.spawnSavedCar(c) end
      if im.IsItemHovered() then im.SetTooltip('Pakeicia tavo dabartine masina sia issaugota.') end
      ui_imgui.SameLine()
    end
    if im.SmallButton(S.deleteAsk == c.path and 'Tikrai trinti?' or 'Trinti') then S.deleteSavedCar(c) end
    ui_imgui.SameLine()
    ui_imgui.TextUnformatted(string.format('%s  (%s, %s)', c.name, c.model, c.saved))
    im.PopID()
  end
end

-- the window's tabs: id, tab label, the old section title shown on top of it. The part tab holds
-- sections 1 and 2 (picking and placing a part), so a new preview needs no other tab
S.tabs = {
  {id = 'part', label = 'Detale'},
  {id = 'inst', label = 'Idiegta', title = '3. Idiegtos detales'},
  {id = 'dt', label = 'Pavaros', title = '4. Universalios pavaros (kardanas / diferencialai / pusasiai)'},
  {id = 'susp', label = 'Pakaba', title = '5. Pakaba (logic): prosvaisa, spyruokles, amortizatoriai'},
  {id = 'safe', label = 'Elektronika', title = '6. Saugos elektronika (ABS, TC, ESC, 2-step, line lock)'},
  {id = 'cut', label = 'Pjovimas', title = '7. Masinos pjovimas (experimental)'},
  {id = 'front', label = 'Kebulas', title = '8. Priekio ar viso kebulo swap is kitos masinos'},
  {id = 'save', label = 'Issaugota', title = '9. Issaugotos masinos'},
  {id = 'interior', label = 'Salonas', title = '10. Salonas: vairas, pavaru rankena, sedynes is kitos masinos'},
  {id = 'weight', label = 'Svoris', title = '11. Svoris: pridetos detales ir tavo masina'},
}

-- a bigger UI size waits for approval: this small window stays at the normal size in the middle of
-- the screen (also with the main window closed); 15 s without an answer bring the size before back
S.drawUiScaleConfirm = function(dt)
  local c = S.uiScaleConfirm
  if not c then return end
  c.timeLeft = c.timeLeft - (tonumber(dt) or 0)
  if c.timeLeft <= 0 then
    S.applyUiScale(c.old)
    S.uiScaleConfirm = nil
    return
  end
  local vp = im.GetMainViewport()
  if vp then
    im.SetNextWindowPos(im.ImVec2(vp.WorkPos.x + vp.WorkSize.x * 0.5, vp.WorkPos.y + vp.WorkSize.y * 0.5), im.Cond_Always, im.ImVec2(0.5, 0.5))
  end
  local pushedFont = S.pushLangFont(S.lang)
  local flags = im.WindowFlags_AlwaysAutoResize + im.WindowFlags_NoCollapse + im.WindowFlags_NoSavedSettings
  if im.Begin('Part Attacher - ' .. L('UI dydis') .. '###paUiScaleConfirm', nil, flags) then
    imText(string.format('Ar palikti si UI dydi? Grizta po %d s.', math.ceil(c.timeLeft)))
    if S.primaryButton('PATVIRTINTI SI DYDI##uiok', im.ImVec2(0, 0)) then S.setUiScale(S.uiScale, true) end
    ui_imgui.SameLine()
    if im.Button('Atsaukti##uiundo') then
      S.applyUiScale(c.old)
      S.uiScaleConfirm = nil
    end
  end
  im.End()
  if pushedFont then ui_imgui.PopFont() end
end

local function drawWindow()
  if not showWindow[0] then return end
  if placeWindow then
    -- every opening starts at the normal UI size (a size tried before is gone)
    S.applyUiScale(1)
    S.uiScaleConfirm = nil
    -- the saved position can be off screen (e.g. after the game window was tiny), so every time the
    -- window opens it goes to the top left of the screen, expanded, with a size that fits
    placeWindow = false
    local vp = im.GetMainViewport()
    local x, y, w, h = 40, 60, 1280, 720
    if vp then
      x, y = vp.WorkPos.x + 40, vp.WorkPos.y + 60
      w, h = vp.WorkSize.x, vp.WorkSize.y
    end
    im.SetNextWindowPos(im.ImVec2(x, y), im.Cond_Always)
    im.SetNextWindowCollapsed(false, im.Cond_Always)
    im.SetNextWindowSize(im.ImVec2(math.min(S.px(560), w - 80), math.min(S.px(780), h - 100)), im.Cond_Always)
  end
  local pushedColors, pushedVars = S.pushTheme()
  local function content()
    -- header: name and version, the author credit, an accent line under it
    im.SetWindowFontScale(1.45)
    ui_imgui.Text('Part Attacher')
    im.SetWindowFontScale(1.0)
    im.SameLine()
    im.TextColored(im.ImVec4(0.6, 0.6, 0.63, 1), S.version)
    im.SetWindowFontScale(1.15)
    im.TextColored(im.ImVec4(1.0, 0.78, 0.22, 1.0), 'Mod author: Kavencki - Giedrius P.')
    im.SetWindowFontScale(1.0)
    im.PushStyleColor2(im.Col_Separator, im.ImVec4(S.accent[1], S.accent[2], S.accent[3], 0.9))
    im.Separator()
    im.PopStyleColor(1)
    local player = getPlayerVehicle(0)
    im.TextColored(im.ImVec4(0.7, 0.7, 0.73, 1), 'Masina: ' .. (player and (player.jbeam or '?') .. ' #' .. player:getID() or 'nera'))
    if player then
      local okH, errH = pcall(S.drawHistoryBar, player)
      if not okH and errH ~= S.lastHistoryError then
        S.lastHistoryError = errH
        log('E', logTag, 'undo / redo buttons: ' .. tostring(errH))
      end
    end
    pcall(S.drawModProblems, player)

    -- what the tabs hold, with counts where it helps (previews open, parts / swaps on the car)
    local previews = 0
    for _, _ in pairs(entries) do previews = previews + 1 end
    local installed = 0
    if player then
      local pa = getPA(player:getID())
      installed = #(type(pa.extraParts) == 'table' and pa.extraParts or {})
      for _, key in ipairs({'engineSwap', 'gearboxSwap', 'fiSwap', 'radiatorSwap'}) do
        if type(pa[key]) == 'table' then installed = installed + 1 end
      end
      for _, _ in pairs(type(pa.partSwaps) == 'table' and pa.partSwaps or {}) do installed = installed + 1 end
    end
    local counts = {part = previews, inst = installed}
    local request = S.tabRequest -- a tab asked for this frame (a new preview, Move...)
    S.tabRequest = nil
    local draws = {
      part = function()
        -- a preview being placed comes first: its position and mounting right where it was spawned
        if previews > 0 then
          -- just spawned: scroll up so its controls are in view, not the part list below
          if request == 'part' then im.SetScrollY(0) end
          ui_imgui.SeparatorText(L('2. Pozicija ir tvirtinimas'))
          drawGhostSection()
        end
        ui_imgui.SeparatorText(L('1. Pasirinkti detale'))
        drawSpawnSection(player)
      end,
      inst = function() drawInstalledSection(player) end,
      dt = function() drawDrivetrainSection(player) end,
      susp = function() drawSuspSection(player) end,
      safe = function() S.drawSafetySection(player) end,
      cut = function() S.drawCutSection(player) end,
      front = function() S.drawFrontSection(player) end,
      save = function() S.drawSavedSection(player) end,
      interior = function() S.drawInteriorSection(player) end,
      weight = function()
        if player then S.drawWeightSection(player) else imText('Isek i masina.') end
      end,
    }
    if im.BeginTabBar('##partAttacherTabs', im.TabBarFlags_FittingPolicyResizeDown) then
      for _, t in ipairs(S.tabs) do
        local label = L(t.label) .. ((counts[t.id] or 0) > 0 and string.format(' (%d)', counts[t.id]) or '') .. '###patab_' .. t.id
        if ui_imgui.BeginTabItem(label, nil, request == t.id and im.TabItemFlags_SetSelected or 0) then
          if t.title then ui_imgui.SeparatorText(L(t.title)) end
          draws[t.id]()
          ui_imgui.EndTabItem()
        end
      end
      ui_imgui.EndTabBar()
    end

    -- the copyright and the language, at the very bottom (labels in both languages)
    ui_imgui.Separator()
    im.TextColored(im.ImVec4(0.5, 0.5, 0.53, 1), string.format('Part Attacher %s (c) 2026 Kavencki. Visos teises saugomos.', S.version))
    ui_imgui.Text('Language / Kalba:')
    -- every language's own name, in its own font, four in a row
    local names = type(S.langDict.names) == 'table' and S.langDict.names or {}
    for i, code in ipairs(S.langCodes) do
      if (i - 1) % 4 ~= 0 then ui_imgui.SameLine() end
      local active = S.lang == code
      if active then
        im.PushStyleColor2(im.Col_Button, im.ImVec4(S.accent[1], S.accent[2], S.accent[3], 0.88))
        im.PushStyleColor2(im.Col_Text, im.ImVec4(1, 1, 1, 1))
      end
      local pushed = S.pushLangFont(code)
      local clicked = ui_imgui.SmallButton((names[code] or code) .. '##lang_' .. code)
      if pushed then ui_imgui.PopFont() end
      if active then im.PopStyleColor(2) end
      if clicked and not active then S.setLanguage(code) end
    end
    -- the UI size (text and buttons of this window, its lists and tooltips), set on letting go
    S.uiScalePtr = S.uiScalePtr or im.FloatPtr(S.uiScale)
    im.PushItemWidth(S.px(170))
    im.SliderFloat('UI dydis##uiscale', S.uiScalePtr, 0.8, 2, 'x%.2f')
    im.PopItemWidth()
    if im.IsItemDeactivatedAfterEdit() then S.setUiScale(S.uiScalePtr[0]) end
    if im.IsItemHovered() then im.SetTooltip('Lango raidziu ir mygtuku dydis (pritaikoma paleidus slankikli).') end
    ui_imgui.SameLine()
    if ui_imgui.SmallButton('x1##uiscale1') then S.setUiScale(1, true) end
  end
  -- the UI size: ImGui's font scale (the game's own base times ours) only while this window (and its
  -- popups / tooltips) is built. A font pushed by name makes ImGui take it (GetFont can't be called
  -- from Lua); popping it after the base scale is back restores it for the game's other windows.
  -- All of it in a pcall: the scale, the font and the theme always come back
  local io = ui_imgui.GetIO()
  local base = S.baseFontScale()
  local scaled = math.abs(S.uiScale - 1) > 1e-3
  local pushedFont = false
  local okW, errW = pcall(function()
    if scaled then ui_imgui.ImGuiIO_FontGlobalScale(io, base * S.uiScale) end
    pushedFont = S.pushLangFont(S.lang) or (scaled and S.pushFontByName('opensans_regular'))
    -- "###" keeps the window id the same whatever the title says. A Lua error in the content must not
    -- leave the window open or the theme pushed (ImGui's stacks would be out of balance)
    if im.Begin('Part Attacher by Kavencki - Giedrius P.###partAttacherWindow', showWindow) then
      local ok, err = pcall(content)
      -- shown in the window too (S.drawModProblems), not only in the log
      if not ok then S.windowErr = {text = tostring(err), at = os.clock()} end
      if not ok and err ~= S.lastWindowError then
        S.lastWindowError = err
        log('E', logTag, 'window: ' .. tostring(err))
      end
    end
    im.End()
  end)
  if scaled then ui_imgui.ImGuiIO_FontGlobalScale(io, base) end
  if pushedFont then ui_imgui.PopFont() end
  im.PopStyleVar(pushedVars)
  im.PopStyleColor(pushedColors)
  if not okW and errW ~= S.lastWindowError then
    S.lastWindowError = errW
    log('E', logTag, 'window: ' .. tostring(errW))
  end
end

-- the game's own ImGui font scale (its editor's UI scale, 1 without it)
S.baseFontScale = function()
  local s = type(ui_imgui.uiscale) == 'table' and tonumber(ui_imgui.uiscale[0]) or 1
  if not s or s ~= s or s < 0.3 or s > 4 then s = 1 end
  return s
end

-- a font scale left wrong (an error in a window before it was set back) makes every ImGui text of
-- the game huge or tiny: back to the game's own one
S.checkFontScale = function()
  local io = ui_imgui.GetIO()
  local fs = tonumber(io.FontGlobalScale)
  if not fs or fs ~= fs or fs < 0.3 or fs > 4 then
    ui_imgui.ImGuiIO_FontGlobalScale(io, S.baseFontScale())
    log('W', logTag, 'ImGui font scale was ' .. tostring(fs) .. ', set back to ' .. tostring(S.baseFontScale()))
  end
end

--------------------------------------------------------------------------------
-- update loop
--------------------------------------------------------------------------------

local function updateEntry(e, dt)
  local ghost = getVeh(e.id)
  if not ghost then entries[e.id] = nil return end
  local target = getVeh(e.targetId)
  e.stateTimer = (e.stateTimer or 0) + dt

  if e.state == 'loading' then
    local res = initEntry(e, ghost)
    if res == 'empty' and e.stateTimer < 3 then
      return -- physics may not be up yet
    elseif res == 'empty' then
      msg('Si detale neturi savo mazgu (nodes) - ji tik vizuali ir negali buti atskira. Pasirink kita.', 8)
      deleteEntry(e)
    elseif res then
      if e.placeOnRoof then
        putOnRoof(e)
        e.placeOnRoof = nil
      end
      e.state = 'ready'
      -- its cut is made after this frame's loop over the previews (it builds the preview again)
      if e.pendingCut then
        S.cutQueue = S.cutQueue or {}
        S.cutQueue[#S.cutQueue + 1] = e.id
      end
    elseif e.stateTimer > 15 then
      msg('Detale nepasikrove.', 6)
      deleteEntry(e)
    end
    return
  end

  if target and getVData(e.targetId) ~= e.targetVData then
    if target:getNodeCount() == 0 or not getVData(e.targetId) then return end -- still respawning
    if not setupTarget(e, target) then return end
  end
  if e.hold and target and e.tA then holdGhost(e, ghost, target) end
end

--------------------------------------------------------------------------------
-- other mods' errors: the game calls every extension's hook one after another with nothing between
-- them, so one mod's error stops all the rest - a car that never loads (Hands on the Wheel 0.4.1's
-- onJbeamLoadingPhase2 asked for a file its zip lacks: every spawn failed, the car came as an
-- empty shell and nothing of this mod worked on it), a game that forgets a deleted car (a screen
-- dimmer's onVehicleDestroyed), windows that skip frames (onUpdate). Each other mod's function for
-- these hooks (a mod's zip, not the game's own files) gets a guard: its error is caught, the game
-- goes on, and the player is told which mod it was (once; the window lists them).
--------------------------------------------------------------------------------
S.guardHooks = {'onJbeamLoadingPhase2', 'onVehicleDestroyed', 'onVehicleSpawned', 'onVehicleResetted', 'onVehicleSwitched', 'onUpdate'}
S.guardWrappers = setmetatable({}, {__mode = 'k'}) -- the guards (never guarded again)
S.guardSeen = setmetatable({}, {__mode = 'k'}) -- function -> its mod, or false (the game's own, an unpacked folder)
S.brokenMods = {} -- zip -> {title, zip, hooks = {hook = true}, err, count}
S.guardTimer = 0

-- the mod a game file is in: {name, zip, title, file} (a mod's zip, or a folder in mods/unpacked),
-- or nil for the game's own files. Kept per file.
S.modFileCache = {}
S.modOfFile = function(file)
  if type(file) ~= 'string' or file == '' then return nil end
  local src = file:gsub('^[@=]', '')
  src = src:match('^%[string "(.-)"%]$') or src
  if src:sub(1, 1) ~= '/' then src = '/' .. src end
  local cached = S.modFileCache[src]
  if cached ~= nil then return cached or nil end
  local res = false
  pcall(function()
    local mm = rawget(_G, 'core_modmanager')
    if type(mm) == 'table' and type(mm.getModForFilename) == 'function' then
      local name, mod = mm.getModForFilename(src)
      if name then
        local zip = type(mod) == 'table' and type(mod.fullpath) == 'string' and mod.fullpath:match('([^/]+)$') or tostring(name)
        local title = type(mod) == 'table' and type(mod.modData) == 'table' and mod.modData.title
        res = {name = name, zip = zip, title = (type(title) == 'string' and title ~= '') and title or zip, file = src}
        return
      end
    end
    -- an unpacked mod (the game's mod manager knows only zips): by its folder
    local real = tostring(FS:getFileRealPath(src) or ''):gsub('\\', '/')
    local folder = real:match('/[Mm]ods/unpacked/([^/]+)/')
    if folder then
      res = {name = folder, zip = folder .. ' (unpacked)', title = folder, file = src}
      return
    end
    -- a zip the mod manager didn't match to its list (RoyalRenderings' F82 M4 zip with its
    -- sddf82 screenDimmer went unguarded): by the zip in its real path
    local zipPath = real:match('/[Mm]ods/(.-%.[Zz][Ii][Pp])')
    local zip = zipPath and zipPath:match('([^/]+)$')
    if zip then res = {name = zip, zip = zip, title = (zip:gsub('%.[Zz][Ii][Pp]$', '')), file = src} end
  end)
  S.modFileCache[src] = res
  return res or nil
end

-- the mod a function's file is in, or false (the game's own)
S.modOfFunction = function(fn)
  local seen = S.guardSeen[fn]
  if seen ~= nil then return seen end
  local res = false
  pcall(function() res = S.modOfFile(tostring(debug.getinfo(fn, 'S').source or '')) or false end)
  S.guardSeen[fn] = res
  return res
end

-- another mod failed (a guarded hook of it, or a part of it this mod can't read): logged and told
-- once per mod (and once more per other place); the window lists them (S.drawModProblems).
-- partName: a part of it that was skipped
S.noteBrokenMod = function(mod, hook, err, partName)
  local text = tostring(err):gsub('\n.*', '')
  local b = S.brokenMods[mod.zip]
  if not b then
    b = {title = mod.title, zip = mod.zip, hooks = {}, err = text, count = 0}
    S.brokenMods[mod.zip] = b
    log('W', logTag, string.format('another mod failed in %s: %s (%s, %s) - %s. Its error was caught so the game goes on.',
      hook, mod.title, mod.zip, tostring(mod.file), text))
    if partName then
      pcall(msg, string.format('Modo "%s" detale "%s" sugadinta (%s) - Part Attacher ja praleido. Jei kas truksta, isjunk ta moda.', mod.title, tostring(partName), hook), 12)
    else
      pcall(msg, string.format('Modas "%s" meta klaida (%s) - Part Attacher ja sugavo, kad zaidimas veiktu toliau. Jei kas neveikia, isjunk ta moda.', mod.title, hook), 12)
    end
  elseif not b.hooks[hook] then
    log('W', logTag, string.format('%s (%s) failed in %s too: %s', mod.title, mod.zip, hook, text))
  end
  b.hooks[hook] = true
  b.count = b.count + 1
end

-- a part this mod can't read (its error, or data written wrong): skipped; a mod's is named to the
-- player (S.noteBrokenMod), the game's own only logged
S.partProblemLogged = {}
S.notePartProblem = function(partName, file, err, what)
  local mod = S.modOfFile(file)
  if mod then
    S.noteBrokenMod(mod, what, string.format('%s (%s): %s', tostring(partName), tostring(file), tostring(err)), partName)
    return
  end
  local key = tostring(partName) .. '|' .. tostring(what)
  if not S.partProblemLogged[key] then
    S.partProblemLogged[key] = true
    log('W', logTag, string.format('%s: part %s (%s) skipped: %s', tostring(what), tostring(partName), tostring(file), tostring(err)))
  end
end

-- under the window's title: the other mods whose errors were caught (their names, the details on the
-- mouse), and a car that did not load (no points for 3 s: most likely another mod broke its loading)
S.drawModProblems = function(player)
  local red = im.ImVec4(1, 0.45, 0.3, 1)
  if next(S.brokenMods) ~= nil then
    local names, lines = {}, {L('Ju klaidas Part Attacher sugavo, kad zaidimas veiktu. Jei kas neveikia, isjunk juos ir paleisk zaidima is naujo.')}
    for _, b in pairs(S.brokenMods) do
      names[#names + 1] = b.title
      local hooks = {}
      for h, _ in pairs(b.hooks) do hooks[#hooks + 1] = h end
      lines[#lines + 1] = string.format('%s (%s) - %s: %s', b.title, b.zip, table.concat(hooks, ', '), b.err)
    end
    table.sort(names)
    -- mod names as they are: only the words around them translated
    ui_imgui.TextColored(red, S.esc(L(string.format('Klaidingi kiti modai: %s', table.concat(names, ', ')))))
    if im.IsItemHovered() then ui_imgui.SetTooltip(S.esc(table.concat(lines, '\n'))) end
  end
  -- an error in this window (the last 10 s): its mod when its file is another mod's, else this
  -- mod's own (to send to its author)
  local we = S.windowErr
  if we and os.clock() - we.at < 10 then
    local mod = S.modOfFile(we.text:match('%[string "(.-)"%]') or we.text:match('(lua/[%w_/%.%-]+%.lua)'))
    local own = mod and (mod.file or ''):find('partAttacher', 1, true)
    local line = we.text:gsub('\n.*', '')
    if mod and not own then
      ui_imgui.TextColored(red, S.esc(L(string.format('Klaida is modo "%s": %s', mod.title, line))))
    else
      ui_imgui.TextColored(red, S.esc(L(string.format('Part Attacher klaida: %s (atsiusk beamng.log autoriui)', line))))
    end
    if im.IsItemHovered() then ui_imgui.SetTooltip(S.esc(we.text)) end
  end
  local empty = player and (tonumber(player:getNodeCount()) or 0) < 3
  if not empty then
    S.noNodesSince = nil
  else
    S.noNodesSince = S.noNodesSince or os.clock()
    if os.clock() - S.noNodesSince > 3 then
      im.TextColored(red, 'Tavo masina neuzsikrove (be tasku) - ja greiciausiai sugadino kitas modas (ziurek beamng.log).')
    end
  end
end

-- every loaded extension's hook functions from a mod's zip get their guard (again every few
-- seconds: mods load later, or set new functions)
S.guardOtherMods = function()
  local okN, names = pcall(extensions.getLoadedExtensionsNames)
  if not okN or type(names) ~= 'table' then return 0 end
  local wrapped, touched = 0, {}
  for _, extName in ipairs(names) do
    local m = rawget(extensions, extName)
    if type(m) == 'table' and not rawequal(m, M) then
      for _, hook in ipairs(S.guardHooks) do
        local fn = rawget(m, hook)
        if type(fn) == 'function' and not S.guardWrappers[fn] then
          local mod = S.modOfFunction(fn)
          if mod then
            local orig = fn
            local guard = function(...)
              local ok, err = pcall(orig, ...)
              if not ok then S.noteBrokenMod(mod, hook, err) end
            end
            S.guardWrappers[guard] = true
            m[hook] = guard
            wrapped = wrapped + 1
            touched[hook] = true
          end
        end
      end
    end
  end
  -- the game keeps each hook's functions in a list: made again with the guards
  for hook, _ in pairs(touched) do pcall(extensions.hookUpdate, hook) end
  if wrapped > 0 then log('I', logTag, string.format('other mods: %d hook functions guarded (an error in one of them no longer stops the game)', wrapped)) end
  return wrapped
end

local function onUpdate(dtReal, dtSim, dtRaw)
  S.guardTimer = S.guardTimer - (tonumber(dtReal) or 0)
  if S.guardTimer <= 0 then
    S.guardTimer = 3
    local okG, errG = pcall(S.guardOtherMods)
    if not okG then log('E', logTag, 'guarding the other mods failed: ' .. tostring(errG)) end
  end
  for _, e in pairs(entries) do
    local ok, err = pcall(updateEntry, e, dtReal)
    if not ok then
      log('E', logTag, 'update failed for ghost #' .. tostring(e.id) .. ': ' .. tostring(err))
      e.hold = false
    end
  end
  local okQ, errQ = pcall(S.tickPendingCuts)
  if not okQ then log('E', logTag, 'cutting the mirrored copy failed: ' .. tostring(errQ)) end
  pcall(S.checkFontScale)
  pcall(S.tickUndo, dtReal)
  drawWindow()
  local okZ, errZ = pcall(S.gizmoFrame)
  if not okZ then
    log('E', logTag, 'gizmo: ' .. tostring(errZ))
    S.gizmoModePtr[0] = 0
    S.gizmo.drag = nil
    pcall(S.gizmoBlockGrab, false)
    msg('Gizmo isjungtas del klaidos - atsiusk beamng.log autoriui.', 8)
  end
  local okH, errH = pcall(S.tickHover, dtReal)
  if not okH then
    if not S.hoverErr then log('E', logTag, 'part picture: ' .. tostring(errH)) end
    S.hoverErr = true
    pcall(S.hoverStop)
  end
  local okK, errK = pcall(S.tickClassify)
  if not okK then
    log('E', logTag, 'part list check: ' .. tostring(errK))
    S.classify = nil
  end
  -- the search in all cars: its list read a few ms a frame
  if S.idx and not S.idx.done then
    local okI, errI = pcall(S.idxStep, 0.008)
    if not okI then
      log('E', logTag, 'search in all cars: ' .. tostring(errI))
      S.idx = nil
      S.allCarsPtr[0] = false
    end
  end
  local okB, errB = pcall(S.batchTick, dtReal)
  if not okB then
    log('E', logTag, 'part pictures: ' .. tostring(errB))
    pcall(S.batchStop)
  end
  local okC, errC = pcall(S.drawUiScaleConfirm, dtReal)
  if not okC then log('E', logTag, 'UI size window: ' .. tostring(errC)) end
end

--------------------------------------------------------------------------------
-- hooks
--------------------------------------------------------------------------------

-- car cutter (experimental). The models: a mesh across the cut plane is cut for real - the car's
-- Collada file is read, the mesh's triangles beyond the plane go, the ones across it are clipped,
-- and the cut mesh is written as a small Collada file next to the car's own (its spawn finds it
-- there). A mesh lives in the car's jbeam space (meshes bind to the nodes by position), moved by
-- its flexbody pos / scale and its node's matrix. Returns the text of that file, or nil and why.
-- a short name for a long key (cut mesh files and folders): djb2, 8 hex digits
S.shortHash = function(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
  return string.format('%08x', h)
end

-- the cut as a shape in the car's jbeam space: depth(p) > 0 inside what goes (about how far in),
-- < 0 in what stays; goes(p); tag (its files' folder); label (the log).
-- A plane: {y, keep = 'front' / 'rear'} - all beyond y goes. A hole: {shape = 'box' / 'sphere' /
-- 'cyl', cx, cy, cz (its centre), sx, sy, sz (a box's width, length, height), d (a sphere's or a
-- tube's diameter), len (a tube's length), axis ('x' across the car, 'y' along it, 'z' up)} - all
-- inside it goes, the rest of the car stays.
S.cutShapes = {box = true, sphere = true, cyl = true}

-- the car's cuts as a list: {cuts = {...}} since cuts add up; an older single cut is a list of one
S.cutList = function(cut)
  if type(cut) ~= 'table' then return {} end
  if type(cut.cuts) == 'table' then return cut.cuts end
  if S.cutShapes[cut.shape] or tonumber(cut.y) then
    local one = {}
    for k, v in pairs(cut) do
      if k ~= 'meshes' and k ~= 'meshDir' then one[k] = v end
    end
    return {one}
  end
  return {}
end

-- a cut of the car can take only the parts picked for it (section 7, "Tik pasirinktas detales"):
-- c.parts = their names (a point's / mesh's partOrigin); none = the whole car
S.cutHasParts = function(c) return type(c) == 'table' and type(c.parts) == 'table' and #c.parts > 0 end
S.cutApplies = function(c, part)
  if not S.cutHasParts(c) then return true end
  for _, p in ipairs(c.parts) do
    if p == part then return true end
  end
  return false
end
-- whether any of the car's cuts is for picked parts only
S.cutFiltered = function(cut)
  for _, c in ipairs(S.cutList(cut)) do
    if S.cutHasParts(c) then return true end
  end
  return false
end

-- all the cuts together: a point goes when any of them takes it (depth: the deepest one, so the
-- distance to the nearest cut surface outside them all). One cut is just that cut. part: only the
-- cuts that take that part (nil: all of them, whatever they take); nil when none does
S.makeCutter = function(cut, part)
  local list = {}
  for _, c in ipairs(S.cutList(cut)) do
    local one = (part == nil or S.cutApplies(c, part)) and S.makeOneCutter(c)
    if one then list[#list + 1] = one end
  end
  if #list == 0 then return nil end
  if #list == 1 then return list[1] end
  local labels = {}
  for _, c in ipairs(list) do labels[#labels + 1] = c.label end
  local key = table.concat(labels, ' + ')
  local depth = function(p)
    local m = -math.huge
    for _, c in ipairs(list) do
      local d = c.depth(p)
      if d > m then m = d end
    end
    return m
  end
  -- several surfaces: an edge's crossing is found by halving, as for a round shape
  return {kind = 'multi', curved = true, depth = depth, goes = function(p) return depth(p) > 0 end,
    tag = 'multi_' .. S.shortHash(key), label = key, count = #list}
end

-- a cut's turn, in degrees about the car's axes: rz about the vertical (z), rx tilts it forward /
-- back (about x, across the car), ry leans it to a side (about y, along the car). Applied as
-- z * x * y. nil when it isn't turned. rotate(v): a vector of the shape's own space into the car's;
-- unrotate(v): back (the matrix is a pure turn, so its transpose).
S.cutRotation = function(rx, ry, rz)
  local a, b, g = math.rad(tonumber(rx) or 0), math.rad(tonumber(ry) or 0), math.rad(tonumber(rz) or 0)
  if math.abs(a) + math.abs(b) + math.abs(g) < 1e-6 then return nil end
  local ca, sa, cb, sb, cg, sg = math.cos(a), math.sin(a), math.cos(b), math.sin(b), math.cos(g), math.sin(g)
  local Rx = {{1, 0, 0}, {0, ca, -sa}, {0, sa, ca}}
  local Ry = {{cb, 0, sb}, {0, 1, 0}, {-sb, 0, cb}}
  local Rz = {{cg, -sg, 0}, {sg, cg, 0}, {0, 0, 1}}
  local function mul(A, B)
    local C = {{0, 0, 0}, {0, 0, 0}, {0, 0, 0}}
    for i = 1, 3 do
      for j = 1, 3 do C[i][j] = A[i][1] * B[1][j] + A[i][2] * B[2][j] + A[i][3] * B[3][j] end
    end
    return C
  end
  local M = mul(Rz, mul(Rx, Ry))
  return {
    rotate = function(v)
      return vec3(M[1][1] * v.x + M[1][2] * v.y + M[1][3] * v.z, M[2][1] * v.x + M[2][2] * v.y + M[2][3] * v.z,
        M[3][1] * v.x + M[3][2] * v.y + M[3][3] * v.z)
    end,
    unrotate = function(v)
      return vec3(M[1][1] * v.x + M[2][1] * v.y + M[3][1] * v.z, M[1][2] * v.x + M[2][2] * v.y + M[3][2] * v.z,
        M[1][3] * v.x + M[2][3] * v.y + M[3][3] * v.z)
    end,
  }
end

S.makeOneCutter = function(cut)
  if type(cut) ~= 'table' then return nil end
  local num = function(v, def) return tonumber(v) or def end
  local rot = S.cutRotation(cut.rx, cut.ry, cut.rz)
  local turn = rot and string.format(' turned %.1f %.1f %.1f', num(cut.rx, 0), num(cut.ry, 0), num(cut.rz, 0)) or ''
  if S.cutShapes[cut.shape] then
    local c = vec3(num(cut.cx, 0), num(cut.cy, 0), num(cut.cz, 0))
    -- a point in the shape's own (unturned) space, around its centre
    local function own(p)
      local d = p - c
      if rot then d = rot.unrotate(d) end
      return d
    end
    local depth, key
    if cut.shape == 'box' then
      local hx, hy, hz = math.max(0.02, num(cut.sx, 0.5)) / 2, math.max(0.02, num(cut.sy, 0.5)) / 2, math.max(0.02, num(cut.sz, 0.5)) / 2
      depth = function(p)
        local d = own(p)
        return math.min(hx - math.abs(d.x), hy - math.abs(d.y), hz - math.abs(d.z))
      end
      key = string.format('box %.3f %.3f %.3f', hx * 2, hy * 2, hz * 2)
    elseif cut.shape == 'sphere' then
      local r = math.max(0.02, num(cut.d, 0.5)) / 2
      depth = function(p) return r - (p - c):length() end
      key = string.format('sphere %.3f', r * 2)
      turn = '' -- a ball turned is the same ball
    else
      local r, h = math.max(0.02, num(cut.d, 0.5)) / 2, math.max(0.02, num(cut.len, 3)) / 2
      local axis = (cut.axis == 'y' or cut.axis == 'z') and cut.axis or 'x'
      depth = function(p)
        local d = own(p)
        local a, q1, q2
        if axis == 'x' then a, q1, q2 = d.x, d.y, d.z elseif axis == 'y' then a, q1, q2 = d.y, d.x, d.z else a, q1, q2 = d.z, d.x, d.y end
        return math.min(r - math.sqrt(q1 * q1 + q2 * q2), h - math.abs(a))
      end
      key = string.format('cyl %s %.3f %.3f', axis, r * 2, h * 2)
    end
    key = string.format('%s at %.3f %.3f %.3f%s', key, c.x, c.y, c.z, turn)
    return {kind = cut.shape, curved = cut.shape ~= 'box', center = c, rot = cut.shape ~= 'sphere' and rot or nil, depth = depth,
      goes = function(p) return depth(p) > 0 end, tag = cut.shape .. '_' .. S.shortHash(key), label = key}
  end
  local y0 = tonumber(cut.y)
  if not y0 then return nil end
  local keepFront = cut.keep ~= 'rear'
  -- jbeam: -Y is the front
  if rot then
    -- a turned plane: through its pivot (the car's middle at y0), facing its turned normal
    local p0 = vec3(num(cut.cx, 0), y0, num(cut.cz, 0))
    local n = rot.rotate(vec3(0, keepFront and 1 or -1, 0))
    local depth = function(p) return (p - p0):dot(n) end
    local label = string.format('beyond the plane at y %.2f%s (keeps the %s)', y0, turn, keepFront and 'front' or 'rear')
    return {kind = 'tplane', y0 = y0, keepFront = keepFront, depth = depth, goes = function(p) return depth(p) > 0 end,
      tag = 'tplane_' .. S.shortHash(label .. string.format(' pivot %.3f %.3f', p0.x, p0.z)), label = label}
  end
  local depth = function(p) if keepFront then return p.y - y0 end return y0 - p.y end
  return {kind = 'plane', y0 = y0, keepFront = keepFront, depth = depth, goes = function(p) return depth(p) > 0 end,
    tag = string.format('%s%d', keepFront and 'f' or 'r', math.floor(y0 * 1000 + 0.5)):gsub('%-', 'm'),
    label = string.format('beyond y %.2f (keeps the %s)', y0, keepFront and 'front' or 'rear')}
end

-- the fields the game's cargo / occupant system (lua/vehicle/extensions/gameplayInterfaceModules/
-- interactCargoContainers.lua) evaluates at runtime on nodes and beams of a cargoGroup
S.cargoFunctionKeys = {beamSpringFunction = true, beamLimitSpringFunction = true, beamLimitDampFunction = true,
  beamDampFunction = true, nodeWeightFunction = true, beamStrengthFunction = true, beamDeformFunction = true,
  beamShortBoundFunction = true, beamLongBoundFunction = true, beamPrecompressionFunction = true}

S.cutMeshPrefix = 'partattacherexp_cut_' -- the first version wrote its cut meshes into the car's folder under this name
S.cutMeshRoot = '/settings/partAttacher/cutmeshes/'

-- where a mesh's geometry starts in a model file: the node named as the mesh points at it
-- (<instance_geometry url="#id">) - the ETK's node "etk800_body" uses a geometry called "Mesh" -
-- else a geometry of the mesh's name
S.findDaeGeometry = function(text, mesh)
  local esc = mesh:gsub('%p', '%%%0')
  local ns = text:find('<node id="[^"]*" name="' .. esc .. '"')
  if ns then
    local ne = text:find('</node>', ns, true)
    local url = text:sub(ns, ne or (ns + 4000)):match('<instance_geometry url="#([^"]+)"')
    if url then
      local gs = text:find('<geometry id="' .. url:gsub('%p', '%%%0') .. '"')
      if gs then return gs end
    end
  end
  return text:find('<geometry id="[^"]*" name="' .. esc .. '">')
end

-- cutter: S.makeCutter's; xf: the flexbody's {pos = {x, y, z}, scale = {x, y, z}} (mesh -> jbeam)
S.cutDaeMesh = function(text, mesh, newName, cutter, xf)
  local esc = mesh:gsub('%p', '%%%0')
  local gs = S.findDaeGeometry(text, mesh)
  if not gs then return nil, 'no geometry' end
  local ge = text:find('</geometry>', gs, true)
  if not ge then return nil, 'broken geometry' end
  local geom = text:sub(gs, ge + 10)
  -- the node that places the mesh: its matrix and its materials
  local matrix, bind = '1 0 0 0 0 1 0 0 0 0 1 0 0 0 0 1', nil
  local ns = text:find('<node id="[^"]*" name="' .. esc .. '"')
  if ns then
    local ne = text:find('</node>', ns, true)
    local node = ne and text:sub(ns, ne) or ''
    matrix = node:match('<matrix[^>]*>([^<]*)</matrix>') or matrix
    bind = node:match('<bind_material>.-</bind_material>')
  end
  local m = {}
  for v in matrix:gmatch('%S+') do m[#m + 1] = tonumber(v) or 0 end
  if #m < 12 then m = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0} end

  local sources = {}
  for src in geom:gmatch('<source .-</source>') do
    local id = src:match('<source id="([^"]*)"')
    local arr = src:match('<float_array id="[^"]*" count="%d+">([^<]*)</float_array>')
    if id and arr then
      local values = {}
      for v in arr:gmatch('%S+') do values[#values + 1] = tonumber(v) or 0 end
      sources[id] = {id = id, text = src, values = values, stride = tonumber(src:match('stride="(%d+)"')) or 1}
    end
  end
  local vertsId, vertsBody = geom:match('<vertices id="([^"]*)">(.-)</vertices>')
  local vertSources, posSource = {}, nil
  for sem, srcId in (vertsBody or ''):gmatch('<input semantic="(%w+)" source="#([^"]*)"') do
    if sources[srcId] then vertSources[#vertSources + 1] = {sem = sem, src = sources[srcId]} end
    if sem == 'POSITION' then posSource = sources[srcId] end
  end
  if not (vertsId and posSource) then return nil, 'no positions' end

  local function countOf(s) return math.floor(#s.values / s.stride) end
  -- a new corner between two old ones: every source read at that offset gets the blended value
  local function lerpIndex(group, i, j, t)
    local idx = 0
    for _, g in ipairs(group) do idx = math.max(idx, countOf(g.src)) end
    for _, g in ipairs(group) do
      local s, st = g.src, g.src.stride
      while countOf(s) < idx do
        for _ = 1, st do s.values[#s.values + 1] = 0 end
      end
      local base = #s.values
      for c = 1, st do
        local a, b = s.values[i * st + c] or 0, s.values[j * st + c] or 0
        s.values[base + c] = a + (b - a) * t
      end
      if g.sem == 'NORMAL' and st == 3 then
        local x, y, z = s.values[base + 1], s.values[base + 2], s.values[base + 3]
        local l = math.sqrt(x * x + y * y + z * z)
        if l > 1e-9 then s.values[base + 1], s.values[base + 2], s.values[base + 3] = x / l, y / l, z / l end
      end
    end
    return idx
  end
  -- a vertex in the car's jbeam space, and how far it lies inside what goes (> 0: it goes)
  local pv = posSource.values
  local P, Sc = xf.pos, xf.scale
  local function posOf(i)
    local x, y, z = pv[i * 3 + 1] or 0, pv[i * 3 + 2] or 0, pv[i * 3 + 3] or 0
    return vec3((m[1] * x + m[2] * y + m[3] * z + m[4]) * Sc[1] + P[1],
      (m[5] * x + m[6] * y + m[7] * z + m[8]) * Sc[2] + P[2],
      (m[9] * x + m[10] * y + m[11] * z + m[12]) * Sc[3] + P[3])
  end
  local function side(i) return cutter.depth(posOf(i)) end
  -- where an edge from a kept corner (da <= 0) to a gone one crosses the cut: straight for a plane
  -- or a box face, found by halving for a round shape (its surface is not straight between them)
  local function crossing(ia, ib, da, db)
    local t = da / (da - db)
    if not cutter.curved then return t end
    local pa, pb = posOf(ia), posOf(ib)
    local lo, hi = 0, 1
    for _ = 1, 12 do
      t = (lo + hi) * 0.5
      if cutter.depth(pa + (pb - pa) * t) > 0 then hi = t else lo = t end
    end
    return (lo + hi) * 0.5
  end

  local prims, materials, total, changed = {}, {}, 0, 0
  for _, kind in ipairs({'triangles', 'polylist'}) do
    for attrs, body in geom:gmatch('<' .. kind .. '([^>]*)>(.-)</' .. kind .. '>') do
      local material = attrs:match('material="([^"]*)"') or ''
      local inputs, tags, maxOff, vOff = {}, {}, 0, nil
      for tag in body:gmatch('<input [^>]*/>') do
        local inp = {sem = tag:match('semantic="(%w+)"'), srcId = tag:match('source="#([^"]*)"'), off = tonumber(tag:match('offset="(%d+)"')) or 0}
        inputs[#inputs + 1] = inp
        tags[#tags + 1] = tag
        maxOff = math.max(maxOff, inp.off)
        if inp.sem == 'VERTEX' then vOff = inp.off end
      end
      if vOff then
        local stride = maxOff + 1
        local groups = {}
        for _, inp in ipairs(inputs) do
          groups[inp.off] = groups[inp.off] or {}
          if inp.sem == 'VERTEX' then
            for _, vs in ipairs(vertSources) do table.insert(groups[inp.off], vs) end
          elseif sources[inp.srcId] then
            table.insert(groups[inp.off], {sem = inp.sem, src = sources[inp.srcId]})
          end
        end
        local vcount
        local vc = body:match('<vcount>([^<]*)</vcount>')
        if vc then
          vcount = {}
          for v in vc:gmatch('%d+') do vcount[#vcount + 1] = tonumber(v) end
        end
        local p = {}
        for v in (body:match('<p>([^<]*)</p>') or ''):gmatch('%d+') do p[#p + 1] = tonumber(v) end
        local out, tris, at = {}, 0, 1
        local polys = vcount and #vcount or math.floor(#p / (3 * stride))
        for poly = 1, polys do
          local n = vcount and vcount[poly] or 3
          local corners, inside, outside = {}, 0, 0
          for c = 1, n do
            local idx = {}
            for o = 0, stride - 1 do idx[o] = p[at + o] or 0 end
            at = at + stride
            local d = side(idx[vOff])
            corners[c] = {idx = idx, d = d}
            if d <= 0 then inside = inside + 1 else outside = outside + 1 end
          end
          local keep = corners
          if outside > 0 then changed = changed + 1 end
          if outside == n then
            keep = {}
          elseif outside > 0 then
            -- Sutherland-Hodgman against the plane
            keep = {}
            for c = 1, n do
              local a, b = corners[c], corners[c % n + 1]
              local ain, bin = a.d <= 0, b.d <= 0
              if ain then keep[#keep + 1] = a end
              if ain ~= bin then
                -- t from the kept corner's side, along a -> b
                local t
                if ain then t = crossing(a.idx[vOff], b.idx[vOff], a.d, b.d)
                else t = 1 - crossing(b.idx[vOff], a.idx[vOff], b.d, a.d) end
                local idx = {}
                for o = 0, stride - 1 do
                  if a.idx[o] == b.idx[o] or not groups[o] then idx[o] = a.idx[o]
                  else idx[o] = lerpIndex(groups[o], a.idx[o], b.idx[o], t) end
                end
                keep[#keep + 1] = {idx = idx, d = 0}
              end
            end
          end
          for k = 2, #keep - 1 do
            for _, c in ipairs({keep[1], keep[k], keep[k + 1]}) do
              for o = 0, stride - 1 do out[#out + 1] = c.idx[o] end
            end
            tris = tris + 1
          end
        end
        if tris > 0 then
          prims[#prims + 1] = string.format('<triangles material="%s" count="%d">%s<p>%s</p></triangles>', material, tris, table.concat(tags), table.concat(out, ' '))
          materials[material] = true
          total = total + tris
        end
      end
    end
  end
  if total == 0 then return nil, 'empty' end
  -- no triangle reaches the cut (a hole beside this mesh): the mesh stays as it is
  if changed == 0 then return nil, 'untouched' end

  local parts = {}
  for _, s in pairs(sources) do
    local nums = {}
    for i, v in ipairs(s.values) do nums[i] = string.format('%.6g', v) end
    local count = #s.values
    local txt = s.text:gsub('(<float_array id="[^"]*" count=")%d+(">)[^<]*(</float_array>)', function(a, b, c) return a .. count .. b .. table.concat(nums, ' ') .. c end)
    txt = txt:gsub('(<accessor [^>]*count=")%d+(")', function(a, b) return a .. math.floor(count / s.stride) .. b end)
    parts[#parts + 1] = txt
  end
  if not bind then
    local list = {}
    for mat, _ in pairs(materials) do list[#list + 1] = string.format('<instance_material symbol="%s" target="#%s"/>', mat, mat) end
    bind = '<bind_material><technique_common>' .. table.concat(list) .. '</technique_common></bind_material>'
  end
  local function block(tag)
    return text:match('<' .. tag .. '>.-</' .. tag .. '>') or ''
  end
  return table.concat({
    '<?xml version="1.0" encoding="utf-8"?>\n',
    '<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">\n',
    block('asset'), '\n', block('library_effects'), '\n', block('library_images'), '\n', block('library_materials'), '\n',
    '<library_geometries><geometry id="', newName, '-mesh" name="', newName, '"><mesh>\n',
    table.concat(parts, '\n'), '\n<vertices id="', vertsId, '">', vertsBody, '</vertices>\n', table.concat(prims, '\n'),
    '\n</mesh></geometry></library_geometries>\n',
    '<library_visual_scenes><visual_scene id="Scene" name="Scene"><node id="', newName, '" name="', newName, '" type="NODE">',
    '<matrix sid="transform">', matrix, '</matrix><instance_geometry url="#', newName, '-mesh" name="', newName, '">', bind,
    '</instance_geometry></node></visual_scene></library_visual_scenes>\n',
    '<scene><instance_visual_scene url="#Scene"/></scene>\n</COLLADA>\n',
  })
end

-- the meshes of the car (the spawned one) across a cut at jbeam y0, cut and written once (a file
-- per mesh and cut position, reused after that). Returns {original mesh = cut mesh name, or false
-- when nothing of it stays} and a summary.
-- cut: the car's cuts ({cuts = ...}) when some take picked parts only - a mesh is then cut by the
-- cuts that take its own part (none: it stays whole)
S.buildCutMeshes = function(veh, cutter, cut)
  local vd = getVData(veh:getID())
  if not (vd and type(vd.flexbodies) == 'table' and type(vd.nodes) == 'table') then return {}, 'no vehicle data' end
  local function own(cid)
    local nd = vd.nodes[cid]
    local name = type(nd) == 'table' and nd.name
    return nd ~= nil and not (type(name) == 'string' and (name:find('^upa%d+_') or name:find('^ups%w+_')))
  end
  local filtered = cut ~= nil and S.cutFiltered(cut)
  local partCutters = {}
  local wanted, order = {}, {}
  for _, fb in pairs(vd.flexbodies) do
    -- the jbeam name: the game may rename a loaded mesh (originalMesh), a cut keeps it in upaOrigMesh
    local mesh = type(fb) == 'table' and (fb.upaOrigMesh or fb.originalMesh or fb.mesh)
    local nodes = type(fb) == 'table' and (fb.upaGroupNodes or fb._group_nodes)
    local fbCutter = cutter
    if filtered and type(fb) == 'table' then
      local key = tostring(fb.partOrigin)
      if partCutters[key] == nil then partCutters[key] = S.makeCutter(cut, fb.partOrigin or '') or false end
      fbCutter = partCutters[key] or nil
    end
    if fbCutter and type(mesh) == 'string' and type(nodes) == 'table' and not wanted[mesh] then
      -- a mesh to cut: some of its nodes go, not all. A hole can be smaller than the gaps between a
      -- panel's nodes (a 30 cm hole in a door with no node inside it): for a hole, a mesh with a node
      -- within 40 cm of it is cut too (S.cutDaeMesh finds whether its triangles really cross it)
      local ownCount, beyondCount, nearCount = 0, 0, 0
      for _, cid in ipairs(nodes) do
        if own(cid) then
          ownCount = ownCount + 1
          local d = fbCutter.depth(vec3(veh:getInitialNodePosition(cid)))
          if d > 0 then beyondCount = beyondCount + 1 end
          if d > -0.4 then nearCount = nearCount + 1 end
        end
      end
      local crosses = beyondCount > 0 or (fbCutter.kind ~= 'plane' and nearCount > 0)
      local r = type(fb.rot) == 'table' and fb.rot or {}
      local rotated = math.abs(tonumber(r.x) or 0) + math.abs(tonumber(r.y) or 0) + math.abs(tonumber(r.z) or 0) > 0.01
      if crosses and beyondCount < ownCount and not rotated then
        local pos, scale = type(fb.pos) == 'table' and fb.pos or {}, type(fb.scale) == 'table' and fb.scale or {}
        local function sc(v) v = tonumber(v) or 1 return math.abs(v) > 1e-6 and v or 1 end
        wanted[mesh] = {pos = {tonumber(pos.x) or 0, tonumber(pos.y) or 0, tonumber(pos.z) or 0}, scale = {sc(scale.x), sc(scale.y), sc(scale.z)},
          cutter = fbCutter}
        order[#order + 1] = mesh
      end
    end
  end
  if #order == 0 then return {}, 'no mesh crosses the cut' end

  local dir = type(vd.vehicleDirectory) == 'string' and vd.vehicleDirectory or ('/vehicles/' .. tostring(veh.jbeam) .. '/')
  if dir:sub(-1) ~= '/' then dir = dir .. '/' end
  local model = dir:match('/vehicles/([^/]+)/') or tostring(veh.jbeam)
  -- the models are in the car's own folder and in the shared folders the game loaded for it (an
  -- ETK's body is in /vehicles/common/etk/): the car's own first, then shared folders named like
  -- the car, then the rest of them (at most 300 of those files are read)
  local dirs = {dir}
  for _, d in ipairs(type(vd.directoriesLoaded) == 'table' and vd.directoriesLoaded or {}) do
    if type(d) == 'string' and d ~= dir and not d:find(S.cutMeshRoot, 1, true) then dirs[#dirs + 1] = d end
  end
  local stem = (model:match('^(%a+)') or model):lower()
  local files, seenFile = {}, {}
  for _, d in ipairs(dirs) do
    for _, f in ipairs(FS:findFiles(d, '*.dae', -1, true, false) or {}) do
      if not seenFile[f] then
        seenFile[f] = true
        files[#files + 1] = f
      end
    end
  end
  local function rank(p)
    if p:sub(1, #dir) == dir then return 0 end
    if p:lower():find('/' .. stem, 1, true) then return 1 end
    return 2
  end
  -- within each: the folder's own files before its sub folders (a 3-wheel or trailer variant may
  -- name a mesh alike)
  local function depth(p) return select(2, p:gsub('/', '')) end
  table.sort(files, function(a, b)
    local ra, rb = rank(a), rank(b)
    if ra ~= rb then return ra < rb end
    if depth(a) ~= depth(b) then return depth(a) < depth(b) end
    return a < b
  end)
  -- the cut meshes go to a folder of their own per car and cut, outside the car's folder: a new
  -- mesh file in a vehicle's own folder makes the game reload that vehicle a second later (in
  -- whatever pose it is then - a cut half tipped onto its cut end spawned into the ground and blew
  -- up). The car finds them through that folder added to its search path (S.applyCut).
  local outDir = S.cutMeshRoot .. model .. '/' .. cutter.tag .. '/'
  local result, made, reused, empty, left, untouched = {}, 0, 0, 0, #order, 0
  local farRead = 0
  for _, path in ipairs(files) do
    if left == 0 then break end
    if rank(path) == 2 then
      farRead = farRead + 1
      if farRead > 300 then break end
    end
    if not path:find(S.cutMeshPrefix, 1, true) then
      local text = readFile(path)
      for _, mesh in ipairs(order) do
        local w = wanted[mesh]
        if type(text) == 'string' and not w.done and S.findDaeGeometry(text, mesh) then
          w.done, left = true, left - 1
          -- the file name: the cut as seen in the mesh's own space (one mesh file may serve several
          -- flexbodies placed apart)
          local tag
          local mc = w.cutter or cutter
          if mc.kind == 'plane' then
            local plane = (mc.y0 - w.pos[2]) / w.scale[2]
            tag = string.format('%s%d', mc.keepFront and 'f' or 'r', math.floor(plane * 1000 + 0.5)):gsub('%-', 'm')
          else
            tag = mc.kind .. '_' .. S.shortHash(mc.label .. string.format(' pos %.4f %.4f %.4f scale %.4f %.4f %.4f',
              w.pos[1], w.pos[2], w.pos[3], w.scale[1], w.scale[2], w.scale[3]))
          end
          local newName = mesh .. '_upacut_' .. tag
          local outPath = outDir .. newName .. '.dae'
          if FS:fileExists(outPath) then
            result[mesh] = newName
            reused = reused + 1
          else
            local okC, dae, why = pcall(S.cutDaeMesh, text, mesh, newName, mc, w)
            if okC and dae then
              if not FS:directoryExists(outDir) then FS:directoryCreate(outDir, true) end
              writeFile(outPath, dae)
              if FS:fileExists(outPath) then
                result[mesh] = newName
                made = made + 1
              else
                log('W', logTag, 'car cutter: could not write ' .. outPath)
              end
            elseif okC and why == 'empty' then
              result[mesh] = false
              empty = empty + 1
            elseif okC and why == 'untouched' then
              untouched = untouched + 1
            else
              log('W', logTag, string.format('car cutter: mesh %s not cut (%s)', mesh, tostring(okC and why or dae)))
            end
          end
        end
      end
      text = nil
    end
  end
  return result, string.format('%d meshes at the cut: %d cut now, %d reused, %d fully beyond, %d not reached, %d not found in %s (cut meshes in %s)',
    #order, made, reused, empty, untouched, left, table.concat(dirs, ' '), outDir), outDir
end

-- The structure: the car's own nodes beyond the plane leave it. The node and wheel lists must stay
-- gap-free, so those nodes stay as light holders (no collision, 0.1 kg: too light to be welded to)
-- that ride along on soft beams; their own beams stop pulling, their triangles stop colliding, their
-- wheels go. A mesh across the cut is swapped for its cut version (S.buildCutMeshes) bound to the
-- kept nodes only; one not cut stays whole, carried by the holders, unless it is mostly beyond.
-- Added parts and swapped suspensions are not the car's own: they stay wherever they are.

-- an added part cut in its preview (S.cutPreview): its points and wheels its preview lost (by name,
-- ex.cut.gone / ex.cut.wheels) become holders, its meshes across the cut their cut versions
S.applyPartCut = function(vehicle, i, ex, marker)
  local prefix = 'upa' .. i .. '_'
  local gone, wheels = {}, {}
  for _, name in ipairs(ex.cut.gone) do gone[prefix .. name] = true end
  for _, pair in ipairs(type(ex.cut.wheels) == 'table' and ex.cut.wheels or {}) do wheels[pair] = true end
  local function own(n) return type(n.name) == 'string' and n.name:sub(1, #prefix) == prefix end
  local function bare(n) return n.name:sub(#prefix + 1) end
  return S.applyCut(vehicle, ex.cut, marker, {
    own = own,
    goneNode = function(n) return gone[n.name] == true end,
    wheelGoes = function(n1, n2) return wheels[bare(n1) .. '|' .. bare(n2)] == true end,
  })
end

-- the points and wheels a cut takes off a preview (a vehicle of its own: its own space is the part's),
-- by name: {gone = node names, wheels = "hub1|hub2" pairs}, as S.applyCut would take them
S.cutGoneNames = function(veh, cutter)
  local vd = getVData(veh:getID())
  if not (vd and type(vd.nodes) == 'table') then return nil end
  local wheelGone, wheels = {}, {}
  for k, w in pairs(type(vd.wheels) == 'table' and vd.wheels or {}) do
    local n1 = type(w) == 'table' and vd.nodes[w.node1]
    local n2 = type(w) == 'table' and vd.nodes[w.node2]
    if n1 and n2 and n1.pos and n2.pos and type(n1.name) == 'string' and type(n2.name) == 'string'
      and cutter.goes((vec3(n1.pos) + vec3(n2.pos)) * 0.5) then
      wheelGone[k] = true
      wheels[#wheels + 1] = n1.name .. '|' .. n2.name
    end
  end
  local gone = {}
  for _, n in pairs(vd.nodes) do
    if type(n) == 'table' and type(n.name) == 'string' and n.pos then
      local out
      if n.wheelID ~= nil and type(vd.wheels) == 'table' and vd.wheels[n.wheelID] then out = wheelGone[n.wheelID] == true
      else out = cutter.goes(vec3(n.pos)) end
      if out then gone[#gone + 1] = n.name end
    end
  end
  return {gone = gone, wheels = wheels}
end

-- opts (an added part cut in its preview, S.cutPreview): own(n) - its nodes only; goneNode(n) /
-- wheelGoes(n1, n2) - what goes, by the names its preview lost (its nodes sit elsewhere in the car
-- than in the preview); the car's reference nodes and the car's own meshes stay out of it
S.applyCut = function(vehicle, cut, marker, opts)
  opts = opts or {}
  local cutter = S.makeCutter(cut)
  if not cutter or type(vehicle.nodes) ~= 'table' then return 'no cut position' end
  local depth = cutter.depth
  -- the folder holding this cut's meshes, on the search path the meshes are looked up in
  if type(cut.meshDir) == 'string' and type(vehicle.directoriesLoaded) == 'table' then
    local have = false
    for _, d in ipairs(vehicle.directoriesLoaded) do
      if d == cut.meshDir then have = true end
    end
    if not have then table.insert(vehicle.directoriesLoaded, cut.meshDir) end
  end
  local beyond = cutter.goes
  local swapPrefixes = {}
  for kind, _ in pairs(type(marker.partSwaps) == 'table' and marker.partSwaps or {}) do swapPrefixes[#swapPrefixes + 1] = partSwapPrefix(kind) end
  local ownNode = opts.own or function(n)
    if type(n.name) ~= 'string' then return true end
    if n.name:find('^upa%d+_') then return false end
    if type(n.partOrigin) == 'string' and n.partOrigin:sub(1, 9) == 'upa_swap_' then return false end
    for _, p in ipairs(swapPrefixes) do
      if n.name:sub(1, #p) == p then return false end
    end
    return true
  end
  -- cuts for picked parts only: a point (a wheel by its hub's first point, a mesh by its own part)
  -- goes only by the cuts that take its part
  local filtered = not opts.goneNode and S.cutFiltered(cut)
  local partCutters = {}
  local function cutterOf(part)
    if not filtered then return cutter end
    local key = tostring(part)
    if partCutters[key] == nil then partCutters[key] = S.makeCutter(cut, part or '') or false end
    return partCutters[key] or nil
  end
  local function goesFor(n, p)
    local c = cutterOf(n.partOrigin)
    return c ~= nil and c.goes(p)
  end
  local nodeGoes = opts.goneNode or function(n) return goesFor(n, n.pos) end
  local wheelGoes = opts.wheelGoes or function(n1, n2) return goesFor(n1, (n1.pos + n2.pos) * 0.5) end
  local defaultMass = tonumber(type(vehicle.options) == 'table' and vehicle.options.nodeWeight) or 25

  -- a wheel goes (or stays) whole, by its hub's side: a cut through a tyre keeps the tyre round
  local wheels = type(vehicle.wheels) == 'table' and vehicle.wheels or {}
  local wheelCount = tableSizeC(wheels)
  local wheelGone, wheelsGone = {}, 0
  for k = 0, wheelCount - 1 do
    local w = wheels[k]
    local n1 = type(w) == 'table' and vehicle.nodes[w.node1]
    local n2 = type(w) == 'table' and vehicle.nodes[w.node2]
    if n1 and n2 and ownNode(n1) and ownNode(n2) and wheelGoes(n1, n2) then
      wheelGone[k] = true
      wheelsGone = wheelsGone + 1
    end
  end
  local removed, removedCount, keptCount = {}, 0, 0
  for cid, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.pos and ownNode(n) then
      local gone
      if n.wheelID ~= nil and wheels[n.wheelID] then gone = wheelGone[n.wheelID] == true else gone = nodeGoes(n) end
      if gone then
        removed[cid] = n
        removedCount = removedCount + 1
      else
        keptCount = keptCount + 1
      end
    end
  end
  if removedCount == 0 then return 'nothing of the car is beyond the cut' end
  if keptCount == 0 then return 'nothing of the car would stay' end
  -- a kept node whose beams all went beyond the cut would hang free (fall, fly off): a holder too
  local tied = {}
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and b.id1 ~= b.id2 and not removed[b.id1] and not removed[b.id2] then
      tied[b.id1], tied[b.id2] = true, true
    end
  end
  local orphans = 0
  for cid, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.pos and not removed[cid] and not tied[cid] and ownNode(n) and n.wheelID == nil then
      removed[cid] = n
      removedCount, keptCount, orphans = removedCount + 1, keptCount - 1, orphans + 1
    end
  end

  -- the kept nodes at the cut the holders hang on: within 50 cm of the plane, at least 24 (the
  -- holders' load spreads over them). 1 kg or more on a car; a light part's points (a fender's or a
  -- spoiler's 0.3 - 0.8 kg) are all under that, and its cut was dropped ("too few nodes stay at the
  -- cut": the preview listed the cut and stayed whole) - there half of its heaviest point does (the
  -- holder beams are sized to the node's mass)
  local heaviest = 0
  for cid, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.pos and not removed[cid] and ownNode(n) and n.wheelID == nil then
      heaviest = math.max(heaviest, tonumber(n.nodeWeight) or defaultMass)
    end
  end
  local minAnchor = math.min(1, 0.5 * heaviest)
  local kept = {}
  for cid, n in pairs(vehicle.nodes) do
    if type(n) == 'table' and n.pos and not removed[cid] and ownNode(n) and n.wheelID == nil
      and (tonumber(n.nodeWeight) or defaultMass) >= minAnchor then
      kept[#kept + 1] = n
    end
  end
  -- how far each kept node is from the cut (the plane, or a hole's surface; an added part's: from
  -- its nearest point that went)
  local dist = {}
  for _, n in ipairs(kept) do
    if opts.goneNode then
      local best = math.huge
      for _, r in pairs(removed) do
        local d = r.pos:distance(n.pos)
        if d < best then best = d end
      end
      dist[n] = best
    else
      dist[n] = math.abs(depth(n.pos))
    end
  end
  table.sort(kept, function(a, b) return dist[a] < dist[b] end)
  local anchors = {}
  for _, n in ipairs(kept) do
    if dist[n] > 0.5 and #anchors >= 24 then break end
    anchors[#anchors + 1] = n
  end
  if #anchors < 3 then return 'too few nodes stay at the cut' end

  -- a kept wheel pushes its brake and drive torque on nodes of its own (nodeArm, torqueArm,
  -- torqueArm2, torqueCoupling - often at the suspension's top mount): one the cut took (a hole
  -- through a shock tower) is a 0.1 kg holder then, and the parking brake's torque on it blew the
  -- car up at once. Each such reference moves to the nearest kept node of 1 kg or more.
  local function nearestHeavy(pos)
    local best, bestD
    for _, n in ipairs(kept) do
      local d = n.pos:distance(pos)
      if not bestD or d < bestD then best, bestD = n, d end
    end
    return best
  end
  local torqueKeys = {'nodeArm', 'torqueArm', 'torqueArm2', 'torqueCoupling', 'torqueCouple'}
  local torqueMoved = {}
  local function repoint(w, label)
    for _, key in ipairs(torqueKeys) do
      local cid = tonumber(w[key])
      if cid and removed[cid] and vehicle.nodes[cid] then
        local pick = nearestHeavy(vehicle.nodes[cid].pos)
        if pick then
          torqueMoved[#torqueMoved + 1] = string.format('%s %s %s->%s', label, key, tostring(vehicle.nodes[cid].name), tostring(pick.name))
          w[key] = pick.cid
        end
      end
    end
  end
  for k = 0, wheelCount - 1 do
    local w = wheels[k]
    if type(w) == 'table' and not wheelGone[k] then repoint(w, tostring(w.name)) end
  end
  for _, r in pairs(type(vehicle.rotators) == 'table' and vehicle.rotators or {}) do
    if type(r) == 'table' and not (removed[r.node1] or removed[r.node2]) then repoint(r, 'rotator ' .. tostring(r.name)) end
  end
  if #torqueMoved > 0 then
    log('I', logTag, string.format('car cutter: %d wheel torque points were cut off, moved to kept nodes: %s', #torqueMoved, table.concat(torqueMoved, ', ')))
  end

  -- beams, triangles, torsion bars, rails and props on the removed side. A beam can't be deleted
  -- (beam ids must stay gap-free) and the physics never sees a beam type "broken" (setBeam takes
  -- the spring and damping whatever the type): a plain beam with no spring and no damping pulls on
  -- nothing. Bounded / pressured / anisotropic beams act through their own limits, so they become plain.
  local NONCOLLIDABLE = 2
  local beamsCut = 0
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and (removed[b.id1] or removed[b.id2]) then
      b.beamType = 0
      b.beamSpring, b.beamDamp = 0, 0
      b.beamStrength, b.beamDeform = math.huge, math.huge
      b.beamPrecompression, b.beamPrecompressionTime, b.precompressionRange = 1, nil, nil
      b.breakGroup, b.deformGroup, b.wheelID, b.deformationTriggerRatio = nil, nil, nil, nil
      b.beamLimitSpring, b.beamLimitDamp, b.springExpansion, b.dampExpansion = nil, nil, nil, nil
      -- out of the game's cargo / occupant system (interactCargoContainers): it sets a passenger's
      -- or a load's beams again from these functions at runtime - a cut-off occupant's beams got
      -- their 25-400 kN/m springs and damping back on 0.1 kg holders, half a second after the
      -- spawn, and blew the car up
      b.cargoGroup = nil
      for key, _ in pairs(S.cargoFunctionKeys) do b[key] = nil end
      beamsCut = beamsCut + 1
    end
  end
  -- for the load log: what the cut took, and the car's points left hanging on one beam or none
  -- (a blow-up right after a cut starts at one of them, or at a holder)
  pcall(function()
    local names = {}
    for _, n in pairs(removed) do
      if #names < 40 then names[#names + 1] = tostring(n.name) end
    end
    table.sort(names)
    local stiff = {}
    for _, b in pairs(vehicle.beams or {}) do
      if type(b) == 'table' and (tonumber(b.beamSpring) or 0) > 0 and not removed[b.id1] and not removed[b.id2] then
        stiff[b.id1] = (stiff[b.id1] or 0) + 1
        stiff[b.id2] = (stiff[b.id2] or 0) + 1
      end
    end
    local loose = {}
    for cid, n in pairs(vehicle.nodes) do
      if type(n) == 'table' and not removed[cid] and ownNode(n) and n.wheelID == nil and (stiff[cid] or 0) <= 1 then
        loose[#loose + 1] = string.format('%s (%d, %.1f kg)', tostring(n.name), stiff[cid] or 0, tonumber(n.nodeWeight) or defaultMass)
      end
    end
    table.sort(loose)
    log('I', logTag, string.format('car cutter: cut out %s%s', table.concat(names, ' '), removedCount > #names and string.format(' ... (%d in all)', removedCount) or ''))
    log(#loose > 0 and 'W' or 'I', logTag, string.format('car cutter: %d kept points on one beam or none%s', #loose,
      #loose > 0 and (': ' .. table.concat(loose, ', ', 1, math.min(30, #loose))) or ''))
  end)
  for _, t in pairs(vehicle.triangles or {}) do
    if type(t) == 'table' and (removed[t.id1] or removed[t.id2] or removed[t.id3]) then
      t.triangleType = NONCOLLIDABLE
      t.pressureGroup, t.breakGroup = nil, nil
      t.dragCoef, t.liftCoef = 0, 0
    end
  end
  for _, sec in ipairs({'torsionbars', 'torsionHydros'}) do
    for _, tb in pairs(type(vehicle[sec]) == 'table' and vehicle[sec] or {}) do
      if type(tb) == 'table' and (removed[tb.id1] or removed[tb.id2] or removed[tb.id3] or removed[tb.id4]) then
        tb.spring, tb.spring2, tb.damp, tb.damp2 = 0, 0, 0, 0
        tb.precompressionTime, tb.precompressionAngle = nil, 0
      end
    end
  end
  -- a rail with any of its points cut goes whole: a hole takes points out of its middle, and the
  -- rest joined end to end would jump across the hole, yanking a slide node there off its track
  local railsGone, slidesGone = 0, 0
  for name, rail in pairs(type(vehicle.rails) == 'table' and vehicle.rails or {}) do
    local links = type(rail) == 'table' and rail['links:']
    if type(links) == 'table' then
      for _, cid in ipairs(links) do
        if removed[cid] then
          vehicle.rails[name] = nil
          railsGone = railsGone + 1
          break
        end
      end
    end
  end
  for k, sn in pairs(type(vehicle.slidenodes) == 'table' and vehicle.slidenodes or {}) do
    if type(sn) == 'table' and (removed[sn.id] or (type(sn.railName) == 'string' and not (type(vehicle.rails) == 'table' and vehicle.rails[sn.railName]))) then
      vehicle.slidenodes[k] = nil
      slidesGone = slidesGone + 1
    end
  end
  local propsGone = 0
  for k, p in pairs(type(vehicle.props) == 'table' and vehicle.props or {}) do
    if type(p) == 'table' and (removed[tonumber(p.idRef)] or removed[tonumber(p.idX)] or removed[tonumber(p.idY)]) then
      vehicle.props[k] = nil
      propsGone = propsGone + 1
    end
  end
  -- meshes: one fully beyond the cut goes; one across it becomes its cut version (S.buildCutMeshes),
  -- bound to the kept nodes only; one that could not be cut stays whole on the holders, unless most
  -- of it is beyond (then it goes too). The original name and nodes stay on the flexbody, so the
  -- next cut starts from the whole mesh again.
  local cutMeshes = type(cut.meshes) == 'table' and cut.meshes or {}
  local dropShare = math.max(0.3, math.min(1, tonumber(cut.dropShare) or 0.6))
  local meshesGone, meshesCut = 0, 0
  for _, fb in pairs(type(vehicle.flexbodies) == 'table' and vehicle.flexbodies or {}) do
    local nodes = type(fb) == 'table' and fb._group_nodes
    -- an added part's cut: only its own meshes (the car may have a mesh of the same name)
    if type(nodes) == 'table' and opts.own then
      local mine = false
      for _, cid in ipairs(nodes) do
        local nd = vehicle.nodes[cid]
        if type(nd) == 'table' and opts.own(nd) then mine = true break end
      end
      if not mine then nodes = nil end
    end
    if type(nodes) == 'table' and #nodes > 0 then
      local keptNodes = {}
      for _, cid in ipairs(nodes) do
        if not removed[cid] then keptNodes[#keptNodes + 1] = cid end
      end
      local cutNodes = #nodes - #keptNodes
      -- (a mesh of a part no cut takes is not swapped for a cut one: another part's mesh of that name was)
      local swap = cutterOf(fb.partOrigin) and cutMeshes[fb.mesh] or nil
      -- a hole can cut a mesh none of whose nodes go (its triangles cross it between them)
      if cutNodes > 0 or type(swap) == 'string' then
        fb.upaGroupNodes = nodes
        -- with fewer than 4 nodes left a mesh can't bind ("VY node not found"): it goes
        if #keptNodes < 4 or swap == false or (type(swap) ~= 'string' and cutNodes >= dropShare * #nodes) then
          fb._group_nodes = {}
          meshesGone = meshesGone + 1
        elseif type(swap) == 'string' then
          fb.upaOrigMesh, fb.mesh = fb.mesh, swap
          fb._group_nodes = keptNodes
          meshesCut = meshesCut + 1
        end
      end
    end
  end

  -- the wheel list without the gone wheels (the physics wants it gap-free), renumbered
  if wheelsGone > 0 then
    local remap, newWheels, nextId = {}, {}, 0
    for k = 0, wheelCount - 1 do
      local w = wheels[k]
      if w and not wheelGone[k] then
        remap[k] = nextId
        w.cid = nextId
        newWheels[nextId] = w
        nextId = nextId + 1
      end
    end
    vehicle.wheels = newWheels
    if type(vehicle.maxIDs) == 'table' then vehicle.maxIDs.wheels = nextId end
    for _, n in pairs(vehicle.nodes) do
      if type(n) == 'table' and n.wheelID ~= nil then
        n.wheelID = remap[n.wheelID]
        if n.wheelID == nil then n.pairedNode, n.pairedNode2 = nil, nil end
      end
    end
    for _, b in pairs(vehicle.beams or {}) do
      if type(b) == 'table' and b.wheelID ~= nil then b.wheelID = remap[b.wheelID] end
    end
    if not opts.own then S.cutWheelsGone = true end -- (the car's own driven wheels)
  end

  -- an engine (or motor) whose torque reaction nodes were cut off pushes on kept nodes at the cut
  local trn = {anchors[1].cid, anchors[math.max(2, math.floor(#anchors / 2))].cid, anchors[#anchors].cid}
  for _, section in pairs(vehicle) do
    if type(section) == 'table' and type(section.torqueReactionNodes_nodes) == 'table' then
      for _, cid in pairs(section.torqueReactionNodes_nodes) do
        if removed[cid] then
          section.torqueReactionNodes_nodes = {trn[1], trn[2], trn[3]}
          break
        end
      end
    end
  end

  -- the vehicle's reference nodes (its orientation, the cameras) must be kept nodes
  local refs = type(vehicle.refNodes) == 'table' and vehicle.refNodes[0]
  if type(refs) == 'table' and not opts.goneNode then
    local function nearestKept(pos, notCid)
      local best, bestD
      for _, n in ipairs(kept) do
        local d = n.pos:distance(pos)
        if n.cid ~= notCid and (not bestD or d < bestD) then best, bestD = n, d end
      end
      return best
    end
    -- ref -> back / left / up give the car its axes (direction, camera): a node standing in for a
    -- cut one must lie the same way from the new ref, or the axes fold and turn NaN. When any of
    -- them is cut off (or the ref is close to the cut), the set moves 0.6 m into the kept part.
    local refNode = vehicle.nodes[refs.ref]
    -- (cuts for picked parts only: only when one of them went - the rest of the car is whole there)
    if refNode and (removed[refs.ref] or removed[refs.back] or removed[refs.left] or removed[refs.up]
      or (not filtered and math.abs(depth(refNode.pos)) < 0.5)) then
      local origin = refNode.pos
      local spot
      if math.abs(depth(origin)) >= 0.6 and not beyond(origin) then
        spot = vec3(origin)
      elseif cutter.kind == 'plane' then
        spot = vec3(origin.x, cutter.y0 + (cutter.keepFront and -0.6 or 0.6), origin.z)
      else
        -- out of the hole: the kept node nearest the old ref that is 0.6 m or more from the hole
        local bestD
        for _, k in ipairs(kept) do
          if depth(k.pos) <= -0.6 then
            local d = k.pos:distance(origin)
            if not bestD or d < bestD then spot, bestD = vec3(k.pos), d end
          end
        end
        spot = spot or vec3(origin)
      end
      local newRef = nearestKept(spot)
      if newRef then
        local picked = {[newRef.cid] = true}
        for _, key in ipairs({'back', 'left', 'up'}) do
          local n = vehicle.nodes[refs[key]]
          if refs[key] == refs.ref then
            refs[key] = newRef.cid
          elseif n then
            local dir = (n.pos - origin)
            local want = math.max(0.3, math.min(1.0, dir:length()))
            dir = dir:normalized()
            -- the kept node best along that direction, 15 cm to 1.5 m away
            local best, bestScore
            for _, k in ipairs(kept) do
              if not picked[k.cid] then
                local off = k.pos - newRef.pos
                local len = off:length()
                if len >= 0.15 and len <= 1.5 then
                  local score = off:dot(dir) / len - 0.2 * math.abs(len - want)
                  if not bestScore or score > bestScore then best, bestScore = k, score end
                end
              end
            end
            if best and bestScore > 0.5 then
              refs[key] = best.cid
              picked[best.cid] = true
            end
          end
        end
        refs.ref = newRef.cid
        local function nodeName(cid) return tostring(vehicle.nodes[cid] and vehicle.nodes[cid].name or cid) end
        log('I', logTag, string.format('car cutter: reference nodes now ref %s, back %s, left %s, up %s',
          nodeName(refs.ref), nodeName(refs.back), nodeName(refs.left), nodeName(refs.up)))
      end
    end
    for key, cid in pairs(refs) do
      if type(cid) == 'number' and removed[cid] then
        local pick = nearestKept(removed[cid].pos)
        if pick then refs[key] = pick.cid end
      end
    end
  end

  -- the holders: light, no collision, riding along where they are on 3 soft beams each to nodes at
  -- the cut (no mesh is bent: a cut mesh doesn't use them, an uncut one stays whole on them)
  local holderMass = 0.1
  local links, perAnchor = {}, {}
  for cid, n in pairs(removed) do
    n.collision, n.selfCollision, n.staticCollision = false, false, false
    n.nodeWeight = holderMass
    n.couplerTag, n.tag, n.fixed = nil, nil, nil
    n.chemEnergy, n.flashPoint, n.isExhaust = nil, nil, nil
    -- the cargo / occupant system would set its mass again (nodeWeightFunction)
    n.cargoGroup = nil
    for key, _ in pairs(S.cargoFunctionKeys) do n[key] = nil end
    n.upaCut = true
    -- of the 8 nearest nodes at the cut, the 3 least loaded so far: the load spreads out
    local near = {}
    for _, a in ipairs(anchors) do
      local d = a.pos:distance(n.pos)
      if d >= 0.05 then near[#near + 1] = {n = a, d = d} end
    end
    table.sort(near, function(a, b) return a.d < b.d end)
    for m = #near, 9, -1 do near[m] = nil end
    table.sort(near, function(a, b)
      local la, lb = perAnchor[a.n.cid] or 0, perAnchor[b.n.cid] or 0
      if la ~= lb then return la < lb end
      return a.d < b.d
    end)
    for m = 1, math.min(3, #near) do
      local a = near[m].n
      links[#links + 1] = {cid = cid, holder = n, anchor = a}
      perAnchor[a.cid] = (perAnchor[a.cid] or 0) + 1
    end
  end
  -- soft, damped holder beams (a stiff light node rings): 3000 N/m, up to 15 Ns/m (0.1 kg on 3 of
  -- them: damping * dt / mass ~ 0.2). Many holders share a node at the cut, so what they add must
  -- also suit that node's mass at the 2 kHz step (omega * dt ~ 1.25, damping * dt / mass ~ 0.3 at most)
  local existing = {}
  for cid, _ in pairs(perAnchor) do existing[cid] = 0 end
  for _, b in pairs(vehicle.beams or {}) do
    local s = type(b) == 'table' and tonumber(b.beamSpring)
    if s and s > 0 and s < 1e9 then
      if existing[b.id1] then existing[b.id1] = existing[b.id1] + s end
      if existing[b.id2] then existing[b.id2] = existing[b.id2] + s end
    end
  end
  local omega2 = 2500 * 2500
  local anchorSpring, anchorDamp = {}, {}
  for cid, count in pairs(perAnchor) do
    local mass = math.max(0.5, tonumber(vehicle.nodes[cid].nodeWeight) or defaultMass)
    local budget = math.max(mass * omega2 - existing[cid], 0.2 * mass * omega2)
    anchorSpring[cid] = math.min(3000, budget / count)
    anchorDamp[cid] = math.min(15, 0.3 * mass / 0.0005 / count)
  end
  local holderBeams = 0
  for _, l in ipairs(links) do
    local bcid = vehicle.maxIDs.beams or 0
    vehicle.maxIDs.beams = bcid + 1
    vehicle.beams[bcid] = {
      cid = bcid, id1 = l.cid, id2 = l.anchor.cid, beamType = 0,
      beamSpring = anchorSpring[l.anchor.cid], beamDamp = anchorDamp[l.anchor.cid],
      beamDeform = math.huge, beamStrength = math.huge,
      partOrigin = l.holder.partOrigin,
    }
    holderBeams = holderBeams + 1
  end

  return string.format('%d nodes of the car %s (%d left without beams) are holders now, %d beams let go, %d wheels and %d props taken off, %d rails and %d slide nodes gone, %d meshes cut, %d meshes gone, %d holder beams (%d kept nodes at the cut)',
    removedCount, (cutter.kind == 'plane' or cutter.kind == 'tplane') and cutter.label or cutter.kind == 'multi' and ('cut by ' .. cutter.count .. ' cuts: ' .. cutter.label) or ('inside the hole ' .. cutter.label), orphans, beamsCut, wheelsGone, propsGone, railsGone, slidesGone, meshesCut, meshesGone, holderBeams, #anchors)
end

-- runs inside the jbeam loader for every vehicle
local function onJbeamLoadingPhase2(loadingProgress, objID, vehicle, unifyJournal, vehicleConfig, vars)
  if type(vehicle) ~= 'table' or type(vehicleConfig) ~= 'table' then return end
  local marker = vehicleConfig.partAttacher
  if type(marker) ~= 'table' then return end
  -- the Weight tab: how much lighter this vehicle's added / swapped parts are (S.lightenAdded)
  S.curAddedFactor = S.massFactorOf(marker.addedMassCut, S.addedMassCutDefault, 60)

  -- the donors' glowMap entries their parts' meshes need (else e.g. a brake disc has no texture)
  local okG, errG = pcall(S.addDonorGlowMaps, vehicle, marker)
  if not okG then log('E', logTag, 'adding the donor glow maps failed: ' .. tostring(errG)) end
  -- the donor liveries picked for a preview or for added parts
  local okS, errS = pcall(S.applyPartSkins, vehicle, marker)
  if not okS then log('E', logTag, 'putting the donor liveries on failed: ' .. tostring(errS)) end

  -- a slidenode on a rail the vehicle doesn't have would get rail id -1 and blow the physics up (a
  -- donor part's rail lives on the donor's frame; a preview has no frame at all)
  local lostRails = 0
  for k, sn in pairs(type(vehicle.slidenodes) == 'table' and vehicle.slidenodes or {}) do
    if type(sn) == 'table' and type(sn.railName) == 'string' and not (type(vehicle.rails) == 'table' and vehicle.rails[sn.railName]) then
      vehicle.slidenodes[k] = nil
      lostRails = lostRails + 1
    end
  end
  if lostRails > 0 and not marker.ghost then log('W', logTag, string.format('%d slidenodes on rails the vehicle does not have left out', lostRails)) end

  -- car cutter first: the parts and swaps welded below must not hang on what the cut takes off
  S.cutWheelsGone = nil
  if type(marker.cut) == 'table' and not marker.ghost then
    local okC, resC = pcall(S.applyCut, vehicle, marker.cut, marker)
    log(okC and 'I' or 'E', logTag, 'car cutter: ' .. tostring(resC))
  end
  -- a preview cut in section 2 (S.cutPreview): the whole preview is the part
  if marker.ghost and type(marker.partCut) == 'table' then
    local okC, resC = pcall(S.applyCut, vehicle, marker.partCut, marker)
    log(okC and 'I' or 'E', logTag, 'part cutter (preview): ' .. tostring(resC))
    -- a cut that didn't happen is said on screen too (the list showed it, the part stayed whole)
    S.partCutWhy = S.partCutWhy or {
      ['nothing of the car is beyond the cut'] = 'Pjuvis nepasiekia ne vieno detales tasko - padidink skyle arba pastumk pjuvi.',
      ['nothing of the car would stay'] = 'Pjuvis nupjautu visa detale - nieko neliktu. Pastumk pjuvi.',
      ['too few nodes stay at the cut'] = 'Prie pjuvio lieka per mazai detales tasku - pastumk pjuvi.',
      ['no cut position'] = 'Pjuvio vieta nezinoma - pjauk dar karta.',
    }
    local why = okC and S.partCutWhy[tostring(resC)] or (not okC and 'Detales pjovimas nepavyko - atsiusk beamng.log autoriui.')
    if why then msg(string.format('Detale nenupjauta: %s', why), 8) end
  end
  -- an added part cut in its preview: the points its preview lost go, before anything is mounted
  -- on it (or it on the car)
  if type(marker.extraParts) == 'table' and not marker.ghost then
    for i, ex in ipairs(marker.extraParts) do
      if type(ex) == 'table' and type(ex.cut) == 'table' and type(ex.cut.gone) == 'table' then
        local okC, resC = pcall(S.applyPartCut, vehicle, i, ex, marker)
        log(okC and 'I' or 'E', logTag, string.format('part cutter: extra part %d (%s): %s', i, tostring(ex.part), tostring(resC)))
      end
    end
  end

  -- ghost preview: collides with nothing but the ground
  if marker.ghost then
    -- a preview is only a picture: a gearbox alone has a torque converter / clutch without an engine
    -- in front of it, its powertrain fails and the vehicle Lua dies (the preview never shows)
    if not marker.keepPowertrain then
      vehicle.powertrain = nil
      -- only its HTML gauge screens stay (else their screen shows "no texture"); they need no
      -- engine, their data modules stay out. Not in a part picture's ghost (marker.hover): a live
      -- HTML screen in the picture's own render view hung the graphics card (D3D12 device removed)
      vehicle.controller = (not marker.hover) and S.previewScreens(vehicle) or nil
      -- the electrics formulas too: a light bar's lights read values its (now missing) controller
      -- sets ("electrics.lightbar_R1 * ..."), the nil throws and the game disables the preview
      for _, e in ipairs({vehicle.electrics, type(vehicle.components) == 'table' and vehicle.components.electrics or nil}) do
        if type(e) == 'table' then e.customValues = nil end
      end
    end
    for _, n in pairs(vehicle.nodes or {}) do
      if type(n) == 'table' then
        n.collision = false
        n.staticCollision = true
        n.selfCollision = false
      end
    end
    for _, t in pairs(vehicle.triangles or {}) do
      if type(t) == 'table' then t.triangleType = 'NONCOLLIDABLE' end
    end
    -- a part picture's ghost (S.hoverSpawn): every node fixed, it hangs in the air where it spawned
    if marker.hover then
      for _, n in pairs(vehicle.nodes or {}) do
        if type(n) == 'table' then
          n.fixed = true
          n.staticCollision = false
        end
      end
    end
    -- suspension preview: every node glued to its 6 nearest, so arms and wheels hold still
    if marker.rigid and type(vehicle.nodes) == 'table' and type(vehicle.maxIDs) == 'table' then
      vehicle.beams = vehicle.beams or {}
      local list = {}
      for cid, n in pairs(vehicle.nodes) do
        if type(n) == 'table' and n.pos then list[#list + 1] = {cid = cid, pos = n.pos} end
      end
      local seen, glued = {}, 0
      for i, a in ipairs(list) do
        local near = {}
        for j, b in ipairs(list) do
          if j ~= i then
            local d = a.pos:distance(b.pos)
            if d > 0.01 then near[#near + 1] = {j = j, d = d} end
          end
        end
        table.sort(near, function(x, y) return x.d < y.d end)
        for m = 1, math.min(6, #near) do
          local j = near[m].j
          local key = math.min(i, j) .. ':' .. math.max(i, j)
          if not seen[key] then
            seen[key] = true
            -- soft enough for the lighter end (tyre nodes weigh a few hundred grams)
            local na, nb = vehicle.nodes[a.cid], vehicle.nodes[list[j].cid]
            local mass = math.max(0.1, math.min(tonumber(na.nodeWeight) or 5, tonumber(nb.nodeWeight) or 5))
            local bcid = vehicle.maxIDs.beams or 0
            vehicle.maxIDs.beams = bcid + 1
            vehicle.beams[bcid] = {cid = bcid, id1 = a.cid, id2 = list[j].cid, beamType = 0,
              beamSpring = math.min(300000, 100000 * mass), beamDamp = math.min(20, 15 * mass),
              beamDeform = math.huge, beamStrength = math.huge}
            glued = glued + 1
          end
        end
      end
      -- controllers (bypass shocks...) look for beams that hang on the missing frame
      vehicle.controller = nil
      log('I', logTag, string.format('suspension preview: %d glue beams keep it rigid', glued))
    end
  end

  -- merged parts: weld them to the body
  if type(vehicle.nodes) ~= 'table' or type(vehicle.maxIDs) ~= 'table' then return end
  -- the Weight tab: the car's own parts lighter, before anything is welded on (welds fit the masses)
  if not marker.ghost then
    local okO, resO = pcall(S.lightenOwn, vehicle, marker)
    if not okO then log('E', logTag, 'lightening the vehicle\'s own parts failed: ' .. tostring(resO))
    elseif resO then log('I', logTag, resO) end
  end
  local function isExtraName(n) return type(n.name) == 'string' and n.name:find('^upa%d+_') ~= nil end
  -- nodes of a swapped suspension (its tree, imported points, virtual frame) are never "body" for
  -- something else: the rear frame was getting welded to the swapped front suspension
  local swapPrefixes = {}
  for kind, _ in pairs(type(marker.partSwaps) == 'table' and marker.partSwaps or {}) do
    swapPrefixes[#swapPrefixes + 1] = partSwapPrefix(kind)
  end
  local function inAnySwap(n)
    if type(n.partOrigin) == 'string' and n.partOrigin:sub(1, 9) == 'upa_swap_' then return true end
    if type(n.name) ~= 'string' then return false end
    for _, p in ipairs(swapPrefixes) do
      if n.name:sub(1, #p) == p then return true end
    end
    return false
  end
  -- ...but a swapped suspension's own frame is rigid on the body (its virtual frame corners, the
  -- donor frame points it brought, its hooks and rail mounts): an added part may hang on it where
  -- the car's body is out of reach - a fifth wheel on the semi frame of a swapped semi axle. Never
  -- on its moving parts (axles, arms, wheels) or its mesh-only points.
  local swapStructure, structureCount = {}, 0
  for kind, spec in pairs(type(marker.partSwaps) == 'table' and marker.partSwaps or {}) do
    if type(spec) == 'table' and type(spec.frameNames) == 'table' and #spec.frameNames > 0 then
      local p = partSwapPrefix(kind)
      local visual = {}
      for _, name in ipairs(spec.visualNames or {}) do visual[name] = true end
      for _, list in ipairs({spec.frameNames, spec.mountNames or {}, spec.hookNames or {}, type(S.railHooks) == 'table' and S.railHooks[kind] or {}}) do
        for _, name in ipairs(list) do
          if type(name) == 'string' and not visual[name] and not swapStructure[p .. name] then
            swapStructure[p .. name] = true
            structureCount = structureCount + 1
          end
        end
      end
    end
  end

  if type(marker.extraParts) == 'table' then
    -- a body swap first: the car's own hidden body must not count as the car a new part overlaps
    -- (S.unblockOverlaps would leave the new body without collisions)
    local okB, errB = pcall(S.hideOwnBody, vehicle, marker.extraParts)
    if not okB then log('E', logTag, 'hiding the car\'s own body failed: ' .. tostring(errB)) end
    if structureCount > 0 then
      log('I', logTag, string.format('added parts can hang on %d frame points of the swapped suspension too, where the car\'s body is out of reach', structureCount))
    end
    for i, ex in ipairs(marker.extraParts) do
      local prefix = 'upa' .. i .. '_'
      -- (not the points a cut made holders of: they only ride along)
      local function isPart(n) return type(n.name) == 'string' and n.name:sub(1, #prefix) == prefix and not n.upaCut end
      -- the car's body first (weldEachToNearest takes its chassis when in reach), then a swapped
      -- suspension's frame and the parts added with physics (a part on top of another added part)
      local function isBody(n)
        if not isExtraName(n) and not inAnySwap(n) then return true end
        if type(n.name) ~= 'string' then return false end
        if swapStructure[n.name] then return true end
        local j = tonumber(n.name:match('^upa(%d+)_'))
        local other = j and j ~= i and marker.extraParts[j]
        return type(other) == 'table' and not other.meshOnly and not other.dataOnly
      end
      local ok, res
      if ex.dataOnly then
        -- no model, no nodes (an air compressor): only its devices and data, nothing to weld
        ok = true
        log('I', logTag, string.format('extra part %d (%s): data only (no model, no nodes)', i, tostring(ex.part)))
      elseif ex.meshOnly then
        -- only a model: every point follows its 3 nearest body nodes softly, carries nothing
        local visualSet = {}
        for _, n in pairs(vehicle.nodes) do
          if type(n) == 'table' and isPart(n) then visualSet[n.name] = true end
        end
        ok, res = pcall(weldEachToNearest, vehicle, isPart, isBody, {strength = -1}, 3, 3.0, nil, visualSet)
      else
        -- with physics: on its own virtual mount, never on the car's nodes directly
        local okO, overlaps, freed = pcall(S.unblockOverlaps, vehicle, isPart)
        if okO and overlaps > 0 then
          log('I', logTag, string.format('extra part %d (%s): %d collision triangles sit in the car\'s body - they don\'t push it', i, tostring(ex.part), overlaps))
        end
        if okO and (tonumber(freed) or 0) > 0 then
          log('I', logTag, string.format('extra part %d (%s): %d of its points sit at the car\'s collision triangles - the car doesn\'t push them', i, tostring(ex.part), freed))
        end
        if not okO then log('E', logTag, 'extra part ' .. i .. ': checking overlaps failed: ' .. tostring(overlaps)) end
        -- a hitch (fifth wheel, pintle, tow hitch: nodes with a coupler tag) hangs on its mount
        -- points only, so its plate tilts / slides and its hook moves as on the donor. So does a
        -- front end (its parts where they were bolted to the donor's body): held whole, a crash
        -- could not bend its bumper, fenders or hood
        local isFront = type(ex.frontEnd) == 'table'
        local tags, seenTag, hooks = {}, {}, nil
        for _, n in pairs(vehicle.nodes) do
          if type(n) == 'table' and isPart(n) and type(n.couplerTag) == 'string' and n.couplerTag ~= '' and not seenTag[n.couplerTag] then
            seenTag[n.couplerTag] = true
            tags[#tags + 1] = n.couplerTag
          end
        end
        local mounts = type(S.extraMounts) == 'table' and S.extraMounts[i]
        if (#tags > 0 or isFront) and type(mounts) == 'table' then
          hooks = {}
          for _, n in pairs(vehicle.nodes) do
            if type(n) == 'table' and isPart(n) and mounts[n.name] then hooks[#hooks + 1] = n end
          end
          if #hooks < 3 then hooks = nil end
        end
        if #tags > 0 then
          log('I', logTag, string.format('extra part %d (%s): hitch %s, %s', i, tostring(ex.part), table.concat(tags, ', '),
            hooks and string.format('held at its %d mount points, its moving parts move', #hooks) or 'held rigidly (no mount points of its own found)'))
        end
        if isFront then
          log('I', logTag, string.format('extra part %d (%s of %s): %s', i, ex.frontEnd.body and 'body' or 'front end', tostring(ex.model),
            hooks and string.format('held at its %d mount points, the rest of it bends and breaks as on the donor', #hooks) or 'held rigidly (no mount points of its own found)'))
        end
        local loose, mass
        ok, res, loose, mass = pcall(S.mountExtra, vehicle, i, ex, isPart, isBody, hooks)
        if ok then
          log(loose > 0 and 'W' or 'I', logTag, string.format('extra part %d (%s): %.0f kg on a virtual mount of 8 points%s', i, tostring(ex.part), mass,
            loose > 0 and string.format(', %d of them found no car node within reach', loose) or ''))
          if mass > 0 and loose >= 8 then
            msg(string.format('%s niekur neprisitvirtino (per toli nuo masinos remo ir kebulo) - ji nukris. Perkelk ja arciau arba padidink "Maks. tarpas".', tostring(ex.part)), 10)
          end
          -- the points of its hidden downforce triangles: welded to the car's body (after the part
          -- got lighter, so the welds fit their masses)
          local okAe, resAe = pcall(S.weldAeroAnchors, vehicle, i, ex, isPart, isBody)
          if not okAe then log('E', logTag, 'extra part ' .. i .. ': welding its downforce points failed: ' .. tostring(resAe))
          elseif resAe then log('I', logTag, resAe) end
        end
      end
      if not ok then
        log('E', logTag, 'welding extra part failed: ' .. tostring(res))
      elseif res then
        log('I', logTag, string.format('extra part %d (%s): %d weld beams', i, tostring(ex.part), res))
      end
    end
    local okI, errI = pcall(S.connectIntakes, vehicle, marker.extraParts)
    if not okI then log('E', logTag, 'connecting air intakes failed: ' .. tostring(errI)) end
    local okD, errD = pcall(S.connectExtraDevices, vehicle)
    if not okD then log('E', logTag, 'connecting the devices of added parts failed: ' .. tostring(errD)) end
    local okX, errX = pcall(S.connectExtraExhausts, vehicle, marker.extraParts)
    if not okX then log('E', logTag, 'connecting the added exhausts failed: ' .. tostring(errX)) end
    local okP, errP = pcall(S.placeExtraProps, vehicle)
    if not okP then log('E', logTag, 'placing the props of added parts failed: ' .. tostring(errP)) end
  end

  -- logic engine swap (v3): only the data changes, the car's engine physics stay as they are
  local swap = marker.engineSwap
  if type(swap) == 'table' and (tonumber(swap.version) or 1) >= 3 then
    -- v3 overrides the data captured from the ghost; v4 builds it like a normal engine (nothing to do here)
    local ok, res = true, 'built from the donor tuning parts'
    if (tonumber(swap.version) or 1) == 3 then ok, res = pcall(applyEngineData, vehicle, swap.engineData) end
    log(ok and 'I' or 'E', logTag, string.format('engine logic swap %s: data %s', tostring(swap.part), ok and (res == true and 'applied' or tostring(res)) or tostring(res)))
    -- the donor's pulleys (props) on the car's block: their pivots from the donor's model file
    local okP, errP = pcall(S.placeExtraProps, vehicle)
    if not okP then log('E', logTag, 'placing the swapped engine\'s props failed: ' .. tostring(errP)) end
    -- a resized engine with "power by size": its torque / kW go with its volume
    local k = S.enginePowerFactor(swap)
    if math.abs(k - 1) > 1e-3 then
      local okK, resK = pcall(S.scaleEngineTorque, vehicle, k)
      log(okK and 'I' or 'E', logTag, okK and string.format('engine swap power by size: torque x%.2f (%d curve points)', k, resK)
        or ('engine swap power by size failed: ' .. tostring(resK)))
    end

    -- donor data may use a $variable that only the donor car defines: left unresolved it stays a
    -- "$..." string where the engine code expects a number and the whole vehicle fails to load
    local sections = {'mainEngine'}
    if type(vehicle.mainEngine) == 'table' then
      for _, key in ipairs(engineRefKeys) do
        if type(vehicle.mainEngine[key]) == 'string' then sections[#sections + 1] = vehicle.mainEngine[key] end
      end
    end
    for _, sectionName in ipairs(sections) do
      local section = vehicle[sectionName]
      if type(section) == 'table' then
        for k, v in pairs(section) do
          if type(v) == 'string' and v:sub(1, 1) == '$' then
            log('W', logTag, string.format('engine logic swap: dropping unresolved %s.%s = %s', sectionName, tostring(k), v))
            section[k] = nil
          end
        end
      end
    end
    swap = nil
  end

  -- a second engine (an added engine): its torque onto the car's engine (after the car's own engine
  -- is final - swapped, sized)
  do
    local okE2, resE2 = pcall(S.applyEngine2, vehicle, marker.extraParts)
    if not okE2 then log('E', logTag, 'second engine failed: ' .. tostring(resE2))
    elseif resE2 then log('I', logTag, resE2) end
  end

  -- swapped engine (v1/v2): tie the new block to the bay (mount beams of the donor rarely match the car)
  if type(swap) == 'table' then
    local donorNames = {}
    for _, name in ipairs(swap.donorNames or {}) do donorNames[name] = true end
    local keep = {}
    for _, name in ipairs(swap.keepNames or {}) do keep[name] = true end

    -- engine slot path (everything below it is the engine's subtree, whatever parts were picked)
    local engineSlotPath
    for _, n in pairs(vehicle.nodes) do
      if type(n) == 'table' and n.partOrigin == swapAlias and type(n.partPath) == 'string' and n.partPath:sub(-#swapAlias) == swapAlias then
        engineSlotPath = n.partPath:sub(1, #n.partPath - #swapAlias)
        break
      end
    end
    local function inGearbox(n)
      if keep[n.partOrigin] then return true end
      if engineSlotPath and type(n.partPath) == 'string' and n.partPath:sub(1, #engineSlotPath) == engineSlotPath then
        local seg = n.partPath:sub(#engineSlotPath + 1):match('^([^/]+)/')
        return seg ~= nil and isTransmissionSlot({name = seg})
      end
      return false
    end
    local function inEngine(n)
      if n.partOrigin == swapAlias or donorNames[n.partOrigin] then return true end
      return engineSlotPath ~= nil and type(n.partPath) == 'string' and n.partPath:sub(1, #engineSlotPath) == engineSlotPath and not inGearbox(n)
    end

    local engineMounts = {}
    for _, name in ipairs(swap.mountNames or {}) do engineMounts[enginePrefix .. name] = true end

    if (tonumber(swap.version) or 1) >= 2 then
      -- the new engine must not fight the car's body / chassis it overlaps (that is what bent them)
      local engineSet = {}
      for _, n in pairs(vehicle.nodes) do
        if type(n) == 'table' and type(n.cid) == 'number' and inEngine(n) then
          engineSet[n.cid] = true
          n.selfCollision = false
        end
      end
      for _, t in pairs(vehicle.triangles or {}) do
        if type(t) == 'table' and engineSet[t.id1] and engineSet[t.id2] and engineSet[t.id3] then t.triangleType = 'NONCOLLIDABLE' end
      end

      -- the donor's body points its engine mounts hang on: held by the car's original engine mounts
      if next(engineMounts) then
        local targetMounts = {}
        for _, name in ipairs(swap.targetMounts or {}) do targetMounts[name] = true end
        local function isMount(n) return engineMounts[n.name] == true end
        local function isBodyNode(n) return not isExtraName(n) and not inEngine(n) end
        local function isPreferred(n) return targetMounts[n.name] == true end
        local visualSet = {}
        for _, name in ipairs(swap.visualNames or {}) do visualSet[enginePrefix .. name] = true end
        local okM, resM, looseM = pcall(weldEachToNearest, vehicle, isMount, isBodyNode, {strength = -1}, 4, 3.0, next(targetMounts) and isPreferred or nil, visualSet)
        log(okM and 'I' or 'E', logTag, string.format('engine swap: %s weld beams on %d donor mount points, %s too far', tostring(resM), tableSize(engineMounts), tostring(looseM)))
      end
    end

    local function isPart(n) return n.partOrigin == swapAlias and not engineMounts[n.name] end
    local function isBody(n) return not isExtraName(n) and not inEngine(n) end
    local ok, res = pcall(addWelds, vehicle, isPart, isBody, swap, 'engine ' .. tostring(swap.part))
    if ok then
      log('I', logTag, string.format('engine swap %s: %d weld beams', tostring(swap.part), res))
    else
      log('E', logTag, 'welding swapped engine failed: ' .. tostring(res))
    end

    -- the kept gearbox usually hangs on engine node names the new block may not have: tie it to the block
    if swap.keepTransmission ~= false then
      local function isGearbox(n) return inGearbox(n) end
      local function isBlock(n) return inEngine(n) end
      local gearboxSpec = {welds = 6, maxGap = math.max(0.3, tonumber(swap.maxGap) or 0.3), strength = swap.strength}
      local ok2, res2 = pcall(addWelds, vehicle, isGearbox, isBlock, gearboxSpec, 'gearbox to swapped engine')
      if ok2 then
        log('I', logTag, string.format('gearbox to swapped engine: %d weld beams', res2))
      else
        log('E', logTag, 'welding gearbox failed: ' .. tostring(res2))
      end
    end
  end

  -- swapped gearbox: tie it to the engine and the body
  local gbSwap = marker.gearboxSwap
  if type(gbSwap) == 'table' then
    local function isPart(n) return n.partOrigin == gearboxAlias end
    local function isBody(n) return not isExtraName(n) and n.partOrigin ~= gearboxAlias end
    -- 40% lighter, its beams as much softer (S.lightenAdded), before its welds
    local gbSet = {}
    for _, n in pairs(vehicle.nodes) do
      if type(n) == 'table' and type(n.cid) == 'number' and isPart(n) then gbSet[n.cid] = true end
    end
    local okL, resL = pcall(S.lightenAdded, vehicle, gbSet, 'gearbox swap')
    log(okL and 'I' or 'E', logTag, okL and tostring(resL) or ('gearbox swap: lightening failed: ' .. tostring(resL)))
    local ok, res = pcall(addWelds, vehicle, isPart, isBody, gbSwap, 'gearbox ' .. tostring(gbSwap.part))
    if ok then
      log('I', logTag, string.format('gearbox swap %s: %d weld beams', tostring(gbSwap.part), res))
    else
      log('E', logTag, 'welding swapped gearbox failed: ' .. tostring(res))
    end
  end

  -- swapped parts (suspension...): weld only the donor's chassis mount points, never the moving arms
  if type(marker.partSwaps) == 'table' then
    for kind, spec in pairs(marker.partSwaps) do
      if type(spec) == 'table' then
        local alias = partSwapAlias(kind)
        local slotPath
        for _, n in pairs(vehicle.nodes) do
          if type(n) == 'table' and n.partOrigin == alias and type(n.partPath) == 'string' and n.partPath:sub(-#alias) == alias then
            slotPath = n.partPath:sub(1, #n.partPath - #alias)
            break
          end
        end
        local prefix = partSwapPrefix(kind)
        -- a swap inside this one (a suspension in a swapped-in subframe) keeps its own nodes
        local others = {}
        for k2, _ in pairs(marker.partSwaps) do
          if k2 ~= kind then others[#others + 1] = {alias = partSwapAlias(k2), prefix = partSwapPrefix(k2)} end
        end
        local function inSubtree(n)
          if n.partOrigin == alias then return true end
          if type(n.name) == 'string' and n.name:sub(1, #prefix) == prefix then return true end
          for _, o in ipairs(others) do
            if n.partOrigin == o.alias or (type(n.name) == 'string' and n.name:sub(1, #o.prefix) == o.prefix) then return false end
          end
          return slotPath ~= nil and type(n.partPath) == 'string' and n.partPath:sub(1, #slotPath) == slotPath
        end
        local mounts = {}
        for _, name in ipairs(spec.mountNames or {}) do mounts[prefix .. name] = true end
        local hasMounts = next(mounts) ~= nil

        -- the new suspension must not fight the car's own body (overlaps would blow it apart).
        -- Tyres too: a bigger donor wheel (live axles from trucks) sits inside the car's arch
        -- panels at spawn; the ground still touches the tyre nodes, only car-to-car tyre hits go
        local subtreeSet = {}
        for _, n in pairs(vehicle.nodes) do
          if type(n) == 'table' and type(n.cid) == 'number' and inSubtree(n) then
            subtreeSet[n.cid] = true
            n.selfCollision = false
          end
        end
        for _, t in pairs(vehicle.triangles or {}) do
          if type(t) == 'table' and (subtreeSet[t.id1] or subtreeSet[t.id2] or subtreeSet[t.id3]) then
            t.triangleType = 'NONCOLLIDABLE'
          end
        end
        -- 40% lighter, its beams as much softer (S.lightenAdded; before the welds and their stability check)
        local okF, resF = pcall(S.lightenAdded, vehicle, subtreeSet, 'part swap ' .. kind)
        log(okF and 'I' or 'E', logTag, okF and tostring(resF) or ('part swap ' .. kind .. ': lightening failed: ' .. tostring(resF)))
        -- a front suspension at the rear steers no more: its steering cylinders (and a steering
        -- box's torsion hydros) take an input nothing sets, so they hold their middle length
        if spec.asRear then
          local locked = 0
          for _, sec in ipairs({'hydros', 'torsionHydros'}) do
            for _, h in pairs(type(vehicle[sec]) == 'table' and vehicle[sec] or {}) do
              if type(h) == 'table' and (subtreeSet[h.id1] or subtreeSet[h.id2])
                and (h.inputSource == nil or h.inputSource == 'steering' or h.inputSource == 'steering_input') then
                h.inputSource = 'upa_rear_locked'
                locked = locked + 1
              end
            end
          end
          log('I', logTag, string.format('part swap %s: a front suspension at the rear - %d steering cylinders hold it straight', kind, locked))
        end
        -- donor springs pre-load slowly instead of kicking at spawn
        local ramped = 0
        for _, b in pairs(vehicle.beams or {}) do
          local n1, n2 = vehicle.nodes[b.id1], vehicle.nodes[b.id2]
          local onWheel = (n1 and n1.wheelID ~= nil) or (n2 and n2.wheelID ~= nil) or b.wheelID ~= nil
          if type(b) == 'table' and not onWheel and (subtreeSet[b.id1] or subtreeSet[b.id2])
            and (type(b.precompressionRange) == 'number' or (type(b.beamPrecompression) == 'number' and b.beamPrecompression ~= 1))
            and not (type(b.beamPrecompressionTime) == 'number' and b.beamPrecompressionTime > 0) then
            b.beamPrecompressionTime = 0.5
            ramped = ramped + 1
          end
        end
        if ramped > 0 then log('I', logTag, string.format('part swap %s: %d pre-loaded springs ramp in over 0.5 s', kind, ramped)) end
        local function isPart(n)
          if not inSubtree(n) then return false end
          if hasMounts then return mounts[n.name] == true end
          return n.partOrigin == alias
        end
        -- a suspension swapped into a swapped-in subframe hangs on that subframe (not on its
        -- mesh-only points); every other swap stays out of the body
        local outer = type(spec.inside) == 'string' and type(marker.partSwaps[spec.inside]) == 'table' and marker.partSwaps[spec.inside] or nil
        local outerAlias = outer and partSwapAlias(spec.inside)
        local outerPrefix = outer and partSwapPrefix(spec.inside)
        local outerVisual = {}
        for _, name in ipairs(outer and outer.visualNames or {}) do outerVisual[outerPrefix .. name] = true end
        local function isBody(n)
          if inSubtree(n) then return false end
          -- an added axle (3rd, 4th, 5th rear axle...) may sit behind the car's body: it hangs on an
          -- added part with physics (a long frame) or on another swap's frame where the body is out
          -- of reach (weldEachToNearest takes the car's chassis first when it is close)
          if spec.added and type(n.name) == 'string' and not n.upaCut then
            if swapStructure[n.name] then return true end
            local j = tonumber(n.name:match('^upa(%d+)_'))
            local ex = j and type(marker.extraParts) == 'table' and marker.extraParts[j]
            if type(ex) == 'table' and not ex.meshOnly and not ex.dataOnly then return true end
          end
          if isExtraName(n) then return false end
          if not inAnySwap(n) then return true end
          if not outer or outerVisual[n.name] then return false end
          return n.partOrigin == outerAlias or (type(n.name) == 'string' and n.name:sub(1, #outerPrefix) == outerPrefix)
        end
        local version = tonumber(spec.version) or 1
        if version >= 5 and not hasMounts then
          -- every donor body point was hooked straight onto the car's own nodes: nothing to weld
          log('I', logTag, string.format('part swap %s (%s): fully hooked onto the car, no welds needed', kind, tostring(spec.part)))
        elseif version >= 2 and hasMounts then
          -- imported donor body points: each one held by the 4 nearest of the car's original
          -- suspension mounts (built for the load), unbreakable; long beams are fine
          local targetMounts = {}
          for _, name in ipairs(spec.targetMounts or {}) do targetMounts[name] = true end
          local function isPreferred(n) return targetMounts[n.name] == true end
          local independent = version >= 8
          local weldSpec = {strength = -1, spread = independent, rigidFrame = independent}
          local visualSet = {}
          for _, name in ipairs(spec.visualNames or {}) do visualSet[prefix .. name] = true end
          local partPick = isPart
          if version >= 11 and type(spec.frameNames) == 'table' and #spec.frameNames > 0 then
            -- hook frame: only the 8 corners touch the car; hooks and imported points hang on them
            local frameSet, hookSet = {}, {}
            for _, name in ipairs(spec.frameNames) do frameSet[prefix .. name] = true end
            for _, name in ipairs(spec.hookNames or {}) do hookSet[prefix .. name] = true end
            for _, name in ipairs(spec.mountNames or {}) do
              local full = prefix .. name
              if not frameSet[full] and not visualSet[full] then hookSet[full] = true end
            end
            -- nodes that rode a donor frame rail (S.detachSwapRails) are held like the other hooks
            for _, name in ipairs(type(S.railHooks) == 'table' and S.railHooks[kind] or {}) do hookSet[prefix .. name] = true end
            local hookNodes, visualNodes = {}, {}
            for _, n in pairs(vehicle.nodes) do
              if type(n) == 'table' and type(n.cid) == 'number' and n.pos and type(n.name) == 'string' then
                if hookSet[n.name] then hookNodes[#hookNodes + 1] = n
                elseif visualSet[n.name] then visualNodes[#visualNodes + 1] = n end
              end
            end
            weldSpec.hookNodes, weldSpec.visualNodes = hookNodes, visualNodes
            partPick = function(n) return frameSet[n.name] == true end
            log('I', logTag, string.format('part swap %s: %d hooks + %d mesh points hang on the %d frame corners', kind, #hookNodes, #visualNodes, #spec.frameNames))
          end
          local ok, res, loose, attached = pcall(weldEachToNearest, vehicle, partPick, isBody, weldSpec, 4, 3.0, next(targetMounts) and isPreferred or nil, visualSet)
          log(ok and 'I' or 'E', logTag, string.format('part swap %s (%s): %s weld beams on %d body points, %s too far from the body',
            kind, tostring(spec.part), tostring(res), #(spec.mountNames or {}), tostring(loose)))
          if ok and independent and type(attached) == 'table' then
            local kept = reinforceSwap(vehicle, subtreeSet, attached)
            log('I', logTag, string.format('part swap %s: independent bundle on a virtual frame of %d nodes, %d beams of it and of its mount area never break (they still bend)', kind, #(spec.frameNames or {}), kept))
          end
          if ok then
            -- the nodes the mod made or re-weighted (imported points, frame corners, hooks) and the
            -- body nodes they are welded to must suit the physics step; the donor's own nodes stay as
            -- the donor has them
            local modNames = {}
            for _, name in ipairs(spec.mountNames or {}) do modNames[prefix .. name] = true end
            for _, name in ipairs(spec.hookNames or {}) do modNames[prefix .. name] = true end
            local checkSet = {}
            for cid, _ in pairs(subtreeSet) do
              local n = vehicle.nodes[cid]
              if n and modNames[n.name] then checkSet[cid] = true end
            end
            for cid, _ in pairs(type(attached) == 'table' and attached or {}) do checkSet[cid] = true end
            local okS, resS = pcall(stabilizeNodes, vehicle, checkSet, 'part swap ' .. kind)
            if not okS then log('E', logTag, 'stability check failed: ' .. tostring(resS)) end
          end
        else
          -- old swaps (made before version 2): weld the tree's own mount nodes
          local weldSpec = {welds = 40, maxGap = math.max(0.6, tonumber(spec.maxGap) or 0.3), strength = spec.strength}
          local ok, res = pcall(addWelds, vehicle, isPart, isBody, weldSpec, kind .. ' ' .. tostring(spec.part))
          log(ok and 'I' or 'E', logTag, string.format('part swap %s (%s): %s weld beams', kind, tostring(spec.part), tostring(res)))
        end
      end
    end
  end

  -- logic suspension: donor character / sliders on the car's own suspension
  if type(marker.suspTune) == 'table' then
    for _, axle in ipairs({'F', 'R'}) do
      if type(marker.suspTune[axle]) == 'table' then
        local ok, res = pcall(tuneSuspensionAxle, vehicle, marker.suspTune[axle])
        log(ok and 'I' or 'E', logTag, string.format('logic suspension %s: %s', axle, tostring(res)))
      end
    end
  end

  -- turbo / supercharger (logic): the engine points at the donor section(s) loaded into its part
  local fi = marker.fiSwap
  if type(fi) == 'table' then
    if type(vehicle.mainEngine) == 'table' then
      local on = {}
      for _, kind in ipairs({'turbocharger', 'supercharger'}) do
        local section = vehicle['upa_' .. kind]
        if type(section) == 'table' then
          -- a $variable nothing defines would reach the engine code as a string
          for k, v in pairs(section) do
            if type(v) == 'string' and v:sub(1, 1) == '$' then section[k] = nil end
          end
          -- incomplete data (a turbo without its boost curve, a supercharger without its type)
          -- would disable the whole vehicle: left off, the engine runs without it
          if not S.fiComplete(kind, section) then
            log('W', logTag, string.format('forced induction %s: the %s data is incomplete - left off so the engine still starts', tostring(fi.part), kind))
            msg(string.format('%s: %s duomenys nepilni - neijungta, kad variklis veiktu.', tostring(fi.part), kind), 8)
            section = nil
          end
        end
        if type(section) == 'table' then
          vehicle.mainEngine[kind] = 'upa_' .. kind
          on[#on + 1] = kind
        end
      end
      if fi.torqueModIntake ~= nil then vehicle.mainEngine.torqueModIntake = deepcopy(fi.torqueModIntake) end
      log('I', logTag, string.format('forced induction %s: %s on the engine', tostring(fi.part), #on > 0 and table.concat(on, ' + ') or 'nothing (section missing)'))
    else
      log('W', logTag, 'forced induction ' .. tostring(fi.part) .. ': the car has no mainEngine')
    end
  end

  -- radiator (logic): the donor radiator's cooling data on the car's engine, over whatever the
  -- car's own radiator part set
  local rad = marker.radiatorSwap
  if type(rad) == 'table' and type(rad.data) == 'table' then
    if type(vehicle.mainEngine) == 'table' then
      local n = 0
      for k, v in pairs(rad.data) do
        vehicle.mainEngine[k] = v
        n = n + 1
      end
      log('I', logTag, string.format('radiator %s: %d cooling values on the engine (area %s, effectiveness %s)', tostring(rad.part), n,
        tostring(rad.data.radiatorArea), tostring(rad.data.radiatorEffectiveness)))
    else
      log('W', logTag, 'radiator ' .. tostring(rad.part) .. ': the car has no mainEngine')
    end
  end

  -- universal drivetrain last, after every part that adds powertrain devices is in
  local dt = marker.drivetrain
  if not (type(dt) == 'table' and dt.enabled) and S.cutWheelsGone and not marker.ghost then
    -- the cut took driven wheels off: the wheels that stay get driven
    dt = {enabled = true, layout = 'RWD'}
    log('I', logTag, 'car cutter: wheels were cut off, the universal drivetrain drives the rest')
  end
  if not (type(dt) == 'table' and dt.enabled) and S.subframeEngineOut and not marker.ghost then
    -- a swapped-in subframe came without its engine branch: its wheel shafts hang on nothing
    dt = {enabled = true, layout = S.subframeEngineOut == 'sub_F' and 'FWD' or 'RWD'}
    log('I', logTag, string.format('part swap %s: without the donor\'s engine its wheels get driven by the universal drivetrain (%s)', S.subframeEngineOut, dt.layout))
  end
  S.subframeEngineOut = nil
  if type(dt) == 'table' and dt.enabled then
    local ok, res = pcall(buildUniversalDrivetrain, vehicle, dt)
    log(ok and 'I' or 'E', logTag, 'universal drivetrain: ' .. tostring(res))
  end

  -- safety electronics (ABS, TC, ESC, 2-step, line lock) after the drivetrain, which drops controllers
  if type(marker.safety) == 'table' then
    local ok, res = pcall(S.applySafety, vehicle, marker.safety)
    log(ok and 'I' or 'E', logTag, 'safety electronics: ' .. tostring(res))
  end
  -- rear wheel steering, on the rear suspension as it ended up (swapped or not)
  if type(marker.rws) == 'table' and not marker.ghost then
    local ok, res = pcall(S.applyRearSteer, vehicle, marker.rws, objID)
    log(ok and 'I' or 'E', logTag, 'rear wheel steering: ' .. tostring(res))
  end
  -- front wheel lock (before the rear steering's hydros would count as the car's own: they don't
  -- take the steering input, so the estimate never sees them)
  if type(marker.steerLock) == 'table' and not marker.ghost then
    if S.steerLockHidden then
      log('I', logTag, 'front wheel lock: hidden for now - the car keeps its own steering')
    else
      local ok, res = pcall(S.applySteerLock, vehicle, marker.steerLock, objID)
      log(ok and 'I' or 'E', logTag, 'front wheel lock: ' .. tostring(res))
    end
  end
  -- lowrider hydraulics: a cylinder beside every wheel's spring
  if type(marker.hydraulics) == 'table' and not marker.ghost then
    local ok, res = pcall(S.applyHydraulics, vehicle, marker.hydraulics, objID)
    log(ok and 'I' or 'E', logTag, 'hydraulics: ' .. tostring(res))
  end
  if type(marker.jet) == 'table' and not marker.ghost then
    local ok, res = pcall(S.applyJet, vehicle, marker.jet, objID)
    log(ok and 'I' or 'E', logTag, 'jet car: ' .. tostring(res))
  end
  -- EV swap last: the engine as the swaps and the drivetrain left it becomes the electric motor
  if type(marker.evSwap) == 'table' and not marker.ghost then
    local ok, res = pcall(S.applyEvSwap, vehicle, marker.evSwap, objID)
    log(ok and 'I' or 'E', logTag, 'EV swap: ' .. tostring(res))
  end

  -- an LBEAM needs a third node; one whose third node stayed on the donor's body would make the
  -- vehicle side throw a fatal error (setBeamLbeam got nil) and disable the whole car
  local fixedL = 0
  for _, b in pairs(vehicle.beams or {}) do
    if type(b) == 'table' and b.beamType == 4 and type(b.id3) ~= 'number' then
      b.beamType, b.id3 = 0, nil
      fixedL = fixedL + 1
    end
  end
  if fixedL > 0 then log('W', logTag, string.format('%d LBEAMs without their third node made plain beams', fixedL)) end

  -- an added part with physics (a body swap too): the riskiest nodes of the whole car for the 2 kHz
  -- step, and beams of no length - in the load log, to find what blew a car up
  for _, ex in ipairs(type(marker.extraParts) == 'table' and marker.extraParts or {}) do
    if type(ex) == 'table' and not ex.meshOnly then
      local okR, errR = pcall(S.reportRiskiestNodes, vehicle)
      if not okR then log('E', logTag, 'node check failed: ' .. tostring(errR)) end
      break
    end
  end

  -- an indestructible engine: the vehicle side (partAttacherEngineGuard) takes its damage away,
  -- here its block's own beams stop bending and breaking (before the settle time keeps the originals)
  if marker.indestructibleEngine and not marker.ghost then
    local okI, resI = pcall(S.hardenEngine, vehicle)
    log(okI and 'I' or 'E', logTag, 'indestructible engine: ' .. tostring(resI))
  end
  -- interior swaps: the donor's turning wheel / moving lever placed by its model file's pivot
  if type(marker.interiorSwaps) == 'table' and #marker.interiorSwaps > 0 and not marker.ghost then
    local okP, errP = pcall(S.placeExtraProps, vehicle)
    if not okP then log('E', logTag, 'placing the interior swap props failed: ' .. tostring(errP)) end
    local okO, errO = pcall(S.orientInteriorProps, vehicle)
    if not okO then log('E', logTag, 'turning the interior swap props failed: ' .. tostring(errO)) end
  end
  -- a lighter car (section 3): the masses as asked, after every other change made its points
  if tonumber(marker.targetMass) and not marker.ghost then
    local okM, resM = pcall(S.applyTargetMass, vehicle, marker.targetMass)
    log(okM and 'I' or 'E', logTag, 'target weight: ' .. tostring(resM))
  end
  -- exhaust outlets switched off in section 4 (after the added exhausts got their starts)
  if type(marker.exhaustOff) == 'table' and #marker.exhaustOff > 0 and not marker.ghost then
    local okE, resE = pcall(S.applyExhaustOff, vehicle, marker.exhaustOff)
    log(okE and 'I' or 'E', logTag, 'exhaust outlets: ' .. tostring(resE))
  end
  -- the unkillable clutch and the extreme radiator live on the vehicle side (partAttacherEngineGuard)
  if marker.unkillableClutch and not marker.ghost then
    vehicle.upaUnkillableClutch = true
    log('I', logTag, 'unkillable clutch: on (never slips, heats or wears)')
  end
  if marker.extremeRadiator and not marker.ghost then
    vehicle.upaExtremeRadiator = true
    log('I', logTag, 'extreme radiator: on (the engine never overheats)')
  end

  -- settle time: for the first seconds after a spawn / reset nothing bends or breaks while the new
  -- parts find their place; the vehicle side (partAttacherSettle) puts the originals back
  local changed = marker.extraParts or marker.engineSwap or marker.gearboxSwap or marker.partSwaps or marker.suspTune
  if not marker.ghost and changed and S.settlePtr[0] then
    local count = 0
    for _, b in pairs(vehicle.beams or {}) do
      if type(b) == 'table' then
        b.upaStrength = b.beamStrength == nil and false or b.beamStrength
        b.upaDeform = b.beamDeform == nil and false or b.beamDeform
        b.beamStrength, b.beamDeform = math.huge, math.huge
        count = count + 1
      end
    end
    vehicle.partAttacherSettle = S.settleSeconds
    log('I', logTag, string.format('settle time: %d beams unbreakable for %.1f s', count, S.settleSeconds))
  end

  -- the mod's lines of this load go to their own file, safe from the game log's size limit
  if S.diag then
    local lines = S.diag
    S.diag = nil
    lines[#lines + 1] = string.format('vehicle: %d nodes, %d beams', tableSize(vehicle.nodes), tableSize(vehicle.beams or {}))
    pcall(function()
      local dir = '/settings/partAttacher/'
      if not FS:directoryExists(dir) then FS:directoryCreate(dir, true) end
      writeFile(dir .. 'last_load.log', table.concat(lines, '\n') .. '\n')
    end)
  end
end

local function onVehicleSpawned(vid)
  local p = pendingSpawn
  if not p or entries[vid] then return end
  if os.clock() - p.time > 30 then pendingSpawn = nil return end
  local veh = getVeh(vid)
  if not veh then return end
  local d = core_vehicle_manager.getVehicleData(vid)
  -- a part picture's ghost is no preview
  if d and d.config and type(d.config.partAttacher) == 'table' and d.config.partAttacher.hover then return end
  local mainPart = d and d.config and d.config.mainPartName
  local isOurs = mainPart == p.partName or (not mainPart and tostring(veh.partConfig or ''):find(p.partName, 1, true))
  if isOurs and veh.jbeam == p.model then
    registerEntry(vid, p.partName, p.model, getVeh(p.targetId), p.preset)
  end
end

local function onVehicleDestroyed(vid)
  if entries[vid] then
    entries[vid] = nil
    if selectedEntryId == vid then selectedEntryId = nil end
  end
  for _, e in pairs(entries) do
    if e.targetId == vid then
      e.targetId = nil
      e.hold = false
    end
  end
end

local function toggleWindow()
  showWindow[0] = not showWindow[0]
  if showWindow[0] then placeWindow = true end
  log('I', logTag, 'window ' .. (showWindow[0] and 'opened' or 'closed'))
end

--------------------------------------------------------------------------------
-- multiplayer (BeamMP): a preview is a vehicle of its own, so BeamMP sends it to every other
-- player, whose game spawns it with the game's safe spawn. That places a car by the box of its
-- colliding nodes, and a preview has none (it collides with nothing): spawn.spawnVehicle returns
-- nil and BeamMP's spawn queue errors out on it (MPVehicleGE.lua:1538). A preview is spawned
-- where it is sent instead, as its owner spawns it.
--------------------------------------------------------------------------------

S.isPreviewConfig = function(cfg)
  if type(cfg) == 'string' then
    return cfg:find('partAttacher', 1, true) ~= nil and cfg:find('["ghost"]=true', 1, true) ~= nil
  end
  return type(cfg) == 'table' and type(cfg.partAttacher) == 'table' and cfg.partAttacher.ghost == true
end

S.installSpawnHook = function()
  local sp = rawget(_G, 'spawn')
  if type(sp) ~= 'table' or type(sp.spawnVehicle) ~= 'function' or S.origSpawnVehicle then return end
  S.origSpawnVehicle, S.origSetVehicleObject = sp.spawnVehicle, sp.setVehicleObject
  sp.spawnVehicle = function(model, partConfig, pos, rot, options)
    if S.isPreviewConfig(partConfig) then
      options = options or {}
      options.safeSpawn = false
    end
    return S.origSpawnVehicle(model, partConfig, pos, rot, options)
  end
  if type(S.origSetVehicleObject) == 'function' then
    sp.setVehicleObject = function(veh, options)
      if type(options) == 'table' and S.isPreviewConfig(options.config) then options.safeSpawn = false end
      return S.origSetVehicleObject(veh, options)
    end
  end
end

S.removeSpawnHook = function()
  local sp = rawget(_G, 'spawn')
  if type(sp) == 'table' and S.origSpawnVehicle then
    sp.spawnVehicle = S.origSpawnVehicle
    if S.origSetVehicleObject then sp.setVehicleObject = S.origSetVehicleObject end
  end
  S.origSpawnVehicle, S.origSetVehicleObject = nil, nil
end

local function onExtensionLoaded()
  installLoaderHooks()
  S.installSpawnHook()
  pcall(S.guardOtherMods)
  log('I', logTag, 'Part Attacher ' .. S.version .. ' by Kavencki - Giedrius P. loaded. Ctrl+Shift+Y or partAttacher.toggleWindow()')
end

local function onExtensionUnloaded()
  removeLoaderHooks()
  S.removeSpawnHook()
  pcall(S.hoverStop)
  pcall(S.batchStop)
  pcall(S.gizmoBlockGrab, false)
  for _, e in pairs(entries) do
    local ghost = getVeh(e.id)
    if ghost then S.deleteVeh(ghost) end
  end
  entries = {}
end

M.toggleWindow = toggleWindow
M.showWindow = function() showWindow[0] = true placeWindow = true end
-- the pause menu's Mods tab (ui/ui-vue/mods/partAttacher): open the window and go back to driving
-- (ui_router.navigate is the game's way since 0.39.4, ChangeState the old one)
M.openFromMenu = function()
  M.showWindow()
  local router = rawget(_G, 'ui_router')
  if not (router and router.navigate and pcall(router.navigate, 'play')) then
    guihooks.trigger('ChangeState', {state = 'play'})
  end
end
M.getLang = function() return S.lang end
M.getVersion = function() return S.version end
M.onUpdate = onUpdate
M.onInstabilityDetected = function(vid, returnData)
  local ok, err = pcall(S.onInstability, vid, returnData)
  if not ok then log('E', logTag, 'undoing the change failed: ' .. tostring(err)) end
end
M.onJbeamLoadingPhase2 = onJbeamLoadingPhase2
M.onVehicleSpawned = onVehicleSpawned
M.onVehicleDestroyed = onVehicleDestroyed
M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = onExtensionUnloaded
-- a map change unloads materials: the donor folders loaded on the last map have to load again
M.onClientStartMission = function() loadedMaterialDirs = {} S.glowCache = nil end
M.onClientEndMission = function() loadedMaterialDirs = {} S.glowCache = nil end

return M
