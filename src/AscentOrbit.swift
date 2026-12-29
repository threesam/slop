import Foundation
import simd

extension Ascent.Flight {
    func station(_ parcel: Parcel) {
        let s = parcel.section
        let eye = s.zone == .eye
        if !eye { airlock(parcel) }
        let lip = parcel.origin+s.displacement
        if eye && simd_length_squared(lip) < 112*112 { iris(lip,s) }
        for i in 0..<s.count where !s.gap(i) {
            let tread = s.path[i], p = parcel.origin+tread.p
            guard simd_length_squared(p)<86*86 else { continue }
            let x = tread.right, z = tread.forward
            let runway = eye && i >= s.count-18
            let width: Float = runway ? 3.36 : 2.62
            let key = s.start+i
            let panel = motion.random(key,542) < s.street.orbit.blend(key)
            box(p-up*0.085,V(width,0.17,0.74),panel ? 20:1,1,x:x,z:z)
            let edge = s.gap(i+1) || s.gap(i-1)
            if edge {
                box(p+up*0.008,V(width,0.018,0.064),2,1.1,x:x,z:z)
            }
            for side: Float in [-1,1] {
                let rail = p+x*(side*(width*0.5-0.05))
                box(rail-up*0.17,V(0.18,0.35,0.77),0,x:x,z:z)
                let cyan = motion.random(key,side>0 ? 540:541) < s.street.orbit.blend(key,side)
                box(rail+up*0.019,V(0.066,0.048,0.51),runway || !cyan ? 2:21,edge ? 2.3:0.85,x:x,z:z)
                if i%4 == 0 && !runway {
                    bar(rail-up*0.1,p-up*1.1,0.11,6)
                }
            }
        }
        for c in s.crossings where c.move == .wall {
            let pose = s.path[c.center]
            let outside = pose.right*c.side
            let base = parcel.origin+pose.p+outside*(AscentSection.Crossing.wallX+0.14)
            box(base,V(0.28,6.3,7.6),20,0.68,x:pose.right,z:pose.forward)
            for j in -4...4 {
                let point = base-outside*0.15+pose.forward*(Float(j)*0.79)
                box(point,V(0.019,6.32,0.044),21,0.60,x:pose.right,z:pose.forward)
            }
        }
        // Solar wings and tumbling fragments give a scale to the jump.
        let clusters = 5+Int(motion.random(s.id,543)*4)
        for j in 0..<clusters {
            let id = s.start+j
            let side: Float = motion.random(id,544) < 0.5 ? 1:-1
            let position = (Float(j)+motion.random(id,545)*0.75)/Float(clusters)
            let p = parcel.origin+s.path[Int(position*Float(s.count))].p
            let bus = p+V(side*(9+motion.random(id,371)*13),motion.random(id,372)*21-11,0)
            if simd_length_squared(bus) > 86*86 { continue }
            let angle = Float((motion.time*0.081).truncatingRemainder(dividingBy:2*Double.pi))+motion.random(id,373)*6
            let wing = V(cos(angle),sin(angle),0), cross = V(-sin(angle),cos(angle),0)
            if j%3 == 0 && !eye {
                box(bus,V(1.82,2.51,1.8),20,0.83,x:wing,y:cross)
                bar(bus,bus+cross*3.38,0.082)
                box(bus+cross*3.38,V(repeating:0.19),2)
                for side: Float in [-1,1] {
                    let cells = 5+Int(4*motion.random(id,546))
                    for cell in 0..<cells {
                        let anchor = bus+wing*(side*(1.72+Float(cell)*1.07))
                        box(anchor,V(1.035,3.54,0.14),22,1,x:wing,y:cross)
                        bar(anchor-cross*1.76,anchor+cross*1.76,0.056,20)
                    }
                }
            }
            for n in 0..<16 {
                let key = id*16+n
                let offset = V(side*motion.random(key,374)*14,20*motion.random(key,375)-10,16*motion.random(key,376)-8)
                let r = 0.03+pow(motion.random(key,377),4)*1.3
                box(bus+offset,V(r,0.52*r,0.79*r),20,0.55,x:wing,y:cross)
            }
        }
    }

    // One physical aperture on the last platform. The overlapping blades
    // withdraw as the runner approaches. Its centre, beam and takeoff
    // surface all move behind the runner together during the jump.
    private func iris(_ lip: V, _ s: AscentSection) {
        let hub = lip + V(0,1.58,-7.2)
        let phase = Float(motion.time.truncatingRemainder(dividingBy:16))*Float.pi/8
        let distance = Float(Double(s.end)-motion.step)
        let u = min(1,max(0,(distance-15)/26))
        let closed = u*u*(3-2*u)
        for layer in 0..<4 {
            let radius = [12.6,10.81,9.67,8.75][layer] as Float
            let spin = phase*(layer%2 == 0 ? 1:-2)
            let origin = hub+north*Float(layer-2)*0.63
            for j in 0..<72 {
                let a = Float(j)*Float.pi/36+spin
                let radial = V(cos(a),sin(a),0), tangent = V(-sin(a),cos(a),0)
                let p = origin+radial*radius
                let tooth = j%3 == 0
                let metal: Float = layer == 1 ? 2:6
                box(p,V(radius*0.089,tooth ? 1.42:1.12,0.92),metal,0.83,x:tangent,y:radial)
                if tooth {
                    box(p-north*0.51,V(0.28,0.82,0.16),layer==1 ? 0:2,1.49,x:tangent,y:radial)
                    if layer == 0 {
                        let crown = p+radial*2.7
                        bar(p,crown,0.38,20)
                        box(crown,V(0.27,0.26,0.27),21,1.2)
                    }
                }
            }
        }
        // Keep the transit bore clear even at the bottom of the iris.
        let inner = 7.84-closed*6.83
        for j in 0..<48 {
            let a = Float(j)*Float.pi/24-phase
            let radial = V(cos(a),sin(a),0), tangent = V(-sin(a),cos(a),0)
            let center = hub+radial*((inner+8.94)*0.5)
            box(center,V(1.23,8.94-inner,0.42),20,0.47,x:tangent,y:radial)
            let rim = hub+radial*inner-north*0.25
            box(rim,V(0.138*inner,0.17,0.66),2,1.9,x:tangent,y:radial)
            let strip = center-north*0.251
            box(strip,V(0.064,8.94-inner,0.069),2,0.72,x:tangent,y:radial)
        }
        // The core splits and travels sideways with the opening.
        for side: Float in [-1,1] {
            let p = hub+east*(side*(inner-0.43))
            box(p,V(0.96,1.15,0.72),2,2.4)
            bar(lip+V(side*1.6,-0.34,0),hub+V(side*6.87,-6,0),0.44,6)
            box(lip+V(side*1.5,0.054,-0.32),V(0.12,0.16,0.66),2,2.2)
        }
        box(lip+V(0,-0.16,-0.09),V(3.56,0.32,0.58),2,0.81)
    }

    func glideRunner(_ dive: AscentDive) {
        let pivot = V(0,0.88,0)
        let pitch = simd_quatf(angle:dive.bodyPitch,axis:east)
        let bank = simd_quatf(angle:dive.bank,axis:north)
        let turn = bank*pitch
        func axis(_ r: Ascent.Row) -> Ascent.Row {
            Ascent.Row(turn.act(V(r.x,r.y,r.z)),r.w)
        }
        func rotate(_ s: inout Ascent.Solid) {
            let c = s.center
            s.center = Ascent.Row(pivot+turn.act(V(c.x,c.y,c.z)-pivot),c.w)
            s.x = axis(s.x)
            s.y = axis(s.y)
            s.z = axis(s.z)
        }
        for i in rounded.indices { rotate(&rounded[i]) }
        for i in blocks.indices { rotate(&blocks[i]) }
    }

    func freefall(_ dive: AscentDive) {
        // Express the two ends in the runner's translating frame. No
        // invisible stair flight is threaded through the sky in between.
        let parcels = motion.road.parcels
        if dive.elapsed < 11 {
            let origin = parcels.first { $0.section.id == dive.launch }!.origin
            for var parcel in parcels where parcel.section.id < dive.launch {
                parcel.origin += dive.departure-origin
                district(parcel)
            }
        }
        if dive.altitude < 150 {
            let origin = parcels.first { $0.section.id == dive.landing }!.origin
            for var parcel in parcels where parcel.section.id >= dive.landing {
                parcel.origin += dive.arrival-origin
                district(parcel)
            }
        }
        // The particles cross the pilot's vertical position at a constant
        // world speed. Recycle only beyond the fog envelope.
        guard dive.spread > 0.01 else { return }
        let seed = dive.launch*128
        for j in 0..<116 {
            let key = seed+j
            let a = motion.random(key,301)*2*Float.pi
            let radius = 2.5+motion.random(key,302)*19
            let cycle = (motion.random(key,303)+dive.elapsed*0.48).truncatingRemainder(dividingBy:1)
            let p = V(cos(a)*radius,(cycle-0.5)*78,sin(a)*radius+5)
            let glow = dive.spread*min(1,12*min(cycle,1-cycle))
            let tail = V(0,0.16+1.56*dive.heat,-0.12)
            bar(p,p+tail,0.018+0.025*dive.heat,dive.heat > 0.4 ? 2:8,glow)
        }
    }
}
