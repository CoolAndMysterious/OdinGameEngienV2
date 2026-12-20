package main

import "core:fmt"
import ecs "ECS"
import "core:thread"
import "core:sync"
import "core:time"



main :: proc() {

    // Create an empty world.
    world: ecs.ECS

    ecs.Create_Particles(&world, 1_000_000)
    fmt.println("Entity slots:", world.entity_capacity)
    fmt.println("Next entity:", world.next_entity)

    // Main loop
}