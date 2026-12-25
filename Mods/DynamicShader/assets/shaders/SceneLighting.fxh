//=============================================================================
// SceneLighting.fxh
// 场景光照的逐像素计算（光照原型 prototypes/light-lab），屏幕合成与光晕提取共用。
// 包含前定义 LIGHT_DEPTH_REGISTER、LIGHT_SHADOW_REGISTER、LIGHT_NIGHT_REGISTER（如 s3、s4、s7）。
//
// 输入：
//   景深的深度图（半分辨率 R32F）：floor(1024 / 距离) × 2048 + 鼓起位置 × 8 + 面的种类；0 表示平地（没有画进深度图）。
//     种类：0 地面（含台地），1 屋顶、坡道（保留原画的明暗，当作地面），2 朝南的立面，3 朝东的侧墙，4 朝西的侧墙，
//     5 灌木、果树（按四边形中心鼓起；橡树、松树有自己的树冠光照），6 人物（明暗同 2，光晕提取时高光多溢出）。
//     鼓起位置是像素在四边形里的左右、上下，各 4 位。
//   太阳阴影遮罩（半分辨率 R8）：阴影贴回画面时的不透明度，没被立着的东西挡住之前的值，只在地面上用。
//
// 模型：以原画为准。原画相当于在 LightRefDir 的光下画好的，只按“现在的太阳”和“画的时候的光”之比去增减。
// 曝光跟着太阳走：向阳的平地保持原画亮度。背光面与阴影只剩天光，所以偏冷。
//=============================================================================

texture LightDepthTexture;
sampler2D LightDepthSampler : register(LIGHT_DEPTH_REGISTER) = sampler_state
{
    Texture = <LightDepthTexture>;
    MinFilter = Point; MagFilter = Point; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

texture LightShadowTexture;
sampler2D LightShadowSampler : register(LIGHT_SHADOW_REGISTER) = sampler_state
{
    Texture = <LightShadowTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

float LightAmount;          // 0：原样输出；1：完整。随太阳淡出（黄昏、夜里、雨天为 0）
float3 LightSunDir;         // 太阳方向（X 东、Y 南、Z 上），单位向量
float3 LightRefDir;         // 原画假设的光
float3 LightSunColor;       // 线性光，亮度归一
float3 LightSkyColor;
float LightFill;            // 天光占比
float LightStrength;        // 按朝向改明暗的程度
float LightWallGain;        // 朝东、朝西的面（侧墙、南北走向的栅栏）朝太阳时增亮多少
float LightShadowMax;       // 阴影的最大不透明度（阴影颜色的 A × 时间强度）
float LightExposureNow;     // 向阳平地现在的光照 / 原画的光照，用来让向阳平地保持原画亮度
float LightExposureRef;
float LightScreenHeight;    // 世界画面高度
float LightCenterY;         // 透视：屏幕中心行、强度、中心行的缩放
float LightProjStrength;
float LightMagnify;
float LightFarStart;        // 景深开始模糊的距离（远、近），以及渐变宽度；没有景深时为极大、极小
float LightNearStart;
float LightFadeWidth;
float LightPillow;          // 灌木、果树鼓起的程度
float LightPillowMax;       // 鼓起后向阳一侧最多比原画亮几倍（再叠光晕会过曝）

// ---- 夜里：原版光照图换成乘法打光（SceneLightingRenderer.TryDrawNightLightmap） ----
// 原版：世界 − 光照图²（整片减色，饱和的蓝紫）。这里：世界 ×（月光 + 灯光），在原版合成光照图的那一步做。
// 屏幕合成和光晕提取再读一次光照图：月光处颜色变淡，灯光照到的地方溢出灯光颜色的光晕。
texture LightNightTexture;  // 原版光照图
sampler2D LightNightSampler : register(LIGHT_NIGHT_REGISTER) = sampler_state
{
    Texture = <LightNightTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

float LightNight;            // 1：这一帧原版光照图换成了乘法打光
float3 LightNightBase;       // 月光与残余的太阳（按平地算），线性光的倍数
float3 LightNightLamp;       // 灯光颜色 × 增益：灯光最亮处再加的倍数
float LightNightBackground;  // 光照图里没有灯的底色（原版清屏颜色的 R × 透明度）
float LightNightPurkinje;    // 月光下颜色变淡的程度
float2 LightNightPurkinjeFade; // 线性亮度从 x 到 y：变淡逐渐减到 0（亮的像素不变淡）
float3 LightNightMoonHue;    // 月光的颜色（亮度归一）
float2 LightNightScale;      // 世界画面 UV → 光照图 UV

static const float3 LightLuma = float3(0.2126, 0.7152, 0.0722);

float LightGroundDistance(float y)
{
    float v = y - LightCenterY;
    float den = max(LightMagnify + LightProjStrength * v / LightCenterY, 0.2);
    float g = LightCenterY + v / den;
    return max(1.0 + LightProjStrength * (LightCenterY - g) / LightCenterY, 0.2);
}

// x：距离（深度图与平地取较近者），y：面的种类，zw：鼓起用的四边形内位置（0–1，只有灌木、果树有）。
// 分三步除以 8、16、16 取整，不直接除以 2048：转成 GLSL 时常数只留 6 位小数，1/2048 变成 0.000488，
// 近处的整块会少算一到几块，多出来的落进鼓起位置（左右变成 1 以上）。1/8、1/16 能精确写出，每步都取整，编译器也合并不了。
float4 LightSample(float2 uv)
{
    float v = tex2Dlod(LightDepthSampler, float4(uv, 0.0, 0.0)).r;
    float eighths = floor(v * 0.125);           // 整块 × 256 + 鼓起位置
    float kind = v - eighths * 8.0;
    float sixteenths = floor(eighths * 0.0625); // 整块 × 16 + 左右
    float localV = eighths - sixteenths * 16.0;
    float block = floor(sixteenths * 0.0625);
    float localU = sixteenths - block * 16.0;
    float ground = LightGroundDistance(uv.y * LightScreenHeight);
    if (block < 0.5)
        return float4(ground, 0.0, 0.0, 0.0);
    return float4(min(ground, 1024.0 / block), kind, localU / 15.0, localV / 15.0);
}

// 输入线性光颜色，返回：RGB 打光后的线性光颜色，A 这一点的光里太阳直射占多少（再乘朝向太阳的程度，决定高光溢出）。
float4 LightPixel(float3 color, float2 uv)
{
    if (LightAmount <= 0.0)
        return float4(color, 0.0);

    float4 here = LightSample(uv);
    // 景深模糊的地方，画面已经糊了：轮廓、立面明暗和阴影上色都是清晰的边，淡出，只留整体的色调。
    // （GLSL 的 smoothstep 要求下沿小于上沿，近处一侧写成正向。）
    float fade = (1.0 - smoothstep(LightFarStart, LightFarStart + LightFadeWidth, here.x))
        * smoothstep(LightNearStart - LightFadeWidth, LightNearStart, here.x);

    float code = here.y;
    // 立着的面都按朝南的立面算明暗（与原画一致）；朝东、朝西的面（侧墙、南北走向的栅栏）朝太阳时再增亮，背阴一侧不变。
    float3 n = code > 1.5 ? float3(0.0, 1.0, 0.0) : float3(0.0, 0.0, 1.0);
    n = normalize(lerp(float3(0.0, 0.0, 1.0), n, fade));
    // 灌木、果树按四边形中心鼓起（上部朝上，左右朝外，下半部不朝下）。明暗变化平缓，不随景深淡出。
    bool pillow = abs(code - 5.0) < 0.5;
    if (pillow)
        n = normalize(float3(0.0, 1.0, 0.0)
            + LightPillow * float3(here.z * 2.0 - 1.0, 0.0, clamp(1.0 - 2.0 * here.w, -0.25, 1.0)));
    float wallSun = abs(code - 4.0) < 0.5 ? max(-LightSunDir.x, 0.0)
        : (abs(code - 3.0) < 0.5 ? max(LightSunDir.x, 0.0) : 0.0);
    wallSun *= fade;

    // 阴影只落在地面上；先从画面里除掉（阴影是黑色：画面 = 底色 ×（1 − 不透明度）），再按天光重新上色。
    float shadow = code < 0.5 ? tex2Dlod(LightShadowSampler, float4(uv, 0.0, 0.0)).r * fade : 0.0;
    float visibility = 1.0 - saturate(shadow / LightShadowMax);
    float3 albedo = color / max(1.0 - shadow, 0.25);

    float sky = LightFill * (0.75 + 0.25 * n.z);
    float refFacing = max(dot(n, LightRefDir), 0.0);
    float reference = sky + (1.0 - LightFill) * refFacing;
    float facing = lerp(refFacing, max(dot(n, LightSunDir), 0.0), LightStrength);
    float direct = (1.0 - LightFill) * (facing + wallSun * LightWallGain) * visibility;
    float3 irradiance = LightSkyColor * sky + LightSunColor * direct;
    float3 lit = albedo * (irradiance / LightExposureNow) / max(reference / LightExposureRef, 0.05);
    // 鼓起：向阳一侧最多亮 LightPillowMax 倍，背阴一侧照常变暗（2026-11-21 不限时，亮的一侧再叠光晕接近过曝）。
    if (pillow)
    {
        float gain = dot(irradiance, LightLuma) / LightExposureNow / max(reference / LightExposureRef, 0.05);
        lit *= min(1.0, LightPillowMax / max(gain, 1e-4));
    }
    // 鼓起的像素不参与光晕的直射过曝余量：亮的一侧再被放大会过曝。
    float share = pillow ? 0.0 : dot(LightSunColor * direct, LightLuma) / max(dot(irradiance, LightLuma), 1e-4)
        * saturate(facing + wallSun * LightWallGain);
    return float4(lerp(color, lit, LightAmount), share * LightAmount);
}

// 光照图的 R（原版要减去的量）→ 灯光强度 0–1：比底色少减了多少。底色很小（刚开始暗下来）时没有灯。
float NightLampOf(float lightmapRed)
{
    float lamp = saturate((LightNightBackground - lightmapRed) / max(LightNightBackground, 0.05));
    return lamp * lamp;
}

float NightLampAt(float2 uv)
{
    return NightLampOf(tex2Dlod(LightNightSampler, float4(uv * LightNightScale, 0.0, 0.0)).r);
}

// 这一点的光里灯光占多少（0–1）。
float NightLampShare(float lamp)
{
    float3 m = LightNightBase + LightNightLamp * lamp;
    return dot(LightNightLamp * lamp, LightLuma) / max(dot(m, LightLuma), 1e-4);
}

// 屏幕合成：月光照到的地方颜色变淡、偏月光的颜色（人眼在暗处看不出颜色），灯光照到的地方颜色回来。输入、输出都是线性光。
// 只有暗的像素变淡：亮着的窗、灯头本身够亮，人眼看得出颜色。按光照图里有没有灯判断会让同一种窗光
// 在原版放了光源的窗上是暖色、没放的窗上偏蓝灰（还随玩家身边的光变），所以亮的像素不再看光照图。
float3 NightFinish(float3 color, float2 uv)
{
    float luma = dot(color, LightLuma);
    float3 moonGray = luma * LightNightMoonHue;
    float dim = 1.0 - smoothstep(LightNightPurkinjeFade.x, LightNightPurkinjeFade.y, luma);
    return lerp(color, moonGray, LightNightPurkinje * dim * (1.0 - NightLampShare(NightLampAt(uv))));
}

// 亮部平滑压回显示范围：按最亮的通道整体缩放，保留色相（往白色混会发灰）。
float3 LightShoulder(float3 c)
{
    float m = max(c.r, max(c.g, c.b));
    const float k = 0.85;
    if (m <= k)
        return c;
    float mapped = k + (1.0 - k) * (1.0 - exp(-(m - k) / (1.0 - k)));
    return c * (mapped / m);
}
