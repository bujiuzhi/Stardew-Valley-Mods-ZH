//=============================================================================
// WaterSurface.Common.fxh
// 河流与海洋共用的输入、顶点着色器和水域采样。
//=============================================================================

float4x4 MatrixTransform;

float2 SurfaceWorldOrigin;
float2 SurfaceWorldSize;
float2 WaterMaskWorldOrigin;
float2 WaterMaskWorldSize;
float ReflectionDistortionStrength;
float BottomRefractionStrength;

float2 WaterBottomUvOrigin;
float2 WaterBottomUvSize;
float2 WaterBottomTexelSize;
float WaterBottomWorldTileSize;

sampler2D ReflectionSampler : register(s0) = sampler_state
{
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture WaterMaskTexture;
sampler2D WaterMaskSampler : register(s1) = sampler_state
{
    Texture = <WaterMaskTexture>;
    MinFilter = Point;
    MagFilter = Point;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture WaterBottomTexture;
sampler2D WaterBottomSampler : register(s2) = sampler_state
{
    Texture = <WaterBottomTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

texture WaterShoreDistanceTexture;
sampler2D WaterShoreDistanceSampler : register(s11) = sampler_state
{
    Texture = <WaterShoreDistanceTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

struct VSInput
{
    float4 Position : POSITION0;
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
};

struct VSOutput
{
    float4 Position : SV_POSITION;
    float4 Color : COLOR0;
    float2 TexCoord : TEXCOORD0;
};

VSOutput WaterSurfaceVS(VSInput input)
{
    VSOutput output;
    output.Position = mul(input.Position, MatrixTransform);
    output.Color = input.Color;
    output.TexCoord = input.TexCoord;
    return output;
}

float4 SampleWaterMask(float2 worldPosition)
{
    float2 maskUv =
        (worldPosition - WaterMaskWorldOrigin)
        / max(WaterMaskWorldSize, 1.0);
    float maskInside = step(0.0, maskUv.x)
        * step(maskUv.x, 1.0)
        * step(0.0, maskUv.y)
        * step(maskUv.y, 1.0);
    return tex2D(WaterMaskSampler, saturate(maskUv)) * maskInside;
}

float4 SampleWaterShoreData(float2 worldPosition)
{
    float2 maskUv =
        (worldPosition - WaterMaskWorldOrigin)
        / max(WaterMaskWorldSize, 1.0);
    return tex2D(WaterShoreDistanceSampler, saturate(maskUv));
}
