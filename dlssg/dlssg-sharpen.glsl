// Sharpening of mpv-dlssg: AMD FidelityFX RCAS (MIT license below), the
// sharpener of FSR 1.0, with a strength parameter (MPVDLSSG_SHARPNESS: 0
// leaves the picture alone, 1 is plain RCAS, above 1 exaggerates it). Used by
// dlssg.lua.
//
// RCAS replaces the CAS of the earlier versions. It reads the four orthogonal
// neighbours only, estimates the noise of that 3x3 cross, and sharpens less
// where the estimate is high, so grain and compression artifacts are not
// amplified as much as CAS amplified them. At the same strength it sharpens
// somewhat harder than CAS did, so the lower steps of the rotation may look
// right where 0.75 or 1 was wanted before.

// LICENSE
// =======
// Copyright (c) 2017-2021 Advanced Micro Devices, Inc. All rights reserved.
// -------
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation
// files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy,
// modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
// -------
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
// Software.
// -------
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
// WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE AUTHORS OR
// COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
// ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

// FidelityFX RCAS by AMD, from ffx_fsr1.h. The mpv shader around it follows
// agyild's CAS port.

// Notes
// The filter runs in linear light, so the first pass relinearizes the luma
// plane and the second one converts it back, both BT.1886 by default. Change
// SOURCE_TRC and TARGET_TRC together, and only to a pair of the listed ones,
// if the content is not BT.1886 (HDR, for instance, would want PQ).

//!HOOK LUMA
//!BIND HOOKED
//!DESC FidelityFX Sharpening (Relinearization)

// User variables - Relinearization
// Compatibility
#define SOURCE_TRC 4 // Is needed to convert from source colorspace to linear light. 0 = None (Skip conversion), 1 = Rec709, 2 = PQ, 3 = sRGB, 4 = BT.1886, 5 = HLG, 6 = Custom
#define CUSTOM_GAMMA 2.2 // Custom power gamma curve to use if and when SOURCE_TRC is 6.

// Shader code

float From709(float rec709) {
	return max(min(rec709 / float(4.5), float(0.081)), pow((rec709 + float(0.099)) / float(1.099), float(1.0 / 0.45)));
}

float FromPq(float pq) {
	float p = pow(pq, float(0.0126833));
	return (pow(clamp(p - float(0.835938), 0.0, 1.0) / (float(18.8516) - float(18.6875) * p), float(6.27739)));
}

float FromSrgb(float srgb) {
	return max(min(srgb / 12.92, float(0.04045)), pow((srgb + float(0.055)) / float(1.055), float(2.4)));
}

float FromHlg(float hlg) {
	const float a = 0.17883277;
	const float b = 0.28466892;
	const float c = 0.55991073;

	float linear;
	if (hlg >= 0.0 && hlg <= 0.5) {
		linear = pow(hlg, 2.0) / 3.0;
	} else {
		linear = (exp((hlg - c) / a) + b) / 12.0;
	}

	return linear;
}

vec4 hook() {
	vec4 col = HOOKED_tex(HOOKED_pos);
	col.r = clamp(col.r, 0.0, 1.0);
#if (SOURCE_TRC == 1)
	col.r = From709(col.r);
#elif (SOURCE_TRC == 2)
	col.r = FromPq(col.r);
#elif (SOURCE_TRC == 3)
	col.r = FromSrgb(col.r);
#elif (SOURCE_TRC == 4)
	col.r = pow(col.r, float(2.4));
#elif (SOURCE_TRC == 5)
	col.r = FromHlg(col.r);
#elif (SOURCE_TRC == 6)
	col.r = pow(col.r, float(CUSTOM_GAMMA));
#endif
	return col;
}

//!PARAM MPVDLSSG_SHARPNESS
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 4.0
1.0

//!HOOK LUMA
//!BIND HOOKED
//!DESC FidelityFX RCAS

// User variables
// FSR_RCAS_LIMIT, the point past which sharpening stops being natural
#define RCAS_LIMIT (0.25 - (1.0 / 16.0))

// Sharpening of noise: lowers the sharpening where the 3x3 cross looks like
// noise rather than detail. AMD leaves it off (film grain belongs after the
// sharpener); on compressed video it is usually worth turning on. 0 or 1.
#define RCAS_DENOISE 0

// Compatibility
#define TARGET_TRC 4 // Is needed to convert from source colorspace to target colorspace. 0 = None (Skip conversion), 1 = Rec709, 2 = PQ, 3 = sRGB, 4 = BT.1886, 5 = HLG, 6 = Custom
#define CUSTOM_GAMMA 2.2 // Custom power gamma curve to use if and when TARGET_TRC is 6.

// Shader code

float To709(float linear) {
	return max(min(linear * float(4.5), float(0.018)), float(1.099) * pow(linear, float(0.45)) - float(0.099));
}

float ToPq(float linear) {
	float p = pow(linear, float(0.159302));
	return pow((float(0.835938) + float(18.8516) * p) / (float(1.0) + float(18.6875) * p), float(78.8438));
}

float ToSrgb(float linear) {
	return max(min(linear * float(12.92), float(0.0031308)), float(1.055) * pow(linear, float(0.41666)) - float(0.055));
}

float ToHlg(float linear) {
	const float a = 0.17883277;
	const float b = 0.28466892;
	const float c = 0.55991073;

	float hlg;
	if (linear <= 1.0 / 12.0) {
		hlg = sqrt(3.0 * linear);
	} else {
		hlg = a * log(12.0 * linear - b) + c;
	}

	return hlg;
}

vec4 hook()
{
	// RCAS reads the 3x3 cross around the pixel 'e', the diagonals are not
	// used (that is what made CAS read nine samples instead of five):
	//    b
	//  d(e)f
	//    h

#if (defined(HOOKED_gather) && (__VERSION__ >= 400 || (GL_ES && __VERSION__ >= 310)))
	vec4 efhi = HOOKED_gather(vec2(HOOKED_pos + vec2(0.5) * HOOKED_pt), 0);
	float e = efhi.w;
	float f = efhi.z;
	float h = efhi.x;

	vec2 bd = HOOKED_gather(vec2(HOOKED_pos - vec2(0.5) * HOOKED_pt), 0).zx;
	float b = bd.x;
	float d = bd.y;
#else
	float e = HOOKED_tex(HOOKED_pos).r;
	float f = HOOKED_texOff(vec2( 1.0, 0.0)).r;
	float h = HOOKED_texOff(vec2( 0.0, 1.0)).r;
	float b = HOOKED_texOff(vec2( 0.0, -1.0)).r;
	float d = HOOKED_texOff(vec2(-1.0, 0.0)).r;
#endif

	// The luma plane is luma already, so the samples are used as they are; an
	// RGB pass would first form 2 * luma as 0.5 * R + G + 0.5 * B.

	// The extremes of the ring, and the peak range of the limiter (1 to 4).
	float mn4 = min(min(b, d), min(f, h));
	float mx4 = max(max(b, d), max(f, h));

	// How far the pixel may move towards its neighbours without overshooting.
	// The denominators are the two that reach zero on a flat black or flat
	// white frame, where 0 / 0 would put NaN into the picture.
	float hitMin = min(mn4, e) / max(4.0 * mx4, 1e-6);
	float hitMax = (1.0 - max(mx4, e)) / min(4.0 * mn4 - 4.0, -1e-6);

	float lobe = max(-hitMin, hitMax);
	lobe = max(-RCAS_LIMIT, min(lobe, 0.0));

#if (RCAS_DENOISE == 1)
	// Noise detection: how far the centre is from the mean of the cross,
	// relative to the range of the cross. 1 is noise, 0.5 is detail.
	float lo = min(min(min(b, d), min(e, f)), h);
	float hi = max(max(max(b, d), max(e, f)), h);
	float nz = 0.25 * (b + d + f + h) - e;
	// A flat frame has no range; the epsilon keeps 0 / 0 out of the picture.
	nz = clamp(abs(nz) / max(hi - lo, 1e-6), 0.0, 1.0);
	lobe *= 1.0 - 0.5 * nz;
#endif

	// Resolve: the centre and the four neighbours weighted by the lobe. AMD
	// scales the lobe by exp2(-sharpness) here; the strength parameter below
	// does the same job, on the result.
	float rcpL = 1.0 / (4.0 * lobe + 1.0);
	vec4 pix = vec4(0.0, 0.0, 0.0, 1.0);
	pix.r = (lobe * (b + d + f + h) + e) * rcpL;

	// Local addition: how much of the sharpening is applied, above 1 exaggerates it
	pix.r = clamp(e + MPVDLSSG_SHARPNESS * (pix.r - e), 0.0, 1.0);

#if (TARGET_TRC == 1)
	pix.r = To709(pix.r);
#elif (TARGET_TRC == 2)
	pix.r = ToPq(pix.r);
#elif (TARGET_TRC == 3)
	pix.r = ToSrgb(pix.r);
#elif (TARGET_TRC == 4)
	pix.r = pow(pix.r, float(1.0 / 2.4));
#elif (TARGET_TRC == 5)
	pix.r = ToHlg(pix.r);
#elif (TARGET_TRC == 6)
	pix.r = pow(pix.r, float(1.0 / CUSTOM_GAMMA));
#endif

	return pix;
}
