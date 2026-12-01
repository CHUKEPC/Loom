import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let softBodies = LoomGalleryPage(id: "physics-soft-bodies", title: "Soft bodies & jelly", summary: "Drag the rings into the chute and compare their compressibility.", source: #"""
import p2d

VStack(spacing: 10, alignment: .leading) {
    Text("Soft bodies & jelly").font(.title)
    Text("Drag the rings through the chute. Blue holds more air than pink.").font(.caption).color(.secondary)
    Button("Reset") { p2d.reset() }
    Physics(gravity: [0, 620], seed: 17) {
        Rect().fill("#65728d").frame(width: 162, height: 20).offset(x: 0, y: 167).cornerRadius(10).body(.static)
        Rect().fill("#65728d").frame(width: 162, height: 20).offset(x: 238, y: 167).cornerRadius(10).body(.static)
        Circle().fill("#6cbcff").frame(width: 98, height: 98).offset(x: 70, y: 26)
            .body(.soft, pressure: 1, compressibility: 0.06, minArea: 0.62, stiffness: 0.7, particles: 24, drag: true).id("air")
        Circle().fill("#fb84b2").frame(width: 98, height: 98).offset(x: 230, y: 25)
            .body(.soft, pressure: 1, compressibility: 5, minArea: 0.42, stiffness: 0.35, particles: 24, drag: true).id("jelly")
    }.frame(width: 400, height: 316).background("#182234").cornerRadius(12).clip()
}.padding(16)
"""#)

    static let ropesAndCloth = LoomGalleryPage(id: "physics-ropes-cloth", title: "Ropes & cloth", summary: "Drag the chain and pull the pinned net apart.", source: #"""
import p2d

VStack(spacing: 10, alignment: .leading) {
    Text("Ropes & cloth").font(.title)
    Text("Drag a link or pull the net until a seam tears.").font(.caption).color(.secondary)
    Button("Reset") { p2d.reset() }
    Physics(gravity: [0, 320]) {
        Rect().fill("#7ce7ca").frame(width: 150, height: 8).offset(x: 34, y: 58)
            .body(.chain, particles: 16, pinned: true, tear: 1.75, drag: true).id("chain")
        Rect().fill("#f39c67").frame(width: 166, height: 112).offset(x: 202, y: 62)
            .body(.cloth, particles: 48, pinned: true, tear: 1.48, drag: true).id("net")
        Rect().fill("#596780").frame(width: 154, height: 14).offset(x: 145, y: 262).cornerRadius(7).body(.static)
    }.frame(width: 400, height: 310).background("#182234").cornerRadius(12).clip()
}.padding(16)
"""#)

    static let fluidsAndParticles = LoomGalleryPage(id: "physics-fluids-particles", title: "Fluids & particles", summary: "Drag droplets and grains through a split basin.", source: #"""
import p2d

VStack(spacing: 10, alignment: .leading) {
    Text("Fluids & particles").font(.title)
    Text("Drag the cyan droplets or the amber grains.").font(.caption).color(.secondary)
    Button("Reset") { p2d.reset() }
    Physics(gravity: [0, 430], seed: 71) {
        Rect().fill("#5e708e").frame(width: 10, height: 200).offset(x: 195, y: 110).cornerRadius(5).body(.static)
        Rect().fill("#5e708e").frame(width: 103, height: 12).offset(x: 42, y: 172).rotation(20).cornerRadius(6).body(.static)
        Rect().fill("#5e708e").frame(width: 103, height: 12).offset(x: 256, y: 172).rotation(-20).cornerRadius(6).body(.static)
        Rect().fill("#74dcf2").frame(width: 108, height: 96).offset(x: 41, y: 24).body(.fluid, particles: 32, drag: true).id("water")
        Rect().fill("#ffd179").frame(width: 108, height: 96).offset(x: 249, y: 24).body(.particles, particles: 32, drag: true).id("sand")
    }.frame(width: 400, height: 310).background("#182234").cornerRadius(12).clip()
}.padding(16)
"""#)

    static let jointPlayground = LoomGalleryPage(id: "physics-joint-playground", title: "Joints playground", summary: "Drag a pulley weight, stretch a spring, or turn coupled wheels.", source: #"""
import p2d

VStack(spacing: 10, alignment: .leading) {
    Text("Joints playground").font(.title)
    Text("Pull either weight, then drag a spoke to turn both wheels.").font(.caption).color(.secondary)
    Button("Reset") { p2d.reset() }
    Physics(gravity: [0, 460]) {
        Circle().fill("#63d7c5").frame(width: 38, height: 38).offset(x: 23, y: 119).body(.dynamic, drag: true, material: .wood).id("weightA")
        Circle().fill("#f9b16c").frame(width: 38, height: 38).offset(x: 101, y: 184).body(.dynamic, drag: true, material: .wood)
            .joint(to: "weightA", kind: .pulley, anchor: [42, 46], pulleyAnchor: [120, 46], ratio: 1).id("weightB")
        Rect().fill("#91a5fa").frame(width: 62, height: 22).offset(x: 169, y: 73).body(.dynamic, drag: true)
            .joint(kind: .revolute, motor: 35, torque: 1.5).id("driver")
        Rect().fill("#d7a0f6").frame(width: 56, height: 22).offset(x: 232, y: 73).body(.dynamic, drag: true)
            .joint(kind: .revolute).joint(to: "driver", kind: .gear, ratio: 1.5).id("driven")
        Rect().fill("#6abdf6").frame(width: 46, height: 30).offset(x: 310, y: 122).cornerRadius(7).body(.dynamic, drag: true)
            .joint(kind: .spring, anchor: [333, 55], length: 40, hertz: 2, damping: 0.35, breakImpulse: 12).id("spring")
    }.frame(width: 400, height: 292).background("#182234").cornerRadius(12).clip()
}.padding(16)
"""#)

    static let fieldsAndBuoyancy = LoomGalleryPage(id: "physics-fields-buoyancy", title: "Fields & buoyancy", summary: "Drag bodies between a buoyancy tank, an updraft, a vortex and a magnetic zone.", source: #"""
import p2d
state crossings = 0

on physicsSensorEnter(sensor, other) { if sensor == "waterline" { crossings += 1 } }

VStack(spacing: 10, alignment: .leading) {
    Text("Fields & buoyancy").font(.title)
    Text("Drag the bodies between the wind, vortex, magnet and water. Water entries: \(crossings).").font(.caption).color(.secondary)
    Button("Reset") { crossings = 0; p2d.reset() }
    Physics(gravity: [0, 480], fields: [
        .wind(center: [65, 128], size: [100, 228], vector: [20, -590]),
        .magnet(center: [306, 95], radius: 96, strength: 850, mask: 2),
        .drag(center: [300, 124], radius: 102, strength: 1.2),
        .buoyancy(center: [200, 267], size: [400, 86], strength: 1.45),
        .vortex(center: [190, 95], radius: 60, strength: 700)
    ]) {
        Rect().fill("#244f70").frame(width: 400, height: 86).offset(x: 0, y: 224).body(.sensor).id("waterline")
        Rect().fill("#253d57").frame(width: 100, height: 216).offset(x: 15, y: 8)
        Circle().fill("#47506f").frame(width: 132, height: 132).offset(x: 240, y: 29)
        Rect().fill("#92a1c2").frame(width: 92, height: 10).offset(x: 138, y: 169).body(.static, oneWay: true)
        Circle().fill("#f5a568").frame(width: 38, height: 38).offset(x: 165, y: 40).body(.dynamic, material: .rubber, drag: true).id("rubber")
        Circle().fill("#76d9c9").frame(width: 38, height: 38).offset(x: 265, y: 21).body(.dynamic, material: .metal, category: 2, drag: true).id("metal")
    }.frame(width: 400, height: 310).background("#182234").cornerRadius(12).clip()
}.padding(16)
"""#)

    static let character3D = LoomGalleryPage(id: "physics-character-3d", title: "3D character controller", summary: "Walk a capsule character over steps and ramps, jump, and ride a moving platform.", source: #"""
import g3d
state vx = 0
state vz = 0
state grounded = true

on key(code, down) {
    let s = down ? 3.5 : 0
    if code == "left" || code == "a" { vx = -s }
    if code == "right" || code == "d" { vx = s }
    if code == "up" || code == "w" { vz = -s }
    if code == "down" || code == "s" { vz = s }
    if code == "space" && down { g3d.jump("hero") }
    g3d.walk("hero", vx, vz)
}
on tick(dt) { grounded = g3d.grounded("hero") ?? false }

VStack(spacing: 10, alignment: .leading) {
    Text("3D character controller").font(.title)
    Text("Click the scene, walk with the arrows or WASD, jump with Space. \(grounded ? "On the ground" : "In the air")").font(.caption).color(.secondary)
    HStack(spacing: 8) {
        Button("Walk right") { g3d.walk("hero", 3, 0) }
        Button("Stop") { g3d.walk("hero", 0, 0) }
        Button("Jump") { g3d.jump("hero") }
        Button("Reset") { g3d.reset() }
    }
    Scene3D(camera: .follow("hero", offset: [0, 6, 9], smoothing: 0.2), background: "#182234") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, direction: [-0.5, -1, -0.4], intensity: 0.9)
        Mesh(.plane).size([40, 1, 40]).color("#3d5a73").body3d(.static)
        for i in range(4) key i {
            Mesh(.box).size([2, 0.25 * (i + 1), 3]).position([3 + i * 2, 0.125 * (i + 1), 0]).color("#7d8fb3").body3d(.static)
        }
        Mesh(.box).size([6, 0.2, 3]).position([2, 0.6, -5]).rotation([0, 0, 18]).color("#92a1c2").body3d(.static)
        Mesh(.box).size([3, 0.2, 3]).position([-6, 0.1, 0]).color("#f5a568").body3d(.kinematic, velocity: [0, 0, 1.2]).move([0, 0, 1.2], wrap: [-6, 6])
        for i in range(5) key i {
            Mesh(.box).size(0.5).position([-2 + i * 0.6, 0.25, 3]).color("#76d9c9").body3d(.dynamic, material: .wood)
        }
        Mesh(.box).size([0.6, 1.8, 0.6]).position([0, 1.5, 0]).color("#ffcc66").body3d(.character, step: 0.3, slope: 40, jump: 5.5).id("hero")
    }.frame(height: 420)
}.padding(16)
"""#)

    static let vehicleRagdoll3D = LoomGalleryPage(id: "physics-vehicle-ragdoll-3d", title: "Vehicle & ragdolls", summary: "Drive a four-wheel raycast vehicle with suspension, steering and brakes into hinge-and-ball ragdolls.", source: #"""
import g3d
state throttle = 0
state steer = 0
state brake = 0
state speed = 0

component Hinge(id, size, at, to, pin, lower, upper, color) {
    Mesh(.box).size(size).position(at).color(color).body3d(.dynamic, friction: 0.8)
        .joint3d(to: to, kind: .hinge, at: pin, axis: [1, 0, 0], lower: lower, upper: upper).id(id)
}

component Ball(id, size, at, to, pin, color) {
    Mesh(.box).size(size).position(at).color(color).body3d(.dynamic, friction: 0.8).joint3d(to: to, kind: .ball, at: pin).id(id)
}

component Ragdoll(id, x = 0, z = 0, y = 0, color = "#ffcc66") {
    Group {
        Mesh(.box).size([0.36, 0.2, 0.2]).position([x, y + 1.0, z]).color(color).body3d(.dynamic, friction: 0.8).id(id + ".pelvis")
        Hinge(id: id + ".torso", size: [0.4, 0.45, 0.22], at: [x, y + 1.33, z], to: id + ".pelvis", pin: [0, -0.22, 0], lower: -30, upper: 60, color: color)
        Hinge(id: id + ".head", size: [0.24, 0.26, 0.24], at: [x, y + 1.72, z], to: id + ".torso", pin: [0, -0.13, 0], lower: -40, upper: 40, color: color)
        for s in [-1, 1] key s {
            Ball(id: id + ".arm" + s, size: [0.12, 0.34, 0.12], at: [x + s * 0.29, y + 1.38, z], to: id + ".torso", pin: [0, 0.17, 0], color: color)
            Hinge(id: id + ".forearm" + s, size: [0.1, 0.3, 0.1], at: [x + s * 0.29, y + 1.06, z], to: id + ".arm" + s, pin: [0, 0.15, 0], lower: 0, upper: 140, color: color)
            Ball(id: id + ".thigh" + s, size: [0.15, 0.42, 0.15], at: [x + s * 0.1, y + 0.69, z], to: id + ".pelvis", pin: [0, 0.21, 0], color: color)
            Hinge(id: id + ".shin" + s, size: [0.13, 0.4, 0.13], at: [x + s * 0.1, y + 0.27, z], to: id + ".thigh" + s, pin: [0, 0.2, 0], lower: -140, upper: 0, color: color)
        }
    }
}

on key(code, down) {
    if code == "up" || code == "w" { throttle = down ? 1 : 0 }
    if code == "down" || code == "s" { throttle = down ? -0.6 : 0 }
    if code == "left" || code == "a" { steer = down ? -1 : 0 }
    if code == "right" || code == "d" { steer = down ? 1 : 0 }
    if code == "space" { brake = down ? 1 : 0 }
    g3d.drive("car", throttle, steer, brake)
}
on tick(dt) { speed = g3d.vehicle("car")?.speed ?? 0 }

VStack(spacing: 10, alignment: .leading) {
    Text("Vehicle & ragdolls").font(.title)
    Text("Click the scene: arrows or WASD drive, Space brakes. Speed \(fixed(speed, 1)) m/s").font(.caption).color(.secondary).monospaced("digits")
    HStack(spacing: 8) {
        Button("Drive") { g3d.drive("car", 1, 0) }
        Button("Turn") { g3d.drive("car", 0.7, 1) }
        Button("Brake") { g3d.drive("car", 0, 0, 1) }
        Button("Reset") { g3d.reset() }
    }
    Scene3D(camera: .follow("car", offset: [0, 7, 10], smoothing: 0.25), background: "#182234") {
        Light(.ambient, intensity: 0.5)
        Light(.directional, direction: [-0.5, -1, -0.4], intensity: 0.9)
        Mesh(.plane).size([120, 1, 120]).color("#3d5a73").body3d(.static, friction: 1)
        Mesh(.box).size([6, 0.4, 4]).position([0, 0.1, -14]).rotation([-8, 0, 0]).color("#92a1c2").body3d(.static)
        Mesh(.box).size([1.6, 0.5, 3]).position([0, 1, 0]).color("#e5484d").body3d(.vehicle, engine: 9, steer: 32, hertz: 4, damping: 0.5, travel: 0.3, grip: 1.3).id("car")
        for i in range(4) key i {
            Mesh(.cylinder).size([0.7, 0.3, 0.7]).rotation([0, 0, 90]).position([i % 2 == 0 ? -0.9 : 0.9, 0.75, i < 2 ? -1.1 : 1.1]).color("#222222").body3d(.wheel, vehicle: "car", drive: i >= 2)
        }
        Ragdoll(id: "bob", x: -3, z: -8, y: 0.5)
        Ragdoll(id: "ann", x: 3, z: -10, y: 2, color: "#76d9c9")
    }.frame(height: 440)
}.padding(16)
"""#)

    static let softAndCloth3D = LoomGalleryPage(id: "physics-soft-cloth-3d", title: "3D soft bodies & cloth", summary: "Drag the inflated mesh, pinned cloth, or rope.", source: #"""
import g3d

VStack(spacing: 10, alignment: .leading) {
    Text("3D soft bodies & cloth").font(.title)
    Text("Pull the mesh, cloth or rope across the platform.").font(.caption).color(.secondary)
    Button("Reset") { g3d.reset() }
    Scene3D(camera: .ortho(size: 9, position: [6, 4, 12], target: [0, 1.9, 0]), background: "#182234", seed: 7, shadows: false) {
        Light(.ambient, color: "#c5dafd", intensity: 0.6)
        Light(.directional, direction: [-1, -2, -1], intensity: 1.1)
        Mesh(.box).size([9, 0.3, 6]).position([0, -0.15, 0]).color("#465672").body3d(.static)
        Mesh(.sphere).size([1.6, 1.5, 1.6]).position([-2, 2.2, 0.9]).color("#63cde6")
            .body3d(.soft, pressure: 1, compressibility: 0.8, minVolume: 0.52, stiffness: 0.65, particles: 24, drag: true).id("bubble")
        Mesh(.plane).size([2.1, 1.6, 0.1]).position([0.35, 2.85, -0.5]).color("#f2aa72")
            .body3d(.cloth, pinned: true, tear: 1.7, particles: 30, drag: true).id("cloth")
        Mesh(.box).size([1.8, 0.09, 0.09]).position([2.0, 3.2, 1.4]).color("#cda1f3")
            .body3d(.rope, pinned: true, particles: 14, drag: true).id("rope")
    }.frame(width: 400, height: 318).cornerRadius(12).clip()
}.padding(16)
"""#)
}
