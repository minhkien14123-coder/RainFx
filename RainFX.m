// RainFX.m: giọt mưa bám ở hai mép màn hình cho game Metal/iOS (ARM64). Chạy riêng hoặc chung với SSR.m.
// Giữa màn hình sạch; giọt li ti, giọt méo và vài giọt trượt chậm. Không có nút trên màn hình.
// Build: -fobjc-arc, framework Foundation Metal QuartzCore
// Mặc định tự dò mưa. Muốn luôn mưa: thêm "Force Enable=true" vào Documents/rain.ini. Log: Documents/rain.log

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>

// Phải khớp với struct Params trong shader.
typedef struct {
    float time, aspect, rain, amount, size, speed, intensity;
    float refraction, lighting, trail, coverage;
    uint32_t hud;
} RainParams;

static RainParams gCfg = {
    .amount = 1, .size = 1, .speed = 1, .intensity = 1,
    .refraction = 0.035f, .lighting = 1, .trail = 0.6f, .coverage = 0.67f,
};

#define RAIN_MSL(...) @#__VA_ARGS__

static NSString *shaderSource(void) {
    return [@"#include <metal_stdlib>\nusing namespace metal;\n" stringByAppendingString:RAIN_MSL(
    typedef texture2d<float, access::sample> SrcTex;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    float luma(float3 c) { return dot(c, float3(0.299f, 0.587f, 0.114f)); }
    float3 sampleSrc(SrcTex s, float2 uv, float lod) {
        float4 c = s.sample(smp, uv, level(lod));
        return float3(c.r, c.g, c.b);
    }

struct Params {
    float time; float aspect; float rain; float amount; float size; float speed; float intensity;
    float refraction; float lighting; float trail; float coverage;
    uint hud;
};
struct Drop { float nx; float ny; float m; };
constant float TAU = 6.2831853f;

float hash12(float2 p) {
    float a = fract(p.x * 0.1031f);
    float b = fract(p.y * 0.1031f);
    float c = a;
    float d = a * (b + 33.33f) + b * (c + 33.33f) + c * (a + 33.33f);
    a += d; b += d; c += d;
    return fract((a + b) * c);
}
Drop noDrop() { Drop d; d.nx = 0.0f; d.ny = 0.0f; d.m = 0.0f; return d; }
Drop best(Drop a, Drop b) { if (b.m > a.m) return b; return a; }

float vnoise(float2 v) {
    float2 i = floor(v);
    float fx = v.x - i.x;
    float fy = v.y - i.y;
    fx = fx * fx * (3.0f - 2.0f * fx);
    fy = fy * fy * (3.0f - 2.0f * fy);
    return mix(mix(hash12(i), hash12(i + float2(1.0f, 0.0f)), fx),
               mix(hash12(i + float2(0.0f, 1.0f)), hash12(i + float2(1.0f, 1.0f)), fx), fy);
}

// ===== Kiểu 4 (bám): giọt méo đứng trên kính + dòng nước bò ngoằn ngoèo theo mọi hướng =====

// chỉ bám ở hai mép trái phải; Coverage = phần màn hình có mưa (0.67: mỗi mép 1/3, giữa sạch hẳn)
float edgeMask(float2 uv, constant Params &p) {
    if (p.coverage >= 0.99f) return 1.0f;
    float c = 0.5f * (1.0f - p.coverage);
    return smoothstep(c - 0.01f, c + 0.08f, fabs(uv.x - 0.5f));
}

// giọt bám: viền méo tự do, vài giọt dính chùm; đập vào rất nhanh rồi teo dần
Drop clingDrops(float2 pos, float cells, float t, float density, float radius, float life) {
    float2 q = pos * cells;
    float2 id = floor(q);
    float2 f = q - id;
    float cyc = t / life + hash12(id + float2(1.7f, 9.2f));
    float k = floor(cyc);
    float age = cyc - k;
    float2 sid = id + float2(fmod(k, 61.0f) * 13.0f, fmod(k, 47.0f) * 7.0f);
    if (hash12(sid) >= density) return noDrop();
    float h = hash12(sid + float2(2.1f, 4.4f));
    float r = radius * (0.45f + 0.55f * h * h) * (1.0f - 0.25f * smoothstep(0.5f, 1.0f, age));
    float dx = (f.x - 0.35f - 0.30f * hash12(sid + float2(8.3f, 1.1f))) / r;
    float dy = (f.y - 0.35f - 0.30f * hash12(sid + float2(3.9f, 6.7f))) / r;
    if (dx * dx + dy * dy > 5.0f) return noDrop();
    float ang = TAU * hash12(sid + float2(4.2f, 2.8f));
    float ca = cos(ang);
    float sa = sin(ang);
    float rx = (ca * dx + sa * dy) * (1.0f + 0.9f * hash12(sid + float2(6.6f, 0.4f)));
    float ry = ca * dy - sa * dx;
    float th = atan2(ry, rx);
    float len = sqrt(rx * rx + ry * ry);
    len *= 1.0f + 0.16f * sin(3.0f * th + 40.0f * h) + 0.09f * sin(5.0f * th + 90.0f * h);
    if (hash12(sid + float2(0.9f, 7.3f)) < 0.35f) {
        float bx = rx - 0.55f;
        float by = ry - 0.60f;
        len = min(len, sqrt(bx * bx + by * by) * 1.7f);
    }
    float2 nz = float2(rx, ry) * 1.9f + float2(h * 37.0f, h * 91.0f);
    len *= 0.66f + 0.68f * vnoise(nz) + 0.10f * (vnoise(nz * 2.7f) - 0.5f);
    float l0 = max(sqrt(dx * dx + dy * dy), 0.001f);
    float rl = min(len, 1.0f);
    Drop d;
    d.nx = dx / l0 * rl;
    d.ny = dy / l0 * rl;
    d.m = (1.0f - smoothstep(0.86f, 1.0f, len)) * smoothstep(0.0f, 0.012f, age) * (1.0f - smoothstep(0.70f, 1.0f, age)) * (0.70f + 0.30f * hash12(sid + float2(9.9f, 1.2f)));
    return d;
}

// đường chảy của một dòng nước: cong chung + lượn nhiễu lớn nhỏ, không lặp theo hình sin
float flowPath(float s, float L, float bend, float h) {
    float c = s / L - 0.5f;
    return bend * c * c + 0.13f * (vnoise(float2(s * 5.5f, h * 53.0f)) - 0.5f) + 0.012f * (vnoise(float2(s * 21.0f, h * 17.0f)) - 0.5f);
}

// dòng nước bò: hướng ngẫu nhiên, khựng rồi trượt không đều, kéo vệt mảnh đứt quãng.
// wipe: chỗ nước vừa chảy qua thì các hạt đứng yên bị cuốn đi.
Drop wanderDrops(float2 pos, float cells, float t, float speed, float density, float radius, float trail, float mid, thread float &wipe) {
    float2 q = pos * cells;
    float2 id = floor(q);
    float2 f = q - id - 0.5f;
    float cyc = t * speed / (1.8f + 3.0f * hash12(id + float2(6.1f, 2.7f))) + hash12(id + float2(1.3f, 8.8f));
    float k = floor(cyc);
    float age = cyc - k;
    float2 sid = id + float2(fmod(k, 61.0f) * 17.0f, fmod(k, 47.0f) * 11.0f);
    if (hash12(sid + float2(5.1f, 2.3f)) >= density) return noDrop();
    float h1 = hash12(sid + float2(7.7f, 3.1f));
    float h2 = hash12(sid + float2(2.9f, 9.4f));
    float base = (id.x + 0.5f) / cells < mid ? 2.05f : 1.09f;
    float ang = base + 3.4f * (hash12(sid + float2(4.4f, 6.2f)) - 0.5f);
    float2 dir = float2(cos(ang), sin(ang));
    float2 side = float2(-dir.y, dir.x);
    float L = 0.58f + 0.12f * h1;
    float2 rel = f + dir * (L * 0.5f) - side * (0.10f * (h2 - 0.5f));
    float s = dot(rel, dir);
    float v = dot(rel, side);
    if (s < -0.14f || s > L + 0.12f || fabs(v) > 0.30f) return noDrop();

    float n = 1.0f + floor(3.0f * h2);
    float prog = clamp(age / 0.80f, 0.0f, 1.0f);
    prog = prog - 0.42f * sin(TAU * n * prog) / (TAU * n) - 0.18f * sin(TAU * (2.0f * n + 1.0f) * prog) / (TAU * (2.0f * n + 1.0f));
    float sh = prog * L;
    float bend = 0.50f * (h1 - 0.5f);
    float vh = flowPath(sh, L, bend, h1);
    float slope = clamp((flowPath(sh + 0.02f, L, bend, h1) - flowPath(sh - 0.02f, L, bend, h1)) / 0.04f, -1.2f, 1.2f);
    float fade = smoothstep(0.0f, 0.03f, age) * (1.0f - smoothstep(0.80f, 1.0f, age));

    // đầu dòng: cục nước méo, hơi dài theo hướng đang chảy
    float inv = 1.0f / sqrt(1.0f + slope * slope);
    float2 tg = (dir + side * slope) * inv;
    float2 nr = float2(-tg.y, tg.x);
    float2 hr = rel - dir * sh - side * vh;
    float a = dot(hr, tg) / radius;
    float b = dot(hr, nr) / radius;
    a /= 1.12f;
    float len = sqrt(a * a + b * b);
    len *= 0.58f + 0.84f * vnoise(float2(a, b) * 1.9f + float2(h1 * 31.0f, h2 * 77.0f));
    float hl = max(length(hr), 0.001f);
    Drop d;
    d.nx = hr.x / hl * min(len, 1.0f);
    d.ny = hr.y / hl * min(len, 1.0f);
    d.m = (1.0f - smoothstep(0.84f, 1.0f, len)) * fade;

    float reach = L * max(trail, 0.05f) * 1.75f;
    float behind = (sh - s) / reach;
    if (s > 0.0f && behind > 0.0f && behind < 1.0f) {
        float vs = flowPath(s, L, bend, h1);
        wipe = max(wipe, (1.0f - smoothstep(radius * 0.6f, radius * 1.1f, fabs(v - vs))) * (1.0f - smoothstep(0.3f, 1.0f, behind)) * fade);
        float bi = floor(s / 0.075f);
        float bh = hash12(sid + float2(bi, 12.0f));
        if (bh < 0.45f) {
            float bs = (bi + 0.2f + 1.3f * bh) * 0.075f;
            float bv = flowPath(bs, L, bend, h1) + (hash12(sid + float2(bi, 31.0f)) - 0.5f) * radius * 3.0f;
            float br = radius * (0.16f + 0.45f * bh);
            float2 bp = (dir * (s - bs) + side * (v - bv)) / br;
            float bl = length(bp) * (0.65f + 0.70f * vnoise(bp * 1.8f + float2(bi, h1 * 19.0f)));
            Drop bead;
            bead.nx = bp.x;
            bead.ny = bp.y;
            bead.m = (1.0f - smoothstep(0.80f, 1.0f, bl)) * step(bs, sh - radius) * fade;
            d = best(d, bead);
        }
    }
    return d;
}

Drop dropField(float2 uv, constant Params &p) {
    if (p.hud != 0u && (uv.y < 0.075f || (uv.x < 0.19f && uv.y < 0.27f))) return noDrop();
    float2 pos = float2(uv.x * p.aspect, uv.y);
    float t = p.time;
    float amt = p.amount * p.rain;
    float inv = 1.0f / max(p.size, 0.2f);
    Drop d = noDrop();
    float area = edgeMask(uv, p);
    if (area <= 0.0f) return noDrop();
    float k = amt * (0.55f + 0.90f * vnoise(pos * 5.0f));
    float clump = smoothstep(0.52f, 0.80f, vnoise(pos * 9.0f + float2(4.0f, 11.0f)));   // hạt li ti tụ từng cụm
    d = best(d, clingDrops(pos, 80.0f * inv, t, (0.20f + 0.65f * clump) * k, 0.17f, 6.0f));
    d = best(d, clingDrops(pos + float2(0.31f, 0.57f), 48.0f * inv, t, (0.20f + 0.45f * clump) * k, 0.17f, 8.0f));
    d = best(d, clingDrops(pos + float2(0.53f, 0.27f), 23.0f * inv, t, 0.34f * k, 0.19f, 10.0f));
    d = best(d, clingDrops(pos + float2(0.19f, 0.71f), 12.0f * inv, t, 0.24f * k, 0.20f, 12.0f));
    d = best(d, clingDrops(pos + float2(0.81f, 0.43f), 6.5f * inv, t, 0.11f * k, 0.20f, 9.0f));
    float flow = min(amt, 1.5f);
    float mid = 0.5f * p.aspect;
    float wipe = 0.0f;
    Drop run = wanderDrops(pos, 3.6f * inv, t, 0.8f * p.speed, 0.40f * flow, 0.042f, p.trail, mid, wipe);
    run = best(run, wanderDrops(pos + float2(0.41f, 0.63f), 5.0f * inv, t, 0.8f * p.speed, 0.34f * flow, 0.045f, p.trail, mid + 0.41f, wipe));
    run = best(run, wanderDrops(pos + float2(0.73f, 0.17f), 7.5f * inv, t, p.speed, 0.28f * flow, 0.048f, p.trail, mid + 0.73f, wipe));
    d.m *= 1.0f - 0.70f * wipe;
    d = best(d, run);
    d.m *= area * p.rain;
    return d;
}

// giọt nước là thấu kính nhỏ: lộn ngược cảnh, viền tối, đốm sáng
float3 shade(SrcTex src, float2 uv, Drop d, float3 base, constant Params &p) {
    float rl = min(sqrt(d.nx * d.nx + d.ny * d.ny), 1.0f);
    float alpha = clamp(d.m * p.intensity, 0.0f, 1.0f);
    float2 g = float2(uv.x * p.aspect, uv.y) * 210.0f;
    float gx = d.nx + 0.55f * (vnoise(g) - 0.5f);
    float gy = d.ny + 0.55f * (vnoise(g + float2(19.3f, 7.1f)) - 0.5f);
    float2 o1 = float2(-gx * p.refraction * 2.1f / p.aspect, -gy * p.refraction * 2.1f);
    float3 c1 = sampleSrc(src, uv + o1, 1.0f);
    float3 sky = sampleSrc(src, float2(uv.x - gx * 0.10f, 0.22f - gy * 0.10f), 4.0f);
    float edge = smoothstep(0.52f, 0.98f, rl);
    float top = clamp(0.55f - 0.80f * gy - 0.30f * gx, 0.0f, 1.0f);
    c1 = mix(c1, sky, 0.28f * p.lighting) + float3(0.022f, 0.024f, 0.028f) * p.lighting;
    c1 = c1 * (1.04f - 0.66f * edge * top);
    float low = smoothstep(-0.10f, 0.85f, gy + 0.35f * gx) * smoothstep(0.20f, 0.70f, rl);
    c1 = c1 + (sky * 0.95f + float3(0.115f, 0.125f, 0.140f)) * (low * p.lighting);
    float ax = gx + 0.30f;
    float ay = gy + 0.42f;
    float gl = (1.0f - smoothstep(0.04f, 0.20f, sqrt(ax * ax + ay * ay))) * smoothstep(0.35f, 0.70f, vnoise(g * 0.45f));
    c1 = c1 + float3(0.72f, 0.76f, 0.80f) * (gl * p.lighting);
    return mix(base, c1, alpha);
}

    kernel void rain(SrcTex src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     constant Params &p [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]])
    {
        if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
        float2 uv = (float2(gid) + 0.5f) / float2(dst.get_width(), dst.get_height());
        Drop d = dropField(uv, p);
        if (d.m < 0.004f) return;
        float4 base = src.read(gid);
        float3 c = shade(src, uv, d, float3(base.r, base.g, base.b), p);
        dst.write(float4(c, base.a), gid);
    }

    // dò vệt mưa (lấy từ bản cũ): đếm các đường sáng mảnh trên lưới 96x54
    kernel void ssr_probe(texture2d<float, access::sample> src [[texture(0)]],
                          device float *out                    [[buffer(0)]],
                          uint2 gid                            [[thread_position_in_grid]])
    {
        if (gid.x >= 96u || gid.y >= 54u) return;
        float2 uv = (float2(gid) + 0.5f) / float2(96.0f, 54.0f);
        float e = 0.0f;
        bool hud = uv.y < 0.10f || (uv.x < 0.20f && uv.y < 0.27f) || (uv.x < 0.24f && uv.y > 0.78f) || (uv.x > 0.70f && uv.y > 0.86f);
        if (!hud) {
            float2 size = float2(src.get_width(), src.get_height());
            float2 o = float2(max(2.0f, 0.0055f * size.y)) / size;
            float2 od = o * 0.7071f;
            float2 dirs[8] = { float2(-o.x, 0.0f), float2(o.x, 0.0f), float2(0.0f, -o.y), float2(0.0f, o.y),
                               float2(-od.x, -od.y), float2(od.x, od.y), float2(od.x, -od.y), float2(-od.x, od.y) };
            float v[8];
            for (int i = 0; i < 8; ++i) v[i] = luma(src.sample(smp, uv + dirs[i], level(0.0f)).rgb);
            float bg = min(min(max(v[0], v[1]), max(v[2], v[3])), min(max(v[4], v[5]), max(v[6], v[7])));
            e = clamp(luma(src.sample(smp, uv, level(0.0f)).rgb) - bg, 0.0f, 0.35f);
        }
        out[gid.y * 96u + gid.x] = e;
        out[96u * 54u + gid.y * 96u + gid.x] = luma(src.sample(smp, uv, level(0.0f)).rgb);
    }
    )];
}

#pragma mark - Trạng thái, log

static id<MTLDevice>               gDev;
static id<MTLComputePipelineState> gPSO, gProbe;
static id<MTLBuffer>               gProbeBuf[3];
static id<MTLTexture>              gScratch;
static uint32_t                    gFrame;
static BOOL                        gHooked, gForce = NO;   // gForce = NO: tự bật khi game mưa, tự tắt khi tạnh
static volatile BOOL               gRaining;
static float                       gRain, gThrE = 0.0085f, gThrT = 0.20f;
static char                        kDrawKey;

// Nhận biết menu: màn menu / tải game không vẽ cảnh 3D (không có pass depth nào đủ nhiều draw).
#define SCENE_MIN_DRAWS 40
static volatile BOOL               gSceneSeen;
static uint32_t                    gDrawW, gDrawH;
static __thread __unsafe_unretained id tEnc;
static __thread uint32_t           tDraws;

static NSString *docDir(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}
static void RainLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void RainLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[RainFX] %@", msg);
    FILE *f = fopen([docDir() stringByAppendingPathComponent:@"rain.log"].fileSystemRepresentation, "a");
    if (f) { fprintf(f, "%s\n", msg.UTF8String); fclose(f); }
}

#pragma mark - Dò mưa

#define PROBE_N (96 * 54)

static void probeConsume(uint32_t idx) {
    const float *e = (const float *)gProbeBuf[idx].contents;
    static float prev[PROBE_N], eE, eT, eL, dryE = 0.006f;
    static BOOL have;
    static double start, block, since, lastTrue;
    double sum = 0, diff = 0, lum = 0;
    for (int i = 0; i < PROBE_N; i++) {
        sum += e[i];
        lum += e[PROBE_N + i];
        if (have) diff += fabsf(e[i] - prev[i]);
        prev[i] = e[i];
    }
    float E = sum / PROBE_N, L = lum / PROBE_N;
    float T = have ? (float)(diff / PROBE_N) / (E + 0.004f) : 0.0f;
    have = YES;
    eE += (E - eE) * 0.08f;
    eT += (T - eT) * 0.08f;
    double now = CACurrentMediaTime();
    if (start == 0) { start = now; eL = L; }
    if (fabsf(L - eL) > 0.08f) block = now + 3.0;             // chuyển cảnh: không bật mưa
    eL += (L - eL) * 0.05f;
    if (!gRaining && eT < 0.075f && fabsf(L - eL) < 0.025f)
        dryE = MIN(0.012f, MAX(0.0035f, dryE + (eE - dryE) * 0.008f));
    BOOL score = gRaining ? (eE > MAX(0.0070f, dryE + 0.0012f) && eT > 0.045f)
                          : (eE > MAX(gThrE * 0.88f, dryE + 0.0018f) && eT > MAX(0.040f, gThrT * 0.24f) &&
                             now - start > 6.0 && now > block);
    if (score) { if (since == 0) since = now; lastTrue = now; } else since = 0;
    if (!gRaining && score && now - since > 1.4) { gRaining = YES; RainLog(@"dò mưa: ĐANG MƯA E=%.4f T=%.2f", eE, eT); }
    else if (gRaining && !score && now - lastTrue > 3.0) { gRaining = NO; RainLog(@"dò mưa: tạnh E=%.4f T=%.2f", eE, eT); }
}

#pragma mark - Cấu hình (tên khoá giống file .ini của mod: "RainDrops:: Amount=0.32")

static void reloadConfig(void) {
    NSString *t = [NSString stringWithContentsOfFile:[docDir() stringByAppendingPathComponent:@"rain.ini"]
                                            encoding:NSUTF8StringEncoding error:nil];
    for (NSString *line in [t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *k = [line substringToIndex:eq.location];
        NSString *val = [line substringFromIndex:eq.location + 1].lowercaseString;
        NSRange sec = [k rangeOfString:@"::"];
        if (sec.location != NSNotFound) {
            if (![k hasPrefix:@"RainDrops"]) continue;
            k = [k substringFromIndex:sec.location + 2];
        }
        k = [k stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
        float v = val.floatValue;
        BOOL on = [val containsString:@"true"] || v > 0.5f;
        // Amount / Scale / Speed dùng thang của mod: mặc định mod = 1.0 ở đây
        if ([k isEqualToString:@"amount"]) gCfg.amount = MAX(0.0f, MIN(3.0f, v / 0.32f));
        else if ([k isEqualToString:@"scale"]) gCfg.size = MAX(0.3f, MIN(3.0f, v / 0.52f));
        else if ([k isEqualToString:@"speed"]) gCfg.speed = MAX(0.0f, MIN(5.0f, v / 0.43f));
        else if ([k isEqualToString:@"intensity"]) gCfg.intensity = v;
        else if ([k isEqualToString:@"trail"]) gCfg.trail = MAX(0.05f, MIN(1.0f, v));
        else if ([k isEqualToString:@"refraction"]) gCfg.refraction = v;
        else if ([k isEqualToString:@"lighting"]) gCfg.lighting = v;
        else if ([k isEqualToString:@"force enable"]) gForce = on;
        else if ([k isEqualToString:@"coverage"]) gCfg.coverage = MAX(0.2f, MIN(1.0f, v));
        else if ([k isEqualToString:@"hud"]) gCfg.hud = on;
    }
}

#pragma mark - Vẽ

static void encodeRain(id<MTLCommandBuffer> cb, id<CAMetalDrawable> drawable) {
    gFrame++;
    if (gFrame % 120 == 1) reloadConfig();
    id<MTLTexture> color = drawable.texture;
    if (!color || color.isFramebufferOnly || !(color.usage & MTLTextureUsageShaderWrite)) return;
    if (NSProcessInfo.processInfo.thermalState == NSProcessInfoThermalStateCritical) return;

    // đang ở menu / màn tải: cắt giọt ngay, vào lại game thì hiện dần
    static BOOL everScene;
    static int noScene;
    if (gSceneSeen) { gSceneSeen = NO; everScene = YES; noScene = 0; } else noScene++;
    if (everScene && noScene > 6) { gRain = 0; return; }

    static double lastT;
    double now = CACurrentMediaTime();
    float dt = lastT > 0 ? (float)MIN(0.1, now - lastT) : 0.016f;
    lastT = now;
    BOOL want = gForce || gRaining;
    gRain = want ? MIN(1.0f, gRain + dt / 1.5f) : MAX(0.0f, gRain - dt / 4.0f);
    BOOL probe = !gForce && gProbe != nil;
    BOOL draw = gRain > 0.001f;
    if (!probe && !draw) return;

    if (!gScratch || gScratch.width != color.width || gScratch.height != color.height || gScratch.pixelFormat != color.pixelFormat) {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:color.pixelFormat
                                        width:color.width height:color.height mipmapped:YES];
        td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        td.storageMode = MTLStorageModePrivate;
        gScratch = [gDev newTextureWithDescriptor:td];
    }
    if (!gScratch) return;

    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
    [bl copyFromTexture:color sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
             sourceSize:MTLSizeMake(color.width, color.height, 1)
              toTexture:gScratch destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    if (draw) [bl generateMipmapsForTexture:gScratch];
    [bl endEncoding];

    if (probe) {
        uint32_t idx = gFrame % 3;
        id<MTLComputeCommandEncoder> pe = [cb computeCommandEncoder];
        [pe setComputePipelineState:gProbe];
        [pe setTexture:gScratch atIndex:0];
        [pe setBuffer:gProbeBuf[idx] offset:0 atIndex:0];
        [pe dispatchThreadgroups:MTLSizeMake(12, 7, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
        [pe endEncoding];
        [cb addCompletedHandler:^(id<MTLCommandBuffer> c) { probeConsume(idx); }];
    }
    if (!draw) return;

    RainParams p = gCfg;
    p.time = (float)fmod(now, 3600.0);
    p.aspect = (float)color.width / (float)color.height;
    p.rain = gRain;

    id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:gPSO];
    [ce setTexture:gScratch atIndex:0];
    [ce setTexture:color atIndex:1];
    [ce setBytes:&p length:sizeof(p) atIndex:0];
    NSUInteger tw = gPSO.threadExecutionWidth;
    NSUInteger th = MAX(gPSO.maxTotalThreadsPerThreadgroup / tw, (NSUInteger)1);
    [ce dispatchThreadgroups:MTLSizeMake((color.width + tw - 1) / tw, (color.height + th - 1) / th, 1)
       threadsPerThreadgroup:MTLSizeMake(tw, th, 1)];
    [ce endEncoding];
}

#pragma mark - Hook

static BOOL swizzle(Class cls, SEL sel, IMP imp, IMP *orig) {
    if (*orig) return YES;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP old = method_getImplementation(m);
    if (old == imp) return YES;
    *orig = old;
    class_replaceMethod(cls, sel, imp, method_getTypeEncoding(m));
    return YES;
}

#pragma mark - Đếm draw của cảnh 3D

static inline void countDraw(__unsafe_unretained id enc) {
    if (enc == tEnc && ++tDraws == SCENE_MIN_DRAWS) gSceneSeen = YES;
}
static void (*o_dp)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger);
static void h_dp(id s, SEL c, MTLPrimitiveType t, NSUInteger a, NSUInteger n) { countDraw(s); o_dp(s, c, t, a, n); }
static void (*o_dpi)(id, SEL, MTLPrimitiveType, NSUInteger, NSUInteger, NSUInteger);
static void h_dpi(id s, SEL c, MTLPrimitiveType t, NSUInteger a, NSUInteger n, NSUInteger i) { countDraw(s); o_dpi(s, c, t, a, n, i); }
static void (*o_di)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger);
static void h_di(id s, SEL c, MTLPrimitiveType t, NSUInteger n, MTLIndexType it, id b, NSUInteger o) { countDraw(s); o_di(s, c, t, n, it, b, o); }
static void (*o_dii)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger);
static void h_dii(id s, SEL c, MTLPrimitiveType t, NSUInteger n, MTLIndexType it, id b, NSUInteger o, NSUInteger i) { countDraw(s); o_dii(s, c, t, n, it, b, o, i); }
static void (*o_diib)(id, SEL, MTLPrimitiveType, NSUInteger, MTLIndexType, id, NSUInteger, NSUInteger, NSInteger, NSUInteger);
static void h_diib(id s, SEL c, MTLPrimitiveType t, NSUInteger n, MTLIndexType it, id b, NSUInteger o, NSUInteger i, NSInteger bv, NSUInteger bi) {
    countDraw(s); o_diib(s, c, t, n, it, b, o, i, bv, bi);
}

static void hookEncoder(id enc) {
    Class k = object_getClass(enc);
    swizzle(k, @selector(drawPrimitives:vertexStart:vertexCount:), (IMP)h_dp, (IMP *)&o_dp);
    swizzle(k, @selector(drawPrimitives:vertexStart:vertexCount:instanceCount:), (IMP)h_dpi, (IMP *)&o_dpi);
    swizzle(k, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:), (IMP)h_di, (IMP *)&o_di);
    swizzle(k, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:), (IMP)h_dii, (IMP *)&o_dii);
    swizzle(k, @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:), (IMP)h_diib, (IMP *)&o_diib);
}

static id (*o_rce)(id, SEL, MTLRenderPassDescriptor *);
static id h_rce(id self, SEL _c, MTLRenderPassDescriptor *d) {
    id<MTLTexture> t = d.depthAttachment.texture;
    BOOL scene = NO;
    if (t && gDrawW && gDrawH) {
        double sc = (double)t.width / gDrawW;
        double ar = ((double)t.width / t.height) / ((double)gDrawW / gDrawH);
        scene = sc >= 0.2 && sc <= 4.0 && fabs(ar - 1.0) < 0.12;     // bỏ qua shadow map, ảnh phụ
    }
    id enc = o_rce(self, _c, d);
    static BOOL hooked;
    if (enc && !hooked) { hookEncoder(enc); hooked = YES; }
    tEnc = scene ? enc : nil;
    tDraws = 0;
    return enc;
}


static void (*o_present)(id, SEL, id);
static void h_present(id s, SEL c, id d) {
    objc_setAssociatedObject(s, &kDrawKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    o_present(s, c, d);
}
static void (*o_presentAt)(id, SEL, id, CFTimeInterval);
static void h_presentAt(id s, SEL c, id d, CFTimeInterval t) {
    objc_setAssociatedObject(s, &kDrawKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    o_presentAt(s, c, d, t);
}
static void (*o_presentAfter)(id, SEL, id, CFTimeInterval);
static void h_presentAfter(id s, SEL c, id d, CFTimeInterval t) {
    objc_setAssociatedObject(s, &kDrawKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    o_presentAfter(s, c, d, t);
}
static void (*o_commit)(id, SEL);
static void h_commit(id s, SEL c) {
    id d = objc_getAssociatedObject(s, &kDrawKey);
    if (d) {
        objc_setAssociatedObject(s, &kDrawKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        encodeRain(s, d);
    }
    o_commit(s, c);
}
static void (*o_setFBO)(id, SEL, BOOL);
static void h_setFBO(id s, SEL c, BOOL v) { o_setFBO(s, c, NO); }
static id (*o_next)(id, SEL);
static id h_next(CAMetalLayer *s, SEL c) {
    if (s.framebufferOnly) s.framebufferOnly = NO;
    CGSize sz = s.drawableSize;
    gDrawW = (uint32_t)sz.width;
    gDrawH = (uint32_t)sz.height;
    return o_next(s, c);
}

static void install(void) {
    if (gHooked) return;
    gDev = MTLCreateSystemDefaultDevice();
    NSError *err = nil;
    id<MTLLibrary> lib = [gDev newLibraryWithSource:shaderSource() options:nil error:&err];
    id<MTLFunction> fn = [lib newFunctionWithName:@"rain"];
    if (fn) gPSO = [gDev newComputePipelineStateWithFunction:fn error:&err];
    if (!gPSO) { RainLog(@"lỗi shader: %@", err); return; }
    id<MTLFunction> pf = [lib newFunctionWithName:@"ssr_probe"];
    if (pf) gProbe = [gDev newComputePipelineStateWithFunction:pf error:&err];
    for (int i = 0; i < 3; i++)
        gProbeBuf[i] = [gDev newBufferWithLength:PROBE_N * 2 * sizeof(float) options:MTLResourceStorageModeShared];
    reloadConfig();
    id<MTLCommandBuffer> cb = [[gDev newCommandQueue] commandBuffer];
    Class k = object_getClass(cb);
    swizzle(k, @selector(renderCommandEncoderWithDescriptor:), (IMP)h_rce, (IMP *)&o_rce);
    swizzle(k, @selector(commit), (IMP)h_commit, (IMP *)&o_commit);
    swizzle(k, @selector(presentDrawable:), (IMP)h_present, (IMP *)&o_present);
    swizzle(k, @selector(presentDrawable:atTime:), (IMP)h_presentAt, (IMP *)&o_presentAt);
    swizzle(k, @selector(presentDrawable:afterMinimumDuration:), (IMP)h_presentAfter, (IMP *)&o_presentAfter);
    [cb commit];
    gHooked = YES;
    RainLog(@"đã chạy trên %@", gDev.name);
}

__attribute__((constructor)) static void rainfx_init(void) {
    Class l = [CAMetalLayer class];
    swizzle(l, @selector(setFramebufferOnly:), (IMP)h_setFBO, (IMP *)&o_setFBO);
    swizzle(l, @selector(nextDrawable), (IMP)h_next, (IMP *)&o_next);
    // cài trước SSR.m (3 giây) để giọt mưa được vẽ SAU phản chiếu
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ install(); });
}
