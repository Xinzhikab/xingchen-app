#version 460 core
precision highp float;

#include <flutter/runtime_effect.glsl>

// Slot 0-1: populated automatically by Impeller with input texture size
uniform vec2 u_size;
// Slot 2: physical pixel height of the top blur band
uniform float u_band_height_px;
// Slot 3: max blur sigma in physical pixels (edge.sigma * dpr)
uniform float u_sigma_px;
// Slot 4-5: blur direction: (1.0, 0.0) horizontal pass 1, (0.0, 1.0) vertical pass 2
uniform vec2 u_direction;
// Slot 6: physical pixel Y edge inset of the band when not anchored at screen top (default 0.0)
uniform float u_top_offset_px;
// Slot 7: 0.0 = top-edge progressive blur, 1.0 = bottom-edge progressive blur
uniform float u_is_bottom;

uniform sampler2D u_texture_input;

out vec4 frag_color;

vec4 evaluateGlass() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 invSize = 1.0 / max(u_size, vec2(1.0));
  vec2 uv = fragCoord * invSize;

#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif

  // Pass 1 (horizontal) receives screen-top at fragCoord.y == 0;
  // Pass 2 (vertical) on OpenGLES receives screen-top at uv.y == 0 (fragCoord.y == u_size.y).
  float yPx = fragCoord.y;
#ifdef IMPELLER_TARGET_OPENGLES
  if (u_direction.y > 0.5) {
    yPx = uv.y * u_size.y;
  }
#endif

  // Auto-detect whether this pass input texture is full-screen or cropped/padded to band height
  float localTop = (u_size.y <= u_band_height_px * 1.5) ? 0.0 : u_top_offset_px;
  float distPx = (u_is_bottom > 0.5)
      ? max(0.0, u_size.y - yPx - localTop)
      : (yPx - localTop);
  float t = clamp(distPx / max(u_band_height_px, 1.0), 0.0, 1.0);
  if (t >= 0.94) {
    return texture(u_texture_input, uv);
  }

  // Full creamy 2D blur across edge (0.0..0.24),
  // smoothly melting quadratically to 0.0 by 0.94 (leaving 6% zero-blur feather margin -> zero cutoff line!)
  float ramp = 1.0 - smoothstep(0.24, 0.94, t);
  float strength = ramp * ramp;
  float sigma = u_sigma_px * strength;

  if (sigma < 0.3) {
    return texture(u_texture_input, uv);
  }

  vec2 dirUV = u_direction * invSize;
  float invTwoSigmaSq = 0.5 / (sigma * sigma);

  // Clamp top-edge sampling strictly inside [localTop + 2.5px, bottom] so vertical blur inside a modal sheet
  // NEVER samples even an antialiased edge pixel of the dark backdrop above the sheet top!
  float topInsetPx = (u_is_bottom > 0.5) ? 0.5 : (localTop + 2.5);
#ifdef IMPELLER_TARGET_OPENGLES
  float maxY = (u_direction.y > 0.5)
      ? (1.0 - topInsetPx * invSize.y)
      : (1.0 - invSize.y * 0.5);
  vec2 minUV = invSize * 0.5;
  vec2 maxUV = vec2(1.0 - invSize.x * 0.5, max(minUV.y, maxY));
#else
  float minY = topInsetPx * invSize.y;
  vec2 minUV = vec2(invSize.x * 0.5, min(minY, 1.0 - invSize.y * 0.5));
  vec2 maxUV = 1.0 - invSize * 0.5;
#endif

  vec4 acc = texture(u_texture_input, clamp(uv, minUV, maxUV));
  float totalWeight = 1.0;

  // 24 contiguous hardware-bilinear pairs (stepPx = 1.0 ALWAYS -> 100% texel coverage, ZERO woven/grid aliasing
  // on 1px white text over pure black!) + exact 1-exp() Gaussian recurrence (56x fewer SFU exp ops) + early break.
  float q = exp(-invTwoSigmaSq);
  float q2 = q * q;
  float wPrev = 1.0;
  float wMul = q;

  const int PAIRS = 24;
  for (int i = 1; i <= PAIRS; i++) {
    float w0 = wPrev * wMul;
    wMul *= q2;
    float w1 = w0 * wMul;
    wMul *= q2;
    wPrev = w1;
    float w = w0 + w1;
    if (w < 0.005) {
      break;
    }
    float d0 = float(2 * i - 1);
    float d1 = float(2 * i);
    float offsetPx = (d0 * w0 + d1 * w1) / w;
    vec2 delta = dirUV * offsetPx;
    vec2 uvPos = clamp(uv + delta, minUV, maxUV);
    vec2 uvNeg = clamp(uv - delta, minUV, maxUV);
    acc += (texture(u_texture_input, uvPos) + texture(u_texture_input, uvNeg)) * w;
    totalWeight += 2.0 * w;
  }

  return acc / totalWeight;
}

void main() {
    frag_color = evaluateGlass();
}
