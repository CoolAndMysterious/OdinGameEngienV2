package renderer
import "core:math"
import la "core:math/linalg"
import sdl "vendor:sdl3"

Camera :: struct {
    position: [3]f32,
    target:   [3]f32,
    up:       [3]f32,

    fov:        f32,
    near_plane: f32,
    far_plane:  f32,
}

DEFAULT_CAMERA2 :: Camera{
    position   = {0, 0, 5},
    target     = {0, 0, 0},
    up         = {0, 1, 0},

    fov        = 60,
    near_plane = 0.01,
    far_plane  = 1000,
}

DEFAULT_CAMERA :: Camera{
    position   = {50, 50, 100},
    target     = {50, 50, 0},
    up         = {0, 1, 0},

    fov        = 60,
    near_plane = 0.01,
    far_plane  = 1000,
}

Camera_Uniforms :: struct {
    view:       la.Matrix4f32,
    projection: la.Matrix4f32,
}

#assert(size_of(Camera_Uniforms) == 128)


Push_Camera :: proc(
    r: ^Renderer,
    cmd: ^sdl.GPUCommandBuffer,
) {

    c := r.camera

    aspect := f32(r.swapchain_width) / f32(r.swapchain_height)

    data := Camera_Uniforms{

        view = la.matrix4_look_at(
            c.position,
            c.target,
            c.up,
        ),

        projection = la.matrix4_perspective(
            math.to_radians(c.fov),
            aspect,
            c.near_plane,
            c.far_plane,
        ),
    }

    sdl.PushGPUVertexUniformData(
        cmd,
        0,
        &data,
        size_of(data),
    )
}