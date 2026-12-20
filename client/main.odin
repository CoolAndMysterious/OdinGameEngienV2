package main

import "core:fmt"
import "renderer"
import "core:thread"
import ecs "ECS"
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