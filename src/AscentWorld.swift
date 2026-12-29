import Foundation
import simd

extension Ascent {
    final class Flight {
        let motion: AscentMotion
        let gaze: AscentMotion.Gaze?
        let east = Vector(1,0,0), up = Vector(0,1,0), north = Vector(0,0,1)
        var blocks = [Solid](), rounded = [Solid]()

        init(_ t: Double, _ seed: UInt64, firstPerson: Bool) {
            motion = AscentMotion(t, seed)
            gaze = firstPerson ? motion.gaze : nil
            blocks.reserveCapacity(2400)
            rounded.reserveCapacity(72)
            stairs()
            if let gaze { arms(gaze) } else { runner() }
            city()
            let station = Int(floor(motion.step/17))
            for i in (station-1)...(station+7) {
                if i%7 == 4 { gantry(i) }
                if i%7 == 2 { collar(i) }
            }
            spray()
            flock()
        }

        private func chase() -> AscentMotion.Gaze {
            let yaw = Float(sin(motion.time*0.51 + motion.phase)), sway = Float(sin(motion.time*0.81))
            let eye = Vector(1.16*yaw + 0.20*sway,
                             0.52 + 0.16*sway + Float(cos(motion.step*2*Double.pi)) * 0.013 + motion.lift*0.32,
                             -4.52 + 0.41*Float(sin(motion.time*0.36)))
            let look = Vector(Float(motion.bend(motion.step+4)-motion.bend(motion.step))*0.28, 1.70 + 0.12*sway, 0)
            let forward = simd_normalize(look-eye)
            let right = simd_normalize(simd_cross(up + east*(0.026*yaw), forward))
            return AscentMotion.Gaze(eye: eye, forward: forward, right: right)
        }

        func camera(_ aspect: Float) -> View {
            let view = gaze ?? chase()
            let lens: Float = (gaze == nil ? 1.74 : 1.47) * min(1, sqrt(aspect*1.3))
            let light = Vector(0.139*Float(cos(0.125*motion.time + motion.phase)), 0.575 + 0.03*Float(cos(motion.time*0.27)), 1)
            let sun = simd_normalize(light)
            return View(eye: Row(view.eye,Float(motion.time.truncatingRemainder(dividingBy: 4096))),
                        right: Row(view.right,lens/aspect), up: Row(simd_cross(view.forward,view.right),lens),
                        forward: Row(view.forward,Float(motion.phase)), light: Row(sun,Float(sin(motion.time*0.17))), size: .zero)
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

        // Only the sleeves and gloves cross the eye line. Swing from the
        // shoulders, letting the hands separate for balance over a gap.
        private func arms(_ gaze: AscentMotion.Gaze) {
            let right = simd_normalize(simd_cross(up,gaze.forward))
            let forward = simd_cross(right,up)
            let jump = motion.lift/0.215
            for side: Float in [-1,1] {
                let out = right*side
                let cycle = side*cos(motion.beat+0.79)
                let swing = cycle*(1.26-0.26*cycle*cycle)
                let shoulder = gaze.eye + out*0.20 - up*0.21 - forward*0.15
                let upper = out*(0.092+0.22*jump) - up*(0.24-0.085*swing*swing)
                    + forward*(0.32*swing-0.052)
                let elbow = shoulder + simd_normalize(upper)*0.34
                let forearm = simd_normalize(forward*0.38 + up*(0.13+0.23*swing) - out*0.052)
                let wrist = elbow + forearm*0.30
                cloth(shoulder,elbow,0.105,0.078,4)
                cloth(elbow,wrist-forearm*0.021,0.076,0.055,4)
                cloth(wrist-forearm*0.025,wrist,0.052,0.045,3,2)
                cloth(wrist,wrist+forearm*0.012,0.045,0.044,4)

                let thumbSide = simd_normalize(simd_cross(forearm,right))
                let palm = simd_cross(forearm,thumbSide)*side
                cloth(wrist+forearm*0.015,wrist+forearm*0.056,0.038,0.039,3,2.2)
                for finger in 0..<4 {
                    let base = wrist + thumbSide*(0.031-0.020*Float(finger))
                    let tip = base + forearm*(finger == 3 ? 0.072 : 0.086)
                    let knuckle = tip - palm*0.021
                    cloth(base+forearm*0.041-palm*0.020,knuckle,0.015,0.013,3,2.6)
                    cloth(knuckle,tip+palm*0.021,0.013,0.012,3,2)
                }
                let thumb = wrist + thumbSide*0.029 + forearm*0.030
                let joint = thumb + forearm*0.030 + palm*0.016
                cloth(thumb,joint,0.021,0.018,3,2.6)
                let tip = joint + palm*0.019 + forearm*0.019 - thumbSide*0.012
                cloth(joint,tip,0.018,0.014,3,2.2)
            }
        }

        func runner() {
            let beat = motion.beat, gait = sin(beat), twist = cos(beat)
            let jump = motion.lift/0.215, pelvis = motion.pelvis
            let neck = pelvis + Vector(0.045*twist,0.48-0.09*jump,0.28+jump*0.12)
            let back = neck - pelvis
            let hip = motion.hip
            let shoulder = Vector(0.193,0.034*twist,-0.092*gait)
            // 3 is fabric in shadow, 4 is the dyed oilskin, 5 is retroreflective trim.
            cloth(pelvis-hip, pelvis+hip, 0.115,0.115,3)
            for i in 0...1 {
                let sign: Float = i == 0 ? -1 : 1
                let (root,knee,foot,pitch) = motion.leg(i)
                cloth(root,knee,0.113,0.079,3,1.4)
                cloth(knee,foot,0.087,0.053,3,1.25)
                cloth(foot,foot+(knee-foot)*0.33,0.074,0.084,3,0.74)
                let toe = Vector(sign*0.06,-sin(pitch),cos(pitch))
                let sole = foot - Vector(0,0.024,0)
                cloth(sole-toe*0.043,sole+toe*0.167,0.074,0.066,3,0.75,flat:0.81)
                cloth(sole-toe*0.041-up*0.04,sole+toe*0.184-up*0.04,0.069,0.069,3,1.38,flat:0.38)

                let arm = neck + shoulder*sign
                let swing = sign * cos(beat + 0.79)
                let elbow = arm + simd_normalize(Vector(sign*(0.091+0.35*jump), -0.24+0.11*swing*swing+jump*0.11, swing*0.32-0.10))*0.34
                let hand = elbow + simd_normalize(Vector(-sign*0.115,0.12 + swing*0.32,0.25+swing*0.15))*0.30
                cloth(arm,elbow,0.106,0.08,4,0.79)
                cloth(elbow,hand,0.083,0.058,4,0.93)
                cloth(arm+(elbow-arm)*0.35,arm+(elbow-arm)*0.45,0.099,0.098,5)
                cloth(hand,hand+(hand-elbow)*0.24,0.063,0.047,3)
            }
            let hem = pelvis + up*0.056 - north*0.053
            cloth(hem,neck,0.188,0.225,4,1,flat:0.74)
            cloth(hem-up*0.023,hem+up*0.039,0.199,0.196,4,0.76,flat:0.83)
            cloth(neck,neck+Vector(0,0.105,0.045),0.17,0.136,4,0.78)
            let hood = neck + Vector(0,0.165,0.096)
            cloth(hood-up*0.05,hood+up*0.081+north*0.043,0.144,0.12,3,1.28,flat:1.06)
            cloth(hood+up*0.074,hood+up*0.086+north*0.13,0.114,0.111,3,1.18,flat:0.64)
            let pack = pelvis + back*0.64 - north*0.176
            cloth(pack-back*0.23,pack+back*0.20,0.145,0.151,3,1.45,flat:0.62)
            for s: Float in [-1,1] {
                let strap = east*(0.10*s)
                bar(pack+strap-back*0.23-north*0.068,pack+strap+back*0.18-north*0.068,0.026,3)
            }
            let lamp = pack + back*0.14 - north*0.097
            bar(lamp-east*0.054,lamp+east*0.054,0.024,2)
            // Wind pulls two loose ends away from the pack.
            for j in 0...1 {
                var a = neck - east*0.135
                for k in 1...9 {
                    let f = Float(k)/9
                    let wave = Float((motion.time*9.8).truncatingRemainder(dividingBy: 2*Double.pi))-f*6+Float(j)
                    let drift = Vector(-0.14 - f*(0.46 + 0.13*sin(wave)),-f*(0.28+0.10*sin(wave+0.7)),-f*0.76)
                    let b = neck + drift*(1-Float(j)*0.32)
                    bar(a,b,(1-0.6*f)*0.054,4,1.46)
                    a = b
                }
            }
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

        func stairs() {
            for i in (motion.base-9)...(motion.base+127) {
                let station = Int((Double(i)/17).rounded())
                let inCollar = station%7 == 2 && abs(i-station*17) <= 6
                let p = motion.point(Double(i))
                let width = 3.26 + 0.53*Float(sin(Double(i)*0.184)) + 0.21*motion.random(i,2)
                let variation = 0.65 + 0.42*motion.random(i,3)
                if motion.gap(i) {
                    // Broken stringers hang below a jump. Nothing covers the opening.
                    for j in 0...6 {
                        let a = p + Vector((motion.random(i,j)-0.5)*width,-1.1-motion.random(i,j+1)*2,0)
                        bar(a,a+Vector(0,-2*motion.random(i,j+4),-0.27),0.045)
                    }
                    continue
                }
                box(p-up*0.16,Vector(width,0.32,motion.run),1,variation)
                if i > motion.base+96 { continue }
                let edge = p - north*(motion.run*0.5)
                box(edge-up*0.022,Vector(width+0.024,0.044,0.047),6,variation)
                for s: Float in [-1,1] {
                    let end = p + east*(s*(width*0.5-0.055))
                    box(end-up*0.136,Vector(0.135,0.31,motion.run+0.004),6)
                    if i%4 == 0 {
                        let tip = end + up*0.25
                        bar(end,tip,0.087)
                        box(tip,Vector(0.074,0.089,0.074),2,0.62)
                    }
                    if i%11 == 0 && !inCollar {
                        let depth = 4+motion.random(i,4)*12
                        bar(end-up*0.22,end-up*depth,0.19)
                        bar(end-up*3.7,p-Vector(0,1.22,2.1),0.14)
                    }
                }
                if i%13 == 5 && !inCollar {
                    let side: Float = motion.random(i,5) > 0.5 ? -1 : 1
                    let root = p + east*(width*0.5*side)
                    let post = root + up*(1.6+3.9*motion.random(i,10))
                    bar(root-up,post,0.098)
                    bar(post-east*0.28,post+east*0.28,0.071)
                    for s: Float in [-1,1] {
                        let a = post + east*(s*0.20)
                        cable(a,a+Vector(19*side,8+4*s,5),5+s*0.21,0.018)
                    }
                }
            }
        }

        func city() {
            let station = Int(floor(motion.step/17))
            for i in (station-2)...(station+10) {
                let s = Double(i*17)
                let p = motion.point(s)
                for j in 0...1 {
                    let key = 2*i+j
                    let sign: Float = j == 0 ? -1 : 1
                    let open = (i+2) % 10 < 6
                    let near = (open ? 14.6 : i%7 == 2 ? 9.2 : 5.2) + 6*motion.random(key,1)
                    let tower = p + east*(sign*(near+3.8))
                    let w = 3.8+3.5*motion.random(key,5)
                    let top = tower + up*((open ? 9 : 30)*motion.random(key,11)-5)
                    box(top-up*32,Vector(w,64,5.4),7)
                    for n in 0..<5 {
                        let g = motion.random(key,n+7)
                        let a = top + Vector((g-0.5)*w,0,-2.32)
                        bar(a-up*30,a+up*(g*8+1),0.06+0.38*g)
                        if n%2 == 0 { box(a+up*(g*8+1),Vector(repeating:0.145),2) }
                        box(top-up*(Float(n)*2.9+0.95),Vector(w+0.35,0.22,5.75),0)
                    }
                    let t = Float((motion.time*0.54).truncatingRemainder(dividingBy: Double.pi*2))
                    let shift = sin(t+6*motion.random(key,7))
                    let lift = p + Vector(sign*near,shift*9,3.5)
                    box(lift,Vector(1.78,5.6,2.10),7)
                    for lane: Float in [-0.66,0.66] {
                        let guide = lift + east*lane
                        bar(guide-up*45,guide+up*58,0.056)
                    }
                    for y: Float in [-2.7,-2.35,2.35,2.7] {
                        box(lift+up*y,Vector(1.91,0.19,2.22),0)
                    }
                    box(lift + Vector(0,2.0,-1.062),Vector(1.34,0.08,0.06),2)
                    if !open && j == 0 {
                        let a = tower + Vector(0,9,-3)
                        let b = p + Vector(-sign*17,17,21)
                        cable(a,b,5.4,0.045)
                        cable(a+up*0.65,b+up*0.42,5.4,0.036)
                    }
                }
            }
        }

        // Flocks wheel out of the lift shafts. Birds in the same group
        // share a trajectory but bank and beat their wings independently.
        func flock() {
            let index = Int(floor(motion.step/47))
            for i in index...(index+1) {
                let middle = Double(i*47+26)
                let age = Float(motion.step-middle)/4.1
                let sign: Float = i%2 == 0 ? 1 : -1
                for j in 0..<52 {
                    let id = i*53+j
                    let f = age + (motion.random(id,1)-0.5)*2.3
                    let x = (f+3.1)*4.8*sign
                    if abs(x) > 32 { continue }
                    let arc = sin(f*1.48+2*motion.random(id,9))
                    let y = 6+2.5*arc+3*motion.random(id,4)
                    let center = motion.point(middle) + Vector(x,y,motion.random(id,2)*4)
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
        }

        // Short ballistic splashes start from the actual boot contact.
        func spray() {
            for i in (motion.base-2)...(motion.base+1) where !motion.gap(i) {
                let t = Float(motion.step+0.21-Double(i))/4.1
                if t <= 0 || t > 0.44 { continue }
                let shoe = motion.point(Double(i)) + Vector(i%2 == 0 ? -0.115 : 0.115,0,0)
                for j in 0..<24 {
                    let a = motion.random(i,j)*2*Float.pi
                    let velocity = Vector(cos(a)*1.32,0.82+1.2*motion.random(i,j+8),sin(a)-0.79)
                    let drop = shoe + velocity*t - up*(4.905*t*t)
                    if drop.y > shoe.y {
                        bar(drop,drop+(velocity-up*(9.81*t))*0.016,0.007,5,0.78)
                    }
                }
            }
        }

        // Three counter-rotating collars surround the staircase. They leave
        // a clear bore through the middle, even where the route curves.
        func collar(_ i: Int) {
            let center = motion.point(Double(i*17)) + up*0.92
            let angle = motion.time * (0.29+0.21*Double(motion.random(i,22)))
            let spin = Float(angle.truncatingRemainder(dividingBy: 2*Double.pi))
            for j in 0...2 {
                let radius: Float = j == 1 ? 4.6 : 5.7
                let axis = center + (north + up*(motion.rise/motion.run)) * (Float(j-1)*1.72)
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
                        box(p-out*0.63-north*0.53,Vector(0.41,0.15,0.16),2,x:tangent,y:out)
                    }
                }
            }
        }

        func gantry(_ i: Int) {
            let p = motion.point(Double(i*17)) + up*(14+4*motion.random(i,5))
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
