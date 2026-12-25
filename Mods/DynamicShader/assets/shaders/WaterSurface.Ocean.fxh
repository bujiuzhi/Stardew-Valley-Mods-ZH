//=============================================================================
// WaterSurface.Ocean.fxh
// Ocean Style：FFT 风浪图集 + 传播时间场涌浪 + 解析上冲/湿沙。
// 对应 prototypes/water-lab 的验收效果。全部状态由 (世界坐标, 时间) 解析得到。
//=============================================================================

static const float OceanTau = 6.2831853;

texture OceanChopAtlas0;
sampler2D OceanChopSampler0 : register(s10) = sampler_state
{
    Texture = <OceanChopAtlas0>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture OceanChopAtlas1;
sampler2D OceanChopSampler1 : register(s12) = sampler_state
{
    Texture = <OceanChopAtlas1>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture OceanPhaseTexture;
sampler2D OceanPhaseSampler : register(s13) = sampler_state
{
    Texture = <OceanPhaseTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture OceanFlowTexture;
sampler2D OceanFlowSampler : register(s14) = sampler_state
{
    Texture = <OceanFlowTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture OceanShoreTexture;
sampler2D OceanShoreSampler : register(s15) = sampler_state
{
    Texture = <OceanShoreTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture OceanNoiseTexture;
sampler2D OceanNoiseSampler : register(s3) = sampler_state
{
    Texture = <OceanNoiseTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Wrap;
    AddressV = Wrap;
};

// 上冲时钟（与 Phase 同编码，取最近水线处的到达时间）。
texture OceanSwashPhaseTexture;
sampler2D OceanSwashPhaseSampler : register(s4) = sampler_state
{
    Texture = <OceanSwashPhaseTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

// 风浪 cascade：x = 1/世界周期，yz = 风向旋转 cos/sin，w = 帧间插值。
float4 OceanChop0Transform;
float4 OceanChop1Transform;
// xy = 当前帧 atlas UV，zw = 下一帧 atlas UV（均为第一个有效 texel 中心）。
float4 OceanChop0Frames;
float4 OceanChop1Frames;
// xy = cascade0 单帧 UV 尺寸，zw = cascade1。
float4 OceanChopCellUv;
// x/y = cascade0 高度/坡度编码比例，z/w = cascade1。
float4 OceanChopScales;

float2 OceanInvWorldSize;
float2 OceanShoreDecode;
float OceanSwellClock;
float OceanSwellPeriod;
float OceanSwellDeepSpeed;
float2 OceanSwellDirection;
float OceanSwellAmplitude;
float OceanSwellHeight;
float OceanSwellGroup;
float OceanSwellAlongVariation;
float OceanBreakerGamma;
float OceanSurfFoam;
float OceanChopAmplitude;
float OceanChopFine;
float OceanWindVariation;
float OceanWhitecapThreshold;
float2 OceanWindDirection;
float OceanRunupPixels;
float OceanRunupMaxEnvelope;
float OceanUprushFraction;
float OceanSwashFraction;
float OceanBackwashDrawdown;
float OceanDryingSeconds;
float OceanSwashFoamWidth;
float OceanWetDarkening;
float OceanSandShelf;
float OceanDiffuse;
float OceanSkyReflection;
float OceanCrestGlow;
float OceanSpecular;
float OceanShininess;
float OceanClarity;
float OceanRefraction;
float OceanOptical;
float OceanHeightReference;
float OceanArtPixel;
float OceanEffectTime;
float OceanDebugView;
float OceanWaterlineFadePixels;
float OceanFoamLighting;
float3 OceanCoastShallowColor;
float3 OceanCoastMidColor;
float3 OceanCoastDeepColor;
float3 OceanSkyColor;
float3 OceanCrestColor;
float3 OceanSunColor;
// 指向光源的单位向量（随游戏时间移动：早晨偏右、傍晚偏左，正午最高）。
float3 OceanSunDirection;
// 雨滴涟漪：强度（0 关闭）与网格尺寸（世界像素）。
float OceanRainIntensity;
float OceanRainCellPixels;
float3 OceanFoamColor;

float OceanHash11(float p)
{
    p = frac(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return frac(p);
}

// 平滑值噪声（晶格间距 1，返回 0–1）：查可平铺噪声纹理，替代每次 4 个哈希的解析版本。
// 纹理每个晶格烘焙 4×4 个已插值样本、64 晶格一周期（见 OceanNoiseTexture）。
float OceanNoise2(float2 p)
{
    return tex2D(OceanNoiseSampler, p * (1.0 / 64.0) + 0.5 / 256.0).r;
}

// 以 16 个浪为周期的一维值噪声：浪序号只能从相位纹理还原到 16 的模。
float OceanNoiseWave(float x)
{
    float i = floor(x);
    float f = x - i;
    float u = f * f * (3.0 - 2.0 * f);
    float i1 = i + 1.0;
    float a = OceanHash11(i - 16.0 * floor(i / 16.0));
    float b = OceanHash11(i1 - 16.0 * floor(i1 / 16.0));
    return lerp(a, b, u);
}

float2 OceanSnap(float2 world)
{
    return (floor(world / OceanArtPixel) + 0.5) * OceanArtPixel;
}

// 单位向量 → 角度（圈数，[0,1)）。不使用内建 atan2：经 mgfxc/MojoShader 转成 GLSL 后，
// 第一象限会被镜像（实测相位在 0–0.25 圈内倒走），导致浪倒退与固定断线。
// 这里用最小值/最大值比的多项式 atan（误差 < 1e-5 rad）加显式象限展开。
float OceanAngleTurns(float2 v)
{
    float ax = abs(v.x);
    float ay = abs(v.y);
    float a = min(ax, ay) / max(max(ax, ay), 1e-6);
    float s = a * a;
    float r = ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a;
    r = lerp(r, 1.5707963 - r, step(ax, ay));
    r = lerp(r, 3.1415927 - r, step(v.x, 0.0));
    r = lerp(r, -r, step(v.y, 0.0));
    return frac(r / OceanTau + 1.0);
}

// 相位纹理 → T/Ts 对 16 取模。RG 给出小数部分，BA 给出 16 个浪内的位置。
float OceanWaveCoordinate(float4 phase)
{
    float f = OceanAngleTurns(phase.rg * 2.0 - 1.0);
    float g = OceanAngleTurns(phase.ba * 2.0 - 1.0);
    float k = floor(g * 16.0 - f + 0.5);
    k -= 16.0 * floor(k / 16.0);
    float w = OceanSwellClock - (k + f);
    return w - 16.0 * floor(w / 16.0);
}

// 同一个浪序号 w 对应同一个浪：近岸浪峰与上冲共用这份振幅。必须以 16 为周期。
float OceanSwellEnvelope(float w, float2 p)
{
    float angle = OceanTau * w / 16.0;
    float group = 1.0 + OceanSwellGroup * sin(OceanTau * w / 8.0 + 6.0 * OceanNoise2(p / 2600.0));
    float wave = 0.78 + 0.44 * OceanNoiseWave(w);
    float along = lerp(
        1.0,
        0.35 + 1.3 * OceanNoise2(p / 900.0 + 1.7 * float2(cos(angle), sin(angle))),
        OceanSwellAlongVariation);
    return max(group * wave * along, 0.0);
}

float OceanWindModulation(float2 p)
{
    float2 q = p / 1700.0 - OceanWindDirection * OceanEffectTime * 0.012;
    float n = OceanNoise2(q) * 0.65 + OceanNoise2(q * 2.3 + 4.7) * 0.35;
    return lerp(1.0, 0.25 + 1.5 * n, OceanWindVariation);
}

float4 OceanChopSample(
    sampler2D atlas,
    float2 p,
    float4 transform,
    float4 frames,
    float2 cellUv,
    float heightScale,
    float slopeScale)
{
    float2 local = float2(
        transform.y * p.x + transform.z * p.y,
        -transform.z * p.x + transform.y * p.y) * transform.x;
    float2 offset = frac(local) * cellUv;
    float4 v = lerp(
        tex2D(atlas, frames.xy + offset),
        tex2D(atlas, frames.zw + offset),
        transform.w);
    float h = (v.r * 2.0 - 1.0) * heightScale;
    float2 s = (v.gb * 2.0 - 1.0) * slopeScale;
    return float4(
        h,
        transform.y * s.x - transform.z * s.y,
        transform.z * s.x + transform.y * s.y,
        v.a);
}

struct OceanSample
{
    float2 Slope;
    float Height;
    float Foam;
    float Depth;
    float Rock;
    // 被接管的原版沙岸 Tile 中，平均水线以下（有符号岸距 > 0）才是水。
    float Water;
    float Film;
    float4 Debug;
    float4 DebugB;
};

float OceanShoreWater(float4 shore)
{
    float signedDistance = shore.r * OceanShoreDecode.x - OceanShoreDecode.y;
    return shore.a > 0.5 ? saturate(signedDistance / OceanArtPixel + 0.5) : 1.0;
}

// 沙岸的平均水线是静态的：水线下方一小段内让水体光学效果从零渐入，
// 只让移动的上冲前沿成为可见水线，避免原版岸线美术轮廓变成固定描边。
float OceanShoreFilm(float4 shore)
{
    float signedDistance = shore.r * OceanShoreDecode.x - OceanShoreDecode.y;
    // 只对沙岸渐入；岩岸、码头附近 B 通道接近 1，保持原有清晰水边。
    return lerp(smoothstep(0.0, OceanWaterlineFadePixels, signedDistance), 1.0, shore.b);
}

OceanSample OceanEvaluate(float2 p)
{
    float2 uv = p * OceanInvWorldSize;
    float4 phase = tex2D(OceanPhaseSampler, uv);
    float4 flow = tex2D(OceanFlowSampler, uv);
    float4 shore = tex2D(OceanShoreSampler, uv);
    float depth = flow.b;
    float exposure = flow.a;
    float2 direction = flow.rg * 2.0 - 1.0;
    direction /= max(length(direction), 0.001);
    float w = OceanWaveCoordinate(phase);

    // ---- 涌浪：Green 定律浅水增幅、γ 破碎上限、越近破碎越尖的余摆线剖面
    float envelope = OceanSwellEnvelope(w, p);
    float shoaled = OceanSwellAmplitude * envelope
        * min(pow(max(depth, 0.02), -0.25), 3.0) * exposure;
    float limit = 0.5 * OceanBreakerGamma * depth;
    float ratio = shoaled / max(limit, 0.0001);
    float broken = smoothstep(0.85, 1.2, ratio);
    float amplitude = shoaled / max(1.0, ratio);
    float sharp = 0.2 + 0.5 * saturate(ratio);
    float theta = OceanTau * (frac(w + 0.5) - 0.5);
    float tp = theta;
    [unroll]
    for (int iteration = 0; iteration < 4; iteration++)
        tp -= (tp - sharp * sin(tp) - theta) / (1.0 - sharp * cos(tp));
    float heightN = cos(tp);
    float slopeN = -sin(tp) / (1.0 - sharp * cos(tp));
    float speed = OceanSwellDeepSpeed * sqrt(max(depth, 0.03));
    float2 phaseGradient = -(OceanTau / (OceanSwellPeriod * speed)) * direction;
    float swellHeight = amplitude * OceanSwellHeight * heightN;
    float2 swellSlope = amplitude * OceanSwellHeight * slopeN * phaseGradient;

    // 破碎白沫：浪峰唇部 + 向海拖尾，沿浪峰分段；再加持续漂移的残余网状泡沫。
    float ph = frac(w);
    float angle = OceanTau * w / 16.0;
    float segment = 0.45 + 0.9 * OceanNoise2(p / 170.0 + 3.0 * float2(cos(angle), sin(angle)));
    float lip = exp(-ph * 16.0) + smoothstep(0.975, 1.0, ph);
    float2 drift = p - OceanSwellDirection * OceanEffectTime * 22.0;
    float lace = OceanNoise2(drift / 30.0) * 0.6 + OceanNoise2(drift / 12.0 + 5.3) * 0.4;
    float surfFoam = broken * (segment * (0.75 * lip + 0.3 * exp(-ph * 3.0))
        + 0.38 * smoothstep(0.5, 0.8, lace));

    // ---- 风浪：两级 FFT 图集，风区噪声调制疏密，浅水与破碎区抑制
    float wind = OceanWindModulation(p);
    float chopWeight = OceanChopAmplitude * wind * smoothstep(0.0, 0.3, depth) * (1.0 - 0.6 * broken);
    float4 c0 = OceanChopSample(
        OceanChopSampler0, p, OceanChop0Transform, OceanChop0Frames,
        OceanChopCellUv.xy, OceanChopScales.x, OceanChopScales.y);
    float4 c1 = OceanChopSample(
        OceanChopSampler1, p, OceanChop1Transform, OceanChop1Frames,
        OceanChopCellUv.zw, OceanChopScales.z, OceanChopScales.w);
    float chopHeight = (c0.x + c1.x * OceanChopFine) * chopWeight;
    float2 chopSlope = (c0.yz + c1.yz * OceanChopFine) * chopWeight;
    float whitecap = smoothstep(
        OceanWhitecapThreshold,
        OceanWhitecapThreshold + 0.35,
        max(c0.w, c1.w) * wind * OceanChopAmplitude)
        * smoothstep(0.1, 0.4, depth);

    OceanSample s;
    s.Slope = chopSlope + swellSlope;
    s.Debug = float4(
        swellHeight / max(OceanHeightReference, 1.0) * 0.5 + 0.5,
        chopHeight / max(OceanHeightReference, 1.0) * 0.5 + 0.5,
        depth,
        exposure);
    s.DebugB = float4(frac(w), w / 16.0, envelope * 0.5, broken);
    float slopeLength = length(s.Slope);
    if (slopeLength > 1.2)
        s.Slope *= 1.2 / slopeLength;
    s.Height = chopHeight + swellHeight;
    // 白浪封顶：大风/雷暴时白浪更多，但始终保持碎片状，不会连成一整块。
    s.Foam = max(min(whitecap, 0.7), min(surfFoam * OceanSurfFoam, 1.3));
    s.Depth = depth;
    s.Rock = shore.b;
    s.Water = OceanShoreWater(shore);
    s.Film = OceanShoreFilm(shore);
    return s;
}

float3 OceanBodyColor(float depth)
{
    float3 c = lerp(OceanCoastShallowColor, OceanCoastMidColor, smoothstep(0.0, 0.35, depth));
    return lerp(c, OceanCoastDeepColor, smoothstep(0.3, 1.0, depth));
}

// 水底 Tile 按美术像素取 texel 中心：线性采样器下也保持像素画清晰，不会糊成渐变。
float3 OceanSampleBed(float2 world)
{
    float2 tileUv = frac(world / max(WaterBottomWorldTileSize, 1.0));
    float2 texels = max(floor(WaterBottomUvSize / max(WaterBottomTexelSize, 1e-6) + 0.5), 1.0);
    float2 texel = min(floor(tileUv * texels), texels - 1.0);
    float4 bed = tex2D(
        WaterBottomSampler,
        WaterBottomUvOrigin + (texel + 0.5) * WaterBottomTexelSize);
    return bed.rgb / max(bed.a, 0.003);
}

// 两层白沫（半透明薄边 + 厚核心），以预乘 Alpha 叠在 acc 之上。
// 白沫是漫反射体：受阳光（暖）与天光（冷）共同照明，朝阳面更亮、背光面偏蓝灰；
// 薄边透出下方水色，厚处接近白色；亮度带轻微随机起伏，避免大片完全相同的纯白。
// OceanFoamLighting = 0 时退回旧的平涂白色（便于对比）。
float4 OceanFoamOver(float4 acc, float amount, float2 p, float2 slope, float3 waterTint)
{
    float threshold = 1.0 - clamp(amount, 0.0, 1.2);
    float pattern = OceanNoise2(p / 18.0 + float2(OceanEffectTime * 0.05, 0.0)) * 0.55
        + OceanNoise2(p / 7.0 + float2(3.1, OceanEffectTime * 0.09)) * 0.45;
    float edge = smoothstep(threshold, threshold + 0.1, pattern);
    float core = smoothstep(threshold + 0.1, threshold + 0.24, pattern);
    float alpha = edge * lerp(0.5, 0.92, core);

    // 白沫同时被蓝色天光照亮，色偏远弱于阳光本身：只取一半阳光色相。
    float facing = saturate(0.5 + 1.5 * dot(-slope, OceanSunDirection.xy));
    float3 foamSun = lerp(float3(1.0, 1.0, 1.0), OceanSunColor, 0.5);
    float3 light = foamSun * lerp(0.76, 1.0, facing) + OceanSkyColor * 0.12;
    float variation = 0.93 + 0.1 * OceanNoise2(p / 11.0 + 7.3);
    float3 shaded = OceanFoamColor * light * variation;
    float3 lit = lerp(lerp(waterTint, shaded, 0.6), shaded, core);
    float3 flat = OceanFoamColor * lerp(0.85, 1.0, core);
    float3 color = lerp(flat, lit, OceanFoamLighting);
    return float4(color * alpha + acc.rgb * (1.0 - alpha), alpha + acc.a * (1.0 - alpha));
}

float OceanSwashFront(float tau, float runup)
{
    float t = tau / OceanSwashFraction;
    if (t >= 1.0)
        return 0.0;
    float s = t < OceanUprushFraction
        ? t / OceanUprushFraction - 1.0
        : (t - OceanUprushFraction) / (1.0 - OceanUprushFraction);
    return runup * (1.0 - s * s);
}

// 返回该位置在本浪回流中重新露出的时刻（以浪周期为单位）；未被覆盖时返回 -1。
float OceanUncoverTau(float runup, float e)
{
    if (e >= runup)
        return -1.0;
    return OceanSwashFraction
        * (OceanUprushFraction + sqrt(1.0 - e / runup) * (1.0 - OceanUprushFraction));
}

float OceanRunup(float n, float2 p, float exposure)
{
    return OceanRunupPixels
        * clamp(OceanSwellEnvelope(n, p), 0.15, OceanRunupMaxEnvelope)
        * exposure;
}

float4 OceanComposeSwash(float2 p)
{
    float2 uv = p * OceanInvWorldSize;
    float4 shore = tex2D(OceanShoreSampler, uv);
    float signedDistance = shore.r * OceanShoreDecode.x - OceanShoreDecode.y;

    // 上冲用独立的上冲时钟：同一条岸线法线上的沙地与浅水共用水线处的时刻。
    float4 phase = tex2D(OceanSwashPhaseSampler, uv);
    float4 flow = tex2D(OceanFlowSampler, uv);
    // 沙地，或沙岸平均水线下方的极浅水（水膜跨过平均水线连续变厚）。
    float ground = max(step(0.5, shore.g), step(0.0, signedDistance) * (1.0 - shore.b));
    float e = max(-signedDistance, 0.0);
    float exposure = flow.a;

    float w = OceanWaveCoordinate(phase);
    float n = floor(w);
    float tau = w - n;
    float r0 = OceanRunup(n, p, exposure);
    float r1 = OceanRunup(n - 1.0, p, exposure);
    float r2 = OceanRunup(n - 2.0, p, exposure);
    // 回流末段水线退到平均水线以下（最多为本浪上冲距离的一部分），露出一条湿沙，
    // 下一个浪到达前恢复；τ=0.6–1.0 的 sin² 包络在浪交界处为零，前沿连续。
    float drawdownPhase = saturate((tau - 0.6) / 0.4);
    float drawdown = sin(3.1415927 * drawdownPhase);
    drawdown *= drawdown * OceanBackwashDrawdown * r0;
    // 水膜厚度 = 上冲前沿 + 平均水线下的静水深。
    float film = OceanSwashFront(tau, r0) - drawdown + signedDistance;
    float cover = saturate(film / 2.5 + 0.5);

    // 湿沙按"最近一次露出水面后的时间"解析衰减，回看三个浪，无需历史缓冲。
    float wet = cover;
    float u0 = OceanUncoverTau(r0, e);
    float u1 = OceanUncoverTau(r1, e);
    float u2 = OceanUncoverTau(r2, e);
    if (u0 >= 0.0)
    {
        // 本浪已漫过（上冲到达后）而按抛物线公式尚未露出的沙地：回流退水可能已让它提前露出，
        // 但它刚被水覆盖过，应保持全湿，不能退回上一个浪的较干状态。
        float arrive = OceanSwashFraction * OceanUprushFraction * (1.0 - sqrt(saturate(1.0 - e / r0)));
        float sinceUncover = tau >= u0 ? exp(-(tau - u0) * OceanSwellPeriod / OceanDryingSeconds) : 1.0;
        if (tau >= arrive)
            wet = max(wet, sinceUncover);
    }
    if (u1 >= 0.0)
        wet = max(wet, exp(-(tau + 1.0 - u1) * OceanSwellPeriod / OceanDryingSeconds));
    if (u2 >= 0.0)
        wet = max(wet, exp(-(tau + 2.0 - u2) * OceanSwellPeriod / OceanDryingSeconds));

    float uprush = step(tau / OceanSwashFraction, OceanUprushFraction);
    float lip = exp(-max(film, 0.0) / OceanSwashFoamWidth);
    float foam = cover * (lip * lerp(0.55, 1.15, uprush)
        + lerp(0.08, 0.25 * saturate(1.0 - tau / OceanSwashFraction / OceanUprushFraction), uprush));

    // 预乘 Alpha 从下到上：湿沙压暗 → 湿沙天光 → 水膜 → 白沫。
    float4 acc = float4(0.0, 0.0, 0.0, wet * OceanWetDarkening);
    acc.rgb += OceanSkyColor * 0.09 * wet * wet * (0.55 + 0.45 * OceanNoise2(p / 36.0));
    float filmDepth = max(film, 0.0) / OceanSandShelf * 0.6;
    float filmAlpha = cover * (1.0 - exp(-filmDepth * OceanClarity));
    acc = float4(
        OceanBodyColor(filmDepth) * filmAlpha + acc.rgb * (1.0 - filmAlpha),
        filmAlpha + acc.a * (1.0 - filmAlpha));
    acc = OceanFoamOver(acc, foam, p, float2(0.0, 0.0), OceanBodyColor(filmDepth));
    return acc * ground;
}

// 雨滴涟漪：每个网格单元在随机位置、随机时刻落下一滴，圆环向外扩散并衰减。
// 返回 xy = 附加坡度（扰动倒影与高光），z = 圆环亮度。只查 3×3 邻格，圆环半径不超过一格。
float3 OceanRainRipples(float2 p)
{
    float3 result = 0.0;
    float2 cell = floor(p / OceanRainCellPixels);
    [unroll]
    for (int dy = -1; dy <= 1; dy++)
    {
        [unroll]
        for (int dx = -1; dx <= 1; dx++)
        {
            float2 c = cell + float2(dx, dy);
            float seed = c.x * 157.0 + c.y * 113.0;
            // 一次哈希派生本格的全部随机量（位置、相位、周期），减少逐格开销。
            float h1 = OceanHash11(seed);
            float h2 = frac(h1 * 13.73 + 0.31);
            float h3 = frac(h1 * 71.37 + 0.67);
            float period = 1.1 + 0.8 * frac(h1 * 5.17 + 0.13);
            float age = frac(OceanEffectTime / period + h1);
            float2 center = (c + 0.15 + 0.7 * float2(h2, h3)) * OceanRainCellPixels;
            float2 offset = p - center;
            float distance = length(offset);
            float radius = age * OceanRainCellPixels * 0.9;
            float band = (distance - radius) / 3.0;
            float envelope = exp(-band * band) * (1.0 - age) * (1.0 - age);
            result.xy += offset / max(distance, 1.0) * sin(band * 2.4) * envelope * 0.35;
            result.z += envelope;
        }
    }

    return result * OceanRainIntensity;
}

float4 OceanComposeWater(float2 surfaceUv, float2 p, float coverage)
{
    OceanSample s = OceanEvaluate(p);
    float ring = 0.0;
    [branch]
    if (OceanRainIntensity > 0.001)
    {
        float3 rain = OceanRainRipples(p);
        s.Slope += rain.xy;
        ring = rain.z;
    }
    float2 reflectionUv = surfaceUv
        + s.Slope * OceanOptical * ReflectionDistortionStrength / max(SurfaceWorldSize, 1.0);
    float inside = step(0.0, reflectionUv.x) * step(reflectionUv.x, 1.0)
        * step(0.0, reflectionUv.y) * step(reflectionUv.y, 1.0);
    float4 acc = tex2D(ReflectionSampler, saturate(reflectionUv)) * inside;
    float3 normal = normalize(float3(-s.Slope, 1.0));
    float3 halfDirection = normalize(OceanSunDirection + float3(0.0, 0.0, 1.0));
    float specular = pow(saturate(dot(normal, halfDirection)), OceanShininess) * OceanSpecular;
    acc.rgb += OceanSunColor * specular;
    // 雨滴圆环：一圈淡淡的天光反射。
    float ringAlpha = saturate(ring * 0.22);
    acc = float4(OceanSkyColor * ringAlpha + acc.rgb * (1.0 - ringAlpha), ringAlpha + acc.a * (1.0 - ringAlpha));
    acc = OceanFoamOver(acc, s.Foam, p, s.Slope, lerp(OceanBodyColor(s.Depth), OceanSkyColor, 0.35));
    return acc * coverage;
}

float4 WaterBottomRefractionOceanPS(VSOutput input) : COLOR
{
    float2 world = SurfaceWorldOrigin + input.TexCoord * SurfaceWorldSize;
    float4 mask = SampleWaterMask(world);
    float coverage = mask.r * mask.g;
    clip(coverage - 0.001);

    float2 p = OceanSnap(world);
    OceanSample s = OceanEvaluate(p);
    float transmission = exp(-s.Depth * OceanClarity);
    float2 refracted = OceanSnap(p + s.Slope * BottomRefractionStrength * OceanRefraction * (0.3 + s.Depth * 2.0));
    float3 bed = OceanSampleBed(refracted);
    bed = lerp(bed, bed * 0.62, s.Rock);
    float3 color = lerp(OceanBodyColor(s.Depth), bed, transmission);
    color *= max(0.0, 1.0 + OceanDiffuse * dot(-s.Slope, OceanSunDirection.xy) * 1.6);
    color = lerp(color, OceanSkyColor, min(dot(s.Slope, s.Slope) * OceanSkyReflection * 1.5, 0.32));
    float crest = saturate(s.Height / OceanHeightReference);
    color += OceanCrestColor * OceanCrestGlow * crest * crest * crest * (1.0 - transmission * 0.8);
    // 沙岸平均水线附近：水体光学效果渐入，此处的湿沙与水膜由 Surface 的上冲合成提供；
    // 接管的沙岸 Tile 在水线以上直接画沙底（与原版岸线同一张湿沙 Tile）。
    color = lerp(bed, color, s.Film);
    color = lerp(OceanSampleBed(p), color, s.Water);
    if (OceanDebugView > 0.5)
    {
        float v = OceanDebugView;
        color = v < 1.5 ? s.Debug.xxx : v < 2.5 ? s.Debug.yyy : v < 3.5 ? s.Debug.zzz : v < 4.5 ? s.Debug.www
            : v < 5.5 ? s.DebugB.xxx : v < 6.5 ? s.DebugB.yyy : v < 7.5 ? s.DebugB.zzz : s.DebugB.www;
    }
    return float4(color * coverage, coverage);
}

float4 WaterSurfaceCompositeOceanPS(VSOutput input) : COLOR
{
    float2 surfaceUv = input.TexCoord;
    float2 world = SurfaceWorldOrigin + surfaceUv * SurfaceWorldSize;
    float4 mask = SampleWaterMask(world);
    float2 p = OceanSnap(world);
    float4 shore = tex2D(OceanShoreSampler, p * OceanInvWorldSize);
    float water = mask.r * mask.g * OceanShoreWater(shore);
    // 上冲/湿沙层：水线以上的沙地，以及水体光学效果尚未渐入的极浅水。
    float swash = 1.0 - water * OceanShoreFilm(shore);
    float4 result = 0.0;
    if (swash > 0.001)
        result = OceanComposeSwash(p) * swash;
    if (water > 0.001)
    {
        float4 top = OceanComposeWater(surfaceUv, p, water);
        result = top + result * (1.0 - top.a);
    }
    result *= input.Color.a;
    clip(result.a + result.r + result.g + result.b - 0.001);
    return result;
}
