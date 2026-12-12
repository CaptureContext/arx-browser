#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float noise2d(float2 p) {
	float3 q = fract(float3(p.xyx) * float3(.1031, .1030, .0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

static float lamp(float2 p, float2 r) {
	float2 d = p / r;
	return exp(-dot(d, d) * 1.32);
}

static float band(float a, float k) {
	return exp(-abs(a) * k);
}

[[stitchable]] half4 arxField(float2 pos, half4 old, float4 rect, float t, float dark, float hero) {
	float2 uv = (pos - rect.xy) / max(float2(1), rect.zw);
	float aspect = rect.z / max(1., rect.w);
	float2 p = (uv - float2(.5)) * float2(aspect, 1.);
	float2 q = p;
	float3 hue = float3(.41, .52, .68);
	float a = sin(t * .53 + q.x * 2.9) * .055;
	float b = cos(t * .35 + q.y * 2.1) * .025;
	float3 hue2 = mix(hue.gbr, float3(.35, .68, .94), .65);
	float3 base = mix(float3(.972, .978, .986), float3(.064, .074, .095), dark);
	float signal = lamp(q - float2(.04, -.42 + b), float2(.7, .36));
	float light = lamp(q - float2(-.3, -.24 + a), float2(.46, .22)) * .5;
	float cool = lamp(q - float2(.42, .42), float2(.45, .32)) * .34;
	float power = mix(.62, 1., hero);
	float spot = lamp(p, float2(.24));
	float3 rgb = mix(base, hue, signal * mix(.18, .26, dark) * power);
	rgb = mix(rgb, hue2, cool * mix(.13, .21, dark) * power);
	rgb += float3(light * .078 * power + spot * .032 * power);
	// A soft edge passes through the light on entry, then dissolves.
	float age = saturate(t / 2.65);
	float pulse = (1. - smoothstep(.38, 1., age)) * smoothstep(.0, .22, age) * hero;
	float wave = q.y + .56 - .94 * age + .36 * q.x * q.x + .042 * sin(q.x * 5. - 3. * age);
	float glow = band(wave, 6.) + .3 * band(wave - .052, 23.);
	rgb = mix(rgb, mix(hue, float3(.64, .77, .94), .25), glow * pulse * mix(.18, .31, dark));
	rgb += (.056 * band(wave + .045, 12.) + .025 * band(wave - .06, 48.)) * pulse;
	rgb += (noise2d(floor(pos * 2.)) - .5) * .011;
	return half4(half3(saturate(rgb)), 1.);
}

[[stitchable]] half4 arxFoil(float2 pos, half4 shape, float4 rect, float time, float dark) {
	float3 hue = float3(.41, .52, .68);
	float2 uv = (pos - rect.xy) / rect.zw;
	float2 p = uv - .5;
	float radial = sqrt(dot(p, p));
	float x = uv.x + uv.y * .37 + sin(p.y * 5.2) * .11 + .10 * radial;
	x -= sin(time * .55) * .046;
	float chrome = .44 + .30 * cos(x * 8.6 + 1.) + .18 * sin(16. * x - .41);
	chrome += band(x - .53, 38.) * .65;
	float3 rgb = mix(float3(.055, .078, .115), float3(.56, .61, .695), saturate(chrome));
	rgb = mix(rgb, mix(float3(.43, .50, .66), float3(1.), saturate(chrome + .22)), dark);
	rgb = mix(rgb, hue, .36 * band(x - .81, 6.));
	rgb += float3(.33, .31, .31) * band(x - .55, 27.);
	return half4(half3(saturate(rgb)) * shape.a, shape.a);
}

// At 1.28 the window starts to appear. At 2.48 the desktop shade is still.
static float2 turnXY(float2 p, float a) {
	float c = cos(a), s = sin(a);
	return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

[[stitchable]] half4 arxOverture(float2 pos, half4 old, float4 rect, float t) {
	float2 uv = (pos - rect.xy) / max(float2(1), rect.zw);
	float aspect = rect.z / max(1., rect.w);
	float2 p = (uv - .5) * float2(aspect, 1.) / min(1.0, aspect);
	float lift = smoothstep(.12, 1.4, t);
	float2 q = turnXY(p, .57);
	float pulse = band(t - .98, 2.8);
	float3 L = float3(.36, .44, .58) * .28 * lamp(p, float2(.36));
	L += float3(.72, .80, 1.) * pulse * lamp(q, float2(.18, .44)) * .33;
	L += float3(.14, .26, .49) * lamp(q - float2(-.37 + .66 * lift, 0.), float2(.165, 1.)) * .44;
	float grain = (noise2d(floor(pos * 1.83)) - .5) * .012;
	float3 rgb = float3(.019, .024, .044) + grain + 1. - exp(-L * (1.56 - .7 * dot(uv - .5, uv - .5)));
	float settle = smoothstep(1.34, 2.48, t);
	float alpha = smoothstep(0., .37, t) * mix(1., .48, settle);
	return half4(half3(rgb * ((1. - settle) * alpha)), half(alpha));
}
