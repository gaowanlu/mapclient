shader_type spatial;
// grass_ground.gdshader — 程序化草地地表: 多尺度草色斑块 + 细微法线起伏 + 远处细节淡出
// 世界空间噪声驱动, 无贴图依赖 (兼容 forward_plus / gl_compatibility)。

uniform vec3 color_deep : source_color = vec3(0.082, 0.102, 0.054);    // 深绿草根底色
uniform vec3 color_fresh : source_color = vec3(0.138, 0.168, 0.078);   // 鲜绿草色
uniform vec3 color_warm : source_color = vec3(0.205, 0.205, 0.108);    // 暖黄绿
uniform vec3 color_straw : source_color = vec3(0.290, 0.258, 0.158);   // 枯草
uniform vec3 color_soil : source_color = vec3(0.145, 0.118, 0.088);    // 裸土
uniform float bump_strength = 1.0;

varying vec3 v_world_pos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// 3 层 fbm (权重和 = 1, 输出 0..1)
float fbm3(vec2 p) {
	float v = 0.55 * vnoise(p);
	v += 0.29 * vnoise(p * 2.03 + vec2(13.7, 7.1));
	v += 0.16 * vnoise(p * 4.11 + vec2(41.3, 29.8));
	return v;
}

float ground_bump(vec2 p) {
	return vnoise(p * 0.85 + vec2(3.7, 1.9)) * 0.6 + vnoise(p * 2.9 + vec2(17.2, 9.4)) * 0.4;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = v_world_pos.xz;
	// 每像素世界尺寸: 越远越大, 用于高频层淡出 (避免远处闪烁, 同时省算力)
	float foot = max(fwidth(p.x), fwidth(p.y));
	float detail_lod = 1.0 - smoothstep(0.045, 0.32, foot);
	float micro_lod = 1.0 - smoothstep(0.004, 0.035, foot);

	// ---- 大/中尺度草色斑块 (低对比, 避免大块暗斑) ----
	float macro = fbm3(p * 0.040);                          // ~25m 斑块
	float mid = fbm3(p * 0.13 + vec2(37.2, 11.8));          // ~7.5m 斑块
	float tone = macro * 0.55 + mid * 0.45;

	vec3 col = color_deep;
	col = mix(col, color_fresh, smoothstep(0.22, 0.80, tone) * 0.72);

	// ---- 近处细碎草叶纹理 ----
	float fine = 0.5;
	float grain = 0.5;
	if (detail_lod > 0.01) {
		fine = vnoise(p * 1.9 + vec2(7.3, 2.1)) * 0.55
				+ vnoise(p * 4.7 + vec2(1.1, 9.2)) * 0.30
				+ vnoise(p * 9.5 + vec2(5.4, 2.8)) * 0.15;
		col = mix(col, color_warm, smoothstep(0.50, 0.88, mid * 0.50 + tone * 0.20 + fine * 0.30) * 0.34);
		col = mix(col, color_straw, smoothstep(0.64, 0.92, macro * 0.50 + mid * 0.20 + fine * 0.30) * 0.22);
	}
	if (micro_lod > 0.01) {
		grain = vnoise(p * 16.0 + vec2(2.7, 8.3)) * 0.65 + vnoise(p * 38.0 + vec2(9.1, 4.6)) * 0.35;
	}

	// ---- 稀疏裸土斑块 (少而浅) ----
	float soil_mask = fbm3(p * 0.06 + vec2(19.4, 67.2));
	col = mix(col, color_soil, smoothstep(0.90, 0.99, soil_mask) * 0.16);

	// ---- 高频明暗斑点 (随距离淡出, 模拟密草纹理) ----
	col *= mix(1.0, mix(0.84, 1.12, fine), detail_lod);
	col *= mix(1.0, mix(0.88, 1.12, grain), micro_lod);

	// ---- 地表细微法线起伏 (仅近处, 远处保持平滑) ----
	vec3 n_world = vec3(0.0, 1.0, 0.0);
	if (detail_lod > 0.01) {
		float e = 0.12;
		float h0 = ground_bump(p);
		float hx = ground_bump(p + vec2(e, 0.0));
		float hz = ground_bump(p + vec2(0.0, e));
		float amp = bump_strength * detail_lod;
		n_world = normalize(vec3((h0 - hx) / e * amp, 1.0, (h0 - hz) / e * amp));
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	ALBEDO = col;
	ROUGHNESS = mix(0.94, 0.86, detail_lod * fine);
	SPECULAR = 0.18;
}
