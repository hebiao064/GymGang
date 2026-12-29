#include <metal_stdlib>
using namespace metal;

// 动作示范的着色器。顶点格式见 MotionMesh.swift，uniform 布局要和 MotionRenderer.Uniforms 一致。

struct Uniforms {
    float4x4 viewProjection;
    float4 light;        // 指向光源
    float4 eye;          // w 是亮边的强弱
    float4 skin, shorts, accent, shadow;
    float4 tints[6];
    float4 muscles[24];  // x 主要肌群、y 辅助肌群
};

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
    float  ao;
    float2 active;
    float  shorts;
    float  tint [[flat]];
    float4 clip;
};

static float4x4 skinning(VertexIn v, constant float4x4 *bones) {
    return bones[v.joints.x] * v.weights.x + bones[v.joints.y] * v.weights.y + bones[v.joints.z] * v.weights.z + bones[v.joints.w] * v.weights.w;
}

vertex VertexOut motionVertex(VertexIn v [[stage_in]], constant Uniforms &u [[buffer(1)]], constant float4x4 *bones [[buffer(2)]]) {
    float4x4 m = skinning(v, bones);
    float4 world = m * float4(v.position * (32767.0 / 16000.0), 1);
    VertexOut out;
    out.position = out.clip = u.viewProjection * world;
    out.world = world.xyz;
    out.normal = (m * float4(v.normal, 0)).xyz;
    out.ao = v.ao;
    out.shorts = v.shorts;
    bool prop = v.muscle.x >= 64;
    out.tint = prop ? float(v.muscle.x - 64) : -1;
    out.active = prop ? float2(0) : u.muscles[v.muscle.x].xy * v.share.x + u.muscles[v.muscle.y].xy * v.share.y;
    return out;
}

/// 靠近画面边缘时变透明，免得伸出去的部分被齐齐切断
static float edgeFade(float4 clip) {
    float2 edge = abs(clip.xy / clip.w);
    return smoothstep(1.0, 0.75, max(edge.x, edge.y));
}

fragment float4 motionFragment(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(1)]]) {
    float3 n = normalize(in.normal), view = normalize(u.eye.xyz - in.world);
    float3 base = u.skin.rgb;
    bool body = in.tint < 0;
    if (body) {
        float2 edge = max(fwidth(in.active), 0.02);
        float second = smoothstep(0.5 - edge.y, 0.5 + edge.y, in.active.y), first = smoothstep(0.5 - edge.x, 0.5 + edge.x, in.active.x);
        float hem = max(fwidth(in.shorts), 0.02);
        base = mix(base, u.shorts.rgb, smoothstep(0.5 - hem, 0.5 + hem, in.shorts));
        base = mix(base, mix(u.skin.rgb, u.accent.rgb, 0.42), second);
        base = mix(base, u.accent.rgb, first);
    } else {
        base = u.tints[int(in.tint + 0.5)].rgb;
    }
    float key = dot(n, u.light.xyz) * 0.5 + 0.5;
    float sky = n.y * 0.5 + 0.5;
    float shade = 0.50 + 0.44 * key * key + 0.16 * sky;
    shade *= mix(0.62, 1.0, in.ao);
    float rim = pow(1 - saturate(dot(n, view)), 3.0);
    float3 color = base * shade + rim * u.eye.w * (body ? 0.10 : 0.05);
    // 地面标线和墙
    float alpha = in.tint > 4.5 ? edgeFade(in.clip) : 1;
    return float4(saturate(color), 1) * alpha;
}

// 地面影子：把所有点沿光线方向压到地上，写同一个颜色，重叠也不会变深
struct ShadowOut {
    float4 position [[position]];
    float4 clip;
};

vertex ShadowOut shadowVertex(VertexIn v [[stage_in]], constant Uniforms &u [[buffer(1)]], constant float4x4 *bones [[buffer(2)]]) {
    float3 p = (skinning(v, bones) * float4(v.position * (32767.0 / 16000.0), 1)).xyz;
    p.xz -= u.light.xz / u.light.y * max(p.y, 0.0);
    p.y = 0;
    ShadowOut out;
    out.position = out.clip = u.viewProjection * float4(p, 1);
    return out;
}

fragment float4 shadowFragment(ShadowOut in [[stage_in]], constant Uniforms &u [[buffer(1)]]) { return u.shadow * edgeFade(in.clip); }
