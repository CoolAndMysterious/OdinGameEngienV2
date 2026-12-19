#version 460
layout(location = 0) in vec2 local;
layout(location = 1) flat in vec3 tint;
layout(location = 0) out vec4 color;

void main() {
    if (dot(local, local) > 1.0) discard;
    color = vec4(tint, 1.0);
}
