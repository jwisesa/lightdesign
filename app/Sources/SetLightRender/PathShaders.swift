/// MSL of the path tracer (PHASE4 F). `Shaders.common` supplies Light, Aperture, ggx, intensityToward and sunGate.
/// Struct layouts must match the Swift ones in PathTracer.swift.
enum PathShaders {
    static let source = "#include <metal_stdlib>\n#include <metal_raytracing>\nusing namespace metal;\nusing namespace metal::raytracing;\n" + Shaders.common + """

    // flags: 1 room face, 2 shadow rays pass (fixture head), 4 emitter already counted as a light
    // grip.x: 0 none, 1 flag, 2 board, 3 diffusion frame, 4 net; grip.y: reflectance or transmission; frames: z the part of it that goes straight on, w reflectance
    struct Instance {
        const device float3* positions; const device float3* normals; const device float2* uvs; const device float3* colors;
        const device uint* indices; texture2d<float> albedo;
        float4x4 model; float4x4 normal; float4 color; float4 info; float4 shade; float4 grip; uint4 flags;
    };
    // lens: tan half fov x, y, aperture radius m, focus m. iris: blades, rotation, width/height, firefly clamp cd/m2.
    // sky: rgb cd/m2 of a miss, w 1 = the environment lights the set. env: cd/m2 per unit, rotation, present
    struct Trace { float4x4 camera; float4 lens; float4 iris; float4 sky; float4 env; uint4 size; uint4 counts; };
    // size: width, height, first row, probe rays. counts: lights, apertures, open windows
    struct Bump { texture2d<float> map; texture2d<float> surf; };   // normal and roughness maps per instance; flags.y says what surf is
    struct Probe { float4 origin; float4 direction; };

    struct Rng {
        uint state;
        float next() {
            state = state * 747796405u + 2891336453u;
            uint w = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
            return min(float((w >> 22u) ^ w) / 4294967296.0, 0.99999994);
        }
    };
    static uint hash(uint v) { v = (v ^ 61u) ^ (v >> 16); v *= 9u; v ^= v >> 4; v *= 0x27d4eb2du; return v ^ (v >> 15); }

    static void basis(float3 n, thread float3& t, thread float3& b) {
        t = normalize(cross(n, abs(n.y) > 0.9 ? float3(1, 0, 0) : float3(0, 1, 0)));
        b = cross(n, t);
    }
    constexpr sampler albedoSampler(filter::linear, mip_filter::linear, address::repeat);

    struct Hit {
        float t; float3 p, ng, n, ns, smooth, albedo; float4 shade; float4 grip; uint flags; float kind; float alpha; bool textured; bool cutout; float shine; float2 uv; float3 tu, tv; bool mapped;
    };

    // Skin micro-relief: value noise on the mesh itself, cells about 1.2 mm (ASSUMED look, not a measured skin).
    static float lattice(int3 c) { return float(hash(uint(c.x) * 73856093u ^ uint(c.y) * 19349663u ^ uint(c.z) * 83492791u)) / 4294967296.0; }
    static float noise3(float3 p) {
        float3 f = fract(p), u = f * f * (3 - 2 * f);
        int3 c = int3(floor(p));
        float x00 = mix(lattice(c), lattice(c + int3(1, 0, 0)), u.x), x10 = mix(lattice(c + int3(0, 1, 0)), lattice(c + int3(1, 1, 0)), u.x);
        float x01 = mix(lattice(c + int3(0, 0, 1)), lattice(c + int3(1, 0, 1)), u.x), x11 = mix(lattice(c + int3(0, 1, 1)), lattice(c + int3(1, 1, 1)), u.x);
        return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z);
    }

    static Hit surface(const device Instance* all, uint id, uint prim, float2 bc, float3 origin, float3 dir, float t) {
        const device Instance& it = all[id];
        Hit h;
        uint3 i = uint3(it.indices[3 * prim], it.indices[3 * prim + 1], it.indices[3 * prim + 2]);
        float3 w = float3(1 - bc.x - bc.y, bc.x, bc.y);
        float3 v0 = (it.model * float4(it.positions[i.x], 1)).xyz, v1 = (it.model * float4(it.positions[i.y], 1)).xyz,
               v2 = (it.model * float4(it.positions[i.z], 1)).xyz;
        float3 n0 = normalize((it.normal * float4(it.normals[i.x], 0)).xyz), n1 = normalize((it.normal * float4(it.normals[i.y], 0)).xyz),
               n2 = normalize((it.normal * float4(it.normals[i.z], 0)).xyz);
        h.t = t;
        h.p = origin + dir * t;
        h.n = normalize(n0 * w.x + n1 * w.y + n2 * w.z);
        float3 g = cross(v1 - v0, v2 - v0);
        h.ng = length_squared(g) > 0 ? normalize(g) : h.n;
        if (dot(h.ng, h.n) < 0) h.ng = -h.ng;   // the winding is not trusted; the vertex normals are
        // shadows start on the smooth surface the normals describe (Hanika), as in the raster pass
        h.smooth = w.x * (h.p - min(dot(h.p - v0, n0), 0.0) * n0) + w.y * (h.p - min(dot(h.p - v1, n1), 0.0) * n1)
                 + w.z * (h.p - min(dot(h.p - v2, n2), 0.0) * n2);
        h.albedo = it.color.rgb;
        if (it.color.w > 1.5) h.albedo *= it.colors[i.x] * w.x + it.colors[i.y] * w.y + it.colors[i.z] * w.z;
        h.alpha = 1;
        h.textured = it.info.z > 0.5; h.cutout = it.info.z > 1.5;
        if (h.textured) {
            float2 uv = it.uvs[i.x] * w.x + it.uvs[i.y] * w.y + it.uvs[i.z] * w.z;
            float4 tex = it.albedo.sample(albedoSampler, uv, level(0));
            h.albedo *= tex.rgb;
            if (it.info.z > 1.5) h.alpha = tex.a;
        }
        h.shade = it.shade;
        h.grip = it.grip;
        h.flags = it.flags.x;
        h.kind = it.info.x;
        h.mapped = false;
        if (it.info.w > 0.5 && h.textured) {   // tangent frame from the triangle's own UVs
            float2 d1 = it.uvs[i.y] - it.uvs[i.x], d2 = it.uvs[i.z] - it.uvs[i.x];
            float det = d1.x * d2.y - d2.x * d1.y;
            if (abs(det) > 1e-12) {
                float3 e1 = v1 - v0, e2 = v2 - v0, du = (e1 * d2.y - e2 * d1.y) / det, dv = (e2 * d1.x - e1 * d2.x) / det;
                h.tu = du - h.n * dot(h.n, du);
                h.tv = dv - h.n * dot(h.n, dv);
                h.mapped = length_squared(h.tu) > 0 && length_squared(h.tv) > 0;
                h.uv = it.uvs[i.x] * w.x + it.uvs[i.y] * w.y + it.uvs[i.z] * w.z;
            }
        }
        if (it.shade.z > 0.5) {   // skin: pores and uneven oil
            float3 q = (it.positions[i.x] * w.x + it.positions[i.y] * w.y + it.positions[i.z] * w.z) * 850;
            float c = noise3(q);
            float3 grad = float3(noise3(q + float3(0.5, 0, 0)), noise3(q + float3(0, 0.5, 0)), noise3(q + float3(0, 0, 0.5))) - c;
            grad = (it.normal * float4(grad, 0)).xyz;
            h.n = normalize(h.n - (grad - h.n * dot(h.n, grad)) * 0.24);
            h.shade.x = clamp(h.shade.x * (0.65 + 0.5 * noise3(q * 0.12)), 0.2, 0.9);
        }
        h.shine = it.shade.z > 0.5 && h.textured ? smoothstep(0.04, 0.16, dot(h.albedo / max(it.color.rgb, 1e-3), float3(0.2126, 0.7152, 0.0722))) : 1.0;
        return h;
    }

    static bool inAperture(float3 p, constant Aperture* holes, uint count) {
        for (uint i = 0; i < count; i++) {
            float3 u = holes[i].u.xyz, v = holes[i].v.xyz, q = p - holes[i].origin.xyz;
            float x = dot(q, u) / dot(u, u), y = dot(q, v) / dot(v, v);
            if (abs(dot(q, normalize(cross(u, v)))) < 0.01 && x > 0 && x < 1 && y > 0 && y < 1) return true;
        }
        return false;
    }

    typedef intersector<triangle_data, instancing> Tracer;

    // 0 when something is in the way; nets dim, and fixture heads, window panes and openings let the ray through.
    // mask: which instances count, from distance `done` on.
    static float visibility(float3 origin, float3 dir, float done, float far, uint mask, instance_acceleration_structure scene,
                            const device Instance* all, constant Aperture* holes, uint apertures, thread Rng& rng) {
        Tracer isect;
        isect.assume_geometry_type(geometry_type::triangle);
        isect.force_opacity(forced_opacity::opaque);
        float T = 1;
        for (int k = 0; k < 16; k++) {
            ray r(origin, dir, done, far);
            auto hit = isect.intersect(r, scene, mask);
            if (hit.type == intersection_type::none) return T;
            const device Instance& it = all[hit.instance_id];
            if (it.flags.x == 0 && it.grip.x < 0.5 && it.info.z < 1.5) return 0;   // a plain opaque blocker
            Hit h = surface(all, hit.instance_id, hit.primitive_id, hit.triangle_barycentric_coord, origin, dir, hit.distance);
            done = hit.distance + 1e-4;
            if (h.flags & 6) continue;
            if (h.grip.x > 0.5) {
                if (dot(dir, h.n) >= 0) continue;           // grip faces count once, from the front
                T *= h.grip.x > 3.5 ? h.grip.y : h.grip.x > 2.5 ? h.grip.z : 0.0;
                if (T <= 0) return 0;
                continue;
            }
            if ((h.flags & 1) && inAperture(h.p, holes, apertures)) continue;
            if (h.alpha < 1 && rng.next() >= h.alpha) continue;
            if (h.textured && !h.cutout && hit.distance < 0.008 && dot(dir, h.n) > 0) continue;   // leaving through that same inner layer
            return 0;
        }
        return 0;
    }

    // Next event estimation: every light once, or `one` picked by what it would give unblocked. n: shading normal; f0 and alpha as the raster's surface.
    static float3 direct(Hit h, float3 n, float3 v, float3 albedo, constant Trace& u, constant Light* lights,
                         instance_acceleration_structure scene, const device Instance* all, constant Aperture* holes, texture2d_array<float> ies, thread Rng& rng, bool one = false) {
        float3 sum = 0;
        float alpha = h.shade.x * h.shade.x;
        float3 from = h.smooth + h.ng * max(2e-4, 1e-5 * length(h.p));
        uint first = 0, last = u.counts.x;
        float share = 1;
        if (one && last > 2) {
            float total = 0, best = 0;
            for (uint k = 0; k < u.counts.x; k++) {   // reservoir of one
                constant Light& l = lights[k];
                float3 d = l.pos.xyz - h.p;
                float w = dot(l.intensity.xyz, float3(0.2126, 0.7152, 0.0722));
                // the floor keeps lights whose centre does not reach the point but whose edge may
                if (l.pos.w < 1.5) w *= max(iesIntensity(l, -normalize(d), ies), 0.05) / max(dot(d, d), 0.01);
                total += w;
                if (rng.next() * total < w) { first = k; best = w; }
            }
            if (best <= 0) return 0;
            last = first + 1;
            share = total / best;
        }
        for (uint k = first; k < last; k++) {
            constant Light& l = lights[k];
            float3 axis = l.dir.xyz, w, t, b;
            float3 E;       // irradiance on a surface facing w
            float far, clear;   // up to `clear` everything blocks, from there on only grips
            if (l.pos.w > 1.5) {   // the sun: a cone of 0.265 degrees
                basis(-axis, t, b);
                float r = 0.0046251 * sqrt(rng.next()), a = 2 * M_PI_F * rng.next();
                w = normalize(-axis + (t * cos(a) + b * sin(a)) * r);
                if (l.params.y > 0.5 && sunGate(h.p, w, int(l.params.z), holes) < 0.5) continue;
                E = l.intensity.xyz;
                far = clear = 1000;
            } else {
                float3 sp;
                if (l.pos.w > 0.5) {   // panel: a point on the rectangle
                    float3 up = abs(axis.y) > 0.99 ? float3(0, 0, 1) : float3(0, 1, 0);
                    float3 right = normalize(cross(axis, up));
                    up = cross(right, axis);
                    sp = l.pos.xyz + right * (rng.next() - 0.5) * l.params.y + up * (rng.next() - 0.5) * l.params.z;
                } else {               // spot: a disc the size of its reflector mouth or lens
                    basis(axis, t, b);
                    float r = 0.5 * l.shadow.x * sqrt(rng.next()), a = 2 * M_PI_F * rng.next();
                    sp = l.pos.xyz + (t * cos(a) + b * sin(a)) * r;
                }
                float3 d = sp - h.p;
                float d2 = dot(d, d), dist = sqrt(d2);
                w = d / max(dist, 1e-6);
                float k0 = iesIntensity(l, -w, ies) / max(d2, 0.01);
                if (k0 <= 0) continue;
                E = l.intensity.xyz * k0 * exp(-l.intensity.w * dist);
                clear = dist - min(0.25, 0.5 * dist);   // as the shadow maps' near plane: clears the fixture's own stand
                far = dist - 0.001;
            }
            float nl = dot(n, w);
            // skin: wrapped diffuse, red furthest (ASSUMED widths, a stand-in for subsurface scattering)
            float3 wrap = h.shade.z > 0.5 ? float3(0.22, 0.1, 0.05) : float3(0);
            if (nl <= -wrap.x) continue;   // the shadow ray, not the flat facet, decides: no faceted terminator
            float3 wrapped = saturate((float3(nl) + wrap) / ((1 + wrap) * (1 + wrap)));
            float3 f = albedo * (1 - h.shade.y) * (wrapped / M_PI_F);
            nl = max(nl, 0.0);
            if (alpha > 0 && nl > 0) f += float3(ggx(n, v, w, alpha, h.shade.y) * h.shine);
            if (l.params.w >= 0) {   // a light with shadows switched off is not blocked
                float seen = visibility(from, w, 0, clear, 0xFF, scene, all, holes, u.counts.y, rng);
                if (seen > 0 && far > clear) seen *= visibility(from, w, clear, far, 6, scene, all, holes, u.counts.y, rng);
                if (seen <= 0) continue;
                E *= seen;
            }
            sum += f * E;
        }
        return sum * share;
    }

    static float3 environment(float3 d, constant Trace& u, texture2d<float> env) {
        constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 uv = float2(fract(-(atan2(d.x, d.z) + u.env.y) / (2 * M_PI_F)), acos(clamp(d.y, -1.0, 1.0)) / M_PI_F);
        return env.sample(s, uv, level(0)).rgb * u.env.x;
    }

    // accum: rgb sum of luminance, w sum of first-hit view depth. stats: sum of squared luminance, samples taken.
    kernel void pathKernel(uint2 id [[thread_position_in_grid]], constant Trace& u [[buffer(0)]],
                           instance_acceleration_structure scene [[buffer(1)]], const device Instance* all [[buffer(2)]],
                           constant Light* lights [[buffer(3)]], constant Aperture* holes [[buffer(4)]],
                           device float4* accum [[buffer(5)]], device float2* stats [[buffer(6)]],
                           const device Probe* probes [[buffer(7)]], texture2d<float> env [[texture(0)]],
                           texture2d_array<float> ies [[texture(6)]], const device Bump* bumps [[buffer(8)]],
                           device float4* guide [[buffer(9)]]) {
        uint2 px = uint2(id.x, id.y + u.size.z);
        uint index = px.y * u.size.x + px.x;
        Rng rng = { hash(index ^ hash(uint(stats[index].y) * 0x9e3779b9u + 1u)) };
        rng.next();
        float3 origin, dir, forward = -u.camera[2].xyz;
        if (u.size.w > 0) {
            origin = probes[index].origin.xyz;
            dir = probes[index].direction.xyz;
        } else {
            float2 q = (float2(px) + float2(rng.next(), rng.next())) / float2(u.size.xy) * float2(2, -2) + float2(-1, 1);
            float3 focus = float3(q.x * u.lens.x, q.y * u.lens.y, -1) * u.lens.w;   // on the focus plane, camera space
            float2 a;
            float r1 = rng.next(), r2 = rng.next();
            if (u.iris.x > 2) {   // inside the blade polygon
                float side = 2 * M_PI_F / u.iris.x, k = floor(rng.next() * u.iris.x), s = sqrt(r1);
                float a0 = u.iris.y + side * k, a1 = a0 + side;
                a = float2(cos(a0), sin(a0)) * s * (1 - r2) + float2(cos(a1), sin(a1)) * s * r2;
            } else {
                a = sqrt(r1) * float2(cos(2 * M_PI_F * r2), sin(2 * M_PI_F * r2));
            }
            float3 lens = float3(a.x * u.iris.z, a.y, 0) * u.lens.z;
            origin = (u.camera * float4(lens, 1)).xyz;
            dir = normalize((u.camera * float4(focus - lens, 0)).xyz);
        }

        Tracer isect;
        isect.assume_geometry_type(geometry_type::triangle);
        isect.force_opacity(forced_opacity::opaque);
        float3 radiance = 0, through = 1;
        float depth = 1000, near = 0.05;
        float3 firstAlbedo = 1, firstNormal = 0;   // what the denoiser steers by
        int bounce = 0;
        bool first = true;
        for (int step = 0; step < 24; step++) {
            ray r(origin, dir, near, INFINITY);
            auto hit = isect.intersect(r, scene, 1);
            float3 add = 0;
            if (hit.type == intersection_type::none) {
                if (u.env.z > 0.5 && (bounce == 0 || u.sky.w > 0.5)) add = environment(dir, u, env);
                else add = dir.y > 0 ? u.sky.rgb : float3(0);   // upper hemisphere only, as the raster's sky * (0.5 + 0.5 n.y)
                add *= through;
                if (bounce > 0) add *= min(1.0, u.iris.w / max(dot(add, float3(0.2126, 0.7152, 0.0722)), 1e-9));
                radiance += add;
                break;
            }
            Hit h = surface(all, hit.instance_id, hit.primitive_id, hit.triangle_barycentric_coord, origin, dir, hit.distance);
            if (h.mapped) {   // only where the path shades: shadow rays have no use for it
                float3 m = bumps[hit.instance_id].map.sample(albedoSampler, h.uv, level(0)).xyz * 2 - 1;
                h.n = normalize(normalize(h.tu) * m.x - normalize(h.tv) * m.y + h.n * m.z);   // v runs down the image
            }
            // pass-through surfaces keep the path going without counting a bounce
            bool pass = false;
            float3 v = -dir;
            if (h.grip.x > 0.5) {
                pass = dot(dir, h.n) >= 0;
                if (!pass && h.grip.x > 3.5) { through *= h.grip.y; pass = true; }
                else if (!pass && h.grip.x > 2.5) pass = rng.next() < h.grip.z;
            } else if (h.flags & 1) {
                // room faces are one-sided, and have the window openings cut out
                pass = dot(v, h.n) < -0.05 || inAperture(h.p, holes, u.counts.z);
            } else if (h.alpha < 1) {
                pass = rng.next() >= h.alpha;
            } else if (h.textured && !h.cutout && h.shade.z < 0.5 && bounce == 0 && dot(v, h.n) < -0.35) {
                pass = true;   // an inner layer of cloth poking through when the mesh is rounded
            } else if (!h.textured && bounce == 0 && h.kind < 0.5) {
                pass = dot(v, h.n) < -0.05;   // as the raster: back faces do not hide the set from the camera
            }
            uint surf = all[hit.instance_id].flags.y;
            if (surf > 0 && h.textured) {
                float2 uv = h.mapped ? h.uv : float2(0);
                float4 s = bumps[hit.instance_id].surf.sample(albedoSampler, uv, level(0));
                if (surf == 1) {   // Poly Haven ARM: occlusion, roughness, metal
                    h.shade.x = clamp(s.g, 0.12, 1.0);
                    // a metal reflects its own colour: black steel stays black
                    h.shade.y = mix(0.04, dot(h.albedo, float3(0.2126, 0.7152, 0.0722)), s.b);
                } else {           // Rocketbox specular map: how much this texel shines
                    h.shine *= saturate(s.r * 2.2);
                    if (h.shade.z < 0.5) { h.shade.x = mix(0.75, 0.4, s.r); h.shade.y = 0.035; }
                }
            }
            // finish: painted walls and floors are never one flat value (ASSUMED +-7% over 10 cm to 1 m)
            if (u.counts.w > 0 && (h.flags & 1) && !h.textured) {
                float m = noise3(h.p * 1.3) * 0.55 + noise3(h.p * 4.7) * 0.3 + noise3(h.p * 17.0) * 0.15;
                h.albedo *= 1 + (m - 0.5) * 0.14;
            }
            if (pass) {
                near = hit.distance + 1e-4;
                continue;
            }
            if (first) {
                first = false;
                depth = min(dot(h.p - u.camera[3].xyz, forward), 1000.0);
                if (h.kind < 0.5 && h.grip.x < 0.5) firstAlbedo = h.albedo;
                firstNormal = dot(h.n, dir) > 0 ? -h.n : h.n;
            }
            if (h.kind > 0.5) {   // emissive; indirect rays skip what is already a light
                if (bounce == 0 || !(h.flags & 4)) {
                    add = through * h.albedo;
                    if (bounce > 0) add *= min(1.0, u.iris.w / max(dot(add, float3(0.2126, 0.7152, 0.0722)), 1e-9));
                    radiance += add;
                }
                break;
            }
            float3 n = h.n, ng = h.ng, albedo = h.albedo;
            if (h.grip.x > 2.5) {
                // a diffusion frame scatters what did not go straight on: through to its far side, or back
                float across = h.grip.y - h.grip.z, all_ = across + h.grip.w;
                bool far = rng.next() * all_ < across;
                n = far ? -h.n : h.n; ng = n; albedo = float3(all_ / max(1 - h.grip.z, 1e-3)); v = n;
                h.shade = float4(0);
                if (far) h.p -= h.n * 0.004;
                h.smooth = h.p;
            } else {
                if (dot(ng, v) < 0) ng = -ng;
                if (dot(n, v) < (h.alpha < 1 ? 0.0 : -0.05)) n = -n;
                if (h.grip.x > 0.5) albedo = float3(h.grip.y);
            }
            h.ng = ng;
            add = through * direct(h, n, v, albedo, u, lights, scene, all, holes, ies, rng, bounce > 0);
            if (bounce > 0) add *= min(1.0, u.iris.w / max(dot(add, float3(0.2126, 0.7152, 0.0722)), 1e-9));
            radiance += add;
            if (bounce == 5) break;

            // next direction: cosine, mixed with the GGX half vector on glossy surfaces
            float alpha = h.shade.x * h.shade.x, ps = alpha > 0 ? 0.25 : 0.0;
            float3 t, b;
            basis(n, t, b);
            float3 w;
            float r1 = rng.next(), phi = 2 * M_PI_F * rng.next();
            if (rng.next() < ps) {
                float c = sqrt((1 - r1) / (1 + (alpha * alpha - 1) * r1)), s = sqrt(max(1 - c * c, 0.0));
                float3 hv = t * (s * cos(phi)) + b * (s * sin(phi)) + n * c;
                w = reflect(-v, hv);
            } else {
                float s = sqrt(r1);
                w = t * (s * cos(phi)) + b * (s * sin(phi)) + n * sqrt(max(1 - r1, 0.0));
            }
            float nl = dot(n, w);
            if (nl <= 0 || dot(ng, w) <= 0) break;
            float pdf = (1 - ps) * nl / M_PI_F;
            float3 f = albedo * (1 - h.shade.y) * (nl / M_PI_F);
            if (alpha > 0) {
                float3 hv = normalize(v + w);
                float nh = saturate(dot(n, hv)), k = nh * nh * (alpha * alpha - 1) + 1;
                pdf += ps * alpha * alpha / (M_PI_F * k * k) * nh / max(4 * dot(v, hv), 1e-4);
                f += float3(ggx(n, v, w, alpha, h.shade.y) * h.shine);
            }
            through *= f / max(pdf, 1e-6);
            bounce++;
            if (bounce > 3) {
                float p = clamp(max(through.x, max(through.y, through.z)), 0.05, 1.0);
                if (rng.next() >= p) break;
                through /= p;
            }
            origin = h.p + ng * max(2e-4, 1e-5 * length(h.p));
            dir = w;
            near = 0;
        }
        if (!isfinite(radiance.x + radiance.y + radiance.z)) radiance = 0;
        float y = dot(radiance, float3(0.2126, 0.7152, 0.0722));
        accum[index] += float4(radiance, depth);
        guide[2 * index] += float4(firstAlbedo, 0);
        guide[2 * index + 1] += float4(firstNormal, 0);
        stats[index] += float2(y * y, 1);
    }

    // Edge-avoiding a-trous filter (Dammertz 2010) on the light with the surface colour divided out, so textures stay sharp.
    // step: pixel spacing of this pass. rgb = light, w = variance of its mean.
    static float3 guideAlbedo(const device float4* guide, uint i, float n) { return max(guide[2 * i].rgb / n, float3(0.02)); }
    kernel void pathDemodulate(uint2 id [[thread_position_in_grid]], constant uint2& size [[buffer(0)]],
                               const device float4* accum [[buffer(1)]], const device float2* stats [[buffer(2)]],
                               const device float4* guide [[buffer(3)]], device float4* out [[buffer(4)]]) {
        if (any(id >= size)) return;
        uint i = id.y * size.x + id.x;
        float n = max(stats[i].y, 1.0);
        float3 c = accum[i].rgb / n, a = guideAlbedo(guide, i, n);
        float y = dot(c, float3(0.2126, 0.7152, 0.0722)), al = dot(a, float3(0.2126, 0.7152, 0.0722));
        out[i] = float4(c / a, max(stats[i].x / n - y * y, 0.0) / n / (al * al));
    }
    kernel void pathDenoise(uint2 id [[thread_position_in_grid]], constant uint2& size [[buffer(0)]], constant int& step [[buffer(1)]],
                            const device float4* accum [[buffer(2)]], const device float2* stats [[buffer(3)]],
                            const device float4* guide [[buffer(4)]], const device float4* src [[buffer(5)]], device float4* out [[buffer(6)]]) {
        if (any(id >= size)) return;
        uint i = id.y * size.x + id.x;
        float n = max(stats[i].y, 1.0), z = accum[i].w / n;
        float3 nrm = guide[2 * i + 1].xyz / n, L = float3(0.2126, 0.7152, 0.0722);
        float4 c = src[i];
        float var = 0;   // a 3x3 mean: one pixel's own variance is itself noisy
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            int2 q = clamp(int2(id) + int2(x, y), int2(0), int2(size) - 1);
            var += src[q.y * size.x + q.x].w / 9;
        }
        float sigma = 3 * sqrt(var) + 1e-4 * dot(c.rgb, L) + 1e-12;
        const float k[3] = { 0.375, 0.25, 0.0625 };
        float3 sum = 0;
        float vs = 0, ws = 0;
        for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
            int2 q = int2(id) + int2(x, y) * step;
            if (any(q < 0) || any(q >= int2(size))) continue;
            uint j = q.y * size.x + q.x;
            float m = max(stats[j].y, 1.0);
            float3 on = guide[2 * j + 1].xyz / m;
            float w = k[abs(x)] * k[abs(y)];
            if (j != i) {
                float nn = length(nrm) * length(on);
                w *= nn > 1e-6 ? pow(saturate(dot(nrm, on) / nn), 64.0) : (length(nrm) + length(on) < 1e-3 ? 1.0 : 0.0);
                w *= exp(-abs(z - accum[j].w / m) / (0.02 * z * step + 1e-3));
                w *= exp(-abs(dot(c.rgb - src[j].rgb, L)) / sigma);
            }
            sum += src[j].rgb * w;
            vs += src[j].w * w * w;
            ws += w;
        }
        out[i] = float4(sum / ws, vs / (ws * ws));
    }
    kernel void pathRemodulate(uint2 id [[thread_position_in_grid]], const device float4* accum [[buffer(0)]],
                               const device float2* stats [[buffer(1)]], const device float4* guide [[buffer(2)]],
                               const device float4* src [[buffer(3)]], texture2d<float, access::write> out [[texture(0)]]) {
        if (id.x >= out.get_width() || id.y >= out.get_height()) return;
        uint i = id.y * out.get_width() + id.x;
        float n = max(stats[i].y, 1.0);
        out.write(float4(min(src[i].rgb * guideAlbedo(guide, i, n), float3(60000)), accum[i].w / n), id);
    }

    kernel void pathResolve(uint2 id [[thread_position_in_grid]], const device float4* accum [[buffer(0)]],
                            const device float2* stats [[buffer(1)]], texture2d<float, access::write> out [[texture(0)]]) {
        uint index = id.y * out.get_width() + id.x;
        float4 mean = accum[index] / max(stats[index].y, 1.0);
        out.write(float4(min(mean.rgb, float3(60000)), mean.w), id);
    }
    """
}
