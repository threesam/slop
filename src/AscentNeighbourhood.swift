import Foundation
import simd

extension Ascent.Flight {
    func neighbourhood(_ parcel: Parcel) {
        let s = parcel.section
        let mid = parcel.origin+s.path[s.count/2].p
        guard simd_length_squared(mid) < 126*126 else { return }
        obstruction(parcel)
        switch s.zone {
        case .forest, .suburb, .mall:
            foothills(parcel)
        case .outskirts:
            blocksOfFlats(parcel)
            city(parcel)
        case .industrial:
            pipeYard(parcel)
            city(parcel)
        case .interior, .rooftops:
            city(parcel)
        case .orbit, .eye, .descent: break
        }
    }

    func trailStep(_ index: Int, _ p: V, _ pose: AscentPose, _ s: AscentSection) {
        let k = index-s.start
        let next = s.path[k+1]
        let x = pose.right, z = pose.forward
        let turn = abs(simd_dot(next.forward,x))
        let urban = s.street.homes.blend(index)
        let steel = s.street.city.blend(index)
        let wood = motion.random(index,514) > urban
        let metal = motion.random(index,515) < steel
        let end = s.gap(k+1) || s.gap(k-1)
        let rough = (0.32*motion.random(index,202)-0.41)*(1-urban)
        let width = s.width+rough+0.52*urban*(1-steel)
        let span = 0.777+turn*width*0.51
        let tone = 0.72+0.43*motion.random(index,203)
        box(p-up*0.21,V(width,0.42,span),wood ? 13 : (metal ? 1:14),tone,x:x,z:z)
        if wood {
            for sign: Float in [-1,1] {
                let edge = p+x*(sign*width*0.49)
                let tufts = motion.random(index,sign > 0 ? 205 : 206)
                box(edge-up*0.052,V(0.13+tufts*0.30,0.16,span),12,tone,x:x,z:z)
                if tufts > 0.46 {
                    let root = edge+x*(sign*0.14)
                    for j in 0..<4 {
                        let direction = AscentSection.heading(Float(j)*1.73+tufts)
                        let tip = root+up*(0.08+tufts*0.28)+direction*0.19
                        bar(root,tip,0.034,12,1.48)
                    }
                }
            }
            if end {
                box(p+up*0.006,V(width*0.92,0.012,0.08),10,1.5,x:x,z:z)
            }
        } else {
            for sign: Float in [-1,1] {
                let curb = p+x*(sign*width*0.49)
                box(curb,V(0.17,0.22,span),metal ? 6:14,1.4,x:x,z:z)
            }
            if end {
                box(p+up*0.006,V(width*0.90,0.013,0.09),2,0.52,x:x,z:z)
            }
        }
    }

    // Each crown is a stack of asymmetric, tapered whorls. Use the cheap
    // six-sided mesh for these rather than the runner's rounded joints.
    private func conifer(_ p: V, _ key: Int, _ height: Float, _ spread: Float) {
        let yaw = motion.random(key,207)*6.28
        let z = AscentSection.heading(yaw), x = simd_cross(up,z)
        let radius = 0.052+height*0.015
        let top = p+up*height+z*(height*0.056)
        bar(p-up*2,top-up*0.73,radius*2,10,0.72+0.59*motion.random(key,208))
        let count = height > 7 ? 6 : 4
        let tone = 0.65+motion.random(key,209)*0.89
        for j in 0..<count {
            let f = Float(j)/Float(count)
            let r = spread*(1-f*0.72)*(0.94+0.23*motion.random(key,j+212))
            let h = height*(0.30-0.10*f)
            let center = top-up*(height*(0.61-0.58*f)-h*0.07)
            let across = j%2 == 0 ? x : z
            box(center+across*(r*0.08),V(2*r,h,1.85*r),11,tone*(0.81+0.28*f),
                x:across,z:simd_cross(across,up))
            blocks[blocks.count-1].y.w = 2
        }
        if height > 7 {
            for j in 0..<6 {
                let axis = AscentSection.heading(yaw+Float(j)*2.4)
                let b = p+up*(height*(0.22+0.086*Float(j)))
                bar(b,b+axis*(0.53*spread)+up*(0.37*sin(Float(j))),radius*0.36,10)
                let root = p+axis*radius
                bar(root+up*(radius*2.4),root+axis*(radius*3)-up*0.16,radius*0.84,10)
            }
        }
    }

    private func foothills(_ parcel: Parcel) {
        let s = parcel.section
        let street = s.street
        if AscentSection.slot(s.id) == 0 && simd_length_squared(parcel.origin) < 142*142 {
            clearing(parcel.origin,s.start)
        }
        for i in stride(from:0,to:s.count,by:4) {
            let next = min(s.count,i+4)
            let a = parcel.origin+s.frontage(i).p, b = parcel.origin+s.frontage(next).p
            let mid = (a+b)*0.5
            if simd_length_squared(mid) > 95*95 { continue }
            let axis = simd_normalize(b-a)
            let right = simd_normalize(simd_cross(up,axis))
            let normal = simd_cross(axis,right)
            let depth = simd_distance(a,b)
            let key = s.start+i
            // Follow the hillside under the path, leaving a real cut below
            // each jump. Lots are terraced out from the rising sidewalk.
            let passage = s.passage?.steps.overlaps((i-10)..<(next+7)) == true
            let ledge = s.passage?.shelf == true && s.passage?.steps.overlaps((i-2)..<(next+2)) == true
            let turn = s.needsWideBay(i,next) || ledge
            let margin: Float = turn ? 5.65:0
            // Leave the first bank beyond a tall face recessed too.
            // Otherwise its uphill slab can extend over the lower grips.
            let cut = turn || s.crossings.contains {
                $0.missing.overlaps(i..<next) || ($0.move == .climb && ($0.landing...$0.landing+4).contains(i))
            }
            let paved = street.shops.blend(key)
            let ground: Float = motion.random(key,516) < paved ? 15 : 12
            if !ledge {
                box(mid-up*(cut ? 5.7 : 2.12),V(56,2.8,depth+2.16),ground,0.80,x:right,y:normal,z:axis)
            }
            for sign: Float in [-1,1] {
                let id = key*2+(sign>0 ? 1:0)
                let edge = mid+right*(sign*(9+margin))
                box(edge-up*2.32,V(15,3.85,depth+2.2),ground,x:right,y:normal,z:axis)
                let suburb = street.homes.blend(key,sign)
                let commerce = street.shops.blend(key,sign)
                // The outer tree line survives behind the first houses.
                // Thin the inner trunks to make room for curbs and roads.
                if suburb < 1 {
                    for layer in 0..<3 {
                        let n = id*5+layer
                        let limit: Float = layer == 0 ? 0.42 : (layer == 1 ? 0.52 : 1)
                        if suburb > limit*motion.random(n,517) { continue }
                        let r = motion.random(n,189)
                        let x = Float(layer*5)+3.88+2.67*r+margin+(passage ? 2.1:0)
                        let root = mid+right*(sign*x)+axis*(motion.random(n,192)-0.5)*2.6
                        let height = 7.8+motion.random(n,190)*14.7
                        // Keep the lowest whorl outside the wall-run lane.
                        let spread = min(1.38+1.81*motion.random(n,191),(x-(passage ? 3.35:1.45))*0.57)
                        conifer(root-up*0.67,n,height,spread)
                        if layer == 0 {
                            let sapling = root-up*0.91+axis*1.22
                            conifer(sapling,n+971,1.63+r*5,0.64+r*0.58)
                        }
                    }
                }
                if suburb > 0.08 && !turn {
                    let verge = mid+right*(sign*4.1)
                    box(verge-up*0.62,V(4.5*suburb,0.77,depth+0.60),15,x:right,y:normal,z:axis)
                    if motion.random(id,518) < commerce {
                        box(verge-up*0.22,V(3.9,0.04,0.074),14,1.41,x:right,y:normal,z:axis)
                    } else if motion.random(id,519) > 0.58 {
                        conifer(mid+right*(sign*6.74)-up*0.48,id,4.8+motion.random(id,216)*3.2,1.30)
                    }
                    let spacing = 4*(3+Int(motion.random(s.id,sign > 0 ? 520:521)*2))
                    if suburb > 0.27 && i%spacing == (sign > 0 ? 4:0) {
                        let lamp = mid+right*(sign*2.42)
                        let top = lamp+up*(4.93+1.87*commerce)
                        bar(lamp-up*1.5,top,0.105,6)
                        let arm = top+right*(sign*1.34)+up*0.36
                        bar(top-up*0.16,arm,0.084)
                        box(arm,V(0.75,0.16,0.32),2,0.89)
                        if i+spacing < s.count && !s.needsWideBay(i,i+spacing+4) {
                            let start = s.frontage(i+spacing).p, end = s.frontage(min(i+spacing+4,s.count)).p
                            let pole = simd_normalize(simd_cross(up,end-start))
                            let wire = parcel.origin+(start+end)*Float(0.5)+pole*(sign*2.42)
                            let nextHeight = 4.93+1.87*street.shops.blend(key+spacing,sign)
                            cable(top,wire+up*nextHeight,0.78,0.044)
                        }
                    }
                }
            }
        }
        if s.zone == .forest && motion.random(s.id,522) > 0.35 { flock(s.id,s.start+s.count/2) }
        for lot in street.lots {
            let pose = s.frontage(lot.step), axis = pose.forward
            let p = parcel.origin+pose.p
            if simd_length_squared(p) > 87*87 { continue }
            let out = pose.right*lot.side, key = lot.key
            let turn = s.needsWideBay(lot.step-4,lot.step+4) ||
                (s.passage?.shelf == true && s.passage?.steps.overlaps((lot.step-4)..<(lot.step+5)) == true)
            let position = p+out*(9.95+lot.setback+(turn ? 5.65:0))-up*0.32
            switch lot.use {
            case .trees:
                if street.homes.blend(s.start+lot.step,lot.side) > 0.35 {
                    conifer(position,key,7.2+motion.random(key,523)*6,2.58)
                    conifer(position-axis*2.6-out*2.23,key+341,4.6,1.34)
                }
                continue
            case .house:
                home(position,key,out,axis,lot.size)
            case .shop:
                storefront(position,key,out,axis,lot.size)
            case .flats:
                flats(position,key,lot.side,7+motion.random(key,524)*7)
            }
            let retail = lot.use != .house
            if !turn && motion.random(key,239) > (retail ? 0.21 : 0.57) {
                car(p+out*4.44-up*0.20,key,retail ? axis:out,retail ? out:axis)
            }
        }
    }

    // The clearing continues behind and to the sides of the first tread.
    // This is the same terrain from above, during the roll and on foot.
    private func clearing(_ origin: V, _ start: Int) {
        // End the flat landing at the first terraces. A chute may fall
        // several metres below the clearing just beyond the flare lane.
        box(origin+V(0,-3.38,-55),V(216,5.21,116),12,0.95)
        for j in -13...7 {
            for i in -12...12 {
                if j >= 0 && abs(i) < 4 { continue }
                let key = start+j*35+i
                let a = motion.random(key,387)
                let x = (Float(i)+a*0.59)*6.34
                let z = (Float(j)+motion.random(key,388)*0.68)*6.34
                // Keep the flare lane free all the way to the landing.
                if abs(x) < 4.8 && z > -31 { continue }
                let p = origin+V(x,-1,z)
                if simd_length_squared(p)>136*136 { continue }
                let h = 5.6+16.4*motion.random(key,389)
                let tone = 0.72+0.61*motion.random(key,390)
                let size = 4.6+2.4*a
                let index = blocks.count
                box(p+up*(h*0.38),V(size,h*0.81,size),11,tone)
                box(p+up*(h*0.73),V(size*0.69,h*0.65,size*0.75),11,tone)
                blocks[index].y.w = 2
                blocks[index+1].y.w = 2
            }
        }
    }

    private func home(_ p: V, _ key: Int, _ x: V, _ z: V, _ size: Float) {
        let height: Float = (motion.random(key,222) > 0.55 ? 5.68 : 3.46)+0.39*motion.random(key,525)
        let width = size
        let pitch: Float = 0.34+0.44*motion.random(key,526)
        let tone = 0.61+motion.random(key,223)*0.72
        func part(_ a: Float, _ b: Float, _ c: Float, _ size: V, _ m: Float, _ shade: Float = 1) {
            box(p+x*a+up*b+z*(c*width),V(size.x,size.y,size.z*width),m,shade,x:x,z:z)
        }
        part(0,(height-3.5)/2,0,V(6.74,height+3.5,7.96),16,tone)
        for i in 0..<6 {
            part(0,height+(0.28+Float(i)*0.56)*pitch,0,V(6.74-Float(i)*1.11,0.57*pitch,7.9),16,tone)
        }
        for side: Float in [-1,1] {
            let slope = simd_normalize(x+up*(-side*pitch))
            let normal = simd_normalize(up+x*(side*pitch))
            let roof = p+x*(side*1.91)+up*(height+1.90*pitch)
            box(roof,V(3.98*hypot(1,pitch),0.23,8.91*width),15,0.81,x:slope,y:normal,z:z)
        }
        if motion.random(key,527) < 0.68 {
            part(1.81,height+1.38,4.8*motion.random(key,528)-2.4,V(0.83,3.9,0.88),17)
        }
        for h: Float in [1.78,4.50] where h < height {
            for j: Float in [-2.4,0,2.4] {
                let lit = motion.random(key,Int(j*4+h)+231)>0.47
                let window: Float = lit ? 2 : 18
                part(-3.40,h,j,V(0.12,1.32,1.36),window,lit ? 0.35:1)
                part(-3.48,h,j,V(0.075,1.36,0.09),0)
                part(-3.48,h,j,V(0.075,0.08,1.46),0)
                part(j,h,-4,V(1.19,1.33,0.11),window,lit ? 0.31:1)
                part(j,h,-4.08,V(0.07,1.38,0.10),0)
            }
        }
        part(-3.54,1.25,0,V(0.14,2.60,1.36),17)
        part(-4.1,2.73,0,V(1.72,0.18,3.2),15)
        for side: Float in [-1,1] { part(-4.8,1.17,side*1.42,V(0.15,3.11,0.15),16) }
        for j in -5...5 {
            part(-4.85,0.24,Float(j)*0.80,V(0.17,1.86,0.13),16)
        }
        part(-4.85,0.76,0,V(0.12,0.14,8.66),16)
    }

    private func car(_ p: V, _ key: Int, _ x: V, _ z: V) {
        let colour: Float = motion.random(key,241)>0.58 ? 17:6
        box(p+up*0.61,V(1.78,0.78,3.80),colour,1.27,x:x,z:z)
        box(p+up*1.16,V(1.55,0.65,2.16),18,x:x,z:z)
        box(p+up*1.51,V(1.67,0.096,2.27),colour,x:x,z:z)
        for s: Float in [-1,1] {
            let edge = p+x*(s*0.78)
            for j: Float in [-1,1] { box(edge+z*(j*1.23)+up*0.36,V(0.36,0.7,0.71),0,x:x,z:z) }
            box(edge+up*0.77-z*1.92,V(0.22,0.14,0.09),2,0.47,x:x,z:z)
        }
    }

    private func storefront(_ p: V, _ key: Int, _ x: V, _ z: V, _ size: Float) {
        let span = size
        let colour: Float = motion.random(key,242) < 0.5 ? 2 : 8
        func part(_ a: Float, _ b: Float, _ c: Float, _ size: V, _ m: Float, _ tone: Float = 1) {
            box(p+x*a+up*b+z*(c*span),V(size.x,size.y,size.z*span),m,tone,x:x,z:z)
        }
        let floors = Int(motion.random(key,529)*2.44)
        let rise = Float(floors)*3.1
        part(1.7,0.94+rise*0.5,0,V(8.8,8.8+rise,10.04),17,0.86)
        if floors > 0 {
            part(-2.8,5.36+rise*0.5,0,V(0.32,rise,9.96),19)
            part(1.61,5.47+rise,0,V(9.5,0.26,10.22),14)
        }
        part(-2.80,2,0,V(0.20,3.81,9.7),18)
        part(-3.55,3.84,0,V(2.28,0.45,10.2),6)
        part(-4.72,3.91,0,V(0.09,0.13,10.2),colour,0.72)
        part(-2.98,4.72,0,V(0.48,1.28,9.94),15)
        for i in -4...4 {
            part(-3,1.74,Float(i)*1.15,V(0.12,3.84,0.094),6)
            part(-3.28,4.78,Float(i)*0.74,V(0.14,0.23+motion.random(key,255+i)*0.62,0.52),colour,0.80)
        }
        for sign: Float in [-1,1] {
            part(-4.45,1.4,sign*4.52,V(0.28,4.76,0.28),14)
        }
        if motion.random(key,266) > 0.53 {
            part(-5.95,3.65,0,V(0.17,9.4,0.17),6)
            for i in 0..<3 {
                let h = 6.29+Float(i)*0.91
                part(-5.95,h,0,V(2.71,0.89,0.36),0)
                part(-5.95,h,-0.20,V(2.38,0.63,0.12),i == 1 ? 8:colour,0.58)
            }
        }
    }

    private func blocksOfFlats(_ parcel: Parcel) {
        let s = parcel.section
        for i in stride(from:4,to:s.count,by:13) {
            let p = parcel.origin+s.path[i].p
            for side: Float in [-1,1] {
                let key = (s.start+i)*2+(side>0 ? 1:0)
                let x = (side>0 ? s.bounds.upperBound:s.bounds.lowerBound)+side*8.8
                let base = V(parcel.origin.x+x,p.y,p.z)
                guard motion.road.clearLot(base,width:8,depth:8,owner:s.id) else { continue }
                let urban = s.street.city.blend(s.start+i,side)
                let plant = s.street.works.blend(s.start+i,side)
                if motion.random(key,530) > urban {
                    storefront(base,key,east*side,north,0.89)
                } else if motion.random(key,531) < plant {
                    chimney(base-up*2,key)
                    bar(base-up*7,base+up*1.8,0.64,6)
                } else {
                    flats(base,key,side,5+urban*motion.random(key,275)*16)
                }
            }
        }
    }

    private func flats(_ base: V, _ key: Int, _ side: Float, _ height: Float) {
        let roof = base+up*height
        box(roof-up*18,V(8,36,8),19,0.6+motion.random(key,279)*0.65)
        box(roof,V(8.57,0.4,8.54),14)
        for j in 1...7 {
            let balcony = roof-up*(Float(j)*3.24)-east*(side*4.45)
            box(balcony,V(1.2,0.14,3.67),6)
            bar(balcony-east*side,balcony-east*side+up*3.24,0.09)
            bar(balcony+north*1.62,balcony-north*1.62+up*3.24,0.14)
        }
        if motion.random(key,288)>0.44 {
            let tank = roof+up*3.2
            for j in 0..<12 {
                let radial = AscentSection.heading(Float(j)*Float.pi/6)
                let tangent = simd_cross(up,radial)
                box(tank+radial*1.51,V(0.86,3.52,0.12),10,x:tangent,z:radial)
                bar(tank+radial*1.64+up*1.74,tank+up*2.66,0.46,6)
                if j%3 == 0 { bar(roof+radial*1.6,tank+radial*1.38,0.17) }
            }
        }
    }

    private func pipeYard(_ parcel: Parcel) {
        let s = parcel.section
        for side: Float in [-1,1] {
            let line = s.id*2+(side > 0 ? 1:0)
            let setback = 6.8+motion.random(line,532)*2.3
            let x = (side>0 ? s.bounds.upperBound:s.bounds.lowerBound)+side*setback
            let pitch = 11+Int(5*motion.random(line,533))
            let pipes = 2+Int(motion.random(line,534)*3)
            var last: V?
            for j in stride(from:2,to:s.count,by:pitch) {
                let pos = s.path[j].p
                let anchor = parcel.origin+V(x,pos.y,pos.z)
                guard motion.road.clearLot(anchor,width:5,depth:5,owner:s.id) else { last = nil; continue }
                let key = (s.start+j)*2+(side > 0 ? 1:0)
                if motion.random(key,535) > s.street.works.blend(s.start+j,side) {
                    flats(anchor,key,side,6+9*motion.random(key,536))
                    last = nil
                    continue
                }
                if motion.random(key,537) < 0.53 { chimney(anchor-up*1.64,key) }
                for k in 0..<pipes {
                    let offset = V(side*1.32,Float(k)*0.78+1,0)
                    if let last { bar(last+offset,anchor+offset,0.64,k==1 ? 17:6) }
                    box(anchor+offset,V(0.84,0.88,0.28),6)
                }
                bar(anchor-up*30,anchor+up*4.2,0.33,7)
                last = anchor
            }
        }
    }
}
