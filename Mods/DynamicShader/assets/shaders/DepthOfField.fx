//=============================================================================
// DepthOfField.fx
// 透视下的景深（设计文档 §46）。
//   DepthWrite   改写后的四边形重画进半分辨率深度图：顶点 Z 里是 −0.5 × 相对距离，输出 1 / 距离（带面的种类），Max 混合取最近。
//   Prepare      半分辨率：世界画面转线性光；深度图与平地取较近者，换成带符号的弥散圆（美术像素，近为正、远为负）。
//   LevelH/V     可分离的 9 点高斯。H 从 Prepare 读，按本级的权重（远处或近处的弥散圆 / 本级 σ）预乘；V 读已预乘的。
//   Down         Prepare → 四分之一分辨率并预乘（远处第二级）。
//   UpTent       四分之一 → 半分辨率，3×3 帐篷滤波（4 次双线性）。
//   Composite    全分辨率：输出预乘颜色与覆盖率，按 One / InvSrcAlpha 盖到世界画面上。
//   Emission     夜里自己发光的 Tile（NightEmission）：深度图画好之后按原色叠回世界画面，被更近的东西挡住的像素不画。
//=============================================================================

float4x4 MatrixTransform;

sampler2D SourceSampler : register(s0);

texture DepthTexture;
sampler2D DepthSampler = sampler_state
{
    Texture = <DepthTexture>;
    MinFilter = Point; MagFilter = Point; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

texture PrepareTexture;
sampler2D PrepareSampler = sampler_state
{
    Texture = <PrepareTexture>;
    MinFilter = Point; MagFilter = Point; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

texture FarNearTexture;
sampler2D FarNearSampler = sampler_state
{
    Texture = <FarNearTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

texture FarTexture;
sampler2D FarSampler = sampler_state
{
    Texture = <FarTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

texture SecondTexture;
sampler2D SecondSampler = sampler_state
{
    Texture = <SecondTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

texture NearTexture;
sampler2D NearSampler = sampler_state
{
    Texture = <NearTexture>;
    MinFilter = Linear; MagFilter = Linear; MipFilter = None;
    AddressU = Clamp; AddressV = Clamp;
};

// ---- 投影与弥散圆参数 ----
float ScreenHeight;     // 世界画面高度（像素）
float CenterY;          // 屏幕中心行
float Strength;         // 透视强度
float Magnify;          // 屏幕中心行的缩放
float TilePixels;       // 曲线的一行有多少像素（按格时是一格，按视野时是屏高 / 行数，§46.17）
float FocusDistance;    // 焦点（玩家落地行）的相对距离
float Band;             // 完全清晰的行数（前后各）
float SlopeFar;         // 远处变糊的快慢（行）
float SlopeNear;
float CapFar;           // 上限（美术像素）
float CapNear;
float CocThreshold;     // 小于它的弥散圆当作清晰（美术像素），曲线减去它再按比例放大回上限

// ---- 每一遍的参数 ----
float2 TexelStep;       // 采样方向上一个纹素（含间距）
float LevelSigma;       // 本级 σ（美术像素），H 遍预乘用
float LevelSide;        // H 遍取哪一侧：−1 远处，+1 近处
float FarMax;           // 本帧屏幕上远处实际最大弥散圆
float NearMax;
float FarSigma;         // 合并的一对横纵遍：远处第一级的 σ（美术像素）
float NearSigma;        // 合并的一对横纵遍：近处一级的 σ
float2 HalfTexel;       // 半分辨率纹素（合成时取 2×2 最清晰）
float2 QuarterTexel;    // 四分之一分辨率纹素（帐篷放大）

// 9 点高斯去掉最外两点（权重 0.016216，各约 1.6%），按剩下的重新归一。
static const float Weights[4] = { 0.227027, 0.1945946, 0.1216216, 0.054054 };
static const float TapNormalize = 1.0 / (1.0 - 2.0 * 0.016216);

// ---- 中间图的编码（§46.14）：8 位图，颜色存平方根，弥散圆存 coc/4 + 0.5 ----
float3 EncodeColor(float3 c) { return sqrt(max(c, 0.0)); }
float3 DecodeColor(float3 c) { return c * c; }
float EncodeCoc(float coc) { return saturate(coc * 0.25 + 0.5); }
float DecodeCoc(float a) { return (a - 0.5) * 4.0; }
float4 Decode(float4 p) { return float4(DecodeColor(p.rgb), p.a); }
float4 Encode(float4 p) { return float4(EncodeColor(p.rgb), p.a); }

struct PSInput
{
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
};

// ---- 深度图 ----

struct DepthVSInput
{
    float4 Position : POSITION0;
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
};

struct DepthVSOutput
{
    float4 Position : POSITION0;
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
    float Distance : TEXCOORD1;
};

struct DepthPSInput
{
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
    float Distance : TEXCOORD1;
};

DepthVSOutput DepthVS(DepthVSInput input)
{
    DepthVSOutput output;
    // Z 取 0，与原版 layerDepth 为 0 的精灵相同（游戏里试过：裁剪空间 Z 取 0.5·w 时什么都画不出来）。
    output.Position = mul(float4(input.Position.xy, 0.0, 1.0), MatrixTransform);
    output.Color = input.Color;
    output.TexCoord = input.TexCoord;
    output.Distance = -2.0 * input.Position.z;
    return output;
}

// 深度图是 32 位浮点：floor(1024 / 距离) × 2048 + 鼓起位置 × 8 + 面的种类（场景光照用，见 SceneLighting.fxh）。
// Max 混合时仍是最近的那个面胜出（其余只占低 11 位）。距离不小于 0.25（屏幕下沿约 0.4），整数部分不超过 2^24，浮点精确。
// 鼓起位置：顶点颜色的 G、B 是像素在四边形里的左右、上下（灌木、果树，种类 5），各量化成 4 位。
float4 DepthPS(DepthPSInput input) : COLOR0
{
    clip(tex2D(SourceSampler, input.TexCoord).a - 0.5);
    float block = floor(1024.0 / max(input.Distance, 0.25));
    float kind = floor(input.Color.r * 255.0 + 0.5);
    float local = abs(kind - 5.0) < 0.5
        ? floor(saturate(input.Color.g) * 15.0 + 0.5) * 16.0 + floor(saturate(input.Color.b) * 15.0 + 0.5)
        : 0.0;
    return float4(block * 2048.0 + local * 8.0 + kind, 0.0, 0.0, 1.0);
}

// 深度图的整块（floor(1024 / 距离)）：分三步除以 8、16、16 取整，不直接除以 2048
// （转成 GLSL 时常数只留 6 位小数：1/2048 写成 0.000488，整块会少 1，见 docs/development/architecture.md 第 3 节）。
float DepthBlock(float v)
{
    float eighths = floor(v * 0.125);
    float sixteenths = floor(eighths * 0.0625);
    return floor(sixteenths * 0.0625);
}

// ---- 弥散圆 ----

float GroundDistance(float y)
{
    float v = y - CenterY;
    float den = max(Magnify + Strength * v / CenterY, 0.2);
    float g = CenterY + v / den;
    return max(1.0 + Strength * (CenterY - g) / CenterY, 0.2);
}

float SignedCoc(float dist)
{
    float rows = (FocusDistance - dist) * CenterY / (Strength * TilePixels);
    float x = max(abs(rows) - Band, 0.0);
    float cap = rows > 0.0 ? CapNear : CapFar;
    float coc = cap * (1.0 - exp(-x / (rows > 0.0 ? SlopeNear : SlopeFar)));
    float threshold = min(CocThreshold, cap * 0.5);
    coc = max(coc - threshold, 0.0) * cap / max(cap - threshold, 1e-3);
    return rows > 0.0 ? coc : -coc;
}

float4 PreparePS(PSInput input) : COLOR0
{
    float3 color = pow(max(tex2D(SourceSampler, input.TexCoord).rgb, 0.0), 2.2);
    // 距离直接取 1024 / 整块：1024 是精确常数，不经过 1/1024（GLSL 里会写成 0.000977）。
    float block = DepthBlock(tex2D(DepthSampler, input.TexCoord).r);
    float dist = GroundDistance(input.TexCoord.y * ScreenHeight);
    if (block > 0.0)
        dist = min(dist, 1024.0 / block);
    return float4(EncodeColor(color), EncodeCoc(SignedCoc(dist)));
}

// 本级的预乘权重：只取一侧，弥散圆 / σ，截到 0–1。
float LevelWeight(float coc)
{
    return saturate(coc * LevelSide / LevelSigma);
}

float4 Premultiplied(float2 uv)
{
    float4 p = tex2D(SourceSampler, uv);
    float a = LevelWeight(DecodeCoc(p.a));
    return float4(DecodeColor(p.rgb) * a, a);
}

float4 LevelHPS(PSInput input) : COLOR0
{
    float4 sum = Premultiplied(input.TexCoord) * Weights[0];
    [unroll] for (int i = 1; i < 4; i++)
    {
        float2 offset = TexelStep * i;
        sum += (Premultiplied(input.TexCoord + offset) + Premultiplied(input.TexCoord - offset)) * Weights[i];
    }
    return Encode(sum * TapNormalize);
}

float4 LevelVPS(PSInput input) : COLOR0
{
    float4 sum = Decode(tex2D(SourceSampler, input.TexCoord)) * Weights[0];
    [unroll] for (int i = 1; i < 4; i++)
    {
        float2 offset = TexelStep * i;
        sum += (Decode(tex2D(SourceSampler, input.TexCoord + offset)) + Decode(tex2D(SourceSampler, input.TexCoord - offset))) * Weights[i];
    }
    return Encode(sum * TapNormalize);
}

// ---- 远处第一级与近处一级合在一对横纵遍里：同一组采样点，写两个输出目标（§46.14） ----

struct TwoLevels
{
    float4 Far : COLOR0;
    float4 Near : COLOR1;
};

void AddTap(float2 uv, float weight, inout float4 far, inout float4 near)
{
    float4 p = tex2D(SourceSampler, uv);
    float coc = DecodeCoc(p.a);
    float3 color = DecodeColor(p.rgb);
    float af = saturate(-coc / FarSigma);
    float an = saturate(coc / NearSigma);
    far += float4(color * af, af) * weight;
    near += float4(color * an, an) * weight;
}

TwoLevels LevelH2PS(PSInput input)
{
    float4 far = 0.0, near = 0.0;
    AddTap(input.TexCoord, Weights[0], far, near);
    [unroll] for (int i = 1; i < 4; i++)
    {
        AddTap(input.TexCoord + TexelStep * i, Weights[i], far, near);
        AddTap(input.TexCoord - TexelStep * i, Weights[i], far, near);
    }
    TwoLevels output;
    output.Far = Encode(far * TapNormalize);
    output.Near = Encode(near * TapNormalize);
    return output;
}

TwoLevels LevelV2PS(PSInput input)
{
    float4 far = Decode(tex2D(SourceSampler, input.TexCoord)) * Weights[0];
    float4 near = Decode(tex2D(SecondSampler, input.TexCoord)) * Weights[0];
    [unroll] for (int i = 1; i < 4; i++)
    {
        float2 offset = TexelStep * i;
        far += (Decode(tex2D(SourceSampler, input.TexCoord + offset)) + Decode(tex2D(SourceSampler, input.TexCoord - offset))) * Weights[i];
        near += (Decode(tex2D(SecondSampler, input.TexCoord + offset)) + Decode(tex2D(SecondSampler, input.TexCoord - offset))) * Weights[i];
    }
    TwoLevels output;
    output.Far = Encode(far * TapNormalize);
    output.Near = Encode(near * TapNormalize);
    return output;
}

// Prepare（点采样）→ 四分之一：取 2×2 个半分辨率纹素，各自预乘后平均。
float4 DownPS(PSInput input) : COLOR0
{
    float2 o = HalfTexel * 0.5;
    return Encode(0.25 * (Premultiplied(input.TexCoord + float2(-o.x, -o.y)) + Premultiplied(input.TexCoord + float2(o.x, -o.y))
        + Premultiplied(input.TexCoord + float2(-o.x, o.y)) + Premultiplied(input.TexCoord + float2(o.x, o.y))));
}

// 四分之一 → 半分辨率：在源纹素的 ±0.5 处取 4 次双线性，合起来是 3×3 帐篷。
float4 UpTentPS(PSInput input) : COLOR0
{
    float2 o = QuarterTexel * 0.5;
    return Encode(0.25 * (Decode(tex2D(SourceSampler, input.TexCoord + float2(-o.x, -o.y))) + Decode(tex2D(SourceSampler, input.TexCoord + float2(o.x, -o.y)))
        + Decode(tex2D(SourceSampler, input.TexCoord + float2(-o.x, o.y))) + Decode(tex2D(SourceSampler, input.TexCoord + float2(o.x, o.y)))));
}

// ---- 合成 ----

float3 Unpremultiply(float4 p)
{
    return p.rgb / max(p.a, 1e-4);
}

float3 ToSrgb(float3 c)
{
    return pow(max(c, 0.0), 1.0 / 2.2);
}

float4 CompositePS(PSInput input) : COLOR0
{
    float2 uv = input.TexCoord;
    float coc = DecodeCoc(tex2D(PrepareSampler, uv).a);
    if (coc < 0.0)
    {
        // 比焦点远的像素取 2×2 里最清晰的，清晰物体的轮廓不被糊掉的背景吃掉（§46.2 第 4 条）。
        float2 o = HalfTexel * 0.5;
        coc = max(coc, DecodeCoc(tex2D(PrepareSampler, uv + float2(-o.x, -o.y)).a));
        coc = max(coc, DecodeCoc(tex2D(PrepareSampler, uv + float2(o.x, -o.y)).a));
        coc = max(coc, DecodeCoc(tex2D(PrepareSampler, uv + float2(-o.x, o.y)).a));
        coc = max(coc, DecodeCoc(tex2D(PrepareSampler, uv + float2(o.x, o.y)).a));
        coc = min(coc, 0.0);
    }

    // 底层（线性、预乘）：远处“原图 → 第一级 → 第二级”，近处“原图 → 近处一级”。
    float3 color = 0.0;
    float coverage = 0.0;
    if (coc < 0.0 && FarMax > 0.0)
    {
        float t = saturate(-coc / FarMax) * 2.0;
        float t1 = saturate(t);
        float t2 = saturate(t - 1.0);
        float3 l1 = Unpremultiply(Decode(tex2D(FarNearSampler, uv)));
        float3 l2 = Unpremultiply(Decode(tex2D(FarSampler, uv)));
        color = l1 * t1 * (1.0 - t2) + l2 * t2;
        coverage = 1.0 - (1.0 - t1) * (1.0 - t2);
    }

    float4 nearLevel = Decode(tex2D(NearSampler, uv));
    float3 nearColor = Unpremultiply(nearLevel);
    if (coc > 0.0 && NearMax > 0.0)
    {
        float tn = saturate(coc / NearMax);
        color = nearColor * tn;
        coverage = tn;
    }

    // 近处层盖在上面：覆盖率加强到轮廓处不透明，往外约一个模糊半径内变淡（§46.7）。
    float alpha = saturate(nearLevel.a * 2.0);
    color = nearColor * alpha + color * (1.0 - alpha);
    coverage = 1.0 - (1.0 - coverage) * (1.0 - alpha);
    // 不改变的像素直接丢掉，连混合的读写都省了。
    clip(coverage - 1.0 / 255.0);

    // 世界画面是 sRGB 编码的 8 位图：模糊结果转回 sRGB 后按覆盖率与原图混合（混合本身在 sRGB 里做）。
    return float4(ToSrgb(color / coverage) * coverage, coverage);
}

// ---- 夜里自己发光的 Tile（NightEmission，场景光照文档第 3 节） ----

float2 EmissionScreen;    // 世界画面尺寸（像素）：顶点位置 → 深度图 UV
float EmissionStrength;   // 天黑的程度：入夜时渐亮

struct EmissionVSOutput
{
    float4 Position : POSITION0;
    float2 TexCoord : TEXCOORD0;
    float Distance : TEXCOORD1;
    float2 ScreenUv : TEXCOORD2;
};

struct EmissionPSInput
{
    float2 TexCoord : TEXCOORD0;
    float Distance : TEXCOORD1;
    float2 ScreenUv : TEXCOORD2;
};

EmissionVSOutput EmissionVS(DepthVSInput input)
{
    EmissionVSOutput output;
    output.Position = mul(float4(input.Position.xy, 0.0, 1.0), MatrixTransform);
    output.TexCoord = input.TexCoord;
    output.Distance = -2.0 * input.Position.z;
    output.ScreenUv = input.Position.xy / EmissionScreen;
    return output;
}

float4 EmissionPS(EmissionPSInput input) : COLOR0
{
    float4 glow = tex2D(SourceSampler, input.TexCoord);
    // 这一格自己的整块，与深度图里这一点最近的东西比：近出两块以上（量化误差之外）就是被人物等挡住了。
    // 顶点没带距离时（Distance 为 0）当作最近，不判断遮挡。
    float block = floor(1024.0 / max(input.Distance, 0.25));
    float nearest = DepthBlock(tex2D(DepthSampler, input.ScreenUv).r);
    clip(block + 2.5 - nearest);
    return glow * EmissionStrength;
}

technique Emission
{
    pass P0
    {
        VertexShader = compile vs_3_0 EmissionVS();
        PixelShader = compile ps_3_0 EmissionPS();
    }
}

technique DepthWrite
{
    pass P0
    {
        VertexShader = compile vs_3_0 DepthVS();
        PixelShader = compile ps_3_0 DepthPS();
    }
}

// ---- 光照原型的整帧导出（ds_dof lightdump，只在那一帧用）----

struct AttributeVSOutput
{
    float4 Position : POSITION0;
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
    float Distance : TEXCOORD1;
};

struct AttributePSInput
{
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
    float Distance : TEXCOORD1;
};

AttributeVSOutput AttributeVS(DepthVSInput input)
{
    AttributeVSOutput output;
    output.Position = mul(float4(input.Position.xy, 0.0, 1.0), MatrixTransform);
    output.Color = input.Color;
    output.TexCoord = input.TexCoord;
    output.Distance = -2.0 * input.Position.z;
    return output;
}

// 顶点颜色里带着要写的数据（朝向、四边形里的位置与种类）。
float4 AttributeColorPS(AttributePSInput input) : COLOR0
{
    clip(tex2D(SourceSampler, input.TexCoord).a - 0.5);
    return float4(input.Color.rgb, 1.0);
}

// 距离的一半拆成两个 8 位：R 是高位，G 是低位。
float4 AttributeDistancePS(AttributePSInput input) : COLOR0
{
    clip(tex2D(SourceSampler, input.TexCoord).a - 0.5);
    float v = saturate(input.Distance * 0.5) * 255.0;
    float high = floor(v);
    return float4(high / 255.0, v - high, 1.0, 1.0);
}

// 阴影目标：单通道时四个通道都是不透明度，RGBA 时 A 是不透明度。
float4 AttributeOpacityPS(AttributePSInput input) : COLOR0
{
    float a = tex2D(SourceSampler, input.TexCoord).a;
    return float4(a, a, a, 1.0);
}

technique AttributeColor
{
    pass P0
    {
        VertexShader = compile vs_3_0 AttributeVS();
        PixelShader = compile ps_3_0 AttributeColorPS();
    }
}

technique AttributeDistance
{
    pass P0
    {
        VertexShader = compile vs_3_0 AttributeVS();
        PixelShader = compile ps_3_0 AttributeDistancePS();
    }
}

technique AttributeOpacity
{
    pass P0
    {
        VertexShader = compile vs_3_0 AttributeVS();
        PixelShader = compile ps_3_0 AttributeOpacityPS();
    }
}

technique Prepare { pass P0 { PixelShader = compile ps_3_0 PreparePS(); } }
technique LevelH { pass P0 { PixelShader = compile ps_3_0 LevelHPS(); } }
technique LevelV { pass P0 { PixelShader = compile ps_3_0 LevelVPS(); } }
technique LevelH2 { pass P0 { PixelShader = compile ps_3_0 LevelH2PS(); } }
technique LevelV2 { pass P0 { PixelShader = compile ps_3_0 LevelV2PS(); } }
technique Down { pass P0 { PixelShader = compile ps_3_0 DownPS(); } }
technique UpTent { pass P0 { PixelShader = compile ps_3_0 UpTentPS(); } }
technique Composite { pass P0 { PixelShader = compile ps_3_0 CompositePS(); } }
