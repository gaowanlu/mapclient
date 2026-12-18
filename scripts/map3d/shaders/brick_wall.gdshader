shader_type spatial;
// brick_wall.gdshader — 程序化红砖墙 (世界空间三向投影, 无贴图依赖, 兼容 forward_plus / gl_compatibility)
// 按真实尺寸 (米) 在世界空间铺设错缝砖块, 相邻盒体的砖缝自动对齐; 每块砖带独立色差与细微颗粒。
// 远处采用解析预滤波 + 细节 LOD 淡出, 避免砖缝/单砖色差在亚像素尺度产生摩尔纹与闪烁。

uniform vec3 brick_color_dark : source_color = vec3(0.27, 0.08, 0.055);    // 深红褐砖
uniform vec3 brick_color_base : source_color = vec3(0.46, 0.135, 0.09);    // 标准红砖
uniform vec3 brick_color_light : source_color = vec3(0.62, 0.22, 0.135);   // 偏橘浅砖
uniform vec3 mortar_color : source_color = vec3(0.67, 0.63, 0.56);         // 灰白水泥砂浆
uniform vec2 brick_size = vec2(0.42, 0.14);        // 单块砖尺寸 (米): 宽 × 高
uniform float mortar_width = 0.018;                // 砖缝宽度 (米)
uniform float brick_variation = 0.85;              // 单砖色差强度 (0..1)
uniform float roughness_base = 0.88;

varying vec3 v_world_pos;
varying vec3 v_local_normal;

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

// 周期条纹 [周期 kT ± half_w] 在像素覆盖区间 [x - foot/2, x + foot/2] 内的解析覆盖率。
// period 内条纹中心位于 T/2 处 (调用时把坐标平移 T/2 对齐砖缝)。
float stripe_coverage(float x, float period, float half_w, float foot) {
	float lo = x - foot * 0.5;
	float hi = x + foot * 0.5;
	float fl = floor(lo / period);
	float rl = lo - fl * period;
	float prim_lo = fl * (2.0 * half_w) + clamp(rl - (period * 0.5 - half_w), 0.0, 2.0 * half_w);
	float fh = floor(hi / period);
	float rh = hi - fh * period;
	float prim_hi = fh * (2.0 * half_w) + clamp(rh - (period * 0.5 - half_w), 0.0, 2.0 * half_w);
	return clamp((prim_hi - prim_lo) / max(foot, 0.00001), 0.0, 1.0);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_local_normal = NORMAL;
}

void fragment() {
	vec3 n = normalize(v_local_normal);

	// 按面法线选择投影平面: 侧面用水平×竖直, 顶/底面用水平×水平
	vec2 uv;
	float face_id;
	if (abs(n.x) > 0.5) {
		uv = vec2(v_world_pos.z, v_world_pos.y);
		face_id = n.x > 0.0 ? 1.0 : 2.0;
	} else if (abs(n.z) > 0.5) {
		uv = vec2(v_world_pos.x, v_world_pos.y);
		face_id = n.z > 0.0 ? 3.0 : 4.0;
	} else {
		uv = vec2(v_world_pos.x, v_world_pos.z);
		face_id = n.y > 0.0 ? 5.0 : 6.0;
	}

	vec2 bs = max(brick_size, vec2(0.02));

	// 屏幕像素足迹 (米/像素): 用于抗锯齿与 LOD 淡出
	vec2 foot_m = vec2(fwidth(uv.x), fwidth(uv.y));
	float foot_m_max = max(foot_m.x, foot_m.y);

	float row_f = floor(uv.y / bs.y);
	// 奇数行错缝半砖
	float row_offset = mod(row_f, 2.0) * 0.5;
	vec2 grid = vec2(uv.x / bs.x + row_offset, uv.y / bs.y);
	vec2 cell = floor(grid);

	// 砖缝: 在砖坐标下做解析盒式滤波, 亚像素时自动收敛为平均砂浆占比 (无摩尔纹)
	float half_mx = 0.5 * mortar_width / bs.x;
	float half_my = 0.5 * mortar_width / bs.y;
	float fx = foot_m.x / bs.x;
	float fy = foot_m.y / bs.y;
	float mx = stripe_coverage(grid.x + 0.5, 1.0, half_mx, fx);
	float my = stripe_coverage(grid.y + 0.5, 1.0, half_my, fy);
	float mortar = 1.0 - (1.0 - mx) * (1.0 - my);

	// 每块砖独立色调 (深红褐 ↔ 标准红 ↔ 橘红); 远距离砖块小于数像素时淡出为平均砖色
	float rnd = hash12(cell + vec2(face_id * 17.3, face_id * 5.1));
	float var_mix = clamp(brick_variation, 0.0, 1.0);
	vec3 brick_col = mix(brick_color_dark, brick_color_base, smoothstep(0.0, 0.5, rnd));
	brick_col = mix(brick_col, brick_color_light, smoothstep(0.5, 1.0, rnd));
	brick_col = mix(brick_color_base, brick_col, var_mix);

	float foot_b = max(fx, fy);  // 单块砖约多少像素的倒数 (1.0 = 每像素覆盖一整块砖)
	float brick_lod = 1.0 - smoothstep(0.10, 0.30, foot_b);
	vec3 brick_avg = (brick_color_dark + brick_color_base * 2.0 + brick_color_light) * 0.25;
	brick_col = mix(brick_avg, brick_col, brick_lod);

	// 远处砂浆线也淡出为平均砂浆占比, 避免细密砖缝在屏幕上形成花纹
	float mortar_avg = 1.0 - (1.0 - 2.0 * half_mx) * (1.0 - 2.0 * half_my);
	float line_lod = 1.0 - smoothstep(0.14, 0.34, foot_b);
	mortar = mix(mortar_avg, mortar, line_lod);

	// 砖面细微颗粒/斑驳 (随距离衰减, 避免远处闪烁)
	float grain_lod = 1.0 - smoothstep(0.012, 0.06, foot_m_max);
	float grain = vnoise(uv * 26.0 + cell * 13.7);
	brick_col *= mix(1.0, mix(0.86, 1.10, grain), grain_lod);

	// 砂浆 + 颗粒
	vec3 mortar_col = mortar_color * mix(0.86, 1.04, vnoise(uv * 19.0 + 3.1) * grain_lod + (1.0 - grain_lod) * 0.5);
	vec3 col = mix(brick_col, mortar_col, mortar);

	ALBEDO = col;
	ROUGHNESS = mix(clamp(roughness_base + (grain - 0.5) * 0.12 * grain_lod, 0.0, 1.0), 0.96, mortar);
	SPECULAR = 0.22;
	AO = mix(1.0, 0.72, mortar);
}
