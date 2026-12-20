package renderer

import "core:fmt"
import "core:math"
import la "core:math/linalg"
import sdl "vendor:sdl3"

Camera :: struct {
    position: [3]f32,
    yaw, pitch: f32,              // Radians
    speed, sensitivity: f32,      // Units/second, radians/mouse unit
    fov, near_plane, far_plane: f32,
    last_ns: u64,
}

DEFAULT_CAMERA :: Camera{
    position    = {50, 50, 100},
    speed       = 10,
    sensitivity = 0.002,
    fov         = 60,
    near_plane  = 0.01,
    far_plane   = 1000,
}

MIN_CAMERA_SPEED :: 0.1
MAX_CAMERA_SPEED :: 500.0
WHEEL_FACTOR     :: 1.25
PITCH_LIMIT      :: 89 * math.PI / 180

Camera_Uniforms :: struct {
    view, projection: la.Matrix4f32,
}

#assert(size_of(Camera_Uniforms) == 128)

Lock_Mouse :: proc(r: ^Renderer, locked: bool) {
    if sdl.GetWindowRelativeMouseMode(r.window) == locked do return

    if !sdl.SetWindowRelativeMouseMode(r.window, locked) {
        fmt.println("Mouse lock failed:", sdl.GetError())
        return
    }

    // Discard movement from before the click and restart the timer.
    _ = sdl.GetRelativeMouseState(nil, nil)
    r.camera.last_ns = sdl.GetTicksNS()
}

// Call once for each event in the existing SDL event loop.
Camera_Event :: proc(r: ^Renderer, event: ^sdl.Event) {
    #partial switch event.type {
    case .MOUSE_BUTTON_DOWN:
        if event.button.button == sdl.BUTTON_LEFT do Lock_Mouse(r, true)

    case .KEY_DOWN:
        if event.key.scancode == .ESCAPE do Lock_Mouse(r, false)

    case .WINDOW_FOCUS_LOST:
        Lock_Mouse(r, false)

    case .MOUSE_WHEEL:
        if !sdl.GetWindowRelativeMouseMode(r.window) do return

        steps := event.wheel.y
        if event.wheel.direction == .FLIPPED do steps = -steps

        speed := r.camera.speed * math.pow(f32(WHEEL_FACTOR), steps)
        r.camera.speed = clamp(speed, MIN_CAMERA_SPEED, MAX_CAMERA_SPEED)
    }
}

// Zero yaw faces -Z. Pitch defaults to zero for horizontal movement.
Camera_Forward :: proc(yaw: f32, pitch: f32 = 0) -> [3]f32 {
    sy, cy := math.sincos(yaw)
    sp, cp := math.sincos(pitch)
    return {sy * cp, sp, -cy * cp}
}

Move_Camera :: proc(c: ^Camera, keys: [^]bool, dt: f32) {
    forward := Camera_Forward(c.yaw)
    right := [3]f32{-forward.z, 0, forward.x}
    move: [3]f32

    Key :: sdl.Scancode
    if keys[Key.W] do move += forward
    if keys[Key.S] do move -= forward
    if keys[Key.D] do move += right
    if keys[Key.A] do move -= right
    if keys[Key.SPACE] do move.y += 1
    if keys[Key.LSHIFT] || keys[Key.RSHIFT] do move.y -= 1

    if move != {} {
        c.position += la.normalize(move) * (c.speed * dt)
    }
}

// Call once per frame after processing all events.
Update_Camera :: proc(r: ^Renderer) {
    if !sdl.GetWindowRelativeMouseMode(r.window) do return

    c := &r.camera
    now := sdl.GetTicksNS()
    dt := min(f32(now - c.last_ns) * 1e-9, 0.1)
    c.last_ns = now

    dx, dy: f32
    _ = sdl.GetRelativeMouseState(&dx, &dy)

    c.yaw = math.mod(c.yaw + dx * c.sensitivity, 2 * math.PI)
    c.pitch = clamp(c.pitch - dy * c.sensitivity, -PITCH_LIMIT, PITCH_LIMIT)

    Move_Camera(c, sdl.GetKeyboardState(nil), dt)
}

// Keep the same two matrices and uniform slot as the particle shader.
Push_Camera :: proc(r: ^Renderer, cmd: ^sdl.GPUCommandBuffer) {
    c := r.camera
    target := c.position + Camera_Forward(c.yaw, c.pitch)
    aspect := f32(r.swapchain_width) / f32(r.swapchain_height)

    data := Camera_Uniforms{
        view = la.matrix4_look_at(c.position, target, {0, 1, 0}),
        projection = la.matrix4_perspective(
            math.to_radians(c.fov), aspect, c.near_plane, c.far_plane,
        ),
    }

    sdl.PushGPUVertexUniformData(cmd, 0, &data, size_of(data))
}