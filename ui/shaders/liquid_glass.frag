#version 460 core
// Liquid glass: what lies behind a rounded rectangle, bent at its edge like a lens, softened, tinted, with light on
// the rim. One pass, so it stays cheaper than a wide blur on slow phones.
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize; // the picture behind, set by the engine
uniform vec4 uRect; // the glass: left, top, width, height in pixels
uniform float uRadius;
uniform float uEdge; // width of the bent edge
uniform float uPx; // one point, for the rim's hairline
uniform float uBlur; // softening radius
uniform float uDark;
uniform vec3 uTint;
uniform vec2 uLet; // how much of the page's hue and light come through
uniform sampler2D uBack;

out vec4 color;

const int TAPS = 32;

float box(vec2 p, vec2 half_, float r) {
  vec2 q = abs(p) - half_ + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
  vec2 at = FlutterFragCoord().xy;
  vec2 half_ = uRect.zw * 0.5;
  vec2 p = at - uRect.xy - half_;
  float d = box(p, half_, uRadius);
  // Outward direction: the slope of the distance.
  vec2 n = vec2(box(p + vec2(1.0, 0.0), half_, uRadius) - box(p - vec2(1.0, 0.0), half_, uRadius),
                box(p + vec2(0.0, 1.0), half_, uRadius) - box(p - vec2(0.0, 1.0), half_, uRadius));
  n /= max(length(n), 0.0001);

  float t = clamp(1.0 + d / uEdge, 0.0, 1.0); // 0 flat middle, 1 at the rim
  float bend = t * t * uEdge * 0.4; // its slope stays under 1: steeper folds the page back into rings at the rim

  // A sunflower of samples: enough of them that small text behind melts away instead of doubling.
  vec3 sum = vec3(0.0);
  float weight = 0.0;
  for (int i = 0; i < TAPS; i++) {
    float a = float(i) * 2.39996;
    float f = (float(i) + 0.5) / float(TAPS), w = exp(-2.0 * f);
    vec2 off = vec2(cos(a), sin(a)) * sqrt(f) * uBlur;
    vec2 uv = clamp((at - n * bend + off) / uSize, vec2(0.0), vec2(1.0));
#ifdef IMPELLER_TARGET_OPENGLES
    uv.y = 1.0 - uv.y;
#endif
    sum += texture(uBack, uv).rgb * w;
    weight += w;
  }
  vec3 c = sum / weight;

  // The page lends its hue more than its light: mixing plain colours turns a dark cover into a grey smear on pale glass.
  const vec3 LUMA = vec3(0.299, 0.587, 0.114);
  float l = dot(c, LUMA);
  // Both count from the tint, so over a plain page the glass is the tint itself.
  float tl = dot(uTint, LUMA);
  // The further the page is from the tint, the less of it: near pages show as they are, a black cover never goes dark
  // enough to swallow a label.
  float far = l - tl;
  c = uTint + ((c - l) - (uTint - tl)) * uLet.x + far * uLet.y / (1.0 + uLet.y * abs(far));

  // One thin, even line of light round the rim, a touch brighter on top. Anything wider reads as a plastic bevel.
  float rim = smoothstep(-1.2 * uPx, -0.5 * uPx, d) * (1.0 - smoothstep(uPx, 2.0 * uPx, d));
  c += rim * (0.75 - 0.25 * n.y) * mix(0.3, 0.13, uDark);
  color = vec4(clamp(c, 0.0, 1.0), 1.0);
}
