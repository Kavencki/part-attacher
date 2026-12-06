PART ATTACHER - any part from any vehicle, on any vehicle (BeamNG.drive 0.40)
==============================================================================
Mod author: Kavencki - Giedrius P.        Version: 1.6 beta
(c) 2026 Kavencki. All rights reserved. Do not re-upload, redistribute or
publish this mod as your own without the author's permission.


WHAT IT DOES
------------
- Put any part (bumpers, fenders, bars, lights...) from any vehicle - official or
  modded - onto your vehicle. The part becomes a real part of your car's jbeam
  (not a separate "vehicle"), welded to the body, and it stays after a reset.
- ENGINE SWAP, GEARBOX SWAP and FRONT / REAR SUSPENSION SWAP from any vehicle.
- TURBO / SUPERCHARGER and RADIATOR from any vehicle onto your engine.
- UNIVERSAL DRIVETRAIN: RWD / FWD / AWD with any gearbox, lockable differentials,
  switchable 2WD / 4WD and low range - all switched while driving.
- Model-only parts (static mesh, no physics), mirror copies, auto positioning,
  part size (scale).
- SAFETY ELECTRONICS on any vehicle: ABS, traction control, stability control,
  2-step launch control, line lock.
- FRONT END and WHOLE BODY SWAP: another vehicle's front or whole body on yours.
- INTERIOR: any vehicle's steering wheel, shifter or seats in yours (the wheel
  turns itself to your steering column).
- SEARCH IN ALL VEHICLES: find a part (a diffuser, a seat...) in every vehicle and
  mod at once.
- CAR CUTTER: cut your vehicle or only the parts you pick with a plane or a hole
  (box, ball, tube); the models are cut for real.
- SECOND ENGINE, engine / gearbox size with power by size, INDESTRUCTIBLE ENGINE,
  a clutch that never slips and a radiator that never overheats.
- WEIGHT: what the vehicle weighs and what brings it; added parts and your own
  parts lighter by a percent, and still stable. EXHAUST outlets on / off (e.g.
  the engine's own after new mufflers).
- UNDO / REDO at the top of the window: take back the mod's last change to your
  vehicle, or make it again.
- GIZMO: move, rotate and resize the part preview with the mouse.
- AERODYNAMICS: added wings, spoilers, lips, splitters and diffusers keep their
  downforce.
- FAVOURITE PARTS from any vehicle or mod in one folder at the top of the list.
- Other mods' errors are caught and the mod is named, so one broken mod can't
  stop your vehicle from loading.
- SAVED VEHICLES: save a finished vehicle by name and spawn it again later.
- REAR WHEEL STEERING (4WS) like the Pessima AWS, and a DIFFERENT WHEEL ON EVERY
  CORNER, picked in the game's own Parts menu.
- EV SWAP with the power and the battery you pick, LOWRIDER HYDRAULICS (with
  sound, hops and a "Maybach dance") and a JATO ROCKET that can run on the
  throttle like a 1950s jet car.
- Part pictures: rest the mouse on a part in the list to see its model; parts
  that would do nothing on a vehicle are left out of the list.
- Everything is saved with the game's own vehicle save and loads on any map.
- UI in English, Lithuanian, German, Spanish, Italian, Russian, Chinese and Japanese,
  with a UI size slider.


INSTALL
-------
Put the zip into  Documents/BeamNG.drive/mods  (or %LOCALAPPDATA%/BeamNG/
BeamNG.drive/current/mods) and enable it in the in-game Mod Manager.


QUICK START
-----------
The window's sections are tabs at its top: Part (sections 1 and 2), Installed
(3), Drivetrain (4), Suspension (5), Electronics (6), Cut (7), Body (8), Saved (9), Interior (10), Weight (11).
When a preview appears, its position (section 2) shows on top of the same Part tab - no other tab needed.

UNDO / REDO: at the top of the window, under the vehicle's name. "< Undo" puts
the vehicle back as it was before the mod's last change (a part added or
removed, a swap, a cut, weight, electronics...), "Redo >" makes that change
again. The mouse on them shows what will be undone or redone. Up to 30 changes
are kept for every vehicle (until the game is closed). A new change after an
undo clears the Redo list. Undoing a "Move" puts the part back on the vehicle
while its preview stays - delete the preview.

1. Get into the vehicle you want to modify.
2. Press  Ctrl + Shift + Y  to open the window (rebind it in Options > Controls >
   Gameplay > "Part Attacher: open / close window"), or press ESC and pick
   Mods > Part Attacher > "OPEN PART ATTACHER".
3. Section 1: pick the "Model" you want a part FROM. Its parts are shown like
   the game's own Parts menu (slot tree; the default part is marked *), with the
   swap folders on top. Or type in "Search parts".
   With "In all cars" ticked the search goes through the parts of ALL cars (mods
   too): e.g. "diffuser" or "rear seat" (all the words must be in it), each with
   its car next to it. Clicking a part picks its car and the part. The first time
   the list takes a while to build (a percentage shows), then it is saved and comes
   at once the next time (only changed files are read again).
   Favourite parts: a right click on a part in the list ("Add to favourites"), or the
   button of that name under the list, puts it in the "Favourite parts" folder at the
   top of the list - parts of any vehicle or mod together; a click there picks its
   vehicle and the part. A right click there (or the button) takes it out. They are
   kept in settings/partAttacher/favorites.json.
4. Press the button at the bottom of section 1: a PREVIEW of the part appears.
5. Section 2: move / rotate it (X / Y / Z, pitch / roll / yaw; type an exact
   value in the field next to a slider), then press ATTACH. Your vehicle reloads with the
   part built in.
6. Section 3 lists everything you added: Move, Remove, Mirror, Restore original,
   and "With physics" / "Model only" to switch an installed part in place.
   Section 2 shows the preview's mode (MODEL ONLY or with physics) with a
   button to switch it - the "Model only" checkbox of section 1 stays ticked
   until you untick it.


SECTION 1 - PICK A PART
-----------------------
- "Auto position" (on by default): a new part appears where your vehicle's part
  of the same kind is (bumper on bumper, hood on hood).
- "Model only (no physics)": the part comes as its model only - no weight, no
  collisions, never breaks, it just moves with the vehicle. Parts whose model
  hangs on their own car's body (radiators...) always come like this.
- "Vehicle paint": paint the part in your vehicle's colours.
- Part picture: rest the mouse on a part in the list and a small window shows its
  saved picture ("Part picture on mouse hover"). New pictures are taken ONLY with
  "Take part pictures" ticked (under the list; off by default, taking them
  stutters): then a few factory configs of the picked vehicle load one by one
  (each one a short stutter) and all their parts get a picture, and a part with
  no picture gets one when the mouse rests on it. The progress shows under the
  list, "Stop" stops it. "Delete pictures" deletes the saved ones. In multiplayer
  only the pictures saved before show.
- Parts that would do nothing on a vehicle (bulbs, ECU tunes - no points, model
  or devices of their own) are not listed. Parts with devices but no model (e.g.
  a truck's air compressor) are marked "[data only]"; hovering one says what it adds.
- "All parts by type" at the bottom: every part, including common ones and
  other vehicles' parts.
- Data-only parts (no model and no points of their own, e.g. a truck's "Air
  Compressor") have no preview: the button puts them straight onto your vehicle.
  Their devices are connected to your engine (it gets the outputs they need).
  Section 3 marks them "[data only]"; they can only be removed. A compressor
  needs an air tank too - add the same vehicle's "Air Tanks", otherwise a
  message says what is missing.


SECTION 2 - POSITION AND MOUNTING
---------------------------------
- Donor position / On the roof / Like my vehicle's part: quick positions.
- "Gizmo (mouse)": Move / Rotate / Size put the World Editor's gizmo on the
  preview - drag its arrows (along your car: side, forward / back, up), its
  rings (turn about the part's own axes) or its cubes (size per axis, the middle
  one all of it) with the left mouse button; the sliders follow. A new size is
  applied when you let go of the mouse (the preview reloads). If no gizmo shows,
  tick "Simple gizmo": it draws its own (thick lines on top of everything).
  While a gizmo shows, the left mouse doesn't grab the vehicles.
- "Size (scale)": make the part smaller or bigger (x0.1 - x5 on the slider, up
  to x10 typed in its field). It grows / shrinks around its centre - model and
  physics both. "Size per axis X / Y / Z" gives width, length and height a
  factor each (a wider bumper that is not taller). The preview reloads when you
  let go of a slider or a field; "Real size" goes back to x1. Section 3 shows
  the size (e.g. x1.50, or x1.20 / 0.90 / 1.00) and Move / Mirror / Copy keep
  it. The light changes with it: a bigger lamp shines stronger (by
  its area), further and with a bigger flare. Other props (e.g. a beacon's turning
  model) keep their own size.
- "Copy" (section 2 and section 3): one more of the same part as a new preview,
  at the very same place, turn and size - move it and ATTACH. In section 3 the
  installed part stays on the car.
- "Comes with" (section 2, under the preview): the part's sub parts (the parts in
  its slots) with ticks. Untick one and that part and everything below it stays
  out of the preview and the vehicle. "None" - only the part itself: e.g. a frame
  without its body, engine and suspension instead of the whole vehicle. "Update
  the preview" shows the changes. It works for a subframe swap too (e.g. without
  its fuel tanks or tow hitch).
- "Cut this part" (section 2, under the preview): cut part of the preview off
  with a plane - e.g. spawn an off-roader's whole frame and keep only its front.
  Position from the front, "Keep the FRONT" / "Keep the REAR", it can be turned;
  cuts add up (cut the front and the rear - the middle stays). Models across the
  cut are cut for real. Then move it and ATTACH - only what is left comes onto
  the vehicle. "Remove" / "Whole part again" bring it back. A moved or copied
  part keeps its cut. It can be a hole too: "Box", "Round",
  "Tube" - only what is inside the orange shape is cut out; its place (from the
  front, the bottom, to the side), size and turn are set with sliders.
- Exhaust: an attached exhaust really works - smoke, afterfire pops and the
  exhaust sound come out of its tips like out of your car's own, for any number
  of them (two or three different exhausts at once too). The load log says
  "exhaust on mainEngine".
- Livery: your car's livery only goes on its own parts - another car's parts and
  a front end swap have their own meshes, so they can take one of the donor's
  own liveries instead: "Livery (donor)" in section 2 (preview) and section 8
  (front end), and a "Livery" button by an installed part in section 3 (the car
  reloads). Shown only when the donor has liveries. The load log says
  "livery ... on N meshes".
- "No logic" (by an installed part in section 3): only the part's physics,
  model and couplers stay. Its controllers, powertrain devices, energy storage
  and click buttons stay out of your vehicle - e.g. a tow bar from a vehicle
  that hands its throttle to the coupled one (Trackmaster) no longer takes over
  your truck's throttle. It still couples with the L key. "With logic" brings
  it back; the part is marked "[no logic]". The load log says "no logic - left
  out ..." and names what was left out.
- Gauges: needles hang on three points each; points a gauge part takes from its
  own car's dashboard or body come along, where they were on that car (the load
  log says "prop nodes of its car brought along"). A gauge cluster on its own
  (bluebuck_gauges, bolide_gauges...: it has no points of its own, so it comes
  as "model only") keeps its needles and its gauge screen too; a digital screen
  (the Vivace Race Gauges' digidash) runs with its own software and already
  shows in the preview (it was "no texture").
- Moving parts of an added part (props: radiator fans, needles, levers) sit and
  move with the part wherever you put it (the game drew them where the part is
  on its own car). The load log says "props of added parts: N placed". Screen gauges (ETK, Lansdale,
  Bastion...) of an added dashboard get a name of their own, so they and your
  car's own both work, and their data modules (rpm, fuel...) are found again -
  also on a whole body or front end swap.
- Tow hitches from trailers or trucks that take their inputs from the vehicle
  coupled to them (e.g. B-Series' front tow hitch: "importInputs" - throttle,
  brake, parking brake - and "importElectrics" - lights, signals) lose those on
  your car, always: whatever you hook on never drives it. The load log says
  "coupler input / electrics imports left out".
- Snorkel: an attached snorkel (or any part with air intake points) really
  works - your engine takes its air through it too and floods only when the
  snorkel's top goes under water as well (also as "Model only"). The load log
  says "the engine takes its air through it too".
- "Mirror copy": the same part on the other side. If the donor has the
  other-side part (door_FL -> door_FR, mirror_L -> mirror_R) that one is used.
- Virtual mount (parts with physics): the part is never welded to your car's
  nodes directly. 8 light frame points around it hold every node of the part,
  and only those points are welded to the car's structure (chassis / frame /
  body, spread out, sized to the node masses). The part keeps its own weight,
  beams and collisions - a bull bar works as a bull bar. Its links to the
  donor car's body (frame, bumper) are left out, so they can't grab your car.
- A part far from the car's own body (a fifth wheel on the frame of a swapped
  semi axle) also hangs on the swapped suspension's frame (its virtual frame,
  the donor frame it brought) and on parts you added before with physics - the
  car's body always comes first when it is in reach. Never on the moving parts
  of a suspension (axles, arms, wheels). If a part reaches nothing at all, a
  message says it will fall.
- Weld points (welds per frame point = weld points / 3), Max gap (the frame
  reaches 3x as far, at least 1 m), Strength / Unbreakable, No collisions.
  Strength is per weld beam: it breaks at that force and starts to bend at
  half of it. Default 40000 N (BeamNG mounts its own bumpers with 28000 N).
- "Crash protection for the first 2.5 s": after a spawn / reset nothing bends
  or breaks for 2.5 s while new parts settle, then normal damage returns.


HITCHES (fifth wheel, pintle, tow hitch)
----------------------------------------
- An attached hitch works like on its own vehicle: the semi's "Fifth Wheel"
  (us_semi) takes a semi trailer when you back under it, a "Pintle Hitch" and
  other hitches couple with the game's coupler key (L). Unhitch with the fifth
  wheel's handle or the radial menu.
- A hitch hangs on its virtual mount at its own mount points only (its rails,
  its frame points), so the fifth wheel plate tilts and slides like on the donor.
  last_load.log says "hitch fifthwheel_v2, held at its N mount points".
- A hitch only works with physics: a "Model only" part has no coupler point.
- Gooseneck hitches (Bolide, MD Series) have only 2 points of their own, and
  their model hangs on their car's frame / flatbed points. For such a part the
  mod brings a few of those points along (light, not colliding), so its model
  shows.
- A heavy trailer pulls through the hitch's welds: if it tears off, raise
  "Strength" in section 2 or tick "Unbreakable".

AERODYNAMICS (wings, spoilers, lips, splitters, diffusers)
----------------------------------------------------------
- An attached part's downforce and drag work like on its own vehicle: its
  aerodynamic triangles stay.
- Many BeamNG parts keep some (sometimes all) of their downforce on hidden
  triangles on their own car's body points (the Scintilla big wing: on its
  rear frame and front bumper; the Pessima / Wendover / Midsize big splitters,
  the ETKI small spoiler, lips, diffusers). The mod brings those points along
  (1 kg each, not colliding) and welds them to your car's body right there -
  the downforce goes into the car where it went on the donor.
- A point more than 1.2 m from your car's body (a wing's front balance beyond
  a short car's nose) gives no downforce. last_load.log says "downforce
  points welded to the car".
- A "Model only" part has no aerodynamics.

ENGINE SWAP  (folder ">> ENGINE SWAP")
-----------
A LOGIC swap: your engine's physics (block, mounts) stay, so nothing breaks or
flies off. The donor's power and torque curves, revs, inertia, sound and (if you
want) its model come over. The donor's tuning slots (ECU, internals, intake /
turbo, N2O) appear in the normal Parts menu under the engine, with their own
names, and the Engine row shows the donor engine's name. Your gearbox, exhaust,
engine mounts and oil pan stay yours (they hold the block); extra engine outputs
(air compressor, PTO on trucks) keep working.
- The donor's belt pulleys (and a supercharger's pulley) come with its model and
  spin with the revs. If you turn or resize the engine in the preview, they come
  as fixed models (turned and sized with the engine, but not spinning).
- SIZE: the engine preview has "Size (scale)" / "Size per axis X / Y / Z" like a
  part - only the model grows or shrinks (with its pulleys and tuning parts),
  the physics stay your engine's. The Installed tab shows the size.
- "Power (kW / Nm) by size" (on by default, under the size): a bigger engine has
  a bigger displacement - torque and power change with the engine's volume
  (width x length x height: x1.30 all round = x2.20, x0.80 = x0.51; at most x25).
  A turbo / supercharger boosts along with it, N2O keeps its own power. Engine
  friction and engine braking change with it too, so a small engine still idles.
  Off: the donor's power stays whatever the size.


SECOND ENGINE  (folder ">> ENGINE SWAP", "ADD AS A SECOND ENGINE")
-------------
Your engine stays, the picked engine comes next to it as a second one (like a
part with physics: place it, size it, ATTACH). The game's drivetrain can't let
two engines turn one shaft, so the second engine's torque - its own curve with
its ECU, intake and internals - is added to your engine's: both turn together
at the same rpm, so torque AND power add up (kW = torque x rpm). Its friction,
engine braking and inertia join too. Its pulleys spin with the revs.
- The Parts menu shows it as "Second engine N" with its own slots (ECU, intake,
  internals, gearbox...) - change them like any part.
- Its own turbo / supercharger, nitrous and sound don't work on their own (your
  engine's turbo / supercharger boosts both). Its gearbox is only a model.
- "Power (kW / Nm) by size" works for it too when you resize it.
- Untick sub parts you don't want (its gearbox...) in the preview's "Comes with".


GEARBOX SWAP  (folder ">> GEARBOX SWAP")
------------
Any gearbox (manual / automatic / DCT / CVT / sequential). Tick "Also enable the
universal drivetrain" so the power reaches the wheels with any gearbox.
- SIZE: the gearbox preview has "Size (scale)" / "Size per axis X / Y / Z" - the
  gearbox and the parts below it (transfer case...) grow or shrink, model and
  physics. The Installed tab shows the size.


TURBO / SUPERCHARGER  (folder ">> TURBO / SUPERCHARGER (logic)")
--------------------
Pick any vehicle's turbo or supercharger: its data (boost curve, wastegate,
inertia) and sounds (spool, BOV, whine) go onto your engine - also a swapped one.
Its settings (e.g. Wastegate Pressure) appear in the normal Tuning menu.


RADIATOR  (folder ">> RADIATOR (cooling, logic)")
--------
Your radiator stays; your engine gets the donor's cooling data (area,
effectiveness, coolant volume, fan, thermostat). Only for engines with
temperature simulation.


SUSPENSION
----------
- SUSPENSION SWAP (the orange button): the real donor suspension with its wheels,
  hubs, dampers, brakes and steering. It hangs on its own invisible virtual
  frame that is welded to your body, so a foreign axle can't tear the body
  apart. Live axles, links and coilovers are supported. Older swaps get a FIX
  button in section 3. If the new suspension's shafts can't find your drivetrain,
  the universal drivetrain switches on by itself.
- LOGIC (safer, never breaks): the button below it, "LOGIC: take over only the
  character" - the donor's spring, damper and sway bar rates go onto your own
  suspension. Section 5 adjusts front / rear separately: ride height
  (-20..+60 cm), springs x, dampers x, sway bar x.
- SECOND REAR AXLE (6 wheels): in the rear suspension folder press "ADD AS A
  SECOND REAR AXLE". Your rear suspension stays; the new axle comes behind it on
  its own virtual frame (move Y in section 2), with its own wheel names. Both rear
  axles are driven by the universal drivetrain (an inter-axle differential
  between them; lock it with the Rear locker).
- MORE AXLES: after the second rear axle the same button adds a third, fourth
  and fifth one (up to 5 rear axles, each 1.3 m further back). In the front
  suspension folder - "ADD AS A SECOND FRONT AXLE" (e.g. an 8x4 truck): it steers
  with its own steering cylinders and is driven only with FWD or AWD. An axle far
  behind the vehicle's body can also hang on an added part with physics (a long
  frame, say) or on another added axle's frame. "Restore original" (section 3)
  takes each one off.
- FRONT AS REAR: in the front suspension folder, "USE AS THE REAR SUSPENSION" -
  e.g. an off-roader's independent suspension (pickup_desert_suspension_IFS)
  instead of the solid rear axle. Its wheels become the rear ones (RL / RR) and
  are driven like them, its steering cylinders are locked straight; the
  universal drivetrain switches on. In the same folder, "ADD AS THE NEXT REAR
  AXLE (..., front used as rear)" adds it as a second, third... rear axle (up
  to 5).
- SUSPENSION SIZE: a suspension preview has "Size (scale)" (or "Size per axis
  X / Y / Z") - the suspension (arms, shocks, hubs) grows / shrinks, while the
  wheels and brakes keep their size and only move along with the hubs. E.g. X
  only - a wider track, Z only - a taller suspension (monster truck). The
  Installed list shows the suspension's size (e.g. x1.30); "Move" keeps it.
- SUBFRAME SWAP: the ">> FRONT SUBFRAME" / ">> REAR SUBFRAME" folders - the whole
  donor subframe with everything on it (suspension, hubs, wheels) in place of
  your subframe, with all its logic. The donor engine (of a mid-engined car)
  stays out - your own engine drives the new wheels through the universal
  drivetrain (tick it in the "Comes with" list and it comes as a part only, it
  does not run). If you took your subframe off in the Parts menu, put it back
  first. A suspension from another vehicle can still be swapped into that
  subframe afterwards (suspension folder) - it hangs on the new subframe.
  Removing the subframe swap takes that suspension with it. (Don't add a
  subframe as a separate part - its wheels fly off.)


SECTION 4 - UNIVERSAL DRIVETRAIN
--------------------------------
Everything after the gearbox (driveshaft, transfer case, differentials, half
shafts) is rebuilt from the real wheel positions:
- Driven wheels: RWD / FWD / AWD (center differential + front share).
- Differential type: open / lsd / viscous / locked; final drive.
- Lockable (locker): Front / Rear / Center (both axles together). A lockable
  diff has two modes: the chosen type and "locked" (both sides turn alike).
- Switchable 2WD / 4WD (part-time, AWD): a transfer case - 2WD (rear) or 4WD
  (front and rear locked 50 / 50). Starts in 2WD.
- Low range: High (1:1) or Low (ratio 1.5 - 4.5, default 2.72).
- "Switch while driving": 2WD / 4WD, High / Low, Front / Rear / Center,
  LOCK EVERYTHING / UNLOCK EVERYTHING. The game's "Toggle differential mode"
  key and its powertrain UI buttons work too.
- Works with 3-axle trucks (tandem) and dually wheels. Physics only - no
  driveshaft model is drawn.


SECTION 7 - CAR CUTTER (experimental)
-------------------------------------
Cut part of your vehicle off at a plane across it:
- "Cut position from the front (m)": where the plane is (an orange plane on the
  vehicle shows it, the red arrow points at the side that comes off).
- "Keep the FRONT" / "Keep the REAR", then CUT. The vehicle reloads.
- What is beyond the plane comes off: its beams, collisions, wheels and the
  parts that lie fully beyond it. A wheel goes or stays whole, by its hub.
- Models that cross the cut (the body shell, the interior) are cut for real:
  the mod reads the car's model file, removes what is beyond the plane and saves
  the cut models in BeamNG.drive/current/settings/partAttacher/cutmeshes/
  <model>/<cut>/ in your user folder (the first cut at a spot takes a second or two). The cut
  is open - you see inside the shell, like a real cut car. A model from a shared
  folder that can't be cut stays whole, or goes if most of it is beyond the plane.
  Those files can be deleted any time; the next cut makes them again.
- The wheels that stay are driven by the universal drivetrain (section 4).
- "What to cut": "Whole vehicle" (as before) or "Only picked parts" - tick parts
  in the list (e.g. only the bumper or only a door; "Filter" finds them by name)
  and the cut takes only those. Everything else stays whole, even beyond the
  cut. Cuts add up, each with its own parts (the list shows "(only N parts)",
  the mouse on it shows which).
- Parts you added and swapped suspensions are not cut: add another vehicle's
  suspension or parts at the cut to finish it. "Restore the whole vehicle"
  undoes the cut.
- HOLES: instead of "Plane", pick "Box", "Round" (a ball) or "Tube" (a solid
  cylinder): everything inside the shape is cut out, the rest of the vehicle
  stays (a round hole in a door, a box out of the roof, a tube through the
  whole body). Place it with "Position from the front / from the bottom / to
  the side", size it with "Width / Length / Height" (box) or "Diameter" (and
  "Tube length" and its direction: across, lengthwise or upright). The orange
  outline on the vehicle shows it. A wheel goes if its centre is inside. The
  models are cut along the shape (a round hole stays round), also a panel whose
  points are all outside a small hole.
- Turning: "Turn about the vertical", "Tilt forward / back" and "Lean to the side"
  (degrees) turn a box or a tube about its centre; a plane turns about the
  vehicle's middle at the cut (two turns: an angled cut). A ball needs none.
- Passengers (the game's occupants) and loads cut in two are taken out of the
  game's cargo system where they are cut: it set their springs and weights again
  half a second after the spawn and blew the car up.
- Models are looked for in the car's own folder and in the shared ones the game
  loaded for it (an ETK's body is in vehicles/common/etk).
- Cuts add up: every CUT adds one more (a plane and holes, any number of them:
  two planes keep only the middle). The list under it shows them; "Remove" takes
  one off, "Restore the whole vehicle" all of them. The models are cut by all of
  them together.
- A hole through a suspension mount (a shock tower): the wheel's torque points
  that were there move to the nearest kept body point, so the brakes and the
  drive still push on the car (they pushed on a cut-off point and blew it up).
  The suspension's own spring and shock there are cut off with it - that corner
  sinks.
- The load log says "car cutter: N nodes of the car beyond y ..." or "... inside
  the hole box / sphere / cyl ...".

SECTION 8 - FRONT END / BODY SWAP (tab "Body")
----------------------------------------------
"Front end only" puts the whole front of another vehicle on yours:
- Pick the donor in "Vehicle (donor)". Its front end parts are listed from its
  default parts (front bumper, bumper support, fenders, hood, headlights, grille,
  fog lights, front fascia, radiator support...) - untick what you don't want.
- "SPAWN FRONT END": all of them appear as ONE preview, each where it sits on
  its own car, with its own lights and sub parts. It starts centred on your car,
  its front at your car's front and, with "Auto size", as wide as your car's
  front. Move it and set its size in the Part tab, then ATTACH.
- It is installed as one part on one virtual mount. "Take my vehicle's own front
  parts off" (on by default) empties your bumper, fender, hood, headlight and
  grille slots, like the Parts menu; removing the front end in the Installed tab
  puts them back. "Move" turns it back into a preview.
- It takes damage like on its own car: the mount holds only the points where
  its parts were bolted to the donor's body, so the bumper, fenders and hood
  bend and break in a crash. "Strength" in section 2 sets how hard it holds on.

"Whole body (body swap)" puts another vehicle's whole body on your running gear:
- Its body parts are listed (shell, doors, hood, trunk, bumpers, fenders, lights,
  glass, interior...) - without its wheels, suspension, engine, gearbox, frame
  and fuel tank, which stay out of it.
- Under each body part its own parts are listed (doors, hood, trunk, bumpers,
  lights, glass, interior...): untick any you don't want, it is left out.
- "SPAWN BODY": one preview, centred on your car's body and, with "Auto size",
  as long and as wide as it (width and length sized separately). Move it and
  set its size in the Part tab, then ATTACH.
- "Hide my vehicle's own body" (on by default): your body and its panels stay
  only as the frame under the new one - invisible and not colliding; your
  wheels, suspension, engine and steering wheel still show and work.
- The new body hangs on your car at the points where the donor's suspension,
  engine and frame held it, so it bends and breaks like on its own car. Its
  lights work with your car's lights. Removing it in the Installed tab shows
  your own body again.

SECTION 9 - SAVED VEHICLES (tab "Saved")
----------------------------------------
Type a name and press "SAVE THIS VEHICLE": the whole vehicle with everything
you added (parts, swaps, drivetrain, electronics, paint) is saved in
settings/partAttacher/cars/<name>.json. The list below it: "Spawn" replaces
the vehicle you are in with that saved one (on any map), "Delete" (press twice)
removes it.

SECTION 10 - INTERIOR (tab "Interior")
--------------------------------------
Any steering wheel, shifter or seat from any vehicle in yours.
1. In the Interior tab pick your steering wheel, shifter or a seat.
2. The list below it has the parts of that kind from ALL vehicles (mods too), each
   with its vehicle. "Filter": type a vehicle or part name (e.g. "etk" or "sport").
   Click a part and the vehicle reloads with it. No need to pick a vehicle in
   section 1. The first time the list takes a while to build (a percentage shows),
   then it is saved.
Your part stays - its points, its place, its logic (the wheel turns with the
steering, the lever moves with the gears, you sit where you sat) - it just wears the
donor's models, moved to where yours was. A donor steering wheel is turned to your
steering column by itself (a truck's flat wheel in a car stands like your own wheel).
If it sits a bit off, pick it again: "Adjust X / Y / Z" moves it, "Pitch (X)",
"Roll (Y)", "Yaw (Z)" turn it (degrees, about its spot), then "Apply position".
"Put my own back" undoes it.

SAVING YOUR VEHICLE
-------------------
The game's own save works too (Vehicle Config > Save): everything the mod did -
parts, swaps, drivetrain, tuning, safety electronics, paint - is saved with the
vehicle, and it loads on any map. Part Attacher must be enabled when you load
such a vehicle.


ROCKET (JATO)
-------------
The "Rocket (JATO)" button in section 1 brings the pickup's JATO rocket as a preview:
place it, make it bigger or smaller with "Size" (a bigger rocket pushes harder - by its
nozzle area - and burns longer) and ATTACH it. Fire: hold Alt+J (rebind it in Options >
Controls) or "JATO" in the Powertrain menu. Its fuel lasts a few seconds; R (reset)
refills it.
Jet car (section 4, at the bottom - "Jet car (rocket on W)"): the rocket runs on the
throttle like the 1950s jet cars - the harder you press W, the harder it pushes (in a
forward gear or neutral, not in reverse), together with the engine. Set its fuel in
seconds at full thrust (5 - 600) and press "TURN ON / UPDATE". Alt+J still fires it at
full; R refills it.

LOWRIDER HYDRAULICS (section 5, at the bottom)
----------------------------------------------
Every wheel gets a hydraulic cylinder beside its spring. Set the travel (cm), the speed
and the stiffness and press "TURN ON / UPDATE". While driving: Alt + Numpad 8/2 - front
up / down, 9/3 - rear, 4/6 - lean left / right, 5/0 - the whole vehicle, Alt + Space -
hop (all cylinders out while held), Alt + Numpad 7 or "Maybach dance (5 s)" - the car
bounces for 5 seconds like an active suspension's "free driving" mode, level, in a
smooth wave about once a second (press again to stop). Every corner gets the same travel and the same
speed (the shortest cylinder sets them), so the car goes up and down level. Rebind the keys in Options >
Controls. "Reset the height" and R (reset) bring it back to the middle.
Down, a cylinder goes at most half its own length (a short one, like the Sunburst's front,
less than the travel set). It has a relief valve: it never pushes or pulls harder than
about 2.4 times its corner's weight, so at the end of the travel (the wheel on its bump
stop, the body on the ground) it gives way instead of throwing the car back up.
It sounds like the game's own lowrider hydraulics (Bluebuck, Grand Marshal): the pump
whines while the car goes up, the release valve hisses while it comes down - from the
trunk.

EV SWAP - ELECTRIC MOTOR (section 4, at the bottom)
--------------------------------------------------
The combustion engine becomes the game's own electric motor. Pick the power (kW) and
the battery (kWh) and press "MAKE IT ELECTRIC". Full torque up to 35 % of the top
revs, then constant power up to the revs the old engine had. The clutch and the
gearbox stay, a battery takes the fuel tanks' place. What else ran off the engine
(a truck's air compressor, a hydraulic pump) gets a small electric motor of its own on
the same battery; N2O, anti-lag and the engine brake come off. "Bring the combustion engine
back" undoes it all.

INDESTRUCTIBLE ENGINE, CLUTCH, RADIATOR (section 4, at the bottom)
------------------------------------------------------------------
Tick any of them and press APPLY (the vehicle reloads); untick and APPLY to undo.
- "Engine never breaks": not from over-revving, too much torque, water (hydrolock),
  overheating (head gasket, piston rings, bearings, a melted block), lack of oil or a
  crash. Its block no longer bends or breaks. It still stops without fuel or with the
  ignition off. Works for an electric motor (EV swap) too.
- "Clutch never slips or burns": the clutch holds three times the torque the strongest
  engine can give (power by size, a second engine and boost included) and never heats
  up, wears or breaks; the clutch pedal still disengages it. A DCT's clutches too. An
  automatic's torque converter slips as usual - that is how an automatic pulls away.
- "Extreme radiator - never overheats": coolant, oil, block and cylinders never get
  hotter than a healthy warm engine (95 C coolant), whatever the load, a damaged
  radiator or lost coolant.

SECTION 11 - WEIGHT (tab "Weight")
----------------------------------
"Total" - what the vehicle weighs (without fuel and cargo), in kg and lbs, and what
brings it: your vehicle's own parts (opens, the heaviest first; a hidden own body
weighs too), each added part, each swap (with its wheels, hubs, brakes and the
donor's frame points), the mod's helper points, and how much mass the stability
fix added.
"Added and swapped parts lighter by (percent)" (40 by default, at most 60):
everything the mod adds or swaps in (added parts, suspension and subframe swaps, a
gearbox swap) - 0 is the donor's own weight. "Your vehicle's own parts lighter by
(percent)" (0 by default, at most 50): the parts your vehicle had (body, engine,
interior...) - it speeds up and stops quicker; its suspension (hubs, arms, springs,
dampers, brakes) stays as it was, so the lighter vehicle sits a little higher and
firmer, like a real car with weight taken out. Either way the points get lighter
and the beams between them as much softer, so everything moves the same and stays
as stable; the tyres and hub axles keep their weight. APPLY -
the vehicle reloads; "Back to the real weight" sets both to 0.

EXHAUST - SMOKE AND SOUND (section 4, at the bottom)
---------------------------------------------------
Quickest: untick "Original engine's smoke" and press APPLY - your vehicle's own
engine exhaust lets out no smoke or sound any more, the added mufflers keep theirs.
In detail ("All exhausts (in detail)"):
every exhaust of the vehicle (the engine's, and each added muffler's) is in the list
with a tick and its number of outlets. Untick the ones you don't want smoke and sound
from - e.g. the engine's own exhaust after you put other mufflers on and smoke came
from under the engine too - and press APPLY (the vehicle reloads). "Show the outlets
on the vehicle": green - outlets on, red - off, the mouse on a row makes its outlets
bigger. With all of them off there is no smoke, and the exhaust sound comes from the
engine.

REAR WHEEL STEERING (4WS, section 5, at the bottom)
--------------------------------------------------
Like the Ibishu Pessima 2.0 ZX AWS: the rear wheels steer with the front ones. Every
rear wheel with its disc gets a kingpin of its own and a hydraulic tie rod, the
suspension or axle stays in place; the game's own rear wheel steering controller
drives the tie rod. Modes: by speed (slow the opposite way - a smaller turning
circle, fast the same way - more stable), like the Pessima (by the steering angle),
always the opposite way, or always the same way (crab walk). "Largest angle" is how
far the rear wheels turn at most (up to 45 deg; the by-speed mode holds it to a
few degrees at speed). Works on a solid axle and with a swapped rear
suspension too.

A DIFFERENT WHEEL ON EVERY CORNER (section 5, at the bottom)
------------------------------------------------------------
Press "TURN ON" - the vehicle reloads, and the game's Parts menu (ESC > Vehicle
Config) gets "- left" and "- right" next to "Front Wheels" and "Rear Wheels". Pick a
rim and tyre for every wheel (wheels of different sizes tilt the vehicle). "Turn off"
brings the usual slots back.


SECTION 6 - SAFETY ELECTRONICS
------------------------------
Tick what you want and press "INSTALL / UPDATE" (the vehicle reloads):
- ABS - the wheels never lock up when braking (all wheels).
- Traction control (TC) - cuts the throttle / brakes a spinning wheel.
- Stability control (ESC) - brakes wheels to stop sliding and spinning out.
  Generic settings, not tuned for the vehicle.
- 2-step (launch control) - holds the chosen rpm for a launch: standing still,
  hold the brake + full throttle, then let go of the brake.
- Line lock - holds the front brakes while the rear wheels spin (burnout).
While driving: TC / ESC modes (ESC + TC / TC / Off), 2-step and line lock are
switched in the radial menu (Vehicle features) or with the Options > Controls
keys "Toggle ESC mode", "Toggle Two-Step", "Toggle Line Lock". What the vehicle
already has of its own (its ESC / TC, 2-step) stays as it is.


MULTIPLAYER (BeamMP)
--------------------
- Put the mod zip in the server's Resources/Client folder: every player gets it
  from there.
- In ServerConfig.toml set MaxCars = 2 or more: a part preview is a vehicle of
  its own while you place it.
- Other players see your previews and your finished car (parts, swaps,
  drivetrain) like any edited vehicle.
- Before joining, disable your own local copy of Part Attacher in the Mod
  Manager if you have one (the server's copy has the same files).

LANGUAGE
--------
At the bottom of the window: "Language / Kalba" - English (default), Lithuanian,
German, Spanish, Italian, Russian, Chinese or Japanese. The choice is saved
(settings/partAttacher/settings.json). Chinese and Japanese use the game's own
Chinese / Japanese font. Translations: lua/ge/extensions/partAttacher/lang*.lua
"UI size" next to it makes the window's text and buttons bigger or smaller (x0.80 -
x2.00, applied when you let go of the slider; "x1" goes back). The window always
opens at the normal size.
A bigger size first asks in a small window in the middle of the screen: press
"APPROVE THIS SIZE" within 15 s, or the size before comes back.


TROUBLESHOOTING
---------------
- Auto undo: if the vehicle goes unstable (its physics blow up) within 20 s after
  a change made by the mod, the change is undone at once and the vehicle is put
  back as it was, upright where it stood.
- Every load of a modded vehicle writes  settings/partAttacher/last_load.log
  (what was built, what was left out, which nodes needed more mass). If a
  vehicle explodes or a part hangs loose, that file tells why - please attach it
  to bug reports.
- After changing mod files: Ctrl+L reloads Lua, Ctrl+R reloads the vehicle.
- "Instability detected": try the suspension LOGIC button instead of a geometry
  swap, or a donor closer in size to your vehicle.
- Other mods: the game runs every mod's vehicle loading and update code one after
  another, so one broken mod used to stop all the rest (a vehicle that never
  loads, swaps that do nothing). Part Attacher now catches such errors so the
  game goes on, and names the mod: a message once, "Faulty other mods: ..." under
  the window's title (the mouse on it shows each mod's file and error), and a
  line in beamng.log. If something doesn't work, switch that mod off. "Your
  vehicle did not load" there means another mod broke its loading.
- A part another mod brings that can't be read (data written wrong, e.g. a broken
  "slotType") is skipped on its own - the part list and the swap folders are built
  anyway - and its mod is named the same way ("The mod ... has a broken part ...").
  An error in the window itself shows in red under its title for a while ("Part
  Attacher error: ..." - send beamng.log to the author).

KNOWN LIMITATIONS (beta)
------------------------
- Suspension geometry swaps between very different vehicles can still be unstable.
- Leaf-spring suspensions: ride height / spring rate in the LOGIC mode may not change.
- Parts with no nodes and no model of their own (decals...) can't be added.
- Game updates may break parts of the mod; check for a new version.
