#version 460 core
precision highp float;
// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// ghn-ui smooth union and supercircle normals. A local, premultiplied
// highlight layer keeps Android platform views out of the sampler.
#include <flutter/runtime_effect.glsl>
uniform vec2 uPlatterCenter;
uniform vec2 uPlatterHalf;
uniform float uPlatterRadius;
uniform vec2 uPartnerCenter;
uniform vec2 uPartnerHalf;
uniform float uPartnerRadius;
uniform float uBlend;
uniform float uHasPartner;
uniform float uDpr;
uniform vec4 uGlassTint;
out vec4 fragColor;

const float kSuperK = 1.5286649465560913;
vec2 computeCornerK(vec2 halfExt, float r) {
    float rad = clamp(r, 0.0, min(halfExt.x, halfExt.y));
    if (rad <= 0.5) return vec2(1.0);
    float big = rad * kSuperK;
    float den = max(big - rad, 1e-4);
    return clamp((vec2(big) - halfExt) / den, vec2(0.0), vec2(1.0));
}

vec3 supercircle(vec2 pAbs, vec2 b, float rIn, vec2 k) {
    float r = clamp(abs(rIn), 0.5, max(0.5, min(b.x, b.y)));
    float R = r * kSuperK;
    float rr = mix(R, r, max(k.x, k.y));
    vec2 q = pAbs - b + rr;
    vec2 u = abs(max(vec2(0.0), (pAbs - b + R) / max(R, 1e-4)));
    float L = length(u);
    float umax = max(u.x, u.y);
    float umin = min(u.x, u.y);
    float t = umax <= 1e-6 ? 0.0 : clamp(umin / umax, 0.0, 1.0);
    float poly = (((-0.9260540 * t + 3.1560099) * t - 3.6412201) * t + 1.2680300) * t + 0.2685310;
    float denom = max(1.0 - t * t * clamp(L, 0.0, 1.0) * poly, 1e-4);
    float s1 = L + 1.0 - 1.0 / denom;
    vec2 wv = max(vec2(0.0), u * kSuperK - 0.5286650);
    float s2 = length(wv) * 0.65416557 + 0.34583443;
    float sg = (u.y > u.x) ? 1.0 : -1.0;
    float sel = clamp(0.5 - sg + sg * t, 0.0, 1.0);
    float f = mix(mix(s1, s2, k.x), mix(s1, s2, k.y), sel) - 1.0;
    vec2 m = max(vec2(0.0), q);
    float mm = dot(m, m);
    vec2 n = (mm > 0.0 && m.x + m.y > 0.0)
        ? m * inversesqrt(mm)
        : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
    return vec3(min(max(q.x, q.y), 0.0) + R * f, n);
}

float smin(float a, float b, float k) {
    if (k <= 0.05) return min(a, b);
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

float sdBlobA(vec2 p) {
    vec2 kA = computeCornerK(uPlatterHalf, uPlatterRadius);
    return supercircle(abs(p - uPlatterCenter), uPlatterHalf, uPlatterRadius, kA).x;
}

float sdBlobB(vec2 p) {
    vec2 kB = computeCornerK(uPartnerHalf, uPartnerRadius);
    return supercircle(abs(p - uPartnerCenter), uPartnerHalf, uPartnerRadius, kB).x;
}

float rawGroupSdf(vec2 p) {
    float dA = sdBlobA(p);
    if (uHasPartner < 0.5) return dA;
    float dB = sdBlobB(p);
    return smin(dA, dB, uBlend);
}

vec2 evalShape(vec2 p, out float dOut, float maxGradDist) {
    if (uHasPartner < 0.5) {
        vec2 rel = p - uPlatterCenter;
        vec2 kA = computeCornerK(uPlatterHalf, uPlatterRadius);
        vec3 sc = supercircle(abs(rel), uPlatterHalf, uPlatterRadius, kA);
        dOut = sc.x;
        if (dOut > maxGradDist) return vec2(1.0, 0.0);
        vec2 sgn = vec2(rel.x >= 0.0 ? 1.0 : -1.0, rel.y >= 0.0 ? 1.0 : -1.0);
        vec2 rawN = sc.yz * sgn;
        float nLen = length(rawN);
        return nLen > 1e-5 ? (rawN / nLen) : vec2(0.0, -1.0);
    }

    float d = rawGroupSdf(p);
    if (d > maxGradDist) {
        dOut = d;
        return vec2(1.0, 0.0);
    }
    float eps = max(0.55, 0.35 * uDpr);
    vec2 g = vec2(
        rawGroupSdf(p + vec2(eps, 0.0)) - rawGroupSdf(p - vec2(eps, 0.0)),
        rawGroupSdf(p + vec2(0.0, eps)) - rawGroupSdf(p - vec2(0.0, eps))
    ) / (2.0 * eps);
    float gLen = length(g);
    vec2 n = gLen > 1e-4 ? (g / gLen) : vec2(0.0, -1.0);
    dOut = d / clamp(gLen, 0.35, 1.0);
    return n;
}

void main() {
    vec2 p = FlutterFragCoord().xy;
    float d;
    vec2 n = evalShape(p, d, 2.0);
    float coverage = 1.0 - smoothstep(-0.6, 0.6, d);
    float light = dot(n, vec2(-0.42, -0.9075));
    float rim = 1.0 - smoothstep(0.0, 1.4, -d);
    float gloss = 1.0 - smoothstep(0.0, 7.0, -d);
    float specular = rim * (0.16 + 0.48 * abs(light)) + gloss * 0.13 * max(light, 0.0);
    vec3 rgb = mix(uGlassTint.rgb, vec3(1.0), specular);
    float alpha = coverage * mix(uGlassTint.a, 1.0, specular);
    fragColor = vec4(rgb * alpha, alpha);
}
