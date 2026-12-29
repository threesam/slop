import Foundation
import simd

extension Ascent.Flight {
    // Footfalls are sampled on the other branch or the escape deck, never
    // on an imaginary flat plane next to the player.
    private func worker(_ step: Float, _ scale: Float, _ uniform: Float, _ sample: (Int) -> V) {
        let index = Int(floor(step))
        let a = sample(index), b = sample(index+1)
        let feet = a+(b-a)*(step-Float(index))
        let direction = sample(index+2)-sample(index-1)
        let forward = simd_normalize(V(direction.x,0,direction.z))
        let right = simd_cross(up,forward)
        let beat = step*Float.pi
        let hip = feet+up*((0.79-0.041*cos(beat*2))*scale)
        let neck = hip+(up*0.49+forward*0.24)*scale
        cloth(hip,neck,0.163*scale,0.204*scale,uniform,0.87)
        cloth(neck+up*(0.071*scale),neck+up*(0.234*scale),0.143*scale,0.123*scale,3)
        let pack = neck-forward*(0.18*scale)
        bar(pack-right*0.12,pack+right*0.12,0.045,2,0.88)
        for leg in 0...1 {
            let sign: Float = leg == 0 ? -1:1
            let k = Int(floor((step-Float(leg)+0.2)/2))*2+leg
            let t = max(0,min(1,(step-Float(k)-0.34)/1.46))
            let first = sample(k), last = sample(k+2)
            let heel = first+(last-first)*(t*t*(3-2*t))
            let foot = heel+(right*(0.115*sign)+up*(0.077+0.42*sin(t*Float.pi)))*scale
            let joint = hip+right*(0.1*sign*scale)
            let v = foot-joint
            let pole = simd_normalize(forward-v*(simd_dot(forward,v)/max(0.001,simd_length_squared(v))))
            let reach = max(Float(0),0.218*scale*scale-0.25*simd_length_squared(v))
            let knee = joint+v*0.5+pole*sqrt(reach)
            cloth(joint,knee,0.099*scale,0.073*scale,3)
            cloth(knee,foot,0.072*scale,0.05*scale,3)
            cloth(foot,foot+forward*(0.16*scale),0.067*scale,0.054*scale,3)
            let swing = cos(beat+0.74)*sign
            let shoulder = neck+right*(0.19*sign*scale)
            let elbow = shoulder+(forward*(0.26*swing-0.09)-up*0.27)*scale
            let wrist = elbow+(forward*0.23+up*(0.09+0.25*swing))*scale
            cloth(shoulder,elbow,0.084*scale,0.063*scale,uniform)
            cloth(elbow,wrist,0.064*scale,0.046*scale,3)
        }
    }

    func courier(_ parcel: Parcel) {
        let s = parcel.section
        let stride = Float(motion.step-Double(s.start+s.entry))+12
        for k in [s.entry,s.exit] {
            let side = east*(k == s.entry ? -s.sign:s.sign)
            let p = parcel.origin+s.path[k].p
            box(p+side*5-up*0.16,V(10,0.32,1.74),7)
            box(p+side*9+up*2.04,V(4.5,5.1,4.35),7)
            box(p+side*6.72+up*1.29,V(0.12,2.58,1.91),0)
            box(p+side*6.64+up*2.68,V(0.12,0.13,2.05),8)
        }
        if stride < -11 || stride > Float(s.length+11) { return }
        worker(stride,1.02,4) { i in
            let k = max(0,min(s.length,i))
            let point = parcel.origin+s.bypass[s.entry+k].p
            return point+east*(s.sign*Float(i-k)*0.68)
        }
    }

    func evacuation(_ parcel: Parcel) {
        let s = parcel.section
        let tap = (s.entry+s.exit)/2-6
        let pose = s.path[tap]
        let axis = pose.right*s.sign
        let z = pose.forward*s.sign
        let width = 5.2+6.9*motion.random(s.id,96)
        let center = parcel.origin+pose.p+up*3.92
        box(center-up*0.12,V(2*width,0.24,2.24),6,x:axis,z:z)
        let age = Float(motion.step-Double(s.start+tap))/AscentMotion.cadence
        let alert = max(0,min(1,min(age+10,1-age)))
        for sign: Float in [-1,1] {
            let a = center+z*sign
            bar(a-axis*width+up*0.94,a+axis*width+up*0.94,0.055)
            for j in -4...4 {
                let post = a+axis*(Float(j)*width/4)
                bar(post,post+up*0.95,0.046)
            }
            let door = center+axis*sign*(width-0.48)
            box(door+up*1.28,V(0.3,2.65,2.3),0,x:axis,z:z)
            let glow = alert*(0.91+0.55*sin(age*5))
            box(door+up*2.65,V(0.48,0.19,2.5),2,0.04+glow,x:axis,z:z)
            bar(door-up*6,door+up*3.5,0.15)
        }
        guard age > -11 && age < 2 else { return }
        for i in 0..<11 {
            let speed = 2.83+motion.random(s.id,i+130)*1.1
            let x = (age+8.5-Float(i)*0.67)*speed-width
            if abs(x) >= width-0.42 { continue }
            let lane = center+z*(i%2 == 0 ? -0.39:0.39)
            worker(x/0.76,0.9+motion.random(s.id,i+145)*0.12,i%4 == 0 ? 4:3) { k in
                lane+axis*(Float(k)*0.76)
            }
        }
    }
}

extension Ascent.Flight {
    // A walking foundry traverses the viaduct. Each foot shuttles between
    // fixed pads on opposite sides of the deck while the body keeps moving.
    func foundry(_ parcel: Parcel) {
        let s = parcel.section
        let k = (s.entry+s.exit)/2+4
        let time = Float(motion.step-Double(s.start+k-28))/AscentMotion.cadence
        guard abs(time) < 21 else { return }
        let pose = s.path[k]
        let origin = parcel.origin+pose.p
        let x = pose.right*s.sign, z = pose.forward*s.sign
        let travel = time*5.7
        let body = origin+x*travel+up*(7.8+0.27*cos(time*5.97))
        box(body,V(13,3.74,7.4),7,0.46,x:x,z:z)
        box(body+up*2.45-x*0.82,V(9,2.71,6.4),7,0.58,x:x,z:z)
        for j in 0..<9 {
            let offset = Float(j)-4
            let base = body+x*offset+up*3.71
            let stack = base+up*(1.5+motion.random(s.id,j)*5)
            bar(base,stack,0.48,7,0.44)
            if j%2 == 0 { box(stack,V(0.24,0.17,0.22),2) }
            let chain = body+x*offset-up*1.81
            let sway = sin(time*1.92+offset*0.61)
            let end = chain-up*(1.19+motion.random(s.id,j+10)*1.6)+x*sway
            bar(chain,end,0.078,0)
            box(end,V(0.21,0.44,0.19),6)
        }
        let head = body+x*8-up*0.51
        box(head,V(3.3,2.8,4.7),7,0.52,x:x,z:z)
        for side: Float in [-1,1] {
            box(head+z*side*2.38,V(2.11,0.21,0.12),2,x:x,z:z)
            let edge = body+z*side*3.81
            bar(edge-x*5.6,edge+x*5.6,0.12,2,0.27)
            for end: Float in [-1,1] {
                let hip = edge+x*end*4.42
                let along = travel+end*4.42+side*1.27
                let stride = along/12
                let pad = floor(stride+0.5)
                let t = min(1,max(0,(stride-pad)*2+0.5))
                let reach = 12*pad-6+12*t*t*(3-2*t)
                let lift = sin(Float.pi*t)
                let foot = origin+x*reach+z*side*3.94+up*(13.6*lift-8)
                let knee = hip+x*end*4+z*side*1.45+up*(lift*4-2)
                bar(hip,knee,1.08,7,0.58)
                bar(knee,foot,0.65,7,0.51)
                bar(knee,knee+(foot-knee)*0.59,0.97,0)
                box(knee,V(1.55,1.55,1.55),7,x:x,z:z)
                box(knee+z*side*0.81,V(0.49,0.49,0.08),2,x:x,z:z)
                box(foot,V(2.2,0.86,1.59),0,x:x,z:z)
            }
        }
    }

    // The body remains behind the lens. Only the ends of two feelers
    // sweep into peripheral vision, lit by the searchlight from behind.
    func pursuit() {
        let pressure = motion.pursuit
        guard pressure > 0 else { return }
        let frame = motion.road.frame
        let t = motion.relative*0.49
        for side: Float in [-1,1] {
            let reach = pressure*(0.54+0.46*sin(t+side*1.34))
            let start = frame.world(V(side*2.25,2.63,-6.4))
            let middle = frame.world(V(side*2.18,1.87+0.35*cos(t),-2.3))
            let joint = frame.world(V(side*1.66,1.60+0.36*cos(t),3.92*reach-2.7))
            let tip = frame.world(V(side*1.19,1.04+0.19*cos(t),4.35*reach-2.48))
            bar(start,middle,0.22,7)
            bar(middle,joint,0.124,6)
            bar(joint,tip,0.084,0)
            let marker = joint+(tip-joint)*0.22
            bar(marker,marker+(tip-joint)*0.11,0.102,2,0.97)
            for j in -1...1 {
                let claw = tip+frame.world(V(0.12*Float(j),-0.18,0.31))
                bar(tip,claw,0.046)
                bar(claw,claw+frame.world(V(-side*0.18,-0.07,-0.06)),0.028,6)
            }
        }
    }
}
