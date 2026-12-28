let stairShaderSource = shaderPrelude + #"""

// Infinite Stairs. Every surface has depth, including the underside of each
// step. Instance zero covers the sky in the same projection as the masonry.
struct StairView { float4 across, up, forward, light, eye, origin, skyEye, skyAxes, circuit, lift; };
struct StepFace { float4 a,b,c,d; };
struct StairPoint {
    float4 pos [[position]];
    float3 delta;
    float2 uv;
    float4 material [[flat]];
    float3 normal;
    float3 treadAxis;
};
// w channels hold steps since lock, remaining rotation and feed progress.
struct Turnout { float4 pivot, pin, mount; };
constant float deckRun = 2.7; // electrical length of the turntable in treads
// A held request shifts through the eight approach chips, one stage
// per footstep. Reconstruct the latched bits directly when the clock seeks.
uint requestBits(float feed) {
    uint clocks=uint(clamp(floor(feed+8.),0.,8.));
    return (1u<<clocks)-1u;
}
vertex StairPoint stairVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                              device const StepFace* faces [[buffer(0)]],
                              device const Turnout* switches [[buffer(2)]],
                              constant StairView& view [[buffer(1)]]) {
    const float2 tex[6] = {float2(0,0),float2(1,0),float2(1,1),float2(0,0),float2(1,1),float2(0,1)};
    StairPoint o;
    o.treadAxis = 0;
    o.uv = tex[vid];
    if (iid == 0) {
        float2 xy = 2*o.uv-1;
        o.pos = float4(xy,1,1);
        o.delta = view.forward.xyz + view.across.xyz*(xy.x/view.across.w) + view.up.xyz*(xy.y/view.up.w);
        o.material = -1;
        o.normal = 0;
        return o;
    }
    StepFace face = faces[iid-1];
    float3 p = mix(mix(face.a.xyz,face.b.xyz,o.uv.x),mix(face.d.xyz,face.c.xyz,o.uv.x),o.uv.y);
    if (face.a.w == 6) o.uv = p.xz - face.a.xz;
    if ((face.a.w >= 7 && face.a.w<=9) || face.a.w==50.) {
        o.uv = float2(face.c.w+o.uv.x/96.,face.d.w+p.y-face.a.y);
    }
    float3 normal = normalize(cross(face.d.xyz-face.a.xyz,face.b.xyz-face.a.xyz));
    float kind = face.a.w;
    if (kind == 13) {
        float3 radial = p - .5*(face.a.xyz+face.b.xyz);
        normal = normalize(-normal+float3(radial.x,0,radial.z)/.139);
    }
    // One continuous electrical coordinate across the cut faces. Keep
    // the normal of each actual facet for the quartz reflections.
    bool cast = face.b.w < 0.;
    uint row = 0;
    if (cast) {
        const uint count = 8; // StairMesh.sections
        const float run[5] = {0.,.16,.345,.725,1.};
        uint strip = uint(-face.b.w)-1;
        row = strip/count;
        uint column = strip%count;
        uint end = column+uint(o.uv.x);
        uint band = row+uint(o.uv.y);
        float3 chord = face.c.xyz-face.a.xyz;
        normal = normalize(vid<3 ? cross(chord,face.b.xyz-face.a.xyz)
                                 : cross(face.d.xyz-face.a.xyz,chord));
        // Interpolate only the electrical path's tangent. Both sides of
        // each joint see the same strand through the changing faces.
        bool rear = o.uv.y>0.;
        float3 l = rear ? face.d.xyz : face.a.xyz;
        float3 h = rear ? face.c.xyz : face.b.xyz;
        if (end>0 && end==column) {
            StepFace prev = faces[iid-2];
            l = rear ? prev.d.xyz : prev.a.xyz;
        }
        if (end<count && end>column) {
            StepFace next = faces[iid];
            h = rear ? next.c.xyz : next.b.xyz;
        }
        o.treadAxis = normalize(h-l);
        o.uv = float2(float(end)/float(count),run[band]);
    }
    if (kind>=20. && kind<=22.) {
        // Six bands of 32 quads, expanding from the crown and folding
        // under the step. Reuse the neighbours at each shared vertex.
        const uint n = 32;
        uint slot = uint(face.c.w);
        uint row = slot/n+uint(o.uv.y), j = (slot+uint(o.uv.x))%n;
        uint start = iid-1-slot;
        float3 radialUp = normalize(faces[start].a.xyz-faces[start+5*n].d.xyz);
        float3 smoothN = row==0 ? radialUp : -radialUp;
        if (row>0 && row<6) {
            uint base = start+row*n;
            float3 tangent = faces[base+j].b.xyz-faces[base+(j+n-1)%n].a.xyz;
            float3 slope = faces[base+j].d.xyz-faces[base+j-n].a.xyz;
            smoothN = normalize(cross(slope,tangent));
        }
        normal = smoothN;
        if (kind==20.) {
            float3 facet = normalize(cross(face.c.xyz-face.a.xyz,face.b.xyz-face.d.xyz));
            normal = normalize(mix(facet,smoothN,.27));
        }
        const float radius[7] = {0.,.55,.89,1.,.89,.55,0.};
        float a = 6.2831853*float(j)/float(n);
        o.uv = radius[row]*float2(cos(a),-sin(a));
        o.treadAxis.x = float(row);
    }
    if (kind==57. || kind==59.) p.y+=view.lift.x;
    if (kind==58.) p.y+=view.lift.x+1.20*view.lift.y;
    if (kind==54. && face.b.w==2.) {
        float phase = view.forward.w*.33+face.d.w;
        p.y+=.48*sin(phase);
        p.x+=.29*cos(phase);
    }
    if (kind==54. || kind==58.) {
        float3 other = normalize(cross(face.c.xyz-face.a.xyz,face.b.xyz-face.d.xyz));
        normal=other;
    }
    float activity = view.skyAxes.w != 0. ? 10000. : 0.;
    if (face.c.w < 0.) {
        Turnout joint = switches[uint(-face.c.w)];
        float a = joint.pin.w;
        float cs=cos(a), sn=sin(a);
        float2x2 turn(float2(cs,-sn),float2(sn,cs));
        float2 centre = joint.pivot.xz;
        // Clock each fixed contact from its own joint, even when the
        // camera has already passed into the next switch neighbourhood.
        bool fixedTap = kind == 43. && face.d.w >= 40.;
        if (fixedTap || kind==44. || kind==45.) {
            if (kind==44.) o.uv.y=mix(face.b.w,face.d.w,o.uv.y);
            activity=joint.mount.w;
        } else if (kind == 11 || kind == 12 || kind == 15) {
            float3 arm = joint.pin.xyz-joint.mount.xyz;
            float3 z = normalize(arm);
            float3 x = normalize(cross(float3(0,1,0),z));
            float3 y = cross(z,x);
            if (abs(normal.z)<.01) normal = normalize(float3(p.xy,0.));
            normal = x*normal.x+y*normal.y+z*normal.z;
            // The cylinder and gland stay at the fixed trunnion. Every
            // vertex on the rigid chrome rod travels with the moving eye.
            float travel = kind==12 ? p.z+length(arm) : p.z;
            p = joint.mount.xyz + x*p.x + y*p.y + z*travel;
        } else {
            // All linked parts, including the last riser, supports and
            // side walls, share one rigid transform about the deck.
            p.xz = centre + turn*(p.xz-centre);
            normal.xz = turn*normal.xz;
            o.treadAxis.xz = turn*o.treadAxis.xz;
            // Power can cross the pivot only when the two sections align.
            float tread = kind==43. ? face.b.w : face.d.w;
            activity = joint.pivot.w*3.75 - deckRun - (kind==10. ? 0. : tread);
        }
    }
    o.normal = normal;
    float course = face.d.w;
    if (view.skyAxes.w<0. && (kind==0. || kind==1.)) {
        float y = kind==0. ? face.d.y : face.d.y+.011;
        course = round((y-view.eye.y+view.skyEye.y+1.53)/.148);
    }
    if (cast) {
        // Count risers from the middle tower pass. Compensate for the
        // first band's angled shoulder before snapping to the same step.
        float top = face.d.y+(row==0 ? .045 : 0.);
        course = round((top-view.eye.y+view.skyEye.y+1.53)/.148);
    }
    o.material = float4(kind,face.b.w,activity,course);
    p -= view.eye.xyz;
    float z = dot(view.forward.xyz,p);
    o.pos = float4(dot(view.across.xyz,p)*view.across.w,dot(view.up.xyz,p)*view.up.w,z-.07,z);
    o.delta = p;

    return o;
}

// Coordinates in metres, relative to the middle pass on the open tower.
// The clockwork, skylight and cloud volume share this frame across every landing.
namespace firmament {
// A broad patch of high sky, fixed in the machine frame. No local emitter.
constant float3 skylight = float3(.48,.80,.36);
constant float3 extent = float3(144,72,144);
constant float shell = 58.;
float value3(float3 p) {
    int k = int(floor(p.z));
    return mix(noise(p.x,p.y,k+551),noise(p.x,p.y,k+552),sm(0.,1.,fract(p.z)));
}
float billow(float3 q) {
    int3 cell = int3(floor(q));
    float3 f = fract(q);
    float closest = 2.;
    for (int i=0;i<27;++i) {
        int3 a = int3(i%3,(i/3)%3,i/9)-1;
        int3 g = cell+a;
        int k = g.z*17+781;
        float3 off = float3(H(g.x,g.y,k),H(g.x,g.y,k+1),H(g.x,g.y,k+2));
        float3 d = float3(a)+.16+.68*off-f;
        closest = min(closest,dot(d,d));
    }
    return 1.-sqrt(closest);
}
float shellDistance(float3 o, float3 d) {
    float h = dot(o.xz,d.xz), a = max(1.e-5,dot(d.xz,d.xz));
    return (sqrt(max(0.,h*h+a*(shell*shell-dot(o.xz,o.xz))))-h)/a;
}
}
kernel void formClouds(texture3d<half,access::write> out [[texture(0)]], uint3 gid [[thread_position_in_grid]]) {
    using namespace firmament;
    float3 p = (float3(gid)+.5)*.5625 - extent*.5;
    float gate = sm(20.,31.,length(p.xz));
    float mass = noise(p.x*.047+.7,p.z*.047,844);
    float banks = noise(p.x*.019,p.z*.019,853);
    float bottom = -29.+mass*19.+banks*10.-p.y;
    float top = p.y-42.+(1.-banks)*19.+noise(p.x*.052,p.z*.052,827)*14.;
    float shape = max(bottom,top) + 7.*(value3(p*.088)-.5);
    float density = 0;
    if (shape > -12. && gate > 0.) {
        float detail = value3(p*.76);
        float3 q = p+.83*(value3(.49*p)-.5)+.45*(detail-.5);
        float rolls = billow(q*.109);
        float curls = billow(q*.288);
        float lumps = 17.5*(rolls-.51)+7.5*(curls-.49)+2.9*(detail-.5);
        density = sm(-2.4,2.4,shape+lumps)*gate;
        density *= .65+.35*detail;
    }
    out.write(half4(density),gid);
}

kernel void lightClouds(texture3d<half,access::write> out [[texture(0)]],
                        texture3d<half,access::sample> density [[texture(1)]],
                        uint3 gid [[thread_position_in_grid]]) {
    using namespace firmament;
    constexpr sampler s(coord::normalized,address::clamp_to_zero,filter::linear);
    float3 p = (float3(gid)+.5)*.5625-extent*.5;
    float3 uv = p/extent+.5;
    float mass = float(density.read(gid).x);
    float direct = 1., ambient = 1.;
    if (mass>.001) {
        float3 L = skylight/extent;
        float3 sky = float3(.002,.013889,-.001);
        float d = .33, a = .0, b = .0;
        for (int i=0;i<10;i++) {
            a += float(density.sample(s,uv+L*d).x)*d*.55;
            b += float(density.sample(s,uv+sky*d).x)*d*.55;
            d *= 1.55;
        }
        direct = exp(-a*.43);
        ambient = exp(-b*.24);
    }
    float grain = .62*value3(p*.31)+.38*value3(p*.79);
    out.write(half4(mass,direct,ambient,grain),gid);
}

kernel void drawClouds(texture2d<half,access::write> out [[texture(0)]],
                      texture3d<half,access::sample> volume [[texture(1)]],
                      constant StairView& v [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    using namespace firmament;
    constexpr sampler s(coord::normalized,address::clamp_to_zero,filter::linear);
    float2 uv = (float2(gid)+.5)/float2(out.get_width(),out.get_height());
    float2 xy = (2.*uv-1.)*float2(1.,-1.);
    float3 ray = v.forward.xyz + v.across.xyz*(xy.x/v.across.w)+v.up.xyz*(xy.y/v.up.w);
    float3 r = normalize(ray)*v.skyAxes.xyz;
    float3 o = v.skyEye.xyz;
    float t = v.forward.w;
    float range = min(110.,shellDistance(o,r));
    float step = (range-2.)/62.;
    float d = 2.+step*(.387+.225*fract(52.982*fract(dot(float2(gid),float2(.06711056,.00583715)))));
    float3 colour = 0.;
    float transmission = 1.;
    float3 air = float3(.37,.565,.818);
    // Small bounded advection keeps the banks in place over a long walk.
    float3 drift = float3(1.75*sin(t*.026),.27*cos(t*.069),1.14*cos(t*.036));
    for (int i=0;i<62;i++,d+=step) {
        float3 p = o+r*d;
        if (abs(p.y)>35.8 && p.y*r.y>0.) break;
        float3 q = p+drift;
        q.y += .38*sin(q.x*.38+t*.081)*sin(q.z*.21-t*.064);
        float4 c = float4(volume.sample(s,.5+q/extent));
        if (c.x < .006) continue;
        constexpr sampler wrap(coord::normalized,address::repeat,filter::linear);
        float fine = float(volume.sample(wrap,q*(.034)+.5).w)-.5;
        float fog = saturate(c.x + fine*.69 - .09);
        float alpha = 1.-exp(-fog*step*.62);
        float3 light = float3(.052,.089,.167)+air*(.11+.69*c.z);
        float scatter = sqrt(c.y);
        light += scatter*float3(.33,.292,.235)+c.y*float3(.48,.436,.352);
        light *= .748+.29*c.w+.19*fine;
        colour += light*alpha*transmission;
        transmission *= 1.-alpha;
        if (transmission < .012) break;
    }
    out.write(half4(half3(colour),half(transmission)),gid);
}


namespace stair {
float3 air(float3 ray, float night, float dusk) {
    float3 high = mix(float3(.028,.29,.58),float3(.19,.13,.42),dusk);
    float3 low = mix(float3(1,.84,.69),float3(1,.55,.28),dusk);
    float3 mid = mix(float3(.39,.72,.79),float3(.63,.36,.59),dusk);
    float3 c = mix(mix(low,mid,sm(-.12,.36,ray.y)),high,sm(.15,.83,ray.y));
    c = mix(c,float3(.22,.6,.66),.38*sm(-.15,-.6,ray.y));
    return mix(c,mix(float3(.24,.27,.48),float3(.017,.034,.129),sm(-.23,.68,ray.y)),night);
}

float3 heavens(float3 r, constant StairView& view, float3 base) {
    float night = view.light.x, dusk = view.light.y;
    float2 q = float2(r.x*3.5+r.z*2.3, r.y*11 + r.z*1.18);
    float n = noise(q.x,q.y,88) + .52*noise(q.x*3,q.y*2,89) + .2*noise(q.x*8,q.y*5,91);
    float form = sm(.75,1.24,n)*sm(.64,.04,r.y);
    float3 cloud = mix(float3(1,.95,.84),float3(.36,.4,.63),night);
    float3 c = mix(base,cloud,form*.84);
    float3 sun = normalize(float3(.45,.51-dusk*.27,.86));
    float a = length(r-sun);
    float3 halo = mix(float3(1,.68,.29),float3(.52,.7,.88),night);
    c += .33 * halo * exp(-6*a);
    c = mix(c,float3(1,.966,.78),sm(.067,.064,a));
    if (night > 0) {
        float2 p = (r.xz / (1.28+r.y)) * 280;
        float h = H(int(floor(p.x)),int(floor(p.y)),1703);
        c += sm(.991,1,h)*sm(.34,.03,length(fract(p)-.5))*sm(0,.4,r.y);
    }
    return c;
}
// A single light source in each world. Directions are world-space so the
// sky stays put when the walker goes over an edge or around the tower.
float sqr(float x) { return x*x; }

float stars(float3 r, float scale, int salt) {
    // A 3D grid avoids a longitude seam when the inverted camera looks down.
    float3 q = r*scale;
    int3 i = int3(floor(q));
    float h = H(i.x+i.z*83,i.y,salt);
    float d = length(fract(q)-.5);
    return sm(.82,1.,h)*sm(.215,.015,d);
}

float3 galaxy(float3 r, float t) {
    float3 c = mix(float3(.009,.015,.039),float3(.047,.077,.132),.5+.5*r.y);
    float band = dot(r,float3(.24,.89,-.28));
    float n = noise(r.x*5+r.z*2,r.y*7,771) + .45*noise(r.z*15-r.y*8,r.x*19,772);
    c += (.16+.7*n)*exp(-abs(band)*6.)*float3(.086,.073,.118);
    float lights = stars(r,57,781)*1.75 + stars(r,121,782)*1.6 + stars(r,210,783)*.96;
    c += float3(.85,.91,1)*lights;
    float3 pole = normalize(float3(0,.414,1));
    float a = dot(r,pole);
    if (a < .5) return c;
    float2 p = float2(r.x,dot(r,float3(0,pole.z,-pole.y)))/.111;
    float2 v = float2(.989*p.x+.148*p.y,.989*p.y-.148*p.x);
    float d = length(v);
    float3 heat = float3(1.,.45,.147);
    c += heat * .16*exp(-.63*d);
    if (d > 8.) return c;
    // The far rim bends up around the silhouette. Small differences in
    // orbital speed shear the luminous gas into fine, unequal filaments.
    float phi = atan2(v.y,v.x);
    float bend = max(0.,1.-sqr(v.x*.77));
    float orbit = length(float2(v.x,v.y*5.3));
    float filaments = noise(v.x*1.7+t*.11,orbit*4.1,785);
    float wisps = noise(orbit*14,v.x*2.4+t*.18,786);
    float core = .18+.52*filaments+.3*wisps;
    float disk = exp(-abs(v.y+.09)*5.6)*sm(6.5,1.4,abs(v.x));
    float stream = sm(.94,1.39,orbit)*sm(6.8,1.55,orbit)*core;
    float strength = .95-.37*sm(-2.,2.,v.x);
    float glow = strength*(disk*.44 + stream*1.64);
    float arc = abs(d - 1.055 - .135*bend*sm(-.1,.6,v.y));
    glow += strength * exp(-7*arc)*(.24+.39*noise(d*30,phi*2-t*.18,788));
    float ring = abs(d-1.);
    glow += .45*exp(-14*ring) + 1.28*exp(-120*ring);
    c += heat*glow+float3(1,.95,.78)*pow(saturate(glow*.83),3.);
    c = mix(float3(.003,.004,.01),c,sm(.972,1.,d));
    float line = abs(v.y+.13-.058*v.x*v.x);
    c += strength*sm(3.7,.8,abs(v.x))*exp(-24.*line)*float3(1,.76,.42);
    return c;
}

float3 water(float3 r, float t) {
    float3 sun = normalize(float3(-.27,.62,.91));
    float reach = saturate(dot(r,sun));
    float layer = sm(-.55,.84,r.y);
    float3 c = mix(float3(.009,.057,.105),float3(.015,.47,.56),layer);
    float2 q = r.xz/(.82+.36*r.y);
    float s = (q.x+.24*q.y)*19 + .35*sin(q.y*6+t*.16);
    float shaft = noise(s+t*.09,q.y*2,716)+.39*noise(s*3.7,q.y*3-t*.12,717);
    c += float3(.22,.54,.52)*pow(reach,5.)*(.14+.62*shaft)*layer;
    c += float3(.54,.51,.43)*pow(reach,40.)*(.6+.31*shaft);
    if (r.y>.16) {
        float2 uv = r.xz/(r.y+.045);
        float a = noise(uv.x*5+t*.12,uv.y*6.,724);
        float b = noise(uv.x*10+2*a-t*.14,uv.y*12+a,725);
        float ripples = noise(uv.x*22+4*b,uv.y*29+3*a+t*.28,726);
        float light = (a+.64*b+.3*ripples);
        c += sm(.17,.67,r.y)*(.18+.64*pow(reach,8.))*(light-1.)*float3(.58,.71,.66);
        c += sm(.28,.75,r.y)*sm(1.14,1.6,light)*float3(.32,.35,.31);
    }
    return c;
}

// The wiring, rotary modules and step contacts sample the same clocked
// register. Each higher stage receives the preceding stage on a rising edge.
float bitAt(float4 bus, int stage) {
    uint word = uint(bus.x) | (uint(bus.y)<<16);
    return float((word >> (uint(stage)&31u)) & 1u);
}

float3 logicGear(float2 polar, float3 back, float t, float px, float3 light,
                 texture2d<float> atlas, constant StairView& view) {
    constexpr sampler s(coord::normalized,address::repeat,filter::nearest);
    float2 uv = fract(polar)*float(atlas.get_width());
    float4 g = atlas.sample(s,fract(polar),level(0.));
    float R = max(1.,g.z);
    float2 xy = (uv-g.xy)/R;
    float r = length(xy);
    if (r>1.04 || g.z<=0.) return back;
    float aa = clamp(px/R,.003,.28);
    float teeth = max(9.,round(R*.46));
    float rot = (abs(g.w)-1.+sign(g.w)*t*2.22)/teeth;
    float2 p = float2(xy.x*cos(rot)-xy.y*sin(rot),xy.x*sin(rot)+xy.y*cos(rot));
    float angle = atan2(p.y,p.x);
    float edge = 1.-min(.183,3.1/teeth)*sm(.51,-.57,cos(angle*teeth));
    float incidence = dot(xy,light.xy)/max(.01,r);
    float3 copper = float3(.927,.544,.284)*(.58+.41*incidence);
    float3 steel = float3(.56,.79,.875)*(.61+.31*incidence);
    int index = int(floor(g.x+g.y*37.));
    float3 rim = (index&1)==0 ? copper : steel;
    float3 c = mix(float3(.015,.052,.088),rim,sm(.77-aa,.81+aa,r));
    c += rim*(.71*sm(.037+aa,.0,abs(edge-r-.02))+.63*sm(.023+aa,.0,abs(r-.75)));
    c *= 1.-.64*sm(.036+aa,.01,abs(r-.864));
    float2 q = abs(p);
    if (q.y>q.x) q=q.yx;
    float4 bus = view.circuit;
    if (r<.812 && R>16.) {
        // The square die fans out to a ring of gold contacts. Keep the
        // traces in board coordinates while the entire board turns.
        float track = (q.y-.22*saturate((q.x-.394)/.23))*13.;
        float d = abs(fract(track+.5)-.5)/13.;
        int lane = int(floor(track+.5));
        float gate = bitAt(bus,index+lane+(p.x<0. ? 5 : 0)+(p.y<0. ? 11 : 0));
        float trace = sm(.009+aa,.003,d)*sm(.338,.39,q.x)*sm(.743,.692,r);
        float pad = length(float2(d,r-.674));
        c += copper*.76*trace+steel*sm(.032+aa,.01,pad);
        c += float3(.21,.43,.51)*gate*(trace*.18+sm(.053,.011,pad));
        float pin = sm(.025+aa,.003,abs(fract(q.y*14.+.5)-.5)/14.);
        c = mix(c,copper*(.48+.91*pin),sm(.408+aa,.396-aa,q.x));
        float3 body = float3(.036,.046,.088)+steel*.06;
        body += steel*.78*sm(.014+aa,.0,abs(q.x-.301));
        float2 die = fract(13.*p);
        float2 chip = abs(die-.5);
        float line = max(chip.x,chip.y);
        int tap = index+int(floor(13.*p.x))+int(floor(13.*p.y))*8;
        float state = bitAt(bus,tap);
        float3 diode = float3(.034,.122,.156)*state+float3(.075,.144,.216);
        float3 core = mix(body,diode,sm(.49,.265,line)*sm(.084,.005,aa));
        core += float3(.26,.365,.413)*sm(.064,.011,abs(p.y+p.x*.63-.073));
        body = mix(body,core,sm(.261+aa,.243-aa,q.x));
        c = mix(c,body,sm(.353+aa,.341-aa,q.x));
    }
    return mix(back,c,sm(-aa,aa,edge-r));
}

// The atlas wraps around a cylinder, with a second train of smaller
// wheels behind the cutouts. Each parent and its pinion turn in opposition.
float3 wheel(float2 p, float3 back, float t, float pixel, float3 key,
             texture2d<float> atlas, float brass) {
    constexpr sampler nearest(coord::normalized,address::repeat,filter::nearest);
    float2 q = fract(p)*float(atlas.get_width());
    float4 g = atlas.sample(nearest,fract(p),level(0.));
    float R = max(g.z,1.);
    float2 point = (q-g.xy)/R;
    float r = length(point);
    float phase = abs(g.w)-1.;
    float choice = fract(g.z*.7343+phase*7.49);
    float a = atan2(point.y,point.x);
    float teeth = max(9.,floor(.46*R+.5));
    float angle = a+(phase+sign(g.w)*t*2.22)/teeth;
    float width = min(.21,3.25/teeth);
    float cut = cos(angle*teeth);
    float outer = 1.-width+width*sm(-.56,.46,cut);
    float rim = outer-r;
    float aa = clamp(pixel/R,.003,.24);
    float spokeCount = 4.+floor(choice*5.);
    float spoke = abs(sin(.5*angle*spokeCount))*r;
    float rib = (.087+.086*choice)+.06*(1.-r);
    float arm = (rib-spoke)*2./spokeCount;
    float web = min(outer-.18,.72+.076*choice);
    float inner = max(r-web,.233-r);
    if (choice < .58) inner = max(inner,arm);
    else {
        float toothAngle = (fract(angle*spokeCount/6.283185+.5)-.5)*6.283185/spokeCount;
        float hole = length(r*float2(cos(toothAngle),sin(toothAngle))-float2(.462,0));
        inner = max(inner,hole-min(.174,1.13/spokeCount));
    }
    float bolt = .128-r;
    float sdf = min(rim,max(inner,bolt));
    float cover = sm(-aa,aa,sdf);
    float shadow = sm(-.112,.0,sdf);
    float metal = sm(.1,.84,fract(choice*5.7+.11)+brass*.22);
    float3 base = mix(float3(.43,.57,.71),float3(.933,.607,.29),metal);
    float2 radial = point/max(.01,r);
    float incidence = dot(radial,key.xy);
    float glossy = pow(saturate(.5+.5*cos(2.0*a-1.43+.5*key.z)),6.);
    float gleam = .26+.35*glossy+.18*cos(3.*a+.35*r)+.13*choice;
    float3 face = base*gleam;
    float score = min(abs(r-(web+.05)),abs(r-.204));
    face *= 1.-.46*sm(.016+aa,.004,score);
    face += base*(.22+.58*glossy)*sm(.026+aa,.004,abs(r-(web+.074)));
    // Groove, polished chamfer and the concentric steel arbor.
    float bevel = sm(.042+aa,0.,abs(sdf));
    float normal = rim < inner ? incidence : -incidence;
    face += mix(base,float3(1,.875,.65),.58)*bevel*max(0.,normal+.26);
    face *= 1.-.43*bevel*saturate(-normal);
    face = mix(face,base*(.12+.34*glossy),sm(.157,.12,r));
    face += sm(.129+aa,.105,r)*float3(.41,.365,.296)*sm(-.65,.7,incidence);
    face += sm(.038+aa,.006,abs(r-.145))*float3(.53,.41,.25);
    face += float3(1.,.76,.33)*.47*sm(.025+aa,.002,abs(r-.836))*sm(.05,.91,incidence);
    return mix(back*(1.-shadow*.83),face,cover);
}

float3 machinery(float3 r, constant StairView& v, float4 cloud, texture2d<float> atlas, float footprint=1.) {
    using namespace firmament;
    float3 o = v.skyEye.xyz;
    r *= v.skyAxes.xyz;
    float t = v.forward.w*(v.skyAxes.w<0. ? .052 : 1.);
    float3 c = cloud.rgb;
    // Opaque banks have already terminated the ray in drawClouds.
    // Ease the clockwork in over a narrow band of transmission.
    if (cloud.w > .012) {
        float dist = shellDistance(o,r);
        float3 p = o+r*dist;
        float horizon = sm(-.56,.38,r.y);
        float3 sky = mix(float3(.71,.459,.311),float3(.117,.248,.4),horizon);
        float2 coord = float2(atan2(p.x,p.z),p.y/shell)*.63661977+.5;
        float2 axisLight = float2(dot(normalize(float2(p.z,-p.x)),skylight.xz),skylight.y-p.y/55.);
        float3 key = normalize(float3(axisLight,.34));
        float px = footprint*max(.31,512./v.light.w*dist/shell);
        float2 rear = coord*2.+float2(.391,.712)+o.xy*.0013;
        float3 gears = wheel(rear,float3(.024,.043,.066),t,px*2.,key,atlas,0.)*.67;
        gears = v.skyAxes.w < 0. ? logicGear(coord,gears,t,px,key,atlas,v)
                                  : wheel(coord,gears,t,px,key,atlas,1.);
        float fade = (v.skyAxes.w<0. ? .41 : .125)+.56*sm(20.,76.,abs(p.y));
        c += mix(gears,sky,fade)*cloud.w*sm(.012,.028,cloud.w);
    }
    float3 spill = max(float3(0.),c-.70);
    c = min(c,.70)+.30*(1.-exp(-spill/.30));
    return c;
}

float3 beyond(float3 r, float mode, float t) {
    return mode == 1 ? galaxy(r,t) : water(r,t);
}

// Small pits on a boulder. A depression with a raised, broken lip is
// filtered out once the bowl projects to less than a few pixels.
float impact(float2 p, int seed, float grain, float aa) {
    int2 k = int2(floor(p));
    float a = H(k.x,k.y,seed), b = H(k.x,k.y,seed+1);
    float2 pos = .29+.42*float2(a,b);
    float radius = .076+.188*sqr(fract(a*41.+b*19.));
    float d = length(fract(p)-pos)/radius+.22*(grain-.5);
    float bowl = max(0.,1.-d*d);
    float lip = sm(.24,.018,abs(d-.99))*(.12+.25*grain);
    return (lip-bowl)*radius*sm(.71,.11,aa/radius);
}

// Convert height gradients in the surface's two screen derivatives back
// to the tangent plane. The relief is attached to the rock, even on a flip.
float3 reliefNormal(float3 n, float3 pos, float height) {
    float3 x = dfdx(pos), y = dfdy(pos);
    float3 a = cross(y,n), b = cross(n,x);
    float det = dot(x,a);
    float3 slope = dfdx(height)*a+dfdy(height)*b;
    return normalize(n-clamp(slope*sign(det)/max(abs(det),1.e-9),-1.4,1.4));
}

float3 basalt(StairPoint in, float3 ray, constant StairView& v) {
    float3 n = normalize(faceforward(in.normal,ray,in.normal));
    float3 p = (v.origin.xyz+v.eye.xyz)+in.delta;
    float2 q = float2(p.x+.32*p.y+.37*p.z,p.z-.35*p.x+.83*p.y);
    float aa = max(length(dfdx(q)),length(dfdy(q)));
    float stone = noise(q.x*3.7,q.y*3.7,751);
    float inclusion = noise(q.x*15.+stone*1.8,q.y*15.,752);
    float rough = noise(q.x*54.,q.y*54.+2.*inclusion,753);
    float grit = noise(q.x*158.,q.y*158.,754);
    float fault = abs(noise(8.*q.x+inclusion,3.7*q.y+.32*rough,756)-.48);
    float cleft = sm(.048,.006,fault)*sm(.018,.003,aa);
    float pits = impact(q*3.2,757,rough,aa*3.2)+.31*impact(q*10.7,759,grit,aa*10.7);
    // A sparse larger strike on exposed crowns. A shadowed bowl and
    // the broken rim share the same gradient as the surrounding breccia.
    if (in.material.x==20.) {
        float code = in.material.w;
        float2 site = float2(.71*(fract(.783*code)-.5),.62*(fract(.643*code)-.5));
        float radius = .064+.082*fract(code*.379);
        float d = length((in.uv-site)*float2(.88,.39))/radius+.115*(rough-.5)+.08*(stone-.5);
        float cup = sm(.99,.42,d);
        float lip = sm(.24,.034,abs(d-1.));
        float hit = sm(.52,.67,fract(.821*code))*sm(2.6,1.97,in.treadAxis.x);
        pits += hit*radius*(lip*(.38+.32*inclusion)-2.78*cup);
    }
    float height = .088*pits-.0046*cleft+.026*stone+.0096*inclusion;
    height += .0038*rough*sm(.022,.003,aa)+.0014*grit*sm(.009,.002,aa);
    n = reliefNormal(n,in.delta,height);
    float key = saturate(dot(n,normalize(float3(-.74,.59,.36))));
    float blue = saturate(dot(n,normalize(float3(.82,.32,-.43))));
    float rim = pow(1.-saturate(-dot(n,ray)),3.);
    float grain = .29*stone+.39*inclusion+.2*rough+.12*grit;
    float3 ash = mix(float3(.187,.165,.162),float3(.753,.737,.705),sm(.16,.86,grain));
    ash *= .82+.26*fract(in.material.w*.793)+.14*sm(.71,.89,grit);
    float3 light = float3(.106,.126,.186)+float3(1.29,1.025,.809)*key;
    light += float3(.52,.639,.926)*blue+float3(.96,.495,.202)*rim*(.22+key*.8);
    float occlusion = clamp(1.+pits*3.1-.58*cleft,.24,1.);
    float layer = in.material.x==20. ? sm(4.9,1.8,in.treadAxis.x) : .76;
    return ash*light*occlusion*(.665+.335*layer);
}

// Exposed corallites are cups with radial septa, packed across the
// growing plate. They stay fixed to the skeleton as light moves over it.
float3 reef(StairPoint in, float3 ray, constant StairView& v) {
    float3 n = normalize(faceforward(in.normal,ray,in.normal));
    float3 point = in.delta+v.eye.xyz+v.origin.xyz;
    float kind = in.material.x;
    bool plate = kind==22., twig = kind==23.;
    float2 uv = plate ? in.uv*float2(.93,.314)+fract(in.material.w*.641) :
                        point.xz+point.y*float2(.35,.7);
    float aa = max(length(dfdx(uv)),length(dfdy(uv)));
    float stripe = noise(uv.x*5.6,uv.y*6.3,9715);
    float grit = noise(uv.x*125.,uv.y*125.,9717);
    float2 q = uv*(twig ? 54. : 16.3)+float2(.49,-.23)*stripe;
    int2 k = int2(floor(q));
    float2 cell = fract(q);
    float nearest = 4.;
    float2 off = 0.;
    for (int j=0;j<9;j++) {
        int2 c = int2(j%3,j/3)-1;
        int2 ij = k+c;
        float2 offset = float2(H(ij.x,ij.y,9721),H(ij.x,ij.y,9722));
        float2 d = cell-float2(c)-(.21+.58*offset);
        if (dot(d,d)<nearest) { nearest = dot(d,d); off=d; }
    }
    float dist = sqrt(nearest);
    float petals = .5+.5*cos(atan2(off.y,off.x)*14.);
    float detail = sm(.029,.004,aa);
    float cup = sm(.19,.053,dist);
    float rim = sm(.34,.095,dist)*sm(.074,.18,dist);
    float polyp = .67*rim-.83*cup+.44*rim*petals*sm(.006,.001,aa);
    float fold = plate ? abs(in.treadAxis.x-3.) : 3.;
    float lip = plate ? sm(1.13,.096,fold) : (twig ? sm(1.6,.0,in.material.w-in.uv.y*.6) : 0.);
    // Shade the slope of the corallite cup directly. Differencing the
    // filtered polyp height a second time was undefined at grazing edges.
    float2 dir = off/max(.001,dist);
    float slope = (.36*sm(.215,.118,dist)-.21*sm(.395,.23,dist))*detail;
    float2 grad = dir*slope*(.7+.6*petals)+float2(.078,-.093)*(grit-.5);
    float3 u = normalize(cross(abs(n.y)>.91 ? float3(0,0,1) : float3(0,1,0),n));
    n = normalize(n-u*grad.x-cross(n,u)*grad.y);
    float3 base = in.material.y==0. ? float3(.982,.241,.108) :
                  (in.material.y==1. ? float3(.948,.225,.414) : float3(1.,.445,.132));
    if (twig) base = mix(base,float3(.97,.21,.178),.55);
    float zone = plate ? smoothstep(.0,1.,abs(in.treadAxis.x-3.)*.38) : .5;
    base *= float3(.89,.71,.86)+float3(.26,.34,.28)*stripe;
    base = mix(base,float3(1.,.853,.666),.59*lip);
    base = mix(base,float3(.73,.148,.271),.32*zone);
    float3 l = normalize(float3(-.31,.82,.53));
    float2 light = point.xz*.94+point.y*float2(.38,-.58);
    float caustic = noise(light.x*2.4+v.forward.w*.17,light.y*2.4,9753);
    float ripple = noise(light.x*4.7+caustic,light.y*4.7-.12*v.forward.w,9754);
    float shaft = sm(.13,.015,abs(caustic+.2*ripple-.64));
    float scatter = .31+.63*saturate(.25+.75*dot(l,n))+.12*lip;
    float3 c = base*scatter*(.88+detail*polyp*.49+.22*grit);
    c += float3(.055,.13,.172)+float3(.17,.23,.169)*shaft*max(.14,n.y);
    c += .09*lip*float3(1.,.773,.536)+.073*detail*rim;
    return c;
}

// Brushed metal reflects long soft boxes and a narrow, polished bevel.
// Keep the grain in local surface coordinates, including under the lip.
float3 alloy(StairPoint in, float3 r, constant StairView& v) {
    float kind = in.material.x, metal = in.material.y;
    float3 dye = metal == 0 ? float3(1,.718,.298) :
                (metal == 1 ? float3(.83,.899,.98) : float3(.85,.457,.271));
    float2 uv = in.uv;
    float3 n = faceforward(in.normal,r,in.normal);
    float3 ray = reflect(r,n);
    float fresnel = pow(1-saturate(-dot(n,r)),3.);
    float facing = dot(ray,normalize(float3(.84,.31,.39)));
    float horizon = abs(ray.y);
    float sx = dot(ray,normalize(float3(.91,.12,-.37)));
    float soft = .5+.5*sin(sx*11.+ray.y*6.);
    float shine = exp(-sqr(5.*(facing-.29))) + .56*exp(-sqr(10.*(sx+.55)));
    float light = .24+.21*soft+.49*shine+.20*abs(n.y)+.32*fresnel;
    float polish = .26*exp(-sqr(16.*(horizon-.17))) + .54*exp(-sqr(24.*(facing-.29)));
    float detail = sm(14.,3.,length(in.delta));
    if (kind == 1 || kind == 2) {
        light *= .46+.42*uv.y;
        light += .19*sm(.68,.91,uv.y);
        if (kind == 2) light *= .76;
        polish *= .23;
    }
    float3 c = dye*light;
    c += mix(dye,float3(1),.53)*polish;
    if (kind < 4 && detail>0) {
        float edge = min(uv.x,1.-uv.x);
        float bevel = kind==0 || kind==3 ? min(edge*3.8,min(uv.y,1.-uv.y)) : min(edge*9.,1.-uv.y);
        float size = kind==1 ? .084 : .028;
        float line = sm(size,.001,bevel);
        float grain = noise(uv.x*6.,uv.y*133.+in.material.w*77.,419) - .5;
        c *= 1.+detail*(grain*.078 - .27*sm(.0,size,bevel)*sm(2.4*size,size,bevel));
        c += detail*line*(.21+.62*soft)*mix(dye,float3(1),.6);
        c *= 1.-detail*.45*sm(.21,.01,uv.y)*(kind==1 ? 1.:0.);
    }
    if (v.eye.w == 2) c = mix(c,c*float3(.61,.93,.99)+float3(.0,.104,.113),.65*(1.-v.origin.w));

    return c;
}

// Sample a cool sky and long reflected highlights in world space. The
// metal is brightest on the cut facets, with a dark return under the nose.
float3 machined(StairPoint in, float3 r, constant StairView& v) {
    float kind = in.material.x, grade = in.material.y;
    float2 uv = in.uv;
    float3 n = faceforward(in.normal,r,in.normal);
    float3 w = reflect(r,n);
    float fresnel = pow(1.-saturate(-dot(r,n)),4.);
    float3 tint = grade==0. ? float3(1.,.84,.47) :
                 (grade==1. ? float3(.87,.94,1.) : float3(.97,.72,.53));
    float3 steel = float3(.84,.914,1.);
    // Pale alloys over steel, with the stronger hue on the chamfer alone.
    float3 metal = mix(steel,tint,kind==17. ? .86 : .31);
    float u = dot(w,float3(.79,.31,-.527));
    float band = w.y+.17*w.x-.13*w.z;
    float sky = sm(-.28,.34,band);
    float3 room = mix(float3(.084,.121,.17),float3(.71,.816,.955),sky);
    room *= .40+.6*sm(.015,.33,abs(u-.18));
    room += .51*exp(-sqr((band-.2)*8.)) + .41*exp(-sqr((band+.42)*14.));
    room += .36*exp(-sqr((u+.49)*8.)) + .47*exp(-sqr((u-.55)*13.));
    float3 c = metal*room + (.064+fresnel*.13)*steel;
    float3 skyLight = firmament::skylight*v.skyAxes.xyz;
    c += steel*(.28*pow(saturate(dot(w,skyLight)),5.)+.10*saturate(dot(n,skyLight)));
    if (kind==16.) {
        float edge = min(uv.x,1.-uv.x);
        return c*.24+steel*(.04+.26*sm(.085,.018,edge));
    }
    if (kind==17.) return metal*(.37+.28*sm(.38,.0,uv.y))+.67*c;
    if (kind==3.) return .39*c+.03;
    if (kind==6. || kind==5.) return .55*c+.047;
    if (kind>3.) return c;
    if (kind==2.) return c*(.32+.29*sm(.86,0.,uv.y));
    float fine = sm(13.,2.,length(in.delta));
    float edge = min(uv.x,1.-uv.x);
    float2 pixel = max(fwidth(uv),float2(.001));
    if (kind==1.) {
        // Rolled front rail, a recessed gasket and a small polished return.
        float y=uv.y;
        float line = sm(.085,.021,abs(y-.76));
        float gleam = .43+.53*pow(.5+.5*sin(8.*u),2.);
        c = c*(.53+.34*y)+steel*gleam*(.38*line+.64*sm(.78,1.,y));
        c = mix(c,float3(.026,.049,.079),sm(.18,.05,y));
        return c;
    }
    c *= .65+.35*sm(1.,.63,uv.y);
    if (fine>0.) {
        float finish = H(int(uv.x*301.),int(uv.y*179.),int(in.material.w)+327)-.5;
        c += .038*finish*fine*sm(.018,.004,pixel.x);
        // Two recessed grip grooves and a socket machined near either end.
        float groove = min(abs(uv.y-.123),abs(uv.y-.188));
        float cut = sm(.014+.5*pixel.y,.014-.5*pixel.y,groove)*sm(.112,.14,edge);
        c *= 1.-.78*cut*fine*sm(.134,.017,pixel.y);
        float bevel = sm(.026+.5*pixel.y,.026-.5*pixel.y,groove);
        c += steel*.18*max(0.,bevel-cut)*fine*sm(.134,.017,pixel.y)*sm(.112,.14,edge);
        float2 q = float2(edge-.115,(uv.y-.45)*.285);
        float d = length(q);
        if (d<.038) {
            float aa = clamp(pixel.y*.122+pixel.x*.43,.001,.02);
            float3 recess = float3(.047,.063,.09);
            float ring = sm(.004+aa,.0006,abs(d-.021));
            float3 bolt = mix(steel*(.32+.52*sm(-.02,.018,q.y)),recess,sm(.016,.02,d));
            bolt += ring*steel*sm(-.01,.013,q.y);
            q=abs(q);
            float hex = max(q.y,dot(q,float2(.866,.5)));
            bolt = mix(bolt,recess,sm(.008+aa,.008-aa,hex));
            c = mix(c,bolt,sm(.025+aa,.025-aa,d)*fine);
        }
    }
    return c;
}

// Eight cascaded stages propagate the request from the approach to the
// relay. The same feed value drives the cable pulse and the linkage.
float3 fittings(StairPoint in, float3 ray, constant StairView& v) {
    float k=in.material.x;
    float3 n=faceforward(in.normal,ray,in.normal);
    float light=.38+.62*saturate(dot(n,normalize(float3(-.66,.74,-.26))));
    float spec=pow(saturate(dot(reflect(ray,n),normalize(float3(.12,.89,.435)))),14.);
    float rim=pow(1.-saturate(dot(-ray,n)),3.);
    float2 uv=in.uv;
    float3 c=float3(.054,.065,.079);
    if(k==40.) {
        float label=sm(.319,.293,abs(uv.x-.5))*sm(.1,.071,abs(uv.y-.59));
        c+=float3(.44,.415,.38)*label*step(.54,fract(uv.x*19.));
        c+=.084*sm(.052,.013,min(min(uv.x,1.-uv.x),min(uv.y,1.-uv.y)));
    } else if(k==41.) c=float3(.85,.69,.405);
    else if(k==42.) {
        float3 insulation[]={float3(.78,.136,.084),float3(.98,.595,.085),float3(.035,.41,.72),float3(.024,.145,.129)};
        c=insulation[int(in.material.y)&3];
    } else if(k==43.) {
        float pin=in.material.w;
        if (pin>=40.) {
            uint bits=requestBits(in.material.z);
            float bit=float((bits>>(uint(pin)-40u))&1u);
            return float3(.132,.073,.031)+float3(1.,.47,.063)*bit;
        }
        float bit=bitAt(v.circuit,int(pin))*sm(0.,.2,in.material.z);
        return float3(.076,.103,.081)+float3(.237,.681,.54)*bit;
    } else if(k==44.) {
        float arrival=in.material.z-uv.y;
        float head=sm(-.02,.012,arrival)*sm(.157,.022,arrival);
        c=float3(.917,.331,.039);
        return c*(light+.26*sm(.0,.12,arrival))+.31*spec+float3(1.,.839,.313)*head;
    } else if(k==45.) {
        return float3(.138,.074,.026)+float3(1.12,.546,.059)*step(1.,in.material.z);
    }
    return c*light+(.07*rim+.32*spec);
}

float3 silicon(StairPoint in, float3 ray, constant StairView& v) {
    float kind=in.material.x;
    if(kind>3.) return machined(in,ray,v)*.72;
    float2 uv=in.uv;
    float2 unit=float2(32.,8.);
    float2 grid=uv*unit;
    float2 q=fract(grid)-.5;
    float hole=max(abs(q.x),abs(q.y));
    float aa=clamp(fwidth(grid.x)+fwidth(grid.y),.03,.95)*.45;
    float x=abs(uv.x-.5);
    float3 body=mix(float3(.37,.446,.432),float3(.867,.832,.717),sm(.0,.054,min(uv.y,1.-uv.y)));
    float3 copper=float3(.73,.385,.145);
    if(kind==0.) {
        float lane=sm(.024,.015,abs(x-.323));
        float slot=sm(.032,.019,x);
        float trace=sm(.006,.001,abs(x-.293));
        body*=1.-.61*slot-.26*lane;
        float3 stripe=uv.x<.5 ? float3(.79,.146,.091) : float3(.034,.361,.576);
        body=mix(body,stripe,sm(.006+aa*.016,.002,abs(x-.461)));
        body=mix(body,copper,trace);
        float zone=sm(.03,.055,x)*sm(.46,.423,x)*(1.-lane);
        float contact=sm(.247+aa,.218-aa,hole)*zone;
        float3 inset=mix(float3(.046,.068,.067),float3(.54,.429,.291),sm(.084,.228,q.y));
        body=mix(body,inset,contact);
        body+=.135*zone*sm(.09+aa,.003,abs(hole-.265))*(1.-aa);
        body*=1.-.19*sm(.083,.0,abs(x-.401));
    } else if(kind==1.) {
        body*=.44;
        body=mix(body,copper*.81,sm(.011,.005,abs(x-.293)));
        body*=1.-.5*sm(.16,.06,uv.y);
    } else body*=.29;
    return body*(.77+.17*in.normal.y);
}

// Integrate hairlines over the projected pixel width at grazing angles.
float wire(float dist, float radius, float pixel) {
    float span = max(.0001,pixel);
    return saturate((min(dist+.5*span,radius)-max(dist-.5*span,-radius))/span);
}

// The same longitudinal coordinate continues across every riser, top and
// bend. A loose trunk splits into finer filaments and coalesces again.
// The moving head lights a long tail, independent of the walking rhythm.
float current(float x, float s, float t, float arrival) {
    float drift = .44*t;
    float b = s*.52+drift;
    float trunk = .5+.155*sin(b)+.093*sin(1.37*s-drift*.77)+.036*sin(s*2.6+.91*t);
    float flow = s-.29*t;
    float v = s+.27*sin(8.*x+b)+.115*sin(21.*x-1.61*flow);
    float wave = .029*sin(4.61*v+.52*t)+.015*sin(9.37*v-.89*t)+.006*sin(23.9*v+.24*t);
    float root = trunk+wave;
    float4 reach = float4(.0,.283,-.264,.138);
    float4 phase = float4(.62,.79,.94,1.6)*s+float4(.0,1.1,2.34,.71)+float4(.0,-.49,.33,-.72)*drift;
    float4 curve = sin(phase);
    float4 split = curve*curve;
    float4 fold = sin(v*float4(3.5,2.43,4.15,4.41)+float4(-2.1,1.37,.47,-1.2)*t);
    float4 delta = x-root-split*(reach+float4(0.,.057,.052,.064)*fold);
    float4 d = abs(delta);
    float4 width = float4(.006,.0035,.003,.002);
    float4 aa = max(float4(.0015),fwidth(delta));
    float4 line = saturate((min(d+.5*aa,width)-max(d-.5*aa,-width))/aa);
    float4 glow = 1./(1.+d*d*float4(1330.,2270.,2720.,4680.));
    float4 light = line*.89+.42*glow;
    // A broader, dimmer pool of light travels with the central vein.
    light.x += .103/(1.+d.x*d.x*102.);
    float travel = s-2.7*t+.7*sin(1.21*s-.6*t);
    float pulse = .22+.62*pow(.5+.5*cos(.84*travel),3.);
    pulse += .26*sm(-.5,.25,arrival)*sm(5.,.25,arrival);
    float energy = dot(light,float4(.82,.55,.46,.27));
    return min(1.25,energy*pulse)*sm(0.,.21,arrival)*sm(.0,.065,min(x,1.-x));
}

// One turntable and one piston for the whole junction.
float3 turnout(StairPoint in, float3 r, constant StairView& v) {
    float kind = in.material.x;
    if (kind==10.) {
        float2 p = 2.*in.uv-1.;
        float d = length(p), a = atan2(p.y,p.x);
        float pixel = length(fwidth(p));
        float tip = .90+.065*sm(-.21,.34,cos(a*38.));
        if (d>tip && !(p.y>.5 && abs(p.x)<in.material.w)) discard_fragment();
        float3 base = stair::machined(in,r,v);
        float shine = .51+.17*cos(2.*a-.4)+.21*pow(abs(sin(a+.39)),7.);
        float3 brass = float3(1.,.695,.356)*shine+.17*base;
        float3 plate = mix(float3(.034,.052,.079),base,.14);
        float ring = sm(.838,.867,d)+wire(abs(d-.78),.008,pixel)+sm(.26,.245,d);
        float spoke = abs(sin(a*6.))*d;
        float rib = wire(spoke/6.,.004,pixel)*sm(.72,.701,d);
        float3 c = mix(plate,brass,max(ring,rib));
        c *= 1.-.63*sm(.029,.012,abs(d-.17));
        c += wire(abs(d-.878),.013,pixel)*float3(.72,.51,.26);
        c += wire(abs(d-tip),.007,pixel)*float3(.49,.38,.21);
        if (d>tip) c = plate;
        if (v.skyAxes.w>0.) {
            // Spread from the pin to the full tread width. The far edge
            // shares both coordinates and the arrival time of riser one.
            float span = in.material.w*max(.15,sm(0.,.95,p.y));
            float x = .5+.5*p.x/span;
            float s0 = round((in.delta.y+v.skyEye.y+1.53-.012)/.148)+1.;
            float offset = deckRun*(1.-p.y);
            float surge = current(x,s0-offset,v.forward.w,in.material.z+offset);
            c += surge*sm(-.02,.12,p.y)+.68*sm(.12,.065,d);
        } else if (v.skyAxes.w<0.) {
            float lane = clamp(floor((p.x/in.material.w+.99)*4.),0.,7.);
            float offset = (lane-3.5)*in.material.w*.25;
            float dist = abs(p.x-offset*clamp(.24+1.6*(p.y-.27),.24,1.));
            float trace = sm(.019+pixel,.006,dist)*sm(.165,.303,p.y);
            float stage = round((in.delta.y+v.skyEye.y+1.53-.012)/.148);
            float arrival = in.material.z+deckRun*(1.-p.y);
            float state = bitAt(v.circuit,int(stage+lane*4.))*sm(0.,.2,arrival);
            c += trace*(float3(.67,.337,.12)+float3(.51,.964,1.2)*state);
        } else {
            float rail = abs(abs(p.x)-min(in.material.w*.832,.092+max(0.,p.y-.25)));
            float line = wire(rail,.013,pixel)*sm(.04,.17,p.y);
            c += float3(1.,.65,.205)*.49*(line+sm(.109,.073,d)+.27*sm(.014,.001,abs(d-.725)));
        }
        return c;
    }
    float3 n = normalize(faceforward(in.normal,r,in.normal));
    float3 h = reflect(r,n);
    float sky = saturate(dot(h,firmament::skylight*v.skyAxes.xyz));
    float soft = .5+.5*cos(h.x*9.+h.z*3.);
    float gloss = .28*pow(soft,6.)+.62*exp(-sqr((h.y-.48)*6.))+.49*pow(sky,5.);
    float side = saturate(dot(n,normalize(float3(.15,.92,-.37))));
    float3 dye = kind==12. ? float3(.71,.82,.96) :
                 (kind==15. ? float3(.29,.38,.5) : float3(.94,.58,.22));
    float3 c = dye*(.22+.46*side+.24*soft)+gloss*float3(.96,.88,.8);
    if (kind==13.) {
        float band = abs(abs(in.uv.y-.5)-.354);
        c *= .32+.63*sm(.025,.053,band);
        c += sm(.04,.019,abs(in.uv.y-.04))*float3(.34,.25,.084);
    }
    if (kind==14.) {
        float d = in.uv.x;
        c *= .32+.65*sm(.55,.65,d);
        c += sm(.3,.25,d)*float3(.62,.676,.749);
        c += sm(.05,.016,abs(d-.81))*float3(.32,.27,.17);
    }
    return c;
}

// The drawings live on the masonry. Each chapter inherits the last
// chapter's sign and transforms it over a single revolution.
float dash(float2 p, float2 a, float2 b) {
    float2 u = b-a;
    return length(p-a-u*saturate(dot(p-a,u)/dot(u,u)));
}
float fish(float2 p) {
    float arc = abs(abs(p.y)+.51*sqr(p.x+.075)-.18);
    float fin = min(dash(p,float2(.37,.065),float2(.73,.29)),
                    dash(p,float2(.35,-.075),float2(.73,-.24)));
    float tail = dash(p,float2(.73,.29),float2(.73,-.24));
    float gill = dash(p,float2(-.27,.15),float2(-.23,-.15));
    float eye = length(p+float2(.423,-.012))-.026;
    return min(min(arc,eye),min(gill,min(fin,tail)));
}
float signOnWall(float2 p, int chapter, int panel) {
    float r = length(p), a = atan2(p.y,p.x);
    if (chapter==0) {
        if (panel>=3 && panel!=5) {
            // On the way out of Machine, gear teeth curl into two spiral
            // arms. The galaxy tilts toward the disk beyond the doorway.
            float2 q = float2(.966*p.x+.259*p.y,.966*p.y-.259*p.x);
            q.y *= 1.+.38*float(panel-3);
            float radius = length(q);
            float phase = atan2(q.y,q.x)-5.4*radius;
            float arm = max(abs(sin(phase))*radius*.54,max(.16-radius,radius-.735));
            float orbit = abs(radius-.52);
            float dust = length(float2(orbit,sin(phase*3.)*.21))-.018;
            return min(abs(radius-.098),min(arm,dust));
        }
        float spokes = max(abs(sin(a*6.))*.089,max(.37-r,r-.64-.07*sin(a*3.)));
        float core = min(abs(r-.303),abs(r-.117));
        if (panel==5) {
            float ring = abs(length((p+float2(.03,.0))*float2(.75,2.65))-.61);
            return min(ring,min(abs(r-.335),r-.19));
        }
        return min(spokes,core);
    }
    if (chapter==1) {
        if (panel==3) return max(abs(p.x)-.83,abs(abs(p.y+.105*sin(p.x*7.))-.19));
        if (panel==5) return min(fish((p+float2(.21,.25))*1.37),fish((p-float2(.18,.29))*1.65));
        return min(fish(p),max(abs(p.x)-.68,abs(p.y+.49-.069*sin(p.x*11.))));
    }
    if (panel==3) {
        float wheel = abs(r-.55);
        return min(wheel,min(abs(r-.167),max(r-.58,abs(sin(a*4.))*.27)));
    }
    float wheel = abs(r-.45-.105*sm(-.28,.28,cos(a*10.)));
    if (panel==5) wheel = min(wheel,min(abs(r-.664),max(r-.454,abs(sin(a*3.))*.19)));
    return min(wheel,min(abs(r-.185),r-.051));
}
float3 stoneWall(StairPoint in, constant StairView& v) {
    float2 uv = in.uv;
    float2 p = float2(uv.x*17.09,uv.y);
    float relief = noise(p.x*1.36,p.y*2.1,531);
    float jag = noise(4.3*p.x+relief,p.y*5.+relief,532);
    float detail = noise(15*p.x+3*jag,p.y*13,533);
    float grit = noise(p.x*69,p.y*65,534);
    float texture = .44*relief+.26*jag+.19*detail+.11*grit;
    if (in.material.x == 9) {
        float3 l = firmament::skylight*v.skyAxes.xyz;
        float nl = dot(faceforward(in.normal,in.delta,in.normal),l);
        float2 course = float2(uv.x*18.,uv.y*3.377);
        course.x += .5*floor(course.y);
        float2 brick = abs(fract(course)-.5);
        float gap = max(sm(.463,.493,brick.x),sm(.43,.49,brick.y));
        float colour = H(int(floor(course.x)),int(floor(course.y)),361);
        float3 stone = mix(float3(.263,.168,.121),float3(.605,.431,.282),colour);
        stone *= (.65+.63*texture)*(1.-.62*gap);
        float2 arch = float2(fract(uv.x*9.)-.5,fract((uv.y-.67)/3.552)-.5);
        float cap = length(float2(arch.x,max(0.,arch.y-.067)*2.12));
        float door = max(cap-.215,-arch.y-.24);
        stone *= 1.-.89*sm(.0,-.019,door);
        stone += float3(.554,.337,.136)*sm(.021,.003,abs(door-.031));
        return stone*(float3(.59,.604,.68)+max(0.,nl)*float3(.86,.77,.64));
    }
    float3 charcoal = mix(float3(.052,.057,.068),float3(.36,.276,.229),texture);
    if (in.material.x==8) return charcoal*(.32+.58*texture);
    float y = uv.y-5.328*uv.x;
    float pool = exp(-sqr(.62*(y-1.07)));
    float3 rust = float3(.81,.338,.096);
    float3 wall = charcoal*(.76+.34*texture) + rust*pool*(.08+.31*texture);
    float fracture = abs(relief-.47+.109*(jag-.5)+.059*(detail-.5));
    wall *= 1.-.29*sm(.014,.002,fracture);
    float u = uv.x*7.;
    int panel = int(floor(u));
    float2 q = float2((fract(u)-.5)*2.44,uv.y-(float(panel)+.5)*.761-1.05);
    q += float2((jag-.5)*.041,(detail-.5)*.032)+.01*(grit-.5);
    int chapter = int(in.material.y);
    if (panel<=2) chapter = (chapter+2)%3;
    float d = signOnWall(q,chapter,panel);
    // Dotted ochre line at walking height links each successive drawing.
    float2 dots = float2((fract(uv.x*63.)-.5)*.26,y+.035-.066*sin(37.*uv.x));
    float trail = length(dots);
    float pigment = sm(.045,.016,d+.023*(grit-.5));
    float3 paint = panel%2==0 ? float3(1.,.78,.468) : float3(.988,.484,.157);
    float wear = .46+.55*sm(.21,.75,detail+.26*grit);
    wall = mix(wall,paint,pigment*wear*sm(.86,.68,abs(q.y)));
    wall = mix(wall,rust*1.35,sm(.073,.039,trail)*wear);
    float light = .68+.32*sm(3.2,1.,abs(y-1.));
    return wall*light;
}

// A seven segment display fixed to the car. It counts walk seconds, so a
// paused or sought frame is always at the same floor and the same number.
float digits(float2 p, int value) {
    const int masks[11]={63,6,91,79,102,109,125,7,127,111,0};
    int digit=value==10 ? (p.x<0. ? 1 : 0) : value;
    if(value==10) p.x=2.*p.x-sign(p.x)*.5;
    const float2 center[7]={{0,.313},{.188,.161},{.188,-.161},{0,-.313},{-.188,-.161},{-.188,.161},{0,0}};
    float d=1.;
    for(int i=0;i<7;i++) {
        if ((masks[digit]&(1<<i))==0) continue;
        float2 h=abs(p-center[i]);
        if(i==0 || i==3 || i==6) h=h.yx;
        d=min(d,length(float2(h.x,max(h.y-.106,0.))));
    }
    return sm(.033,.013,d)+.26*exp(-d*17.);
}
float3 destination(StairPoint in, float3 r, constant StairView& v) {
    float kind=in.material.x, mode=in.material.y;
    float3 p=v.eye.xyz+v.origin.xyz+in.delta;
    float3 n=faceforward(in.normal,r,in.normal);
    float nl=saturate(dot(n,normalize(float3(-.6,.58,.63))));
    float3 light=float3(.325,.401,.543)+nl*float3(.813,.69,.532);
    float rim=pow(saturate(1.+dot(n,r)),3.);
    float spec=pow(saturate(dot(reflect(r,n),normalize(float3(.495,.624,.531)))),18.);
    float3 warm=float3(1.2,.561,.123);
    float3 ice=float3(.339,.89,1.17);
    float3 beacon=mode==1. ? ice : (mode==2. ? warm : float3(.994,.693,.258));
    if (kind==59.) {
        int count=clamp(int(ceil(v.lift.z)),0,10);
        return float3(.029,.036,.043)+digits(in.uv-.5,count)*warm;
    }
    if (kind==58.) return float3(.89,.38,.058)*light+warm*(.34+rim+.67*spec)+.59*spec;
    if (kind==57.) return float3(.075,.109,.158)*light+spec*.35;
    if (kind==52.) return beacon*(.88+.28*nl);
    if (kind==53.) {
        float2 grid=abs(fract(in.uv*float2(8.,14.))-.5);
        return mix(float3(.029,.08,.195),float3(.357,.544,.697),sm(.41,.5,max(grid.x,grid.y)))*light+spec*.44;
    }
    if (kind==54.) {
        return float3(.145,.658,.723)*(.56+.48*nl)+.62*rim+spec;
    }
    if (kind==51.) return (mode==1. ? float3(.716,.776,.796) : float3(.68,.363,.175))*light+spec*.51;
    float2 uv=in.uv;
    if(mode==1.) {
        float2 grid=uv*float2(24.,1.62);
        float2 q=abs(fract(grid)-.5);
        float tile=H(int(floor(grid.x)),int(floor(grid.y)),157);
        float panel=sm(.497,.45,max(q.x,q.y));
        float3 white=mix(float3(.461,.471,.54),float3(.952,.921,.824),tile)*light;
        float3 housing=mix(float3(.074,.097,.157),white,panel);
        float band=abs(fract((uv.y+.187)/2.468)-.5);
        float window=sm(.346,.259,q.x)*sm(.069,.047,band);
        housing=mix(housing,float3(.06,.081,.136),sm(.147,.126,band));
        return housing+window*mix(warm,ice,step(.45,tile))+.32*spec;
    }
    if (mode==2. || kind==55.) {
        float rough=firmament::value3(p*3.)+.42*firmament::value3(p*13.);
        float split=abs(rough-.61);
        float fissure=exp(-42.*split);
        return mix(float3(.048,.085,.112),float3(.308,.247,.22),rough)*light
               +warm*(.054+.658*fissure)*sm(.17,.91,firmament::value3(p*.81))+.14*rim;
    }
    float2 panel=abs(fract(uv*float2(15.,.88))-.5);
    return light*mix(float3(.081,.14,.179),float3(.371,.468,.503),sm(.482,.454,max(panel.x,panel.y)))
        +warm*(.749*sm(.068,.004,panel.x)*sm(.49,.41,panel.y))+.42*spec;
}

// Alternate flights have a short riser and a deep shadow below the lip.
// Keep the silhouette legible through the haze without shading a full
// near-field rock or coral plate for each few-pixel tread.
float3 distant(StairPoint in, float3 r, float mode) {
    float v = in.material.y;
    float3 n = faceforward(in.normal,r,in.normal);
    float incidence = saturate(dot(n,normalize(float3(-.54,.73,.51))));
    float rim = pow(saturate(1.-abs(dot(n,r))),3.);
    float3 lit, low, trim;
    if(mode==1.) {
        lit=mix(float3(.32,.456,.668),float3(.927,.665,.42),v);
        low=float3(.112,.15,.224);
        trim=float3(.95,.64,.33);
    } else if(mode==2.) {
        lit=mix(float3(.32,.872,.78),float3(.978,.397,.286),v);
        low=float3(.048,.238,.291);
        trim=float3(1.,.711,.46);
    } else {
        lit=mix(float3(.392,.569,.697),float3(.94,.67,.375),v);
        low=float3(.054,.118,.164);
        trim=float3(.644,.932,.938);
    }
    float face=in.material.x;
    float edge=face==30. ? sm(.24,.0,in.uv.y) : face==31. ? sm(.65,1.,in.uv.y) : 0.;
    float3 c=mix(low,lit,.08+.76*incidence+.29*rim);
    c*=face==32. ? .58 : (face==31. ? .82 : 1.);
    return c+trim*(edge*.36+.17*rim);
}

} // namespace stair

// The glass carries a softly scattered view of the same sky. Prefilter
// the fine gear teeth here so they stay quiet as the viewpoint changes.
kernel void stairTransmission(texture2d<half,access::write> out [[texture(0)]],
                              texture2d<float> mist [[texture(1)]], texture2d<float> atlas [[texture(2)]],
                              constant StairView& v [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    constexpr sampler linear(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv = (float2(gid)+.5)/float2(out.get_width(),out.get_height());
    float2 xy = (2.*uv-1.)*float2(1.,-1.);
    float3 ray = normalize(v.forward.xyz+v.across.xyz*(xy.x/v.across.w)+v.up.xyz*(xy.y/v.up.w));
    float4 cloud = mist.sample(linear,uv,level(0.));
    float footprint = round(v.light.z/float(out.get_width()));
    out.write(half4(half3(stair::machinery(ray,v,cloud,atlas,footprint)),1),gid);
}

fragment half4 stairFragment(StairPoint in [[stage_in]], constant StairView& v [[buffer(1)]],
                             texture2d<float> wheels [[texture(0)]], texture2d<float> mist [[texture(1)]]) {
    float3 r = normalize(in.delta);
    if (v.eye.w > 0) {
        float d = length(in.delta);
        bool deep = in.material.x>=30. && in.material.x<40.;
        float haze = in.material.x<0 ? 1. : deep ? .18+.82*sm(6.,62.,d) : sm(10.,37.,d);
        if (in.material.x>=50.) haze=sm(15.,73.,d);
        float3 c = 0;
        if (haze<1.) {
            if (in.material.x>=50.) c = stair::destination(in,r,v);
            else if (in.material.x>=40.) c = stair::fittings(in,r,v);
            else if (deep) c = stair::distant(in,r,v.eye.w);
            else if (in.material.x>=10 && in.material.x<=15) c = stair::turnout(in,r,v);
            else if (in.material.x>=7 && in.material.x<=9) c = stair::stoneWall(in,v);
            else if (in.material.x>=24.) {
                float3 p = in.delta+v.origin.xyz+v.eye.xyz;
                float grain = firmament::value3(p*13.)+.45*firmament::value3(p*47.);
                c = float3(.275,.191,.136)*(.35+.44*grain)*(in.material.x==24. ? 1. : .49);
            }
            else if (in.material.x==20. || v.eye.w==1.) c = stair::basalt(in,r,v);
            else if (in.material.x==22. || in.material.x==23. || v.eye.w==2.) c = stair::reef(in,r,v);
            else {
                if (v.skyAxes.w<0.) c = stair::silicon(in,r,v);
                else if (v.skyAxes.w==0. && in.material.x<=3.) c = stair::alloy(in,r,v);
                else c = stair::machined(in,r,v);
            }
        }
        if (haze>0.) {
            if (v.eye.w == 3) {
                constexpr sampler linear(coord::normalized,address::clamp_to_edge,filter::linear);
                float4 cloud = mist.sample(linear,in.pos.xy/v.light.zw,level(0.));
                c = mix(c,stair::machinery(r,v,cloud,wheels),haze);
            } else {
                c = mix(c,stair::beyond(r,v.eye.w,v.forward.w),haze);
            }
        }
        c *= 1.-.24*v.light.x-.045*v.light.y;
        float2 q = 2*in.pos.xy/v.light.zw-1;
        c *= 1.-.091*dot(q,q);
        c += .007*(H(int(in.pos.x),int(in.pos.y),486)-.5);
        return half4(half3(saturate(c)),1);
    }
    float night = v.light.x, dusk = v.light.y;
    float3 fog = stair::air(r,night,dusk);
    float kind = in.material.x, tint = in.material.y, fade = in.material.z;
    float3 c;
    if (kind < 0) {
        c = stair::heavens(r,v,fog);
    } else {
        float2 uv = in.uv;
        float3 chalk = float3(1,.865,.65), shade = float3(.18,.246,.34), detail = float3(.80,.42,.205);
        if (tint == 1) { chalk = float3(.98,.74,.47); detail = float3(.68,.28,.19); }
        if (tint == 2) { chalk = float3(.65,.82,.78); detail = float3(.145,.43,.49); }
        if (tint == 3) { chalk = float3(.97,.92,.8); detail = float3(.54,.39,.39); }
        float sun = dot(in.normal,normalize(float3(.45,.51,.86)));
        float edge = min(uv.x,1-uv.x);
        float grain = H(int(in.material.w),int(tint),599)-.5;
        if (kind == 6) {
            float d = length(uv);
            float petal = .08*cos(8*atan2(uv.y,uv.x));
            float ring = min(abs(d-.94),abs(d-.84));
            float compass = abs(d-.47-petal);
            float filigree = sm(.023,.009,min(ring,compass));
            c = mix(chalk*.97,shade,sm(.9,.94,d)*.87);
            c = mix(c,float3(.94,.59,.18),filigree);
        } else if (kind == 0) {
            c = mix(chalk,shade,.35*sm(.4,-.7,sun))*(.80+.20*sm(1,.63,uv.y));
            c *= .82+.18*sm(0,.045,edge);
            c += .09*sm(.073,.025,uv.y);
        } else if (kind == 1) {
            c = mix(shade,detail,.66+.29*sun);
            c *= .62+.38*sm(.0,.48,uv.y);
            c = mix(c,chalk,sm(.80,.95,uv.y));
        } else {
            c = kind == 3 ? shade*.58 : mix(shade,detail,.48+.39*sun)*(.86+.14*uv.y);
        }
        c += .043*grain;
        c *= mix(mix(float3(1),float3(1.06,.81,.74),dusk),float3(.37,.52,.81),night);
        if (length(in.delta) < 32) {
            float2 st = float2(uv.x*3.6,uv.y+in.material.w);
            float veins = noise(st.x*2,st.y*2,418) + .34*noise(st.x*9,st.y*9,420);
            c += (.078*(veins-.64) + .012*sin(veins*18+st.x*6)) * sm(14,3,length(in.delta));
            float brass = kind == 0 ? sm(.007,.002,abs(edge-.048)) : 0;
            if (kind == 1) {
                c = mix(c,float3(.07,.15,.24),sm(31,14,length(in.delta))*(tint == 0 ? .70 : .39));
                float diamond = abs(uv.x-.5)*9+abs(uv.y-.51);
                float inlay = fmod(in.material.w,5.0) == 0 ? sm(.055,.014,abs(diamond-.27)) : 0;
                brass = max(inlay,sm(.067,.028,abs(uv.y-.85)));
            }
            c = mix(c,float3(1,.69,.26),brass*sm(31,14,length(in.delta)));
        }
        float haze = sm(1,56,length(in.delta));
        if (haze > .82) fog = mix(fog,stair::heavens(r,v,fog),sm(.82,1,haze));
        c = mix(c,fog,1-(1-haze)*(1-fade));
    }
    float2 p = (in.pos.xy / v.light.zw)*2-1;
    c *= 1-.18*dot(p,p)*.5;
    c += .014*(H(int(in.pos.x),int(in.pos.y),485)-.5);
    return half4(half3(saturate(c)),1);
}


fragment half4 stairGlass(StairPoint in [[stage_in]], constant StairView& v [[buffer(1)]],
                          texture2d<float> scene [[texture(0)]]) {
    float kind = in.material.x;
    float3 ray = normalize(in.delta);
    float3 n = normalize(faceforward(in.normal,ray,in.normal));
    float3 direction = reflect(ray,n);
    float cosine = saturate(-dot(ray,n));
    float fresnel = pow(1.-cosine,3.);
    float2 uv = in.uv;
    float far = sm(10.,23.,length(in.delta));
    float edge = min(uv.x,1.-uv.x);
    float3 sky = firmament::skylight*v.skyAxes.xyz;
    float spec = .37*pow(saturate(dot(sky,direction)),6.);
    float band = direction.x*.79 + direction.z*.61;
    float key = sm(-.8,.85,direction.y);
    float flash = .44*exp(-stair::sqr((band+.31)*10.))+.36*exp(-stair::sqr((direction.y-.34)*14.));
    float highlight = .72*spec+.78*flash+.22*fresnel;
    float brightness = .41+.398*key+highlight;
    float alpha = .41+.22*fresnel;
    float light = 0., bevel = 0.;
    float3 tint = mix(float3(.68,.81,1.),float3(.992,.991,1.),key);
    if (kind<=1.) {
        // Light travels through the solid. Reflections break at each
        // facet but the vein follows a continuous path under the surface.
        float3 axis = normalize(in.treadAxis);
        float3 outwards = normalize(cross(float3(0,1,0),axis));
        float3 through = normalize(mix(outwards,cross(axis,outwards),sm(.11,.39,uv.y)));
        float3 inside = refract(ray,through,1./1.54);
        float depth = .036*4.*uv.y*(1.-uv.y);
        float3 shift = inside*(depth/max(.7,-dot(inside,through)));
        float x = uv.x+dot(shift,axis)/1.52;
        float progress = uv.y+dot(shift,cross(axis,through))/.572;
        float s = in.material.w+progress;
        light = stair::current(x,s,v.forward.w,in.material.z-progress);

        float lip = min(abs(uv.y-.16),abs(uv.y-.345));
        float crease = min(lip,edge*2.75);
        // Filter before taking the distance to the edge so the rim
        // stays unbroken, even when a facet turns almost edge-on.
        float2 aa = max(fwidth(uv),.001);
        float glint = max(stair::wire(lip,.006,aa.y),stair::wire(edge,.003,aa.x));
        bevel = sm(.052,.001,crease);
        float cut = sm(.155,.17,uv.y)*sm(.35,.335,uv.y);
        // Cloudy inclusions and fine oblique fracture planes sit beneath
        // the polished surface in coordinates fixed to each crystal.
        float2 p = float2(x*4.6,s*1.7);
        float grain = noise(p.x,p.y,9647);
        float silk = noise(p.x*2.9-p.y,p.y*5.4,9648);
        float cloud = sm(.28,.81,grain+.24*(silk-.5));
        float seam = abs(fract(p.x*.81+p.y*.43+grain*.47)-.5);
        float vein = sm(.033,.001,seam)*sm(.43,.79,silk)*sm(10.,2.,length(in.delta));
        float sheet = fract(p.x*.53-p.y*.83+silk*.096+.27*grain);
        float veil = sm(.26,.0,abs(sheet-.4))*sm(.72,.25,grain);
        float hair = sm(.021,.001,abs(sheet-.4))*sm(8.,2.,length(in.delta));
        float depthLine = max(vein,hair*sm(.42,.7,silk)*(1.-cloud));
        float inclusion = .81*cloud+.37*veil;
        alpha += .066+.26*inclusion+.096*cut+.16*bevel+.11*depthLine;
        brightness += .041+.13*inclusion+.057*cut+.225*glint+.153*depthLine;
        brightness -= .176*(sm(.73,1.,uv.y)+sm(.16,0.,uv.y));
        tint = mix(tint,float3(1.,.98,1.),inclusion);
        tint += .065*cut*float3(.12*silk,.85*grain,1.);
    } else {
        brightness -= .10;
        alpha += .05;
    }
    float3 milk = tint*brightness;
    float2 q = 2.*in.pos.xy/v.light.zw-1.;
    float shade = 1.-.079*dot(q,q);
    constexpr sampler linear(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 plane = float2(dot(n,v.across.xyz),-dot(n,v.up.xyz));
    float2 centre = in.pos.xy/v.light.zw+plane*(.018+.026*bevel)*sm(16.,1.,length(in.delta));
    float2 blur = (.003+.002*fresnel)*float2(v.light.w/v.light.z,1.);
    float3 transmitted = 0.;
    for (int i=-1;i<=1;i++) for (int j=-1;j<=1;j++)
        transmitted += scene.sample(linear,centre+float2(i,j)*blur,level(0.)).rgb;
    // Light entering adjacent faces picks up different parts of the sky.
    float2 offset = float2(direction.x,-direction.y)*.096;
    float3 reflection = scene.sample(linear,centre+offset,level(0.)).rgb;
    float strength = .09+.146*bevel+.115*fresnel;
    milk += strength*(reflection-float3(.41,.398,.38));
    alpha = saturate(alpha);
    float diffusion = (1.-alpha)*.87;
    float3 c = (min(milk,1.)*alpha+transmitted*(diffusion/9.))*shade+float3(light);
    return half4(float4(c,alpha+diffusion)*(1.-far));
}

struct BodyVertex { float4 position, tint; };
struct BodyInstance { float4 center, pose; };
struct BodyPoint {
    float4 pos [[position]];
    float3 delta;
    float3 local;
    float4 colour [[flat]];
    float2 style [[flat]];
};

vertex BodyPoint stairBody(uint vid [[vertex_id]],uint iid [[instance_id]],
                            device const BodyVertex* mesh [[buffer(0)]],
                            constant StairView& v [[buffer(1)]],
                            constant BodyInstance* list [[buffer(2)]]) {
    BodyVertex vertexData=mesh[vid];
    BodyInstance body=list[iid];
    float4 m=body.pose;
    float3 p=vertexData.position.xyz;
    BodyPoint out;
    out.local=p;
    float t=v.forward.w;
    if (m.z<2.) {
        float a=m.y*.75;
        p.xy=float2(p.x*cos(a)-p.y*sin(a),p.y*cos(a)+p.x*sin(a));
    } else if (m.z==2.) {
        float bank=.36+.16*sin(t*.27);
        p.yz=float2(p.y*cos(bank)-p.z*sin(bank),p.z*cos(bank)+p.y*sin(bank));
    } else {
        bool eel=m.z==5.;
        float phase=m.y+(eel ? 2.47 : 5.31)*t;
        float wave=sin((eel ? 5.83 : 3.31)*p.x+phase);
        float bodyBend=(eel ? .184 : .117)*(1.-p.x)*wave;
        p.z+=bodyBend;
        p.y+=eel ? .109*cos(phase*.68+p.x*4.17) : .035*sin(phase*1.1);
    }
    p.xz=float2(p.x*cos(m.x)+p.z*sin(m.x),p.z*cos(m.x)-p.x*sin(m.x));
    p=body.center.xyz+p*body.center.w;
    float z=dot(v.forward.xyz,p);
    out.pos=float4(dot(v.across.xyz,p)*v.across.w,dot(v.up.xyz,p)*v.up.w,z-.07,z);
    out.delta=p;
    out.colour=vertexData.tint;
    out.style=m.zw;
    return out;
}

fragment half4 stairBodyColour(BodyPoint in [[stage_in]],constant StairView& v [[buffer(1)]]) {
    float3 ray=normalize(in.delta);
    float3 normal=normalize(cross(dfdx(in.delta),dfdy(in.delta)));
    normal=faceforward(normal,ray,normal);
    float3 base=in.colour.rgb;
    float type=in.style.x;
    float3 light=normalize(float3(-.49,.762,.473));
    float nl=dot(light,normal);
    float rim=pow(saturate(1.+dot(normal,ray)),2.6);
    float3 p=in.local;
    float3 c;
    if (type<2.) {
        float grain=firmament::value3(p*11.)+.53*firmament::value3(p*25.)+.29*firmament::value3(p*57.);
        c=base*(.39+grain*.74);
        c*=float3(.27,.338,.52)+float3(1.02,.754,.51)*saturate(nl);
        c+=rim*mix(float3(.112,.201,.391),float3(.884,.538,.251),saturate(nl));
    } else if(type==2.) {
        c=base*(.4+.71*saturate(nl))+.29*rim;
        if (in.colour.w==3.) c=base*1.4;
    } else {
        float glint=pow(saturate(dot(reflect(ray,normal),light)),7.);
        c=base*(.65+.45*saturate(nl));
        c+=float3(.15,.406,.479)*(rim+.78*glint);
        if (type==5.) c+=.17*sm(.55,.78,firmament::value3(p*42.));
        else c+=float3(.18,.12,.047)*sm(.74,.965,cos(p.x*52.+sin(p.y*39.)))*sm(8.,2.,length(in.delta));
    }
    float haze=sm(3.,34.,length(in.delta));
    float3 fog=v.eye.w==1. ? float3(.037,.048,.094) : float3(.012,.185,.228);
    c=mix(c,fog,haze*.88);
    return half4(half3(c*(1.-.24*v.light.x)),1);
}

struct StairDrift {
    float4 pos [[position]];
    float2 uv;
    float2 data [[flat]];
};

// An observer-relative window over a fixed 3D lattice. The lattice keys
// don't change on a landing, across a seek or when gravity is reversed.
vertex StairDrift stairDrift(uint vid [[vertex_id]], uint iid [[instance_id]],
                             constant StairView& v [[buffer(1)]]) {
    const float2 corners[6] = { {-1,-1},{1,-1},{1,1},{-1,-1},{1,1},{-1,1} };
    float3 eye = v.origin.xyz+v.eye.xyz;
    uint id = iid/8;
    int3 tile = int3(floor(eye/7.)) + int3(id%7,(id/7)%7,id/49)-3;
    int key = tile.x*71+tile.z*2017;
    int k = int(iid%8)*11+250;
    float a = H(key,tile.y,k), b = H(key,tile.y,k+1), h = H(key,tile.y,k+2);
    float m = H(key,tile.y,k+3), l = H(key,tile.y,k+4);
    float mode = v.eye.w, t = v.forward.w;
    float3 p = (float3(tile)+float3(a,b,h))*7.-eye;
    float angle = 6.283*l+t*(.043+.058*m);
    if (mode == 1) p += float3(cos(angle),.35*sin(angle),sin(angle))*1.16;
    if (mode == 2) p += float3(.24*cos(angle),1.2*sin(angle),.11*sin(2*angle));
    float z = dot(p,v.forward.xyz);
    float distance = length(p);
    float radius = .012+.042*m;
    if (mode == 2 && iid%8==0) radius *= 2.6;
    float opacity = (1.-v.origin.w)*sm(20.,10.,distance)*sm(.65,1.6,z);
    if (mode==3) opacity *= .28;
    float2 uv = corners[vid];
    float2 xy = float2(dot(v.across.xyz,p),dot(v.up.xyz,p)) + uv*radius;
    StairDrift o;
    o.pos = opacity>0 ? float4(xy*float2(v.across.w,v.up.w),z-.07,z) : float4(0,0,-1,1);
    o.uv = uv;
    o.data = float2(opacity,m);
    return o;
}

fragment half4 stairMote(StairDrift in [[stage_in]],constant StairView& v [[buffer(1)]]) {
    float2 p = in.uv;
    float r = length(p);
    float m = in.data.y;
    float3 colour = float3(.85,.92,1.);
    float alpha = .7*sm(1.,0.,r);
    if (v.eye.w==2) {
        float rim = sm(.24,.005,abs(r-.74));
        alpha = .38*rim*(.69-.45*p.x+.34*p.y) + .46*sm(.58,.02,r);
        colour = float3(.70,1,1);
    } else if (v.eye.w==1) {
        alpha = .92*sm(.46,.0,r)+.12*sm(1.,0.,r);
        colour = mix(float3(.76,.89,1),float3(1,.78,.42),m);
    }
    alpha = saturate(alpha)*in.data.x;
    return half4(half3(colour*alpha),half(alpha));
}

"""#
