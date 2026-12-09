package renderer

import "core:fmt"
import "core:math"
import rl "vendor:raylib"
import ecs "../ECS"

// -----------------------------------------------------------------------------
// Camera
// -----------------------------------------------------------------------------

camera := rl.Camera3D{
    position   = {0, 2, 6},
    target     = {0, 1, 0},
    up         = {0, 1, 0},
    fovy       = 90,
    projection = .PERSPECTIVE,
}


RLrender :: proc() {

    rl.UpdateCamera(&camera, .FREE)
    rl.BeginDrawing()
    rl.ClearBackground(rl.RAYWHITE)

    rl.BeginMode3D(camera)

    rl.DrawGrid(20, 1.0)

    rl.EndMode3D()
    rl.DrawFPS(10, 10)
    rl.EndDrawing()
}

