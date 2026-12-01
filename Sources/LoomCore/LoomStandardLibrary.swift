import Foundation
#if canImport(AppKit)
import AppKit
#endif

public enum LoomStandardLibrary {
    public static let format = LoomLibrary(name: "format", summary: "Formatting numbers, sizes and durations. Pure and available to every document.", functions: [
        LoomFunction("bytes", ["count"], parameterTypes: ["number"], returnType: "string?", example: "format.bytes(1536)", summary: "A byte count as B, KB, MB, GB or TB with one decimal: format.bytes(1536) is \"1.5 KB\"."),
        LoomFunction("duration", ["seconds"], parameterTypes: ["number"], returnType: "string?", example: "format.duration(65)", summary: "Seconds as m:ss or h:mm:ss: format.duration(65) is \"1:05\"."),
        LoomFunction("number", ["value"], parameterTypes: ["number"], returnType: "string?", example: "format.number(1234567)", summary: "An integer grouped the way the current locale writes it: format.number(1234567) is \"1,234,567\" in English."),
        LoomFunction("percent", ["fraction", "digits"], parameterTypes: ["number", "int"], optional: 1, returnType: "string?", example: "format.percent(0.256, 1)", summary: "A 0…1 fraction as a percentage: format.percent(0.256) is \"26%\", format.percent(0.256, 1) is \"25.6%\"."),
        LoomFunction("dateTime", ["seconds"], parameterTypes: ["number"], returnType: "string?", example: "format.dateTime(timestamp)", summary: "A timestamp (seconds since 1970) as a relative medium date and a short time in the system locale and time zone, as legacy DateFormatter rows show it: \"Today at 3:00 PM\", \"Mar 5, 2027 at 9:30 AM\" in English. nil for a missing timestamp."),
        LoomFunction("time", ["seconds"], parameterTypes: ["number"], returnType: "string?", example: "format.time(timestamp)", summary: "A timestamp (seconds since 1970) as a short time in the system locale and time zone: \"3:00 PM\" in English. nil for a missing timestamp."),
        LoomFunction("currency", ["amount", "currency"], parameterTypes: ["int", "string"], returnType: "string?", example: "format.currency(1999, \"USD\")", summary: "An amount in the currency's minor units (cents for USD) written with the currency's symbol, separators and number of digits: format.currency(1999, \"USD\") is \"$19.99\", format.currency(123456, \"EUR\") is \"1 234,56 €\", format.currency(1500, \"JPY\") is \"¥1,500\". Unknown currencies are written as USD."),
    ])

    public static let text = LoomLibrary(name: "text", summary: "Reading text typed by the user. Pure and available to every document.", functions: [
        LoomFunction("digits", ["text"], parameterTypes: ["string"], returnType: "string", example: "text.digits(\"1,2a3\")", summary: "Only the digits 0-9 of text: text.digits(\"1,2a3\") is \"123\"."),
        LoomFunction("number", ["text"], parameterTypes: ["string"], returnType: "int?", example: "text.number(\"1,234\")", summary: "The integer written by text's digits, or nil when it has none: text.number(\"1,234\") is 1234."),
        LoomFunction("withoutEmoji", ["text"], parameterTypes: ["string"], returnType: "string", example: "text.withoutEmoji(title)", summary: "text without the characters that are only emoji, as legacy rank and title fields filter typed text: text.withoutEmoji(\"Bot 🤖\") is \"Bot \"."),
    ])

    public static let time = LoomLibrary(name: "time", summary: "A clock for live documents (countdowns, typewriters, tickers) and async delays. Public: tick and now are main-queue timers that fire at most every 33 ms, frame follows the display, and sleep suspends an action; all stop when the screen closes. A source restarts when one of its arguments changes value. Motion belongs in animation and keyframes; use these only for content that changes with time.", functions: [
        LoomFunction("tick", ["intervalMs", "limit", "restart", "running"], parameterTypes: ["number", "int", "any", "bool"], optional: 3, kind: .source, returnType: "int", example: "state t = 0 from time.tick(500)", summary: "Counts 0, 1, 2, … every intervalMs (at least 33): state t = 0 from time.tick(500). With limit > 0 it stops after reaching limit, so a finished sequence costs nothing: time.tick(28, 300). A new restart value starts again from 0 (time.tick(33, 125, run) with run += 1 in a Replay button); running false pauses it with no timer, true resumes from the current count."),
        LoomFunction("now", ["intervalMs", "running"], parameterTypes: ["number", "bool"], optional: 2, kind: .source, returnType: "double", example: "state now = 0 from time.now(1000)", summary: "The current time in seconds since 1970, updated every intervalMs (default 1000, at least 33) on multiples of the interval, so a clock flips on the second: state now = 0 from time.now(1000). running false stops it."),
        LoomFunction("frame", ["maxFps", "restart", "running"], parameterTypes: ["number", "any", "bool"], optional: 3, kind: .source, returnType: "int", example: "state ms = 0 from time.frame()", summary: "Milliseconds of visible time since it started, once per display frame: state ms = 0 from time.frame(). It runs only while the view is on screen (not hidden, occluded or minimised) and pauses otherwise; maxFps caps the rate (0 = the display's; untrusted documents at most 30). restart and running work as in tick. Prefer keyframes and animation: they cost no main-thread time."),
        LoomFunction("sleep", ["ms"], parameterTypes: ["number"], kind: .async, returnType: "bool", example: "await time.sleep(500)", summary: "Suspends an action for ms milliseconds (clamped to 0…3600000) and resolves to true. Cancelled immediately when the screen closes or the await times out."),
        LoomFunction("cancelAwaits", kind: .action, example: "time.cancelAwaits()", summary: "Cancels all suspended actions in the current runtime."),
        LoomFunction("tzOffset", ["timestamp"], parameterTypes: ["number"], optional: 1, returnType: "int", example: "time.tzOffset()", summary: "Local time zone offset from UTC in seconds at the given epoch timestamp (default now)."),
        LoomFunction("dateParts", ["timestamp", "utc"], parameterTypes: ["number", "bool"], optional: 1, returnType: "record?", example: "time.dateParts(now)", summary: "Calendar components { year, month, day, hour, minute, second, weekday, tzOffset } in local time or UTC."),
    ])

    public static let motion = LoomLibrary(name: "motion", summary: "The system's motion preferences. A source only, public.", functions: [
        LoomFunction("reduced", [], kind: .source, returnType: "bool", example: "state reduce = false from motion.reduced()", summary: "True while System Settings > Accessibility > Display > Reduce motion is on, updated when it changes: state reduce = false from motion.reduced(). Branch on it where legacy checks accessibilityDisplayShouldReduceMotion (a fade instead of a push or a spring)."),
    ])

    public static let p2d = LoomLibrary(name: "p2d", summary: "Physics for views inside a Physics { } container (Loom2D). Actions, public. Element ids are the bodies' .id(...) values; velocities are in points per second. They do nothing when the host doesn't link Loom2D or no body has the id.", functions: [
        LoomFunction("push", ["id", "dx", "dy"], parameterTypes: ["string", "number", "number"], kind: .action, example: "p2d.push(\"card1\", 0, -900)", summary: "Adds (dx, dy) points per second to the body's velocity and wakes it: p2d.push(\"card1\", 0, -900)."),
        LoomFunction("velocity", ["id", "vx", "vy"], parameterTypes: ["string", "number", "number"], kind: .action, example: "p2d.velocity(\"ball\", 240, -320)", summary: "Sets the body's velocity in points per second."),
        LoomFunction("glide", ["id", "x", "y", "seconds"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "p2d.glide(\"hero\", 180, 240, 0.4)", summary: "Drive a kinematic body to a point on the visible physics clock, then send on arrive(id). A glide replaces any previous glide on the same body."),
        LoomFunction("spin", ["id", "degreesPerSecond"], parameterTypes: ["string", "number"], kind: .action, example: "p2d.spin(\"wheel\", 180)", summary: "Adds angular velocity to the body."),
        LoomFunction("place", ["id", "x", "y", "angle"], parameterTypes: ["string", "number", "number", "number"], optional: 1, kind: .action, example: "p2d.place(\"ball\", 160, 80)", summary: "Moves the body's centre to (x, y) in the container (and its angle in degrees), keeping its velocity."),
        LoomFunction("toss", ["id"], parameterTypes: ["string"], kind: .action, example: "p2d.toss(\"card1\")", summary: "Throws the body up with a random sideways velocity and spin (deterministic per world)."),
        LoomFunction("shake", ["strength"], parameterTypes: ["number"], optional: 1, kind: .action, example: "p2d.shake(800)", summary: "Kicks every dynamic body with a random impulse (strength in points per second, default 600)."),
        LoomFunction("gravity", ["x", "y"], parameterTypes: ["number", "number"], kind: .action, example: "p2d.gravity(0, 1600)", summary: "Sets the world's gravity in points per second squared and wakes every body."),
        LoomFunction("wake", [], kind: .action, example: "p2d.wake()", summary: "Wakes every body."),
        LoomFunction("reset", [], kind: .action, example: "p2d.reset()", summary: "Puts every body back at its laid-out frame with no velocity."),
        LoomFunction("burst", ["x", "y", "count", "power"], parameterTypes: ["number", "number", "int", "number"], optional: 2, kind: .action, example: "p2d.burst(180, 240, 120)", summary: "Throws confetti up from (x, y) in the container: count pieces (default 80) at up to power points per second (default 900). Drawn by one instanced Metal layer over the container, gone when they land and fade."),
        LoomFunction("confetti", ["count"], parameterTypes: ["int"], optional: 1, kind: .action, example: "p2d.confetti(150)", summary: "Rains confetti from the top edge of the container (count pieces, default 150)."),
        LoomFunction("motor", ["id", "speed"], parameterTypes: ["string", "number"], kind: .action, example: "p2d.motor(\"lift\", -80)", summary: "Sets the motor speed of the body's revolute, wheel (degrees per second) or prismatic (points per second) joints: p2d.motor(\"lift\", -80)."),
        LoomFunction("position", ["id", "everyMs"], parameterTypes: ["string", "number"], optional: 1, kind: .source, returnType: "[number]", example: "state ball = [0, 0] from p2d.position(\"ball\")", summary: "The body's centre [x, y] in container points, read back into state at most every everyMs (default 100, 0 = every frame) and once more when the world settles: state ball = [0, 0] from p2d.position(\"ball\"). Only a value that changed updates the slot."),
        LoomFunction("angle", ["id", "everyMs"], parameterTypes: ["string", "number"], optional: 1, kind: .source, returnType: "number", example: "state tilt = 0 from p2d.angle(\"plank\", 50)", summary: "The body's angle in degrees, read back like p2d.position: state tilt = 0 from p2d.angle(\"plank\", 50)."),
        LoomFunction("positions", ["everyMs"], parameterTypes: ["number"], optional: 1, kind: .source, returnType: "[string: [number]]", example: "state where = [:] from p2d.positions()", summary: "Every body with an .id as a record id: [x, y, angle], read back like p2d.position (default every 250 ms): state where = [:] from p2d.positions()."),
        LoomFunction("regionQuery", ["x1", "y1", "x2", "y2"], parameterTypes: ["number", "number", "number", "number"], returnType: "[string]", summary: "Returns up to 64 named bodies overlapping the axis-aligned rectangle in container points."),
        LoomFunction("pointQuery", ["x", "y"], parameterTypes: ["number", "number"], returnType: "string?", example: "let hit = p2d.pointQuery(x, y)", summary: "In an action: the id of the body under (x, y) in container points, or nil: let hit = p2d.pointQuery(x, y)."),
        LoomFunction("raycast", ["x1", "y1", "x2", "y2", "layers"], parameterTypes: ["number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = p2d.raycast(x1, y1, x2, y2)", summary: "In an action: the first body hit by the segment from (x1, y1) to (x2, y2) in container points as [\"id\": id, \"x\": x, \"y\": y, \"nx\": nx, \"ny\": ny], or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("shapeCast", ["radius", "x1", "y1", "x2", "y2", "layers"], parameterTypes: ["number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = p2d.shapeCast(12, x1, y1, x2, y2)", summary: "In an action: sweeps a circle of radius points from (x1, y1) to (x2, y2) and returns the first rigid body it touches as [\"id\": id, \"x\": x, \"y\": y, \"fraction\": f] (the circle's centre at contact, f from 0 to 1 along the sweep), or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("force", ["id", "fx", "fy", "x", "y"], parameterTypes: ["string", "number", "number", "number", "number"], optional: 2, kind: .action, example: "p2d.force(\"kite\", 0, -900)", summary: "Applies a force (kg·points/s²) for the next physics step at the body's centre or at the container point (x, y). Call it from on fixedTick."),
        LoomFunction("torque", ["id", "torque"], parameterTypes: ["string", "number"], kind: .action, example: "p2d.torque(\"wheel\", 5000)", summary: "Applies a torque (kg·points²/s²) for the next physics step."),
        LoomFunction("boxCast", ["width", "height", "x1", "y1", "x2", "y2", "layers", "ignore", "oneWay"], parameterTypes: ["number", "number", "number", "number", "number", "number", "any", "string", "bool"], optional: 3, returnType: "record?", example: "let hit = p2d.boxCast(20, 30, x, y, x + dx, y + dy, [\"ground\"], \"hero\")", summary: "In an action: sweeps an axis-aligned box width × height points with its centre from (x1, y1) to (x2, y2) and returns the first solid shape it touches as [\"id\":, \"x\":, \"y\": (the box centre at contact), \"fraction\": 0…1 along the sweep, \"nx\":, \"ny\": (the contact normal out of the obstacle), \"vx\":, \"vy\": (the obstacle's velocity, for moving platforms), \"oneWay\":], or nil. layers limits the obstacles, ignore skips one body (the mover itself), and oneWay: true also stops on one-way platforms when the box moves down onto them. The building block for kinematic character controllers written in Loom."),
        LoomFunction("keys", [], returnType: "[string]", example: "let held = p2d.keys()", summary: "In an action: the names of the keys held down now, sorted (\"left\", \"right\", \"up\", \"down\", \"space\", letters), for polling input in on fixedTick. A click in the container focuses it for keys."),
        LoomFunction("body", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let hero = p2d.body(\"hero\")", summary: "In an action: the body's state at the last step as [\"x\": x, \"y\": y, \"angle\": degrees, \"vx\": vx, \"vy\": vy] (centre in container points, velocity in points per second), or nil: let hero = p2d.body(\"hero\")."),
        LoomFunction("input", ["id", "move", "jump", "down"], parameterTypes: ["string", "number", "bool", "bool"], optional: 2, kind: .action, example: "p2d.input(\"hero\", 1, true)", summary: "Holds the input of a .body(.platformer) character until the next call: move -1…1, jump held (a press is buffered, a release cuts the jump short), down held (down with a jump drops through a one-way platform). It adds to the arrow keys when the character has keys: true."),
        LoomFunction("controller", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let hero = p2d.controller(\"hero\")", summary: "In an action: a .body(.platformer) character as [\"x\", \"y\", \"vx\", \"vy\", \"grounded\", \"state\", \"facing\", \"wall\", \"coyote\"] (centre and velocity in container points; state is \"idle\", \"run\", \"jump\" or \"fall\"), or nil."),
        LoomFunction("play", ["id", "clip", "restart"], parameterTypes: ["string", "string", "bool"], optional: 1, kind: .action, example: "p2d.play(\"hero\", \"attack\", true)", summary: "Switches a Sprite to a clip of its sprite sheet (restart: true replays it from the first frame). The Sprite's clip: argument takes over again when its value changes."),
        LoomFunction("cameraShake", ["amount"], parameterTypes: ["number"], optional: 1, kind: .action, example: "p2d.cameraShake(0.6)", summary: "Adds trauma 0…1 (default 0.5) to the Physics(camera:) shake; the offset grows with trauma squared and decays at the camera's shakeDecay per second."),
        LoomFunction("camera", [], returnType: "record?", example: "let view = p2d.camera()", summary: "In an action: the visible world rectangle of a Physics(camera:) container as [\"x\", \"y\", \"w\", \"h\"] in container points, or nil without a camera."),
        LoomFunction("time", [], returnType: "double", example: "let t = p2d.time()", summary: "In an action: the fixed-step game time in seconds (physics steps × step length, scaled by timeScale and stopped while paused)."),
        LoomFunction("path", ["x1", "y1", "x2", "y2", "diagonal"], parameterTypes: ["number", "number", "number", "number", "bool"], optional: 1, returnType: "[[number]]?", example: "let route = p2d.path(hx, hy, x, y)", summary: "In an action: an A* path over the collision grid of the container's Tilemaps from (x1, y1) to (x2, y2) in container points, as a list of [x, y] tile centres (straightened where the line is clear), or nil when no path exists. diagonal (default true) allows corner-safe diagonal steps."),
        LoomFunction("tile", ["x", "y", "layer"], parameterTypes: ["number", "number", "string"], optional: 1, returnType: "int", example: "let gid = p2d.tile(x, y, \"ground\")", summary: "In an action: the tile id at a container point (the first colliding layer, or the named layer), 0 for empty."),
        LoomFunction("setTile", ["x", "y", "id", "layer"], parameterTypes: ["number", "number", "int", "string"], optional: 1, kind: .action, example: "p2d.setTile(x, y, 0, \"ground\")", summary: "Changes the tile at a container point (0 clears it). The tile's chunk is redrawn and its colliders are merged again on the next step."),
        LoomFunction("objects", ["type"], parameterTypes: ["string"], optional: 1, returnType: "[record]", example: "let spawns = p2d.objects(\"spawn\")", summary: "In an action: the object layer entries of the container's Tilemaps (Tiled points and rectangles) as [\"id\", \"name\", \"type\", \"x\", \"y\", \"w\", \"h\", \"props\"] in container points, optionally only those of a type."),
        LoomFunction("jump", ["id", "power", "spin"], parameterTypes: ["string", "number", "number"], optional: 2, kind: .action, example: "p2d.jump(\"msg\")", summary: "Throws the body up with a random sideways velocity and spin; on a Text with .letters every letter jumps on its own spring and settles back into the static text: .onHover { if hovering { p2d.jump(\"msg\") } }. power in points per second (default 520), spin in degrees per second (default 540)."),
    ])

    public static let g3d = LoomLibrary(name: "g3d", summary: "Queries and physics actions for a Metal Scene3D(camera:) (Loom3D), public. Ids are the nodes' .id(...) values, positions are in world units. They read the scene of the view whose handler runs and return nil when the host doesn't link Loom3D or nothing matches.", functions: [
        LoomFunction("height", ["x", "z", "id"], parameterTypes: ["number", "number", "string"], optional: 1, returnType: "number?", example: "let y = g3d.height(4, 2, \"ground\")", summary: "Reads the visible surface height at world x and z. Omit id to use the first terrain. Returns nil outside the grid."),
        LoomFunction("normal", ["x", "z", "id"], parameterTypes: ["number", "number", "string"], optional: 1, returnType: "[number]?", example: "let slope = g3d.normal(4, 2)", summary: "Reads the world-space unit face normal at the terrain surface or nil outside the grid. Omit id to use the first terrain."),
        LoomFunction("sculpt", ["id", "x", "z", "radius", "amount"], parameterTypes: ["string", "number", "number", "number", "number"], kind: .action, example: "g3d.sculpt(\"ground\", 4, 2, 3, 0.5)", summary: "Raises or lowers terrain with a smooth radial falloff, updates affected chunks and wakes bodies. Changing the terrain arguments resets edits."),
        LoomFunction("position", ["id"], parameterTypes: ["string"], returnType: "[number]?", example: "let p = g3d.position(\"hero\")", summary: "In an action: the node's world position [x, y, z] at this frame (moving nodes included), or nil: let p = g3d.position(\"hero\")."),
        LoomFunction("hit", ["id", "tag", "margin"], parameterTypes: ["string", "string", "number"], optional: 1, returnType: "string?", example: "let hit = g3d.hit(\"hero\", \"car\", 0.1)", summary: "In an action: the id of the first node with .tag(tag) whose world box overlaps the box of node id (both shrunk by margin world units in x and z), or nil: if g3d.hit(\"hero\", \"car\", 0.1) != nil { dead = true }."),
        LoomFunction("pick", ["x", "y", "point"], parameterTypes: ["number", "number", "bool"], optional: 1, returnType: "any", example: "let hit = g3d.pick(x, y, true)", summary: "Returns the nearest node id under a scene point, or nil. Pass true for a record containing id and world x, y, z. Terrain hits follow the triangles and step walls."),
        LoomFunction("time", [], returnType: "double", example: "let t = g3d.time()", summary: "In an action: the scene clock in seconds (the time .move and tweens use)."),
        LoomFunction("velocity", ["id"], parameterTypes: ["string"], returnType: "[number]?", example: "let v = g3d.velocity(\"ball\")", summary: "In an action: the linear velocity [vx, vy, vz] of the node's .body3d in world units per second, or nil."),
        LoomFunction("pointQuery", ["x", "y", "z"], parameterTypes: ["number", "number", "number"], returnType: "string?", summary: "Returns a named physics body containing the world point, or nil."),
        LoomFunction("regionQuery", ["x1", "y1", "z1", "x2", "y2", "z2"], parameterTypes: ["number", "number", "number", "number", "number", "number"], returnType: "[string]", summary: "Returns up to 64 named physics bodies overlapping the axis-aligned world box."),
        LoomFunction("raycast", ["x1", "y1", "z1", "x2", "y2", "z2", "layers"], parameterTypes: ["number", "number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = g3d.raycast(0, 2, 0, 0, -2, 0)", summary: "In an action: the first .body3d shape hit by the segment from (x1, y1, z1) to (x2, y2, z2) as [\"id\": id, \"x\": x, \"y\": y, \"z\": z, \"nx\": nx, \"ny\": ny, \"nz\": nz], or nil. layers (a list of Scene3D(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("shapeCast", ["radius", "x1", "y1", "z1", "x2", "y2", "z2", "layers"], parameterTypes: ["number", "number", "number", "number", "number", "number", "number", "any"], optional: 1, returnType: "record?", example: "let hit = g3d.shapeCast(0.3, 0, 2, 0, 0, -2, 0)", summary: "In an action: sweeps a sphere of radius world units from (x1, y1, z1) to (x2, y2, z2) and returns the first rigid body as [\"id\":, \"x\":, \"y\":, \"z\":, \"nx\":, \"ny\":, \"nz\":, \"fraction\":] (the sphere centre at contact), or nil. layers (a list of Scene3D(layers:) names or a category bitmask) limits the hits to bodies in those layers."),
        LoomFunction("push", ["id", "dx", "dy", "dz"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.push(\"ball\", 0, 6, 0)", summary: "Adds (dx, dy, dz) world units per second to the body's velocity and wakes it: g3d.push(\"ball\", 0, 6, 0)."),
        LoomFunction("impulse", ["id", "x", "y", "z"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.impulse(\"crate\", 2, 0, 0)", summary: "Applies a linear impulse (kg·units/s) at the body's centre of mass, so heavier bodies move less."),
        LoomFunction("setVelocity", ["id", "vx", "vy", "vz"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.setVelocity(\"ball\", 0, 0, -4)", summary: "Sets the body's linear velocity in world units per second."),
        LoomFunction("spin", ["id", "x", "y", "z"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.spin(\"top\", 0, 360, 0)", summary: "Adds angular velocity in degrees per second about the world axes."),
        LoomFunction("place", ["id", "x", "y", "z"], parameterTypes: ["string", "number", "number", "number"], kind: .action, example: "g3d.place(\"ball\", 0, 2, 0)", summary: "Moves the body to (x, y, z), keeping its rotation, with no velocity."),
        LoomFunction("gravity", ["x", "y", "z"], parameterTypes: ["number", "number", "number"], kind: .action, example: "g3d.gravity(0, -9.81, 0)", summary: "Sets the scene's gravity in world units per second squared and wakes every body."),
        LoomFunction("drive", ["id", "throttle", "steer", "brake"], parameterTypes: ["string", "number", "number", "number"], optional: 2, kind: .action, example: "g3d.drive(\"car\", 1, -0.5)", summary: "Drives a .body3d(.vehicle): throttle -1…1 (reverse to full), steer -1…1 (left to right of the steer: angle), brake 0…1; it holds until the next drive."),
        LoomFunction("vehicle", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let car = g3d.vehicle(\"car\")", summary: "In an action: [\"speed\": forward speed, \"wheels\": n, \"contacts\": wheels on the ground, \"steer\": degrees] for a vehicle, or nil."),
        LoomFunction("walk", ["id", "vx", "vz"], parameterTypes: ["string", "number", "number"], kind: .action, example: "g3d.walk(\"hero\", 3, 0)", summary: "Sets the horizontal walking velocity of a .body3d(.character) in units per second; it keeps walking until the next walk: g3d.walk(\"hero\", 3, 0)."),
        LoomFunction("jump", ["id", "speed"], parameterTypes: ["string", "number"], optional: 1, kind: .action, example: "g3d.jump(\"hero\")", summary: "Makes a grounded .body3d(.character) jump with its jump: speed (or speed) in units per second; ignored in the air."),
        LoomFunction("grounded", ["id"], parameterTypes: ["string"], returnType: "bool?", example: "if g3d.grounded(\"hero\") == true { … }", summary: "In an action: whether the character stands on walkable ground, or nil for a node that is not a character."),
        LoomFunction("keys", [], returnType: "[string]", example: "let held = g3d.keys()", summary: "In an action: the names of the keys held down now, sorted (\"left\", \"right\", \"up\", \"down\", \"space\", letters), for polling input in on fixedTick. A click in the scene focuses it for keys."),
        LoomFunction("body", ["id"], parameterTypes: ["string"], returnType: "record?", example: "let b = g3d.body(\"bird\")", summary: "In an action: the body's state on the current physics step as [\"position\":, \"center\":, \"rotation\": [x, y, z, w], \"velocity\":, \"spin\": rad/s, \"forward\": -z, \"up\": +y, \"right\": +x, \"mass\":, \"awake\":] (vectors are [x, y, z] lists in world space), or nil."),
        LoomFunction("contacts", ["id"], parameterTypes: ["string"], returnType: "list", example: "for c in g3d.contacts(\"bird\") { … }", summary: "In an action: the shapes touching the body now (contact stay), up to 16, as [\"id\":, \"normal\": [x, y, z] pointing into the body, \"point\":, \"impulse\":]."),
        LoomFunction("overlap", ["center", "radius", "layers"], parameterTypes: ["any", "number", "any"], optional: 1, returnType: "list", example: "g3d.overlap([0, 1, 0], 2, [\"ground\"])", summary: "In an action: ids of bodies within radius of the [x, y, z] centre (up to 64, sorted); layers limits them."),
        LoomFunction("tickBudget", [], returnType: "record", example: "g3d.tickBudget().frozen", summary: "In an action: [\"budgetMs\":, \"lastMs\":, \"maxMs\":, \"frozen\":, \"diagnostic\":] for the document's on fixedTick; it freezes after repeated overruns."),
        LoomFunction("setCamera", ["eye", "target", "up", "fov"], parameterTypes: ["any", "any", "any", "number"], optional: 4, kind: .action, example: "g3d.setCamera([0, 5, 10], [0, 0, 0], [0, 1, 0])", summary: "Places the camera at eye [x, y, z] looking at target with the up vector (roll) and fov in degrees, overriding Scene3D(camera:) until g3d.setCamera() with no arguments. Call it from on tick for smooth motion; camera behaviours (chase, orbit) are written in Loom, see loom:chase."),
        LoomFunction("force", ["id", "force", "at"], parameterTypes: ["string", "any", "any"], optional: 1, kind: .action, example: "g3d.force(\"bird\", [0, 9.81, 0])", summary: "Applies a world-space force [x, y, z] in newtons for the current physics step, at the body's centre of mass or at the world point at:. Call it from on fixedTick."),
        LoomFunction("torque", ["id", "torque"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.torque(\"bird\", [0, 1, 0])", summary: "Applies a world-space torque [x, y, z] in newton-metres for the current physics step."),
        LoomFunction("applyImpulse", ["id", "impulse", "at"], parameterTypes: ["string", "any", "any"], optional: 1, kind: .action, example: "g3d.applyImpulse(\"bird\", [0, 2, 0])", summary: "Applies a world-space linear impulse [x, y, z] at the centre of mass or the world point at:."),
        LoomFunction("angularImpulse", ["id", "impulse"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.angularImpulse(\"top\", [0, 1, 0])", summary: "Applies a world-space angular impulse [x, y, z]."),
        LoomFunction("setSpin", ["id", "spin"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.setSpin(\"bird\", [0, 0, 0])", summary: "Sets the body's angular velocity [x, y, z] in radians per second."),
        LoomFunction("orient", ["id", "rotation"], parameterTypes: ["string", "any"], kind: .action, example: "g3d.orient(\"bird\", [0, 0, 0, 1])", summary: "Sets the body's rotation to the quaternion [x, y, z, w], keeping its position."),
        LoomFunction("motor", ["id", "speed"], parameterTypes: ["string", "number"], kind: .action, example: "g3d.motor(\"hinge\", 90)", summary: "Sets the motor speed of the body's .joint3d hinges (degrees per second) and sliders (units per second)."),
        LoomFunction("wake", [], kind: .action, example: "g3d.wake()", summary: "Wakes every body."),
        LoomFunction("reset", [], kind: .action, example: "g3d.reset()", summary: "Puts every body back where the document places it, with no velocity."),
        LoomFunction("cameraShake", ["amount"], parameterTypes: ["number"], optional: 1, kind: .action, example: "g3d.cameraShake(0.6)", summary: "Adds trauma 0…1 (default 0.5) to the follow camera's shake (amplitude shake: world units, decaying at shakeDecay per second)."),
        LoomFunction("navPath", ["x1", "y1", "z1", "x2", "y2", "z2"], parameterTypes: ["number", "number", "number", "number", "number", "number"], returnType: "[[number]]?", example: "let route = g3d.navPath(0, 0, 0, 6, 1, -4)", summary: "In an action: the shortest path over the scene's navmesh (the top faces of nodes with .navmesh()) as a list of [x, y, z] corners, from and to the nearest points on the mesh, or nil when they aren't connected."),
        LoomFunction("navNearest", ["x", "y", "z"], parameterTypes: ["number", "number", "number"], returnType: "[number]?", example: "let p = g3d.navNearest(x, 0, z)", summary: "In an action: the nearest point [x, y, z] on the scene's navmesh, or nil without one."),
        LoomFunction("navigate", ["id", "x", "y", "z", "speed"], parameterTypes: ["string", "number", "number", "number", "number"], optional: 1, kind: .action, example: "g3d.navigate(\"hero\", 4, 0, -3, 3)", summary: "Walks a .body3d(.character) along the navmesh path to the point at speed units per second (default 3), steering with g3d.walk on every physics step; on arrive3d(id) runs when it gets there. g3d.walk cancels it."),
        LoomFunction("fixedTime", [], returnType: "double", example: "let t = g3d.fixedTime()", summary: "In an action: the fixed-step physics time in seconds (scaled by timeScale, stopped while paused)."),
        LoomFunction("play", ["id", "clip", "loop", "blend", "speed"], parameterTypes: ["string", "string", "bool", "number", "number"], optional: 3, kind: .action, example: "g3d.play(\"hero\", \"run\", true, 0.2)", summary: "Starts playing an animation clip on a Model node, optionally looping, cross-fading over blend seconds, and setting speed."),
        LoomFunction("stop", ["id"], parameterTypes: ["string"], kind: .action, example: "g3d.stop(\"hero\")", summary: "Stops skeletal animation playback on a Model node."),
        LoomFunction("setSpeed", ["id", "speed"], parameterTypes: ["string", "number"], kind: .action, example: "g3d.setSpeed(\"hero\", 1.5)", summary: "Sets playback speed multiplier on a Model node."),
        LoomFunction("setTime", ["id", "seconds"], parameterTypes: ["string", "number"], kind: .action, example: "g3d.setTime(\"hero\", 0.4)", summary: "Seeks the active animation clip on a Model node to a time in seconds."),
        LoomFunction("jointPosition", ["id", "joint"], parameterTypes: ["string", "string"], returnType: "[number]?", example: "let hand = g3d.jointPosition(\"hero\", \"rightHand\")", summary: "In an action: returns the world position [x, y, z] of a joint on a Model node, or nil."),
        LoomFunction("clips", ["id"], parameterTypes: ["string"], returnType: "[string]", example: "let list = g3d.clips(\"hero\")", summary: "In an action: returns the animation clip names available on a Model node."),
        LoomFunction("joints", ["id"], parameterTypes: ["string"], returnType: "[string]", example: "let names = g3d.joints(\"hero\")", summary: "In an action: returns the joint names of a Model node's skeleton."),
    ])

    public static let audio = LoomLibrary(name: "audio", summary: "Game sound (LoomAudio): one-shot effects, loops, music with crossfades, volumes and 2D/3D positional sound, public. Names are sounds of the plugin package's assets/ (\"jump.wav\" or \"jump\"), sounds the host registered, or built-in ones (\"builtin:coin\"). Keys name loops started with audio.start; ids are elements' .id(...) values. They do nothing when the host doesn't link LoomAudio.", functions: [
        LoomFunction("play", ["name", "volume", "pan", "pitch"], parameterTypes: ["string", "number", "number", "number"], optional: 3, kind: .action, permission: "audio", example: "audio.play(\"builtin:coin\")", summary: "Plays a sound once: volume 0…1 (default 1), pan -1 (left)…1 (right), pitch 0.25…4 (playback rate, default 1). A sound already playing as many times as its voice limit stops its oldest copy."),
        LoomFunction("playAt", ["name", "position", "volume", "pitch"], parameterTypes: ["string", "[number]", "number", "number"], optional: 2, kind: .action, permission: "audio", example: "audio.playAt(\"builtin:hit\", [x, y])", summary: "Plays a sound once at a point: [x, y] in points of the view for 2D (panned and attenuated from the listener), [x, y, z] in world units in a Scene3D."),
        LoomFunction("playOn", ["id", "name", "volume", "pitch"], parameterTypes: ["string", "string", "number", "number"], optional: 2, kind: .action, permission: "audio", example: "audio.playOn(\"hero\", \"builtin:jump\")", summary: "Plays a sound once at the element or 3D node with that id, following it while it plays."),
        LoomFunction("start", ["key", "name", "volume", "pitch", "id"], parameterTypes: ["string", "string", "number", "number", "string"], optional: 3, kind: .action, permission: "audio", example: "audio.start(\"engine\", \"builtin:engine\", 0.6)", summary: "Starts a looping sound under key (replacing a loop with the same key); with id it follows that element or 3D node."),
        LoomFunction("stop", ["key", "fade"], parameterTypes: ["string", "number"], optional: 1, kind: .action, permission: "audio", example: "audio.stop(\"engine\")", summary: "Stops the loop with that key, or every voice of the sound with that name, fading out over fade seconds (default 0.05)."),
        LoomFunction("set", ["key", "volume", "pitch"], parameterTypes: ["string", "number", "number"], optional: 1, kind: .action, permission: "audio", example: "audio.set(\"engine\", 0.8, 1 + speed / 20)", summary: "Changes the volume and pitch of the loop with that key."),
        LoomFunction("music", ["name", "fade", "volume", "loop"], parameterTypes: ["string", "number", "number", "bool"], optional: 3, kind: .action, permission: "audio", example: "audio.music(\"builtin:music2\", 1.5)", summary: "Plays music, crossfading from the current track over fade seconds (default 1). Loops unless loop is false. The same track keeps playing."),
        LoomFunction("stopMusic", ["fade"], parameterTypes: ["number"], optional: 1, kind: .action, permission: "audio", example: "audio.stopMusic(2)", summary: "Fades the music out over fade seconds (default 1)."),
        LoomFunction("volume", ["bus", "value"], parameterTypes: ["string", "number"], kind: .action, permission: "audio", example: "audio.volume(\"music\", 0.4)", summary: "Sets the volume 0…1 of the \"master\", \"music\" or \"effects\" bus of this view."),
        LoomFunction("pause", [], kind: .action, permission: "audio", example: "audio.pause()", summary: "Pauses every sound and the music of this view where they are."),
        LoomFunction("resume", [], kind: .action, permission: "audio", example: "audio.resume()", summary: "Resumes what audio.pause() paused."),
        LoomFunction("stopAll", [], kind: .action, permission: "audio", example: "audio.stopAll()", summary: "Stops every sound of this view (not the music)."),
        LoomFunction("preload", ["names"], parameterTypes: ["[string]"], kind: .action, permission: "audio", example: "audio.preload([\"jump\", \"coin\"])", summary: "Decodes and prepares sounds now so their first play starts without delay."),
        LoomFunction("duration", ["name"], parameterTypes: ["string"], returnType: "double?", permission: "audio", example: "let d = audio.duration(\"jump\")", summary: "In an action: the sound's length in seconds, or nil when it isn't available."),
        LoomFunction("playing", ["key"], parameterTypes: ["string"], returnType: "bool", permission: "audio", example: "if !audio.playing(\"engine\") { … }", summary: "In an action: whether the loop with that key, or any voice of the sound with that name, is playing."),
        LoomFunction("voices", [], returnType: "int", permission: "audio", example: "let n = audio.voices()", summary: "In an action: the number of voices this view is playing."),
    ])

    public static let scroll = LoomLibrary(name: "scroll", summary: "Scrolling a ScrollView from an action, public: to an edge, to an element or to an offset. The scroll happens after the action's changes are laid out, so a row the action appends can be the target. Ids are .id(...) values; a row of a lazy list that is not realised yet is realised first. Read the offset with ScrollView(offset: $y) and the extents with .geometry($g).", functions: [
        LoomFunction("to", ["id", "anchor", "animated"], parameterTypes: ["string", "string", "bool"], optional: 2, kind: .action, example: "scroll.to(\"chat\", \"bottom\")", summary: "When id names a ScrollView: scrolls it to an edge, anchor \"top\" (the default) or \"bottom\" (\"leading\" or \"trailing\" for a horizontal one); \"bottom\" also pins a ScrollView(anchor: .bottom) list to the bottom again. When id names a view inside a ScrollView: scrolls the nearest one so the view is shown, anchor \"nearest\" (the default: only as far as needed), \"top\", \"center\" or \"bottom\". animated defaults to true. Does nothing when no view has the id."),
        LoomFunction("toOffset", ["id", "offset", "animated"], parameterTypes: ["string", "number", "bool"], optional: 1, kind: .action, example: "scroll.toOffset(\"feed\", 0, false)", summary: "Scrolls the ScrollView with that id to offset points from its top (from its leading edge when horizontal), clamped to its content. animated defaults to true."),
    ])

    public static var pluginActions: [String: ([Value], LoomCall) -> Void] = [:]
    public static var pluginQueries: [String: ([Value]) -> Value] = [:]
    public static var scopedPluginQueries: [String: ([Value], AnyObject?) -> Value] = [:]
    public static var pluginSources: [String: ([Value], LoomCall, @escaping (Value) -> Void) -> () -> Void] = [:]

    public static var reduceMotionOverride: Bool?

    static var reduceMotion: Bool {
        if let o = reduceMotionOverride { return o }
        #if canImport(AppKit)
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        return false
        #endif
    }

    static let minimumTickMs = 33.0
    static var clockFactory: ((Double, Bool, @escaping () -> Bool) -> () -> Void)?

    static func clock(intervalMs: Double, aligned: Bool, fire: @escaping () -> Bool) -> () -> Void {
        if let clockFactory { return clockFactory(intervalMs, aligned, fire) }
        let interval = max(minimumTickMs, intervalMs.isFinite ? intervalMs : 1000) / 1000
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let first = aligned ? interval - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: interval) : interval
        timer.schedule(deadline: .now() + first, repeating: interval, leeway: .milliseconds(Int(min(interval * 100, 50))))
        timer.setEventHandler { if !fire() { timer.cancel() } }
        timer.resume()
        return { timer.cancel() }
    }

    private static let formatLock = NSLock()
    private static let utcTimeZone = TimeZone(secondsFromGMT: 0) ?? .current
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utcTimeZone
        return calendar
    }()
    private static var cachedLocalTimeZone: TimeZone = .current
    private static var localCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = cachedLocalTimeZone
        return calendar
    }()

    static let grouping: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale.current
        f.numberStyle = .decimal
        return f
    }()

    static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.timeZone = .autoupdatingCurrent
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.timeZone = .autoupdatingCurrent
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static let byteUnits = ["B", "KB", "MB", "GB", "TB"]
    private static let percentFormats = ["%.0f%%", "%.1f%%", "%.2f%%", "%.3f%%", "%.4f%%"]

    struct Currency {
        let symbol: String
        let thousands: String
        let decimal: String
        let left: Bool
        let space: Bool
        let digits: Int
        let unit: UInt

        init(symbol: String, thousands: String, decimal: String, left: Bool, space: Bool, digits: Int) {
            self.symbol = symbol
            self.thousands = thousands
            self.decimal = decimal
            self.left = left
            self.space = space
            self.digits = digits
            var factor: UInt = 1
            for _ in 0 ..< digits { factor *= 10 }
            self.unit = factor
        }
    }

    private static let defaultCurrency = Currency(symbol: "$", thousands: ",", decimal: ".", left: true, space: false, digits: 2)

    static let currencies: [String: Currency] = [
        "USD": defaultCurrency,
        "EUR": Currency(symbol: "€", thousands: "\u{00A0}", decimal: ",", left: false, space: true, digits: 2),
        "GBP": Currency(symbol: "£", thousands: ",", decimal: ".", left: true, space: false, digits: 2),
        "RUB": Currency(symbol: "₽", thousands: "\u{00A0}", decimal: ",", left: false, space: true, digits: 2),
        "UAH": Currency(symbol: "₴", thousands: "\u{00A0}", decimal: ",", left: false, space: false, digits: 2),
        "INR": Currency(symbol: "₹", thousands: ",", decimal: ".", left: true, space: false, digits: 2),
        "CNY": Currency(symbol: "¥", thousands: ",", decimal: ".", left: true, space: false, digits: 2),
        "JPY": Currency(symbol: "¥", thousands: ",", decimal: ".", left: true, space: false, digits: 0),
        "KRW": Currency(symbol: "₩", thousands: ",", decimal: ".", left: true, space: false, digits: 0),
        "BRL": Currency(symbol: "R$", thousands: ".", decimal: ",", left: true, space: true, digits: 2),
        "TRY": Currency(symbol: "TL", thousands: ".", decimal: ",", left: false, space: true, digits: 2),
        "CHF": Currency(symbol: "CHF", thousands: "'", decimal: ".", left: false, space: true, digits: 2),
        "IDR": Currency(symbol: "Rp", thousands: ".", decimal: ",", left: true, space: false, digits: 2),
        "XTR": Currency(symbol: "", thousands: ",", decimal: ".", left: true, space: false, digits: 0),
        "TON": Currency(symbol: "", thousands: ",", decimal: ".", left: true, space: false, digits: 9),
    ]

    private static func resolvedCurrency(_ code: String) -> Currency {
        if let direct = currencies[code] { return direct }
        if code.utf8.contains(where: { $0 >= 97 && $0 <= 122 }) {
            return currencies[code.uppercased()] ?? defaultCurrency
        }
        return defaultCurrency
    }

    private static func appendUnsigned(_ value: UInt, into bytes: inout [UInt8]) {
        if value < 10 {
            bytes.append(UInt8(48 + value))
            return
        }
        var digits: [UInt8] = []
        digits.reserveCapacity(20)
        var current = value
        while current > 0 {
            digits.append(UInt8(48 + current % 10))
            current /= 10
        }
        for digit in digits.reversed() {
            bytes.append(digit)
        }
    }

    static func currency(_ amount: Int, _ code: String) -> String {
        let c = resolvedCurrency(code)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        if amount < 0 { bytes.append(45) }
        if c.left {
            bytes.append(contentsOf: c.symbol.utf8)
            if c.space { bytes.append(32) }
        }
        let magnitude = amount.magnitude
        let whole = magnitude / c.unit
        if whole < 1000 {
            appendUnsigned(whole, into: &bytes)
        } else {
            var reversedDigits: [UInt8] = []
            reversedDigits.reserveCapacity(20)
            var current = whole
            while current > 0 {
                reversedDigits.append(UInt8(48 + current % 10))
                current /= 10
            }
            let count = reversedDigits.count
            for i in 0 ..< count {
                if i > 0 && (count - i) % 3 == 0 {
                    bytes.append(contentsOf: c.thousands.utf8)
                }
                bytes.append(reversedDigits[count - 1 - i])
            }
        }
        if c.digits > 0 {
            bytes.append(contentsOf: c.decimal.utf8)
            var frac = magnitude % c.unit
            let start = bytes.count
            bytes.append(contentsOf: repeatElement(48, count: c.digits))
            var cursor = start + c.digits - 1
            while frac > 0 && cursor >= start {
                bytes[cursor] = UInt8(48 + frac % 10)
                frac /= 10
                cursor -= 1
            }
        }
        if !c.left {
            if c.space { bytes.append(32) }
            bytes.append(contentsOf: c.symbol.utf8)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func formatDateTime(_ date: Date) -> String {
        formatLock.lock()
        defer { formatLock.unlock() }
        return dateTimeFormatter.string(from: date)
    }

    private static func formatTime(_ date: Date) -> String {
        formatLock.lock()
        defer { formatLock.unlock() }
        return timeFormatter.string(from: date)
    }

    private static func formatNumber(_ value: Int64) -> String {
        formatLock.lock()
        defer { formatLock.unlock() }
        return grouping.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static func formatDateParts(_ date: Date, utc: Bool) -> Value {
        let components: DateComponents
        let offset: Int
        formatLock.lock()
        if utc {
            components = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            offset = 0
        } else {
            let tz = TimeZone.current
            if cachedLocalTimeZone != tz {
                cachedLocalTimeZone = tz
                localCalendar.timeZone = tz
            }
            components = localCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
            offset = tz.secondsFromGMT(for: date)
        }
        formatLock.unlock()
        return .record([
            "year": .int(components.year ?? 1970),
            "month": .int(components.month ?? 1),
            "day": .int(components.day ?? 1),
            "hour": .int(components.hour ?? 0),
            "minute": .int(components.minute ?? 0),
            "second": .int(components.second ?? 0),
            "weekday": .int(components.weekday ?? 1),
            "tzOffset": .int(offset),
        ])
    }

    private static func formatBytes(_ n: Double) -> String {
        var v = max(0, n)
        var i = 0
        while v >= 1024 && i < byteUnits.count - 1 {
            v /= 1024
            i += 1
        }
        if i == 0 { return "\(Int(v)) B" }
        let tenths = (v * 10).rounded()
        if tenths < 9_007_199_254_740_992 {
            let scaled = Int64(tenths)
            let whole = scaled / 10
            let frac = scaled % 10
            return frac == 0 ? "\(whole) \(byteUnits[i])" : "\(whole).\(frac) \(byteUnits[i])"
        }
        let rounded = tenths / 10
        return (rounded == rounded.rounded() ? String(format: "%.0f", rounded) : String(format: "%.1f", rounded)) + " " + byteUnits[i]
    }

    private static func formatDuration(_ n: Double) -> String {
        let total = Int(max(0, min(n, 1e9)))
        let h = total / 3600
        let m = total / 60 % 60
        let s = total % 60
        var bytes: [UInt8] = []
        bytes.reserveCapacity(12)
        if h > 0 {
            appendUnsigned(UInt(h), into: &bytes)
            bytes.append(58)
            bytes.append(UInt8(48 + m / 10))
            bytes.append(UInt8(48 + m % 10))
        } else {
            appendUnsigned(UInt(m), into: &bytes)
        }
        bytes.append(58)
        bytes.append(UInt8(48 + s / 10))
        bytes.append(UInt8(48 + s % 10))
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func formatPercent(_ f: Double, digits: Int) -> String {
        let pct = f * 100
        if digits == 0 && abs(pct) < 9_007_199_254_740_992 {
            let rounded = pct.rounded(.toNearestOrEven)
            let integer = Int64(rounded)
            if integer == 0 && rounded.sign == .minus { return "-0%" }
            return "\(integer)%"
        }
        return String(format: percentFormats[digits], pct)
    }

    private static func digitsOnly(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            var out: [UInt8] = []
            for byte in text.utf8 where byte >= 48 && byte <= 57 {
                out.append(byte)
            }
            return String(decoding: out, as: UTF8.self)
        }
        return String(text.filter { $0.isASCII && $0.isNumber })
    }

    private static func parseDigitNumber(_ text: String) -> Int? {
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            var count = 0
            var result = 0
            for byte in text.utf8 where byte >= 48 && byte <= 57 {
                result = result * 10 + Int(byte - 48)
                count += 1
                if count == 18 { break }
            }
            return count > 0 ? result : nil
        }
        var count = 0
        var result = 0
        for ch in text where ch.isASCII && ch.isNumber {
            guard let scalar = ch.unicodeScalars.first else { continue }
            result = result * 10 + Int(scalar.value - 48)
            count += 1
            if count == 18 { break }
        }
        return count > 0 ? result : nil
    }

    private static func withoutEmoji(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text }
        return String(text.filter { !isOnlyEmoji($0) })
    }

    static func resumes(_ args: [Value], _ call: LoomCall, restartIndex i: Int) -> Bool {
        guard let previous = call.previous else { return false }
        return (i < previous.count ? previous[i] : .null) == (i < args.count ? args[i] : .null)
    }

    static func date(_ args: [Value]) -> Date? {
        guard let n = args.first?.asDouble, n.isFinite, abs(n) < 1e12 else { return nil }
        return Date(timeIntervalSince1970: n)
    }

    static func isOnlyEmoji(_ character: Character) -> Bool {
        var needsVariationSelector = false
        for scalar in character.unicodeScalars {
            if needsVariationSelector {
                guard scalar.value == 0xFE0F else { return false }
                needsVariationSelector = false
                continue
            }
            if !isEmojiScalar(scalar) && mayBeEmojiScalar(scalar) {
                needsVariationSelector = true
            } else if !isEmojiScalar(scalar) && scalar.value != 0x200D {
                return false
            }
        }
        return !needsVariationSelector
    }

    static func isEmojiScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isEmoji && scalar.properties.isEmojiPresentation { return true }
        switch scalar.value {
        case 0x1F600...0x1F64F, 0x1F300...0x1F5FF, 0x1F680...0x1F6FF, 0x1F1E6...0x1F1FF, 0xE0020...0xE007F, 0xFE00...0xFE0F, 0x1F900...0x1F9FF, 0x1F018...0x1F0F5, 0x1F200...0x1F270, 9100...9300, 8400...8447, 0x1F004, 0x1F18E, 0x1F191...0x1F19A, 0x1F5E8, 0x1FA70...0x1FA73, 0x1FA78...0x1FA7A, 0x1FA80...0x1FA82, 0x1FA90...0x1FA95, 0x1F382, 0x1FAF1, 0x1FAF2:
            return true
        case 0x2603, 0x265F, 0x267E, 0x2692, 0x26C4, 0x26C8, 0x26CE, 0x26CF, 0x26D1...0x26D3, 0x26E9, 0x26F0...0x26F9, 0x2705, 0x270A, 0x270B, 0x2728, 0x274E, 0x2753...0x2755, 0x274C, 0x2795...0x2797, 0x27B0, 0x27BF:
            return true
        default:
            return false
        }
    }

    static func mayBeEmojiScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2A, 0x23, 0x30...0x39, 0xA9, 0xAE, 0x2600...0x26FF, 0x2700...0x27BF, 0x1F100...0x1F1FF:
            return true
        case 0x203C, 0x2049, 0x2122, 0x2194...0x2199, 0x21A9, 0x21AA, 0x2139, 0x2328, 0x231A, 0x231B, 0x24C2, 0x25AA, 0x25AB, 0x25B6, 0x25FB...0x25FE, 0x25C0, 0x2934, 0x2935, 0x2B05...0x2B07, 0x2B1B...0x2B1E, 0x2B50, 0x2B55, 0x3030, 0x3297, 0x3299:
            return true
        default:
            return false
        }
    }

    static func implement(_ l: LoomLibraries) {
        for f in p2d.functions + g3d.functions + audio.functions + scroll.functions {
            let name = f.name
            switch f.kind {
            case .action: l.implementAction(name) { args, call in pluginActions[name]?(args, call) }
            case .pure: l.implement(name) { args in pluginQueries[name]?(args) ?? .null }
            case .source: l.implementSource(name) { args, call, emit in pluginSources[name]?(args, call, emit) ?? {} }
            case .async: break
            }
        }
        l.implementSource("time.tick") { args, call, emit in
            let limit = max(0, args.count > 1 ? (args[1].asInt ?? 0) : 0)
            let running = args.count > 3 ? args[3].isTruthy : true
            let resume = resumes(args, call, restartIndex: 2)
            var count = resume ? max(0, call.current.asInt ?? 0) : 0
            if !resume { emit(.int(0)) }
            guard running, limit == 0 || count < limit else { return {} }
            return clock(intervalMs: args.first?.asDouble ?? 1000, aligned: false) {
                count += 1
                emit(.int(count))
                return limit == 0 || count < limit
            }
        }
        l.implementSource("motion.reduced") { _, _, emit in
            emit(.bool(reduceMotion))
            #if canImport(AppKit)
            let center = NSWorkspace.shared.notificationCenter
            let token = center.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
                emit(.bool(reduceMotion))
            }
            return { center.removeObserver(token) }
            #else
            return {}
            #endif
        }
        l.implementSource("time.now") { args, _, emit in
            emit(.double(Date().timeIntervalSince1970))
            guard args.count < 2 || args[1].isTruthy else { return {} }
            return clock(intervalMs: args.first?.asDouble ?? 1000, aligned: true) {
                emit(.double(Date().timeIntervalSince1970))
                return true
            }
        }
        l.implementAction("time.cancelAwaits") { _, call in call.cancelPendingAwaits() }
        l.implement("time.tzOffset") { args in
            let at = date(args) ?? Date()
            return .int(TimeZone.current.secondsFromGMT(for: at))
        }
        l.implement("time.dateParts") { args in
            guard let at = date(args) else { return .null }
            let utc = args.count > 1 ? args[1].isTruthy : false
            return formatDateParts(at, utc: utc)
        }
        l.implementAsync("time.sleep") { args, call in
            let raw = args.first?.asDouble ?? 0
            let ms = raw.isFinite ? max(0, min(3_600_000, raw)) : 0
            if ms <= 0 {
                call.reply(.bool(true))
                return
            }
            let item = DispatchWorkItem { call.reply(.bool(true)) }
            call.onCancel { item.cancel() }
            DispatchQueue.main.asyncAfter(deadline: .now() + ms / 1000.0, execute: item)
        }
        l.implementSource("time.frame") { args, call, emit in
            let running = args.count > 2 ? args[2].isTruthy : true
            let resume = resumes(args, call, restartIndex: 1)
            var elapsed = resume ? max(0, call.current.asDouble ?? 0) : 0
            if !resume { emit(.int(0)) }
            guard running, let driver = call.origin as? LoomFrameDriver else { return {} }
            return driver.loomFrames(maxFps: args.first?.asDouble ?? 0) { dt in
                guard dt > 0 else { return }
                elapsed += min(dt, 0.25) * 1000
                emit(.int(Int(elapsed.rounded())))
            }
        }
        l.implement("format.dateTime") { args in
            date(args).map { .string(formatDateTime($0)) } ?? .null
        }
        l.implement("format.currency") { args in
            guard args.count == 2, let amount = args[0].asInt else { return .null }
            return .string(currency(amount, args[1].text))
        }
        l.implement("format.time") { args in
            date(args).map { .string(formatTime($0)) } ?? .null
        }
        l.implement("text.digits") { args in
            .string(digitsOnly(args.first?.text ?? ""))
        }
        l.implement("text.withoutEmoji") { args in
            .string(withoutEmoji(args.first?.text ?? ""))
        }
        l.implement("text.number") { args in
            parseDigitNumber(args.first?.text ?? "").map { .int($0) } ?? .null
        }
        l.implement("format.bytes") { args in
            guard let n = args.first?.asDouble, n.isFinite else { return .null }
            return .string(formatBytes(n))
        }
        l.implement("format.duration") { args in
            guard let n = args.first?.asDouble, n.isFinite else { return .null }
            return .string(formatDuration(n))
        }
        l.implement("format.number") { args in
            guard let n = args.first?.asDouble, n.isFinite, abs(n) < 1e18 else { return .null }
            return .string(formatNumber(Int64(n.rounded())))
        }
        l.implement("format.percent") { args in
            guard let f = args.first?.asDouble, f.isFinite else { return .null }
            let digits = max(0, min(4, args.count > 1 ? (args[1].asInt ?? 0) : 0))
            return .string(formatPercent(f, digits: digits))
        }
    }
}
