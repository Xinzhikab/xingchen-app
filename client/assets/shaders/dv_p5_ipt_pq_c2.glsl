//!HOOK MAIN
//!BIND HOOKED
//!DESC Dolby Vision Profile 5 IPT-PQ-C2 clean-room conversion

// Dolby Vision P5 carries IPT-PQ-C2 values in the decoded RGB triplet.  The
// matrices below are the published IPT/LMS and Rec.2020/XYZ primaries.  This
// shader deliberately keeps all transfer functions finite so malformed or
// quantised 10-bit input cannot turn into NaN black blocks.

const mat3 IPT_TO_LMS_P = mat3(
    1.0, 1.0, 1.0,
    0.0975689, -0.1138760, 0.0326151,
    0.2052260, 0.1332170, -0.6768900
);
const mat3 LMS_P_TO_IPT = mat3(
    0.9999999, 4.7339760, 0.0000000,
    0.9999999, -4.7339760, 1.0000000,
    0.9999999, 0.0000000, -1.0000000
);
const mat3 LMS_TO_XYZ = mat3(
     1.8502, 0.3668, 0.0000,
    -1.1383, 0.6439, 0.0000,
     0.2384, -0.0107, 1.0889
);
const mat3 XYZ_TO_REC2020 = mat3(
     1.7167, -0.6667, 0.0176,
    -0.3557,  1.6165, -0.0428,
    -0.2534, 0.0158, 0.9421
);
const mat3 REC2020_TO_XYZ = mat3(
     0.636958, 0.262700, 0.000000,
     0.144617, 0.677998, 0.028073,
     0.168881, 0.059302, 1.060985
);
const mat3 XYZ_TO_REC709 = mat3(
     3.2404542, -0.9692660, 0.0556434,
    -1.5371385, 1.8760108, -0.2040259,
    -0.4985314, 0.0415560, 1.0572252
);

float pqEotf(float v) {
    const float m1 = 2610.0 / 16384.0;
    const float m2 = 2523.0 / 32.0;
    const float c1 = 3424.0 / 4096.0;
    const float c2 = 2413.0 / 128.0;
    const float c3 = 2392.0 / 128.0;
    float n = pow(max(v, 0.0), 1.0 / m2);
    return pow(max(n - c1, 0.0) / max(c2 - c3 * n, 1e-6), 1.0 / m1);
}

float bt2390Eetf(float x) {
    // Smooth shoulder around the 100-nit reference white.  The shoulder is
    // monotonic and leaves the mid-tones untouched.
    const float peak = 4.0;
    const float knee = 0.75;
    float y = max(x, 0.0);
    if (y <= knee) return y;
    float t = clamp((y - knee) / max(peak - knee, 1e-5), 0.0, 1.0);
    float s = t * t * (3.0 - 2.0 * t);
    return mix(y, knee + (peak - knee) * (1.0 - exp(-3.0 * t)) / (1.0 - exp(-3.0)), s);
}

float srgbOetf(float x) {
    float y = max(x, 0.0);
    return y <= 0.0031308
        ? 12.92 * y
        : 1.055 * pow(y, 1.0 / 2.4) - 0.055;
}

vec4 hook() {
    vec4 source = HOOKED_tex(HOOKED_pos);
    // C2 stores I in [0,1] and chroma around 0.5.  Keep a small headroom
    // margin for 8-bit NV12 conversions before the inverse IPT matrix.
    vec3 ipt = vec3(source.r, source.g * 2.0 - 1.0, source.b * 2.0 - 1.0);
    vec3 lmsP = max(IPT_TO_LMS_P * ipt, vec3(0.0));
    vec3 lms = vec3(pqEotf(lmsP.x), pqEotf(lmsP.y), pqEotf(lmsP.z));
    vec3 rec2020 = max(XYZ_TO_REC2020 * (LMS_TO_XYZ * lms), vec3(0.0));
    rec2020 = vec3(bt2390Eetf(rec2020.r), bt2390Eetf(rec2020.g), bt2390Eetf(rec2020.b));
    vec3 rec709 = XYZ_TO_REC709 * (REC2020_TO_XYZ * rec2020);
    // Soft gamut compression keeps saturated P5 highlights from clipping into
    // a purple/green cast when the target is Rec.709.
    float peak = max(max(rec709.r, rec709.g), rec709.b);
    if (peak > 1.0) rec709 /= peak;
    rec709 = clamp(rec709, 0.0, 1.0);
    return vec4(vec3(srgbOetf(rec709.r), srgbOetf(rec709.g), srgbOetf(rec709.b)), source.a);
}
