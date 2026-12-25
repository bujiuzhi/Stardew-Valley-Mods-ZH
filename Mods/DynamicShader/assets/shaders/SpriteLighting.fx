// SpriteBatch texture-batch lighting, OpenGL / SM3. Color is premultiplied;
// normal RGB is data, and normal alpha marks the supported parts of the atlas.
float4x4 MatrixTransform;
float3 SunDirection;
float3 LightColorLinear;
float LightingAmount;
float Ambient;
float Direct;
float NormalStrength;
float BackAmbient;
int PointLightCount;
float4 PointLightPositions[4]; // local world-pixel x/y, height above sprite plane, inverse radius
float4 PointLightColors[4]; // linear RGB, source opacity
float PointDirect;
// x: specular, y: shininess, z: transmission, w: grass flag
float4 Material;
// x: how much of the pixel's own hue the highlight keeps (0 = white light),
// y: how much darker pixels weaken the highlight (0 = same strength everywhere).
float2 SpecularStyle;
// Sunlight bounced off the ground onto faces turned down (chin, lower face), relative to the sun.
float GroundBounce;

sampler2D SpriteSampler : register(s0);
texture NormalTexture;
sampler2D NormalSampler : register(s1) = sampler_state
{
    Texture = <NormalTexture>;
    MinFilter = Point;
    MagFilter = Point;
    MipFilter = None;
    AddressU = Clamp;
    AddressV = Clamp;
};

struct VertexInput
{
    float4 Position : POSITION0;
    float4 Color : COLOR0;
    float2 UV : TEXCOORD0;
};

struct VertexOutput
{
    float4 Position : POSITION0;
    float4 Color : COLOR0;
    float2 UV : TEXCOORD0;
    float2 SpritePosition : TEXCOORD1;
};

VertexOutput VS(VertexInput input)
{
    VertexOutput output;
    output.Position = mul(input.Position, MatrixTransform);
    output.Color = input.Color;
    output.UV = input.UV;
    output.SpritePosition = input.Position.xy;
    return output;
}

// A fixed white highlight added to a dark saturated pixel (brown hair, hats) outweighs
// the pixel itself and turns it grey. Pixel art lightens a highlight within its own hue,
// so keep part of the hue and let dark pixels take less of it.
float3 SpecularColor(float3 linearAlbedo)
{
    float brightest = max(max(linearAlbedo.r, linearAlbedo.g), max(linearAlbedo.b, 0.0001));
    float3 hue = lerp(1.0, linearAlbedo / brightest, SpecularStyle.x);
    float luma = dot(linearAlbedo, float3(0.2126, 0.7152, 0.0722));
    return hue * lerp(1.0, saturate(sqrt(luma) * 2.0), SpecularStyle.y);
}

float4 PS(VertexOutput input) : COLOR0
{
    float4 base = tex2D(SpriteSampler, input.UV);
    // 完全透明的像素丢掉：预乘混合下它们本来就不出颜色；三维透视开着深度缓冲时也不写深度（设计文档 §61）。
    clip(base.a * input.Color.a - 0.001);
    float4 normalSample = tex2D(NormalSampler, input.UV);

    // Recover the actual rotated/flipped sprite axes from its submitted quad.
    // Both derivatives use the same raster coordinates, including on OpenGL.
    float2 dpdx = ddx(input.SpritePosition);
    float2 dpdy = ddy(input.SpritePosition);
    float2 duvdx = ddx(input.UV);
    float2 duvdy = ddy(input.UV);
    float determinant = duvdx.x * duvdy.y - duvdx.y * duvdy.x;
    float2 axisU = normalize((dpdx * duvdy.y - dpdy * duvdx.y) * sign(determinant));
    float2 axisV = normalize((dpdy * duvdx.x - dpdx * duvdy.x) * sign(determinant));
    float3 raw = normalSample.rgb * 2.0 - 1.0;
    // Generated normals use +Y up; atlas V and game positions use +Y down.
    float3 n = normalize(float3((raw.x * axisU - raw.y * axisV) * NormalStrength,
        max(raw.z, 0.02)));
    float front = max(dot(n, SunDirection), 0.0);
    float back = pow(max(dot(-n, SunDirection), 0.0), 1.5) * Material.z;
    float ambientScale = lerp(BackAmbient, 1.0, smoothstep(0.0, 0.35, front));
    // n.y is +1 for a surface facing the ground (game coordinates are +Y down).
    float bounce = GroundBounce * saturate(0.25 + 0.75 * n.y);
    float3 illumination = Ambient * ambientScale + LightColorLinear * (front + back + bounce) * Direct;
    // SpriteBatch vertex color includes both dye and premultiplied opacity.
    // Dye belongs to the albedo; applying it after lighting also darkens highlights.
    float opacity = base.a * input.Color.a;
    float3 dye = input.Color.rgb / max(input.Color.a, 0.0001);
    float3 albedo = base.rgb / max(base.a, 0.0001) * dye;
    float3 linearAlbedo = pow(saturate(albedo), 2.2);

    float3 halfVector = normalize(SunDirection + float3(0.0, 0.0, 1.0));
    float lobe = pow(max(dot(n, halfVector), 0.0), Material.y);
    float core = smoothstep(0.12, 1.0, lobe);
    // The grass sheet includes translucent black baked shadows: never gloss them.
    float specularCoverage = lerp(1.0, step(0.99, base.a), Material.w);
    float3 specularColor = SpecularColor(linearAlbedo);
    float3 sunSpecular = LightColorLinear * specularColor * core * front * Material.x * specularCoverage * Direct;
    // Keep the accepted daylight response, including its fade in/out in display space.
    float3 daylight = lerp(albedo,
        pow(max(linearAlbedo * illumination + sunSpecular, 0.0), 1.0 / 2.2), LightingAmount);
    if (PointLightCount == 0)
        return float4(lerp(base.rgb * input.Color.rgb, daylight * opacity, normalSample.a), opacity);

    float3 localDiffuse = 0.0;
    float3 localSpecular = 0.0;
    float localCoverage = 0.0;
    [unroll]
    for (int i = 0; i < 4; i++)
    {
        if (i < PointLightCount)
        {
            float2 delta = PointLightPositions[i].xy - input.SpritePosition;
            float radial = saturate(1.0 - length(delta) * PointLightPositions[i].w);
            float attenuation = radial * radial * (3.0 - 2.0 * radial) * PointLightColors[i].a;
            float3 lightDirection = normalize(float3(delta, PointLightPositions[i].z));
            float facing = max(dot(n, lightDirection), 0.0);
            float transmission = pow(max(dot(-n, lightDirection), 0.0), 1.5) * Material.z;
            float3 energy = PointLightColors[i].rgb * attenuation * PointDirect;
            localDiffuse += energy * (facing + transmission);
            float3 pointHalf = normalize(lightDirection + float3(0.0, 0.0, 1.0));
            float pointCore = smoothstep(0.12, 1.0, pow(max(dot(n, pointHalf), 0.0), Material.y));
            localSpecular += energy * specularColor * pointCore * facing * Material.x * specularCoverage;
            localCoverage = max(localCoverage, attenuation);
        }
    }

    // Vanilla still supplies the broad night/indoor lightmap. Replace its unshaped
    // sprite response locally with normal-based shading; don't add a second white fill.
    float3 lit = lerp(pow(max(daylight, 0.0), 2.2), linearAlbedo * Ambient * BackAmbient,
        localCoverage * (1.0 - LightingAmount)) + linearAlbedo * localDiffuse + localSpecular;
    lit = pow(max(lit, 0.0), 1.0 / 2.2) * opacity;

    return float4(lerp(base.rgb * input.Color.rgb, lit, normalSample.a), opacity);
}

technique SpriteLighting
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS();
        PixelShader = compile ps_3_0 PS();
    }
}
