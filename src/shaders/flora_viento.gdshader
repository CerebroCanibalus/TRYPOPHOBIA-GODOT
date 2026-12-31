shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;
// Flora de la Isla mecida por el viento. Lee los DOS globals que ya empuja
// Atmosfera (wind_intensity, wind_direction), asi que hojas y mar van a una.
// La base no se mueve: el desplazamiento crece con el cuadrado de la altura.

global uniform float wind_intensity;
global uniform vec3 wind_direction;

uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable;
uniform float altura = 1.0;       // alto de la malla, en metros
uniform float vaiven = 0.1;       // desplazamiento maximo en la punta, en metros
uniform float translucidez : hint_range(0.0, 1.0) = 0.25;
uniform float variedad : hint_range(0.0, 0.5) = 0.12;   // cuanto cambia el tono de una planta a otra

varying flat float tono;

void vertex() {
	vec3 raiz = MODEL_MATRIX[3].xyz;
	// dos plantas iguales no salen del mismo tono: el azar sale de donde esta plantada
	tono = 1.0 + variedad * (2.0 * fract(sin(dot(raiz.xz, vec2(12.9898, 78.233))) * 43758.5453) - 1.0);
	float l = length(wind_direction.xz);
	vec2 dir = l > 1e-4 ? wind_direction.xz / l : vec2(0.0, 1.0);
	// la racha VIAJA por el mapa: la fase sale de la posicion a lo largo del viento
	float fase = dot(raiz.xz, dir) * 0.12 + dot(raiz.xz, vec2(0.37, 0.61));
	float onda = 0.55 + 0.45 * sin(TIME * 1.1 - fase) + 0.25 * sin(TIME * 2.7 - fase * 1.9);
	float h = clamp(VERTEX.y / max(altura, 0.01), 0.0, 1.0);
	vec3 mundo = vec3(dir.x, 0.0, dir.y) * onda * vaiven * wind_intensity * h * h;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(mundo, 0.0)).xyz;
}

void fragment() {
	ALBEDO = texture(albedo_tex, UV).rgb * COLOR.rgb * tono;   // COLOR: oclusion horneada en el vertice
	ROUGHNESS = 0.95;
	BACKLIGHT = ALBEDO * translucidez;
}
