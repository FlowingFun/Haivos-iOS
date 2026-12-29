#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// A separable Gaussian over the home layer only. SwiftUI passes bounds in points.
[[ stitchable ]] half4 sidebarBlur(float2 position, SwiftUI::Layer layer,
                                   float4 bounds, float2 axis, float progress, float rtl) {
    float x = saturate((position.x - bounds.x) / max(bounds.z, 1.0f));
    float leading = mix(x, 1.0f - x, rtl);
    float radius = mix(128.0f, 20.0f, leading) * progress;
    float2 delta = axis * (radius / 8.0f);
    float2 low = bounds.xy + axis * 0.5f;
    float2 high = max(low, bounds.xy + bounds.zw - axis * 0.5f);
    half4 sum = layer.sample(position);
    half total = 1.0h;
    for (int i = 1; i <= 8; ++i) {
        float2 offset = delta * float(i);
        half weight = half(exp(-0.0625f * float(i * i)));
        sum += weight * (layer.sample(clamp(position + offset, low, high))
                       + layer.sample(clamp(position - offset, low, high)));
        total += 2.0h * weight;
    }
    return sum / total;
}
