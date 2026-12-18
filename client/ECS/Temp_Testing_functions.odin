package ECS
import rl "vendor:raylib"



Toggle_Fullscreen :: proc() {
    if rl.IsKeyPressed(.F11) {
        rl.ToggleFullscreen()
    }
}



Create_Particles :: proc(ecs: ^ECS, count: int) -> bool {
    if ecs == nil || count < 0 {
        return false
    }

    // This test expects a fresh, empty ECS.
    // That gives us contiguous entity IDs: 0, 1, 2 ... count-1.
    if ecs.next_entity != Entity(0) || len(ecs.free_entities) != 0 {
        return false
    }

    for i in 0..<count {

        // Arrange particles in a 100 x 100 x 100 grid.
        position := Position{
            x = f32(i % 100),
            y = f32((i / 100) % 100),
            z = f32(i / 10_000),
        }

        // Use your existing ECS entity creation function.
        entity, ok := create_entity(
            ecs,
            position = position,
        )

        if !ok {
            return false
        }

        // Mark this entity as a particle.
        add_tag(ecs, entity, .Particle)
    }

    return true
}
