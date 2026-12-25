import Foundation
import simd

// The Pyre Divers guest mod. Distances are metres from the fire. Positive x
// points outwards on both sides. The renderer mirrors the left sitter.
let portrait = CommandLine.arguments.contains("--fireside-portrait")
let fireside = CommandLine.arguments.contains("--fireside") || portrait

func hostsAtFire(_ id: Int, time: Double, index: Int32, into marks: inout [GP]) {
    let beat = (time + hash(id, 42) * 12).truncatingRemainder(dividingBy: 12)
    for side in [-1.0, 1.0] {
        let sam = side < 0
        let local = sam ? beat : (beat + 6.5).truncatingRemainder(dividingBy: 12)
        let length = sam ? 5.1 : 6.0
        let voice = smooth(0, 0.32, local) * (1 - smooth(length-0.35, length, local))
        let accent = pow(max(0, sin(2.4*local - 0.5)), 4) * voice
        let listen = (1-voice) * pow(max(0, sin(1.65*local + 0.4)), 8)
        let jaw = voice * max(0, 0.23 + 0.53*sin(time*16.4) + 0.32*sin(time*24.8))
        let lean = 0.036 * sin(time * 1.15 + side) - 0.042 * voice
        var d = Drawing(index: index, side: side)
        let ink: Int32 = 0x181b2d, skin: Int32 = sam ? 0xffbb89 : 0xe99e6b
        let jacket: Int32 = sam ? 0xac3b26 : 0x136056
        let fold: Int32 = sam ? 0x6e292a : 0x143e48
        let trim: Int32 = sam ? 0xfda443 : 0x69c5ad
        let hip = V2(1.00,0.34), neck = V2(0.96+lean,0.83)
        let head = neck + V2(-0.039-0.024*listen, 0.235-0.05*listen+0.014*accent)
        func p(_ x: Double, _ y: Double) -> V2 { head + V2(x,y) }
        d.shadow(V2(0.91,0.012),0.71,0.109)
        d.line(V2(0.92,0.125),V2(1.32,0.125),0.151,0.141,0x572c22)
        for (r,c) in [(0.137,Int32(0xba7344)),(0.099,0x7b4232),(0.083,0xe3a45f),(0.031,0x613325)] {
            d.oval(V2(1.326,0.125),r*0.8,r,c)
        }
        for shift in [0.0,0.133] {
            let knee = V2(0.62+shift,0.38-shift*0.3), foot = V2(0.54+shift,0.089)
            d.line(hip,knee,0.123,0.086,shift == 0 ? ink : 0x384861)
            d.line(knee,foot,0.094,0.055,shift == 0 ? ink : 0x2e3953)
            d.oval(foot-V2(0.043,0.035),0.149,0.053,ink)
            d.oval(foot-V2(0.044,0),0.139,0.063,0x76432e,-0.16)
            d.oval(foot+V2(0,0.071),0.071,0.021,0xf1bf76)
        }
        d.line(hip,neck,0.199,0.147,fold)
        d.line(hip-V2(0.048,0),neck-V2(0.03,0),0.163,0.132,jacket)
        d.line(hip-V2(0.172,-0.018),neck-V2(0.122,0.01),0.014,0.012,trim)
        for y in [0.04,0.12,0.2] {
            d.line(hip+V2(-0.14,y),hip+V2(0.102,y+0.027),0.013,0.011,fold)
        }
        d.oval(neck-V2(0,0.036),0.206,0.082,trim,0.13)
        d.oval(neck,0.168,0.059,0xffcc84,0.12)
        // Side-lit cheek, ear and jaw. The mouth follows the active speaker.
        d.oval(head,0.212,0.239,skin,0.09)
        d.oval(p(0.18,-0.013),0.061,0.086,0xca6a4b)
        d.oval(p(-0.104,-0.049),0.098,0.072,0xffca8a)
        d.oval(p(-0.20,-0.032),0.048,0.04,0xf8a568)
        d.oval(p(-0.116,-0.067),0.056,0.028,0xe98459)
        if sam {
            // Sage ball cap with a stitched, turned-down bill.
            d.oval(p(0.018,0.154),0.226,0.138,0x455849,0.06)
            d.oval(p(-0.048,0.166),0.134,0.107,0x81906d)
            d.line(p(-0.064,0.268),p(0.017,0.104),0.009,0.01,0xbabd88)
            d.line(p(-0.339,0.085),p(0.121,0.123),0.017,0.038,0x253937)
            d.line(p(-0.337,0.103),p(0.058,0.14),0.011,0.027,0xa4ae83)
            d.oval(p(-0.085,0.199),0.048,0.031,0xf2e3ac)
            d.line(p(-0.164,0.055),p(-0.052,0.07+0.022*accent),0.014,0.016,0x633c2b)
            d.oval(p(-0.122,0.016),0.028,0.025-0.021*pow(max(0,cos(time*1.38)),240),ink)
            d.oval(p(-0.14,0.023),0.006,0.007,0xffeed6)
            d.line(p(0.129,-0.057),p(0.018,-0.188),0.048,0.043,0xbf7855)
        } else {
            // A swept quiff, beard and fire reflected in dark glasses.
            d.oval(p(0.07,0.156),0.17,0.145,0x482c27)
            for i in 0..<6 {
                let x = Double(i)*0.052
                d.line(p(-0.203+x,0.202+0.032*sin(x*15)),p(-0.037+x,0.297-x*0.41),0.048,0.033, i%2 == 0 ? 0x352422 : 0x704334)
            }
            d.line(p(0.134,0.073),p(0.07,-0.157),0.062,0.094,0x582f23)
            d.oval(p(-0.055,-0.15-0.019*jaw),0.167,0.127,0x693729,0.09)
            d.line(p(-0.188,-0.103),p(0.012,-0.123),0.023,0.031,0x3c2520)
            d.line(p(-0.225,0.069),p(0.191,0.049),0.024,0.021,ink)
            d.oval(p(-0.116,0.011),0.105,0.082,0x101926)
            d.line(p(-0.183,0.035),p(-0.108,0.057),0.01,0.007,0x66a0ac)
            d.oval(p(-0.142,-0.027),0.028,0.009,0xffaa38,0.35)
        }
        d.oval(p(-0.124,-0.14-0.01*jaw),0.074,0.009+0.036*jaw,0x571f22,0.14)
        d.line(p(-0.181,-0.133),p(-0.078,-0.123),0.004+0.006*jaw,0.005+0.007*jaw,0xffeaca)
        let elbow = V2(1.065+lean,0.51), palm = V2(0.737-0.094*accent,0.485+0.21*accent+0.066*voice)
        d.line(neck+V2(0.068,-0.124),elbow,0.105,0.084,fold)
        d.line(elbow,palm,0.096,0.059,jacket)
        d.oval(palm+V2(0.051,-0.013),0.04,0.071,trim,-accent*0.48)
        d.oval(palm,0.074,0.048,skin,-0.64*accent)
        d.line(palm,palm+V2(-0.053,0.052+0.033*accent),0.023,0.017,skin)
        // Black podcast mic on a short articulated boom.
        d.line(V2(0.465,0.108),V2(0.413,0.594),0.018,0.015,ink)
        d.line(V2(0.413,0.594),V2(0.524,0.824),0.014,0.017,ink)
        d.oval(V2(0.413,0.594),0.032,0.031,0x55637b)
        d.line(V2(0.505,0.82),V2(0.625,0.909),0.049,0.061,ink)
        d.line(V2(0.582,0.88),V2(0.622,0.91),0.055,0.053,0x39435e)
        d.oval(V2(0.507,0.835),0.011,0.011,0xff5931)
        marks.append(contentsOf: d.marks)
    }
}
