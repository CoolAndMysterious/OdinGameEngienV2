package main
import "core:fmt"
import ecs "ECS"
import cecs "Client_ECS"
import "core:sync"
import "core:time"


scene_print :: proc(scene: ^cecs.Scene) {

    for true {
        time.sleep(5 * time.Second)
        if !sync.mutex_try_lock(&scene.mutex) do return
        defer sync.mutex_unlock(&scene.mutex)
        fmt.println("Scene Transforms:", scene.Particles)
    }
}




update_scene :: proc( ecs: ^ecs.ECS, scene: ^cecs.Scene, player_position: cecs.Vec3, radius: f32, )  {

    if radius < 0 do return

    // Acquire access to the client scene.
    sync.mutex_lock(&scene.mutex)
    defer sync.mutex_unlock(&scene.mutex)

    scene.particles_dirty = false

    // Clear previous particles while retaining allocated memory.
    clear(&scene.Particles)

    radius_squared := radius * radius

    // Iterate over server entities.
    for id in 0..<int(ecs.next_entity) {

        // Ignore dead entities.
        if ecs.entity_state[id] != .Alive do continue

        // Only collect particles.
        if .Particle not_in ecs.tags[id] do continue

        // Retrieve server-side position.
        p := ecs.Transforms[id].position

        // Calculate squared distance from player.
        dx := p.x - player_position.x
        dy := p.y - player_position.y
        dz := p.z - player_position.z

        // Ignore particles outside the render distance.
        if dx*dx + dy*dy + dz*dz > radius_squared do continue

        // Transfer particle data into the client scene.
        _, err := append(&scene.Particles, cecs.Scene_Particles{
            position = cecs.Vec3(p),
            entity   = cecs.Entity(id),
            velocity = cecs.Vec3(ecs.Transforms[id].velocity),
        })

        // Prevent rendering an incomplete snapshot.
        if err != nil {
            clear(&scene.Particles)
            return
        }
        scene.particles_dirty = true
    }
}