package main

import "core:fmt"
import ecs "ECS"
import "core:thread"
import "core:sync"
import "core:time"
import packets "../Network/Packets"
import network "Network"



main :: proc() {

    // Initialize network.
    net: network.Network_State
    network_thread := thread.create_and_start_with_poly_data( &net, network.StartNetwork, )
    if network_thread == nil do return
    defer {
        sync.atomic_store(&net.stop, true)
        thread.destroy(network_thread)
    }

    // Create an empty world.
    world: ecs.World
    defer ecs.destroy_world(&world)

    if !ecs.Create_Particles(&world.particles, 1_000_000) {
        fmt.println("Failed to create particles")
        return
    }

    // Main loop
    for true {
        
    }
}