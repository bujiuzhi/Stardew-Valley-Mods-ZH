sampler2D SceneSampler : register(s0);

texture UiTexture;
sampler2D UiSampler : register(s1) = sampler_state
{
    Texture = <UiTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

float2 UiUvScale;

// 推迟到这里叠加的 God Ray（§51）：与世界画面同一坐标的低分辨率图，RGB 已预乘强度。
// 原来是用 One + One 混合叠到世界画面上（存进 8 位目标时截到 1），这里加完同样截到 1。
texture GodRayTexture;
sampler2D GodRaySampler : register(s2) = sampler_state
{
    Texture = <GodRayTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};
float GodRayAmount;

// 场景光照（光照原型 prototypes/light-lab）：逐像素打光在这里做，光晕与柔光的金字塔在 SceneLighting.fx 里先画好。
#define LIGHT_DEPTH_REGISTER s3
#define LIGHT_SHADOW_REGISTER s4
#define LIGHT_NIGHT_REGISTER s7
#include "SceneLighting.fxh"

texture BloomTexture;
sampler2D BloomSampler : register(s5) = sampler_state
{
    Texture = <BloomTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

texture DiffuseTexture;
sampler2D DiffuseSampler : register(s6) = sampler_state
{
    Texture = <DiffuseTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

float SceneLightOn;     // 1：这一帧有场景光照
float BloomAmount;      // 光晕强度 ÷ 金字塔各级权重之和
float DiffuseAmount;    // 柔光：亮处分出多少光
float DiffuseNorm;      // 1 ÷ 柔光金字塔各级权重之和

float4 CompositePS(float2 sceneUv : TEXCOORD0) : COLOR0
{
    float4 scene = tex2D(SceneSampler, sceneUv);
    if (SceneLightOn > 0.5)
    {
        float3 color = LightPixel(pow(max(scene.rgb, 0.0), 2.2), sceneUv).rgb;
        if (LightNight > 0.5)
            color = NightFinish(color, sceneUv);
        // 柔光镜：亮处分出一部分光散到大范围里（能量守恒：亮处略暗，周围的暗处被照亮）。
        float3 diffuse = tex2Dlod(DiffuseSampler, float4(sceneUv, 0.0, 0.0)).rgb * DiffuseNorm;
        color = color * (1.0 - DiffuseAmount * smoothstep(0.2, 0.9, dot(color, LightLuma))) + diffuse * DiffuseAmount;
        color += tex2Dlod(BloomSampler, float4(sceneUv, 0.0, 0.0)).rgb * BloomAmount;
        scene.rgb = pow(max(LightShoulder(color), 0.0), 1.0 / 2.2);
    }
    scene.rgb = saturate(scene.rgb + tex2D(GodRaySampler, sceneUv).rgb * GodRayAmount);
    float4 ui = tex2D(UiSampler, sceneUv * UiUvScale);
    return ui + scene * (1.0 - ui.a);
}

technique Composite
{
    pass P0 { PixelShader = compile ps_3_0 CompositePS(); }
}
