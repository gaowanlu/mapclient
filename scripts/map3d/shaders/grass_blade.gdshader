shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// grass_blade.gdshader — MultiMesh 3D 草叶: 根→尖渐变色 + 世界空间风场摆动 + 远处贴地淡出
// 依赖 MultiMesh 的 INSTANCE_CUSTOM:
//   x = 风相位 (0..1), y = 刚度/姿态随机 (0..1), z = 色调随机 (0..1), w = 干枯偏置 (0..1)。

uniform vec3 color_base : source_color = vec3(0.040, 0.078, 0.030);  // 根部深绿
uniform vec3 color_mid : source_color = vec3(0.095, 0.170, 0.055);   // 中段草绿
uniform vec3 color_tip : source_color = vec3(0.270, 0.350, 0.115);   // 叶尖亮绿
uniform vec3 color_dry : source_color = vec3(0.450, 0.385, 0.195);   // 枯黄叶尖

uniform vec2 u_camera_xz = vec2(0.0);
uniform float u_fade_start = 20.0;
uniform float u_fade_end = 27.0;
uniform vec2 u_wind_dir = vec2(0.82, 0.57);
uniform float u_wind_strength = 1.0;

varying float v_height;
varying float v_tint;
varying float v_dry;
varying vec3 v_world_normal;
varying vec3 v_blade_tint;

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

void vertex() {
	float s = clamp(UV.y, 0.0, 1.0);
	v_height = s;
	v_blade_tint = COLOR.rgb;

	vec3 root_w = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float dist = distance(root_w.xz, u_camera_xz);
	// 径向淡出: 分块边界 (>=30m) 之外草叶已缩到 0, 分块重排不会造成跳变
	float lod = 1.0 - smoothstep(u_fade_start, u_fade_end, dist);
	VERTEX *= lod;

	// ---- 与地表一致的干枯斑块 (世界空间噪声) ----
	float patch = vnoise(root_w.xz * 0.055 + vec2(13.1, 7.7)) * 0.62
			+ vnoise(root_w.xz * 0.17 + vec2(3.3, 21.2)) * 0.38;
	float dry = smoothstep(0.50, 0.82, patch);
	dry = clamp(dry + (INSTANCE_CUSTOM.w - 0.5) * 0.35, 0.0, 1.0);
	v_dry = dry;

	// ---- 风场: 阵风 + 行波 + 高频抖动 ----
	float phase = INSTANCE_CUSTOM.x;
	float stiff = INSTANCE_CUSTOM.y;
	v_tint = INSTANCE_CUSTOM.z;
	float t = TIME;
	vec2 wdir = normalize(u_wind_dir);
	float along = dot(root_w.xz, wdir);
	float gust = 0.55 + 0.45 * sin(t * 0.55 - along * 0.085 + phase * 6.28318);
	float wave = sin(t * 1.65 - along * 0.42 + phase * 4.0);
	float flutter = sin(t * 4.3 + phase * 17.0 + along * 1.7);
	float strength = (0.055 + 0.085 * gust) * (0.75 + 0.5 * stiff) * u_wind_strength;
	vec2 wind_xz = wdir * (wave * strength)
			+ vec2(-wdir.y, wdir.x) * (flutter * strength * 0.35);

	// 叶片越靠尖摆动越大 (二次曲线); 世界位移投影到实例本地 XZ
	float bend = s * s;
	vec3 axis_x = normalize(MODEL_MATRIX[0].xyz);
	vec3 axis_z = normalize(MODEL_MATRIX[2].xyz);
	vec3 wvec = vec3(wind_xz.x, 0.0, wind_xz.y);
	VERTEX.x += dot(wvec, axis_x) * bend * lod;
	VERTEX.z += dot(wvec, axis_z) * bend * lod;
	// 弯折时略微压低高度, 保持叶片视觉长度
	VERTEX.y -= bend * length(wind_xz) * 0.35 * s * lod;

	// ---- 柔和法线: 叶片法线向 +Y 混合 (整片草地受光更均匀自然) ----
	vec3 n_w = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_world_normal = normalize(mix(vec3(0.0, 1.0, 0.0), n_w, 0.55));
}

void fragment() {
	float h = clamp(v_height, 0.0, 1.0);
	float tint = v_tint;

	vec3 base_col = mix(color_base, color_mid, 0.20 + 0.35 * tint);
	vec3 tip_col = mix(color_tip, color_dry, v_dry * 0.78);
	tip_col = mix(tip_col, color_tip * vec3(1.12, 1.03, 0.82), tint * 0.22);

	vec3 col = mix(base_col, tip_col, smoothstep(0.0, 1.0, h));
	col *= mix(0.62, 1.06, smoothstep(0.0, 0.80, h));  // 根部自遮蔽变暗
	col *= mix(0.88, 1.12, tint);                      // 每丛随机明暗
	col *= v_blade_tint * 1.12;                        // 每片叶随机色调 (顶点色)

	ALBEDO = col;
	ROUGHNESS = 0.84;
	SPECULAR = 0.16;
	BACKLIGHT = tip_col * 0.50;
	AO = mix(0.62, 1.0, h);
	NORMAL = normalize((VIEW_MATRIX * vec4(v_world_normal, 0.0)).xyz);
}
