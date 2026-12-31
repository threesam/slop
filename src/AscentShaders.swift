let ascentShaderSource = #"""
#include <metal_stdlib>
using namespace metal;
struct View { float4 eye, right, up, forward, light, size, storm, vent, district, orbit, descent, ground; };
struct Solid { float4 center, x, y, z, surface; };
struct Point {
    float4 pos [[position]];
    float3 world, local, normal;
    float3 extent [[flat]];
    float2 paint [[flat]];
    float part [[flat]];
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
    if (s.y.w == 2.) {
        float a = (float(id/6)+uv.x)*(PI/3.);
        float b = (float(id/6)+.5)*(PI/3.);
        float f = uv.y;
        float radius = mix(1.,.12,f);
        p = float3(cos(a)*radius,2.*f-1.,sin(a)*radius);
        n = normalize(float3(cos(b),.44,sin(b)));
    } else if (s.y.w == 0.) {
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
    o.part = s.surface.w;
    o.local = p*s.surface.xyz;
    return o;
}

float3 haze(float3 ray, constant View& v) {
    float scatter = powr(saturate(dot(ray,v.light.xyz)),11.);
    float3 mist = mix(float3(.235,.303,.318),float3(.32,.443,.389),v.district.x);
    mist = mix(mist,float3(.37,.345,.41),v.district.y);
    mist = mix(mist,float3(.397,.286,.235),v.district.z);
    mist = mix(mist,float3(.085,.134,.14),v.district.w);
    float3 sun = mix(float3(.83,.78,.63),float3(1.25,.67,.34),v.district.y);
    return mix(mist,sun,scatter*(1.-v.district.w));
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
    // Open ground (1) runs up to the first stair and the hill (2) starts there.
    // Three is a piece of that ground cut at the line.
    if (i.part==2. && i.world.z<v.ground.w) discard_fragment();
    if (i.part==3. && i.world.z>v.ground.w) discard_fragment();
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
    if (m==20. || m==22.) {
        float2 uv = float2(abs(n.x)>.6 ? p.z:p.x,abs(n.y)>.6 ? p.z:p.y);
        float grid = max(step(.964,fract(uv.x*6.)),step(.974,fract(uv.y*4.)));
        float dust = noise(uv*121.);
        float3 plate = m==20. ? float3(.24,.30,.34) : float3(.024,.071,.22);
        c = plate*(.42+.84*light+.27*dust)+float3(.24,.45,.78)*(edge*.41+shine*1.52);
        c += grid*(m==22. ? .20:.034);
        if (m==20. && n.y>.8) c += float3(.027,.065,.12)*smoothstep(.76,.81,abs(p.x));
    } else if (m==21.) {
        c = float3(.51,1.41,2.1);
    } else if (m==10.) {
        float2 bark = float2(p.x+p.z,p.y);
        float ridges = noise(bark*float2(26.,1.8))+.32*noise(bark*float2(86.,13.));
        c = mix(float3(.04,.027,.023),float3(.22,.147,.093),ridges);
        c *= .43+.84*light+.36*edge;
        c += float3(.055,.063,.018)*smoothstep(.64,.82,noise(bark*4.));
    } else if (m==11.) {
        // Branches grow from the trunk outwards. Cut a jagged skirt out
        // of each tier, leaving negative space between the needle sprays.
        float f = p.y/i.extent.y;
        float a = atan2(p.z,p.x);
        float2 uv = p.xz/i.extent.xz;
        float twigs = noise(uv*29.)*.47 + noise(uv*74.)*.32;
        float lobes = sin(11.*a+p.y*.31)+sin(21.*a-p.y*.4);
        if (f < -.96+.19*lobes+twigs*.86) discard_fragment();
        float crown = .55+.27*f+.14*lobes+.29*twigs;
        c = mix(float3(.014,.043,.041),float3(.092,.193,.113),saturate(crown));
        c *= (.45+1.1*light)*(.59+.61*twigs);
        c += float3(.34,.40,.19)*edge*light*.55;
    } else if (m==12. || m==13. || m==14. || m==15.) {
        float2 q = p.xz+p.y*float2(.28,.74);
        // Its many tiles are painted as one surface.
        float3 place = i.world+v.ground.xyz;
        if (i.part==1. || i.part==3.) q = place.xz+place.y*float2(.28,.74);
        float grain = noise(q*86.);
        float dirt = noise(q*2.17)*.65+noise(q*9.7)*.35;
        float wet = smoothstep(.23,.69,dirt+grain*.13);
        float3 base = float3(.089,.097,.105);
        if (m==12.) base = mix(float3(.078,.094,.044),float3(.14,.214,.086),dirt);
        if (m==13.) {
            float moss = smoothstep(.44,.77,dirt+abs(p.x/i.extent.x)*.19);
            base = mix(float3(.21,.196,.152),float3(.104,.163,.071),moss);
        }
        if (m==14.) base = float3(.27,.277,.276);
        c = base*(.48+.72*light+.31*saturate(n.y))*(.54+grain*.43+dirt*.35);
        c += wet*glint*(.34*shine+.20*edge);
        if (m==13. || m==14.) c *= 1.-.64*exp(-3.*i.world.x*i.world.x-.83*abs(i.world.z));
    } else if (m>=16. && m<=19.) {
        float2 q = float2(abs(n.x)>.5 ? p.z:p.x,p.y);
        float2 brick = q*float2(2.44,5.7);
        brick.x += .5*floor(brick.y);
        float mortar = step(.086,fract(brick.x))*step(.11,fract(brick.y));
        c = mix(float3(.078,.057,.049),float3(.31,.133,.072),mortar*(.55+.48*hash(floor(brick))));
        c *= .4+.91*light+.41*saturate(n.y);
        if (m==16.) c = float3(.31,.32,.294)*(.56+.27*fract(q.y*5.))*(.6+.88*light);
        if (m==19.) {
            float2 cell = q/float2(1.91,3.24);
            float2 window = abs(fract(cell)-.5);
            if (window.x < .31 && window.y < .29) {
                c = hash(floor(cell)+i.paint.y) < .29 ? float3(1.27,.59,.172):float3(.035,.063,.081);
                if (window.x < .025 || window.y < .014) c *= .16;
            }
        }
        if (m==18.) {
            float r = noise(q*float2(1.14,.42));
            c = mix(float3(.015,.042,.051),float3(.161,.31,.37),r);
            c += glint*(.36*edge+.83*shine) + amber*(.72*step(.927,fract(p.y*1.25)));
        }
    } else if (m==9.) {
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
    } else if (m==24.) {
        float strand = noise(float2(370.*(p.x+p.z),p.y*19.));
        float3 strawberry = mix(float3(.52,.174,.071),float3(1.04,.64,.32),strand);
        c = strawberry*(.72+.48*light+.14*n.y) + float3(.98,.74,.45)*(.32*edge+.61*shine);
    } else if (m==25.) {
        c = float3(.59,.305,.18)*(.44+.66*light+.16*n.y)+float3(.23,.128,.063)*edge;
    } else if (m==23.) {
        // The thin leather edges catch much less sky than the oilskin.
        float grain = noise((p.xy+p.z*.47)*358.);
        float rim = powr(edge,1.7);
        float3 glove = float3(.057,.064,.073)*(.69+grain*.37+light*.66+.33*n.y);
        c = glove + float3(.40,.43,.44)*rim*(.13+.43*light) + .12*shine;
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
    c *= 1.-.43*failure;
    c += glint*v.storm.z*(.18+.37*max(0.,n.y));
    float mist = 1.-exp(-.027*max(0.,dist-5.));
    float3 fogColor = mix(haze(ray,v)*.76,float3(.042,.077,.125),v.orbit.x);
    c = mix(c*i.paint.y,fogColor,mist*(1.-.84*v.orbit.x));
    // Resolve premultiplied coverage with MSAA. This also fades the far
    // boundary without shading the planet for every overlapping branch.
    float coverage = 1.-smoothstep(27.,80.+v.orbit.w*52.,dist);
    return half4(half3(steam(c,ray,dist,v)*coverage),half(coverage));
}

float3 groundSky(float3 ray, constant View& v) {
    // Match the long clock wrap without a visible jump in the cloud field.
    float t = v.eye.w*(2.*PI/4096.), phase = v.forward.w;
    float3 light = v.light.xyz;
    float3 axis = normalize(cross(float3(0,1,0),light));
    float2 q = float2(dot(ray,axis),dot(ray,cross(light,axis)))/max(.1,dot(ray,light));
    float2 plane = ray.xy+ray.z*float2(.81,-.32);
    float2 drift = float2(41.72*sin(t),phase + 41.72*(1.-cos(t)));
    float smoke = cloud(plane*float2(3.4,6.2)+drift);
    float wisps = cloud(plane*float2(8.5,21.)+drift*2.12);
    float d = length(q);
    float fog = smoothstep(.25,.84,smoke*.78+wisps*.32);
    float3 c = haze(ray,v)*(.52+fog*.95);
    if (dot(ray,light) <= .12) return c;
    float3 ivory = float3(1.,.856,.59);
    c += ivory*.76*exp(-4.4*d)*(1.27-fog*.6);
    c += ivory*(.8+1.6*v.district.x)*exp(-d*19.)*(1.-v.district.w);
    return c;
}

// Three projections keep the star field attached to the sky through a
// full turn and the steep pitch into the cloud layer.
float stars(float2 uv, float frequency) {
    float2 cell = floor(uv*frequency);
    float r = hash(cell);
    float2 point = fract(uv*frequency)-float2(.18+.62*hash(cell+11.),.24+.53*hash(cell+23.));
    float d = dot(point,point);
    return step(.961,r)*(.15+.88*hash(cell+78.))*exp(-155.*d);
}

float3 orbitalSky(float3 ray, constant View& v) {
    float h = max(1.,v.orbit.y);
    float phase = v.forward.w;
    float3 sun = normalize(float3(.45,.054,.91));
    float along = saturate(dot(ray,sun));
    float3 weight = powr(abs(ray),float3(5.));
    float lights = stars(ray.yz,87.)*weight.x+stars(ray.xz,112.)*weight.y+stars(ray.xy,98.)*weight.z;
    float2 band = ray.xy+ray.z*float2(.29,.74);
    float milk = cloud(band*2.61+phase)*exp(-3.82*abs(ray.y-.31*ray.x-.25*ray.z));
    float3 space = float3(.002,.005,.018)+float3(.065,.062,.139)*milk;
    space += float3(.72,.87,1.28)*lights + float3(.78,.46,.29)*powr(along,420.);
    // Ray/sphere intersection. At launch the curved horizon is below
    // the track. It comes up to eye level as we lose altitude.
    float rad = 38000., height = rad+h;
    float edge = sqrt(h*(2.*rad+h))/height;
    float limb = ray.y+edge;
    float sunset = powr(along,7.);
    float3 rim = mix(float3(.063,.46,1.21),float3(1.48,.60,.17),sunset);
    space += rim*(.38*exp(-abs(limb)*16.)+1.17*exp(-abs(limb)*137.));
    float disc = height*height*(ray.y*ray.y-edge*edge);
    if (limb>=0.) return space;
    float travel = h*(2.*rad+h)/max(1.,-ray.y*height+sqrt(max(0.,disc)));
    float2 position = ray.xz*travel;
    float glide = v.descent.x;
    position.y += glide*13.;
    float2 land = position*.00162+float2(phase*3.,phase);
    float ground = cloud(land+1.44*noise(land*1.38));
    float islands = smoothstep(.46,.527,ground);
    float3 ocean = mix(float3(.012,.054,.149),float3(.036,.233,.323),ground);
    float3 terrain = mix(float3(.05,.16,.115),float3(.45,.341,.182),smoothstep(.51,.82,ground));
    float3 earth = mix(ocean,terrain,islands);
    float inland = 1.-smoothstep(160.,570.,h);
    float2 valley = position*.036+phase*.16;
    float woods = cloud(valley);
    float canopy = noise(valley*10.)*.65+noise(valley*23.)*.35;
    float river = abs(valley.x+3.7*sin(valley.y*.48)+1.5*sin(valley.y*1.33)-6.1);
    float3 forest = float3(.014,.046,.034)+float3(.26,.33,.112)*woods*canopy;
    forest += float3(.12,.21,.24)*(1.-smoothstep(.095,.24,river))*smoothstep(85.,232.,h);
    earth = mix(earth,forest,inland);
    float2 uv = position*.0025+float2(glide*.008,phase);
    uv += .39*noise(uv*1.53);
    float clouds = cloud(uv*2.9)+.14*(noise(uv*18.)-.5);
    float fog = smoothstep(.40,.73,clouds);
    float3 tops = mix(float3(.28,.37,.52),float3(1.19,1.14,1.02),fog);
    earth = mix(earth,tops,smoothstep(.48,.69,clouds)*smoothstep(360.,660.,h));
    earth += float3(.028,.106,.215)*exp(-2.4*abs(limb));
    earth += rim*(.54*exp(-abs(limb)*12.)+.89*exp(-abs(limb)*107.));
    return mix(earth,space,smoothstep(-.006,0.,limb));
}

float3 skyColor(float3 ray, constant View& v) {
    float orbit = v.orbit.x;
    if (orbit<=0. && v.orbit.w<=0.) return groundSky(ray,v);
    float3 sky = orbitalSky(ray,v);
    float h = v.orbit.y;
    if (orbit<1.) {
        float local = (1.-smoothstep(-.39,.05,ray.y))*v.orbit.w;
        sky = mix(groundSky(ray,v),sky,mix(orbit,1.,local));
    }
    // Fly through two layers of billowing cloud. Their angular scale
    // expands on approach and clears to reveal the woods below.
    if (v.orbit.w > 0. && h<1040. && h>95.) {
        float2 q = ray.xz/(.38+abs(ray.y));
        float density = 0.;
        for (int layer=0;layer<2;layer++) {
            float alt = layer==0 ? 590. : 265.;
            float dist = (h-alt)/(layer==0 ? 310. : 152.);
            float2 sheet = q*(.7+2.9*abs(dist))+float2(v.descent.w,v.descent.x*.23);
            float cover = cloud(sheet+float(layer)*12.);
            density += smoothstep(.015,.85,cover)*exp(-dist*dist*2.9);
        }
        float3 mist = mix(float3(.404,.526,.656),float3(1.22,1.12,.98),density);
        sky = mix(sky,mist,saturate(density*1.23));
    }
    return sky;
}

fragment half4 lens(float4 p [[position]], constant View& v [[buffer(1)]],
                    texture2d<half> image [[texture(0)]]) {
    constexpr sampler filtered(filter::linear, address::clamp_to_edge);
    float2 size = float2(image.get_width(),image.get_height());
    float2 uv = p.xy/size;
    float4 scene = float4(image.sample(filtered,uv));
    float3 c = scene.rgb;
    if (scene.a < 1.) {
        float2 xy = (uv-.5)*float2(2.,-2.);
        float3 ray = normalize(v.forward.xyz + v.right.xyz*(xy.x/v.right.w) + v.up.xyz*(xy.y/v.up.w));
        c += (1.-scene.a)*steam(skyColor(ray,v),ray,100.,v);
    }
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
    // Windward heat at the edge of the lens, with a cool, open centre.
    if (v.orbit.z>0.) {
        float a = atan2(f.y,f.x), r = length(f*float2(.82,1.));
        float t = v.descent.x;
        float fire = noise(float2(sin(a)*24.+cos(a)*35.,r*12.-t*10.));
        float flare = v.orbit.z*smoothstep(.28,.83,r+fire*.21);
        c += float3(1.36,.258,.031)*flare*(.38+.92*fire);
    }
    c += v.storm.z*float3(.14,.18,.23)*(c+.22);
    float vignette = 1.-.46*smoothstep(.25,1.12,length(f));
    c = c*(1.17/(1.+.39*c))*vignette;
    c += (hash(p.xy+floor(v.eye.w*24.))-.5)*.019;
    return half4(half3(saturate(c)),1);
}
"""#
