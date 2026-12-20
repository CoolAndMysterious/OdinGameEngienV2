#version 460

// Particle instance data.
layout(location = 0) in vec3 position;
layout(location = 1) in uint entity_id;
layout(location = 2) in vec3 velocity;

// Camera data.
layout(std140, set = 1, binding = 0) uniform Camera {
    mat4 view;
    mat4 projection;
} camera;

// Fragment shader inputs.
layout(location = 0) out vec2 local;
layout(location = 1) flat out vec3 tint;

// Universal particle radius.
const float RADIUS = 0.01;

// Billboard corners.
const vec2 corners[4] = vec2[4](
    vec2(-1, -1),
    vec2( 1, -1),
    vec2(-1,  1),
    vec2( 1,  1)
);

void main() {

    local = corners[gl_VertexIndex];

    // Convert world position into camera space.
    vec4 center = camera.view * vec4(position, 1.0);

    // Expand along the camera's horizontal and vertical axes.
    center.xy += local * RADIUS;

    // Apply perspective projection.
    gl_Position = camera.projection * center;

    // Convert Odin's standard perspective depth range to SDL's.
    gl_Position.z = 0.5 * (gl_Position.z + gl_Position.w);

    // Temporary debugging colors.
    float speed = clamp(length(velocity) / 10.0, 0.0, 1.0);

    float shade = (entity_id % 2u == 0u) ? 1.0 : 0.8;

    tint = vec3(speed, 0.8, 1.0) * shade;
}