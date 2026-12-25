//=============================================================================
// WaterSurface.Caustics.fxh
// Neuronal 水面焦散：一张灰度焦散纹理采样两层（尺寸、方向、速度不同，第二层镜像），
// 平滑 min 合成；每层的 R/G/B 沿固定对角方向偏移 UV 各采一次，形成规律的色散镶边。
// 参考 Alan Zucconi "Believable Caustics Reflections" 与 Alexander Ameye
// "Rendering realtime caustics"；参数来自 prototypes/water-lab/caustics.html 方案 D。
//=============================================================================

texture WaterCausticTexture;
sampler2D WaterCausticSampler : register(s5) = sampler_state
{
    Texture = <WaterCausticTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;             // 纹理只有一层，见 WaterCausticTexture.CreateTexture
    AddressU = Wrap;
    AddressV = Wrap;
};

// 世界坐标 → 纹理 UV：uv = (x / 横向拉伸, y) × 层的倒数周期 − 层偏移。
// 层偏移由 C# 以双精度按周期取模后传入，长时间运行也不损失精度。
float CausticAnisotropy;
float2 CausticInvPeriod;      // (层1, 层2)；层2 为负表示镜像
float4 CausticLayerOffset;    // (层1 uv 偏移, 层2 uv 偏移)
float CausticSplit;           // RGB 分离（世界像素）
float CausticBlack;
float CausticWhite;
float CausticSoftness;
float CausticSmoothMin;
float CausticLayerMix;        // 0 = 只用层1（网格稀疏、线条连贯），1 = 两层平滑 min
float CausticDesaturation;
float3 CausticColor;          // 增益 × 强度 × 阳光颜色与直射强度

float CausticSoftRelu(float x)
{
    return 0.5 * (x + sqrt(x * x + CausticSoftness * CausticSoftness));
}

// 纹理存 √(v/8)；映射到 [0,1] 时两端都做平滑截断，避免黑场处出现硬边。
float SampleCaustic(float2 uv)
{
    float encoded = tex2D(WaterCausticSampler, uv).r;
    float x = (encoded * encoded * 8.0 - CausticBlack)
        / max(CausticWhite - CausticBlack, 0.001);
    return CausticSoftRelu(x) - CausticSoftRelu(x - 1.0);
}

float3 SampleCausticRGB(float2 uv, float split)
{
    return float3(
        SampleCaustic(uv + float2(split, split)),
        SampleCaustic(uv + float2(split, -split)),
        SampleCaustic(uv + float2(-split, -split)));
}

// 多项式平滑 min：两层数值交叉处圆滑过渡
float3 CausticSmoothMinimum(float3 a, float3 b, float k)
{
    float3 h = saturate(0.5 + 0.5 * (b - a) / k);
    return lerp(b, a, h) - k * h * (1.0 - h);
}

float3 ComputeCaustics(float2 worldPosition)
{
    float2 p = float2(worldPosition.x / CausticAnisotropy, worldPosition.y);
    float2 uv1 = p * CausticInvPeriod.x - CausticLayerOffset.xy;
    float2 uv2 = p * CausticInvPeriod.y - CausticLayerOffset.zw + 0.37;
    float3 layer1 = SampleCausticRGB(uv1, CausticSplit * CausticInvPeriod.x);
    float3 caustic = layer1;
    if (CausticLayerMix > 0.0)
    {
        caustic = lerp(layer1, CausticSmoothMinimum(
            layer1,
            SampleCausticRGB(uv2, CausticSplit * abs(CausticInvPeriod.y)),
            CausticSmoothMin), CausticLayerMix);
    }
    caustic = max(caustic, 0.0);
    // 去饱和：主体回到灰白，只在色散边缘保留淡彩
    caustic = lerp(caustic, dot(caustic, float3(0.333, 0.333, 0.333)).xxx, CausticDesaturation);
    return caustic * CausticColor;
}
