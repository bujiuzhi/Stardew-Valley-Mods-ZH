//=============================================================================
// SceneLighting.fx
// 场景光照的光晕（高光溢出）与柔光（光照原型 prototypes/light-lab）。
//   Extract   四分之一分辨率：每个世界画面像素按场景光照打光、各自过阈值，再平均成一格，写两张图：
//             COLOR0 光晕来源：亮度 ×（1 + 余量 × 直射占比）超过阈值的部分；人物（种类 6）阈值更低、更强，高光更朦胧；
//             COLOR1 柔光来源：够亮的部分（亮度 0.2–0.9 平滑过渡）。
//   Down      13 点降采样（Jimenez 2014），每级半分辨率。
//   Up        3×3 帐篷升采样，加上本级（本级也先 3×3 帐篷模糊）；Weight 决定大范围的光晕占多少。
//   NightLight 夜里代替原版合成光照图：画光照图，输出乘法打光的倍数（与世界画面 2 × 源 × 目标 混合）。
// 合成在 ScreenComposite.fx 里，与逐像素的打光一起做。
//=============================================================================

#define LIGHT_DEPTH_REGISTER s1
#define LIGHT_SHADOW_REGISTER s2
#define LIGHT_NIGHT_REGISTER s4
#include "SceneLighting.fxh"

sampler2D SourceSampler : register(s0);

texture LevelTexture;
sampler2D LevelSampler : register(s3) = sampler_state
{
    Texture = <LevelTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

float2 SourceTexel;   // 来源图的一个纹素（UV）
float2 LevelTexel;    // 升采样时本级的一个纹素（UV）
float Boost;
float Threshold;
float CharacterThreshold;   // 人物开始溢出的亮度
float CharacterBloom;       // 人物的光晕来源乘以多少
float Weight;

struct PSInput
{
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
};

struct ExtractOutput
{
    float4 Bloom : COLOR0;
    float4 Diffuse : COLOR1;
};

// 光晕来源超过阈值的比例（带柔和的拐点）。
float BloomWeight(float bright, float threshold)
{
    float knee = threshold * 0.5;
    float soft = clamp(bright - threshold + knee, 0.0, 2.0 * knee);
    soft = soft * soft / (4.0 * knee + 1e-4);
    return max(soft, bright - threshold) / max(bright, 1e-4);
}

// 4×4 个世界画面像素分成四块 2×2，每块正好对着深度图的一个纹素（中心偏 ±1 个世界纹素就是半分辨率纹素的中心）。
static const float2 ExtractTaps[4] = { float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0, 1.0) };

// 逐像素过阈值：先过阈值、再平均。先平均再过阈值时，几个像素宽的高光整块落在一格里能溢出，
// 被格子边界一分为二时两半都过不了阈值，镜头每走一个像素格子的相位就变一次，高光一闪一闪。
// 同一个深度纹素里的打光对颜色是线性的（LightPixel 只按颜色乘一个倍数），按白色算一次倍数，再逐像素乘。
ExtractOutput ExtractPS(PSInput input)
{
    float2 uv = input.TexCoord;
    float3 lampHue = LightNightLamp / max(dot(LightNightLamp, LightLuma), 1e-4);
    float3 bloom = 0.0;
    float3 diffuse = 0.0;
    [unroll] for (int t = 0; t < 4; t++)
    {
        float2 tuv = uv + SourceTexel * ExtractTaps[t];
        float4 gain = LightPixel(float3(1.0, 1.0, 1.0), tuv);
        float3 boost = gain.rgb * (1.0 + Boost * gain.a);
        // 夜里：灯光照到的地方，溢出的颜色按灯光占比换成灯光的颜色（灯周围的光晕是灯光在空气里散开，
        // 按被照物的颜色溢出时路灯旁的草会发出一圈绿光）。溢出多少仍按亮度和阈值。
        // 不按光照图加“灯芯”：原版的光源放在灯柱脚下那一格，按它加的光会亮在地上，不在灯头上。
        float lampShare = LightNight > 0.5 ? NightLampShare(NightLampAt(tuv)) : 0.0;
        // 人物的高光只有几个像素：阈值更低、溢出更多（只改人物像素的光晕来源）。
        bool character = abs(LightSample(tuv).y - 6.0) < 0.5;
        float threshold = character ? CharacterThreshold : Threshold;
        float amplify = character ? CharacterBloom : 1.0;
        [unroll] for (int p = 0; p < 4; p++)
        {
            float3 color = pow(max(tex2D(SourceSampler, tuv + SourceTexel * 0.5 * ExtractTaps[p]).rgb, 0.0), 2.2);
            float3 energy = color * boost;
            energy = lerp(energy, dot(energy, LightLuma) * lampHue, lampShare);
            // 按亮度（不是最亮的通道）判断：饱和的黄沙、橙瓦不会整片当成高光；溢出的颜色仍是被照物的颜色。
            bloom += energy * (BloomWeight(dot(energy, LightLuma), threshold) * amplify);
            float3 lit = color * gain.rgb;
            diffuse += lit * smoothstep(0.2, 0.9, dot(lit, LightLuma));
        }
    }

    ExtractOutput output;
    output.Bloom = float4(bloom * 0.0625, 1.0);
    output.Diffuse = float4(diffuse * 0.0625, 1.0);
    return output;
}

float4 DownPS(PSInput input) : COLOR0
{
    float2 uv = input.TexCoord;
    float2 t = SourceTexel;
    float3 a = tex2D(SourceSampler, uv + t * float2(-2.0, -2.0)).rgb;
    float3 b = tex2D(SourceSampler, uv + t * float2(0.0, -2.0)).rgb;
    float3 c = tex2D(SourceSampler, uv + t * float2(2.0, -2.0)).rgb;
    float3 d = tex2D(SourceSampler, uv + t * float2(-2.0, 0.0)).rgb;
    float3 e = tex2D(SourceSampler, uv).rgb;
    float3 f = tex2D(SourceSampler, uv + t * float2(2.0, 0.0)).rgb;
    float3 g = tex2D(SourceSampler, uv + t * float2(-2.0, 2.0)).rgb;
    float3 h = tex2D(SourceSampler, uv + t * float2(0.0, 2.0)).rgb;
    float3 i = tex2D(SourceSampler, uv + t * float2(2.0, 2.0)).rgb;
    float3 j = tex2D(SourceSampler, uv + t * float2(-1.0, -1.0)).rgb;
    float3 k = tex2D(SourceSampler, uv + t * float2(1.0, -1.0)).rgb;
    float3 l = tex2D(SourceSampler, uv + t * float2(-1.0, 1.0)).rgb;
    float3 m = tex2D(SourceSampler, uv + t * float2(1.0, 1.0)).rgb;
    float3 sum = e * 0.125 + (a + c + g + i) * 0.03125 + (b + d + f + h) * 0.0625 + (j + k + l + m) * 0.125;
    return float4(sum, 1.0);
}

// SourceSampler 是小一级的图（已经加过更小的各级），LevelSampler 是本级。
// 本级也先做一次 3×3 帐篷模糊（四个双线性取样各偏半个纹素）再加。最细的一级就是提取出来的四分之一分辨率原图，
// 不模糊时几个像素的高光在画面上是一格一格的亮块：镜头移动时亮块在格子间跳，光晕一闪一闪
// （2026-11-25 小镇横移：这一级占光晕能量的 38%、逐帧抖动的 80%；模糊后整个光晕的抖动从 4.1% 降到 2.8%）。
float4 UpPS(PSInput input) : COLOR0
{
    float2 uv = input.TexCoord;
    float2 t = SourceTexel;
    float3 s = tex2D(SourceSampler, uv).rgb * 4.0;
    s += (tex2D(SourceSampler, uv + float2(-t.x, 0.0)).rgb + tex2D(SourceSampler, uv + float2(t.x, 0.0)).rgb
        + tex2D(SourceSampler, uv + float2(0.0, -t.y)).rgb + tex2D(SourceSampler, uv + float2(0.0, t.y)).rgb) * 2.0;
    s += tex2D(SourceSampler, uv - t).rgb + tex2D(SourceSampler, uv + t).rgb
        + tex2D(SourceSampler, uv + float2(-t.x, t.y)).rgb + tex2D(SourceSampler, uv + float2(t.x, -t.y)).rgb;
    float2 l = LevelTexel * 0.5;
    float3 level = (tex2D(LevelSampler, uv - l).rgb + tex2D(LevelSampler, uv + l).rgb
        + tex2D(LevelSampler, uv + float2(-l.x, l.y)).rgb + tex2D(LevelSampler, uv + float2(l.x, -l.y)).rgb) * 0.25;
    return float4(level + s / 16.0 * Weight, 1.0);
}

// 夜里代替原版合成光照图（SpriteBatch 画光照图，纹理在 0 号槽）。世界画面是 gamma 编码的：线性光乘 m，
// 等于编码后的值乘 m^(1/2.2)。混合是 2 × 源 × 目标，所以输出一半，倍数最多到 2^2.2。
float4 NightLightPS(PSInput input) : COLOR0
{
    float lamp = NightLampOf(tex2D(SourceSampler, input.TexCoord).r);
    float3 m = LightNightBase + LightNightLamp * lamp;
    return float4(pow(max(m, 0.0), 1.0 / 2.2) * 0.5, 1.0);
}

technique Extract { pass P0 { PixelShader = compile ps_3_0 ExtractPS(); } }
technique NightLight { pass P0 { PixelShader = compile ps_3_0 NightLightPS(); } }
technique Down { pass P0 { PixelShader = compile ps_3_0 DownPS(); } }
technique Up { pass P0 { PixelShader = compile ps_3_0 UpPS(); } }
