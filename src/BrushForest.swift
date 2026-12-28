import Foundation
import simd

// Each command lays a curved ribbon of paint. Points, pressure and bow are
// in display pixels. For a cached image (bristles.w == -2), segment is
// its screen rectangle, pressure is its atlas rectangle, and colour holds
// depth, haze, branch snow and opacity. During a bake, 2 marks a snow cap.
struct BrushMark {
    var segment, pressure, colour, bristles: SIMD4<Float>
}

// Walk seconds, not frame counts. Each hit removes exactly what has grown
// back. Old falls continue while the next dusting starts to gather.
struct BranchSnow {
    struct Fall { let start, amount: Double }
    private(set) var falls: [Fall] = []
    private var last: Double?
    func cover(_ now: Double) -> Double {
        guard let last else { return 1 }
        let t = min(1, max(0, (now-last)/6))
        return t*(2-t)
    }
    mutating func hit(_ now: Double) {
        if let last, now-last < 0.055 { return }
        let amount = cover(now)
        falls.append(Fall(start: now, amount: amount))
        last = now
        prune(now)
    }
    mutating func prune(_ now: Double) {
        falls.removeAll { now-$0.start > 4.5 }
    }
}

final class BrushForest {
    typealias Point = SIMD2<Float>
    typealias Colour = SIMD3<Float>
    var marks = [BrushMark]()
    private var width: Float = 0, height: Float = 0, unit: Float = 1
    private var depth: Float = 0, haze: Float = 0, opacity: Float = 1
    private var series = 0, next = 0
    private var fog = Colour.zero
    private var light = Colour(repeating: 1)
    private var night: Float = 0

    // Cache a pair of transparent paintings per tree, with exactly the same
    // branches in both. Light, distance, snow and the moving ornaments stay live.
    static let branchedTree: Int32 = 23
    static let atlasSize = SIMD2(4096, 8192)
    private struct Painting {
        var uv, bounds: SIMD4<Float>
        var origins: [SIMD4<Float>]
    }
    private var entries = [SIMD3<Int>:Painting]()
    private var planned = [Int32:SIMD3<Int>]()
    private var capacity = [Int]()
    private let sizes = [128,256,512,1024,2048,64,128,256,512]
    private var free = [[Point]]()
    private lazy var studio = BrushForest()
    private var baking = false
    private var snowStroke = false
    private var origins = [SIMD4<Float>]()
    private(set) var clearTiles = [SIMD4<Float>]()
    private(set) var paintTiles = [BrushMark]()
    private var cover: Float = 1
    private var falls = [BranchSnow.Fall]()
    private var now = 0.0
    private var floorAt: ((Float,Float) -> Float)?

    private func beginPaint(_ things: [GT], _ prims: [GP]) {
        if free.isEmpty {
            // Reserve the two 2048px tiles for crowns filling the view.
            // Boulders and logs have separate, smaller slots.
            let rows = [0,768,2048,3584,4608,6656,6912,7168,7680,8192]
            free = sizes.enumerated().map { i, size in
                stride(from: rows[i], to: rows[i+1], by: size).flatMap { y in
                    stride(from: 0, to: Self.atlasSize.x, by: size).map { x in Point(Float(x), Float(y)) }
                }
            }
            capacity = free.map { $0.count }
        }
        // Reserve nearest first. Evict *before* drawing so an instant jump
        // to a new grove has exactly the same detail as its second frame.
        planned.removeAll(keepingCapacity:true)
        var remaining = capacity
        var needed = Set<SIMD3<Int>>()
        for p in prims.reversed() {
            let fir = p.type == 1 || p.type == 3 || p.type == Self.branchedTree
            if !fir && p.type != 6 && p.type != 13 { continue }
            let t = things[Int(p.thing)]
            if t.alpha < 0.01 || (p.type == 3 && t.sb < (t.base-t.crown*0.9)*t.sc) { continue }
            let span = max(t.height-(p.type == 3 ? t.base : 0), t.crown*2.55)*t.sc
            let first = fir ? 0 : 5, last = fir ? 4 : 8
            var tier = first
            while tier < last && span > Float(sizes[tier])*0.91 { tier += 1 }
            while remaining[tier] == 0 && tier > first { tier -= 1 }
            if remaining[tier] == 0 { continue }
            let key = SIMD3(Int(t.id),Int(p.type),tier)
            remaining[tier] -= 1
            planned[p.thing] = key
            needed.insert(key)
        }
        for (key, value) in entries where !needed.contains(key) {
            free[key.z].append(Point(value.uv.x, value.uv.y))
            entries.removeValue(forKey:key)
        }
        clearTiles.removeAll(keepingCapacity:true)
        paintTiles.removeAll(keepingCapacity:true)
    }

    // Paint in local space with fixed branch geometry. The same strokes
    // remain on the same bough at every projection and cache resolution.
    private func localPaint(_ t: GT, _ code: Int32, _ parts: [GP]) {
        var local = t
        local.sc = 100
        local.su = 12000; local.sb = 12000
        width = 24000; height = 24000
        baking = true
        series = Int(t.id); next = 0
        marks.removeAll(keepingCapacity:true)
        origins.removeAll(keepingCapacity:true)
        depth = 10
        if code == 1 || code == 3 {
            local.z = 12
            firCrown(local,code == 3)
        } else if code == Self.branchedTree {
            paintBranches(local,parts)
        } else {
            let h = local.height*local.sc
            boulder(Point(local.su,local.sb-h*0.46),local.crown*local.sc,h,code == 13)
        }
    }

    private func cached(_ t: GT, _ primitive: GP, _ parts: [GP]) -> Bool {
        let code = primitive.type, fir = code == 1 || code == 3 || code == Self.branchedTree
        if code == 3 && t.sb < (t.base-t.crown*0.9)*t.sc { return true }
        guard let key = planned[primitive.thing] else { return false }
        let tier = key.z
        if entries[key] == nil {
            guard let origin = free[tier].popLast() else { return false }
            studio.localPaint(t,code,parts)
            guard !studio.marks.isEmpty else { free[tier].append(origin); return false }
            let size = Float(sizes[tier])
            clearTiles.append(SIMD4(origin.x,origin.y,origin.x+size,origin.y+size))
            var lo = Point(repeating: Float.infinity), hi = -lo
            for m in studio.marks {
                let a = Point(m.segment.x,m.segment.y), b = Point(m.segment.z,m.segment.w)
                let r = 1.24*max(m.pressure.x,m.pressure.y)+abs(m.pressure.z)
                lo = simd_min(lo,simd_min(a,b)-r); hi = simd_max(hi,simd_max(a,b)+r)
            }
            let scale = (size-4)/(hi-lo).max()
            lo -= 2/scale; hi += 2/scale
            let end = origin+(hi-lo)*scale
            let offset = origin-lo*scale
            for var m in studio.marks {
                m.segment = m.segment*scale+SIMD4(offset.x,offset.y,offset.x,offset.y)
                m.pressure = m.pressure*scale; m.pressure.w = 0
                paintTiles.append(m)
            }
            let bounds = (SIMD4(lo.x,lo.y,hi.x,hi.y)-12000)/100
            entries[key] = Painting(uv:SIMD4(origin.x,origin.y,end.x,end.y),bounds:bounds,
                                    origins:studio.origins)
        }
        let tile = entries[key]!
        let screen = tile.bounds*t.sc + SIMD4(t.su,t.sb,t.su,t.sb)
        marks.append(BrushMark(segment:screen,pressure:tile.uv,colour:SIMD4(depth,haze,fir ? cover : 1,opacity),
                               bristles:SIMD4(0,0,0,-2)))
        if !falls.isEmpty {
            for p in tile.origins { release(p,t) }
        }
        return true
    }

    // Coordinates are in metres from the root. Break the cap into a heavy
    // centre and lighter crumbs. Spread on contact, then blend into the floor.
    private func release(_ p: SIMD4<Float>, _ t: GT) {
        let x = t.su+p.x*t.sc
        if x < -t.sc || x > width+t.sc { return }
        for fall in falls {
            let age = Float(now-fall.start)
            let mass = Float(fall.amount)
            if age < 0 || p.w > min(1,mass*4) { continue }
            let count = t.z < 16 && mass > 0.24 ? 3 : 1
            for i in 0..<count {
                let seed = p.w+Float(i)*0.37
                let f = seed-floor(seed)
                let dt = max(0,age-0.085*f)
                let g: Float = 4.9 - Float(i)*0.68
                let rootImpact = sqrt(p.y/g)
                if dt > rootImpact+0.65 { continue }
                func offset(_ time: Float) -> Float {
                    (f-0.5)*(0.8*time+p.z)+0.08*sin(7*time+seed*11)*time
                }
                // At the foot of a slope a branch can overhang higher
                // or lower snow. Resolve the landing underneath each clump.
                let rootY = t.sb
                let groundY: Float
                if dt > rootImpact-0.3, let floorAt {
                    groundY = floorAt(x+offset(rootImpact)*t.sc,t.z)
                } else { groundY = rootY }
                let distance = max(0,p.y+(groundY-rootY)/t.sc)
                let impact = sqrt(distance/g)
                let settled = max(0,dt-impact)
                if settled > 0.36 { continue }
                let time = min(dt,impact)
                let y = groundY - max(0,distance-g*time*time)*t.sc
                let drift = offset(time)
                let radius = max(0.72, min(0.105,p.z*0.17)*t.sc*sqrt(mass)*(i == 0 ? 1 : 0.47))
                if y < -radius*2 || y > height+radius*2 { continue }
                let centre = Point(x+drift*t.sc,y)
                let flat = fade(0,0.10,settled)
                let half = Point(radius*(1.18+1.65*flat),radius*(f-0.5+time*0.94)*(1-flat))
                let r = radius*(1-flat*0.69)
                let alpha = 1-fade(0.05,0.36,settled)
                next = Int(seed*15091)
                lay(centre-half,centre+half,r,0.57*r,-0.34*r,rgb(i == 2 ? 0xb0d4ff : 0xfff7da),alpha)
            }
        }
    }

    private func cap(_ a: Point, _ b: Point, _ t: GT, _ j: Int) {
        let f = random(j,97)
        let mid = a+(b-a)*(0.23+0.62*f)
        let drop = SIMD4((mid.x-t.su)/t.sc,max(0,(t.sb-mid.y)/t.sc),simd_length(b-a)/t.sc,f)
        if baking { origins.append(drop) }
        else if !falls.isEmpty { release(drop,t) }
    }

    private func rgb(_ code: Int) -> Colour {
        Colour(Float((code >> 16) & 255),Float((code >> 8) & 255),Float(code & 255)) / 255
    }
    private func random(_ i: Int, _ k: Int) -> Float { Float(hash(series, i, 3901+k)) }

    private func fade(_ from: Float, _ to: Float, _ value: Float) -> Float {
        let t = min(1, max(0, (value-from)/(to-from)))
        return t*t*(3-2*t)
    }

    // The pressure changes between the heel and the breaking tip. The
    // canvas is never filled with a shape behind a mark.
    private func lay(_ a: Point, _ b: Point, _ w: Float, _ tip: Float, _ bow: Float, _ colour: Colour,
                     _ alpha: Float = 1, glow: Bool = false) {
        next &+= 1
        let margin = max(w,tip)*1.6 + abs(bow)
        if max(a.x,b.x) < -margin || min(a.x,b.x) > width+margin ||
            max(a.y,b.y) < -margin || min(a.y,b.y) > height+margin || max(w,tip) < 0.12 { return }
        let amount = min(1, max(w,tip)*2.15)*opacity*alpha*(snowStroke && !baking ? cover : 1)
        if amount < 0.018 { return }
        let r = random(next,1)
        var c = colour
        if !glow {
            let v = simd_dot(c, Colour(0.24,0.61,0.15))
            c += (c-v)*0.22
            c = c*light
            if night > 0 {
                c += Colour(0.018,0.052,0.14) * ((0.32+v)*night)
                c += Colour(0.62,0.29,0.033)*(max(0,colour.x-colour.z)*night)
            }
            c += (fog-c)*haze
        }
        let segment = SIMD4(a.x,a.y,b.x,b.y)
        let profile = SIMD4(max(0.44,w),max(0.34,tip),bow,depth)
        let grain = SIMD4<Float>(r,random(next,2),random(next,3),snowStroke ? 2 : (glow ? 1 : 0))
        marks.append(BrushMark(segment: segment, pressure: profile, colour: SIMD4(c,amount), bristles: grain))
    }

    // Successive touches follow the long axis of a cheek, coat, shoulder,
    // fur, mitten or stone. Leave some shadow and warm catching edges.
    private func mass(_ centre: Point, _ x: Float, _ y: Float, _ axis: Point, _ colour: Colour,
                      _ alpha: Float = 1, glow: Bool = false) {
        let major = max(x,y), minor = min(x,y)
        if major < 0.28 || minor < 0.12 { return }
        let t = x >= y ? axis : Point(-axis.y,axis.x)
        let n = Point(-t.y,t.x)
        let detail = fade(1.1,3.7,minor/unit)
        if detail < 1 {
            let span = t*(major*1.09)
            lay(centre-span,centre+span,minor*1.04,minor*0.91,-minor*0.14,colour,alpha*(1-detail),glow:glow)
        } else { next &+= 1 }
        if detail == 0 { return }
        // Choose bands by physical size, so stepping closer cannot redistribute them.
        let nBands = min(13,max(3,Int((minor*depth / (24*unit)).rounded())))
        let size = minor / Float(nBands)
        for j in 0..<nBands {
            let v = 2*(Float(j)+0.5)/Float(nBands)-1
            let p = centre+n*(minor*v*0.71)
            let d = major*sqrt(max(0,1-v*v))
            let sh = 0.95 - 0.23*v*n.y + (random(j,37)-0.5)*0.32
            let c = colour*sh + Colour(0.070,0.053,0.010)*max(0,-v)
            let bend = minor*v*0.37 + 0.74*size*(random(j,41)-0.5)
            lay(p-t*d*1.10,p+t*d*1.05,size*1.76,size*1.47,bend,c,alpha*detail,glow:glow)
        }
    }

    private func shaft(_ a: Point, _ b: Point, _ ra: Float, _ rb: Float, _ colour: Colour, glow: Bool = false) {
        let length = simd_length(b-a)
        if length < 0.5 { mass(a,ra,rb,Point(1,0),colour,glow:glow); return }
        let axis = (b-a)/length, normal = Point(-axis.y,axis.x)
        let large = max(ra,rb)
        let bow = min(length*0.06,large*0.24)
        let start = a-axis*ra*0.82, end = b+axis*rb*0.85
        lay(start,end,ra*1.16,rb*1.12,bow,colour*0.85,glow:glow)
        if large > 0.9*unit {
            lay(start-normal*ra*0.36,end-normal*rb*0.34,ra*0.66,rb*0.53,bow,colour*1.15,fade(0.9,2.2,large/unit),glow:glow)
        }
        if large > 3.1*unit {
            let detail = fade(3.1,5.4,large/unit)
            lay(a+normal*ra*0.65,b+normal*rb*0.52,ra*0.14,rb*0.28,bow,colour*0.72,detail,glow:glow)
            lay(a-normal*ra*0.63,b-normal*rb*0.66,ra*0.24,rb*0.11,bow,colour*1.15+rgb(0x231a0c),detail,glow:glow)
        }
    }

    private func timber(_ base: Point, _ top: Point, _ bottom: Float, _ tip: Float, _ birch: Bool) {
        let colour = rgb(birch ? 0xddd8c4 : 0x573141)
        let length = max(0.01,simd_length(top-base))
        let direction = (top-base)/length, across = Point(-direction.y,direction.x)
        let bend = (random(0,15)-0.5)*min(bottom*2.4,length*0.11)
        lay(base,top,bottom*1.11,tip*1.05,bend,colour*0.65)
        let grain = fade(1.8,5.4,bottom/unit)
        if grain == 0 { return }
        let count = max(2,min(12,Int((bottom*depth/(32*unit)).rounded())))
        for i in 0..<count {
            let d = (Float(i)+0.5)*2/Float(count)-1
            let a = base+across*(d*bottom)
            let b = top+across*(d*tip)
            let streak = bottom*1.86/Float(count)
            let sheen = 0.77+0.48*d + 0.55*(random(i,34)-0.35)
            var pigment = colour*sheen
            if !birch {
                pigment += d > 0.5 ? rgb(0x733608)*random(i,45) : rgb(0x001c3b)*random(i,34)
            }
            lay(a,b,streak,max(0.36,tip*1.6/Float(count)),bend+0.91*streak*sin(Float(i)*2.2),pigment,grain)
        }
        if bottom > 3*unit {
            let lines = min(144,length/(4*unit))
            for i in 0..<Int(lines) {
                let s = random(i,9), q = (random(i,10)-0.5)*1.76
                let r = bottom*(1-s)+tip*s
                let pos = base+(top-base)*s+across*(q*r+4*s*(1-s)*bend)
                let angle = birch ? across-direction*0.28 : direction+across*0.076
                let delta = angle*min(r*(0.21+random(i,16)),length*0.074)
                let shade = i%3 == 0 ? rgb(0x191f3a) : (i%3 == 1 ? rgb(0xb55d2a) : rgb(0x534269))
                let streak = birch ? rgb(0x514132) : (i%7 == 0 ? rgb(0xdca33e) : shade)
                lay(pos-delta,pos+delta,0.12*r,0.045*r,(random(i,71)-0.5)*r*0.33,streak,0.81*fade(3,6,bottom/unit)*fade(0,8,lines-Float(i)-1))
            }
        }
    }

    // Fir crowns are fans of arcing strokes. The green silhouette, the
    // downturned tips, and the upward-facing snow all use the same branch.
    private func firCrown(_ t: GT, _ giant: Bool) {
        let foot = Point(t.su,t.sb)
        let h = t.height*t.sc, r = t.crown*t.sc
        let rise = max(0.1,(t.height-t.base)*t.sc)
        let lean = r*(random(0,7)-0.5)*0.56
        if !giant { timber(foot,foot+Point(lean,-h),t.sc*(0.082+0.011*t.height),0.38*unit,false) }
        if t.sb - h + rise + r*0.64 < 0 { return }
        // The tree never changes its branch plan. Reveal nested sprays
        // with distance and give every branch its own stable bristle IDs.
        let rank = giant ? 19 : 16
        let extraRows = fade(76,53,t.z)
        let sprigs = fade(44,30,t.z)
        let needles = fade(21,12,t.z)
        let accents = fade(28,17,t.z)
        let snow = fade(31,20,t.z)
        let treeOpacity = opacity
        defer { opacity = treeOpacity }
        let pin = rise/Float(rank)
        let shade = rgb(0x152d43), pine = rgb(0x396446), yellow = rgb(0xad9e36)
        let tip = foot+Point(lean,-h)
        next = 100
        // A bank of deep, upward sweeps in the heart of the tree.
        for j in -3...3 {
            let a = Float(j)*0.145
            let b = foot+Point(a*r,-h+rise*(0.98-0.13*abs(a)))
            lay(b,tip,0.19*r,0.016*r,a*0.23*r,shade*(0.68+random(j,8)*0.56))
        }
        for k in 0..<rank {
            let rowOpacity = treeOpacity * (k%2 == 0 ? 1 : extraRows)
            if rowOpacity < 0.018 { continue }
            let v = (Float(k)+0.41+0.47*(random(k,48)-0.5))/Float(rank)
            let reach = r*pow(v,0.82)
            let hub = tip + Point(-lean*v+0.061*reach*sin(11*v),rise*v)
            if hub.y < -reach*0.85-pin || hub.y > height+reach*0.31+pin {continue}
            for side in [-1,1] {
                let j = k*4+side
                let branch = 2000 + j*128
                next = branch
                opacity = rowOpacity
                let dir = Float(side)
                let span = reach*(0.61+0.53*random(j,11))
                let drop = span*(0.10+0.38*random(j,12)) + pin*0.21
                let a = hub+Point(-dir*0.12*reach,(random(j,13)-0.5)*pin*0.84)
                let b = hub+Point(span*dir,drop)
                let broad = min(pin*0.79,reach*0.37)
                let sweep = span*(0.05+random(j,14)*0.23)
                let hue = 0.57*random(j,15)+0.17*dir+0.20
                let dark = shade*(0.54+random(j,16)*0.61)
                let green = dark+(pine-dark)*hue
                lay(a,b,broad*1.44,broad*0.19,sweep*dir,dark)
                lay(a-Point(0,broad*0.24),b,broad*0.95,broad*0.11,sweep*dir*0.76,green)
                let leaves = needles > 0 ? 11 : (sprigs > 0 ? 4 : 1)
                for i in 0..<leaves {
                    let key = j*43+i
                    // Stepping by three visits all eleven sites. The first four span the bough.
                    let slot = (5+i*3)%11
                    let u = (Float(slot)+random(key,18)*0.53)/11
                    next = branch+4+i*6
                    opacity = rowOpacity * (i == 0 ? 1 : (i < 4 ? sprigs : needles))
                    let root = a+(b-a)*u+Point(0,sweep*3.0*u*(1-u))
                    let frond = min(pin*1.55,span*0.59)*(0.42+random(key,19)*1.13)
                    let end = root+Point(dir*frond*(0.05+1.02*random(key,20)),frond*(0.28+0.81*random(key,21)))
                    let pigment = green+(random(key,22)-0.40)*(pine*0.95+yellow*0.21)
                    lay(root-Point(0,0.25*broad),end,broad*0.56,broad*0.07,dir*frond*0.14,pigment)
                    if accents > 0 {
                        opacity *= accents
                        lay(root,end+Point(dir*0.20*frond,0),broad*0.18,broad*0.041,dir*frond*0.26,
                            i%3 == 1 ? green+rgb(0x393913) : dark*0.61)
                        for l in 0..<3 {
                            let m = key*5+l
                            let f = random(m,85)
                            let pos = root+(end-root)*f+Point(0,broad*(random(m,86)-0.5))
                            let d = Point(frond*dir*(0.13+0.35*random(m,81)),frond*(0.09+0.43*random(m,83)))
                            let c = l == 0 ? dark*0.73 : (l == 1 ? green+rgb(0x24403c) : pigment+rgb(0x484017))
                            lay(pos-d*0.26,pos+d,0.16*broad,0.03*broad,frond*dir*0.11,c)
                        }
                    }
                }
                next = branch+80
                opacity = rowOpacity
                if random(j,25) > 0.32 {
                    let pos = 0.03+0.34*random(j,26)
                    let s0 = a+(b-a)*pos-Point(0,broad*0.89-sweep*2.7*pos*(1-pos))
                    let s1 = a+(b-a)*(0.72+0.30*random(j,27))-Point(0,broad*0.25)
                    let slope = sweep*dir*(0.19+0.60*random(j,57))
                    cap(s0,s1,t,j)
                    next = branch+80
                    snowStroke = true
                    defer { snowStroke = false }
                    let ice = rgb(0x88afda)*(0.47+0.61*random(j,30))
                    lay(s0,s1,broad*0.39,broad*0.21,slope,ice)
                    let white = rgb(0xfff4c4)*(0.58+0.50*random(j,31))
                    let a0 = s0-Point(0,broad*0.24)
                    lay(a0,s1,broad*0.21,broad*0.082,slope*0.71,white)
                    if snow > 0 {
                        opacity = rowOpacity*snow
                        for l in 0..<9 {
                            let m = j*11+l
                            let f = Float(l)/10
                            let y = 4*slope*dir*f*(1-f) + (random(m,53)-0.65)*broad*0.53
                            let p = a0+(s1-a0)*f+Point(0,y)
                            let d = (s1-a0)*(0.10+0.21*random(m,55))+Point(0,(random(m,54)-0.38)*broad*0.63)
                            let shade = l%4 == 0 ? ice : white*(0.66+0.47*random(m,51))
                            lay(p-d*0.44,p+d*0.63,broad*0.23,broad*0.091,dir*broad*0.14,shade)
                        }
                    }
                }
            }
        }
    }

    // Overlapping facets and slumped banks of snow give each stone its own weight.
    private func boulder(_ centre: Point, _ w: Float, _ h: Float, _ log: Bool) {
        let tilt = (random(0,4)-0.5)*0.32
        let side = Point(cos(tilt),sin(tilt))
        let up = Point(side.y,-side.x)
        let shade = rgb(log ? 0x54313b : 0x353860)
        mass(centre,w*0.93,h*0.52,side,shade)
        // Add facets gradually. Snow and stone use independent sequences.
        let density = min(145, max(4,w/(1.12*unit)))
        let count = Int(density)
        next = 200
        for i in 0..<count {
            let x = (random(i,100)-0.5)*1.84
            let y = (random(i,101)-0.44)*sqrt(max(0,1-x*x))
            let c = centre + side*(w*x) + up*(h*y)
            let dir = log ? side : simd_normalize(side*(0.21-x)+up*0.68)
            let len = min(h*0.39,w*0.32)*(0.37+random(i,102))
            let light = shade*(0.58+1.11*random(i,103))
            let col = light+(log ? rgb(0x9c410c) : rgb(0x504043))*max(0,x*0.6+y*0.5)
            lay(c-dir*len*0.72,c+dir*len,0.23*len,0.078*len,len*(random(i,104)-0.5)*0.49,col,
                i < 4 ? 1 : fade(0,6,density-Float(i)-1))
        }
        let high = centre+up*(h*0.46)+side*(w*(random(5,110)-0.52)*0.48)
        let snow = rgb(0xffefba), shadeBlue = rgb(0x6e89c4)
        next = 400
        for i in 0..<max(5,count/2) {
            let x = 1.61*(random(i,105)-0.5)
            let y = random(i,106)-0.47
            let mid = high + side*(w*x) + up*(h*(y*0.34-x*x*0.61))
            let len = w*min(0.48, 0.11+0.29*random(i,107))
            let c = shadeBlue+(snow-shadeBlue)*min(1,max(0,0.57 + y*0.89 + x*0.39))
            let delta = (side-up*(0.75*x))*len
            lay(mid-delta,mid+delta,h*0.14,h*0.074,-0.10*h,c,i < 5 ? 1 : fade(0,4,density*0.5-Float(i)-1))
        }
    }

    private func paintBranches(_ t: GT, _ parts: [GP]) {
        let foot = Point(t.su,t.sb), sc = t.sc
        for (i,p) in parts.enumerated() {
            let a = foot+Point(p.p.x,-p.p.y)*sc
            next = Int(p.p.x.bitPattern ^ p.p.y.bitPattern ^ p.p.z.bitPattern)
            if p.type == 7 {
                let rx = p.p.z*sc, ry = p.p.w*sc
                mass(a,rx,ry,Point(1,0),rgb(0x176154))
                let start = a-Point(rx,ry*0.51), end = a+Point(rx,-ry*0.22)
                cap(start,end,t,i)
                snowStroke = true
                lay(start,end,ry*0.45,ry*0.24,-0.37*ry,rgb(0xcbd8ee))
                snowStroke = false
            } else {
                let b = foot+Point(p.p.z,-p.p.w)*sc
                let r = p.q.x*sc
                if p.q.x > 0.045 { timber(a,b,r,p.q.y*sc,p.type == 9) }
                else { shaft(a,b,r,p.q.y*sc,rgb(p.type == 9 ? 0xe4dabf : 0x412c3c)) }
            }
        }
    }

    func draw(_ things: [GT], _ prims: [GP], _ branches: [Int32: [GP]],
              _ flakes: [SIMD4<Float>], _ u: GU, _ snow: BranchSnow, at t: Double,
              ground: @escaping (Float, Float) -> Float) {
        floorAt = ground
        defer { floorAt = nil }
        beginPaint(things,prims)
        cover = Float(snow.cover(t)); falls = snow.falls; now = t
        width = Float(u.w); height = Float(u.h); unit = height/800
        night = u.light.w
        light = Colour(u.light.x,u.light.y,u.light.z) + Colour(0.06,0.18,0.32)*night
        fog = rgb(0xa7c4d6)*(1-night-u.skyTop.w) + rgb(0xeb9478)*u.skyTop.w + rgb(0x183580)*night
        marks.removeAll(keepingCapacity:true)
        var previous: Int32 = -1, piece = 0
        for p in prims {
            let t = things[Int(p.thing)], sc = t.sc
            if t.alpha < 0.01 { continue }
            if p.thing != previous {
                previous = p.thing
                series = Int(t.id)
                piece = 0
                depth = t.z
                opacity = t.alpha
                haze = t.fz*0.80
            }
            // A different mark count in a growing silhouette should not
            // change the tips on every subsequent part of that animal.
            next = piece &* 8009
            piece += 1
            let foot = Point(t.su,t.sb)
            let a = foot + Point(p.p.x,-p.p.y)*sc, b = foot + Point(p.p.z,-p.p.w)*sc
            let rx = p.p.z*sc, ry = p.p.w*sc
            let w = t.crown*sc, h = t.height*sc
            let code = Int(p.type)
            let shape = (code >> 24) & 3
            if shape > 0 {
                let c = rgb(code)
                let lit = (code & 0x04000000) != 0
                if shape == 1 {
                    shaft(a,b,p.q.x*sc,p.q.y*sc,c,glow:lit)
                } else {
                    let dark = rgb(0x374484)*(1-night) + rgb(0x050e2a)*night
                    mass(a,rx,ry,Point(p.q.x,-p.q.y),shape == 3 ? dark : c,shape == 3 ? 0.30 : 1,glow:lit)
                }
                continue
            }
            // A shadow, moving elf or a culled twig must never reseed a tree.
            if code <= 6 || code == 13 { next = 0 }
            if (code == 1 || code == 3 || code == 6 || code == 13 || p.type == Self.branchedTree),
               cached(t,p,branches[p.thing] ?? []) { continue }
            switch code {
            case 1, 3: firCrown(t,code == 3)
            case 4:
                let r = t.trunk*sc
                timber(foot,foot-Point(0,h),r,r*0.47,false)
            case 5:
                for i in 0..<7 {
                    let pos = foot+Point((random(i,22)-0.5)*w,0)
                    let delta = Point(w*(random(i,24)-0.5),-h*(0.34+0.67*random(i,26)))
                    lay(pos,pos+delta,0.062*w,0.009*w,delta.x*0.26,rgb(i%2 == 0 ? 0xb68032 : 0x7d6334))
                }
            case 6, 13:
                boulder(foot-Point(0,h*0.46),w,h,code == 13)
            case Int(Self.branchedTree):
                paintBranches(t,branches[p.thing] ?? [])
            case 14:
                let top = foot-Point(0,h*0.65)
                shaft(foot,top,w*0.18,w*0.15,rgb(0xffe5a6))
                lay(top-Point(w,0),top+Point(w,0),h*0.24,h*0.23,-h*0.21,rgb(t.species == 3 ? 0xffad14 : 0xe8411d))
                for j in -1...1 {
                    let d = top+Point(Float(j)*w*0.41,-h*(j == 0 ? 0.32 : 0.23))
                    lay(d,d+Point(w*0.17,0),h*0.06,h*0.03,0,rgb(0xffe6ba))
                }
            case 16:
                let r = max(1.25*unit,rx)
                let hues = [0xfa421d,0xffb819,0x45c794,0x6fa5ff,0xffcf5a]
                let flare = max(0,p.q.y)
                let power = t.decoration*u.lamplight*(1+min(0,p.q.y))
                let gold = rgb(hues[Int(p.q.x)%hues.count])*(1+flare)
                let dir = Point(0.33,-0.94)
                let halo = r*(1+0.65*flare)
                lay(a-3.1*halo*dir,a+3.1*halo*dir,2.4*halo,1.91*halo,0.2*halo,gold,(0.22+flare)*power,glow:true)
                lay(a-1.6*r*dir,a+1.7*r*dir,1.1*r,0.95*r,0.43*r,gold,power,glow:true)
                lay(a-Point(r*0.52,0),a+Point(r*0.68,0),0.46*r,0.37*r,0,rgb(0xfff8b4),power,glow:true)
            case 19,20:
                let tint = code == 19 ? rgb(0xff9a27) : rgb(0xd1cfbf)
                mass(a,rx,ry,Point(1,0),tint,p.q.x*0.26,glow:code == 19)
            case 21:
                let size = p.p.y*sc, radius = p.p.x*sc
                for i in -3...3 {
                    let d = Float(i)/3
                    let start = foot+Point(radius*d*0.51,-size*1.57)
                    let end = foot+Point(d*(radius+size*0.56),0.084*size)
                    lay(start,end,0.126*radius,0.21*radius,d*0.17*size,rgb(i%2 == 0 ? 0x533343 : 0x875540))
                }
            default: break
            }
        }
        depth = 0; opacity = 1; series = 946; next = 0
        for flake in flakes {
            let a = Point(flake.x,flake.y), r = flake.z*0.29
            lay(a,a+Point(0.63*r,1.92*r),r*0.56,r*0.68,0.29*r,rgb(0xfff5d9),flake.w*0.77,glow:true)
        }
    }
}
