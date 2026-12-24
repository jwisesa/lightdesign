/// MSL source, compiled at runtime. Struct layouts must match the Swift ones in Renderer.swift.
enum Shaders {
    /// Shared with the path tracer: Light, Net, Aperture and the functions on them.
    static let common = """
    struct Light { float4x4 shadowVP; float4 pos; float4 dir; float4 intensity; float4 params; float4 shadow; float4 iesR; float4 iesU; };   // shadow.z: cos^n exponent, 0 = default. intensity.w: haze sigma (0 for the sun)
    // iesR: xyz right, w atlas slice (-1 = no IES). iesU: xyz up, w 1 = axisymmetric. Frame: see IES.swift
    // pos.w: 1 = panel, 2 = sun (intensity is lux; params.y: 1 = through apertures only, params.z: their count). dir.w: cos(cut). params: half beam rad, panel w, panel h, shadow slice (-1 none). shadow: source size m, tan(half fov)

    struct Net { float4 centre; float4 n; float4 u; float4 v; };   // centre.w: transmission; n.w: 0 a grip, else a wall's group; u, v: unit axes, w the half size. Count in Light.shadow.w
    constant bool hasNets [[function_constant(5)]];   // a second pipeline, so frames without nets pay nothing
    struct Aperture { float4 origin; float4 u; float4 v; };   // a rectangle on the room box that lets the sun in
    // 1 if the ray from p toward the sun leaves through an aperture. CPU twin: Room.sunlit
    static float sunGate(float3 p, float3 d, int count, constant Aperture* holes) {
        for (int i = 0; i < count; i++) {
            float3 u = holes[i].u.xyz, v = holes[i].v.xyz, n = cross(u, v);
            float along = dot(n, d);
            if (abs(along) < 1e-9) continue;
            float t = dot(holes[i].origin.xyz - p, n) / along;
            if (t <= 1e-4) continue;
            float3 q = p + d * t - holes[i].origin.xyz;
            float x = dot(q, u) / dot(u, u), y = dot(q, v) / dot(v, v);
            if (x >= 0 && x <= 1 && y >= 0 && y <= 1) return 1;
        }
        return 0;
    }
    // I(w) / I0 of a spot or panel at cosT from its axis. Shared by surfaces and haze.
    static float intensityToward(constant Light& l, float cosT) {
        if (l.shadow.z > 0) return pow(max(cosT, 0.0), l.shadow.z);
        if (l.pos.w > 0.5) return max(cosT, 0.0);
        if (cosT < l.dir.w) return 0;
        float t = acos(clamp(cosT, -1.0, 1.0)) / l.params.x;
        return exp(-0.69314718 * t * t);
    }

    // Measured web (IES.swift): 180 azimuths (2 degrees, wrapping) x 181 polar angles, relative to the peak. fromLight: unit, light to point.
    constexpr sampler iesSampler(filter::linear, s_address::repeat, t_address::clamp_to_edge, coord::normalized);
    static float iesIntensity(constant Light& l, float3 fromLight, texture2d_array<float> ies) {
        if (l.iesR.w < 0) return intensityToward(l, dot(l.dir.xyz, fromLight));
        float theta = acos(clamp(dot(l.dir.xyz, fromLight), -1.0, 1.0)) * 57.29577951;
        float u = 0.5 / 180;
        if (l.iesU.w < 0.5) {
            float phi = atan2(dot(fromLight, l.iesU.xyz), dot(fromLight, l.iesR.xyz)) * 57.29577951;
            u = (phi < 0 ? phi + 360 : phi) / 360 + 0.5 / 180;
        }
        return ies.sample(iesSampler, float2(u, (theta + 0.5) / 181), uint(l.iesR.w)).r;
    }

    // GGX with Smith G and Schlick Fresnel, times N·L.
    static float ggx(float3 n, float3 v, float3 w, float alpha, float f0) {
        float nl = dot(n, w), nv = max(dot(n, v), 1e-3);
        if (nl <= 0) return 0;
        float3 h = normalize(v + w);
        float a2 = alpha * alpha, nh = saturate(dot(n, h));
        float k = nh * nh * (a2 - 1) + 1;
        float D = a2 / (M_PI_F * k * k);
        float g1l = 2 * nl / (nl + sqrt(a2 + (1 - a2) * nl * nl)), g1v = 2 * nv / (nv + sqrt(a2 + (1 - a2) * nv * nv));
        float F = f0 + (1 - f0) * pow(1 - saturate(dot(v, h)), 5.0);
        return D * F * g1l * g1v / (4 * nv);
    }

    // Flags, boards, frames, nets and barn doors hold light back here, not in the shadow maps: a map has a near plane and
    // there are only 8. centre.w is the fraction that goes straight on. The source (panel face, or a square as wide as a
    // spot's opening) is projected from p onto the grip's plane and its overlap with the grip taken, so a flag half across a
    // softbox takes half of it. CPU twin: Occluders.passed
    // ponytail: grips multiply, so two flags side by side leak a little along the seam in a soft source's penumbra
    // Walls (Room.wallQuads) come last, sorted by group. Pieces of one group crossed the same way lie side by side and add up,
    // so no light gets through a corner or beside a door; those crossed going out and coming in again hide the same part, the larger counts.
    static float netFactor(constant Light& l, float3 p, constant Net* nets) {
        float t = 1, group = 0;
        float2 walls = 0;
        if (!hasNets) return t;
        int count = int(l.shadow.w);
        float3 axis = l.dir.xyz, ray = l.pos.w > 1.5 ? -axis * length(l.pos.xyz - p) : l.pos.xyz - p;
        float3 right = normalize(cross(axis, abs(axis.y) > 0.99 ? float3(0, 0, 1) : float3(0, 1, 0))), up = cross(right, axis);
        bool panel = l.pos.w > 0.5 && l.pos.w < 1.5;
        right *= panel ? l.params.y : l.shadow.x;
        up *= panel ? l.params.z : l.shadow.x;
        for (int i = 0; i < count; i++) {
            float3 n = nets[i].n.xyz, c = nets[i].centre.xyz - p;
            float rn = dot(ray, n), s = dot(c, n) / rn;
            if (!(s > 1e-4 && s < 1)) continue;   // also a ray along the plane
            float3 h = ray * s - c, a = right - ray * (dot(right, n) / rn), b = up - ray * (dot(up, n) / rn);
            float3 u = nets[i].u.xyz, v = nets[i].v.xyz;
            float2 at = float2(dot(h, u), dot(h, v)), half_ = float2(nets[i].u.w, nets[i].v.w);
            float2 w = max(s * float2(abs(dot(a, u)) + abs(dot(b, u)), abs(dot(a, v)) + abs(dot(b, v))), 0.002);
            float2 cover = saturate((min(at + w / 2, half_) - max(at - w / 2, -half_)) / w);
            float held = (1 - nets[i].centre.w) * cover.x * cover.y;
            if (nets[i].n.w != group) { t *= 1 - min(max(walls.x, walls.y) * 1.0001, 1.0); walls = 0; group = nets[i].n.w; }
            if (group == 0) t *= 1 - held; else walls[rn > 0 ? 0 : 1] += held;
        }
        return t * (1 - min(max(walls.x, walls.y) * 1.0001, 1.0));
    }

    """

    static let source = "#include <metal_stdlib>\nusing namespace metal;\n" + common + "\n" + rest

    private static let rest = """

    struct Frame { float4x4 view; float4x4 viewProj; float4 eye; float4 info; float4 sky; float4 sh[9]; float4 haze; };   // info: lightCount, thirdEye, exposure, open windows. sky: lux on level ground; w 1 = use sh (environment irradiance). haze: sigma 1/m, HG g, ambient cd/m2 per metre, march steps
    struct Item  { float4x4 model; float4x4 normal; float4 color; float4 info; float4 shade; float4 cube[6]; float4 glow; };  // info.x: 0 diffuse, 1 emissive, 2 overlay. shade: roughness (0 = matte), F0, wrap on, room face. glow: cd/m2 leaving a lit frame on top of what it reflects; w: surface map, 1 ARM (occlusion, roughness, metal), 2 specular
    constant bool hasScenery [[function_constant(6)]];   // open windows or environment sky fill; separate for the same reason
    constant bool hasHaze [[function_constant(7)]];
    constant bool cuts [[function_constant(8)]];   // may discard or thin its coverage; off, the GPU drops hidden pixels before shading them
    static float3 shIrradiance(constant float4* sh, float3 n) {
        float3 e = sh[0].rgb * 0.282095 + 0.488603 * (sh[1].rgb * n.y + sh[2].rgb * n.z + sh[3].rgb * n.x)
            + 1.092548 * (sh[4].rgb * n.x * n.y + sh[5].rgb * n.y * n.z + sh[7].rgb * n.x * n.z)
            + sh[6].rgb * (0.315392 * (3 * n.z * n.z - 1)) + sh[8].rgb * (0.546274 * (n.x * n.x - n.y * n.y));
        return max(e, 0.0);
    }
    // centroid: a pixel an edge only touches is shaded where the triangle is, not where it would go on to
    struct VOut { float4 position [[position]]; float3 world [[centroid_perspective]]; float3 normal [[centroid_perspective]]; float3 indirect; float2 uv [[centroid_perspective]]; float3 tint;
                  // the same at the pixel centre, for derivatives: a pixel of the quad the triangle misses has no centroid, and what it holds there changes from run to run
                  float3 worldC; float2 uvC; };
    // Item.info: y 1 per-vertex bounce / 2 ambient cube, z 1 textured / 2 textured with opacity, w has normal map
    constexpr sampler surfaceSampler(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));

    vertex VOut sceneVertex(uint vid [[vertex_id]], const device float3* pos [[buffer(0)]],
                            const device float3* nrm [[buffer(1)]], constant Frame& f [[buffer(2)]],
                            constant Item& it [[buffer(3)]], const device float3* ind [[buffer(5)]],
                            const device float2* uvs [[buffer(6)]], const device float3* colors [[buffer(4)]]) {
        VOut o;
        o.tint = it.color.w > 1.5 ? colors[vid] : float3(1);
        o.uv = o.uvC = it.info.z > 0.5 ? uvs[vid] : float2(0);
        o.indirect = it.info.y > 0.5 && it.info.y < 1.5 ? ind[vid] : float3(0);
        float4 w = it.model * float4(pos[vid], 1);
        o.world = o.worldC = w.xyz;
        o.normal = (it.normal * float4(nrm[vid], 0)).xyz;
        o.position = f.viewProj * w;
        return o;
    }

    // cube faces +x, -x, +y, -y, +z, -z, blended by the squared direction
    static float3 cubeLux(constant Item& it, float3 n) {
        float3 q = n * n;
        return q.x * it.cube[n.x > 0 ? 0 : 1].rgb + q.y * it.cube[n.y > 0 ? 2 : 3].rgb + q.z * it.cube[n.z > 0 ? 4 : 5].rgb;
    }

    // ---- Ambient occlusion (AmbientOcclusion.swift) ----
    // rgb: world normal, a: view depth, negative where the surface holds nothing back (room faces), 0 where nothing is
    fragment float4 surfaceFragment(VOut in [[stage_in]], constant Frame& f [[buffer(2)]], constant Item& it [[buffer(3)]],
                                    texture2d<float> albedo [[texture(1)]]) {
        float3 n = normalize(in.normal);
        float facing = dot(n, normalize(f.eye.xyz - in.world));
        if (it.info.z > 1.5 && albedo.sample(surfaceSampler, in.uv).a < 0.5) discard_fragment();
        if (it.info.z > 0.5 && it.shade.w < 0.5) { if (facing < 0) n = -n; }
        else if (facing < -0.05) discard_fragment();
        return float4(n, max(abs((f.view * float4(in.world, 1)).z), 1e-3) * it.glow.w);
    }

    struct AO { float4x4 view; float4 p; uint4 size; };   // p: half extents per metre of depth, radius m, parallel view
    static float3 aoPosition(float2 px, float depth, constant AO& u) {
        float2 ndc = px / float2(u.size.xy) * float2(2, -2) + float2(-1, 1);
        return float3(ndc * u.p.xy * (u.p.w > 0.5 ? 1.0 : depth), -depth);
    }
    kernel void aoTrace(uint2 id [[thread_position_in_grid]], constant AO& u [[buffer(0)]],
                        texture2d<float> surface [[texture(0)]], texture2d<float, access::write> out [[texture(1)]]) {
        float4 here = surface.read(id);
        float depth = abs(here.a);
        if (depth == 0) { out.write(float4(1, 1000, 0, 0), id); return; }
        float3 N = normalize((u.view * float4(here.rgb, 0)).xyz);
        float2 px = float2(id) + 0.5;
        float3 P = aoPosition(px, depth, u) + N * 0.004 * min(depth, 4.0);   // off its own surface, more so where a texel is wide
        float3 V = u.p.w > 0.5 ? float3(0, 0, 1) : normalize(-P);
        float reach = u.p.z / (u.p.x * (u.p.w > 0.5 ? 1.0 : depth)) * 0.5 * u.size.x;
        reach = min(reach, 0.25 * u.size.x);
        if (reach < 1.5) { out.write(float4(1, depth, 0, 0), id); return; }
        const int slices = 2, steps = 4;
        // a 4x4 pattern the blur averages out
        const float noise = float(((id.x & 3) * 4 + (id.y & 3) * 11 + ((id.x ^ id.y) & 3) * 5) & 15) / 16, jitter = float((id.x * 7 + id.y * 3) & 3) / 4 + 0.125;
        float seen = 0;
        for (int k = 0; k < slices; k++) {
            float phi = M_PI_F * (k + noise) / slices;
            float2 along = float2(cos(phi), sin(phi));
            float3 dir = float3(along.x, -along.y, 0);
            float3 ortho = dir - dot(dir, V) * V, axis = normalize(cross(dir, V));
            float3 flat_ = N - axis * dot(N, axis);
            float len = length(flat_), cosN = saturate(dot(flat_, V) / max(len, 1e-5));
            float tilt = sign(dot(ortho, flat_)) * acos(cosN);
            float lobe = 0;
            for (int side = 0; side < 2; side++) {
                float s = side ? 1 : -1;
                float open = cos(tilt + s * M_PI_F / 2), horizon = open;
                for (int i = 0; i < steps; i++) {
                    float t = (i + jitter) / steps;
                    float2 at = px + along * s * (t * t * reach + 1);
                    if (any(at < 0) || any(at >= float2(u.size.xy))) break;
                    float d = surface.read(uint2(at)).a;
                    if (d <= 0) continue;
                    float3 v = aoPosition(floor(at) + 0.5, d, u) - P;
                    float far = length(v);
                    float w = saturate(1 - far * far / (u.p.z * u.p.z));
                    horizon = max(horizon, mix(open, dot(v, V) / max(far, 1e-5), w));
                }
                float h = s * acos(clamp(horizon, -1.0, 1.0));
                h = tilt + clamp(h - tilt, -M_PI_F / 2, M_PI_F / 2);
                lobe += (cosN + 2 * h * sin(tilt) - cos(2 * h - tilt)) / 4;
            }
            seen += len * lobe;
        }
        out.write(float4(saturate(seen / slices), depth, 0, 0), id);
    }
    kernel void aoBlur(uint2 id [[thread_position_in_grid]], constant AO& u [[buffer(0)]],
                       texture2d<float> raw [[texture(0)]], texture2d<float, access::write> out [[texture(1)]]) {
        float2 here = raw.read(id).rg;
        float sum = 0, total = 0;
        for (int y = -2; y < 2; y++) for (int x = -2; x < 2; x++) {
            float2 s = raw.read(uint2(clamp(int2(id) + int2(x, y), int2(0), int2(u.size.xy) - 1))).rg;
            float w = 1 / (1 + 60 * abs(s.y - here.y) / here.y);
            w *= w;
            sum += s.x * w;
            total += w;
        }
        out.write(float4(sum / total, here.y, 0, 0), id);
    }
    // The four half-size texels around a full-size pixel, those at another depth left out.
    static float visibilityAt(float2 px, float depth, texture2d<float> map) {
        constexpr sampler near(coord::normalized, address::clamp_to_edge);
        float2 q = px * 0.5 - 0.5, t = fract(q), at = (floor(q) + 1) / float2(map.get_width(), map.get_height());
        float4 v = map.gather(near, at, int2(0), component::x), z = map.gather(near, at, int2(0), component::y);   // (0,1) (1,1) (1,0) (0,0)
        float4 w = float4(1 - t.x, t.x, t.x, 1 - t.x) * float4(t.y, t.y, 1 - t.y, 1 - t.y) + 1e-3;
        w /= 1 + 100 * abs(z - depth) / max(depth, 0.1);
        return dot(v, w) / dot(w, 1.0);
    }
    // Light still reaches a pale crevice off its own sides (Jimenez 2016, fit).
    static float3 openTo(float v, float3 albedo) {
        float3 a = 2.0404 * albedo - 0.3324, b = -4.7951 * albedo + 0.6417, c = 2.7552 * albedo + 0.6903;
        return max(float3(v), ((v * a + b) * v + c) * v);
    }
    // Share of an even surrounding light a glossy surface returns (Karis 2014, fit): F0 scale, bias.
    static float ambientGloss(float roughness, float nv, float f0) {
        float4 r = roughness * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
        float a = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
        return f0 * (-1.04 * a + r.z) + 1.04 * a + r.w;
    }

    // The 4x MSAA resolve by hand, in tile memory: a plain mean lets a sample of a white window swamp the three of dark hair
    // in front of it, and mixes their depths. Weighted by what the tone map leaves (Karis), with the nearest depth.
    struct TileColour { half4 c [[color(0)]]; };
    kernel void resolveTile(imageblock<TileColour, imageblock_layout_implicit> block, ushort2 at [[thread_position_in_threadgroup]],
                            constant float& exposure [[buffer(0)]]) {
        ushort n = block.get_num_colors(at);
        if (n < 2) return;
        float4 sum = 0;
        float total = 0, near = 65000;
        for (ushort i = 0; i < n; i++) {
            float4 c = float4(block.read(at, i, imageblock_data_rate::color).c);
            float w = popcount(block.get_color_coverage_mask(at, i)) / (1 + exposure * dot(max(c.rgb, 0.0), float3(0.2126, 0.7152, 0.0722)));
            sum += c * w;
            total += w;
            near = min(near, c.a);
        }
        sum /= total;
        sum.a = near;
        block.write({ half4(sum) }, at, 0xF);
    }

    vertex float4 shadowVertex(uint vid [[vertex_id]], const device float3* pos [[buffer(0)]],
                               constant float4x4& vp [[buffer(2)]], constant Item& it [[buffer(3)]]) {
        return vp * (it.model * float4(pos[vid], 1));
    }

    struct Cut { float4 position [[position]]; float2 uv; };
    vertex Cut cutoutVertex(uint vid [[vertex_id]], const device float3* pos [[buffer(0)]], constant float4x4& vp [[buffer(2)]],
                            constant Item& it [[buffer(3)]], const device float2* uvs [[buffer(6)]]) {
        return { vp * (it.model * float4(pos[vid], 1)), uvs[vid] };
    }
    fragment void cutoutFragment(Cut in [[stage_in]], texture2d<float> albedo [[texture(1)]]) {
        if (albedo.sample(surfaceSampler, in.uv).a < 0.5) discard_fragment();
    }

    // Tangent frame from screen derivatives, so meshes carry no tangents. Map is +Y up (OpenGL).
    static float3 mappedNormal(float3 n, float3 p, float2 uv, float3 m) {
        float3 dp1 = dfdx(p), dp2 = dfdy(p);
        float2 du1 = dfdx(uv), du2 = dfdy(uv);
        float3 a = cross(dp2, n), b = cross(n, dp1);
        float3 t = a * du1.x + b * du2.x;                 // +u
        float3 down = a * du1.y + b * du2.y;              // +v, towards the image bottom
        float len = max(dot(t, t), dot(down, down));
        if (len <= 0) return n;
        float k = rsqrt(len);
        return normalize(t * k * m.x - down * k * m.y + n * m.z);
    }

    static float2 shadowUV(float3 ndc) { return float2(ndc.x, -ndc.y) * 0.5 + 0.5; }
    static float linearDepth(float z) { return 0.25 * 60.0 / (60.0 - z * (60.0 - 0.25)); }   // near and far of ShadowMaps

    // PCSS. spin: rotation of the taps for this pixel, and which pixel of its quad it is. Pooled taps form one spiral, turned per quad. wrapN: N·L over the wrap width for skin, else 1.
    // pixel: width of a pixel at p, m; 0 in a compute pass. The four pixels of a quad pool their taps where the penumbra is wider than that.
    static float shadowFactor(constant Light& l, float3 p, float3 n, depth2d_array<float> maps, float2 spin, float wrapN, float pixel) {
        int slice = int(l.params.w);
        if (slice < 0) return 1;
        float dist = length(l.pos.xyz - p);
        // normal offset of about two texels against acne
        float3 o = p + n * (0.005 + dist * l.shadow.y * 4.0 / 2048.0);
        float4 c = l.shadowVP * float4(o, 1);
        if (c.w <= 0) return 1;
        float3 q = c.xyz / c.w;
        float2 uv = shadowUV(q);
        if (any(uv < 0) || any(uv > 1) || q.z > 1) return 1;
        // Receiver-plane bias: depth is affine in uv over a plane, so wide taps do not shadow their own surface.
        float3 t1 = normalize(cross(n, abs(n.y) > 0.9 ? float3(1, 0, 0) : float3(0, 1, 0))), t2 = cross(n, t1);
        float4 c1 = l.shadowVP * float4(o + t1 * 0.01, 1), c2 = l.shadowVP * float4(o + t2 * 0.01, 1);
        float3 d1 = c1.xyz / c1.w - q, d2 = c2.xyz / c2.w - q;
        float2 u1 = float2(d1.x, -d1.y) * 0.5, u2 = float2(d2.x, -d2.y) * 0.5;
        float det = u1.x * u2.y - u1.y * u2.x;
        float2 grad = abs(det) > 1e-12 ? float2(d1.z * u2.y - d2.z * u1.y, d2.z * u1.x - d1.z * u2.x) / det : float2(0);
        // clamped, so the bias cannot unshadow distant blockers
        float limit = 0.05 * 0.25 / max(c.w * c.w, 0.01);   // 5 cm in depth

        constexpr sampler raw(coord::normalized, filter::nearest, address::clamp_to_edge);
        constexpr sampler cmp(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
        float perUV = 1.0 / (2.0 * l.shadow.y * c.w);   // metres at the receiver -> uv
        float search = max(2.0 / 2048.0, l.shadow.x * perUV);
        float blockers = 0, count = 0;
        bool shared = pixel > 0 && l.shadow.x > 8 * pixel;
        int looks = shared ? 4 : 16;
        // together the four draw one spiral
        float quadTurn = pixel > 0 ? quad_sum(spin.x) : 0, turn = shared ? quadTurn : spin.x, of = shared ? looks * 4 : looks;
        for (int i = 0; i < looks; i++) {
            float k = shared ? i * 4 + spin.y : i;
            float r = sqrt((k + 0.5) / of) * search, a = k * 2.39996323 + turn;
            float2 d = r * float2(cos(a), sin(a));
            float z = maps.sample(raw, uv + d, slice);
            if (z < q.z + clamp(dot(grad, d), -limit, limit)) { blockers += linearDepth(z); count += 1; }
        }
        float all = looks, most = 8;
        if (shared) {
            blockers = quad_sum(blockers);
            count = quad_sum(count);
            all = quad_sum(all);
            most = count == 0 ? 2 : 6;
            // Few hits: one strand of hair more or less would swing their average, and the shadow would jump there. Up to two more
            // blockers a sixth of the way up steady it (ASSUMED, by eye). None found still filters, for what the search missed.
            // A blocker right on the line to the lamp is the one that counts.
            float steady = 2 * saturate(1 - count / 4);
            if (steady > 0) {
                float z = maps.sample(raw, uv, slice);
                blockers += steady * (z < q.z ? linearDepth(z) : linearDepth(q.z) / 1.2);
                count += steady;
            }
        }
        // No disc tap hit: ask the centre, or a thin blocker between the taps leaves single pixels of its shadow fully lit.
        if (count == 0) {
            float z = maps.sample(raw, uv, slice);
            if (z >= q.z) return 1;
            blockers = linearDepth(z);
            count = 1;
        }
        float db = blockers / count, dr = linearDepth(q.z);
        float width = l.shadow.x * max(dr - db, 0.0) / db;      // penumbra on the receiver
        float radius = max(1.0 / 2048.0, 0.5 * width * perUV);
        float sum = 0;
        // every search tap blocked and the filter well inside the searched disc: umbra, skip the filter
        // 32 taps from an 8-texel radius up; small penumbrae need fewer (frame budget)
        bool pooled = pixel > 0 && width > 6 * pixel;
        int taps = count == all && radius < 0.7 * search ? 0 : int(clamp(radius * radius * 2048 * 2048 * 0.5, pooled ? min(most, 6.0) : 6.0, pooled ? most : 32.0));
        for (int i = 0; i < taps; i++) {
            float k = pooled ? i * 4 + spin.y : i;
            float r = sqrt((k + 0.5) / (pooled ? taps * 4 : taps)) * radius, a = k * 2.39996323 + (pooled ? quadTurn : spin.x);
            float2 d = r * float2(cos(a), sin(a));
            sum += maps.sample_compare(cmp, uv + d, slice, q.z + clamp(dot(grad, d), -limit, limit));
        }
        float lit = taps > 0 ? sum / taps : 0.0;
        if (pooled) lit = quad_sum(lit) / quad_sum(1.0);
        // Skin past the terminator is shadowed by itself (blocker within 3 cm, ASSUMED); the wrap lets that through.
        if (wrapN < 1 && dr - db < 0.03) lit = mix(1.0, lit, smoothstep(0.0, 1.0, wrapN));
        return lit;
    }

    // diffuse: irradiance (wrapped per channel for skin). specular: radiance.
    struct Lit { float3 diffuse; float3 specular; };

    // shade: roughness, F0, wrap on. o: where the shadow is looked up.
    static Lit lightSurface(constant Light& l, float3 p, float3 n, float3 v, float4 shade, float3 o, float3 on,
                            depth2d_array<float> maps, float2 spin, float pixel, constant Net* nets, constant Aperture* holes, texture2d_array<float> ies) {
        float3 axis = l.dir.xyz;
        float3 wrap = shade.z > 0.5 ? float3(0.08, 0.04, 0.02) : float3(0);   // ASSUMED subsurface widths, kept subtle
        float alpha = shade.x * shade.x;
        float3 diffuse = 0;
        float spec = 0;
        if (l.pos.w > 1.5) {   // parallel light: no falloff
            float3 w = -axis;
            diffuse = max((dot(n, w) + wrap) / (1 + wrap), 0.0) / (1 + wrap);
            if (alpha > 0) spec = ggx(n, v, w, alpha, shade.y);
        } else if (l.pos.w > 0.5) {
            // Lambertian rectangle as 4x4 point emitters
            float3 up = abs(axis.y) > 0.99 ? float3(0, 0, 1) : float3(0, 1, 0);
            float3 right = normalize(cross(axis, up));
            up = cross(right, axis);
            float3 to = l.pos.xyz - p;
            // behind the face, or no corner of it above this surface's horizon: nothing arrives
            if (l.iesR.w < 0 && dot(to, axis) >= 0) return { float3(0), float3(0) };
            if (dot(n, to) + (abs(dot(n, right)) * l.params.y + abs(dot(n, up)) * l.params.z) / 2 <= -wrap.x * (length(to) + l.params.y + l.params.z)) return { float3(0), float3(0) };
            float source = max(l.params.y, l.params.z) / 8;   // radius of one sub-emitter
            for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) {
                float3 sp = l.pos.xyz + right * ((i + 0.5) / 4 - 0.5) * l.params.y + up * ((j + 0.5) / 4 - 0.5) * l.params.z;
                float3 d = sp - p;
                float d2 = max(dot(d, d), 0.01);
                float3 w = d * rsqrt(max(dot(d, d), 1e-8));
                float k = iesIntensity(l, -w, ies) / d2;
                diffuse += max((dot(n, w) + wrap) / (1 + wrap), 0.0) / (1 + wrap) * k;
                if (alpha > 0 && alpha <= 0.1) spec += ggx(n, v, w, min(1.0, alpha + source / (2 * sqrt(d2))), shade.y) * k / 16;
            }
            diffuse /= 16;
            // a dull surface smears the source anyway: four points do
            if (alpha > 0.1) for (int i = 0; i < 4; i++) {
                float3 d = l.pos.xyz + right * ((i & 1) ? 0.25 : -0.25) * l.params.y + up * ((i & 2) ? 0.25 : -0.25) * l.params.z - p;
                float d2 = max(dot(d, d), 0.01);
                float3 w = d * rsqrt(max(dot(d, d), 1e-8));
                spec += ggx(n, v, w, min(1.0, alpha + source / sqrt(d2)), shade.y) * iesIntensity(l, -w, ies) / d2 / 4;
            }
        } else {
            float3 d = l.pos.xyz - p;
            float d2 = max(dot(d, d), 0.01);
            float3 w = normalize(d);
            float k = iesIntensity(l, -w, ies) / d2;
            diffuse = max((dot(n, w) + wrap) / (1 + wrap), 0.0) / (1 + wrap) * k;
            if (alpha > 0) spec = ggx(n, v, w, alpha, shade.y) * k;
        }
        if (max(diffuse.r, spec) <= 0) return { float3(0), float3(0) };
        float wrapN = shade.z > 0.5 ? saturate(dot(n, normalize(l.pos.xyz - p)) / 0.08) : 1.0;
        float s = shadowFactor(l, o, on, maps, spin, wrapN, pixel);
        if (s > 0) s *= netFactor(l, o, nets);
        if (s > 0 && l.pos.w > 1.5 && l.params.y > 0.5) s *= sunGate(p, -axis, int(l.params.z), holes);
        if (hasHaze && s > 0) s *= exp(-l.intensity.w * length(l.pos.xyz - p));   // haze between light and surface
        return { l.intensity.xyz * diffuse * s, l.intensity.xyz * spec * s };
    }

    static float3 illuminance(constant Light& l, float3 p, float3 n, depth2d_array<float> maps, constant Net* nets,
                              constant Aperture* holes, texture2d_array<float> ies) {
        return lightSurface(l, p, n, n, float4(0), p, n, maps, float2(0), 0, nets, holes, ies).diffuse;
    }

    struct Patch { float4 center; float4 normal; float4 du; float4 dv; };   // center.w: area

    // Direct lux on each patch, 2x2 points, with the same function the surfaces are shaded with.
    kernel void patchDirect(uint i [[thread_position_in_grid]], const device Patch* patches [[buffer(0)]],
                            device float3* out [[buffer(1)]], constant uint& count [[buffer(2)]],
                            constant Light* lights [[buffer(4)]], depth2d_array<float> maps [[texture(0)]],
                            constant Net* nets [[buffer(7)]], constant Aperture* holes [[buffer(8)]],
                            texture2d_array<float> ies [[texture(6)]]) {
        Patch q = patches[i];
        float3 e = 0;
        for (int k = 0; k < 4; k++) {
            float3 p = q.center.xyz + q.du.xyz * ((k & 1) ? 0.25 : -0.25) + q.dv.xyz * ((k & 2) ? 0.25 : -0.25);
            for (uint l = 0; l < count; l++) e += illuminance(lights[l], p, q.normal.xyz, maps, nets, holes, ies);
        }
        out[i] = e / 4;
    }

    static float bounceTerm(float3 x, float3 xn, float area, float3 p, float3 n) {
        float3 d = x - p;
        float r2 = max(dot(d, d), 1e-8);
        return max(dot(n, d), 0.0) * max(-dot(xn, d), 0.0) * area / (M_PI_F * r2 * r2);
    }

    struct Blocker { float4 centre; float4 du; float4 dv; };   // centre.w: fraction let through; du, dv: full edges
    static float through(Blocker o, float3 a, float3 b) {
        float3 n = cross(o.du.xyz, o.dv.xyz), d = b - a;
        float down = dot(n, d);
        if (abs(down) < 1e-9) return 1;
        float t = dot(n, o.centre.xyz - a) / down;
        if (t <= 0 || t >= 1) return 1;
        float3 q = a + d * t - o.centre.xyz;
        bool inside = abs(dot(q, o.du.xyz)) <= length_squared(o.du.xyz) / 2 && abs(dot(q, o.dv.xyz)) <= length_squared(o.dv.xyz) / 2;
        return inside ? o.centre.w : 1;
    }

    // Twin of Radiosity.gather. One SIMD group per vertex, its lanes splitting the patches: a thread per vertex
    // left most of the GPU idle (a few thousand vertices, each looping over every patch).
    kernel void gatherIndirect(uint tid [[thread_position_in_grid]], uint lane [[thread_index_in_simdgroup]],
                               uint width [[threads_per_simdgroup]], const device Patch* patches [[buffer(0)]],
                               device float3* out [[buffer(1)]], constant uint& count [[buffer(2)]],
                               const device float3* pos [[buffer(3)]], const device float3* nrm [[buffer(4)]],
                               constant Item& it [[buffer(5)]], const device float3* M [[buffer(6)]],
                               constant Blocker* blockers [[buffer(7)]], constant uint& blockerCount [[buffer(8)]]) {
        uint vid = tid / width;
        float3 p = (it.model * float4(pos[vid], 1)).xyz;
        float3 n = normalize((it.normal * float4(nrm[vid], 0)).xyz);
        float3 sum = 0;
        for (uint j = lane; j < count; j += width) {
            Patch q = patches[j];
            float3 d = q.center.xyz - p;
            float k = 0;
            if (dot(d, d) < 4 * q.center.w) {
                for (int a = 0; a < 4; a++) for (int b = 0; b < 4; b++) {
                    float3 x = q.center.xyz + q.du.xyz * ((a + 0.5) / 4 - 0.5) + q.dv.xyz * ((b + 0.5) / 4 - 0.5);
                    k += bounceTerm(x, q.normal.xyz, q.center.w / 16, p, n);
                }
            } else {
                k = bounceTerm(q.center.xyz, q.normal.xyz, q.center.w, p, n);
            }
            if (blockerCount > 0 && k > 0) {
                float seen = 0;
                for (int s = 0; s < 4; s++) {
                    float3 x = q.center.xyz + q.du.xyz * ((s & 1) ? 0.25 : -0.25) + q.dv.xyz * ((s & 2) ? 0.25 : -0.25);
                    float v = 1;
                    // 1 mm off both surfaces, so neither meets a blocker it lies against
                    for (uint o = 0; o < blockerCount && v > 0; o++) v *= through(blockers[o], p + n * 0.001, x + q.normal.xyz * 0.001);
                    seen += v;
                }
                k *= seen / 4;
            }
            sum += M[j] * k;
        }
        sum = simd_sum(sum);
        if (lane == 0) out[vid] = sum;
    }

    // The points `Mesh.smoothed` put between two vertices take the mean of theirs.
    kernel void gatherBetween(uint i [[thread_position_in_grid]], device float3* out [[buffer(1)]], const device uint2* ends [[buffer(0)]],
                              constant uint& first [[buffer(2)]]) {
        out[first + i] = (out[ends[i].x] + out[ends[i].y]) / 2;
    }

    // Monitor: rgb = luminance cd/m2, a = view depth in metres.
    // Third eye: rgb = exposed linear (overlays: display linear), a = 1 for overlays.
    struct FOut { float4 color [[color(0)]]; uint mask [[sample_mask, function_constant(cuts)]]; };

    fragment FOut sceneFragment(VOut in [[stage_in]], constant Frame& f [[buffer(2)]], constant Item& it [[buffer(3)]],
                                constant Light* lights [[buffer(4)]], depth2d_array<float> maps [[texture(0)]],
                                texture2d<float> albedoMap [[texture(1)]], texture2d<float> normalMap [[texture(2)]],
                                const device uint* indices [[buffer(7)]], const device float3* positions [[buffer(8)]],
                                const device float3* normals [[buffer(9)]], uint prim [[primitive_id]],
                                constant Net* nets [[buffer(10)]], constant Aperture* holes [[buffer(11)]],
                                texture2d_array<float> ies [[texture(6)]], texture2d<float> surfaceMap [[texture(3)]],
                                texture2d<float> open [[texture(4)]]
    #ifdef HAS_BARYCENTRIC
                                , float3 bary [[barycentric_coord]]
    #endif
                                ) {
        bool third = f.info.y > 0.5;
        float depth = -(f.view * float4(in.world, 1)).z;
        depth = abs(depth);
        uint mask = 0xF;   // 4x MSAA; alpha holds depth, so opacity becomes sample coverage
        if (it.info.x > 1.5) return { float4(it.color.rgb, third ? 1.0 : depth), mask };
        if (cuts && hasScenery && it.shade.w > 0.5) {   // a room face: cut the window openings
            for (int i = 0; i < int(f.info.w); i++) {
                float3 u = holes[i].u.xyz, h = holes[i].v.xyz, q = in.world - holes[i].origin.xyz;
                float x = dot(q, u) / dot(u, u), y = dot(q, h) / dot(h, h);
                if (abs(dot(q, normalize(cross(u, h)))) < 0.01 && x > 0 && x < 1 && y > 0 && y < 1) discard_fragment();
            }
        }
        float3 n = normalize(in.normal);
        float3 v = normalize(f.eye.xyz - in.world);
        float3 albedo = it.color.rgb * in.tint;
        float3 smoothN = n;
        gradient2d slope(dfdx(in.uvC), dfdy(in.uvC));
        // a room face, plain or with a texture, is not there from behind
        if (cuts && it.shade.w > 0.5 && dot(n, v) < -0.05) discard_fragment();
        if (it.info.z > 0.5) {
            float4 t = albedoMap.sample(surfaceSampler, in.uv, slope);
            albedo *= t.rgb;
            if (cuts && it.info.z > 1.5) {
                float dither = fract(52.9829189 * fract(dot(floor(in.position.xy), float2(0.06711056, 0.00583715))));
                mask = (1u << uint(clamp(t.a * 4 + dither, 0.0, 4.0))) - 1;
            }
            // two-sided: hair cards, and the inside of collars and cuffs
            if (dot(n, v) < (it.info.z > 1.5 ? 0.0 : -0.05)) { n = -n; smoothN = n; }
            if (it.info.w > 0.5) n = mappedNormal(n, in.worldC, in.uvC, normalMap.sample(surfaceSampler, in.uv, slope).xyz * 2 - 1);
        } else if (cuts && dot(n, v) < -0.05) {
            // Winding-independent back-face removal, so walls between the eye and the set disappear.
            discard_fragment();
        }
        float3 c, ambient = 1;   // ambient: how open the point is to light from all round
        if (it.info.x > 0.5) {
            c = albedo;   // emissive: colour x nits, times the picture on a translight
        } else {
            // Hanika, "Hacking the shadow terminator" (Ray Tracing Gems II): look the shadow up from the
            // smooth surface the vertex normals describe, not from the flat triangle. Only ever outwards.
            float3 origin = in.world;
    #ifdef HAS_BARYCENTRIC
            float side = dot(smoothN, (it.normal * float4(normals[indices[3 * prim]], 0)).xyz) < 0 ? -1.0 : 1.0;
            float3 moved = 0;
            for (int k = 0; k < 3; k++) {
                uint i = indices[3 * prim + k];
                float3 vp = (it.model * float4(positions[i], 1)).xyz;
                float3 vn = side * normalize((it.normal * float4(normals[i], 0)).xyz);
                moved += bary[k] * (in.world - min(dot(in.world - vp, vn), 0.0) * vn);
            }
            origin = moved;
    #endif
            // Head textures paint hair, brows and lashes on the skin material: no skin shine on dark texels.
            // ponytail: luminance mask (ASSUMED thresholds), so very dark skin loses shine too; a per-asset mask map if that matters
            float shine = it.shade.z > 0.5 && it.info.z > 0.5 ? smoothstep(0.04, 0.16, dot(albedo / max(it.color.rgb, 1e-3), float3(0.2126, 0.7152, 0.0722))) : 1.0;
            float4 shade = it.shade;
            float visible = visibilityAt(in.position.xy, depth, open);
            if (it.glow.w > 0.5) {   // as the path tracer reads them
                float4 s = surfaceMap.sample(surfaceSampler, in.uv, slope);
                if (it.glow.w < 1.5) {
                    shade.x = clamp(s.g, 0.12, 1.0);
                    shade.y = mix(0.04, dot(albedo, float3(0.2126, 0.7152, 0.0722)), s.b);
                    visible = min(visible, s.r);
                } else {
                    shine *= saturate(s.r * 2.2);
                    if (shade.z < 0.5) { shade.x = mix(0.75, 0.4, s.r); shade.y = 0.035; }
                }
            }
            ambient = openTo(visible, albedo);
            float2 at = floor(in.position.xy);
            float2 spin = float2(fract(52.9829189 * fract(dot(at, float2(0.06711056, 0.00583715)))) * 6.2831853, dot(at - 2 * floor(at / 2), float2(1, 2)));
            float pixel = max(length(dfdx(in.worldC)), length(dfdy(in.worldC)));
            Lit sum = { float3(0), float3(0) };
            for (int i = 0; i < int(f.info.x); i++) {
                float3 from = origin;
    #ifndef HAS_BARYCENTRIC
                float texel = 2 * lights[i].shadow.y * length(lights[i].pos.xyz - in.world) / 2048;
                from += smoothN * texel * (1 + 3 * (1 - saturate(dot(smoothN, normalize(lights[i].pos.xyz - in.world)))));
    #endif
                Lit one = lightSurface(lights[i], in.world, n, v, shade, from, n, maps, spin, pixel, nets, holes, ies);
                sum.diffuse += one.diffuse;
                sum.specular += one.specular;
            }
            bool cube = it.info.y > 1.5, sh = hasScenery && f.sky.w > 0.5;
            float3 around = (cube ? cubeLux(it, n) : in.indirect) + (sh ? shIrradiance(f.sh, n) : f.sky.rgb * (0.5 + 0.5 * n.y));
            c = albedo * (1 - shade.y) * (sum.diffuse + around * ambient) / M_PI_F + sum.specular * shine + it.glow.rgb;
            if (shade.x > 0) {   // the room or sky mirrored in it: the same light from the mirror direction, blurred as a cosine lobe is
                float3 r = reflect(-v, n);
                float3 e = (cube ? cubeLux(it, r) : in.indirect) + (sh ? shIrradiance(f.sh, r) : f.sky.rgb * (0.5 + 0.5 * r.y));
                c += e / M_PI_F * (ambientGloss(shade.x, saturate(dot(n, v)), shade.y) * shine * visible);
            }
        }
        if (third) {
            // fixed exposure plus a viewing fill so the set stays readable with no lights (not part of the lighting sim)
            float fill = 0.05 + 0.10 * max(dot(n, v), 0.0) + 0.04 * n.y;
            return { float4(c * f.info.z + (it.info.x > 0.5 ? float3(0) : albedo * fill * ambient), 0), mask };
        }
        return { float4(c, depth), mask };
    }

    // Haze: single scattering along each camera ray (PHASE4 E). Reads the scene (rgb cd/m2, a view depth).
    // The in-scatter is marched at 1/3 resolution (24 steps x every light at full size cost 29 ms on an M1 Pro);
    // transmittance is analytic, so it is applied per full pixel in fogFragment.
    // ponytail: shaft edges are soft to about 3 pixels; march at full size if a still needs it sharper
    struct Fog { float4x4 inverse; float4 tint; };   // tint: colour of the ambient term, luminance 1
    // x: ray direction, w: metres to march (alpha is view z, not ray length; 60 m is the shadow maps' far plane)
    static float4 fogRay(float2 uv, float depth, constant Frame& f, constant Fog& g) {
        float4 far = g.inverse * float4(uv * float2(2, -2) + float2(-1, 1), 1, 1);
        float3 dir = normalize(far.xyz / far.w - f.eye.xyz);
        float3 forward = -float3(f.view[0][2], f.view[1][2], f.view[2][2]);
        return float4(dir, min(depth / max(dot(dir, forward), 1e-3), 60.0));
    }

    // rgb: in-scattered luminance, a: the view depth it was marched to
    fragment float4 fogScatter(float4 pos [[position]], constant Frame& f [[buffer(2)]], constant Fog& g [[buffer(3)]],
                                constant Light* lights [[buffer(4)]], depth2d_array<float> maps [[texture(0)]],
                                texture2d<float> scene [[texture(1)]], constant Net* nets [[buffer(10)]],
                                constant Aperture* holes [[buffer(11)]], texture2d_array<float> ies [[texture(6)]]) {
        float2 full = float2(scene.get_width(), scene.get_height());
        float2 low = ceil(full / 3);
        float2 uv = pos.xy / low;
        float depth = scene.read(uint2(min(uv * full, full - 1))).a;
        float4 ray = fogRay(uv, depth, f, g);
        float3 dir = ray.xyz;
        float sigma = f.haze.x, h = f.haze.y;
        int steps = int(f.haze.w);
        float ds = ray.w / steps;
        float jitter = fract(52.9829189 * fract(dot(floor(pos.xy), float2(0.06711056, 0.00583715))));
        float step = exp(-sigma * ds), T = 1;
        float3 sum = 0, ambient = g.tint.rgb * (f.haze.z / max(sigma, 1e-9));
        constexpr sampler cmp(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
        for (int i = 0; i < steps; i++) {
            float3 p = f.eye.xyz + dir * ((i + jitter) * ds);
            float3 source = ambient;
            for (int k = 0; k < int(f.info.x); k++) {
                constant Light& l = lights[k];
                bool sun = l.pos.w > 1.5;
                float3 along = l.dir.xyz;   // direction the light travels
                float e = 1;
                if (!sun) {                 // a panel is a point at its centre here (ASSUMED)
                    float3 d = p - l.pos.xyz;
                    float d2 = dot(d, d), r = sqrt(d2);
                    along = d / max(r, 1e-6);
                    e = iesIntensity(l, along, ies) / max(d2, 0.01);
                    if (e <= 0) continue;
                    e *= exp(-sigma * r);
                }
                float mu = dot(along, -dir);
                float q = 1 + h * h - 2 * h * mu;
                e *= (1 - h * h) / (4 * M_PI_F * q * sqrt(q));
                int slice = int(l.params.w);
                if (slice >= 0) {
                    float4 s = l.shadowVP * float4(p, 1);
                    if (s.w > 0) {
                        float3 n = s.xyz / s.w;
                        float2 uv = shadowUV(n);
                        if (all(uv >= 0) && all(uv <= 1) && n.z <= 1) e *= maps.sample_compare(cmp, uv, slice, n.z);
                    }
                }
                if (e > 0) e *= netFactor(l, p, nets);
                if (e > 0 && sun && l.params.y > 0.5) e *= sunGate(p, -l.dir.xyz, int(l.params.z), holes);
                source += l.intensity.xyz * e;
            }
            sum += source * (T * (1 - step));   // exact for a constant source over the step
            T *= step;
        }
        return float4(sum, depth);
    }

    fragment float4 fogFragment(float4 pos [[position]], constant Frame& f [[buffer(2)]], constant Fog& g [[buffer(3)]],
                                texture2d<float> scene [[texture(1)]], texture2d<float> scatter [[texture(2)]]) {
        float4 c = scene.read(uint2(pos.xy));
        float2 full = float2(scene.get_width(), scene.get_height());
        float2 uv = pos.xy / full;
        float T = exp(-f.haze.x * fogRay(uv, c.a, f, g).w);
        // bilinear over the four nearest marched pixels, those at another depth left out
        int2 size = int2(scatter.get_width(), scatter.get_height());
        float2 q = uv * float2(size) - 0.5, t = fract(q);
        int2 base = int2(floor(q));
        float3 sum = 0;
        float total = 0;
        for (int i = 0; i < 4; i++) {
            int2 o = int2(i & 1, i >> 1);
            float4 s = scatter.read(uint2(clamp(base + o, int2(0), size - 1)));
            float w = (o.x ? t.x : 1 - t.x) * (o.y ? t.y : 1 - t.y) + 1e-3;
            w /= 1 + 100 * abs(s.a - c.a) / max(c.a, 0.1);
            sum += s.rgb * w;
            total += w;
        }
        return float4(c.rgb * T + sum / total, c.a);
    }

    // The environment where nothing was drawn. p: cd/m2 per unit, rotation rad, thirdEye, exposure
    struct Back { float4x4 inverse; float4 eye; float4 p; };
    struct BackOut { float4 position [[position]]; float2 ndc; };
    vertex BackOut backVertex(uint vid [[vertex_id]]) {
        float2 q = float2((vid << 1) & 2, vid & 2) * 2 - 1;
        return { float4(q, 1, 1), q };
    }
    fragment float4 backFragment(BackOut in [[stage_in]], constant Back& b [[buffer(0)]], texture2d<float> env [[texture(0)]]) {
        float4 far = b.inverse * float4(in.ndc, 1, 1);
        float3 d = normalize(far.xyz / far.w - b.eye.xyz);
        constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 uv = float2(fract(-(atan2(d.x, d.z) + b.p.y) / (2 * M_PI_F)), acos(clamp(d.y, -1.0, 1.0)) / M_PI_F);
        float3 c = env.sample(s, uv, level(0)).rgb * b.p.x;
        return b.p.z > 0.5 ? float4(c * b.p.w, 0) : float4(c, 1000);
    }

    struct Post {
        float4 rect; float4 p; float4 flags; float4 lens; float4 vignette;
        float4 view;                  // x mode (0 scene, 1 log, 2 rec709, 3 lut), y log curve index (LogCurve.gpuIndex), z noise on, w noise seed
        float4 m0, m1, m2;            // working space (Rec.709) -> camera gamut, rows
        float4 n0, n1, n2;            // camera gamut -> working space, rows
        float4 lutMin;                // xyz DOMAIN_MIN, w 3D size (0 = none)
        float4 lutMax;                // xyz DOMAIN_MAX, w 1D size (0 = none)
        float4 lut1;                  // 1D input range min, max
        float4 noise;                 // read sigma / clip, 1 / full-well electrons, clip (scene linear)
        // Lens character (LensCharacter.swift), only read when the lensFX constant is on:
        float4 bokeh;                 // polygon weight, area scale (opening area = circle's), edge profile -1 soft ... +1 bright rim, 0
        float4 cat;                   // pupil scale (widest = 1), cat-eye displacement at the corner, 0, 0
        float4 fall;                  // natural kx, ky, optical exponent, natural on
        float4 traits;                // corner blur px, lateral CA px, distortion k1, lens character on
        float4 flare0;                // veil, ghosts, ghost intensity, streak
        float4 flare1;                // ghost tint rgb, spread
        float4 flare2;                // streak rgb, length
        float4 grade;                 // Colour page: x on, y table size
        float4 g0, g1, g2;            // Colour page primaries, linear working -> graded, rows
        float4 lift, gam, gain;       // Colour page style: lift + saturation, 1/gamma + vectors on, gain
        float4 hueA, hueB, satA, satB, lumA, lumB;   // six colour vectors R,Y,G,C | B,M
        float4 dispV, d0, d1, d2;     // display primaries: x on, y transfer; linear Rec.709 -> display rows
        float4 look;                  // white balance gain rgb, w soft film curve on
        float4 assist;
    };
    // rect: viewport origin xy, size zw (px). p: exposure k, coc at infinity px (diameter, source px), focus m,
    // source px per output px (0: same size, read texel for texel; < 1: a reduced moving frame, filtered up). flags: thirdEye, falseColor, linearOut, encodeSRGB
    // lens: blades (0 = round), rotation rad, bokeh width/height (1/squeeze). vignette: kx, ky, corner stops, mode (0 off, 1 cos4, 2 stops)

    vertex float4 postVertex(uint vid [[vertex_id]]) {
        return float4(float2((vid << 1) & 2, vid & 2) * 2 - 1, 0, 1);
    }

    constant bool lensFX [[function_constant(1)]];       // lens character: corner softness, CA, distortion
    constant bool featFlare [[function_constant(25)]];
    constant float3 kLum = float3(0.2126, 0.7152, 0.0722);

    // ---- Depth of field: layered scatter-as-gather in linear HDR ----
    // Passes (PostProcess.encodeDOF): half-size split into a blurred base layer and a near layer (premultiplied, mipmapped),
    // max near radius per tile, spread to the neighbouring tiles, one gather per layer, full-size composite.
    // Radii are in source pixels everywhere. The size of the blur circle is Optics.cocPixels (coc at infinity * |1 - focus/d|).

    // Largest radius the gather handles: 6 % of the width. Beyond it the blur stops growing.
    static float maxRadius(float width) { return max(32.0, 0.06 * width); }

    static float cocRadius(float depth, float width, constant Post& u) {
        return min(maxRadius(width), 0.5 * u.p.y * abs(1 - u.p.z / max(depth, 0.01)));
    }

    // Blur radius at source position p: defocus, and with lens character the softness toward the corners added in quadrature.
    static float blurRadius(float depth, float2 p, float2 size, constant Post& u) {
        float r = cocRadius(depth, size.x, u);
        float soft = u.traits.w > 0.5 ? u.traits.x : 0;
        if (soft > 0) {
            float2 n = p / size * 2 - 1;
            soft *= (size.x / u.rect.z) * 0.5 * dot(n, n);   // 0 in the centre, traits.x at the corner
            r = sqrt(r * r + soft * soft);
        }
        return r;
    }

    // How much of a texel belongs to the near layer: in front of focus and visibly blurred.
    static float nearness(float depth, float r, constant Post& u) {
        return depth < u.p.z ? saturate((r - 1) * 0.5) : 0.0;
    }

    struct DOFSplit { float4 base [[color(0)]]; float4 near [[color(1)]]; float4 info [[color(2)]]; };
    // base, near: premultiplied colour and weight. info: base radius, near radius, nearest depth.
    fragment DOFSplit dofSplitFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> tex [[texture(0)]]) {
        float2 size = float2(tex.get_width(), tex.get_height());
        uint2 q = uint2(pos.xy) * 2, last = uint2(size) - 1;
        DOFSplit o = { float4(0), float4(0), float4(0, 0, 6e4, 0) };
        for (uint k = 0; k < 4; k++) {
            uint2 at = min(q + uint2(k & 1, k >> 1), last);
            float4 t = tex.read(at);
            float r = blurRadius(t.a, float2(at) + 0.5, size, u);
            float n = nearness(t.a, r, u), b = (1 - n) * saturate(2 * r - 1);   // sharp texels stay out: they would bleed into the blur
            o.base += float4(t.rgb * b, b) * 0.25;
            o.near += float4(t.rgb * n, n) * 0.25;
            if (b > 0) o.info.x = max(o.info.x, r);
            if (n > 0) o.info.y = max(o.info.y, r);
            o.info.z = min(o.info.z, t.a);
        }
        return o;
    }

    constant int kTile = 8;   // half-size texels
    fragment float4 dofTileFragment(float4 pos [[position]], texture2d<float> info [[texture(0)]]) {
        int2 q = int2(pos.xy) * kTile, last = int2(info.get_width(), info.get_height()) - 1;
        float m = 0;
        for (int y = 0; y < kTile; y++)
            for (int x = 0; x < kTile; x++) m = max(m, info.read(uint2(min(q + int2(x, y), last))).y);
        return float4(m, 0, 0, 1);
    }
    // A tile takes the radius of every neighbour whose blur reaches it.
    fragment float4 dofSpreadFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> tile [[texture(0)]],
                                      texture2d<float> src [[texture(1)]]) {
        int2 q = int2(pos.xy), last = int2(tile.get_width(), tile.get_height()) - 1;
        float width = src.get_width(), span = float(kTile * 2);   // tile side in source px
        int reach = int(ceil(maxRadius(width) / span));
        float m = 0;
        for (int y = -reach; y <= reach; y++)
            for (int x = -reach; x <= reach; x++) {
                float r = tile.read(uint2(clamp(q + int2(x, y), int2(0), last))).x;
                if (r > (max(abs(x), abs(y)) - 1) * span) m = max(m, r);
            }
        return float4(m, 0, 0, 1);
    }

    // The iris: how far it reaches toward angle `from`, relative to the circle of the same area.
    static float irisReach(float from, constant Post& u) {
        if (u.lens.x <= 2) return 1;
        float side = 2 * M_PI_F / u.lens.x, cosHalf = cos(side / 2), area = u.traits.w > 0.5 ? u.bokeh.y : 1, poly = u.traits.w > 0.5 ? u.bokeh.x : 1;
        from -= u.lens.y;
        return area * (poly * cosHalf / cos(from - side * floor(from / side) - side / 2) + 1 - poly);
    }

    // Does a source of blur radius `radius` reach this pixel from offset `off`? 0...1, one pixel of antialiasing.
    // turn: pi for what is behind focus (a gather mirrors the iris), 0 for what is in front (the lens mirrors it once more).
    static float coverage(float radius, float2 off, float turn, float2 px, float2 size, constant Post& u) {
        float2 v = float2(off.x / u.lens.z, off.y);
        float r = length(v), disc = radius * irisReach(atan2(v.y, v.x) + turn, u);
        float w = clamp(disc + 0.5 - r, 0.0, 1.0);
        if (w <= 0 || u.traits.w < 0.5) return w;
        if (u.cat.y > 0) {
            // optical vignetting: the pupil cut by two rims displaced along the radial direction, to first order in the distance
            float2 mid = size * 0.5, c = px - mid;
            float2 e = normalize(float2(c.x / u.lens.z, c.y) + 1e-6);
            float del = u.cat.y * length(c) / length(mid) / u.cat.x;
            if (del * radius > 0.5) {
                float2 m = del * radius * e;
                float big = radius / u.cat.x, r2 = big * big;
                w *= clamp(min(r2 - dot(-v - m, -v - m), r2 - dot(-v + m, -v + m)) / (2 * big + 1e-3) + 0.5, 0.0, 1.0);
            }
        }
        if (u.bokeh.z != 0) w *= max(0.05, 1 + u.bokeh.z * (2 * pow(clamp(r / max(disc, 1e-3), 0.0, 1.0), 4.0) - 0.5));
        return w;
    }

    struct DOFLayers { float4 base [[color(0)]]; float4 near [[color(1)]]; };   // base: rgb, 1 = valid. near: rgb, opacity
    fragment DOFLayers dofGatherFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> src [[texture(0)]],
                                         texture2d<float> base [[texture(1)]], texture2d<float> near [[texture(2)]],
                                         texture2d<float> info [[texture(3)]], texture2d<float> tiles [[texture(4)]]) {
        constexpr sampler smip(coord::normalized, filter::linear, mip_filter::linear, address::clamp_to_edge);
        constexpr sampler spoint(coord::normalized, filter::nearest, address::clamp_to_edge);
        constexpr sampler slin(coord::pixel, filter::linear, address::clamp_to_edge);
        float2 size = float2(src.get_width(), src.get_height());
        float2 px = pos.xy * 2;                  // source px of this half-size texel
        float2 toUV = 0.5 / float2(base.get_width(), base.get_height());   // source px -> uv of the half-size textures
        float4 here = info.read(uint2(pos.xy));
        DOFLayers o = { float4(0), float4(0) };

        // Base layer. Under a blurred foreground it is filled from what lies behind it, sharp or not.
        bool fill = here.y > 0;
        float rc = fill ? here.y : here.x;
        if (rc > 0.5) {
            float reach = rc + 0.5;
            int count = int(clamp(M_PI_F * reach * reach / 6, 24.0, 384.0));
            float lod = clamp(log2(sqrt(M_PI_F * reach * reach / count) * 0.5), 0.0, 5.0);   // half-size texels between samples
            float4 sum = 0;
            for (int i = 0; i < count; i++) {
                float r = sqrt((i + 0.5) / count) * reach, a = i * 2.39996323;
                float2 off = r * float2(cos(a) * u.lens.z, sin(a));
                float4 s = info.sample(spoint, (px + off) * toUV);
                if (fill && s.z <= here.z * 1.15 + 0.1) continue;   // the foreground itself, or no farther than it
                float other = s.x;
                if (fill && other < 4) { sum += float4(src.sample(slin, px + off).rgb, 1); continue; }   // sharp or nearly sharp background
                if (s.z > here.z) other = min(other, rc);   // farther samples spread no wider than the centre
                float w = coverage(other, off, M_PI_F, px, size, u);
                if (w > 0) sum += base.sample(smip, (px + off) * toUV, level(lod)) * w;
            }
            if (sum.a > 1e-4) o.base = float4(sum.rgb / sum.a, 1);
        }

        // Near layer: every near texel spreads its light over its own disc; the opacity is the share of the lens it covers.
        float R = tiles.read(uint2(pos.xy) / kTile).x;
        if (R > 1) {
            float reach = R + 0.5;
            int count = int(clamp(M_PI_F * reach * reach / 5, 32.0, 448.0));
            float lod = clamp(log2(sqrt(M_PI_F * reach * reach / count) * 0.5), 0.0, 5.0);
            float4 sum = 0;
            float open = 0;   // the same samples through a full disc: cat-eye and edge profile dim it, they do not thin the object
            for (int i = 0; i < count; i++) {
                float r = sqrt((i + 0.5) / count) * reach, a = i * 2.39996323 + 1.0;
                float2 off = r * float2(cos(a) * u.lens.z, sin(a));
                open += coverage(R, off, 0, px, size, u);
                float rn = info.sample(spoint, (px + off) * toUV).y;
                if (rn <= 0) continue;
                float w = coverage(rn, off, 0, px, size, u);
                float own = rn * rn;
                if (w > 0) sum += near.sample(smip, (px + off) * toUV, level(min(lod, max(log2(rn * 0.25), 0.0)))) * (w / own);
            }
            if (sum.a > 0) o.near = float4(sum.rgb / sum.a, saturate(sum.a * R * R / max(open, 1e-3)));
        }
        return o;
    }

    // Full size: the sharp picture, the blurred base where this pixel is out of focus, the near layer over both.
    fragment float4 dofCompositeFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> src [[texture(0)]],
                                         texture2d<float> base [[texture(1)]], texture2d<float> near [[texture(2)]]) {
        constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
        float4 c = src.read(uint2(pos.xy));
        float2 size = float2(src.get_width(), src.get_height());
        float2 half_ = float2(base.get_width(), base.get_height()), uv = pos.xy * 0.5 / half_, d = 0.75 / half_;
        float4 b = 0, n = 0;
        for (int k = 0; k < 4; k++) {   // small tent: takes the grain out of the half-size gather
            float2 at = uv + float2(k & 1 ? d.x : -d.x, k & 2 ? d.y : -d.y);
            float4 bs = base.sample(s, at), ns = near.sample(s, at);
            b += float4(bs.rgb * bs.a, bs.a);   // bs is valid (1) or empty (0); half-way texels count by their share
            n += float4(ns.rgb * ns.a, ns.a);
        }
        float r = blurRadius(c.a, pos.xy, size, u), nf = nearness(c.a, r, u);
        float3 out = c.rgb;
        if (b.a > 0) out = mix(out, b.rgb / b.a, mix(saturate((r - 0.5) / 1.5), 1.0, nf));
        if (n.a > 0) out = mix(out, n.rgb / n.a, n.a * 0.25);
        return float4(out, c.a);
    }

    // ACES fit (Narkowicz); input scaled so 0.18 maps to 0.18 display linear (0.46 sRGB)
    static float3 toneMap(float3 x) {
        x *= 0.72;
        return saturate(x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14));
    }

    // Softer film curve: x^n / (x^n + k) per channel with n = 1.35, 0.18 -> 0.18, 1 reached only in the limit, so highlights roll off
    // and shadows stay open. It runs on slightly mixed channels (0.12 toward luminance), which keeps saturated skin from skewing to orange.
    // n and the mix are chosen by eye (ASSUMED), not measured from a stock.
    static float3 softCurve(float3 x) {
        x = max(x, 0.0);
        x = pow(mix(x, float3(dot(x, float3(0.2126, 0.7152, 0.0722))), 0.12), float3(1.35));
        return x / (x + 0.44994);   // 0.18^1.35 * 0.82 / 0.18
    }
    static float3 filmCurve(float3 c, constant Post& u) { return u.look.w > 0.5 ? softCurve(c) : toneMap(c); }

    static float3 srgbEncode(float3 c) {
        return select(1.055 * pow(c, float3(1 / 2.4)) - 0.055, c * 12.92, c <= 0.0031308);
    }
    static float3 srgbDecode(float3 c) {
        return select(pow((c + 0.055) / 1.055, float3(2.4)), c / 12.92, c <= 0.04045);
    }

    static float vignetteGain(float2 q, constant Post& u) {
        if (u.vignette.w > 2.5) {   // lens character: natural cos⁴ (fall.xy) times the optical part (vignette.xy, stops z, profile exponent fall.z)
            float tn = dot(q * q, u.fall.xy), t = dot(q * q, u.vignette.xy);
            float g = u.fall.w > 0.5 ? 1 / ((1 + tn) * (1 + tn)) : 1.0;
            return u.vignette.z != 0 ? g * exp2(u.vignette.z * pow(t, 0.5 * u.fall.z)) : g;
        }
        float t = dot(q * q, u.vignette.xy);
        return u.vignette.w > 1.5 ? exp2(u.vignette.z * t) : 1 / ((1 + t) * (1 + t));
    }

    // Bands in stops around 18% grey (this app's own scale, not a camera maker's).
    static float3 falseColor(float y) {
        float st = log2(max(y, 1e-6) / 0.18);
        if (y >= 1.0) return float3(0.90, 0.10, 0.10);              // clipping, red
        if (st >= 1.9) return float3(0.95, 0.85, 0.15);             // yellow
        if (st >= 0.67 && st < 1.33) return float3(0.95, 0.55, 0.65); // +1, pink
        if (abs(st) <= 0.34) return float3(0.20, 0.75, 0.25);       // middle grey, green
        if (st < -6) return float3(0.45, 0.10, 0.60);               // purple
        if (st < -4) return float3(0.10, 0.30, 0.85);               // blue
        return float3(srgbEncode(float3(saturate(y))).x);
    }

    // ---- Camera colour: log curves (ported from ColorCurves.swift, see ColorGPUTests), gamut, .cube, sensor noise ----
    constant float C4A = 2231.8263090676883, C4B = 0.9071358748778103, C4C = 0.09286412512218964, C4S = 0.1135972086105891, C4T = -0.01805699611991131;

    static float logEnc(float x, int i) {
        switch (i) {
        case 1: return x > 0.010591 ? 0.24719 * log10(5.555556 * x + 0.052272) + 0.385537 : 5.367655 * x + 0.092809;
        case 2: return x >= C4T ? (log2(C4A * x + 64.0) - 6.0) / 14.0 * C4B + C4C : (x - C4T) / C4S;
        case 3: { float v = x + 0.01; return v < 0 ? v * 15.1927 : 0.224282 * log10(v * 155.975327 + 1.0); }
        case 4: return x < 0.01 ? 5.6 * x + 0.125 : 0.241514 * log10(x + 0.00873) + 0.598206;
        case 5: return x >= 0.01125 ? (420.0 + log10((x + 0.01) / 0.19) * 261.5) / 1023.0 : (x * (171.2102946929 - 95.0) / 0.01125 + 95.0) / 1023.0;
        case 6: { float d = max(x / 0.9, -0.0452664); return (64.0 + 876.0 * (0.529136 * log10(10.1596 * d + 1.0) + 0.0730597)) / 1023.0; }
        case 7: return x > 0.014 ? 0.36726845 * log10(14.98325 * x + 1.0) + 0.12240537
                      : x < -0.014 ? -0.36726845 * log10(-14.98325 * x + 1.0) + 0.12783901 : 1.9754798 * x + 0.12512219;
        case 8: return x >= 0.01 ? 0.08550479 * log2(x + 0.00964052) + 0.69336945
                      : x >= -0.05641088 ? 47.28711236 * (x + 0.05641088) * (x + 0.05641088) : 0.0;
        case 9: return x >= 0.00089 ? 0.344676 * log10(0.555556 * x + 0.009468) + 0.790453 : 8.735631 * x + 0.092864;
        case 10: case 11: return x >= 0.000889 ? 0.245281 * log10(5.555556 * x + 0.064829) + 0.384316 : 8.799461 * x + 0.092864;
        case 12: return (x < 0.328 ? 650.0 * pow(max(x + 0.0075, 0.0), 1.0 / 3.0) : 150.0 * log(x) + 619.0) / 1023.0;
        case 13: return x <= 0.0078 ? 6.025 * x + 0.0929 : log10(x * 0.9892 + 0.0108) * 0.256663 + 0.584555;
        case 14: return x >= -0.008239 ? log10(66.64 * x + 1.0) * 0.296 * 0.907136 + 0.092864 : (x + 0.008239) / 0.017178;
        case 15: return x < 0.005 ? 8.283605932402494 * x + 0.09246575342465753 : 0.08692876065491224 * log(x + 0.005494072432257808) + 0.5300133392291939;
        }
        return x;
    }

    static float logDec(float y, int i) {
        switch (i) {
        case 1: return y > 0.149658 ? (pow(10.0, (y - 0.385537) / 0.24719) - 0.052272) / 5.555556 : (y - 0.092809) / 5.367655;
        case 2: return y >= 0 ? (exp2(14.0 * (y - C4C) / C4B + 6.0) - 64.0) / C4A : y * C4S + C4T;
        case 3: return y < 0 ? y / 15.1927 - 0.01 : (pow(10.0, y / 0.224282) - 1.0) / 155.975327 - 0.01;
        case 4: return y < 0.181 ? (y - 0.125) / 5.6 : pow(10.0, (y - 0.598206) / 0.241514) - 0.00873;
        case 5: return y >= 171.2102946929 / 1023.0 ? pow(10.0, (y * 1023.0 - 420.0) / 261.5) * 0.19 - 0.01 : (y * 1023.0 - 95.0) * 0.01125 / (171.2102946929 - 95.0);
        case 6: return 0.9 * (pow(10.0, ((y * 1023.0 - 64.0) / 876.0 - 0.0730597) / 0.529136) - 1.0) / 10.1596;
        case 7: {
            float hi = 0.12512219 + 1.9754798 * 0.014, lo = 0.12512219 - 1.9754798 * 0.014;
            if (y > hi) return (pow(10.0, (y - 0.12240537) / 0.36726845) - 1.0) / 14.98325;
            if (y < lo) return -(pow(10.0, (0.12783901 - y) / 0.36726845) - 1.0) / 14.98325;
            return (y - 0.12512219) / 1.9754798;
        }
        case 8: {
            float pt = 47.28711236 * (0.01 + 0.05641088) * (0.01 + 0.05641088);
            if (y >= pt) return exp2((y - 0.69336945) / 0.08550479) - 0.00964052;
            return y >= 0 ? sqrt(y / 47.28711236) - 0.05641088 : -0.05641088;
        }
        case 9: return y >= 0.100537775223865 ? (pow(10.0, (y - 0.790453) / 0.344676) - 0.009468) / 0.555556 : (y - 0.092864) / 8.735631;
        case 10: case 11: return y >= 0.100686685370811 ? (pow(10.0, (y - 0.384316) / 0.245281) - 0.064829) / 5.555556 : (y - 0.092864) / 8.799461;
        case 12: { float c = y * 1023.0; return c < 452.0 ? pow(c / 650.0, 3.0) - 0.0075 : exp((c - 619.0) / 150.0); }
        case 13: return y <= 6.025 * 0.0078 + 0.0929 ? (y - 0.0929) / 6.025 : (pow(10.0, (y - 0.584555) / 0.256663) - 0.0108) / 0.9892;
        case 14: return y >= 0 ? (pow(10.0, (y - 0.092864) / 0.296 / 0.907136) - 1.0) / 66.64 : y * 0.017178 - 0.008239;
        case 15: return y < 8.283605932402494 * 0.005 + 0.09246575342465753 ? (y - 0.09246575342465753) / 8.283605932402494
                                                                             : exp((y - 0.5300133392291939) / 0.08692876065491224) - 0.005494072432257808;
        }
        return y;
    }

    static float3 logEnc3(float3 x, int i) { return float3(logEnc(x.x, i), logEnc(x.y, i), logEnc(x.z, i)); }
    static float3 logDec3(float3 y, int i) { return float3(logDec(y.x, i), logDec(y.y, i), logDec(y.z, i)); }
    static float3 rows3(float4 a, float4 b, float4 c, float3 v) { return float3(dot(a.xyz, v), dot(b.xyz, v), dot(c.xyz, v)); }

    static uint pcg(uint v) {
        uint s = v * 747796405u + 2891336453u;
        uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
        return (w >> 22u) ^ w;
    }
    // Gaussian per channel by Box-Muller from a hash of the pixel; no fixed pattern.
    static float3 gaussian3(float2 px, float seed) {
        uint2 q = uint2(px);
        uint h = pcg(q.x + pcg(q.y + pcg(uint(seed) + 1u)));
        float3 g;
        for (int k = 0; k < 3; k++) {
            uint a = pcg(h + uint(2 * k) * 2654435761u + 1u), b = pcg(a ^ 0x9e3779b9u);
            float u1 = (float(a >> 8) + 0.5) / 16777216.0, u2 = (float(b >> 8) + 0.5) / 16777216.0;
            g[k] = sqrt(-2.0 * log(u1)) * cos(6.2831853 * u2);
        }
        return g;
    }
    // variance = read² + shot, in units of the clip level (NoiseModel.swift)
    static float3 sensorNoise(float3 x, float2 px, constant Post& u) {
        float3 s = max(x, 0.0) / u.noise.z;
        float3 sigma = sqrt(u.noise.x * u.noise.x + s * u.noise.y) * u.noise.z;
        return x + sigma * gaussian3(px, u.view.w);
    }

    // tetrahedral interpolation, the branch table of OpenColorIO Lut3DOpCPU (CubeLUT.tetrahedral)
    static float3 lutTetra(float3 v, constant Post& u, texture3d<float> t3) {
        int n = int(u.lutMin.w);
        float3 q = clamp((v - u.lutMin.xyz) / (u.lutMax.xyz - u.lutMin.xyz), 0.0, 1.0) * float(n - 1);
        int3 i = min(int3(q), int3(n - 2));
        float3 f = q - float3(i);
        float3 c0 = t3.read(uint3(i)).rgb, c7 = t3.read(uint3(i + 1)).rgb;
        #define AT(a, b, g) t3.read(uint3(i + int3(a, b, g))).rgb
        float3 p, r; float a, b, g;
        if (f.x >= f.y) {
            if (f.y >= f.z) { p = AT(1, 0, 0); r = AT(1, 1, 0); a = f.x; b = f.y; g = f.z; }
            else if (f.x >= f.z) { p = AT(1, 0, 0); r = AT(1, 0, 1); a = f.x; b = f.z; g = f.y; }
            else { p = AT(0, 0, 1); r = AT(1, 0, 1); a = f.z; b = f.x; g = f.y; }
        } else {
            if (f.z >= f.y) { p = AT(0, 0, 1); r = AT(0, 1, 1); a = f.z; b = f.y; g = f.x; }
            else if (f.z >= f.x) { p = AT(0, 1, 0); r = AT(0, 1, 1); a = f.y; b = f.z; g = f.x; }
            else { p = AT(0, 1, 0); r = AT(1, 1, 0); a = f.y; b = f.x; g = f.z; }
        }
        #undef AT
        return c0 + a * (p - c0) + b * (r - p) + g * (c7 - r);
    }
    static float3 lutApply(float3 v, constant Post& u, texture3d<float> t3, texture1d<float> t1) {
        int n1 = int(u.lutMax.w);
        if (n1 > 0) {   // 1D shaper per channel, linear
            for (int k = 0; k < 3; k++) {
                float q = clamp((v[k] - u.lut1.x) / (u.lut1.y - u.lut1.x), 0.0, 1.0) * float(n1 - 1);
                int i = min(int(q), n1 - 2);
                v[k] = mix(t1.read(uint(i))[k], t1.read(uint(i + 1))[k], q - float(i));
            }
        }
        return int(u.lutMin.w) > 0 ? lutTetra(v, u, t3) : v;
    }

    // The picture as the camera would record it (modes 1-3): scene linear Rec.709 -> camera gamut -> (noise) -> log code, clipped to 0...1.
    // Returns the display signal, already encoded; `decoded` is the scene-linear Rec.709 picture for mode 2 (false colour).
    static float3 recordedSignal(float3 lin, float2 px, constant Post& u, bool noise, texture3d<float> t3, texture1d<float> t1, thread float3& decoded) {
        int mode = int(u.view.x), ci = int(u.view.y);
        float3 cam = rows3(u.m0, u.m1, u.m2, lin);
        if (noise && u.view.z > 0.5) cam = sensorNoise(cam, px, u);
        float3 code = saturate(logEnc3(cam, ci));
        decoded = lin;
        if (mode == 1) return code;
        if (mode == 3) return saturate(lutApply(code, u, t3, t1));
        decoded = rows3(u.n0, u.n1, u.n2, logDec3(code, ci));
        return srgbEncode(filmCurve(max(decoded, 0.0), u));
    }

    // Colour page (ColourGrade.swift): levels + curves as one baked per-channel table on the sRGB-encoded value, then the primaries matrix in linear.
    // Off (grade.x = 0) = this is never called, so the picture is unchanged bit for bit.
    // The style stage (ColourGrade.style is the CPU reference): 3-way, saturation, six colour vectors, on the encoded value.
    static float3 gradeStyle(float3 c, constant Post& u) {
        float3 v = pow(max(c * u.gain.xyz + u.lift.xyz * (1.0 - c), 0.0), u.gam.xyz);
        float y = dot(v, float3(0.2126, 0.7152, 0.0722));
        v = y + (v - y) * u.lift.w;
        if (u.gam.w < 0.5) return max(v, 0.0);
        float m = (v.x + v.y + v.z) / 3.0, a = v.x - 0.5 * (v.y + v.z), b = 0.8660254 * (v.y - v.z);
        float mx = max(v.x, max(v.y, v.z));
        float s = clamp(sqrt(a * a + b * b) / max(mx, 1e-4), 0.0, 1.0);
        float hue = atan2(b, a) * 57.29577951;
        if (hue < 0.0) hue += 360.0;
        float hv[6] = {u.hueA.x, u.hueA.y, u.hueA.z, u.hueA.w, u.hueB.x, u.hueB.y};
        float sv[6] = {u.satA.x, u.satA.y, u.satA.z, u.satA.w, u.satB.x, u.satB.y};
        float lv[6] = {u.lumA.x, u.lumA.y, u.lumA.z, u.lumA.w, u.lumB.x, u.lumB.y};
        float th = 0.0, f = 1.0, lum = 0.0;
        for (int k = 0; k < 6; k++) {
            float d = abs(hue - 60.0 * float(k));
            if (d > 180.0) d = 360.0 - d;
            float w = max(0.0, 1.0 - d / 60.0);
            th += w * hv[k]; f += w * sv[k]; lum += w * lv[k];
        }
        th *= 0.5235987756;   // 30 degrees
        float a2 = f * (a * cos(th) - b * sin(th)), b2 = f * (a * sin(th) + b * cos(th)), d = b2 / 0.8660254;
        return max(float3(m + a2 * 2.0 / 3.0, m - a2 / 3.0 + d / 2.0, m - a2 / 3.0 - d / 2.0) * (1.0 + s * lum), 0.0);
    }

    // Output encoding: display-linear Rec.709 primaries -> chosen display primaries -> code value (ITU-R BT.2020-2 Table 4 for transfer 1).
    static float3 displayEncode(float3 lin, constant Post& u) {
        float3 d = max(rows3(u.d0, u.d1, u.d2, lin), 0.0);
        if (u.dispV.y > 0.5) return saturate(select(1.099 * pow(d, float3(0.45)) - 0.099, 4.5 * d, d < 0.018));
        return saturate(srgbEncode(d));
    }

    static float3 gradeApply(float3 c, constant Post& u, texture1d<float> g) {
        float3 e = srgbEncode(max(c, 0.0)), r = e;
        uint n = uint(u.grade.y);
        for (int k = 0; k < 3; k++) {
            float q = clamp(e[k], 0.0, 1.0) * float(n - 1);
            uint i0 = min(uint(q), n - 1), i1 = min(i0 + 1, n - 1);
            r[k] = mix(g.read(i0)[k], g.read(i1)[k], q - float(i0)) + max(e[k] - 1.0, 0.0);
        }
        if (u.grade.z > 0.5) r = gradeStyle(r, u);
        return rows3(u.g0, u.g1, u.g2, srgbDecode(r));
    }

    // Small neutral copy of the monitor picture for the waveform: no depth of field, no false colour.
    // rect: size of the small target in zw.
    fragment float4 scopeFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> tex [[texture(0)]],
                                  texture3d<float> lut3 [[texture(1)]], texture1d<float> lut1 [[texture(2)]], texture1d<float> grade [[texture(4)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 uv = pos.xy / u.rect.zw;
        float3 c = tex.sample(s, uv).rgb * u.p.x * u.look.xyz;
        if (u.vignette.w > 0.5) c *= vignetteGain(uv * 2 - 1, u);
        if (u.grade.x > 0.5) c = gradeApply(c, u, grade);
        if (u.view.x > 0.5) {   // the waveform shows what the monitor shows: log codes, or the LUT output (no noise)
            float3 decoded;
            return float4(recordedSignal(c, pos.xy, u, false, lut3, lut1, decoded), 1);
        }
        return float4(srgbEncode(filmCurve(c, u)), 1);
    }

    // ---- Flare: the brightest few sources of the frame, found on the GPU in one threadgroup from the bright pyramid ----
    constant int kFlareSources = 6;

    // out[0].x = number of sources; out[1 + 2k] = (uv x, uv y, 0, luminous flux); out[2 + 2k] = rgb flux.
    // Flux = sum of the excess (raw scene units) times the area in units of the image width squared, so it does not depend on the resolution.
    kernel void flareSources(texture2d<float> bright [[texture(0)]], device float4* out [[buffer(0)]],
                             uint tid [[thread_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]], uint sid [[simdgroup_index_in_threadgroup]]) {
        const uint lv = min(2u, bright.get_num_mip_levels() - 1);
        const uint w = bright.get_width(lv), h = bright.get_height(lv), n = w * h;
        threadgroup float bestV[32];
        threadgroup uint bestI[32];
        threadgroup uint pick[kFlareSources];
        threadgroup float pickV[kFlareSources];
        for (int k = 0; k < kFlareSources; k++) {
            float myV = 0;
            uint myI = 0xFFFFFFFFu;
            for (uint i = tid; i < n; i += 1024) {
                uint2 c = uint2(i % w, i / w);
                float v = dot(bright.read(c, lv).rgb, kLum);
                if (v <= myV) continue;
                bool suppressed = false;   // within 3 cells of a source already taken
                for (int j = 0; j < k; j++) {
                    uint pj = pick[j];
                    suppressed = suppressed || (abs(int(c.x) - int(pj % w)) <= 3 && abs(int(c.y) - int(pj / w)) <= 3);
                }
                if (!suppressed) { myV = v; myI = i; }
            }
            float sv = simd_max(myV);
            uint si = simd_min(myV == sv && sv > 0 ? myI : 0xFFFFFFFFu);
            if (lane == 0) { bestV[sid] = sv; bestI[sid] = si; }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (tid == 0) {
                float bv = 0;
                uint bi = 0xFFFFFFFFu;
                for (int q = 0; q < 32; q++) {
                    if (bestV[q] > bv || (bestV[q] == bv && bestV[q] > 0 && bestI[q] < bi)) { bv = bestV[q]; bi = bestI[q]; }
                }
                pick[k] = bi;
                pickV[k] = bv;
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
        if (tid != 0) return;
        float count = 0;
        float cell = float(1u << (lv + 1)) / (float(bright.get_width(0)) * 2);   // cell side in image widths
        for (int k = 0; k < kFlareSources; k++) {
            out[1 + 2 * k] = 0;
            out[2 + 2 * k] = 0;
            if (pickV[k] <= 0 || pick[k] == 0xFFFFFFFFu) continue;
            int cx = int(pick[k] % w), cy = int(pick[k] / w);
            float3 sum = 0;
            float2 centre = 0;
            float weight = 0;
            for (int dy = -3; dy <= 3; dy++) {
                for (int dx = -3; dx <= 3; dx++) {
                    int x = cx + dx, y = cy + dy;
                    if (x < 0 || y < 0 || x >= int(w) || y >= int(h)) continue;
                    float3 e = bright.read(uint2(x, y), lv).rgb;
                    float l = dot(e, kLum);
                    sum += e;
                    centre += float2(x + 0.5, y + 0.5) * l;
                    weight += l;
                }
            }
            centre /= max(weight, 1e-9);
            float3 flux = sum * cell * cell;
            out[1 + 2 * k] = float4(centre.x / w, centre.y / h, 0, dot(flux, kLum));
            out[2 + 2 * k] = float4(flux, 0);
            count += 1;
        }
        out[0] = float4(count, 0, 0, 0);
    }

    static float3 hueRGB(float h) { return 0.5 + 0.5 * cos(6.2831853 * (h + float3(0, 1.0 / 3, 2.0 / 3))); }

    // Veiling glare, ghosts and anamorphic streaks of the sources. uv in 0...1 of the picture; everything in image widths.
    // Amounts are fractions of the source's flux, ASSUMED and tuned by eye; positions and shapes follow the optics (ghosts on the
    // line through the centre, shaped like the iris, oval like the bokeh; streaks horizontal and longer for brighter sources).
    static float3 flareLayer(float2 uv, constant Post& u, constant float4* src) {
        const float scales[4] = {-0.45, -1.35, 0.7, -2.4}, radii[4] = {0.035, 0.06, 0.025, 0.09};
        float aspect = u.rect.z / u.rect.w, pxw = 1.0 / u.rect.z, zx = u.lens.z;
        float2 q = (uv - 0.5) * float2(1, 1 / aspect);
        int ghosts = int(u.flare0.y);
        bool poly = u.lens.x > 2;
        float side = poly ? 2 * M_PI_F / u.lens.x : 1, cosHalf = cos(side / 2);
        float3 sc = u.flare2.rgb / max(dot(u.flare2.rgb, kLum), 1e-4);
        float sat = (max(u.flare2.r, max(u.flare2.g, u.flare2.b)) - min(u.flare2.r, min(u.flare2.g, u.flare2.b))) / max(max(u.flare2.r, max(u.flare2.g, u.flare2.b)), 1e-4);
        float3 add = 0;
        for (int j = 0; j < kFlareSources; j++) {
            float3 F = src[2 + 2 * j].rgb * u.p.x;
            float lum = dot(F, kLum);
            if (lum < 1e-3) continue;   // too faint to flare
            float Fe = lum / (1 + lum / 0.05);   // a very large source (a window) saturates instead of blinding
            float3 col = F / lum;
            float2 s = (src[1 + 2 * j].xy - 0.5) * float2(1, 1 / aspect);
            float2 d = q - s;
            float r0 = 0.04;
            add += col * (Fe * 0.03 * u.flare0.x / (2 * M_PI_F * r0 * r0)) / pow(1 + dot(d, d) / (r0 * r0), 1.5);
            if (u.flare0.w > 0) {
                float L = clamp(0.04 * u.flare2.w * (1 + 1.5 * log10(max(lum / 1e-3, 1.0))), 0.01, 0.8), t = 0.0025;
                float3 tint = mix(col, sc, sat);
                add += tint * (Fe * 0.2 * u.flare0.w * exp(-abs(d.x) / L - d.y * d.y / (t * t)) / (2 * L * t * 1.7724539));
            }
            for (int k = 0; k < ghosts; k++) {
                float2 e = q - s * scales[k];
                e.x /= zx;
                float rho = 1;
                if (poly) {
                    float from = atan2(e.y, e.x) - u.lens.y;
                    rho = u.bokeh.y * (u.bokeh.x * cosHalf / cos(from - side * floor(from / side) - side / 2) + 1 - u.bokeh.x);
                }
                float R = radii[k];
                float inside = clamp((R * rho - length(e)) / (1.5 * pxw) + 0.5, 0.0, 1.0);
                float3 tint = mix(u.flare1.rgb, hueRGB(0.31 * k + 0.05), u.flare1.w);
                add += col * tint * (Fe * 0.05 * u.flare0.z / (1 + 0.5 * k) * inside / (M_PI_F * R * R * zx));
            }
        }
        return add;
    }

    // Half-size copy of what lies above the threshold cat.z (raw scene units): small bright sources, for the flare.
    fragment float4 brightFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> tex [[texture(0)]]) {
        uint2 q = uint2(pos.xy) * 2, last = uint2(tex.get_width() - 1, tex.get_height() - 1);
        float3 sum = 0;
        for (uint k = 0; k < 4; k++) {
            float3 c = tex.read(min(q + uint2(k & 1, k >> 1), last)).rgb;
            sum += clamp(c - u.cat.z, 0.0, 6e4);
        }
        return float4(sum * 0.25, 1);
    }

    fragment float4 postFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> tex [[texture(0)]],
                                 texture3d<float> lut3 [[texture(1)]], texture1d<float> lut1 [[texture(2)]],
                                 constant float4* flareSrc [[buffer(1)]], texture1d<float> grade [[texture(4)]]) {
        float2 px = pos.xy - u.rect.xy;
        float3 out;   // display linear
        float3 signal = 0;   // display-encoded, when the colour view made it directly
        bool direct = false;
        constexpr sampler up(coord::pixel, filter::linear, address::clamp_to_edge);
        if (u.flags.x > 0.5) {
            float4 t = u.p.w > 0 ? tex.sample(up, px * u.p.w) : tex.read(uint2(px));
            if (u.flags.z > 0.5) return float4(t.rgb, 1);
            out = mix(toneMap(t.rgb), saturate(t.rgb), saturate(t.a));
        } else {
            float2 sp = u.p.w > 0 ? px * u.p.w : px;
            float3 c;
            if (lensFX && (u.traits.y > 0 || u.traits.z != 0)) {
                float2 size = float2(tex.get_width(), tex.get_height()), mid = size * 0.5;
                float halfDiag = length(mid), k = size.x / u.rect.z;
                float2 n = (sp - mid) / halfDiag;
                if (u.traits.z != 0) sp = mid + n * (1 + u.traits.z * dot(n, n)) * halfDiag;   // r' = r (1 + k1 r²)
                float2 shift = n * u.traits.y * k * 0.5 * dot(n, n) ;   // lateral CA: red and blue magnified differently, growing with the radius
                c = tex.sample(up, sp).rgb;
                if (u.traits.y > 0) { c.r = tex.sample(up, sp - shift).r; c.b = tex.sample(up, sp + shift).b; }
                c *= u.p.x;
            } else {
                c = tex.sample(up, sp).rgb * u.p.x;
            }
            if (u.vignette.w > 0.5) {
                float2 q = px / u.rect.zw * 2 - 1;
                c *= vignetteGain(q, u);
            }
            if (featFlare) c += flareLayer(px / u.rect.zw, u, flareSrc);
            if (u.flags.z > 0.5) return float4(c, 1);
            if (u.flags.y < 0.5) c *= u.look.xyz;   // false colour reads the light itself, as the meter does
            if (u.grade.x > 0.5) c = gradeApply(c, u, grade);
            if (u.view.x < 0.5) {   // Scene: the app's own look
                if (u.view.z > 0.5) c = sensorNoise(c, px, u);
                out = u.flags.y > 0.5 ? srgbDecode(falseColor(dot(c, float3(0.2126, 0.7152, 0.0722)))) : filmCurve(c, u);
            } else {
                float3 decoded;
                signal = recordedSignal(c, px, u, true, lut3, lut1, decoded);
                direct = true;
                if (u.flags.y > 0.5 && u.view.x > 1.5 && u.view.x < 2.5) {   // false colour is defined for Scene and Rec.709 (analytic) only
                    signal = falseColor(dot(max(decoded, 0.0), float3(0.2126, 0.7152, 0.0722)));
                }
                out = signal;   // encoded; converted below
            }
        }
        if (u.dispV.x > 0.5 && u.flags.x < 0.5 && (!direct || (u.view.x > 1.5 && u.view.x < 2.5))) {   // not for log codes or LUT output
            signal = displayEncode(direct ? srgbDecode(signal) : out, u);
            direct = true;
        }
        if (u.flags.x < 0.5 && (u.assist.x > 0 || u.assist.y > 0.5)) {
            float3 v = direct ? signal : srgbEncode(out);
            if (u.assist.x > 0 && max(v.r, max(v.g, v.b)) >= u.assist.x && fmod(pos.x + pos.y, 10.0) < 5) v = 0;
            if (u.assist.y > 0.5) {   // contrast between neighbouring source pixels: only sharp edges pass (ASSUMED threshold)
                float2 sp = u.p.w > 0 ? px * u.p.w : px;
                float3 w = float3(0.2126, 0.7152, 0.0722) * u.p.x;
                float a = dot(tex.sample(up, sp - float2(1, 0)).rgb, w), b = dot(tex.sample(up, sp + float2(1, 0)).rgb, w);
                float c = dot(tex.sample(up, sp - float2(0, 1)).rgb, w), d = dot(tex.sample(up, sp + float2(0, 1)).rgb, w);
                if (max(abs(a - b) / (a + b + 0.02), abs(c - d) / (c + d + 0.02)) > 0.12) v = float3(1, 0.15, 0.1);
            }
            if (direct) signal = v; else out = srgbDecode(v);
        }
        if (u.flags.w > 0.5) {
            float dither = fract(52.9829189 * fract(dot(pos.xy, float2(0.06711056, 0.00583715)))) - 0.5;
            out = (direct ? signal : srgbEncode(out)) + dither / 255;
        } else if (direct) {
            out = srgbDecode(signal);   // the target encodes to sRGB itself
        }
        return float4(out, 1);
    }
    """
}
