package main

import "core:fmt"
import "renderer"
import ecs "ECS"
import "core:thread"
import cecs "Client_ECS"
import "core:sync"
import "core:time"




main :: proc() {
    // Create renderer
    r: renderer.Renderer
    // Initialize
    if !renderer.Init(&r) {
        return
    }
    defer renderer.Shutdown(&r)


    // Create an empty world.
    world: ecs.ECS
    scene: cecs.Scene
    player: cecs.Player

    ecs.Create_Particles(&world, 1_000_000)
    fmt.println("Entity slots:", world.entity_capacity)
    fmt.println("Next entity:", world.next_entity)
    
    thread.create_and_start_with_poly_data4( &world, &scene, player.position, 50_000.0, update_scene)
    //thread.create_and_start_with_poly_data(&scene, scene_print)

    // Main loop
    for renderer.Is_Running(&r) {
        // Stop before updating or drawing if a quit event arrived.
        if !renderer.Is_Running(&r) {
            break
        }
        // Process operating-system and input events.
        renderer.Process_Events(&r)

        // Upload new particle data when available.
        if !renderer.Upload_Particles(&r, &scene) {
            break
        }

        renderer.Draw(&r)
    }
}