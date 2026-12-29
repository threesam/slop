import Foundation
import simd

extension Ascent.Solid {
    // Match the eight latitude rings in solidVertex, including the rounded
    // end caps. The full circle bounds the twelve vertices on each ring.
    private static let rings = (0...7).map { i -> (Float,Float,Float) in
        let t = Float(i)/7
        let slope = sin((t-0.5)*Float.pi)
        return (t,slope,sqrt(max(0,1-pow(abs(slope),7))))
    }

    var lowestRing: Float {
        let height = y.y*(1+0.58*surface.x/surface.y)
        let radius = hypot(x.y,z.y)
        var bottom = Float.infinity
        for (t,slope,profile) in Self.rings {
            let r = radius*profile*(1+t*(x.w-1))
            bottom = min(bottom,height*slope-r)
        }
        return center.y+bottom
    }
}

extension Ascent {
    final class Flight {
        let motion: AscentMotion
        let weather: AscentWeather
        let gaze: AscentMotion.Gaze?
        let east = Vector(1,0,0), up = Vector(0,1,0), north = Vector(0,0,1)
        var blocks = [Solid](), rounded = [Solid]()

        init(_ t: Double, _ route: AscentRoute, firstPerson: Bool) {
            motion = AscentMotion(t, route)
            weather = AscentWeather(motion)
            gaze = firstPerson ? motion.gaze : nil
            blocks.reserveCapacity(2400)
            rounded.reserveCapacity(72)
            if let gaze { arms(gaze) } else { runner() }
            // The runner is built in a gravity-relative frame. Only rotate
            // their mesh. Buildings, falling rain and the sun stay in town.
            for i in rounded.indices { orient(&rounded[i]) }
            for i in blocks.indices { orient(&blocks[i]) }
            if let dive = motion.dive {
                freefall(dive)
                return
            }
            spray()
            let current = motion.road.current.id
            let first = current-AscentSection.slot(current)
            for parcel in motion.road.parcels where (first..<(first+AscentSection.lap)).contains(parcel.section.id) {
                district(parcel)
            }
        }

        func district(_ parcel: AscentWindow.Parcel) {
            if parcel.section.kind == .orbital {
                if parcel.section.zone != .descent { station(parcel) }
            } else {
                stairs(parcel)
                neighbourhood(parcel)
            }
        }

        private func orient(_ s: inout Solid) {
            func rotate(_ r: Row) -> Row {
                Row(motion.road.frame.world(Vector(r.x,r.y,r.z)),r.w)
            }
            s.center = rotate(s.center)
            s.x = rotate(s.x)
            s.y = rotate(s.y)
            s.z = rotate(s.z)
        }

        private func chase() -> AscentMotion.Gaze {
            let past = motion.road.sample(motion.step-5.9)
            let yaw = Float(sin(motion.time*0.51 + motion.phase))
            let low = motion.action(.slide)+motion.action(.duck)
            let eye = motion.road.frame.local(past.p+past.up*(2.42-0.83*low)+past.right*yaw*0.46)
            let look = motion.point(motion.step+1.6)+up*(1.30-0.58*(motion.roll?.tuck ?? 0))
            var position = eye
            var target = look
            if let cut = motion.road.current.cut, (-5...8).contains(motion.cutAge) {
                // Carry the camera around the outside of the pivot. A
                // six-stride chord would shorten to almost nothing here.
                let mix = AscentCorner.ease((motion.cutAge+5)/4)*AscentCorner.ease((8-motion.cutAge)/4)
                let behind = motion.road.sample(motion.step-1.72)
                let travel = motion.road.frame.local(behind.forward)
                let wide = simd_cross(up,travel)*(-cut.side*0.82)
                position += (up*2.12-travel*3.83+wide-position)*mix
                target += (up*1.03+north*0.43-look)*mix
            }
            if let move = motion.traverse {
                let flank = move.side*move.edge
                let follow = V(flank*2.87,2.54+move.slope*2.55,-3.45+move.edge*1.4)
                position += (follow-position)*move.weight
                let focus = move.hips+up*(0.51-0.79*move.glance)+north*(0.36+move.skid)
                target += (focus-target)*move.weight
            }
            if let hold = motion.transfer {
                let center = hold.hips+hold.chest*0.67
                let follow = hold.corner?.chase(center) ?? center+hold.pivot.world(V(hold.lead*1.62,1.02,-3.44))
                position += (follow-position)*hold.weight
                target += (center-target)*hold.weight
            }
            trackClimb(&position,&target)
            if let dive = motion.dive {
                let pitch = 0.24+0.99*(1-dive.entry)+0.30*dive.entry*dive.tip
                let center = V(0,0.86,0)
                let trail = center + V(0.52*sin(dive.elapsed*0.53)+1.45*dive.entry,sin(pitch)*4.65,-cos(pitch)*4.65)
                position += (trail-position)*dive.spread
                target += (center-target)*dive.spread
            }
            // The trailing camera is still beside the wall for a few
            // strides after the runner has stepped onto the landing.
            let s = motion.road.current
            if let run = s.passage, run.shelf {
                let a = s.path[run.start].p, b = s.path[run.end].p
                let z = simd_normalize(b-a)
                let open = simd_cross(up,z)*run.side
                let p = motion.road.frame.p+motion.road.frame.world(position)-a
                let along = simd_dot(p,z)
                let inset = min(along,simd_length(b-a)-along)
                let room = max(0,0.44-simd_dot(p,open))*AscentCorner.ease((inset+1.48)/1.79)
                position += motion.road.frame.local(open)*room
            }
            let forward = simd_normalize(target-position)
            let right = simd_normalize(simd_cross(up,forward))
            return AscentMotion.Gaze(eye:position,forward:forward,right:right)
        }

        func camera(_ aspect: Float) -> View {
            let relative = gaze ?? chase()
            let frame = motion.road.frame
            let view = AscentMotion.Gaze(eye: frame.world(relative.eye),
                                         forward: frame.world(relative.forward),
                                         right: frame.world(relative.right))
            let dive = motion.dive
            let glide = dive?.spread ?? 0
            let exertion = motion.sprint*(1-glide)
            let angle: Float = gaze == nil ? 1.74 : 1.43-0.069*exertion-0.15*motion.air-0.24*glide
            let lens = angle*min(1,sqrt(aspect*1.3))
            let light = Vector(0.139*Float(cos(0.125*motion.time + motion.phase)), 0.575 + 0.03*Float(cos(motion.time*0.27)), 1)
            let sun = simd_normalize(light)
            return View(eye: Row(view.eye,Float(motion.time.truncatingRemainder(dividingBy: 4096))),
                        right: Row(view.right,lens/aspect), up: Row(simd_cross(view.forward,view.right),lens),
                        forward: Row(view.forward,Float(motion.phase)), light: Row(sun,Float(sin(motion.time*0.17))),size:.zero,
                        storm:Row(weather.wind,weather.rain,weather.flash,weather.outage),vent:weather.vent,
                        district:Row(motion.weight(.forest),motion.weight(.suburb)+motion.weight(.mall),
                                     motion.weight(.industrial),motion.weight(.interior)),
                        orbit:Row(motion.space,motion.orbitalAltitude,dive?.heat ?? 0,glide),
                        descent:Row(dive?.elapsed ?? 0,dive?.remaining ?? 0,dive?.speed ?? 0,dive?.phase ?? 0))
        }

        // The fourth components hold the material, taper, shape and variation.
        func box(_ center: Vector, _ size: Vector, _ material: Float, _ tone: Float = 1,
                 x: Vector? = nil, y: Vector? = nil, z: Vector? = nil) {
            let half = size * 0.5
            blocks.append(Solid(center: Row(center,material), x: Row((x ?? east)*half.x,1),
                                y: Row((y ?? up)*half.y,0), z: Row((z ?? north)*half.z,tone),
                                surface: Row(half,0)))
        }

        func axes(_ axis: Vector) -> (Vector,Vector) {
            let a = simd_normalize(simd_cross(axis, abs(axis.z) < 0.64 ? north : up))
            return (a,simd_cross(a,axis))
        }

        func bar(_ a: Vector, _ b: Vector, _ width: Float, _ material: Float = 0, _ tone: Float = 1) {
            let v = b - a, length = simd_length(v)
            guard length > 0.0001 else { return }
            let y = v/length, (x,z) = axes(y)
            box((a+b)/2, Vector(width,length,width), material, tone, x: x, y: y, z: z)
        }

        func cloth(_ a: Vector, _ b: Vector, _ radius: Float, _ end: Float,
                   _ material: Float, _ tone: Float = 1, flat: Float = 1) {
            let v = b - a, length = simd_length(v), axis = v/length
            let (x,z) = axes(axis)
            rounded.append(Solid(center: Row((a+b)*0.5,material), x: Row(x*radius,end/radius),
                                 y: Row(v*0.5,1), z: Row(z*(radius*flat),tone),
                                 surface: Row(radius,length*0.5,radius*flat,0)))
        }

        // Sweep the free arm across the jump. Catch the rail with one hand
        // or skim the steel wall as the outside boot pushes away.
        private func traverse(_ side: Float, _ shoulder: Vector, _ elbow: inout Vector,
                              _ hand: inout Vector) {
            if let move = motion.traverse {
                let brace = move.arm(side,shoulder)
                elbow += (brace.joint-elbow)*move.weight
                hand += (brace.wrist-hand)*move.weight
                return
            }
            if let link = motion.link {
                // Open the trailing arm for balance. Drive the next
                // shoulder forward without changing either bone length.
                let drive = side == link.next ? link.prepare : -link.prepare*0.56
                let upper = elbow-shoulder, lower = hand-elbow
                let sweep = V(side*0.11*link.settle,-0.045*link.settle,0.12*drive)
                elbow = shoulder + simd_normalize(upper+sweep)*simd_length(upper)
                let reach = V(side*0.07*link.settle,0.065*drive,0.045*link.prepare)
                hand = elbow + simd_normalize(lower+reach)*simd_length(lower)
            }
            if let hold = motion.transfer {
                let grip = hold.lock(side)
                // Keep each palm fixed through its own contact interval.
                // The free elbow leads the push out of the catch.
                let wrist = hold.wrist(side)
                let lead = side == hold.lead
                let kick = hold.corner?.arm(side) ?? hold.pivot.world(V(side*0.23,lead ? -0.06:-0.28,lead ? 0.43:0.21))
                hand += (shoulder+kick-hand)*hold.weight
                hand += (wrist-hand)*(hold.scaling ? hold.load : grip)
                var out = hold.pivot.world(V(side,-0.18,-0.43))
                if let corner = hold.corner {
                    // Keep the elbow inside the running lane. Lift the
                    // fingertips over the lip on approach and release.
                    let clear = corner.origin.world(V(hold.lead*0.34,-0.96,-0.22))
                    out += (clear-out)*corner.tuckElbow(side)
                    let arc = up*0.207-corner.gripDirection(side)*0.18
                    hand += arc*(4*grip*(1-grip))
                    let length = simd_length(hand-shoulder)
                    if length > 0.64 { hand = shoulder+(hand-shoulder)*(0.64/length) }
                }
                let v = hand-shoulder
                let axis = simd_normalize(v)
                let pole = simd_normalize(out-axis*simd_dot(axis,out))
                let depth = sqrt(max(0.001,0.32*0.32-simd_length_squared(v)*0.25))
                elbow += (shoulder+v*0.50+pole*depth-elbow)*hold.weight
                return
            }
            let jump = motion.air
            guard jump > 0 || motion.plant > 0 else { return }
            let leading = side == motion.side
            let balance = V(side*0.22,leading ? -0.07 : -0.23,leading ? 0.56 : 0.40)
            hand += (shoulder+balance-hand)*jump
            if leading {
                hand += (motion.palm-hand)*motion.plant
                if motion.wall > 0 {
                    let offset = V(side*(AscentSection.Crossing.wallX-0.082),1.69+(motion.crossing?.extraLift ?? 0),0.99)
                    let target = motion.crossingPoint(offset) + north*(motion.distance*0.755)
                    hand += (target-hand)*motion.wall
                }
            }
            let axis = simd_normalize(hand-shoulder)
            // A glove can only reach its target after the shoulder catches up.
            let arm = axis*min(0.66,simd_distance(hand,shoulder))
            hand = shoulder+arm
            let bend = V(side*0.53,-0.72,-0.56)
            let pole = simd_normalize(bend-axis*simd_dot(axis,bend))
            let depth = sqrt(max(0,0.32*0.32-simd_length_squared(arm)*0.25))
            let brace = shoulder + arm*0.5 + pole*depth
            elbow += (brace-elbow)*max(jump,motion.plant)
        }

        private func arms(_ gaze: AscentMotion.Gaze) {
            // The boots come into view over the edge and out in front
            // on a chute. Use the very same leg joints as the chase rig.
            if motion.traverse != nil {
                for i in 0...1 { leg(i,motion.pelvis,motion.hip,0) }
            }
            // Unwind before finding the horizontal. A world-up cross product
            // alone would flip the sleeves as the runner looks straight down.
            let roll = motion.roll
            let level = roll?.eyes.inverse.act(gaze.forward) ?? gaze.forward
            let across = simd_normalize(simd_cross(up,level))
            let right = roll?.eyes.act(across) ?? across
            let vertical = roll?.eyes.act(up) ?? up
            let forward = simd_cross(right,vertical)
            let jump = motion.air
            for side: Float in [-1,1] {
                let out = right*side
                let cycle = side*cos(motion.beat+0.79+0.074*side+0.04*Float(sin(motion.time*1.24)))
                let swing = cycle*(1.26-0.26*cycle*cycle)
                let reach = motion.plant + motion.wall*0.45
                var shoulder = gaze.eye + out*Float(0.20) - vertical*(0.21+0.12*motion.plant)
                    - forward*(0.15-0.21*reach)
                shoulder += forward*(side*0.043*(motion.link?.lean ?? 0))
                let upper = out*(0.092+0.22*jump) - vertical*(0.24-0.085*swing*swing)
                    + forward*(0.32*swing-0.052)
                var elbow = shoulder + simd_normalize(upper)*0.34
                let drive = forward*Float(0.38) + vertical*(0.13+0.23*swing)
                let forearm = simd_normalize(drive-out*0.072)
                var wrist = elbow + forearm*0.30
                let skid = motion.action(.slide)
                let balance = gaze.eye+out*Float(0.41)+forward*Float(0.39)-up*Float(0.41)
                elbow += (shoulder+out*Float(0.21)-up*Float(0.20)-elbow)*skid
                wrist += (balance-wrist)*skid
                if motion.reach > 0 {
                    let target = motion.grip(side)
                    let brace = target+up*0.26-forward*0.17
                    elbow += (brace-elbow)*motion.reach
                    wrist += (target-wrist)*motion.reach
                }
                if let hold = motion.transfer {
                    let root = hold.hips+hold.chest+hold.pivot.right*(side*0.19)
                    shoulder += (root-shoulder)*hold.weight
                }
                if let move = motion.traverse {
                    let root = move.hips+move.spine+move.right*(side*0.19)
                    shoulder += (root-shoulder)*move.weight
                }
                traverse(side,shoulder,&elbow,&wrist)
                let brace = side == roll?.side ? (roll?.support ?? 0) : 0
                if let roll {
                    let bent = shoulder + out*Float(0.12) - vertical*Float(0.27) + forward*Float(0.13)
                    let glove = bent - out*Float(0.17) + vertical*Float(0.12) + forward*Float(0.19)
                    elbow += (bent-elbow)*roll.tuck
                    wrist += (glove-wrist)*roll.tuck
                    if brace > 0 {
                        let pin = motion.rollPalm
                        let crook = (shoulder+pin)*Float(0.5) + out*Float(0.115) - north*Float(0.09)
                        elbow += (crook-elbow)*brace
                        wrist += (pin-wrist)*brace
                    }
                }
                if let dive = motion.dive {
                    // Control the fall with both palms out in the wind.
                    let extent = dive.spread, lateral = gaze.right*side
                    let normal = simd_cross(gaze.forward,gaze.right)
                    let arc = 0.055*sin(dive.elapsed*2.7+side*1.8)+side*dive.bank*0.12
                    let joint = gaze.eye+lateral*Float(0.21)-normal*Float(0.22)-gaze.forward*Float(0.13)
                    let point = dive.entry
                    let bent = joint+lateral*(0.235-0.216*point)-normal*(0.067-0.096*point)+gaze.forward*(0.245+0.079*point)
                    let palm = bent-lateral*(0.035+0.103*point)+normal*(0.10+arc*(1-0.55*point)+side*0.014)+gaze.forward*0.25
                    shoulder += (joint-shoulder)*extent
                    elbow += (bent-elbow)*extent
                    wrist += (palm-wrist)*extent
                }
                cloth(shoulder,elbow,0.091,0.070,4)
                let cuff = wrist-simd_normalize(wrist-elbow)*0.048
                cloth(elbow,cuff,0.072,0.052,4)
                glove(side,elbow,wrist,right,vertical,forward)
            }
        }

        private func leg(_ i: Int, _ pelvis: V, _ hip: V, _ spread: Float) {
            let sign: Float = i == 0 ? -1:1
            var (root,knee,foot,pitch) = motion.leg(i)
            if let dive = motion.dive {
                let wave = sin(dive.elapsed*1.43+sign)
                root += (pelvis+hip*sign-root)*spread
                let wide = 1-dive.entry
                knee += (pelvis+V(sign*(0.11+0.14*wide),-0.425,0.06)-knee)*spread
                foot += (pelvis+V(sign*(0.096+0.24*wide),-0.87+0.12*wide,-0.24*wide+wave*0.053)-foot)*spread
                pitch += (1.41-pitch)*spread
            }
            cloth(root,knee,0.113,0.079,3,1.4)
            cloth(knee,foot,0.087,0.053,3,1.25)
            cloth(foot,foot+(knee-foot)*0.33,0.074,0.084,3,0.74)
            var toe = Vector(sign*0.06,-sin(pitch),cos(pitch))
            var down = -up
            var banked = false
            if let cut = motion.road.current.cut, sign == -cut.side, abs(motion.cutAge) < 1 {
                let step = motion.road.current.path[cut.plant]
                let face = motion.road.frame.local(step.world(cut.normal))
                let forward = motion.road.frame.local(step.forward)
                let weight = AscentCorner.ease((1-abs(motion.cutAge))/0.61)
                down = simd_normalize(down-(face+down)*weight)
                toe = simd_normalize(toe+(forward-toe)*weight)
                banked = true
            }
            if let move = motion.traverse, move.path.shelf {
                toe = simd_normalize(toe+(V(move.side,0,0.17)-toe)*move.weight)
            }
            if let hold = motion.transfer, let corner = hold.corner {
                let load = corner.plant(sign).weight
                let flat = -corner.origin.right*hold.lead
                down = simd_normalize(down*(1-load)+flat*load)
                let aim = hold.pivot.world(toe)
                toe += (aim-toe)*hold.weight
                toe = simd_normalize(toe+(corner.origin.forward-toe)*load)
            }
            let sole = foot + down*0.024
            cloth(sole-toe*0.043,sole+toe*0.167,0.074,0.066,3,0.75,flat:0.81)
            cloth(sole-toe*0.041+down*0.04,sole+toe*0.184+down*0.04,0.069,0.069,3,1.38,flat:0.38)
            if banked || (motion.transfer?.corner?.plant(sign).weight ?? 0) > 0 {
                // Rotate both layers of the shoe around its long axis
                // so the thin sole, not the toe box, meets the wall.
                let across = simd_normalize(simd_cross(toe,down))
                let normal = simd_normalize(simd_cross(across,toe))
                for i in (rounded.count-2)..<rounded.count {
                    rounded[i].x = Row(across*rounded[i].surface.x,rounded[i].x.w)
                    rounded[i].z = Row(normal*rounded[i].surface.z,rounded[i].z.w)
                }
            }
        }

        func runner() {
            let spread = motion.dive?.spread ?? 0
            let stride = (1-spread)*(1-(motion.transfer?.weight ?? 0))
            let beat = motion.beat, twist = cos(beat)*stride
            let counter = motion.run?.drive ?? 0
            let contact = motion.run?.weight ?? 0
            let gait = (cos(beat+0.87)*(1-contact)+counter*contact)*stride
            let jump = motion.air
            let pelvis = motion.pelvis+(V(0,0.88,0)-motion.pelvis)*spread
            let tuck = motion.roll?.tuck ?? 0, lead = motion.roll?.side ?? 0
            func curl(_ running: V, _ curled: V) -> V { running+(curled-running)*tuck }
            let duck = motion.action(.duck), skid = motion.action(.slide)
            let lean = duck+motion.action(.ledge)+motion.plant
            let upright = motion.runningSpine
            let fold = min(1,jump+lean+skid+spread)
            let height = upright.y+(0.48-upright.y)*fold-0.09*jump-0.24*lean-0.17*skid
            let pitch = upright.z+(0.203-upright.z)*fold+jump*0.197+0.24*lean-0.53*skid
            let spine = Vector(0.019*twist,height,pitch*(1-spread)+0.046*spread)
            var back = curl(spine,V(0,0.38,0.33))
            back += V(0.19*motion.steer,-0.087*motion.push,0)
            back.x += 0.060*(motion.link?.lean ?? 0)
            if let hold = motion.transfer { back += (hold.chest-back)*hold.weight }
            if let move = motion.traverse { back += (move.spine-back)*move.weight }
            let look = motion.exitYaw
            let gather = motion.gather
            let yaw = look*0.58*AscentCorner.ease((motion.cutAge+3.1)/1.93)-0.24*motion.side*gather
            let across = V(cos(yaw),0,-sin(yaw))
            back.x += 0.065*sin(yaw)
            back.z += 0.042*gather
            let neck = pelvis+back
            let hip = motion.hip*(V(1,1,1-spread))
            let turn = 0.043*(motion.link?.lean ?? 0)
            var shoulder = curl(V(0.18,0.014*twist,0.058*gait+turn),V(0.188,0.096*lead,0.083*lead))
            shoulder = across*shoulder.x+up*shoulder.y+simd_cross(across,up)*shoulder.z
            if let hold = motion.transfer, hold.corner != nil {
                shoulder += (hold.pivot.right*0.19-shoulder)*hold.weight
            }
            if let move = motion.traverse { shoulder += (move.right*0.19-shoulder)*move.weight }
            // 3 is fabric in shadow, 4 is the dyed oilskin, 5 is retroreflective trim.
            cloth(pelvis-hip, pelvis+hip, 0.115,0.115,3)
            for i in 0...1 {
                let sign: Float = i == 0 ? -1 : 1
                leg(i,pelvis,hip,spread)
                let arm = neck + shoulder*sign
                // Drive the opposite shoulder with the lead knee. Keep
                // the elbow bent as the hand passes the hip on recovery.
                let swing = cos(beat+0.87+sign*0.064)
                let drive = sign*(swing+(counter-swing)*contact)
                let upper: Float = -0.24+0.81*drive
                let lower: Float = 1.62+0.78*drive
                let out = sign*(0.125+0.63*jump)
                var elbow = arm+simd_normalize(V(out,-cos(upper),sin(upper)))*0.326
                var hand = elbow+simd_normalize(V(-0.21*sign,-cos(lower),sin(lower)))*0.293
                if gather > 0, let c = motion.crossing {
                    let grip = motion.road.current.anchor(c)
                    let point = grip.p+grip.right*(sign*0.22)
                    let aim = motion.road.frame.local(point-motion.road.frame.p)-arm
                    let lead = sign == c.side
                    let drive = lead ? simd_normalize(aim) : V(sign*0.32,-0.57,-0.76)
                    let upper = simd_normalize(drive+V(sign*0.18,-0.50,0))
                    let lower = simd_normalize(drive+V(-sign*0.18,0.69,0.30))
                    let forearm = hand-elbow
                    elbow = arm+simd_normalize((elbow-arm)*(1-gather)+upper*(0.326*gather))*0.326
                    hand = elbow+simd_normalize(forearm*(1-gather)+lower*(0.293*gather))*0.293
                }
                let balance = pelvis+Vector(sign*0.46,-0.12,-0.17)
                hand += (balance-hand)*skid
                elbow += (arm+Vector(sign*0.19,-0.2,-0.1)-elbow)*skid
                if motion.reach > 0 {
                    let target = motion.grip(sign)
                    let brace = (arm+target)*0.5+Vector(sign*0.11,0.08,-0.13)
                    hand += (target-hand)*motion.reach
                    elbow += (brace-elbow)*motion.reach
                }
                traverse(sign,arm,&elbow,&hand)
                if let dive = motion.dive {
                    let point = dive.entry
                    let bend = arm+V(sign*(0.29-0.245*point),0.12+0.20*point,0.10)
                    let palm = bend+V(sign*(0.065-0.192*point),0.26,0.08*sin(dive.elapsed*2+sign)*(1-point))
                    elbow += (bend-elbow)*spread
                    hand += (palm-hand)*spread
                }
                if let roll = motion.roll {
                    // Fold the free arm around the knees. Scoop the planted
                    // arm underneath the chest as the shoulder takes over.
                    elbow = curl(elbow,arm+V(sign*0.095,-0.26,0.094))
                    hand = curl(hand,pelvis+V(sign*0.14,0.015,0.31))
                    if sign == lead && roll.support > 0 {
                        let pin = roll.pivot + roll.body.inverse.act(motion.rollPalm-roll.shift-roll.pivot)
                        hand += (pin-hand)*roll.support
                        let bend = (arm+hand)*0.5+V(sign*0.12,0,-0.08)
                        elbow += (bend-elbow)*roll.support
                    }
                }
                cloth(arm,elbow,0.106,0.08,4,0.79)
                cloth(elbow,hand-simd_normalize(hand-elbow)*0.048,0.079,0.052,4,0.93)
                cloth(arm+(elbow-arm)*0.35,arm+(elbow-arm)*0.45,0.099,0.098,5)
                glove(sign,elbow,hand,east,up,north)
            }
            let bodyRight: V
            if let hold = motion.transfer, hold.corner != nil {
                bodyRight = simd_normalize(east+(hold.pivot.right-east)*hold.weight)
            } else if let move = motion.traverse {
                bodyRight = simd_normalize(east+(move.right-east)*move.weight)
            } else { bodyRight = across }
            let bodyFront = simd_cross(bodyRight,up)
            let hem = pelvis + up*0.056 - bodyFront*(0.015+0.038*fold)
            let waist = hem+(neck-hem)*0.32
            cloth(hem,waist,0.19,0.158,4,0.95,flat:0.77)
            cloth(waist,neck,0.158,0.20,4,1,flat:0.77)
            cloth(hem-up*0.023,hem+up*0.039,0.196,0.18,4,0.76,flat:0.83)
            // Tuck the chin away from the weight-bearing shoulder.
            let bow = (motion.traverse?.glance ?? 0)*0.79
            let crown = simd_normalize(curl(up+bodyFront*bow,V(-0.87*lead,0.15,0.55)))
            let headRight = look == 0 && gather == 0 ? bodyRight : V(cos(look),0,-sin(look))
            let face = simd_normalize(simd_cross(headRight,crown))
            cloth(neck,neck+crown*0.075+face*0.024,0.155,0.117,4,0.78)
            // Stack the ears over the shoulders. The head mesh includes
            // its own forward offset from the base of the neck.
            let headSet = 0.058*(1-fold)*(1-tuck)*(1-(motion.traverse?.weight ?? 0))
            let chin = neck - face*headSet + V(-0.035*lead,-0.035,-0.055)*tuck
            runnerHead(chin,crown,face,tuck)
            let pack = pelvis + back*0.64 - bodyFront*0.176
            cloth(pack-back*0.23,pack+back*0.20,0.145,0.151,3,1.45,flat:0.62)
            for s: Float in [-1,1] {
                let strap = pack+bodyRight*(0.10*s)-bodyFront*Float(0.068)
                bar(strap-back*0.23,strap+back*0.18,0.026,3)
            }
            let lamp = pack + back*0.14 - bodyFront*0.097
            bar(lamp-bodyRight*0.054,lamp+bodyRight*0.054,0.024,2)
            // One short ribbon trails below the tied hair.
            var a = neck - bodyRight*0.135
            for k in 1...9 {
                let f = Float(k)/9
                let wave = Float((motion.time*9.8).truncatingRemainder(dividingBy: 2*Double.pi))-f*6
                let drift = Vector(-0.14 - f*(0.46 + 0.13*sin(wave)),-f*(0.28+0.10*sin(wave+0.7)),-f*0.76)
                let trail = drift+V(f*0.14,-f*0.37,f*0.48)*(motion.traverse?.edge ?? 0)
                let b = neck + curl(trail*0.58,V(-0.135,-0.22*f,-0.28*f))
                bar(a,b,(1-0.6*f)*0.054,4,1.46)
                a = b
            }
            if let roll = motion.roll { rollRunner(roll) }
            if let dive = motion.dive { glideRunner(dive) }
        }

        // Only the actor exists in the buffers here. Settle the rotating
        // silhouette onto the flat pad as contact moves from palm to back
        // to sole.
        private func rollRunner(_ roll: AscentMotion.Roll) {
            func rotate(_ row: Row) -> Row {
                Row(roll.body.act(V(row.x,row.y,row.z)),row.w)
            }
            func turn(_ solid: inout Solid) {
                let c = solid.center
                solid.center = Row(roll.position(V(c.x,c.y,c.z)),c.w)
                solid.x = rotate(solid.x)
                solid.y = rotate(solid.y)
                solid.z = rotate(solid.z)
            }
            var bottom = Float.infinity
            for i in rounded.indices {
                turn(&rounded[i])
                bottom = min(bottom,rounded[i].lowestRing)
            }
            for i in blocks.indices {
                turn(&blocks[i])
                let s = blocks[i]
                bottom = min(bottom,s.center.y-abs(s.x.y)-abs(s.y.y)-abs(s.z.y))
            }
            let settle = (0.004-bottom)*min(1,roll.tuck*1.6)
            for i in rounded.indices { rounded[i].center.y += settle }
            for i in blocks.indices { blocks[i].center.y += settle }
        }

        func cable(_ a: Vector, _ b: Vector, _ sag: Float, _ radius: Float) {
            var last = a
            for i in 1...12 {
                let s = Float(i)/12
                let next = a + (b-a)*s - up*(4*s*(1-s)*sag)
                bar(last,next,radius)
                last = next
            }
        }

        // Flocks wheel out of the lift shafts. Birds in the same group
        // share a trajectory but bank and beat their wings independently.
        func flock(_ station: Int, _ middle: Int) {
            let i = station
            let age = Float(motion.step-Double(middle))/AscentMotion.cadence
            if abs(age+3.1) > 8 { return }
            let sign: Float = i%2 == 0 ? 1 : -1
            for j in 0..<52 {
                let id = i*53+j
                let f = age + (motion.random(id,1)-0.5)*2.3
                let x = (f+3.1)*4.8*sign
                if abs(x) > 32 { continue }
                let arc = sin(f*1.48+2*motion.random(id,9))
                let y = 6+2.5*arc+3*motion.random(id,4)
                let center = motion.road.contact(middle).p + Vector(x,y,motion.random(id,2)*4)
                let beat = f*(12+motion.random(id,5)*6) + motion.random(id,3)*6
                let span = 0.16+0.21*motion.random(id,7)
                let axis = simd_normalize(Vector(0.46*sign,0.32*arc,1))*span
                let dir = simd_normalize(Vector(sign,0.15*arc,-0.46))*span
                bar(center-dir*0.66,center+dir*0.46,span*0.19)
                for wing: Float in [-1,1] {
                    let tip = center + axis*wing + up*(span*sin(beat)*0.61)
                    let wrist = center + axis*(0.43*wing) + up*(span*(0.19+0.32*sin(beat+0.93)))
                    bar(center,wrist,span*0.16)
                    bar(wrist,tip-dir*0.26,span*0.088)
                }
            }
        }

        // Short ballistic splashes start from the actual boot contact.
        func spray() {
            if motion.traverse != nil || motion.action(.slide) > 0.3 || weather.rain < 0.08 { return }
            for i in (motion.base-2)...(motion.base+1) where !motion.gap(i) && !motion.skippedStride(i) {
                let t = Float(motion.step+0.21-Double(i))/AscentMotion.cadence
                if t <= 0 || t > 0.44 { continue }
                let pose = motion.road.contact(i)
                guard let side = motion.road.current.runnerFoot(i) else { continue }
                let shoe = pose.p + pose.right*(side == 0 ? -0.115 : 0.115)
                for j in 0..<24 {
                    let a = motion.random(i,j)*2*Float.pi
                    let velocity = pose.world(Vector(cos(a)*1.32,0.82+1.2*motion.random(i,j+8),sin(a)-0.79))
                    let drop = shoe + velocity*t - pose.up*(4.905*t*t)
                    if simd_dot(drop-shoe,pose.up) > 0 {
                        bar(drop,drop+(velocity-pose.up*(9.81*t))*0.016,0.007,5,0.78)
                    }
                }
            }
        }

        // Three counter-rotating collars surround the staircase. They leave
        // a clear bore through the middle, even where the route curves.
        func collar(_ i: Int, _ p: Vector, _ grade: Float) {
            let center = p + up*0.92
            let angle = motion.time * (0.29+0.21*Double(motion.random(i,22)))
            let spin = Float(angle.truncatingRemainder(dividingBy: 2*Double.pi))
            for j in 0...2 {
                let radius: Float = j == 1 ? 4.6 : 5.7
                let axis = center + (north + up*grade) * (Float(j-1)*1.72)
                let count = 48
                for n in 0..<count {
                    let a = Float(n)*2*Float.pi/Float(count) + (j == 1 ? -spin : spin) + Float(j)
                    let out = Vector(cos(a),sin(a),0)
                    let tangent = Vector(sin(a),-cos(a),0)
                    let p = axis+out*radius
                    let tooth = n%4 == 0
                    let depth: Float = tooth ? 1.36 : 0.78
                    let size = Vector(radius*0.127,depth,1.12)
                    box(p,size,7,0.85,x:tangent,y:out)
                    if tooth {
                        box(p-north*0.58,Vector(0.26,1.1,0.09),6,x:tangent,y:out)
                        box(p-out*Float(0.63)-north*Float(0.53),Vector(0.41,0.15,0.16),2,x:tangent,y:out)
                    }
                }
            }
        }

        func gantry(_ i: Int, _ anchor: Vector) {
            let p = anchor + up*(14+4*motion.random(i,5))
            let reach = sin(Float(motion.time.truncatingRemainder(dividingBy: 12)*Double.pi/6)+motion.random(i,7)*5)
            box(p,Vector(42,0.92,2.55),7)
            for j in -7...7 {
                let a = p + east*(Float(j)*2.4)
                let b = a + up*2.1
                bar(a,b,0.11)
                bar(a,b+east*2.4,0.13)
                box(b,Vector(2.51,0.22,1.02),0)
            }
            // A pair of jointed salvage cranes fold and uncurl over the route.
            for s: Float in [-1,1] {
                let pin = p + Vector(s*7,0,-0.43)
                let joint = pin + Vector(s*2.4,-5,-1.4)
                let pitch = 0.21+reach*0.47
                let tip = joint + Vector(-s*6.25*cos(pitch),-6.25*sin(pitch),2.60)
                bar(pin,joint,1.24,7)
                bar(joint,tip,0.81,7)
                bar(pin-north*0.92,joint-north*0.92,0.37,6)
                bar(joint-up*0.62,tip-up*0.62,0.24,6)
                box(joint,Vector(2.4,2.14,2.7),0)
                for n in 0...4 {
                    let a = tip + north*(Float(n)-2)*0.51
                    let angle = 0.71+0.57*reach
                    let b = a + Vector(-s*1.28*sin(angle),-1.28*cos(angle),0.1)
                    let c = b + Vector(-s*cos(pitch),sin(pitch),0)
                    bar(a,b,0.19)
                    bar(b,c,0.13)
                    box(c,Vector(repeating:0.12),2)
                }
                box(joint-north*1.36,Vector(1.46,0.075,0.06),2)
            }
        }
    }
}
