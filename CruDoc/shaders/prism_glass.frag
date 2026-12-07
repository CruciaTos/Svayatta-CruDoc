// The glass band over the patient photo: what is behind it bends like it
// is seen through a prism, more towards the band's lower edge, with red
// and blue splitting slightly.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;     // set by the engine: the backdrop's size
uniform float uBand;    // the band's height, physical pixels
uniform float uPixel;   // device pixel ratio
uniform sampler2D uTexture;

out vec4 fragColor;

vec4 at(vec2 p) {
  vec2 uv = clamp(p / uSize, vec2(0.0), vec2(1.0));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  float t = clamp(p.y / uBand, 0.0, 1.0);
  float edge = t * t * t;
  // Slanted facets, about 44 logical pixels wide.
  float facet = sin((p.x + p.y * 0.6) / (44.0 * uPixel) * 6.2831853);
  vec2 warp = vec2(facet * 7.0, 18.0 * edge + facet * 3.0) * uPixel;
  vec2 split = vec2(1.0, 0.6) * (1.5 + 4.0 * edge) * uPixel;
  vec3 col = vec3(
      at(p + warp + split).r,
      at(p + warp).g,
      at(p + warp - split).b);
  // A thin bright rim where the glass ends.
  col += smoothstep(uBand - 1.5 * uPixel, uBand, p.y) * 0.18;
  fragColor = vec4(col, 1.0);
}
