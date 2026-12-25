//=============================================================================
// WaterSurface.fx
// River（内陆）/ Ocean 水面风格、水底折射与最终水面合成。
// Shader Model 3.0 / OpenGL
//=============================================================================

#include "WaterSurface.Common.fxh"
#include "WaterSurface.Caustics.fxh"
#include "WaterSurface.Ocean.fxh"
#include "WaterSurface.River.fxh"

technique WaterRiverCombined
{
    pass P0
    {
        VertexShader = compile vs_3_0 WaterSurfaceVS();
        PixelShader = compile ps_3_0 WaterRiverCombinedPS();
    }
}

technique WaterBottomRefractionOcean
{
    pass P0
    {
        VertexShader = compile vs_3_0 WaterSurfaceVS();
        PixelShader = compile ps_3_0 WaterBottomRefractionOceanPS();
    }
}

technique WaterSurfaceCompositeOcean
{
    pass P0
    {
        VertexShader = compile vs_3_0 WaterSurfaceVS();
        PixelShader = compile ps_3_0 WaterSurfaceCompositeOceanPS();
    }
}
