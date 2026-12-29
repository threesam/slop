import Foundation
import simd

extension Ascent.Flight {
    typealias V = AscentVector
    typealias Parcel = AscentWindow.Parcel

    func stairs(_ parcel: Parcel) {
        let s = parcel.section
        for crossing in s.crossings { crossingStructure(crossing, parcel) }
        if let path = s.passage {
            let center = parcel.origin+s.path[(path.start+path.end)/2].p
            if simd_length_squared(center) < 89*89 {
                if path.shelf { ledge(parcel,path) } else { chute(parcel,path) }
            }
        }
        for k in 0..<s.count {
            if s.passage?.steps.contains(k) == true { continue }
            let p = parcel.origin + s.path[k].p
            guard simd_length_squared(p) < 85*85 else { continue }
            let index = s.start+k
            if let turn = s.cut, abs(k-turn.plant) <= 2 {
                kickPlate(turn,k,p,s)
                continue
            }
            if s.kind == .trail {
                if !s.gap(k) { trailStep(index,p,s.path[k],s) }
                continue
            }
            let fork = !s.bypass.isEmpty && k > s.entry && k < s.exit
            let joined = fork && abs(s.path[k].p.x-s.bypass[k].p.x) < 2.55 && abs(s.path[k].p.y-s.bypass[k].p.y) < 1
            if s.gap(k) {
                if fork { slab(s.bypass,k,index,parcel.origin,2.68,false) }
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

    private func kickPlate(_ cut: AscentCut, _ k: Int, _ p: V, _ s: AscentSection) {
        let step = s.path[k], x = step.right, z = step.forward
        let face: Float = s.zone == .forest ? 10:6
        let d = abs(k-cut.plant)
        // Taper the flights at the apex. Full-width nosings would cross
        // each other where the inside of a tight bend doubles back.
        let width: Float = d == 2 ? 1.81 : 1.32
        box(p-up*0.19,V(width,0.38,0.88),face,1.12,x:x,z:z)
        guard d == 0 else { return }
        let normal = step.world(cut.normal)
        let bank = simd_cross(normal,z)
        let contact = p+step.world(cut.surface)
        let back = contact-x*(cut.side*0.27)
        box(back-up*0.34,V(0.54,0.83,0.68),face,x:x,z:z)
        box(contact-normal*0.095,V(1.02,0.19,0.78),face,1.4,x:bank,y:normal,z:z)
        for j in -2...2 {
            let ridge = contact+z*(0.15*Float(j))
            box(ridge,V(0.87,0.012,0.042),5,0.86,x:bank,y:normal,z:z)
        }
        bar(back-up*0.55,p-up*1.46,0.22,face)
    }

    private func crossingStructure(_ crossing: AscentSection.Crossing, _ parcel: Parcel) {
        let s = parcel.section
        let middle = s.path[crossing.center]
        let p = parcel.origin + middle.p
        guard simd_length_squared(p) < 64*64 else { return }
        let x = middle.right, y = middle.up, z = middle.forward
        if crossing.move == .corner, let line = s.corner {
            cornerWalls(parcel,line)
            return
        }
        if crossing.hanging {
            let hold = s.anchor(crossing)
            let grip = parcel.origin+hold.p
            let tone: Float = s.zone == .forest ? 10:6
            let x = hold.right, z = hold.forward
            if crossing.move == .swing {
                let half = s.width*0.5+0.68
                bar(grip-x*half,grip+x*half,0.073,tone)
                for side: Float in [-1,1] {
                    let post = grip+x*(side*half)
                    bar(post-y*6,post+y*0.32,0.19,tone)
                    bar(post-y*1.08,post-x*(side*0.51),0.096,tone)
                    let wrap = grip+x*(side*0.26)
                    bar(wrap-x*0.13,wrap+x*0.13,0.081,5,0.75)
                }
            } else {
                box(grip-y*1.68+z*0.32,V(s.width+0.26,3.33,0.64),tone,x:x,z:z)
                box(grip-y*0.065+z*0.105,V(s.width+0.34,0.13,0.21),tone,1.48,x:x,z:z)
                if crossing.move == .climb {
                    for rung in 1...6 {
                        let hand = rung%2 == 1 ? crossing.side : -crossing.side
                        let point = grip-y*(Float(rung)*AscentTransfer.spacing)+x*(hand*0.22)
                        let width: Float = rung == 4 ? 0.91 : 0.54
                        box(point-y*0.063-z*0.048,V(width,0.126,0.11),tone,1.43,x:x,z:z)
                        box(point-y*0.036-z*0.105,V(0.21,0.04,0.012),5,1.1,x:x,z:z)
                    }
                }
                for side: Float in [-1,1] {
                    let mark = grip+x*(side*0.25)-y*0.06-z*0.005
                    box(mark,V(0.23,0.035,0.02),5,x:x,z:z)
                }
            }
            return
        }
        if s.zone == .forest {
            switch crossing.move {
            case .leap, .swing, .mantle, .climb, .corner: break
            case .vault:
                let rail = p+y*(AscentSection.Crossing.railHeight-0.09)
                box(rail,V(s.width,0.18,0.22),10,x:x,y:y,z:z)
                for side: Float in [-1,1] {
                    let end = rail+x*(side*s.width*0.43)
                    bar(end-y*1.95,end+y*0.08,0.19,10)
                }
            case .wall:
                let wall = p+x*(crossing.side*(AscentSection.Crossing.wallX+0.6))
                box(wall-y*0.63,V(1.2,7.4,4.6),13,0.74,x:x,y:y,z:z)
                box(wall+y*3.1,V(1.32,0.24,4.78),12,x:x,y:y,z:z)
            }
            return
        }
        for end in [-1,1] {
            let step = s.path[crossing.center+end*crossing.span]
            let edge = parcel.origin+step.p-step.forward*(Float(end)*0.30)
            // Anchor bent reinforcing rods below the broken edge. Local
            // down points away from the runner even on an inverted flight.
            let key = s.start+crossing.center+end
            for j in 0..<6 {
                let side = (motion.random(key,j)-0.5)*s.width*0.85
                let root = edge+step.right*side-step.up*0.22
                let bend = root-step.forward*(Float(end)*(0.15+motion.random(key,j+8)*0.29))
                bar(root,bend,0.044,6)
                bar(bend,bend-step.up*(0.21+0.86*motion.random(key,j+16)),0.037)
            }
            for i in -2...2 {
                let strip = edge+step.right*(Float(i)*0.39)+step.up*0.006
                box(strip,V(0.28,0.013,0.061),2,0.56,x:step.right,y:step.up,z:step.forward)
            }
        }
        switch crossing.move {
        case .leap, .swing, .mantle, .climb, .corner: break
        case .vault:
            let rail = p+y*AscentSection.Crossing.railHeight
            let half = s.width*0.43
            box(rail-y*0.066,V(half*2+0.2,0.132,0.19),6,x:x,y:y,z:z)
            box(rail-y*0.032-z*0.101,V(1.39,0.045,0.016),2,0.68,x:x,y:y,z:z)
            for side: Float in [-1,1] {
                let cap = rail+x*(half*side)
                bar(cap-y*1.66,cap-y*0.075,0.14,7)
                box(cap-y*0.13,V(0.24,0.25,0.25),7,x:x,y:y,z:z)
                for end in [-1,1] {
                    let tread = s.path[crossing.center+end*crossing.span]
                    let pin = parcel.origin+tread.p+tread.right*(half*side)-tread.up*0.21
                    bar(cap-y*1.58,pin,0.12,6)
                }
            }
        case .wall:
            // The inner face and the planted boot use the same plane.
            let out = x*crossing.side
            let face = p+out*AscentSection.Crossing.wallX
            box(face+out*0.135-y*1.3,V(0.27,8.2,4.65),7,x:x,y:y,z:z)
            for j in -2...2 {
                let seam = face+z*(Float(j)*0.905)
                let h = Float(j)*s.rise*1.18
                box(seam-out*0.008+y*h,V(0.016,3.7,0.874),6,0.80,x:x,y:y,z:z)
                for k: Float in [0.02,1.58] {
                    let start = seam-out*0.026+y*(k+h)
                    bar(start-z*0.44-y*0.13,start+z*0.44+y*0.13,0.035,2,0.58)
                }
                bar(seam+out*0.27-y*4,seam+out*0.27+y*3,0.26,7)
            }
        }
    }

    private func cornerWalls(_ parcel: Parcel, _ line: AscentCorner) {
        let s = parcel.section
        let entry = s.path[line.start]
        let base = parcel.origin+entry.p
        let x = entry.right*line.side, z = entry.forward
        let forest = s.zone == .forest
        let body: Float = forest ? 13:14, trim: Float = forest ? 10:6
        func block(_ p: V, _ scale: V, _ material: Float, _ tone: Float = 1) {
            box(base+entry.world(line.orient(p)),scale,material,tone,x:entry.right,z:z)
        }

        // A flush running face with the supports behind the contact plane.
        let wall = AscentCorner.wall
        block(V(wall-0.48,-1.90,2.55),V(0.96,10.2,3.92),body)
        block(V(wall-0.52,3.26,2.55),V(1.17,0.14,4.03),forest ? 12:trim)
        for j in 0...3 {
            let along = 0.69+1.22*Float(j)
            block(V(wall-1.0,-1.9,along),V(0.27,10.28,0.21),trim)
            block(V(wall+0.003,1.65,along),V(0.011,3.07,0.023),trim,0.64)
        }
        for tick: Float in [2,3.5,5] {
            let boot = AscentCorner.wallPlant(tick)
            block(V(wall,boot.y-0.15,boot.z),V(0.015,0.043,0.46),forest ? 10:5,1.32)
        }
        // The two lips meet at one exposed corner. Leave space underneath
        // the overhang for the boots and beyond it for the outgoing flight.
        let lip = line.lip
        block(lip+V(1.02,-4.59,-1.19),V(1.74,8.88,2.08),body)
        block(lip+V(1.00,-0.09,-1.18),V(2,0.18,2.36),trim,1.24)
        block(lip+V(0,-0.079,-0.69),V(0.014,0.043,1.38),5)
        block(lip+V(0.67,-0.079,0),V(1.34,0.043,0.014),5)
        for i in 0...2 {
            let n = Float(i)*0.77+0.34
            block(lip+V(n,-1.96,-0.13),V(0.12,3.55,0.12),trim)
            block(lip+V(0.13,-1.96,-n),V(0.12,3.55,0.12),trim)
        }
        let exit = base+entry.world(line.orient(line.exit))
        for side: Float in [-1,1] {
            let post = exit+z*(side*1.11)-up*0.23
            bar(post,post-up*8,0.19,trim)
            bar(post-up*1.26,post+x*1.46+up*0.23,0.14,trim)
            bar(post-x*0.33,post+x*0.31,0.11,2)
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
        let orbit = motion.road.current.street.orbit
        for sign: Float in [-1,1] {
            let rail = p+x*(width*0.5-0.065)*sign
            box(rail-y*0.235,V(0.135,0.47,span+0.008),6,x:x,y:y,z:z)
            if i%3 == 0 {
                let tip = rail+y*0.215
                bar(rail-y*0.68,tip,0.098)
                let cyan = i > orbit.step-50 && motion.random(i,sign>0 ? 540:541) < orbit.blend(i,sign)
                box(tip,V(0.102,0.079,0.107),chosen ? (cyan ? 21:2):6,0.89,x:x,y:y,z:z)
            }
        }
    }

    func city(_ parcel: Parcel) {
        let s = parcel.section
        let mid = (s.entry+s.exit)/2
        let p = parcel.origin+s.path[mid].p
        let key = s.id
        if (6...9).contains(AscentSection.slot(s.id)) { factory(parcel) }
        if simd_length_squared(p) < 109*109 {
            machinery(parcel)
            if s.encounter {
                if s.kind == .switchyard { courier(parcel) }
                if s.kind == .factory { evacuation(parcel) }
            }
            if !s.quiet && (s.kind == .factory || s.kind == .viaduct) {
                let tap = s.path[s.entry+7]
                let p = parcel.origin+tap.p+tap.right*(s.sign*2.13)
                bar(p-up*6,p,0.37,7)
                bar(p-up*0.16,p,0.53,6)
            }
            if s.kind == .viaduct {
                // The forward edge of the tank just overtops the lowest
                // steps on a surge. Its rim keeps the far end contained.
                let tide = Float(sin(motion.time*0.83+Double(key)))
                let water = parcel.origin+V(0,-0.16+0.36*tide,7.7)
                box(water-up*2.5,V(34,5,16.18),9)
                for side: Float in [-1,1] {
                    box(parcel.origin+V(16.9*side,-1.7,7.7),V(0.59,6,16.7),7)
                }
                box(parcel.origin+V(0,-1.8,15.91),V(34,5.67,0.49),7)
            }
            if s.kind == .viaduct {
                if s.encounter { foundry(parcel) } else { gantry(key,p) }
            }
            if s.kind == .switchyard {
                for j in [1,3] {
                    let k = s.entry+s.length*j/4
                    let roof = parcel.origin+V(0,s.path[k].p.y+7,s.path[k].p.z)
                    if motion.road.clearLot(roof,width:2.72,depth:5.5,owner:key) {
                        tower(key+j,roof,2.72,5.5)
                    }
                }
                collar(key,parcel.origin+s.path[s.entry-6].p,s.rise/0.674)
            }
            if !s.quiet && s.kind != .factory && motion.random(key,53) < 0.43 { flock(key,s.start+mid) }
        }
        if s.zone == .interior || s.zone == .outskirts { return }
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
                let address = s.start+Int(fraction*Float(s.count))
                let fall = s.street.orbit.blend(address,side == 0 ? -1:1)*44
                let roof = V(parcel.origin.x+x,base.y+motion.random(index,12)*29-6-fall,base.z)
                guard simd_length_squared(V(roof.x,0,roof.z)) < 82*82 else { continue }
                if s.kind == .viaduct && s.encounter {
                    // Leave a clear avenue for the walking foundry.
                    let crossing = s.path[mid+4]
                    let depth = simd_dot(roof-parcel.origin-crossing.p,crossing.forward)
                    if abs(depth) < 13 { continue }
                }
                let width = 4.6+5*motion.random(index,13)
                guard motion.road.clearLot(roof,width:width,depth:7.8,owner:key) else { continue }
                tower(index,roof,width,7.8)
                if motion.random(index,32) < 0.36 { chimney(roof,index) }
                let post = roof+up*2
                cable(post,post+V(side == 0 ? -2:2,6,-18),2.6,0.045)
                cable(post+east*0.41,post+V(side == 0 ? -2:2,6,-18),2.2,0.033)
            }
        }
    }

    func obstruction(_ parcel: Parcel) {
        let s = parcel.section
        guard s.obstacle != .none else { return }
        let pose = s.path[s.hurdle]
        let x = pose.right, z = pose.forward
        let p = pose.p+parcel.origin
        if s.obstacle == .ledge {
            box(p-up*0.43,V(s.width+0.14,0.84,0.76),7,x:x,z:z)
            box(p-up*0.054-z*0.354,V(s.width,0.105,0.12),6,x:x,z:z)
            let stripe = p-up*Float(0.18)-z*Float(0.384)
            for i in -3...3 {
                box(stripe+x*(Float(i)*0.29),V(0.19,0.04,0.018),2,0.29,x:x,z:z)
            }
            return
        }
        // Cut away the lintel once it passes between the rear lens and the runner.
        if gaze == nil && motion.step > Double(s.start+s.hurdle)+1.8 { return }
        let slide = s.obstacle == .slide
        let gate = p+up*(slide ? 0.97:1.32)
        let depth: Float = slide ? 2.34:0.57
        box(gate+up*0.87,V(s.width+1.9,1.74,depth),7,x:x,z:z)
        let rim = gate+up*0.075-z*depth*0.5
        box(rim,V(s.width+2.1,0.15,0.13),6,x:x,z:z)
        for k in -6...6 {
            box(rim+x*(Float(k)*0.29)-z*0.07,V(0.19,0.048,0.04),2,0.52,x:x,z:z)
        }
        for side: Float in [-1,1] {
            let foot = p+x*side*(s.width*0.5+0.46)
            bar(foot-up*3,foot+up*5.6,0.38,7)
            bar(foot+up*4,foot+up*7,0.17,6)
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
