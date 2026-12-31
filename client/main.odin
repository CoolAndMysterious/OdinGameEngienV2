package main

import "core:fmt"
import "renderer"
import "core:thread"
import ecs "ECS"
import "core:sync"
import "core:time"
import network "Network"




main :: proc() {
    // Create renderer
    r: renderer.Renderer
    // Initialize
    if !renderer.Init(&r) {
        return
    }
    defer renderer.Shutdown(&r)


    // Initialize network.
    net: network.Network_State

    network_thread := thread.create_and_start_with_poly_data( &net, network.StartNetwork, )

    if network_thread == nil do return

    defer {
        sync.atomic_store(&net.stop, true)
        thread.destroy(network_thread)
    }


    // Scene and player Initialization.
    scene: ecs.Scene
    player: ecs.Player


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