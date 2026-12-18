package main

import "core:fmt"
import r "renderer"
import ecs "ECS"
import rl "vendor:raylib"
import "core:thread"

main :: proc() {
    fmt.println("Starting Game Client")

    rl.InitWindow(1280, 720, "RayLib Engine")
    rl.DisableCursor()
    defer rl.CloseWindow()
    
    // Create an empty world.
    world: ecs.ECS
    scene: ecs.Scene
    player: ecs.Player

    ok := ecs.Create_Particles(&world, 1_000_000)
    fmt.println("Entity slots:", world.entity_capacity)

    // Allocate GPU memory once.
    ecs.cuda_allocate_particles()

    // 2. Pack ECS particles into GPU structs.
    particles := ecs.Build_GPU_Particles(&world)
    defer delete(particles)
    fmt.println("GPU particles:", len(particles))

    // Upload.
    status := ecs.cuda_upload_particles( &particles[0], i32(len(particles)), )

    fmt.println("CUDA upload status:", status)



    //fmt.println(scene)
    thread.create_and_start_with_poly_data4( &world, &scene, player.position, 50_000.0, ecs.update_scene)
    //fmt.println(scene.Entities)

    for !rl.WindowShouldClose() {
        r.RLrender()
        ecs.Toggle_Fullscreen()
    }
    fmt.println("Exiting Game Client")
}