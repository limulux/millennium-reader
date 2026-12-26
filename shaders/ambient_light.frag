#version 320 es
precision highp float;
#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec2 uSunCenter;
uniform float uSunRadius;
uniform float uSunStrength;
uniform vec3 uSunColor;
uniform float uLeafStrength;
uniform float uLeafScale;
uniform float uGutterWidth;
uniform float uGutterStrength;
uniform float uPaperStrength;
uniform float uQuality;
uniform float uSeed;
uniform float uPaperMean;
uniform float uPaperTexSize;
uniform sampler2D uPaperTex;
layout(location = 0) out vec4 fragColor;
void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / max(uSize, vec2(1.0));
  float d = distance(frag, uSunCenter * uSize);
  float sun = 1.0 - smoothstep(0.0, max(uSunRadius, 1.0), d);
  vec3 col = mix(vec3(1.0), uSunColor, clamp(sun * uSunStrength * 0.30, 0.0, 0.30));
  float windowLight = smoothstep(-0.2, 1.2, uv.x * 0.6 + (1.0 - uv.y) * 0.4);
  float drift = sin(uTime * 0.025 + uSeed + uLeafScale * 0.01) * 0.002;
  col *= 1.0 - (1.0 - windowLight) * (0.012 + uLeafStrength * 0.08) + drift;
  float gutter = smoothstep(0.0, max(uGutterWidth, 1.0), frag.x);
  col *= mix(1.0 - uGutterStrength * 0.25, 1.0, gutter);
  vec2 tuv = abs(fract(frag / max(uPaperTexSize, 1.0) * 0.5) * 2.0 - 1.0);
  float grain = clamp(texture(uPaperTex, tuv).r / max(uPaperMean, 0.01), 0.0, 1.15);
  col *= 1.0 + (grain - 1.0) * min(uPaperStrength, 0.035) * mix(0.8, 1.0, uQuality);
  fragColor = vec4(clamp(col, vec3(0.90), vec3(1.0)), 1.0);
}
