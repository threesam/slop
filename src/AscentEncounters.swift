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
        let age = Float(motion.step-Double(s.start+tap))/4.1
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
