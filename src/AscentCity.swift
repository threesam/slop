import Foundation
import simd

extension Ascent.Flight {
    typealias V = AscentVector
    typealias Parcel = AscentWindow.Parcel

    func stairs(_ parcel: Parcel) {
        let s = parcel.section
        for k in 0..<s.count {
            let p = parcel.origin + s.path[k].p
            guard simd_length_squared(p) < 85*85 else { continue }
            let index = s.start+k
            let fork = !s.bypass.isEmpty && k > s.entry && k < s.exit
            let joined = fork && abs(s.path[k].p.x-s.bypass[k].p.x) < 2.55 && abs(s.path[k].p.y-s.bypass[k].p.y) < 1
            if motion.gap(index) {
                for j in 0...6 {
                    let a = p + V((motion.random(index,j)-0.5)*s.width,-1.1-motion.random(index,j+1)*2,0)
                    bar(a,a+V(0,-2*motion.random(index,j+4),-0.27),0.045)
                }
                continue
            }
            if joined {
                let center = (s.path[k].p+s.bypass[k].p)*0.5
                let width = abs(s.path[k].p.x-s.bypass[k].p.x)+2.68
                tread(index,parcel.origin+center,AscentPose(p:center,forward:north,up:up),width,0.79,true)
            } else {
                let width = fork ? 2.68 : s.width+0.23*Float(sin(Double(index)*0.134))
                if s.kind == .turntable && (s.entry-1...s.exit).contains(k) {
                    tread(index,p,s.path[k],width,0.758,true)
                } else {
                    slab(s.path,k,index,parcel.origin,width,true)
                }
                if fork { slab(s.bypass,k,index,parcel.origin,width,false) }
            }
            if s.kind == .viaduct && k%11 == 3 {
                for side: Float in [-1,1] {
                    let a = p+s.path[k].right*side*(s.width*0.5-0.16)
                    bar(a-up*0.25,a-up*33,0.26,7)
                    bar(a-up*4,p-up*0.34,0.12)
                }
            }
        }
    }

    private func slab(_ track: [AscentPose], _ i: Int, _ index: Int, _ origin: V,
                      _ width: Float, _ chosen: Bool) {
        let pose = track[i], next = track[i+1]
        let length = simd_dot(next.p-pose.p,pose.forward)
        let turn = abs(simd_dot(next.forward,pose.right))
        let span = length + min(0.32,turn*width*0.5)
        tread(index,origin+pose.p,pose,width,span+0.008,chosen)
    }

    private func tread(_ i: Int, _ p: V, _ pose: AscentPose, _ width: Float, _ span: Float, _ chosen: Bool) {
        let x = pose.right, y = pose.up, z = pose.forward
        box(p-y*0.16,V(width,0.32,span),1,0.69+motion.random(i,4)*0.35,x:x,y:y,z:z)
        if simd_length_squared(p) > 61*61 { return }
        let edge = p-z*(span*0.5)
        box(edge-y*0.027,V(width+0.009,0.054,0.045),6,0.91,x:x,y:y,z:z)
        for sign: Float in [-1,1] {
            let rail = p+x*(width*0.5-0.065)*sign
            box(rail-y*0.235,V(0.135,0.47,span+0.008),6,x:x,y:y,z:z)
            if i%3 == 0 {
                let tip = rail+y*0.215
                bar(rail-y*0.68,tip,0.098)
                box(tip,V(0.102,0.079,0.107),chosen ? 2:6,0.89,x:x,y:y,z:z)
            }
        }
    }

    func city(_ parcel: Parcel) {
        let s = parcel.section
        let mid = (s.entry+s.exit)/2
        let p = parcel.origin+s.path[mid].p
        let key = s.id
        if simd_length_squared(p) < 99*99 {
            machinery(parcel)
            if s.kind == .viaduct { gantry(key,p) }
            if s.kind == .switchyard {
                for j in [1,3] {
                    let k = s.entry+s.length*j/4
                    let roof = parcel.origin+V(0,s.path[k].p.y+7,s.path[k].p.z)
                    tower(key+j,roof,2.72,5.5)
                }
                collar(key,parcel.origin+s.path[s.entry-6].p,s.rise/0.674)
            }
            if motion.random(key,53) < 0.43 { flock(key,s.start+mid) }
        }
        // Place the skyline outside the swept bounds, including the return
        // lanes of the switchbacks and the unselected side of a fork.
        let low = s.bounds.lowerBound, high = s.bounds.upperBound
        let runs = max(2,Int(s.displacement.z/10))
        for j in 0..<runs {
            let fraction = (Float(j)+0.5)/Float(runs)
            let base = parcel.origin+s.displacement*fraction
            for side in 0...1 {
                let index = key*31+2*j+side
                let near = 10+10*motion.random(index,11)
                let x = side == 0 ? low-near : high+near
                let roof = V(parcel.origin.x+x,base.y+motion.random(index,12)*29-6,base.z)
                guard simd_length_squared(V(roof.x,0,roof.z)) < 82*82 else { continue }
                tower(index,roof,4.6+5*motion.random(index,13),7.8)
                let post = roof+up*2
                cable(post,post+V(side == 0 ? -2:2,6,-18),2.6,0.045)
                cable(post+east*0.41,post+V(side == 0 ? -2:2,6,-18),2.2,0.033)
            }
        }
    }

    func tower(_ key: Int, _ roof: V, _ width: Float, _ depth: Float) {
        box(roof-up*34,V(width,68,depth),7)
        for j in 0...5 {
            let rnd = motion.random(key,j)
            let foot = roof + V((rnd-0.5)*width*0.93,0,-depth*0.49)
            let a = foot+up*(1.6+motion.random(key,j+9)*9)
            bar(foot-up*36,a,0.057+0.42*rnd)
            if j%2 == 0 { box(a,V(0.15,0.13,0.15),2) }
            box(roof-up*(Float(j)*3.48+0.4),V(width+0.38,0.25,depth+0.54),0)
        }
    }
}
