#include <metal_stdlib>
using namespace metal;

// 动作示范的着色器。顶点格式见 MotionMesh.swift，Uniforms 的布局要和 MotionRenderer.Uniforms 一致。
// 先从光那边画一张深度图（shadowVertex），再画人和器械，最后画地面上的影子。

struct Uniforms {
    float4x4 viewProjection;
    float4x4 sun;        // 世界坐标 → 深度图，xy 0...1，z 0（靠光）...1
    float4 light;        // 指向光源，w 是深度图一个单位是几米（横向）
    float4 eye;          // w 是亮边的强弱
    float4 skin, shorts, accent, shadow;
    float4 more;         // x 用力程度，y 深度图前后一共几米
};
// 颜色表：0–5 器械，6 起每块肌肉 (主要, 辅助, 鼓起多少米)
constant int muscleStart = 6;

/// 小图里少采几个点
constant bool isSmall [[function_constant(0)]];

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    float  ao       [[attribute(2)]];
    uint4  joints   [[attribute(3)]];
    float4 weights  [[attribute(4)]];
    uint2  muscle   [[attribute(5)]];
    float2 share    [[attribute(6)]];
    float  shorts   [[attribute(7)]];
};

struct VertexOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float3 sun;
    float  ao;
    float2 active;
    float  shorts;
    float  tint [[flat]];
    float4 clip;
};

/// 骨头的矩阵只存前三行
struct Bone { float4 x, y, z; };

static Bone skinning(VertexIn v, constant Bone *bones) {
    constant Bone &a = bones[v.joints.x], &b = bones[v.joints.y], &c = bones[v.joints.z], &d = bones[v.joints.w];
    float4 w = v.weights;
    return { a.x * w.x + b.x * w.y + c.x * w.z + d.x * w.w, a.y * w.x + b.y * w.y + c.y * w.z + d.y * w.w, a.z * w.x + b.z * w.y + c.z * w.z + d.z * w.w };
}
static float3 moved(Bone m, float4 p) { return float3(dot(m.x, p), dot(m.y, p), dot(m.z, p)); }

vertex VertexOut motionVertex(VertexIn v [[stage_in]], constant Uniforms &u [[buffer(1)]], constant Bone *bones [[buffer(2)]], constant float4 *paint [[buffer(3)]]) {
    Bone m = skinning(v, bones);
    float3 p = v.position * (32767.0 / 16000.0);
    bool prop = v.muscle.x >= 64;
    VertexOut out;
    out.active = float2(0);
    if (!prop) {
        float4 a = paint[muscleStart + v.muscle.x] * v.share.x, b = paint[muscleStart + v.muscle.y] * v.share.y;
        out.active = a.xy + b.xy;
        p += v.normal * (a.z + b.z);
    }
    out.world = moved(m, float4(p, 1));
    out.normal = moved(m, float4(v.normal, 0));
    out.position = out.clip = u.viewProjection * float4(out.world, 1);
    out.sun = (u.sun * float4(out.world, 1)).xyz;
    out.ao = v.ao;
    out.shorts = v.shorts;
    out.tint = prop ? float(v.muscle.x - 64) : -1;
    return out;
}

/// 靠近画面边缘时变透明，免得伸出去的部分被齐齐切断
static float edgeFade(float4 clip) {
    float2 edge = abs(clip.xy / clip.w);
    return smoothstep(1.0, 0.75, max(edge.x, edge.y));
}

// MARK: 影子

constexpr sampler sunCompare(coord::normalized, address::clamp_to_edge, filter::linear, compare_func::less_equal);
constexpr sampler sunRead(coord::normalized, address::clamp_to_edge, filter::nearest);

/// 圆盘上均匀散开的第 i 个点
static float2 spot(int i, int n, float turn) {
    float a = i * 2.39996323 + turn, r = sqrt((i + 0.5) / n);
    return float2(cos(a), sin(a)) * r;
}

/// 照到多少光，0...1。radius 是影子边缘多宽（深度图坐标）
static float lit(depth2d<float> map, float3 p, float radius, float turn, int n) {
    float sum = 0, z = min(p.z, 1.0);
    for (int i = 0; i < n; i++) { sum += map.sample_compare(sunCompare, p.xy + spot(i, n, turn) * radius, z); }
    // 深度图外面算照得到，靠边慢慢过渡
    float2 edge = abs(p.xy * 2 - 1);
    return mix(1.0, sum / n, smoothstep(1.0, 0.94, max(edge.x, edge.y)));
}

/// 相邻像素错开采样的方向，影子边上不会一圈一圈
static float dither(float2 pixel) { return fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) * 6.2831853; }

/// 身体粗略当成一串胶囊（两个端点，w 是半径、长度平方的倒数），离得近的地方挡住四周的光。0...1
constant int capsules = 17;
static float contact(float3 p, float3 n, constant float4 *body, float range) {
    float open = 1;
    for (int i = 0; i < capsules; i++) {
        float4 a = body[i * 2], b = body[i * 2 + 1];
        float3 ba = b.xyz - a.xyz, pa = p - a.xyz, d = ba * saturate(dot(pa, ba) * b.w) - pa;
        float l = length(d), near = saturate(1 - (l - a.w) / range);
        open *= 1 - near * near * saturate(dot(n, d) / max(l, 0.001) * 0.75 + 0.25);
    }
    return 1 - open;
}

// MARK: 人和器械

fragment float4 motionFragment(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(1)]], constant float4 *body [[buffer(2)]], constant float4 *paint [[buffer(3)]], depth2d<float> map [[texture(0)]]) {
    float3 n = normalize(in.normal), view = normalize(u.eye.xyz - in.world), base = u.skin.rgb;
    bool isBody = in.tint < 0;
    float ao = in.ao, shine = 0;
    if (isBody) {
        float2 edge = max(fwidth(in.active), 0.02);
        float second = smoothstep(0.5 - edge.y, 0.5 + edge.y, in.active.y), first = smoothstep(0.5 - edge.x, 0.5 + edge.x, in.active.x);
        float hem = max(fwidth(in.shorts), 0.02);
        base = mix(base, u.shorts.rgb, smoothstep(0.5 - hem, 0.5 + hem, in.shorts));
        base = mix(base, mix(u.skin.rgb, u.accent.rgb, 0.42), second);
        base = mix(base, mix(u.accent.rgb, float3(1), 0.10 * u.more.x), first);
    } else {
        int tint = int(in.tint + 0.5);
        base = paint[tint].rgb;
        ao *= 1 - 0.75 * contact(in.world, n, body, 0.085);
        shine = tint == 2 ? 0.30 : tint == 0 || tint == 3 ? 0.07 : 0;
    }
    // 沿法线挪开一点再查深度图，表面不会自己挡自己
    float3 at = in.sun + (u.sun * float4(n * 0.012, 0)).xyz;
    float facing = dot(n, u.light.xyz), sun = facing > -0.1 ? lit(map, at, 0.016 / u.light.w, dither(in.position.xy), isSmall ? 3 : 8) : 0;
    float key = facing * 0.5 + 0.5;
    float sky = n.y * 0.5 + 0.5;
    float shade = 0.50 + 0.44 * key * key * (1 - 0.45 * (1 - sun) * saturate(facing * 2.5 + 0.25)) + 0.16 * sky;
    shade *= mix(0.62, 1.0, ao);
    float rim = pow(1 - saturate(dot(n, view)), 3.0);
    float3 color = base * shade + rim * u.eye.w * (isBody ? 0.10 : 0.05);
    if (shine > 0) { color += shine * pow(saturate(dot(n, normalize(view + u.light.xyz))), 28) * (0.35 + 0.65 * sun); }
    // 地面标线和墙
    float alpha = in.tint > 4.5 ? edgeFade(in.clip) : 1;
    return float4(saturate(color), 1) * alpha;
}

// MARK: 从光那边看的深度图

vertex float4 shadowVertex(VertexIn v [[stage_in]], constant Uniforms &u [[buffer(1)]], constant Bone *bones [[buffer(2)]]) {
    // 地面标线不投影子
    if (v.muscle.x == 69) { return float4(0, 0, -1, 0); }
    float3 p = (u.sun * float4(moved(skinning(v, bones), float4(v.position * (32767.0 / 16000.0), 1)), 1)).xyz;
    return float4(p.x * 2 - 1, 1 - p.y * 2, p.z, 1);
}

// MARK: 地面上的影子

struct GroundOut {
    float4 position [[position]];
    float3 world;
    float3 sun;
    float4 clip;
};

/// 深度图四个角沿着光落到地上，正好盖住所有影子
vertex GroundOut groundVertex(uint i [[vertex_id]], constant Uniforms &u [[buffer(1)]], constant float4 *corners [[buffer(2)]]) {
    GroundOut out;
    out.world = corners[i].xyz;
    out.position = out.clip = u.viewProjection * float4(out.world, 1);
    out.sun = (u.sun * float4(out.world, 1)).xyz;
    return out;
}

fragment float4 groundFragment(GroundOut in [[stage_in]], constant Uniforms &u [[buffer(1)]], constant float4 *body [[buffer(2)]], depth2d<float> map [[texture(0)]]) {
    float turn = dither(in.position.xy);
    // 挡光的东西离地越高，影子边越虚
    int n = isSmall ? 4 : 6;
    float gap = 0, count = 0, reach = 0.05 / u.light.w;
    for (int i = 0; i < n; i++) {
        float z = map.sample(sunRead, in.sun.xy + spot(i, n, turn) * reach);
        if (z < in.sun.z - 0.002) { gap += in.sun.z - z; count += 1; }
    }
    float shade = 0;
    if (count > 0) {
        float soft = clamp(gap / count * u.more.y * 0.045, 0.006, 0.05);
        shade = 1 - lit(map, float3(in.sun.xy, in.sun.z - 0.001), soft / u.light.w, turn, isSmall ? 6 : 14);
    }
    float close = contact(in.world, float3(0, 1, 0), body, 0.07);
    return float4(u.shadow.rgb, 1) * u.shadow.a * min(1.6, shade * 0.95 + close * 0.85) * edgeFade(in.clip);
}
