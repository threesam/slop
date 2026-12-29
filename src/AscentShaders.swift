let ascentShaderSource = #"""
#include <metal_stdlib>
using namespace metal;
struct View { float4 eye, right, up, forward, light, size, storm, vent; };
struct Solid { float4 center, x, y, z, surface; };
struct Point {
    float4 pos [[position]];
    float3 world, local, normal;
    float3 extent [[flat]];
    float2 paint [[flat]];
};
constant float PI = 3.14159265;
constant float2 corners[] = {float2(0,0),float2(1,0),float2(1,1),float2(0,0),float2(1,1),float2(0,1)};

float hash(float2 p) {
    float3 q = fract(p.xyx*.1031);
    q += dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float noise(float2 p) {
    float2 i = floor(p), v = fract(p);
    v = v*v*(3.-2.*v);
    return mix(mix(hash(i),hash(i+float2(1,0)),v.x),
               mix(hash(i+float2(0,1)),hash(i+1.),v.x),v.y);
}
float cloud(float2 q) {
    float h = 0, k = .52;
    for(int i=0;i<5;++i) {
        h += k*noise(q);
        q = float2(1.72*q.x+1.08*q.y,-1.08*q.x+1.72*q.y)+11.4;
        k *= .51;
    }
    return h;
}
vertex float4 screen(uint id [[vertex_id]]) {
    return float4(id==1 ? 3. : -1.,id==2 ? 3. : -1.,1.,1.);
}
vertex Point solidVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                         device const Solid* solids [[buffer(0)]],constant View& v [[buffer(1)]]) {
    Solid s = solids[instance];
    float2 uv = corners[id%6];
    float3 p,n;
    if (s.y.w == 0.) {
        int side = id/6;
        int k = side/2;
        p = n = float3(0.);
        n[k] = p[k] = side%2 ? 1. : -1.;
        p[(k+1)%3] = uv.x*2.-1.;
        p[(k+2)%3] = uv.y*2.-1.;
    } else {
        // Tapered sleeves, trousers and boots with rounded ends.
        float a = ((id/6)%12 + uv.x)*(2.*PI/12.);
        float lat = (id/72 + uv.y)/7.;
        float curve = clamp((lat-.5)*1.55,-.5,.5)*PI;
        float2 rim = float2(cos(a),sin(a));
        float slope = sin((lat-.5)*PI);
        float taper = mix(1.,s.x.w,lat);
        float r = taper*sqrt(max(0.,1.-powr(abs(slope),7.)));
        p = float3(r*rim.x,slope*(1.+.58*s.surface.x/s.surface.y),r*rim.y);
        n = float3(cos(curve*.61)*rim.x, slope*powr(abs(slope),6.), cos(curve*.61)*rim.y);
    }
    float3x3 basis(s.x.xyz,s.y.xyz,s.z.xyz);
    float3 world = s.center.xyz + basis*p;
    float3 d = world-v.eye.xyz;
    float z = dot(d,v.forward.xyz);
    Point o;
    o.pos = float4(dot(d,v.right.xyz)*v.right.w,dot(d,v.up.xyz)*v.up.w,z-.055,z);
    o.normal = normalize(basis*(n/s.surface.xyz));
    o.extent = s.surface.xyz;
    o.paint = float2(s.center.w,s.z.w);
    o.world = world;
    o.local = p*s.surface.xyz;
    return o;
}

float3 haze(float3 ray, constant View& v) {
    float scatter = powr(saturate(dot(ray,v.light.xyz)),11.);
    return mix(float3(.235,.303,.318),float3(.83,.78,.63),scatter);
}
float3 skyColor(float3 ray, constant View& v);

// A soft moving band of warm light catches the mist below the aperture.
float3 beam(float3 ray, constant View& v) {
    float3 light = v.light.xyz;
    if (dot(ray,light) <= .12) return 0.;
    float3 axis = normalize(cross(float3(0,1,0),light));
    float t = v.eye.w*(2.*PI/4096.);
    float2 q = float2(dot(ray,axis),dot(ray,cross(light,axis)))/max(.1,dot(ray,light));
    q -= float2(.024*sin(v.forward.w+t*385.),.009*cos(t*476.));
    float along = saturate(-q.y);
    float width = .003+.127*along;
    float off = abs(q.x - along*(1.31*sin(t*313. + v.forward.w)));
    float fog = (1.-smoothstep(width*.12,width*1.6,off))*smoothstep(.0,.036,along);
    return float3(.59,.30,.084)*fog*exp(-4.3*along);
}

// Intersect the view ray with a rising jet at the pipe mouth. Use actual
// scene depth so a glove or a passing girder hides the steam behind it.
float3 steam(float3 c, float3 ray, float dist, constant View& v) {
    if (v.vent.w == 0.) return c;
    float3 origin = v.vent.xyz - v.eye.xyz;
    float3 axis = normalize(float3(v.storm.x-sign(v.vent.w)*.32,1.,.08));
    float3 across = origin - axis*dot(axis,origin);
    float3 d = ray - axis*dot(axis,ray);
    float t = clamp(dot(d,across)/max(.005,dot(d,d)),0.,dist);
    float3 q = ray*t-origin;
    float h = dot(q,axis);
    if (h < 0. || h > 6. || t < .1) return c;
    float w = .13+.32*h;
    float radial = length(q-h*axis)/w;
    if (radial >= 1.5) return c;
    float2 uv = float2(q.x+q.z,h-v.eye.w*2.2);
    float density = noise(uv*2.)*.75+noise(uv*5.)*.25;
    float fog = (1.-smoothstep(.04,1.45,radial))*(1.-smoothstep(1.,6.,h));
    return mix(c,float3(.73,.81,.8),abs(v.vent.w)*fog*(.36+.54*density));
}

fragment half4 material(Point i [[stage_in]], constant View& v [[buffer(1)]]) {
    float3 d = i.world-v.eye.xyz;
    float dist = length(d);
    float3 ray = d/dist, n = normalize(i.normal);
    float3 l = v.light.xyz, p = i.local;
    float m = i.paint.x;
    float light = saturate(dot(l,n));
    float edge = powr(1.-saturate(-dot(n,ray)),3.);
    float3 c = float3(.026,.038,.042)*(.53+.85*saturate(n.y)+1.8*light);
    float3 amber = float3(1.,.38,.088);
    float3 glint = float3(.44,.54,.56);
    float shine = powr(saturate(dot(reflect(ray,n),l)),22.);
    float failure = smoothstep(.05,.97,v.storm.w*1.42-.014*dist);
    if (m==9.) {
        float2 q = p.xz;
        float t = v.eye.w;
        float wave = noise(q*float2(1.7,6.4)+float2(t*.72,-t*2.1));
        float ripple = noise(q*float2(2.2,16.)-float2(t*.91,t*1.4));
        float3 surface = normalize(n+float3(wave-.5,0,ripple-.5)*.48);
        float f = powr(1.-saturate(dot(-ray,surface)),3.);
        float shine = powr(saturate(dot(reflect(ray,surface),l)),22.);
        c = mix(float3(.025,.075,.083),float3(.36,.50,.52),f*.77+wave*.17);
        c += float3(1.,.78,.53)*shine+smoothstep(.76,.96,ripple)*.15;
    } else if (m==8.) {
        c = float3(1.15,1.42,1.51)*(1.-.985*failure);
    } else if (m==2.) {
        c = amber*(3.7-3.28*failure);
    } else if (m>=3. && m<=5.) {
        float rim = powr(edge,.59);
        float weave = .89 + .13*noise((p.xy+p.z*.53)*113.);
        float top = saturate(.5+.5*n.y);
        float3 cloth = m==3. ? float3(.022,.026,.031) : (m==5. ? float3(.67,.65,.46) : float3(.83,.321,.026));
        float fold = .88+.12*noise((p.yx+p.z*.43)*float2(72.,13.));
        c = cloth*(.52+top*.43+light*.58)*weave*fold + float3(.68,.66,.54)*rim*(.27+light*.84);
    } else if (m==1. || m==6.) {
        float top = max(0.,n.y);
        float2 q = float2(p.x, top>0. ? p.z : p.y);
        float rust = noise(q*float2(12.,5.));
        float grit = noise(q*104.);
        float wet = smoothstep(.24,.71,rust+grit*.17);
        float3 base = mix(float3(.065,.079,.084),float3(.112,.125,.123),rust);
        c = base*(.24+top*(1.+grit*.46)) + glint*(.4+wet*.95)*shine;
        float spread = i.world.x/(.76+dist*.035);
        float sky = exp(-.5*spread*spread);
        c += top*(.10+sky*.43)*glint*wet;
        float damp = noise(q*float2(76.,42.));
        float strips = smoothstep(.48,.98,noise(q*float2(2.5,31.)));
        c += glint*(damp*.13+strips*.085)*(.5+.5*top);
        c += amber*max(0.,.26-abs(p.x-i.extent.x+.083))*exp(-abs(p.z)*7.)*top;
        c *= 1.-.82*exp(-3.*i.world.x*i.world.x-.37*abs(i.world.z+.30));
        if (m==6.) {
            c = float3(.034,.047,.054)+glint*(.18*edge + .39*top*wet + .82*shine);
            float marking = step(i.extent.x-.39,abs(p.x))*step(.5,i.extent.x);
            c += marking*amber*(.18+grit*.32);
        }
    } else if (m==7.) {
        float2 q = float2(abs(n.x)>.5 ? p.z : p.x,p.y);
        float2 id = floor(q*float2(2.7,1.1));
        float2 cell = fract(q*float2(2.7,1.1));
        float stain = noise(q*float2(5.4,.36));
        c *= .8 + .55*stain;
        c += glint*(shine*.35 + edge*.099);
        c *= .68+.32*smoothstep(.01,.11,cell.x);
        if (cell.x>.21 && cell.x<.62 && cell.y>.52 && cell.y<.71 && hash(id+4.)>.952)
            c += amber*(.4+hash(id))*(1.-failure);
    } else {
        c += glint*(.077*edge + shine*.75);
    }
    if (v.size.z > 0. && m != 2.) {
        float3 sweep = v.forward.xyz + v.right.xyz*(.5*v.size.w) - v.up.xyz*.29;
        float alignment = saturate(dot(ray,normalize(sweep)));
        float light = powr(alignment,18.)*exp(-.075*dist);
        c += float3(1.,.28,.075)*light*v.size.z*(.15+.64*saturate(-dot(ray,n)));
    }
    c *= 1.-.43*failure;
    c += glint*v.storm.z*(.18+.37*max(0.,n.y));
    float mist = 1.-exp(-.027*max(0.,dist-5.));
    c = mix(c*i.paint.y,haze(ray,v)*.76,mist) + beam(ray,v)*mist;
    // At the streaming boundary the fog must converge to the actual sky,
    // including the machinery. A flat fog colour would cut holes in the disc.
    if (dist>27.) c = mix(c,skyColor(ray,v),smoothstep(27.,80.,dist));
    return half4(half3(steam(c,ray,dist,v)),1);
}

float3 skyColor(float3 ray, constant View& v) {
    // Match the long clock wrap without a visible jump in the cloud field.
    float t = v.eye.w*(2.*PI/4096.), phase = v.forward.w;
    float3 light = v.light.xyz;
    float3 axis = normalize(cross(float3(0,1,0),light));
    float2 q = float2(dot(ray,axis),dot(ray,cross(light,axis)))/max(.1,dot(ray,light));
    float2 plane = ray.xy+ray.z*float2(.81,-.32);
    float2 drift = float2(41.72*sin(t),phase + 41.72*(1.-cos(t)));
    float smoke = cloud(plane*float2(3.4,6.2)+drift);
    float wisps = cloud(plane*float2(8.5,21.)+drift*2.12);
    float d = length(q), a = atan2(q.y,q.x);
    float fog = smoothstep(.25,.84,smoke*.78+wisps*.32);
    float3 c = haze(ray,v)*(.52+fog*.95);
    if (dot(ray,light) <= .12) return c;
    float3 ivory = float3(1.,.856,.59);
    c += ivory*.76*exp(-4.4*d)*(1.27-fog*.6);
    // A slow machine partially eclipses the sky. Its concentric shutters
    // turn in opposite directions around a suspended hot core.
    float r = d/(.197+.029*v.light.w);
    float rim = abs(r-1.);
    float ring = 1.-smoothstep(.019,.03,rim);
    float tooth = fract(a*28./PI+v.eye.w*(381./4096.));
    float tooth2 = fract(a*52./PI-v.eye.w*(860./4096.));
    float louver = .5+.5*cos(a*28.+t*378.);
    float body = 1.-smoothstep(.92,.935,r);
    float halo = exp(-rim*19.);
    float3 metal = float3(.045,.067,.073)*(1.+noise(q*93.)*.46);
    metal += float3(.116,.057,.024)*exp(-abs(r-.58)*28.)*(1.-tooth);
    metal += float3(.02,.033,.033)*(louver+step(.15,tooth2))*step(.65,r);
    c = mix(c,metal,body);
    c += ivory*(halo*.86+ring*2.26);
    if (r>.81 && r<.99 && tooth<.27) c *= .19;
    if (r>1.07 && r<1.10 && tooth2<.83) c *= .42;
    if (r>.55 && r<.571 && tooth2<.62) c += ivory*1.25;
    float iris = length(q - float2(.024*sin(phase+t*385.),.009*cos(t*476.)));
    c += float3(1.62,.41,.041)*exp(-iris*68.);
    c += ivory*(1.-smoothstep(.009,.013,iris))*2.;
    c = mix(c, haze(ray,v), (.14+.61*smoothstep(.48,.85,fog))*exp(-d*1.2));
    return c + beam(ray,v);
}

fragment half4 sky(float4 p [[position]], constant View& v [[buffer(1)]]) {
    float2 xy = (p.xy/v.size.xy-.5)*float2(2.,-2.);
    float3 ray = normalize(v.forward.xyz + v.right.xyz*(xy.x/v.right.w) + v.up.xyz*(xy.y/v.up.w));
    return half4(half3(steam(skyColor(ray,v),ray,100.,v)),1);
}

fragment half4 lens(float4 p [[position]], constant View& v [[buffer(1)]],
                    texture2d<half> image [[texture(0)]]) {
    constexpr sampler filtered(filter::linear, address::clamp_to_edge);
    float2 size = float2(image.get_width(),image.get_height());
    float2 uv = p.xy/size;
    float3 c = float3(image.sample(filtered,uv).rgb);
    float3 bloom = 0.;
    for(int j=0;j<12;++j) {
        float a = float(j)*2.4;
        float2 offset = float2(cos(a),sin(a))*(1.+float(j)*1.37)/size.y;
        bloom += max(float3(0.),float3(image.sample(filtered,uv+offset).rgb)-.61);
    }
    c += bloom*.038;
    float2 f = (uv-.5)*float2(size.x/size.y,1.);
    // Project gravity into the lens. Fade the streaks when looking
    // straight along the rain, where the projected direction vanishes.
    float3 g = float3(v.storm.x,-1.,0.);
    float2 down = float2(dot(g,v.right.xyz),-dot(g,v.up.xyz));
    float strength = saturate(length(down));
    down /= max(.01,length(down));
    float2 rain = float2(dot(f,float2(down.y,-down.x)),dot(f,down));
    for(int layer=0;layer<2;layer++) {
        float k = float(layer);
        float2 q = rain*float2(94.-k*36.,13.-k*5.);
        q.y -= v.eye.w*(24.-k*6.);
        float2 cell = floor(q);
        float r = hash(cell+8.);
        float2 drop = abs(fract(q)-float2(.23+.54*r,.5));
        float streak = saturate(1.-drop.x*10.)*saturate(1.-drop.y*3.6);
        c += float3(.53,.63,.66)*streak*step(.73,r)*.34*v.storm.y*strength;
    }
    c += v.storm.z*float3(.14,.18,.23)*(c+.22);
    float vignette = 1.-.46*smoothstep(.25,1.12,length(f));
    c = c*(1.17/(1.+.39*c))*vignette;
    c += (hash(p.xy+floor(v.eye.w*24.))-.5)*.019;
    return half4(half3(saturate(c)),1);
}
"""#
