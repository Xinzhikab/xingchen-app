//!HOOK MAIN
//!BIND HOOKED
//!DESC Dolby Vision Profile 5 IPT-PQ-C2 clean-room conversion

// mpv's vo=gpu MAIN hook samples the post-colormatrix RGB texture. Profile 5
// (SMPTE ST 2128 IPT-PQ-C2) stores I, P and T in Y, Cb and Cr, so openMpvMedia
// sets vf=format=colormatrix=bt.2020-ncl:colorlevels=full:primaries=bt.709:gamma=srgb:sig-peak=1.
// We invert the exact BT.2020-NCL full-range YCbCr->RGB transform here before
// decoding IPT, and because primaries/gamma/sig-peak are tagged sRGB Rec.709,
// vo=gpu passes our tone-mapped sRGB output straight through without applying
// a second PQ EOTF or tone-mapping pass.
vec3 rgbToBt2020Ycbcr(vec3 rgb) {
    const vec3 yRow = vec3(0.2627, 0.6780, 0.0593);
    float y = dot(yRow, rgb);
    float cb = (rgb.b - y) / 1.8814;
    float cr = (rgb.r - y) / 1.4746;
    return vec3(y, cb, cr);
}

// These are rows, written as vec3 values on purpose. GLSL mat3 literals use
// column-major order, which made visually-written matrices transpose. Every
// colour transform below uses an explicit row dot product.
const vec3 IPT_TO_LMS_ROW0 = vec3(1.0, 0.0975689, 0.2052260);
const vec3 IPT_TO_LMS_ROW1 = vec3(1.0, -0.1138760, 0.1332170);
const vec3 IPT_TO_LMS_ROW2 = vec3(1.0, 0.0326151, -0.6768900);

const vec3 LMS_TO_XYZ_ROW0 = vec3(1.8502, -1.1383, 0.2384);
const vec3 LMS_TO_XYZ_ROW1 = vec3(0.3668, 0.6439, -0.0107);
const vec3 LMS_TO_XYZ_ROW2 = vec3(0.0, 0.0, 1.0889);

const vec3 XYZ_TO_REC2020_ROW0 = vec3(1.7167, -0.3557, -0.2534);
const vec3 XYZ_TO_REC2020_ROW1 = vec3(-0.6667, 1.6165, 0.0158);
const vec3 XYZ_TO_REC2020_ROW2 = vec3(0.0176, -0.0428, 0.9421);

const vec3 REC2020_TO_XYZ_ROW0 = vec3(0.636958, 0.144617, 0.168881);
const vec3 REC2020_TO_XYZ_ROW1 = vec3(0.262700, 0.677998, 0.059302);
const vec3 REC2020_TO_XYZ_ROW2 = vec3(0.0, 0.028073, 1.060985);

const vec3 XYZ_TO_REC709_ROW0 = vec3(3.2404542, -1.5371385, -0.4985314);
const vec3 XYZ_TO_REC709_ROW1 = vec3(-0.9692660, 1.8760108, 0.0415560);
const vec3 XYZ_TO_REC709_ROW2 = vec3(0.0556434, -0.2040259, 1.0572252);

float pqEotf(float v) {
    const float m1 = 2610.0 / 16384.0;
    const float m2 = 2523.0 / 32.0;
    const float c1 = 3424.0 / 4096.0;
    const float c2 = 2413.0 / 128.0;
    const float c3 = 2392.0 / 128.0;
    float n = pow(clamp(v, 0.0, 1.0), 1.0 / m2);
    return pow(max(n - c1, 0.0) / max(c2 - c3 * n, 1e-6), 1.0 / m1);
}

// ST 2084 returns absolute luminance / 10000 nit. Multiplying by 100 is
// therefore exactly the linear-light value relative to a 100-nit SDR white.
float pqToSdr100(float v) {
    return pqEotf(v) * (10000.0 / 100.0);
}

// C1-continuous, strictly monotonic HDR highlight shoulder. Preserves 0..70 nit
// linearly (slope = 1 at knee) and compresses 100..10000 nit highlights toward
// 1.0 without premature hard clipping or hue-shifting inversion.
float hdrShoulder(float x) {
    const float knee = 0.70;
    const float headroom = 1.0 - knee;
    float y = max(x, 0.0);
    if (y <= knee) return y;
    float d = y - knee;
    return knee + headroom * d / (d + headroom);
}

float srgbOetf(float x) {
    float y = clamp(x, 0.0, 1.0);
    return y <= 0.0031308
        ? 12.92 * y
        : 1.055 * pow(y, 1.0 / 2.4) - 0.055;
}

vec3 rows(vec3 row0, vec3 row1, vec3 row2, vec3 value) {
    return vec3(dot(row0, value), dot(row1, value), dot(row2, value));
}

vec4 hook() {
    vec4 source = HOOKED_tex(HOOKED_pos);
    vec3 ycbcr = rgbToBt2020Ycbcr(source.rgb);
    // P and T are centered chroma planes packed into [0,1] from [-1,1].
    vec3 ipt = vec3(ycbcr.x, ycbcr.y * 2.0, ycbcr.z * 2.0);
    vec3 lmsP = max(rows(IPT_TO_LMS_ROW0, IPT_TO_LMS_ROW1, IPT_TO_LMS_ROW2, ipt), vec3(0.0));
    vec3 lms = vec3(pqToSdr100(lmsP.x), pqToSdr100(lmsP.y), pqToSdr100(lmsP.z));
    vec3 xyz = rows(LMS_TO_XYZ_ROW0, LMS_TO_XYZ_ROW1, LMS_TO_XYZ_ROW2, lms);
    vec3 rec2020 = max(rows(XYZ_TO_REC2020_ROW0, XYZ_TO_REC2020_ROW1, XYZ_TO_REC2020_ROW2, xyz), vec3(0.0));
    float rec2020Max = max(max(rec2020.r, rec2020.g), rec2020.b);
    if (rec2020Max > 1e-6) {
        rec2020 *= hdrShoulder(rec2020Max) / rec2020Max;
    }
    vec3 rec2020Xyz = rows(REC2020_TO_XYZ_ROW0, REC2020_TO_XYZ_ROW1, REC2020_TO_XYZ_ROW2, rec2020);
    vec3 rec709 = rows(XYZ_TO_REC709_ROW0, XYZ_TO_REC709_ROW1, XYZ_TO_REC709_ROW2, rec2020Xyz);
    float peak = max(max(rec709.r, rec709.g), rec709.b);
    if (peak > 1.0) rec709 /= peak;
    return vec4(vec3(srgbOetf(rec709.r), srgbOetf(rec709.g), srgbOetf(rec709.b)), source.a);
}
