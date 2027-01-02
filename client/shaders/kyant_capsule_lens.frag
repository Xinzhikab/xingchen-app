#version 460 core
precision highp float;

// Direct GLSL 460 port of Kyant0/AndroidLiquidGlass:
// - RoundedRectRefractionWithDispersionShaderString (7-band spectral dispersion + circleMap)
// - DefaultHighlightShaderString (45-deg directional rim highlight, BlendMode.Plus)
// - Subtle capsule inner shadow & resting/pressed surface tint

#include <flutter/runtime_effect.glsl>

// Float uniform layout (matching Impeller BackdropFilterLayer screen-space FlutterFragCoord):
// [0, 1] uScreenSize       (full screen physical pixels)
// [2, 3] uOrigin           (capsule top-left in screen physical pixels)
// [4, 5] uCapsuleSize      (capsule width, height in physical pixels)
// [6]    uRefractionHeight (13dp * dpr * pressProgress)
// [7]    uRefractionAmount (20dp * dpr * pressProgress)
// [8]    uPressProgress    (0.0 = resting pill, 1.0 = active swollen liquid lens)
// [9]    uIsDark           (1.0 = dark theme, 0.0 = light theme)
// [10]   uDpr              (devicePixelRatio)
uniform vec2 uScreenSize;
uniform vec2 uOrigin;
uniform vec2 uCapsuleSize;
uniform float uRefractionHeight;
uniform float uRefractionAmount;
uniform float uPressProgress;
uniform float uIsDark;
uniform float uDpr;

uniform sampler2D uBackdrop;

layout(location = 0) out vec4 fragColor;

float sdRoundedRect(vec2 coord, vec2 halfSize, float radius) {
    vec2 cornerCoord = abs(coord) - (halfSize - vec2(radius));
    float outside = length(max(cornerCoord, 0.0)) - radius;
    float inside = min(max(cornerCoord.x, cornerCoord.y), 0.0);
    return outside + inside;
}

vec2 gradSdRoundedRect(vec2 coord, vec2 halfSize, float radius) {
    vec2 cornerCoord = abs(coord) - (halfSize - vec2(radius));
    if (cornerCoord.x >= 0.0 || cornerCoord.y >= 0.0) {
        vec2 c = max(cornerCoord, vec2(0.0));
        float len = length(c);
        vec2 dir = len > 1e-5 ? (c / len) : vec2(1.0, 0.0);
        return sign(coord) * dir;
    } else {
        float gradX = step(cornerCoord.y, cornerCoord.x);
        return sign(coord) * vec2(gradX, 1.0 - gradX);
    }
}

float circleMap(float x) {
    float cx = clamp(x, 0.0, 1.0);
    return 1.0 - sqrt(max(0.0, 1.0 - cx * cx));
}

vec4 sampleBackdrop(vec2 pxCoord) {
    vec2 safeSize = max(uScreenSize, vec2(1.0));
    vec2 uv = pxCoord / safeSize;
    #ifdef IMPELLER_TARGET_OPENGLES
        uv.y = 1.0 - uv.y;
    #endif
    vec2 halfTexel = 0.5 / safeSize;
    return texture(uBackdrop, clamp(uv, halfTexel, 1.0 - halfTexel));
}

vec4 evaluateGlass() {
    vec2 fragCoord = FlutterFragCoord().xy;
    vec2 localCoord = fragCoord - uOrigin;
    vec2 halfSize = uCapsuleSize * 0.5;
    vec2 centeredCoord = localCoord - halfSize;
    float radius = min(halfSize.x, halfSize.y);

    float sd = sdRoundedRect(centeredCoord, halfSize, radius);
    vec4 baseBg = sampleBackdrop(fragCoord);

    // Outside capsule: pass through unmodified live backdrop
    if (sd > 0.85) {
        return baseBg;
    }

    float edgeMask = 1.0 - smoothstep(-0.75, 0.75, sd);

    // 1. Kyant0 Capsule Lens Refraction + 7-Band Spectral Chromatic Dispersion
    float sdClamped = min(sd, 0.0);
    vec4 color;
    if (-sdClamped >= uRefractionHeight || uRefractionHeight <= 0.01 || uRefractionAmount <= 0.01) {
        color = baseBg;
    } else {
        float d = circleMap(1.0 - (-sdClamped / uRefractionHeight)) * (-uRefractionAmount);
        float gradRadius = min(radius * 1.5, min(halfSize.x, halfSize.y));
        vec2 grad = gradSdRoundedRect(centeredCoord, halfSize, gradRadius);
        float gLen = length(grad);
        if (gLen > 1e-5) {
            grad /= gLen;
        }

        vec2 refractedCoord = fragCoord + d * grad;
        float denom = max(1.0, halfSize.x * halfSize.y);
        float dispersionIntensity = 1.25 * ((centeredCoord.x * centeredCoord.y) / denom);
        vec2 dispersedCoord = d * grad * dispersionIntensity;

        vec4 acc = vec4(0.0);

        vec4 red = sampleBackdrop(refractedCoord + dispersedCoord);
        acc.r += red.r / 3.5;
        acc.a += red.a / 7.0;

        vec4 orange = sampleBackdrop(refractedCoord + dispersedCoord * (2.0 / 3.0));
        acc.r += orange.r / 3.5;
        acc.g += orange.g / 7.0;
        acc.a += orange.a / 7.0;

        vec4 yellow = sampleBackdrop(refractedCoord + dispersedCoord * (1.0 / 3.0));
        acc.r += yellow.r / 3.5;
        acc.g += yellow.g / 3.5;
        acc.a += yellow.a / 7.0;

        vec4 green = sampleBackdrop(refractedCoord);
        acc.g += green.g / 3.5;
        acc.a += green.a / 7.0;

        vec4 cyan = sampleBackdrop(refractedCoord - dispersedCoord * (1.0 / 3.0));
        acc.g += cyan.g / 3.5;
        acc.b += cyan.b / 3.0;
        acc.a += cyan.a / 7.0;

        vec4 blue = sampleBackdrop(refractedCoord - dispersedCoord * (2.0 / 3.0));
        acc.b += blue.b / 3.0;
        acc.a += blue.a / 7.0;

        vec4 purple = sampleBackdrop(refractedCoord - dispersedCoord);
        acc.r += purple.r / 7.0;
        acc.b += purple.b / 3.0;
        acc.a += purple.a / 7.0;

        color = acc;
    }

    // 2. Kyant0 LiquidBottomTabs.kt exact surface tint (Lines 276-281):
    // Resting: White(0.10) in dark / Black(0.10) in light, fading by (1 - progress)
    // Pressed: Black(0.03 * progress) — zero milky white topSheen wash!
    float restAlpha = 0.10 * clamp(1.0 - uPressProgress, 0.0, 1.0);
    vec3 restRgb = uIsDark > 0.5 ? vec3(1.0) : vec3(0.0);
    color.rgb = mix(color.rgb, restRgb, restAlpha);

    float pressDarkAlpha = 0.03 * clamp(uPressProgress, 0.0, 1.0);
    color.rgb = mix(color.rgb, vec3(0.0), pressDarkAlpha);

    // 3. Kyant0 InnerShadow (8dp radius subtle inner depth when pressed)
    float innerShadowSpan = max(1.0, 8.0 * uDpr * clamp(uPressProgress, 0.0, 1.0));
    if (uPressProgress > 0.01) {
        float edgeDepth = clamp(1.0 - (-sdClamped / innerShadowSpan), 0.0, 1.0);
        float topBias = clamp(0.55 - 0.45 * (centeredCoord.y / max(1.0, halfSize.y)), 0.15, 1.0);
        float shadowAlpha = 0.09 * uPressProgress * edgeDepth * edgeDepth * topBias;
        color.rgb = mix(color.rgb, vec3(0.0), shadowAlpha);
    }

    // 4. Kyant0 DefaultHighlightShaderString + subtle optical fresnel glass wall
    // Pure 45-deg directional rim stroke + soft inner meniscus edge so droplets stay crystal-clear on OLED black
    float strokePx = max(1.35, 1.15 * uDpr);
    float rimMask = 1.0 - smoothstep(0.0, strokePx, -sdClamped);
    if (rimMask > 0.001 && uPressProgress > 0.001) {
        float gradRadius = min(radius * 1.5, min(halfSize.x, halfSize.y));
        vec2 hGrad = gradSdRoundedRect(centeredCoord, halfSize, gradRadius);
        vec2 lightNormal = vec2(0.70710678, 0.70710678);
        float dLight = abs(dot(hGrad, lightNormal));
        float rimBase = 0.14 + 0.56 * dLight;
        float highlightStrength = rimBase * clamp(uPressProgress, 0.0, 1.0) * rimMask;
        color.rgb = clamp(color.rgb + vec3(highlightStrength), 0.0, 1.0);
    }
    // Soft glossy glass meniscus reflection on upper-left quadrant when swollen
    if (uPressProgress > 0.01) {
        float innerBevel = 1.0 - smoothstep(0.0, max(2.0, 3.2 * uDpr), -sdClamped);
        float upperGloss = clamp(-centeredCoord.y / max(1.0, halfSize.y), 0.0, 1.0);
        color.rgb = clamp(color.rgb + vec3(0.08 * uPressProgress * innerBevel * upperGloss), 0.0, 1.0);
    }

    vec3 outRgb = mix(baseBg.rgb, color.rgb, edgeMask);
    return vec4(outRgb, 1.0);
}

void main() {
    fragColor = evaluateGlass();
}
