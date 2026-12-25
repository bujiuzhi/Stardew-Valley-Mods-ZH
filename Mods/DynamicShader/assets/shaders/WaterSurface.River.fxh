//=============================================================================
// WaterSurface.River.fxh
// 内陆水面（河流、湖、池塘）。来自 prototypes/water-lab/river.html：
//   最终颜色 = 水下部分 × (1 − F) + 水面反射 × F + 太阳闪点
//   Bottom 输出不透明的水下部分；Composite 输出预乘 Alpha 的水面层（Alpha = 反射率 F）。
// 波面坡度来自 RiverWaveAtlas 烘焙的可循环动画图集（两级），折射、反射、闪点共用同一份坡度。
// 岸线场、岸边地面颜色由 RiverShoreField 随 Water Mask 一起生成：
//   WaterShoreDistanceTexture = (浅水带岸距, 朝北岸沿距离, 离岸方向 xy)
//   WaterBottomTexture        = 岸边地面颜色（每 Tile 一个纹素）
// 依赖 WaterSurface.Caustics.fxh（ComputeCaustics）与 WaterSurface.Ocean.fxh（OceanNoise2）。
//=============================================================================

// 波面动画图集：RG 主波坡度，BA 细碎波纹坡度；每帧带 1 纹素环绕边，帧内坐标自行取小数
texture RiverWaveTexture;
sampler2D RiverWaveSampler : register(s6) = sampler_state
{
    Texture = <RiverWaveTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

// 一个纹素 = 一个美术像素：卵石与砂砾是像素风的，按点采样
texture RiverBedTexture;
sampler2D RiverBedSampler : register(s7) = sampler_state
{
    Texture = <RiverBedTexture>;
    MinFilter = Point;
    MagFilter = Point;
    MipFilter = None;
    AddressU = Wrap;
    AddressV = Wrap;
};

texture RiverBedNoiseTexture;
sampler2D RiverBedNoiseSampler : register(s8) = sampler_state
{
    Texture = <RiverBedNoiseTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Wrap;
    AddressV = Wrap;
};

float2 RiverWaveInvPatch;        // (1 / 主波平铺周期, 1 / 细碎波纹平铺周期)
float4 RiverWaveFrames;          // 相邻两帧在图集中的 UV 原点 (xy, zw)
float3 RiverWaveFrame;           // (一帧的 UV 尺寸 xy, 两帧的插值权重)
float4 RiverWave;                // (横向拉伸, 坡度, 细碎波纹比例, 阵风反差)
float4 RiverNoiseDrift;          // 阵风与岸边涟漪强弱的噪声漂移（晶格单位，C# 按周期取模）
float4 RiverShore;               // (贴岸减弱, 减弱范围, 涟漪坡度, 涟漪传播距离)
float3 RiverShoreWave;           // (涟漪波数, 涟漪相位 ωt, 水线亮边强度)
float4 RiverDepth;               // (浅水带宽度 Tile, 贴岸水深, 一般水深, 水深起伏)
float RiverShelfVariation;       // 浅水带宽度沿岸的变化幅度（0..1）
float4 RiverDeep;                // (河心水深, 开始加深的离岸距离 Tile, 达到河心水深的距离, 深潭反差)
float3 RiverAbsorption;
float4 RiverDeepColor;           // rgb 一般水深处的水体颜色, a 浓度
float3 RiverCenterColor;         // 河心水深处的水体颜色
float3 RiverSandTint;
float3 RiverBedDeepColor;
float3 RiverStoneColorA;
float3 RiverStoneColorB;
float4 RiverBed;                 // (取岸色比例, 基础亮度, 明暗斑驳, 折射偏移/米)
float4 RiverStone;               // (岸边密度, 深处密度, 亮度解码, 深处岩石斑的亮度倍率)
float4 RiverBedPatch;            // rgb 水草颜色, a 水草覆盖强度
float2 RiverBedInvSize;          // (1 / 细节纹理世界周期, 1 / 噪声纹理世界周期)
float4 RiverBankWorldRect;       // 岸边地面颜色纹理覆盖的世界矩形 (x, y, 1/w, 1/h)
float4 RiverCaustic;             // (强度, 近岸带的底光压暗, 近岸带满强度到, 近岸带淡出到)（后两项是离岸美术像素）
float RiverCausticGlint;         // 近岸焦散带里闪点减弱的比例
float2 RiverCausticDepthFade;    // 焦散随水深淡出（米）：从 .x 开始变淡，到 .y 消失
float3 RiverSunColor;            // 阳光颜色 × 直射强度
float3 RiverSunDirection;
float3 RiverViewDirection;
float3 RiverSkyHorizon;
float3 RiverSkyZenith;
float4 RiverReflection;          // (反射强度, 反射上限, 倒影亮度, 倒影最低反射率)
float RiverNearShoreFloor;       // 紧贴岸沿时倒影最低反射率再乘的系数（离岸 4→28 美术像素升到 1）
float4 RiverEdge;                // (描边强度, 描边明度, 水下暗带强度, 暗带宽度)
float4 RiverGlint;               // (闪点强度, 坡度放大, 锐度, 太阳方向大片反光)
float RiverGlintHalo;            // 闪点周围光晕的强度
float3 RiverGlintHalf;           // 闪点的半程向量（C# 给出：所需坡度固定，方向只受光源少量影响）
float2 RiverDistortion;          // (折射比例, 倒影扰动比例)

static const float RiverArtPixel = 4.0;
static const float RiverTilePixels = 64.0;

// 两个倍频程的值噪声，约在 [0,1]；p 的单位是晶格
float RiverNoise(float2 p)
{
    return OceanNoise2(p) * 0.65 + OceanNoise2(p * 2.3 + 4.7) * 0.35;
}

struct RiverShoreData
{
    float shelfArt;      // 到“看得到岸壁”的岸沿的距离（美术像素）
    float northArt;      // 到朝北岸沿的距离（美术像素）
    float allArt;        // 到任意岸沿的距离
    float2 away;         // 离岸方向
    float phase;         // 沿岸变化的涟漪相位
    float strength;      // 沿岸变化的涟漪强弱
};

RiverShoreData ResolveRiverShore(float2 worldPosition)
{
    RiverShoreData shore;
    float4 data = SampleWaterShoreData(worldPosition);
    shore.shelfArt = data.r * (255.0 / 2.0);
    shore.northArt = data.g * (255.0 / 4.0);
    shore.allArt = min(shore.shelfArt, shore.northArt);
    shore.away = data.ba * 2.0 - 1.0;
    shore.phase = RiverNoise(worldPosition / 70.0) * 9.0;
    shore.strength = smoothstep(
        0.3,
        0.65,
        RiverNoise(worldPosition / 95.0 + 40.0 + RiverNoiseDrift.zw));
    return shore;
}

// 水面坡度 (∂h/∂x, ∂h/∂y)：开阔水面的风浪 + 岸边的相互作用
float2 ComputeRiverSlope(float2 worldPosition, RiverShoreData shore)
{
    float2 p = float2(worldPosition.x / RiverWave.x, worldPosition.y);
    float2 mainUv = frac(p * RiverWaveInvPatch.x) * RiverWaveFrame.xy;
    float2 detailUv = frac(p * RiverWaveInvPatch.y) * RiverWaveFrame.xy;
    float2 mainSlope = lerp(
        tex2D(RiverWaveSampler, RiverWaveFrames.xy + mainUv).rg,
        tex2D(RiverWaveSampler, RiverWaveFrames.zw + mainUv).rg,
        RiverWaveFrame.z);
    float2 detailSlope = lerp(
        tex2D(RiverWaveSampler, RiverWaveFrames.xy + detailUv).ba,
        tex2D(RiverWaveSampler, RiverWaveFrames.zw + detailUv).ba,
        RiverWaveFrame.z);
    float2 slope = (mainSlope - 0.5) * 8.0 + (detailSlope - 0.5) * (8.0 * RiverWave.z);
    slope.x /= RiverWave.x;

    // 阵风：缓慢漂移的大范围“平静区 / 起皱区”
    float gust = RiverNoise(
        float2(worldPosition.x / 2.2, worldPosition.y) / 330.0 + RiverNoiseDrift.xy);
    slope *= RiverWave.y * lerp(
        1.0 - RiverWave.w,
        1.0 + RiverWave.w * 0.6,
        smoothstep(0.3, 0.7, gust));

    // 贴岸处水浅、受岸壁约束，风浪明显变小
    float distance = shore.allArt * RiverArtPixel;
    slope *= lerp(1.0 - RiverShore.x, 1.0, smoothstep(0.0, RiverShore.y, distance));
    // 波浪拍到岸壁后回荡：沿离岸方向向外传播、逐渐衰减的涟漪
    slope += shore.away * (RiverShore.z
        * cos(RiverShoreWave.x * distance - RiverShoreWave.y + shore.phase)
        * exp(-distance / RiverShore.w)
        * shore.strength);
    return slope;
}

float3 SampleRiverBankColor(float2 worldPosition)
{
    float2 uv = (worldPosition - RiverBankWorldRect.xy) * RiverBankWorldRect.zw;
    return tex2D(WaterBottomSampler, saturate(uv)).rgb;
}

// 水底颜色：浅处是岸边地面的颜色，往深处过渡到统一的底色；叠加砂砾颗粒与成片的卵石
float3 ComputeRiverBed(float2 p, float shoreTiles, float depth01, float deepening, float3 bankColor)
{
    float4 noise = tex2D(RiverBedNoiseSampler, p * RiverBedInvSize.y);
    float4 detail = tex2D(
        RiverBedSampler,
        (floor(p / RiverArtPixel) + 0.5) * (RiverArtPixel * RiverBedInvSize.x));

    float3 sand = lerp(RiverSandTint, bankColor, RiverBed.x);
    float3 base = lerp(
        sand,
        RiverBedDeepColor,
        smoothstep(0.4, 1.0, depth01 + (noise.r - 0.5) * 0.4));
    base *= 1.0 + RiverBed.z * (noise.g - 0.5) * 0.7;
    // 深处的大尺度内容：成片的深色岩石与水草。小卵石在深处看不清，大块的明暗斑能透过水看到。
    // 只出现在比一般水深更深的地方（deepening：0 = 一般水深，1 = 河心水深），浅水带保持干净。
    float deep = smoothstep(0.1, 0.6, deepening);
    base *= lerp(
        1.0,
        RiverStone.w,
        smoothstep(0.52, 0.66, noise.b) * deep * min(RiverBed.z, 1.0));
    base = lerp(
        base,
        RiverBedPatch.rgb,
        smoothstep(0.56, 0.7, noise.r) * deep * RiverBedPatch.a);
    // 砂砾颗粒只在看得清水底的浅处出现
    base *= lerp(1.0, detail.a * 0.6 + 0.7, 1.0 - smoothstep(0.25, 0.8, depth01));

    float near = 1.0 - smoothstep(0.2, 1.8, shoreTiles);
    float density = lerp(RiverStone.y, RiverStone.x, near)
        * smoothstep(0.32, 0.6, noise.a + near * 0.35);
    // 深处的卵石略微淡一些，但仍然看得出来
    float visible = 1.0 - 0.2 * smoothstep(0.45, 0.95, depth01);
    float stone = step(detail.g, density);
    float shadow = step(detail.b, density) * (1.0 - stone);
    base *= lerp(1.0, 0.5, shadow * visible);
    float3 stoneColor = lerp(
        base * 1.3,
        lerp(RiverStoneColorA, RiverStoneColorB, frac(detail.g * 37.0)),
        0.8) * (detail.r * RiverStone.z);
    return lerp(base, stoneColor, stone * visible);
}

float ComputeRiverDepth(float2 worldPosition, RiverShoreData shore)
{
    // 岸是陡的：一圈窄浅水带，随后很快到达一般水深，再叠加缓慢的随机起伏
    float shoreTiles = shore.shelfArt / 16.0;
    // 浅水带的宽度沿岸有宽有窄（有些地方像浅滩一样伸得更远），不是给岸线套一圈等宽的边
    float shelfWidth = RiverDepth.x * lerp(
        1.0 - RiverShelfVariation,
        1.0 + RiverShelfVariation,
        RiverNoise(worldPosition / 380.0 + 5.0));
    float profile = 1.0 - exp(-pow(max(shoreTiles / shelfWidth, 0.0), 1.25));
    float depth = RiverDepth.y + (RiverDepth.z - RiverDepth.y) * profile
        * (1.0 + RiverDepth.w * (RiverNoise(worldPosition / 520.0 + 11.0) * 2.0 - 1.0));

    // 之后继续向河心缓慢加深。朝北的岸沿没有浅水带，按离岸一格起算；
    // 大范围的深潭与浅滩让宽阔水面不是一整片同样的深度。
    float centerTiles = min(shore.shelfArt, shore.northArt + 16.0) / 16.0;
    float pool = lerp(
        1.0 - RiverDeep.w,
        1.0 + RiverDeep.w * 0.4,
        smoothstep(0.3, 0.7, RiverNoise(worldPosition / 1100.0 + 23.0)));
    return depth + (RiverDeep.x - RiverDepth.z)
        * smoothstep(RiverDeep.y, RiverDeep.z, centerTiles) * pool;
}

// 近岸焦散带的权重：紧贴岸沿（水深不到 0.3）淡入，离岸 RiverCaustic.z → .w 美术像素淡出，
// 水越深越淡。朝北的岸沿没有浅水带，贴岸就是一般水深，那里的焦散自然少很多，而且沿岸时有时无。
float RiverCausticBand(RiverShoreData shore, float depth)
{
    return smoothstep(0.02, 0.3, depth)
        * (1.0 - smoothstep(RiverCaustic.z, RiverCaustic.w, shore.allArt))
        * (1.0 - smoothstep(RiverCausticDepthFade.x, RiverCausticDepthFade.y, depth));
}

float4 ShadeRiverBottom(
    float2 worldPosition, float coverage, RiverShoreData shore, float2 slope, float depth, float causticBand)
{
    float shoreTiles = shore.shelfArt / 16.0;
    float depth01 = saturate(depth / RiverDepth.z);

    // 水底是像素风的“画”：折射只移动取样位置，取样点落在美术像素中心
    float2 refractedPosition = worldPosition - slope * (RiverBed.w * RiverDistortion.x * depth);
    float2 bedPosition = (floor(refractedPosition / RiverArtPixel) + 0.5) * RiverArtPixel;
    // 0 = 一般水深，1 = 河心水深
    float deepening = saturate((depth - RiverDepth.z) / max(RiverDeep.x - RiverDepth.z, 0.001));
    float3 albedo = ComputeRiverBed(
        bedPosition,
        shoreTiles,
        depth01,
        deepening,
        SampleRiverBankColor(worldPosition));

    // 美术颜色本身就是“受光后的颜色”：水下的底面略暗于岸上同色的地面，
    // 只有焦散亮线会超过这个亮度。
    float3 transmittanceUp = exp(-RiverAbsorption * depth);
    float3 transmittanceDown = exp(-RiverAbsorption * depth * 1.3);
    // 焦散只留在近岸的浅水带：离岸越远越淡，整片水面不会都是亮纹。
    // 带内的底光略压暗，亮线之间变暗，焦散靠对比显出来，整体不变亮。
    // 焦散是照在水底的光，不是画在水底的颜色：亮线只有 1–2 世界像素宽，
    // 吸附到美术像素中心会断成一串方块，所以用折射后的连续位置取样。
    float3 caustic = ComputeCaustics(refractedPosition) * (RiverCaustic.x * causticBand);
    float3 lighting = RiverBed.y * (1.0 - RiverCaustic.y * causticBand) + RiverSunColor * caustic;
    float3 bedLit = albedo * transmittanceDown * lighting;
    // 水体颜色：一般水深处是青色，只有接近河心水深的那一块才变深变蓝
    float3 bodyColor = lerp(
        RiverDeepColor.rgb,
        RiverCenterColor,
        smoothstep(0.35, 1.0, deepening));
    float3 under = bedLit * transmittanceUp
        + bodyColor * (1.0 - exp(-RiverDeepColor.a * depth));
    // 朝北岸沿下方的暗带：水下被岸壁挡住光的那一段
    under *= 1.0 - RiverEdge.z * (1.0 - smoothstep(0.0, RiverEdge.w, shore.northArt));
    // 柔和压顶：焦散的亮线保持清晰，但不把整圈浅水带顶到纯白
    float3 hot = max(under - 0.95, 0.0);
    under = min(under, 0.95) + hot / (1.0 + hot * 2.5);
    return float4(under * coverage, coverage);
}

float4 ShadeRiverSurface(
    VSOutput input, float2 worldPosition, float coverage, RiverShoreData shore, float2 slope,
    float causticBand)
{
    float2 surfaceUv = input.TexCoord;
    float3 normal = normalize(float3(-slope, 1.0));
    float3 view = RiverViewDirection;

    // ---- 天空反射：背向镜头倾斜的波面反射地平线的亮色，形成细的波峰线
    float3 reflected = reflect(-view, normal);
    float3 sky = lerp(
        RiverSkyHorizon,
        RiverSkyZenith,
        pow(saturate(reflected.z), 0.6));
    // 太阳周围的天空更亮：反射方向靠近太阳的波面连成一片柔和的反光
    sky += RiverSunColor * (RiverGlint.w
        * pow(saturate(dot(reflected, RiverSunDirection)), 24.0));
    float fresnel = min(
        (0.02 + 0.98 * pow(1.0 - saturate(dot(normal, view)), 5.0)) * RiverReflection.x,
        RiverReflection.y);

    // ---- 显式倒影（岸壁、人物、物体）：被同一份坡度扰动；保证最低反射率，平静水面上也看得见
    float2 reflectionUv = surfaceUv
        + slope * float2(0.5, 1.0) * (ReflectionDistortionStrength * RiverDistortion.y)
            / max(SurfaceWorldSize, 1.0);
    float reflectionInside = step(0.0, reflectionUv.x)
        * step(reflectionUv.x, 1.0)
        * step(0.0, reflectionUv.y)
        * step(reflectionUv.y, 1.0);
    float4 reflection = tex2D(ReflectionSampler, saturate(reflectionUv)) * reflectionInside;
    // 贴岸的浅水带水底很亮，倒影本来就不明显：最低反射率从岸边向外逐渐升高，
    // 否则岸壁的倒影会把整圈浅水带盖成暗色。
    float objectReflectivity = max(
        fresnel,
        RiverReflection.w * lerp(RiverNearShoreFloor, 1.0, smoothstep(4.0, 28.0, shore.allArt)));
    float3 color = sky * (fresnel * (1.0 - reflection.a))
        + reflection.rgb * (RiverReflection.z * objectReflectivity);
    float alpha = fresnel * (1.0 - reflection.a) + objectReflectivity * reflection.a;

    // ---- 闪点：波面坡度恰好落在“反光坡度”上的地方，随波峰连续移动。全天都有（夜晚是月光），
    // 强弱与颜色跟随光源；所需坡度不随太阳方位大幅变化，否则清晨、傍晚会一个闪点都没有。
    float3 glintNormal = normalize(float3(-slope * RiverGlint.y, 1.0));
    // 输出没有泛光，这里用同一个高光的宽瓣近似亮点周围的光晕：亮芯清晰，四周有渐变。
    float glintLobe = saturate(dot(glintNormal, RiverGlintHalf));
    float glint = pow(glintLobe, RiverGlint.z) * RiverGlint.x
        + pow(glintLobe, RiverGlint.z * 0.12) * RiverGlintHalo;
    // 近岸焦散带里闪点少一些：浅水看的是水底，两层细碎亮纹不叠在一起
    color += RiverSunColor * (glint * (1.0 - RiverCausticGlint * causticBand));

    // ---- 朝北岸沿的像素描边：紧贴岸沿的一圈水面像素压成深色（在美术像素中心取样，线条干净）
    float2 maskTexel = (floor((worldPosition - WaterMaskWorldOrigin) / RiverArtPixel) + 0.5)
        * RiverArtPixel + WaterMaskWorldOrigin;
    float northPixel = SampleWaterShoreData(maskTexel).g * (255.0 / 4.0);
    float edge = RiverEdge.x * step(northPixel, 1.5);
    color = lerp(color, SampleRiverBankColor(worldPosition) * RiverEdge.y, edge);
    alpha = lerp(alpha, 1.0, edge);

    // ---- 水线亮边：涟漪的波峰离开岸沿的那一刻最亮
    float lap = 0.5 + 0.5 * cos(shore.phase - RiverShoreWave.y);
    color += float3(0.92, 0.97, 1.0) * (RiverShoreWave.z
        * (1.0 - smoothstep(0.5, 2.4, shore.allArt))
        * lap * lap
        * (0.35 + 0.65 * shore.strength));

    float visibility = coverage * input.Color.a;
    return float4(color * visibility, saturate(alpha) * visibility);
}

struct RiverTargets
{
    float4 Bottom : COLOR0;
    float4 Surface : COLOR1;
};

// 贴回只读取输出矩形覆盖的区域：非水像素在这里直接写成透明，不需要单独的清理 Pass。
// 分支里取样的纹理都不靠屏幕导数选 mip（焦散纹理只有一层），岸沿上不会出错。
RiverTargets WaterRiverCombinedPS(VSOutput input)
{
    float2 worldPosition = SurfaceWorldOrigin + input.TexCoord * SurfaceWorldSize;
    float4 mask = SampleWaterMask(worldPosition);
    float coverage = mask.r * mask.g;
    if (coverage < 0.001)
    {
        RiverTargets empty;
        empty.Bottom = 0.0;
        empty.Surface = 0.0;
        return empty;
    }

    RiverShoreData shore = ResolveRiverShore(worldPosition);
    float2 slope = ComputeRiverSlope(worldPosition, shore);
    float depth = ComputeRiverDepth(worldPosition, shore);
    float causticBand = RiverCausticBand(shore, depth);
    RiverTargets result;
    result.Bottom = ShadeRiverBottom(worldPosition, coverage, shore, slope, depth, causticBand);
    result.Surface = ShadeRiverSurface(input, worldPosition, coverage, shore, slope, causticBand);
    return result;
}
