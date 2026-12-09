package ECS
import rl "vendor:raylib"


create_particle_grid :: proc(world: ^ECS, scene: ^  Scene_Objects) {
    spacing: f32 = 0.2
    half: f32 = 10 * spacing 


    for x := 0; x < 10; x += 1 {
        for y := 0; y < 10; y += 1 {
            for z := 0; z < 10; z += 1 {
                if entity, ok := create_entity(world, position = {f32(x) * spacing - half, f32(y) * spacing - half, f32(z) * spacing - half}); ok {
                    add_tag(world, entity, .Particle)
                    append(&scene.Objects, entity)
                }
            }
        }
    }
}

Toggle_Fullscreen :: proc() {
    if rl.IsKeyPressed(.F11) {
        rl.ToggleFullscreen()
    }
}