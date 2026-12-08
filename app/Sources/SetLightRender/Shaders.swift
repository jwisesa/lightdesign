/// MSL source, compiled at runtime. Struct layouts must match the Swift ones in Renderer.swift.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Frame { float4x4 view; float4x4 viewProj; float4 eye; float4 info; };   // info: lightCount, thirdEye, exposure
    struct Item  { float4x4 model; float4x4 normal; float4 color; float4 info; float4 cube[6]; };  // info.x: 0 diffuse, 1 emissive, 2 overlay
    struct Light { float4x4 shadowVP; float4 pos; float4 dir; float4 intensity; float4 params; float4 shadow; };   // shadow.z: cos^n exponent, 0 = default
    // pos.w: 1 = panel. dir.w: cos(cut). params: half beam rad, panel w, panel h, shadow slice (-1 none). shadow: filter radius m, tan(half fov)

    struct VOut { float4 position [[position]]; float3 world; float3 normal; float3 indirect; float2 uv; };
    // Item.info: y 1 per-vertex bounce / 2 ambient cube, z 1 textured / 2 textured with opacity, w has normal map
    constexpr sampler surfaceSampler(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));

    vertex VOut sceneVertex(uint vid [[vertex_id]], const device float3* pos [[buffer(0)]],
                            const device float3* nrm [[buffer(1)]], constant Frame& f [[buffer(2)]],
                            constant Item& it [[buffer(3)]], const device float3* ind [[buffer(5)]],
                            const device float2* uvs [[buffer(6)]]) {
        VOut o;
        o.uv = it.info.z > 0.5 ? uvs[vid] : float2(0);
        o.indirect = it.info.y > 0.5 && it.info.y < 1.5 ? ind[vid] : float3(0);
        float4 w = it.model * float4(pos[vid], 1);
        o.world = w.xyz;
        o.normal = (it.normal * float4(nrm[vid], 0)).xyz;
        o.position = f.viewProj * w;
        if (it.info.y > 1.5) {   // cube faces +x, -x, +y, -y, +z, -z, blended by the squared normal
            float3 n = normalize(o.normal), q = n * n;
            o.indirect = q.x * it.cube[n.x > 0 ? 0 : 1].rgb + q.y * it.cube[n.y > 0 ? 2 : 3].rgb + q.z * it.cube[n.z > 0 ? 4 : 5].rgb;
        }
        return o;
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

    static float shadowFactor(constant Light& l, float3 p, float3 n, depth2d_array<float> maps) {
        int slice = int(l.params.w);
        if (slice < 0) return 1;
        float dist = length(l.pos.xyz - p);
        // normal offset of about two texels against acne
        float4 c = l.shadowVP * float4(p + n * (0.005 + dist * l.shadow.y * 4.0 / 2048.0), 1);
        if (c.w <= 0) return 1;
        float3 q = c.xyz / c.w;
        float2 uv = float2(q.x, -q.y) * 0.5 + 0.5;
        if (any(uv < 0) || any(uv > 1) || q.z > 1) return 1;
        constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
        float radius = max(1.0 / 2048.0, l.shadow.x / (2.0 * l.shadow.y * c.w));
        int taps = l.pos.w > 0.5 ? 24 : 8;
        float sum = 0;
        for (int i = 0; i < taps; i++) {
            float r = sqrt((i + 0.5) / taps) * radius, a = i * 2.39996323;
            sum += maps.sample_compare(s, uv + r * float2(cos(a), sin(a)), slice, q.z);
        }
        return sum / taps;
    }

    static float3 illuminance(constant Light& l, float3 p, float3 n, depth2d_array<float> maps) {
        float3 axis = l.dir.xyz;
        float e = 0;
        if (l.pos.w > 0.5) {
            // Lambertian rectangle as 4x4 point emitters
            float3 up = abs(axis.y) > 0.99 ? float3(0, 0, 1) : float3(0, 1, 0);
            float3 right = normalize(cross(axis, up));
            up = cross(right, axis);
            for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) {
                float3 sp = l.pos.xyz + right * ((i + 0.5) / 4 - 0.5) * l.params.y + up * ((j + 0.5) / 4 - 0.5) * l.params.z;
                float3 d = sp - p;
                float d2 = max(dot(d, d), 0.01);
                float3 w = d * rsqrt(max(dot(d, d), 1e-8));
                float ca = max(dot(axis, -w), 0.0);
                e += max(dot(n, w), 0.0) * (l.shadow.z > 0 ? pow(ca, l.shadow.z) : ca) / d2;
            }
            e /= 16;
        } else {
            float3 d = l.pos.xyz - p;
            float d2 = max(dot(d, d), 0.01);
            float3 w = normalize(d);
            float cosT = dot(axis, -w);
            if (l.shadow.z > 0) {
                e = pow(max(cosT, 0.0), l.shadow.z) * max(dot(n, w), 0.0) / d2;
            } else {
                if (cosT < l.dir.w) return 0;
                float t = acos(clamp(cosT, -1.0, 1.0)) / l.params.x;
                e = exp(-0.69314718 * t * t) * max(dot(n, w), 0.0) / d2;
            }
        }
        if (e <= 0) return 0;
        return l.intensity.xyz * e * shadowFactor(l, p, n, maps);
    }

    struct Patch { float4 center; float4 normal; float4 du; float4 dv; };   // center.w: area

    // Direct lux on each patch, 2x2 points, with the same function the surfaces are shaded with.
    kernel void patchDirect(uint i [[thread_position_in_grid]], const device Patch* patches [[buffer(0)]],
                            device float3* out [[buffer(1)]], constant uint& count [[buffer(2)]],
                            constant Light* lights [[buffer(4)]], depth2d_array<float> maps [[texture(0)]]) {
        Patch q = patches[i];
        float3 e = 0;
        for (int k = 0; k < 4; k++) {
            float3 p = q.center.xyz + q.du.xyz * ((k & 1) ? 0.25 : -0.25) + q.dv.xyz * ((k & 2) ? 0.25 : -0.25);
            for (uint l = 0; l < count; l++) e += illuminance(lights[l], p, q.normal.xyz, maps);
        }
        out[i] = e / 4;
    }

    static float bounceTerm(float3 x, float3 xn, float area, float3 p, float3 n) {
        float3 d = x - p;
        float r2 = max(dot(d, d), 1e-8);
        return max(dot(n, d), 0.0) * max(-dot(xn, d), 0.0) * area / (M_PI_F * r2 * r2);
    }

    // Twin of Radiosity.gather.
    kernel void gatherIndirect(uint vid [[thread_position_in_grid]], const device Patch* patches [[buffer(0)]],
                               device float3* out [[buffer(1)]], constant uint& count [[buffer(2)]],
                               const device float3* pos [[buffer(3)]], const device float3* nrm [[buffer(4)]],
                               constant Item& it [[buffer(5)]], const device float3* M [[buffer(6)]]) {
        float3 p = (it.model * float4(pos[vid], 1)).xyz;
        float3 n = normalize((it.normal * float4(nrm[vid], 0)).xyz);
        float3 sum = 0;
        for (uint j = 0; j < count; j++) {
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
            sum += M[j] * k;
        }
        out[vid] = sum;
    }

    // Monitor: rgb = luminance cd/m2, a = view depth in metres.
    // Third eye: rgb = exposed linear (overlays: display linear), a = 1 for overlays.
    struct FOut { float4 color [[color(0)]]; uint mask [[sample_mask]]; };

    fragment FOut sceneFragment(VOut in [[stage_in]], constant Frame& f [[buffer(2)]], constant Item& it [[buffer(3)]],
                                constant Light* lights [[buffer(4)]], depth2d_array<float> maps [[texture(0)]],
                                texture2d<float> albedoMap [[texture(1)]], texture2d<float> normalMap [[texture(2)]]) {
        bool third = f.info.y > 0.5;
        float depth = -(f.view * float4(in.world, 1)).z;
        depth = abs(depth);
        uint mask = 0xF;   // 4x MSAA; alpha holds depth, so opacity becomes sample coverage
        if (it.info.x > 1.5) return { float4(it.color.rgb, third ? 1.0 : depth), mask };
        float3 n = normalize(in.normal);
        float3 v = normalize(f.eye.xyz - in.world);
        float3 albedo = it.color.rgb;
        if (it.info.z > 0.5) {
            float4 t = albedoMap.sample(surfaceSampler, in.uv);
            albedo *= t.rgb;
            if (it.info.z > 1.5) {
                float dither = fract(52.9829189 * fract(dot(floor(in.position.xy), float2(0.06711056, 0.00583715))));
                mask = (1u << uint(clamp(t.a * 4 + dither, 0.0, 4.0))) - 1;
            }
            // two-sided: hair cards, and the inside of collars and cuffs
            if (dot(n, v) < (it.info.z > 1.5 ? 0.0 : -0.05)) n = -n;
            if (it.info.w > 0.5) n = mappedNormal(n, in.world, in.uv, normalMap.sample(surfaceSampler, in.uv).xyz * 2 - 1);
        } else if (dot(n, v) < -0.05) {
            // Winding-independent back-face removal, so walls between the eye and the set disappear.
            discard_fragment();
        }
        float3 c;
        if (it.info.x > 0.5) {
            c = it.color.rgb;
        } else {
            float3 e = 0;
            for (int i = 0; i < int(f.info.x); i++) e += illuminance(lights[i], in.world, n, maps);
            c = albedo * (e + in.indirect) / M_PI_F;
        }
        if (third) {
            // fixed exposure plus a viewing fill so the set stays readable with no lights (not part of the lighting sim)
            float fill = 0.05 + 0.10 * max(dot(n, v), 0.0) + 0.04 * n.y;
            return { float4(c * f.info.z + (it.info.x > 0.5 ? float3(0) : albedo * fill), 0), mask };
        }
        return { float4(c, depth), mask };
    }

    struct Post { float4 rect; float4 p; float4 flags; };
    // rect: viewport origin xy, size zw (px). p: exposure k, coc at infinity px (diameter), focus m. flags: thirdEye, falseColor, linearOut, encodeSRGB

    vertex float4 postVertex(uint vid [[vertex_id]]) {
        return float4(float2((vid << 1) & 2, vid & 2) * 2 - 1, 0, 1);
    }

    static float cocRadius(float depth, constant Post& u) {
        return min(32.0, 0.5 * u.p.y * abs(1 - u.p.z / max(depth, 0.01)));
    }

    // Gather over the centre pixel's blur disc.
    // ponytail: a blurred foreground does not spread over a sharp background; add a tile-max CoC pass if that shows.
    static float3 depthOfField(texture2d<float> tex, float2 px, constant Post& u) {
        constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
        float4 centre = tex.read(uint2(px));
        float radius = cocRadius(centre.a, u);
        if (radius < 0.5) return centre.rgb;
        int count = int(clamp(M_PI_F * radius * radius * 1.5, 16.0, 220.0));
        float3 sum = 0;
        float total = 0;
        // per-pixel rotation turns undersampling rings into fine noise
        float spin = fract(52.9829189 * fract(dot(floor(px), float2(0.06711056, 0.00583715)))) * 6.2831853;
        float reach = radius + 0.5;
        for (int i = 0; i < count; i++) {
            float r = sqrt((i + 0.5) / count) * reach, a = i * 2.39996323 + spin;
            float4 t = tex.sample(s, px + r * float2(cos(a), sin(a)));
            float other = cocRadius(t.a, u);
            if (t.a > centre.a) other = min(other, radius);   // farther samples spread no wider than the centre
            else other = min(other, 32.0);
            float w = clamp(other + 0.5 - r, 0.0, 1.0);
            sum += t.rgb * w;
            total += w;
        }
        return total > 0 ? sum / total : centre.rgb;
    }

    // ACES fit (Narkowicz); input scaled so 0.18 maps to 0.18 display linear (0.46 sRGB)
    static float3 toneMap(float3 x) {
        x *= 0.72;
        return saturate(x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14));
    }

    static float3 srgbEncode(float3 c) {
        return select(1.055 * pow(c, float3(1 / 2.4)) - 0.055, c * 12.92, c <= 0.0031308);
    }
    static float3 srgbDecode(float3 c) {
        return select(pow((c + 0.055) / 1.055, float3(2.4)), c / 12.92, c <= 0.04045);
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

    fragment float4 postFragment(float4 pos [[position]], constant Post& u [[buffer(0)]], texture2d<float> tex [[texture(0)]]) {
        float2 px = pos.xy - u.rect.xy;
        float3 out;   // display linear
        if (u.flags.x > 0.5) {
            float4 t = tex.read(uint2(px));
            if (u.flags.z > 0.5) return float4(t.rgb, 1);
            out = mix(toneMap(t.rgb), saturate(t.rgb), saturate(t.a));
        } else {
            float3 c = depthOfField(tex, px, u) * u.p.x;
            if (u.flags.z > 0.5) return float4(c, 1);
            out = u.flags.y > 0.5 ? srgbDecode(falseColor(dot(c, float3(0.2126, 0.7152, 0.0722)))) : toneMap(c);
        }
        if (u.flags.w > 0.5) {
            float dither = fract(52.9829189 * fract(dot(pos.xy, float2(0.06711056, 0.00583715)))) - 0.5;
            out = srgbEncode(out) + dither / 255;
        }
        return float4(out, 1);
    }
    """
}
